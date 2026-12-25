#import "StepLoader.h"
#include <BRepBndLib.hxx>
#include <BRepLib.hxx>
#include <BRepLib_ToolTriangulatedShape.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <IGESControl_Reader.hxx>
#include <IGESControl_Writer.hxx>
#include <IMeshTools_Parameters.hxx>
#include <Interface_Static.hxx>
#include <NCollection_Sequence.hxx>
#include <Poly_Triangulation.hxx>
#include <Quantity_Color.hxx>
#include <STEPCAFControl_Reader.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <ShapeFix_Face.hxx>
#include <ShapeFix_Shape.hxx>
#include <ShapeFix_Wire.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <TDF_Label.hxx>
#include <TDocStd_Document.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopTools_IndexedMapOfShape.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <cfloat>
#include <cmath>
#include <unordered_map>
#include <vector>
#import <mutex>

#pragma comment(lib, "TKDEIGES")
#pragma comment(lib, "TKShHealing")
#pragma comment(lib, "TKDESTEP")

@implementation StepLoadResult
@end

static NSTimeInterval fileModificationTimestamp(NSString *path) {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    NSDate *date = attrs[NSFileModificationDate];
    return date ? [date timeIntervalSince1970] : 0;
}

enum class StepLoadTier {
    Standard, 
    Large, 
    Huge 
};

struct CachedCADModel {
    std::string path;
    NSTimeInterval modTime = 0;
    Handle(TDocStd_Document) doc;
    TopoDS_Shape shape;
    Handle(XCAFDoc_ColorTool) colorTool;
    SCNVector3 minBounds;
    SCNVector3 maxBounds;
    double volumeMm3 = 0;
    StepLoadTier *tier = nil;
};

static std::mutex gCacheMutex;
static std::shared_ptr<CachedCADModel> gCachedCAD;

struct MeshBatch {
    std::vector<SCNVector3> vertices;
    std::vector<SCNVector3> normals;
    std::vector<int32_t> indices;
    NSColor *color;
};

struct AccumulatedStats {
    double minX = DBL_MAX, minY = DBL_MAX, minZ = DBL_MAX;
    double maxX = -DBL_MAX, maxY = -DBL_MAX, maxZ = -DBL_MAX;
    double volumeMm3 = 0.0;
    bool hasGeometry = false;
};

static inline uint32_t PackColorKey(double r, double g, double b) {
    uint32_t ri = (uint32_t)(std::min(std::max(r, 0.0), 1.0) * 255.0 + 0.5);
    uint32_t gi = (uint32_t)(std::min(std::max(g, 0.0), 1.0) * 255.0 + 0.5);
    uint32_t bi = (uint32_t)(std::min(std::max(b, 0.0), 1.0) * 255.0 + 0.5);
    return (ri << 16) | (gi << 8) | bi;
}

@implementation StepLoader

+ (void)clearCache {
    std::lock_guard<std::mutex> lock(gCacheMutex);
    gCachedCAD.reset();
}

+ (BOOL)isRunningInQuickLook {
    static BOOL isQL = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSBundle *mainBundle = [NSBundle mainBundle];
        NSString *bundleID = mainBundle.bundleIdentifier ?: @"";
        NSString *bundlePath = mainBundle.bundlePath ?: @"";
        isQL = [bundleID hasSuffix:@"StepViewerQuickLook"] ||
               [bundlePath hasSuffix:@".appex"];
    });
    return isQL;
}

+ (void)tessellateAndExtractShape:(TopoDS_Shape &)shape
                        colorTool:(const Handle(XCAFDoc_ColorTool) &)colorTool
                     defaultColor:(const Quantity_Color &)defaultQColor
                      isQuickLook:(BOOL)isQuickLook
                      highQuality:(BOOL)highQuality
                             tier:(StepLoadTier)tier
                          batches:(std::unordered_map<uint32_t, MeshBatch> &)batches
                            stats:(AccumulatedStats &)stats
                  progressHandler:(nullable void (^)(double progress,
                                                     NSString *stage))progressHandler
                     shouldCancel:(nullable BOOL (^)(void))shouldCancel {

    if (shape.IsNull())
        return;

BRepTools::Clean(shape);

    if (highQuality) {
        Handle(ShapeFix_Shape) fixer = new ShapeFix_Shape(shape);
        fixer->SetPrecision(1e-4);
        fixer->SetMaxTolerance(1e-2);
        fixer->FixWireTool()->FixRemovePCurveMode() = 0;
        fixer->FixWireTool()->FixConnectedMode() = 1;
        fixer->FixWireTool()->FixDegeneratedMode() = 1;
        fixer->FixFaceTool()->FixOrientationMode() = 1;
        fixer->FixFaceTool()->FixMissingSeamMode() = 1;
        fixer->Perform();
        if (!fixer->Shape().IsNull()) {
            shape = fixer->Shape();
        }
 
    }

    if (progressHandler)
        progressHandler(0.45, @"Tessellating 3D geometry...");

BRepTools::Clean(shape);

if (progressHandler)
        progressHandler(0.45, @"Tessellating 3D geometry...");

Bnd_Box bbox;
    BRepBndLib::Add(shape, bbox, false);

    double deflection = 0.08;
    double angularDeflection = 0.6;

    if (highQuality) {
        deflection = 0.08;
        angularDeflection = 0.25; 
    } else if (isQuickLook || tier == StepLoadTier::Huge) {
        deflection = 0.5;
        angularDeflection = 1.15;
    } else if (tier == StepLoadTier::Large) {
        deflection = 0.3;
        angularDeflection = 0.95;
    }

    if (!bbox.IsVoid()) {
        double xmin, ymin, zmin, xmax, ymax, zmax;
        bbox.Get(xmin, ymin, zmin, xmax, ymax, zmax);
        double diag =
            std::sqrt(std::pow(xmax - xmin, 2) + std::pow(ymax - ymin, 2) +
                      std::pow(zmax - zmin, 2));
        if (diag > 0.0) {
            if (highQuality) {
                deflection = std::max(0.05, std::min(diag * 0.0008, 0.20));
                angularDeflection = 0.25;
            } else if (isQuickLook || tier == StepLoadTier::Huge) {
                deflection = std::max(0.4, std::min(diag * 0.008, 4.0));
            } else if (tier == StepLoadTier::Large) {
                deflection = std::max(0.2, std::min(diag * 0.005, 2.5));
            } else {
                deflection = std::max(0.03, std::min(diag * 0.0015, 0.8));
            }
        }
    }

    IMeshTools_Parameters meshParams;
    meshParams.Deflection = deflection;
    meshParams.Angle = angularDeflection;
    meshParams.Relative = false;
    meshParams.InParallel = true;
    meshParams.MinSize = highQuality ? (deflection * 0.5) : (deflection * 0.3);
    meshParams.InternalVerticesMode = true;
    meshParams.ControlSurfaceDeflection = false; 
    meshParams.AllowQualityDecrease = !highQuality;

BRepMesh_IncrementalMesh mesher(shape, meshParams);
    mesher.Perform();
    
    if (progressHandler)
        progressHandler(0.70, @"Building meshes...");

    TopTools_IndexedMapOfShape faceMap;
    TopExp::MapShapes(shape, TopAbs_FACE, faceMap);
    int totalFaces = faceMap.Extent();

    uint32_t defaultColorKey = PackColorKey(
        defaultQColor.Red(), defaultQColor.Green(), defaultQColor.Blue());
    std::vector<gp_XYZ> facePoints;

    for (int fIdx = 1; fIdx <= totalFaces; fIdx++) {
        if (shouldCancel && shouldCancel()) {
            BRepTools::Clean(shape);
            return;
        }
        if (progressHandler && (fIdx % 2000 == 0) && totalFaces > 0) {
            double pct = 0.70 + 0.25 * ((double)fIdx / (double)totalFaces);
            progressHandler(pct, @"Building meshes...");
        }

        TopoDS_Face face = TopoDS::Face(faceMap(fIdx));

        TopLoc_Location location;
        Handle(Poly_Triangulation) triangulation =
            BRep_Tool::Triangulation(face, location);

        if (triangulation.IsNull() || triangulation->NbNodes() == 0)
            continue;

        uint32_t colorKey = defaultColorKey;
        Quantity_Color qColor = defaultQColor;

        if ((highQuality || tier == StepLoadTier::Standard) &&
            !colorTool.IsNull()) {
            if (colorTool->GetColor(face, XCAFDoc_ColorSurf, qColor) ||
                colorTool->GetColor(face, XCAFDoc_ColorGen, qColor) ||
                colorTool->GetColor(face, XCAFDoc_ColorCurv, qColor)) {
                colorKey =
                    PackColorKey(qColor.Red(), qColor.Green(), qColor.Blue());
            }
        }

        auto &batch = batches[colorKey];
        if (batch.color == nil) {
            batch.color = [NSColor colorWithRed:qColor.Red()
                                          green:qColor.Green()
                                           blue:qColor.Blue()
                                          alpha:1.0];
        }

        int32_t baseVertexOffset = (int32_t)batch.vertices.size();
        int nbNodes = triangulation->NbNodes();
        gp_Trsf transform = location.Transformation();
        bool isReversed = (face.Orientation() == TopAbs_REVERSED);

        if (!triangulation->HasNormals()) {
            BRepLib_ToolTriangulatedShape::ComputeNormals(face, triangulation);
        }
        bool hasNormals = triangulation->HasNormals();

        facePoints.resize(nbNodes);

        for (int i = 1; i <= nbNodes; i++) {
            gp_Pnt pt = triangulation->Node(i).Transformed(transform);
            double px = pt.X(), py = pt.Y(), pz = pt.Z();

            facePoints[i - 1] = gp_XYZ(px, py, pz);
            batch.vertices.push_back(SCNVector3Make(px, py, pz));

            if (px < stats.minX) stats.minX = px;
            if (py < stats.minY) stats.minY = py;
            if (pz < stats.minZ) stats.minZ = pz;
            if (px > stats.maxX) stats.maxX = px;
            if (py > stats.maxY) stats.maxY = py;
            if (pz > stats.maxZ) stats.maxZ = pz;
            stats.hasGeometry = true;

            gp_Vec norm(0, 1, 0);
            if (hasNormals) {
                gp_Dir dir = triangulation->Normal(i);
                norm = gp_Vec(dir);
                if (isReversed)
                    norm.Reverse();
                norm.Transform(transform);
            }
            batch.normals.push_back(
                SCNVector3Make(norm.X(), norm.Y(), norm.Z()));
        }

        int nbTriangles = triangulation->NbTriangles();
        for (int i = 1; i <= nbTriangles; i++) {
            const Poly_Triangle &tri = triangulation->Triangle(i);
            int n1, n2, n3;
            tri.Get(n1, n2, n3);

            int32_t idx1 = baseVertexOffset + (n1 - 1);
            int32_t idx2 = baseVertexOffset + (n2 - 1);
            int32_t idx3 = baseVertexOffset + (n3 - 1);

            const gp_XYZ &v0 = facePoints[n1 - 1];
            const gp_XYZ &v1 =
                isReversed ? facePoints[n3 - 1] : facePoints[n2 - 1];
            const gp_XYZ &v2 =
                isReversed ? facePoints[n2 - 1] : facePoints[n3 - 1];
            double cx = v1.Y() * v2.Z() - v1.Z() * v2.Y();
            double cy = v1.Z() * v2.X() - v1.X() * v2.Z();
            double cz = v1.X() * v2.Y() - v1.Y() * v2.X();
            stats.volumeMm3 += (v0.X() * cx + v0.Y() * cy + v0.Z() * cz) / 6.0;

            if (isReversed) {
                batch.indices.push_back(idx1);
                batch.indices.push_back(idx3);
                batch.indices.push_back(idx2);
            } else {
                batch.indices.push_back(idx1);
                batch.indices.push_back(idx2);
                batch.indices.push_back(idx3);
            }
        }
    }

BRepTools::Clean(shape);
}

+ (nullable SCNNode *)nodeFromBatches:
    (std::unordered_map<uint32_t, MeshBatch> &)batches {
    if (batches.empty())
        return nil;

    SCNNode *rootNode = [SCNNode node];

    for (auto &pair : batches) {
        MeshBatch &batch = pair.second;
        if (batch.vertices.empty() || batch.indices.empty())
            continue;

        SCNGeometrySource *vertexSource = [SCNGeometrySource
            geometrySourceWithVertices:batch.vertices.data()
                                 count:batch.vertices.size()];
        SCNGeometrySource *normalSource =
            [SCNGeometrySource geometrySourceWithNormals:batch.normals.data()
                                                   count:batch.normals.size()];
        NSData *indexData =
            [NSData dataWithBytes:batch.indices.data()
                           length:batch.indices.size() * sizeof(int32_t)];
        SCNGeometryElement *element = [SCNGeometryElement
            geometryElementWithData:indexData
                      primitiveType:SCNGeometryPrimitiveTypeTriangles
                     primitiveCount:batch.indices.size() / 3
                      bytesPerIndex:sizeof(int32_t)];
        SCNGeometry *geometry =
            [SCNGeometry geometryWithSources:@[ vertexSource, normalSource ]
                                     elements:@[ element ]];
        SCNMaterial *material = [SCNMaterial material];
        material.diffuse.contents = batch.color ?: [NSColor systemGrayColor];
        material.lightingModelName = SCNLightingModelBlinn;
        material.specular.contents = [NSColor colorWithWhite:0.25 alpha:1.0];
        material.doubleSided = YES;
        geometry.materials = @[ material ];
        [rootNode addChildNode:[SCNNode nodeWithGeometry:geometry]];

        std::vector<SCNVector3>().swap(batch.vertices);
        std::vector<SCNVector3>().swap(batch.normals);
        std::vector<int32_t>().swap(batch.indices);
    }

    return rootNode.childNodes.count > 0 ? rootNode : nil;
}

+ (nullable StepLoadResult *)
    loadStepFileAtPath:(NSString *)filePath
       progressHandler:(nullable void (^)(double progress,
                                          NSString *stage))progressHandler
          shouldCancel:(nullable BOOL (^)(void))shouldCancel {
    return [self loadStepFileAtPath:filePath
                        highQuality:NO
                    progressHandler:progressHandler
                       shouldCancel:shouldCancel];
}

+ (nullable StepLoadResult *)
    loadStepFileAtPath:(NSString *)filePath
           highQuality:(BOOL)highQuality
       progressHandler:(nullable void (^)(double progress,
                                          NSString *stage))progressHandler
          shouldCancel:(nullable BOOL (^)(void))shouldCancel {
    @autoreleasepool {
        if (progressHandler)
            progressHandler(0.05, @"Reading CAD file...");

        BOOL isQL = [self isRunningInQuickLook];
        std::unordered_map<uint32_t, MeshBatch> batches;
        AccumulatedStats stats;
        Quantity_Color defaultQColor(0.55, 0.55, 0.58, Quantity_TOC_RGB);

        NSDictionary *attrs =
            [[NSFileManager defaultManager] attributesOfItemAtPath:filePath
                                                             error:nil];
        unsigned long long fileSize = [attrs fileSize];

        StepLoadTier tier = StepLoadTier::Standard;
        if (fileSize > 150ULL * 1024ULL * 1024ULL) {
            tier = StepLoadTier::Huge;
        } else if (fileSize > 80ULL * 1024ULL * 1024ULL) {
            tier = StepLoadTier::Large;
        }

        NSString *ext = [[filePath pathExtension] lowercaseString];
        BOOL isIGES =
            ([ext isEqualToString:@"igs"] || [ext isEqualToString:@"iges"]);
        BOOL isBREP = [ext isEqualToString:@"brep"];

        if (isIGES) {
            IGESControl_Reader igesReader;
            if (igesReader.ReadFile([filePath UTF8String]) ==
                IFSelect_RetDone) {
                if (shouldCancel && shouldCancel())
                    return nil;
                if (progressHandler)
                    progressHandler(0.25, @"Translating IGES shapes...");
                igesReader.TransferRoots();
                TopoDS_Shape oneShape = igesReader.OneShape();
                [self tessellateAndExtractShape:oneShape
                                      colorTool:Handle(XCAFDoc_ColorTool)()
                                   defaultColor:defaultQColor
                                    isQuickLook:isQL
                                    highQuality:highQuality
                                           tier:tier
                                        batches:batches
                                          stats:stats
                                progressHandler:progressHandler
                                   shouldCancel:shouldCancel];
            }
        } else if (isBREP) {
            TopoDS_Shape brepShape;
            BRep_Builder builder;
            if (BRepTools::Read(brepShape, [filePath UTF8String], builder)) {
                if (shouldCancel && shouldCancel())
                    return nil;
                if (progressHandler)
                    progressHandler(0.35, @"Loading BREP geometry...");
                [self tessellateAndExtractShape:brepShape
                                      colorTool:Handle(XCAFDoc_ColorTool)()
                                   defaultColor:defaultQColor
                                    isQuickLook:isQL
                                    highQuality:highQuality
                                           tier:tier
                                        batches:batches
                                          stats:stats
                                progressHandler:progressHandler
                                   shouldCancel:shouldCancel];
            }
        } else {
 
            if (tier == StepLoadTier::Standard) {
                Handle(TDocStd_Document) doc = new TDocStd_Document("XmlOcaf");
                STEPCAFControl_Reader reader;
                reader.SetColorMode(true);
                reader.SetNameMode(false);
                reader.SetPropsMode(false);
                reader.SetLayerMode(false);

                if (reader.ReadFile([filePath UTF8String]) ==
                    IFSelect_RetDone) {
                    if (shouldCancel && shouldCancel())
                        return nil;
                    if (progressHandler)
                        progressHandler(0.25, @"Translating CAD shapes...");

                    if (reader.Transfer(doc)) {
                        Handle(XCAFDoc_ShapeTool) shapeTool =
                            XCAFDoc_DocumentTool::ShapeTool(doc->Main());
                        Handle(XCAFDoc_ColorTool) colorTool =
                            XCAFDoc_DocumentTool::ColorTool(doc->Main());

                        NCollection_Sequence<TDF_Label> freeShapes;
                        shapeTool->GetFreeShapes(freeShapes);

                        for (int i = 1; i <= freeShapes.Length(); i++) {
                            if (shouldCancel && shouldCancel())
                                break;

                            TDF_Label label = freeShapes.Value(i);
                            TopoDS_Shape shape = shapeTool->GetShape(label);

                            Quantity_Color shapeQColor = defaultQColor;
                            if (!colorTool->GetColor(label,
                                                     XCAFDoc_ColorSurf,
                                                     shapeQColor) &&
                                !colorTool->GetColor(label,
                                                     XCAFDoc_ColorGen,
                                                     shapeQColor)) {
                                colorTool->GetColor(label,
                                                    XCAFDoc_ColorCurv,
                                                    shapeQColor);
                            }

                            [self tessellateAndExtractShape:shape
                                                  colorTool:colorTool
                                               defaultColor:shapeQColor
                                                isQuickLook:isQL
                                                highQuality:highQuality
                                                       tier:tier
                                                    batches:batches
                                                      stats:stats
                                            progressHandler:progressHandler
                                               shouldCancel:shouldCancel];
                        }
                    }
                }

                if (!doc.IsNull()) {
                    doc->Main().ForgetAllAttributes(true);
                    doc.Nullify();
                }
            }

if (batches.empty() && !(shouldCancel && shouldCancel())) {
                if (tier != StepLoadTier::Standard) {
                    Interface_Static::SetIVal("read.step.shape.repr", 1);
                    Interface_Static::SetIVal("read.step.assembly.level", 1);
                    Interface_Static::SetCVal("xstep.cascade.unit", "MM");
                    Interface_Static::SetIVal("read.precision.mode", 0);
                    Interface_Static::SetIVal("read.maxprecision.mode", 0);
                    Interface_Static::SetIVal("read.stdsameparameter.mode", 0);
                    Interface_Static::SetIVal("read.surfacecurve.mode", 3);
                }

                STEPControl_Reader fastReader;
                if (fastReader.ReadFile([filePath UTF8String]) ==
                    IFSelect_RetDone) {
                    if (shouldCancel && shouldCancel())
                        return nil;
                    if (progressHandler)
                        progressHandler(0.25, @"Translating CAD shapes...");

                    Standard_Integer nbRoots = fastReader.NbRootsForTransfer();
                    for (Standard_Integer r = 1; r <= nbRoots; r++) {
                        if (shouldCancel && shouldCancel())
                            return nil;
                        fastReader.TransferRoot(r);
                        if (progressHandler && nbRoots > 1) {
                            double pct =
                                0.25 + 0.20 * ((double)r / (double)nbRoots);
                            progressHandler(pct, @"Translating CAD shapes...");
                        }
                    }

                    TopoDS_Shape oneShape = fastReader.OneShape();
                    [self tessellateAndExtractShape:oneShape
                                          colorTool:Handle(XCAFDoc_ColorTool)()
                                       defaultColor:defaultQColor
                                        isQuickLook:isQL
                                        highQuality:highQuality
                                               tier:tier
                                            batches:batches
                                              stats:stats
                                    progressHandler:progressHandler
                                       shouldCancel:shouldCancel];
                }
            }
        }

        if (shouldCancel && shouldCancel())
            return nil;

        if (progressHandler)
            progressHandler(0.96, @"Finalizing 3D scene...");

        SCNNode *node = [self nodeFromBatches:batches];
        if (!node)
            return nil;

        if (progressHandler)
            progressHandler(1.0, @"Done");

        StepLoadResult *result = [[StepLoadResult alloc] init];
        result.node = node;

        if (stats.hasGeometry) {
            result.minBounds =
                SCNVector3Make(stats.minX, stats.minY, stats.minZ);
            result.maxBounds =
                SCNVector3Make(stats.maxX, stats.maxY, stats.maxZ);
        } else {
            result.minBounds = SCNVector3Make(-10, 0, -10);
            result.maxBounds = SCNVector3Make(10, 20, 10);
        }

        result.volumeMm3 = std::abs(stats.volumeMm3);
        return result;
    }
}

+ (BOOL)convertCADFileAtPath:(NSString *)inputPath
                toOutputPath:(NSString *)outputPath
                   repairCAD:(BOOL)repairCAD
                       error:(NSError *_Nullable *_Nullable)error {
    @autoreleasepool {
        NSString *inExt = [[inputPath pathExtension] lowercaseString];
        NSString *outExt = [[outputPath pathExtension] lowercaseString];

        TopoDS_Shape shape;

        if ([inExt isEqualToString:@"step"] || [inExt isEqualToString:@"stp"]) {
            STEPControl_Reader reader;
            if (reader.ReadFile([inputPath UTF8String]) != IFSelect_RetDone) {
                if (error)
                    *error = [NSError errorWithDomain:@"StepLoader"
                                                 code:10
                                             userInfo:@{
                                                 NSLocalizedDescriptionKey :
                                                     @"Failed to read STEP file"
                                             }];
                return NO;
            }
            reader.TransferRoots();
            shape = reader.OneShape();
        } else if ([inExt isEqualToString:@"igs"] ||
                   [inExt isEqualToString:@"iges"]) {
            IGESControl_Reader reader;
            if (reader.ReadFile([inputPath UTF8String]) != IFSelect_RetDone) {
                if (error)
                    *error = [NSError errorWithDomain:@"StepLoader"
                                                 code:11
                                             userInfo:@{
                                                 NSLocalizedDescriptionKey :
                                                     @"Failed to read IGES file"
                                             }];
                return NO;
            }
            reader.TransferRoots();
            shape = reader.OneShape();
        } else if ([inExt isEqualToString:@"brep"]) {
            BRep_Builder builder;
            if (!BRepTools::Read(shape, [inputPath UTF8String], builder)) {
                if (error)
                    *error = [NSError errorWithDomain:@"StepLoader"
                                                 code:12
                                             userInfo:@{
                                                 NSLocalizedDescriptionKey :
                                                     @"Failed to read BREP file"
                                             }];
                return NO;
            }
        } else {
            if (error)
                *error = [NSError errorWithDomain:@"StepLoader"
                                             code:13
                                         userInfo:@{
                                             NSLocalizedDescriptionKey :
                                                 @"Source format does not "
                                                 @"contain B-Rep CAD solids"
                                         }];
            return NO;
        }

        if (shape.IsNull()) {
            if (error)
                *error = [NSError errorWithDomain:@"StepLoader"
                                             code:14
                                         userInfo:@{
                                             NSLocalizedDescriptionKey :
                                                 @"No valid CAD geometry found"
                                         }];
            return NO;
        }

if (repairCAD) {
            Handle(ShapeFix_Shape) fixer = new ShapeFix_Shape(shape);
            fixer->Perform();
            shape = fixer->Shape();

            ShapeUpgrade_UnifySameDomain unifier(shape, true, true, true);
            unifier.Build();
            if (!unifier.Shape().IsNull()) {
                shape = unifier.Shape();
            }
        }

        if ([outExt isEqualToString:@"step"] || [outExt isEqualToString:@"stp"]) {
            Interface_Static::SetCVal("write.step.schema", "AP214");
            STEPControl_Writer writer;
            if (writer.Transfer(shape, STEPControl_AsIs) != IFSelect_RetDone) {
                if (error)
                    *error = [NSError errorWithDomain:@"StepLoader"
                                                 code:20
                                             userInfo:@{
                                                 NSLocalizedDescriptionKey :
                                                     @"STEP transfer failed"
                                             }];
                return NO;
            }
            return writer.Write([outputPath UTF8String]) == IFSelect_RetDone;
        } else if ([outExt isEqualToString:@"igs"] ||
                   [outExt isEqualToString:@"iges"]) {
            IGESControl_Writer writer("MM", 0);
            writer.AddShape(shape);
            writer.ComputeModel();
            return writer.Write([outputPath UTF8String]) == true;
        } else if ([outExt isEqualToString:@"brep"]) {
            return BRepTools::Write(shape, [outputPath UTF8String]) == true;
        }

        if (error)
            *error = [NSError errorWithDomain:@"StepLoader"
                                         code:21
                                     userInfo:@{
                                         NSLocalizedDescriptionKey :
                                             @"Unsupported CAD export format"
                                     }];
        return NO;
    }
}

@end

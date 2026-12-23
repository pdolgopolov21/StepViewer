#import "StepLoader.h"
#include <STEPCAFControl_Reader.hxx>
#include <TDocStd_Document.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <NCollection_Sequence.hxx>
#include <TDF_Label.hxx>
#include <TDataStd_Name.hxx>
#include <Quantity_Color.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <BRep_Tool.hxx>
#include <BRepGProp_Face.hxx>
#include <Poly_Triangulation.hxx>
#include <TopLoc_Location.hxx>
#include <vector>

@implementation StepLoader

+ (nullable SCNNode *)nodeFromShape:(const TopoDS_Shape &)shape
                          colorTool:(const Handle(XCAFDoc_ColorTool) &)colorTool
                       defaultColor:(NSColor *)defaultColor {
    if (shape.IsNull()) return nil;

    BRepMesh_IncrementalMesh mesher(shape, 0.05);
    mesher.Perform();

    SCNNode *partNode = [SCNNode node];

    for (TopExp_Explorer explorer(shape, TopAbs_FACE); explorer.More(); explorer.Next()) {
        const TopoDS_Face& face = TopoDS::Face(explorer.Current());
        TopLoc_Location location;
        Handle(Poly_Triangulation) triangulation = BRep_Tool::Triangulation(face, location);

        if (triangulation.IsNull()) continue;

        NSColor *faceColor = defaultColor;
        Quantity_Color qColor;
        if (colorTool->GetColor(face, XCAFDoc_ColorSurf, qColor) ||
            colorTool->GetColor(face, XCAFDoc_ColorGen, qColor)) {
            faceColor = [NSColor colorWithRed:qColor.Red() green:qColor.Green() blue:qColor.Blue() alpha:1.0];
        }

        std::vector<SCNVector3> vertices;
        std::vector<SCNVector3> normals;
        std::vector<int32_t> indices;

        gp_Trsf transform = location.Transformation();
        bool isReversed = (face.Orientation() == TopAbs_REVERSED);
        BRepGProp_Face prop(face);

        for (int i = 1; i <= triangulation->NbNodes(); i++) {
            gp_Pnt pt = triangulation->Node(i).Transformed(transform);
            vertices.push_back(SCNVector3Make(pt.X(), pt.Y(), pt.Z()));

            gp_Pnt p;
            gp_Vec norm;
            if (triangulation->HasUVNodes()) {
                gp_Pnt2d uv = triangulation->UVNode(i);
                prop.Normal(uv.X(), uv.Y(), p, norm);
                if (norm.Magnitude() > 1e-7) {
                    norm.Normalize();
                    if (isReversed) norm.Reverse();
                    norm.Transform(transform);
                } else {
                    norm = gp_Vec(0, 0, 1);
                }
            } else {
                norm = gp_Vec(0, 0, 1);
            }
            normals.push_back(SCNVector3Make(norm.X(), norm.Y(), norm.Z()));
        }

        for (int i = 1; i <= triangulation->NbTriangles(); i++) {
            const Poly_Triangle& tri = triangulation->Triangle(i);
            int n1, n2, n3;
            tri.Get(n1, n2, n3);

            if (isReversed) {
                indices.push_back(n1 - 1);
                indices.push_back(n3 - 1);
                indices.push_back(n2 - 1);
            } else {
                indices.push_back(n1 - 1);
                indices.push_back(n2 - 1);
                indices.push_back(n3 - 1);
            }
        }

        if (vertices.empty()) continue;

        SCNGeometrySource *vertexSource = [SCNGeometrySource geometrySourceWithVertices:vertices.data() count:vertices.size()];
        SCNGeometrySource *normalSource = [SCNGeometrySource geometrySourceWithNormals:normals.data() count:normals.size()];
        NSData *indexData = [NSData dataWithBytes:indices.data() length:indices.size() * sizeof(int32_t)];
        SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indexData
                                                                    primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                                   primitiveCount:indices.size() / 3
                                                                    bytesPerIndex:sizeof(int32_t)];

        SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[vertexSource, normalSource] elements:@[element]];

        SCNMaterial *material = [SCNMaterial material];
        material.diffuse.contents = faceColor;
        material.lightingModelName = SCNLightingModelPhysicallyBased;
        material.doubleSided = YES;
        geometry.materials = @[material];

        [partNode addChildNode:[SCNNode nodeWithGeometry:geometry]];
    }

    return partNode;
}

+ (nullable SCNNode *)loadStepFileAtPath:(NSString *)filePath {
    SCNNode *rootNode = [SCNNode node];
    NSColor *defaultGray = [NSColor systemGrayColor];

    // 1. Попытка чтения через XDE (с поддержкой цветов и дерева сборок)
    Handle(TDocStd_Document) doc = new TDocStd_Document("XmlOcaf");
    STEPCAFControl_Reader reader;
    reader.SetColorMode(true);
    reader.SetNameMode(true);

    if (reader.ReadFile([filePath UTF8String]) == IFSelect_RetDone && reader.Transfer(doc)) {
        Handle(XCAFDoc_ShapeTool) shapeTool = XCAFDoc_DocumentTool::ShapeTool(doc->Main());
        Handle(XCAFDoc_ColorTool) colorTool = XCAFDoc_DocumentTool::ColorTool(doc->Main());

        NCollection_Sequence<TDF_Label> freeShapes;
        shapeTool->GetFreeShapes(freeShapes);

        for (int i = 1; i <= freeShapes.Length(); i++) {
            TDF_Label label = freeShapes.Value(i);
            TopoDS_Shape shape = shapeTool->GetShape(label);

            NSColor *shapeColor = defaultGray;
            Quantity_Color qColor;
            if (colorTool->GetColor(label, XCAFDoc_ColorSurf, qColor) ||
                colorTool->GetColor(label, XCAFDoc_ColorGen, qColor)) {
                shapeColor = [NSColor colorWithRed:qColor.Red() green:qColor.Green() blue:qColor.Blue() alpha:1.0];
            }

            SCNNode *childNode = [self nodeFromShape:shape colorTool:colorTool defaultColor:shapeColor];
            if (childNode && childNode.childNodes.count > 0) {
                [rootNode addChildNode:childNode];
            }
        }
    }
    
    // 2. Резервный парсинг через стандартный STEPControl_Reader (если XDE не нашёл геометрии)
    if (rootNode.childNodes.count == 0) {
        Handle(TDocStd_Document) emptyDoc = new TDocStd_Document("XmlOcaf");
        Handle(XCAFDoc_ColorTool) emptyColorTool = XCAFDoc_DocumentTool::ColorTool(emptyDoc->Main());

        STEPControl_Reader fallbackReader;
        if (fallbackReader.ReadFile([filePath UTF8String]) == IFSelect_RetDone) {
            fallbackReader.TransferRoots();
            TopoDS_Shape oneShape = fallbackReader.OneShape();
            SCNNode *fallbackNode = [self nodeFromShape:oneShape colorTool:emptyColorTool defaultColor:defaultGray];
            if (fallbackNode && fallbackNode.childNodes.count > 0) {
                [rootNode addChildNode:fallbackNode];
            }
        }
    }

    return rootNode.childNodes.count > 0 ? rootNode : nil;
}


@end

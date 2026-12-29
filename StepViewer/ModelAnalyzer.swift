import Foundation
import ModelIO
import SceneKit
import SceneKit.ModelIO
import simd

struct ModelStats {
    let sizeX: Double
    let sizeY: Double
    let sizeZ: Double
    let volumeCm3: Double
    let weightSolidPLA: Double
    let weightInfill20: Double

    var formattedDescription: String {
        String(
            format:
                "Dimensions: %.2f × %.2f × %.2f mm\nVolume: %.2f cm³\nWeight (100%% PLA): %.1f g\nEst. Print (~20%% infill): ~%.1f g",
            sizeX, sizeY, sizeZ,
            volumeCm3,
            weightSolidPLA,
            weightInfill20
        )
    }
}

struct LoadedModel {
    let node: SCNNode
    let precomputedBounds: (min: SCNVector3, max: SCNVector3)?
    let precomputedStats: ModelStats?
}

enum ActiveTaskTracker {
    static let group = DispatchGroup()
}

enum ModelAnalyzer {
    static func loadModel(
            from url: URL,
            highQuality: Bool = false,
            progressHandler: ((Double, String) -> Void)? = nil,
            shouldCancel: (() -> Bool)? = nil
        ) -> LoadedModel? {
            let ext = url.pathExtension.lowercased()
            switch ext {
            case "step", "stp", "igs", "iges", "brep":
                ActiveTaskTracker.group.enter()
                defer { ActiveTaskTracker.group.leave() }

                guard
                    let res = StepLoader.loadStepFile(
                        atPath: url.path,
                        highQuality: highQuality,
                        progressHandler: progressHandler,
                        shouldCancel: shouldCancel
                    )
                else {
                    return nil    

                }
            let sizeX = Double(res.maxBounds.x - res.minBounds.x)
            let sizeY = Double(res.maxBounds.y - res.minBounds.y)
            let sizeZ = Double(res.maxBounds.z - res.minBounds.z)
            let volumeCm3 = res.volumeMm3 / 1000.0
            let stats = ModelStats(
                sizeX: sizeX,
                sizeY: sizeY,
                sizeZ: sizeZ,
                volumeCm3: volumeCm3,
                weightSolidPLA: volumeCm3 * 1.24,
                weightInfill20: volumeCm3 * 0.35
            )
            return LoadedModel(
                node: res.node,
                precomputedBounds: (res.minBounds, res.maxBounds),
                precomputedStats: stats
            )

        default:
                StepLoader.clearCache()
            if shouldCancel?() == true { return nil }
            progressHandler?(0.2, "Reading file...")
            guard let node = loadNode(from: url) else { return nil }
            if shouldCancel?() == true { return nil }
            progressHandler?(0.85, "Calculating dimensions...")
            let bounds = computeWorldBounds(for: node)
            let stats = calculateStats(for: node, precomputedBounds: bounds)
            progressHandler?(1.0, "Done")
            return LoadedModel(
                node: node, precomputedBounds: bounds, precomputedStats: stats)
        }
    }

    static func loadNode(from url: URL) -> SCNNode? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "step", "stp", "igs", "iges", "brep":
            return StepLoader.loadStepFile(
                atPath: url.path, progressHandler: nil)?.node

        case "dae":
 
            guard let daeScene = try? SCNScene(url: url, options: [
                .checkConsistency: false,
                .flattenScene: false
            ]) else { return nil }

            let rootNode = SCNNode()
            for child in daeScene.rootNode.childNodes {
 
                if child.camera != nil || child.light != nil { continue }
                rootNode.addChildNode(child.clone())
            }
            return rootNode

        case "stl", "obj", "3ds", "ply":
            let asset = MDLAsset(url: url)
            guard asset.count > 0 else { return nil }
            asset.loadTextures()

            let rootNode = SCNNode()
            for i in 0..<asset.count {
                let childNode = SCNNode(mdlObject: asset.object(at: i))
                rootNode.addChildNode(childNode)
            }

            let lightGray = NSColor(white: 0.94, alpha: 1.0)
            let defaultMat = SCNMaterial()
            defaultMat.diffuse.contents = lightGray
           // defaultMat.lightingModel = .physicallyBased
            defaultMat.roughness.contents = 0.65
            defaultMat.metalness.contents = 0.0
            
            defaultMat.lightingModel = .blinn
            defaultMat.specular.contents = NSColor(white: 0.50, alpha: 1.0)
            defaultMat.shininess = 0.18

            let isColorlessFormat = (ext == "stl" || ext == "ply" || ext == "3ds")

            rootNode.enumerateHierarchy { child, _ in
                guard let geo = child.geometry else { return }

                if isColorlessFormat || geo.materials.isEmpty {
                    geo.materials = [defaultMat]
                } else {
 
                    for m in geo.materials {
                        if m.diffuse.contents == nil {
                            m.diffuse.contents = lightGray
                        } else if let nsColor = m.diffuse.contents as? NSColor,
                                  let rgb = nsColor.usingColorSpace(.sRGB),
                                  rgb.redComponent > 0.95 && rgb.greenComponent > 0.95 && rgb.blueComponent > 0.95 {
                            m.diffuse.contents = lightGray
                        }
                    }
                }
            }
            return rootNode

        case "gcode", "nc", "tap":
            return GCodeLoader.load(from: url)

        case "dxf":
            return DXFLoader.load(from: url)

        case "gbr", "ger", "gtl", "gbl", "gts", "gbs", "gto", "gbo", "drl":
            return GerberLoader.load(from: url)

        case "3mf":
            return ThreeMFLoader.load(from: url)

        case "wrl":
            return VRMLLoader.load(from: url)

        default:
            return nil
        }
    }


    static func computeWorldBounds(for node: SCNNode) -> (
        min: SCNVector3, max: SCNVector3
    ) {
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var minZ = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        var maxZ = -CGFloat.greatestFiniteMagnitude
        var foundGeometry = false

        node.enumerateHierarchy { child, _ in
            guard child.geometry != nil else { return }
            let (localMin, localMax) = child.boundingBox
            if localMin.x == localMax.x && localMin.y == localMax.y
                && localMin.z == localMax.z
            {
                return
            }

            let corners = [
                SCNVector3(localMin.x, localMin.y, localMin.z),
                SCNVector3(localMax.x, localMin.y, localMin.z),
                SCNVector3(localMin.x, localMax.y, localMin.z),
                SCNVector3(localMax.x, localMax.y, localMin.z),
                SCNVector3(localMin.x, localMin.y, localMax.z),
                SCNVector3(localMax.x, localMin.y, localMax.z),
                SCNVector3(localMin.x, localMax.y, localMax.z),
                SCNVector3(localMax.x, localMax.y, localMax.z),
            ]

            for corner in corners {
                let worldCorner = child.convertPosition(corner, to: node)
                minX = Swift.min(minX, worldCorner.x)
                minY = Swift.min(minY, worldCorner.y)
                minZ = Swift.min(minZ, worldCorner.z)
                maxX = Swift.max(maxX, worldCorner.x)
                maxY = Swift.max(maxY, worldCorner.y)
                maxZ = Swift.max(maxZ, worldCorner.z)
                foundGeometry = true
            }
        }

        if !foundGeometry {
            return (SCNVector3(-10, 0, -10), SCNVector3(10, 20, 10))
        }
        return (SCNVector3(minX, minY, minZ), SCNVector3(maxX, maxY, maxZ))
    }

    static func calculateStats(
        for rootNode: SCNNode,
        precomputedBounds: (min: SCNVector3, max: SCNVector3)? = nil
    ) -> ModelStats {
        let (minVec, maxVec) =
            precomputedBounds ?? computeWorldBounds(for: rootNode)
        let sizeX = Double(maxVec.x - minVec.x)
        let sizeY = Double(maxVec.y - minVec.y)
        let sizeZ = Double(maxVec.z - minVec.z)

        var totalVolumeMm3: Double = 0.0
        let rootInvTransform = simd_inverse(rootNode.simdWorldTransform)

        rootNode.enumerateHierarchy { child, _ in
            guard let geometry = child.geometry,
                let vertexSource = geometry.sources(for: .vertex).first
            else { return }

            let triangleElements = geometry.elements.filter {
                $0.primitiveType == .triangles
            }
            guard !triangleElements.isEmpty else { return }

            let stride = vertexSource.dataStride
            let offset = vertexSource.dataOffset
            guard vertexSource.componentsPerVector >= 3,
                vertexSource.bytesPerComponent == 4
            else { return }

            let toRootMatrix = simd_mul(
                rootInvTransform, child.simdWorldTransform)

            var vertices: [SIMD3<Double>] = []
            vertices.reserveCapacity(vertexSource.vectorCount)

            vertexSource.data.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else { return }
                for i in 0..<vertexSource.vectorCount {
                    let ptr = baseAddress.advanced(by: i * stride + offset)
                        .assumingMemoryBound(to: Float.self)
                    let localPos = SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1.0)
                    let worldPos = simd_mul(toRootMatrix, localPos)
                    vertices.append(
                        SIMD3<Double>(
                            Double(worldPos.x), Double(worldPos.y),
                            Double(worldPos.z)))
                }
            }

            for element in triangleElements {
                let bytesPerIndex = element.bytesPerIndex
                element.data.withUnsafeBytes { indexBuffer in
                    guard let idxBase = indexBuffer.baseAddress else { return }

                    func readIndex(_ pos: Int) -> Int {
                        if bytesPerIndex == 2 {
                            return Int(
                                idxBase.advanced(by: pos * 2)
                                    .assumingMemoryBound(to: UInt16.self)
                                    .pointee)
                        } else {
                            return Int(
                                idxBase.advanced(by: pos * 4)
                                    .assumingMemoryBound(to: UInt32.self)
                                    .pointee)
                        }
                    }

                    for t in 0..<element.primitiveCount {
                        let i0 = readIndex(t * 3)
                        let i1 = readIndex(t * 3 + 1)
                        let i2 = readIndex(t * 3 + 2)
                        guard i0 < vertices.count, i1 < vertices.count,
                            i2 < vertices.count
                        else { continue }

                        let v0 = vertices[i0]
                        let v1 = vertices[i1]
                        let v2 = vertices[i2]

                        let cross = SIMD3<Double>(
                            v1.y * v2.z - v1.z * v2.y,
                            v1.z * v2.x - v1.x * v2.z,
                            v1.x * v2.y - v1.y * v2.x
                        )
                        totalVolumeMm3 +=
                            (v0.x * cross.x + v0.y * cross.y + v0.z * cross.z)
                            / 6.0
                    }
                }
            }
        }

        let volumeCm3 = abs(totalVolumeMm3) / 1000.0
        return ModelStats(
            sizeX: sizeX,
            sizeY: sizeY,
            sizeZ: sizeZ,
            volumeCm3: volumeCm3,
            weightSolidPLA: volumeCm3 * 1.24,
            weightInfill20: volumeCm3 * 0.35
        )
    }
}

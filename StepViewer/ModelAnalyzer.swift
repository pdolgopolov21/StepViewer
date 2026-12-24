      

import Foundation
import SceneKit
import SceneKit.ModelIO
import ModelIO

struct ModelStats {
    let sizeX: Double
    let sizeY: Double
    let sizeZ: Double
    let volumeCm3: Double
    let weightSolidPLA: Double
    let weightInfill20: Double

    var formattedDescription: String {
        String(
            format: "Dimensions: %.2f × %.2f × %.2f mm\nVolume: %.2f cm³\nWeight (100%% PLA): %.1f g\nEst. Print (~20%% infill): ~%.1f g",
            sizeX, sizeY, sizeZ,
            volumeCm3,
            weightSolidPLA,
            weightInfill20
        )
    }
}

enum ModelAnalyzer {
    static func loadNode(from url: URL) -> SCNNode? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "step", "stp":
            return StepLoader.loadStepFile(atPath: url.path)

        case "stl", "obj":
            let asset = MDLAsset(url: url)
            guard asset.count > 0 else { return nil }
            asset.loadTextures()
            let node = SCNNode(mdlObject: asset.object(at: 0))
            node.enumerateChildNodes { child, _ in
                if let geo = child.geometry, geo.materials.isEmpty {
                    let mat = SCNMaterial()
                    mat.diffuse.contents = NSColor.systemGray
                    mat.lightingModel = .physicallyBased
                    geo.materials = [mat]
                }
            }
            return node

        case "gcode", "nc", "tap":
            return GCodeLoader.load(from: url)

        case "dxf":
            return DXFLoader.load(from: url)

        case "gbr", "ger", "gtl", "gbl", "gts", "gbs", "gto", "gbo", "drl":
            return GerberLoader.load(from: url)

        default:
            return nil
        }
    }


    static func computeWorldBounds(for node: SCNNode) -> (min: SCNVector3, max: SCNVector3) {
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
            if localMin.x == localMax.x && localMin.y == localMax.y && localMin.z == localMax.z { return }

            let corners = [
                SCNVector3(localMin.x, localMin.y, localMin.z),
                SCNVector3(localMax.x, localMin.y, localMin.z),
                SCNVector3(localMin.x, localMax.y, localMin.z),
                SCNVector3(localMax.x, localMax.y, localMin.z),
                SCNVector3(localMin.x, localMin.y, localMax.z),
                SCNVector3(localMax.x, localMin.y, localMax.z),
                SCNVector3(localMin.x, localMax.y, localMax.z),
                SCNVector3(localMax.x, localMax.y, localMax.z)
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

    static func calculateStats(for rootNode: SCNNode) -> ModelStats {
        let (minVec, maxVec) = computeWorldBounds(for: rootNode)
        let sizeX = Double(maxVec.x - minVec.x)
        let sizeY = Double(maxVec.y - minVec.y)
        let sizeZ = Double(maxVec.z - minVec.z)

        var totalVolumeMm3: Double = 0.0

        rootNode.enumerateHierarchy { child, _ in
            guard let geometry = child.geometry,
                  let vertexSource = geometry.sources(for: .vertex).first else { return }

            let stride = vertexSource.dataStride
            let offset = vertexSource.dataOffset
            guard vertexSource.componentsPerVector >= 3, vertexSource.bytesPerComponent == 4 else { return }

            var vertices: [SIMD3<Double>] = []
            vertices.reserveCapacity(vertexSource.vectorCount)

            vertexSource.data.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else { return }
                for i in 0..<vertexSource.vectorCount {
                    let ptr = baseAddress.advanced(by: i * stride + offset).assumingMemoryBound(to: Float.self)
                    let localPos = SCNVector3(CGFloat(ptr[0]), CGFloat(ptr[1]), CGFloat(ptr[2]))
                    let worldPos = child.convertPosition(localPos, to: rootNode)
                    vertices.append(SIMD3<Double>(Double(worldPos.x), Double(worldPos.y), Double(worldPos.z)))
                }
            }

            for element in geometry.elements where element.primitiveType == .triangles {
                let bytesPerIndex = element.bytesPerIndex
                element.data.withUnsafeBytes { indexBuffer in
                    guard let idxBase = indexBuffer.baseAddress else { return }

                    func readIndex(_ pos: Int) -> Int {
                        if bytesPerIndex == 2 {
                            return Int(idxBase.advanced(by: pos * 2).assumingMemoryBound(to: UInt16.self).pointee)
                        } else {
                            return Int(idxBase.advanced(by: pos * 4).assumingMemoryBound(to: UInt32.self).pointee)
                        }
                    }

                    for t in 0..<element.primitiveCount {
                        let i0 = readIndex(t * 3)
                        let i1 = readIndex(t * 3 + 1)
                        let i2 = readIndex(t * 3 + 2)
                        guard i0 < vertices.count, i1 < vertices.count, i2 < vertices.count else { continue }

                        let v0 = vertices[i0]
                        let v1 = vertices[i1]
                        let v2 = vertices[i2]

                        let cross = SIMD3<Double>(
                            v1.y * v2.z - v1.z * v2.y,
                            v1.z * v2.x - v1.x * v2.z,
                            v1.x * v2.y - v1.y * v2.x
                        )
                        totalVolumeMm3 += (v0.x * cross.x + v0.y * cross.y + v0.z * cross.z) / 6.0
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

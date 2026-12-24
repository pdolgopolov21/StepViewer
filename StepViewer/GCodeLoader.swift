      

import Foundation
import SceneKit

enum GCodeLoader {
    static func load(from url: URL) -> SCNNode? {

        let content: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            content = utf8
        } else if let latin1 = try? String(contentsOf: url, encoding: .isoLatin1) {
            content = latin1
        } else {
            return nil
        }


        let rootNode = SCNNode()
        rootNode.name = "GCodeRoot"

        var curX: Float = 0, curY: Float = 0, curZ: Float = 0, curE: Float = 0
        var isAbsoluteXYZ = true
        var isAbsoluteE = true 
        var extrudeVertices: [SCNVector3] = []
        var extrudeIndices: [Int32] = []
        var travelVertices: [SCNVector3] = []
        var travelIndices: [Int32] = []

        var layerIndex = 0
        var lastLayerZ: Float = -1

        func flushLayer() {
            guard !extrudeVertices.isEmpty || !travelVertices.isEmpty else { return }
            let layerNode = SCNNode()
            layerNode.name = "Layer_\(layerIndex)"

            if !extrudeVertices.isEmpty {
                let src = SCNGeometrySource(vertices: extrudeVertices)
                let el = SCNGeometryElement(indices: extrudeIndices, primitiveType: .line)
                let geo = SCNGeometry(sources: [src], elements: [el])
                let mat = SCNMaterial()
                mat.diffuse.contents = NSColor(red: 0.0, green: 0.75, blue: 0.95, alpha: 1.0)
                mat.lightingModel = .constant
                geo.materials = [mat]
                layerNode.addChildNode(SCNNode(geometry: geo))
            }

            if !travelVertices.isEmpty {
                let src = SCNGeometrySource(vertices: travelVertices)
                let el = SCNGeometryElement(indices: travelIndices, primitiveType: .line)
                let geo = SCNGeometry(sources: [src], elements: [el])
                let mat = SCNMaterial()
                mat.diffuse.contents = NSColor.systemGray.withAlphaComponent(0.25)
                mat.lightingModel = .constant
                geo.materials = [mat]
                layerNode.addChildNode(SCNNode(geometry: geo))
            }

            rootNode.addChildNode(layerNode)
            extrudeVertices.removeAll(keepingCapacity: true)
            extrudeIndices.removeAll(keepingCapacity: true)
            travelVertices.removeAll(keepingCapacity: true)
            travelIndices.removeAll(keepingCapacity: true)
            layerIndex += 1
        }

        content.enumerateLines { rawLine, _ in 
            var line = rawLine
            if let semiIdx = line.firstIndex(of: ";") {
                line = String(line[..<semiIdx])
            }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }

            let tokens = line.split(whereSeparator: { $0.isWhitespace })
            guard let first = tokens.first else { return }
            let cmd = first.uppercased()

            if cmd == "G90" { isAbsoluteXYZ = true; return }
            if cmd == "G91" { isAbsoluteXYZ = false; return }
            if cmd == "M82" { isAbsoluteE = true; return }
            if cmd == "M83" { isAbsoluteE = false; return }

            if cmd == "G92" {
                for token in tokens.dropFirst() {
                    let up = token.uppercased()
                    guard let val = Float(up.dropFirst()) else { continue }
                    if up.hasPrefix("X") { curX = val }
                    else if up.hasPrefix("Y") { curY = val }
                    else if up.hasPrefix("Z") { curZ = val }
                    else if up.hasPrefix("E") { curE = val }
                }
                return
            }

            guard cmd == "G0" || cmd == "G1" else { return }

            var nextX = curX, nextY = curY, nextZ = curZ, nextE = curE
            var hasE = false

            for token in tokens.dropFirst() {
                let up = token.uppercased()
                guard let val = Float(up.dropFirst()) else { continue }
                if up.hasPrefix("X") { nextX = isAbsoluteXYZ ? val : curX + val }
                else if up.hasPrefix("Y") { nextY = isAbsoluteXYZ ? val : curY + val }
                else if up.hasPrefix("Z") { nextZ = isAbsoluteXYZ ? val : curZ + val }
                else if up.hasPrefix("E") {
                    hasE = true
                    nextE = isAbsoluteE ? val : curE + val
                }
            } 
            let p1 = SCNVector3(curX, curZ, -curY)
            let p2 = SCNVector3(nextX, nextZ, -nextY)

            let deltaE = nextE - curE
            let isExtruding = (cmd == "G1") && hasE && (deltaE > 0.00001)

            if isExtruding {
                if abs(nextZ - lastLayerZ) > 0.01 {
                    flushLayer()
                    lastLayerZ = nextZ
                }
                let idx = Int32(extrudeVertices.count)
                extrudeVertices.append(p1)
                extrudeVertices.append(p2)
                extrudeIndices.append(contentsOf: [idx, idx + 1])
            } else if curX != nextX || curY != nextY || curZ != nextZ {
                let idx = Int32(travelVertices.count)
                travelVertices.append(p1)
                travelVertices.append(p2)
                travelIndices.append(contentsOf: [idx, idx + 1])
            }

            curX = nextX; curY = nextY; curZ = nextZ; curE = nextE
        }

        flushLayer()
        return rootNode.childNodes.isEmpty ? nil : rootNode
    }
}

      

import Foundation
import SceneKit

enum GerberLoader {
    static func load(from url: URL) -> SCNNode? {
        guard let content = try? String(contentsOf: url, encoding: .utf8)
                ?? String(contentsOf: url, encoding: .ascii) else {
            return nil
        }

        let ext = url.pathExtension.lowercased()
        if ext == "drl" {
            return parseExcellonDrill(content: content)
        } else {
            return parseGerberRS274X(content: content)
        }
    }

    private static func parseGerberRS274X(content: String) -> SCNNode? {
        var intDigits = 2
        var decDigits = 4
        var isMillimeters = true 
        if let fsRange = content.range(of: #"FS[LT][AI]X(\d)(\d)Y\d\d"#, options: .regularExpression) {
            let fsStr = String(content[fsRange])
            let digits = fsStr.compactMap { $0.wholeNumberValue }
            if digits.count >= 2 {
                intDigits = digits[0]
                decDigits = digits[1]
            }
        }
        if content.contains("%MOIN*%") { isMillimeters = false }

        let scale: Float = (isMillimeters ? 1.0 : 25.4) / pow(10.0, Float(decDigits))
        _ = intDigits

        var curX: Float = 0, curY: Float = 0
        var trackVertices: [SCNVector3] = []
        var trackIndices: [Int32] = []
        var flashPoints: [SCNVector3] = [] 
        let blocks = content.components(separatedBy: "*")
        for rawBlock in blocks {
            let block = rawBlock.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !block.isEmpty, !block.hasPrefix("%"), !block.hasPrefix("G04") else { continue }

            var nextX = curX
            var nextY = curY
            var dCode = 0

            if let xMatch = block.range(of: #"X[-+]?\d+"#, options: .regularExpression) {
                let numStr = block[xMatch].dropFirst()
                if let val = Float(numStr) { nextX = val * scale }
            }
            if let yMatch = block.range(of: #"Y[-+]?\d+"#, options: .regularExpression) {
                let numStr = block[yMatch].dropFirst()
                if let val = Float(numStr) { nextY = val * scale }
            }
            if let dMatch = block.range(of: #"D0[123]"#, options: .regularExpression) {
                dCode = Int(block[dMatch].dropFirst()) ?? 0
            }

            if dCode == 1 { 
                let idx = Int32(trackVertices.count)
                trackVertices.append(SCNVector3(curX, 0, -curY))
                trackVertices.append(SCNVector3(nextX, 0, -nextY))
                trackIndices.append(contentsOf: [idx, idx + 1])
            } else if dCode == 3 { 
                flashPoints.append(SCNVector3(nextX, 0, -nextY))
            }

            curX = nextX
            curY = nextY
        }

        let rootNode = SCNNode()

        if !trackVertices.isEmpty {
            let src = SCNGeometrySource(vertices: trackVertices)
            let el = SCNGeometryElement(indices: trackIndices, primitiveType: .line)
            let geo = SCNGeometry(sources: [src], elements: [el])
            let mat = SCNMaterial()
            mat.diffuse.contents = NSColor.systemGreen
            mat.lightingModel = .constant
            geo.materials = [mat]
            rootNode.addChildNode(SCNNode(geometry: geo))
        }

        if !flashPoints.isEmpty {
            var padVertices: [SCNVector3] = []
            var padIndices: [Int32] = []
            let padRadius: CGFloat = 0.4
            for pt in flashPoints {
                for s in 0..<12 {
                    let a1 = CGFloat(s) / 12.0 * 2 * .pi
                    let a2 = CGFloat(s + 1) / 12.0 * 2 * .pi
                    let idx = Int32(padVertices.count)
                    padVertices.append(SCNVector3(pt.x + cos(a1) * padRadius, 0.01, pt.z + sin(a1) * padRadius))
                    padVertices.append(SCNVector3(pt.x + cos(a2) * padRadius, 0.01, pt.z + sin(a2) * padRadius))
                    padIndices.append(contentsOf: [idx, idx + 1])
                }
            }

            let src = SCNGeometrySource(vertices: padVertices)
            let el = SCNGeometryElement(indices: padIndices, primitiveType: .line)
            let geo = SCNGeometry(sources: [src], elements: [el])
            let mat = SCNMaterial()
            mat.diffuse.contents = NSColor.systemYellow
            mat.lightingModel = .constant
            geo.materials = [mat]
            rootNode.addChildNode(SCNNode(geometry: geo))
        }

        return rootNode.childNodes.isEmpty ? nil : rootNode
    }

    private static func parseExcellonDrill(content: String) -> SCNNode? {
        var isMetric = true
        if content.contains("INCH") { isMetric = false }

        var holes: [SCNVector3] = []
        let lines = content.components(separatedBy: .newlines)

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("X") else { continue }

            var xVal: Float?
            var yVal: Float?

            if let xMatch = line.range(of: #"X[-+]?\d*\.?\d+"#, options: .regularExpression) {
                xVal = Float(line[xMatch].dropFirst())
            }
            if let yMatch = line.range(of: #"Y[-+]?\d*\.?\d+"#, options: .regularExpression) {
                yVal = Float(line[yMatch].dropFirst())
            }

            if var x = xVal, var y = yVal { 
                if !line.contains(".") {
                    x *= isMetric ? 0.001 : 0.0001
                    y *= isMetric ? 0.001 : 0.0001
                }
                if !isMetric {
                    x *= 25.4
                    y *= 25.4
                }
                holes.append(SCNVector3(x, 0, -y))
            }
        }

        guard !holes.isEmpty else { return nil }

        var vertices: [SCNVector3] = []
        var indices: [Int32] = []
        let r: CGFloat = 0.4

        for pt in holes {
            for s in 0..<16 {
                let a1 = CGFloat(s) / 16.0 * 2 * .pi
                let a2 = CGFloat(s + 1) / 16.0 * 2 * .pi
                let idx = Int32(vertices.count)
                vertices.append(SCNVector3(pt.x + cos(a1) * r, 0, pt.z + sin(a1) * r))
                vertices.append(SCNVector3(pt.x + cos(a2) * r, 0, pt.z + sin(a2) * r))
                indices.append(contentsOf: [idx, idx + 1])
            }
        }

        let src = SCNGeometrySource(vertices: vertices)
        let el = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geo = SCNGeometry(sources: [src], elements: [el])
        let mat = SCNMaterial()
        mat.diffuse.contents = NSColor.systemOrange
        mat.lightingModel = .constant
        geo.materials = [mat]

        return SCNNode(geometry: geo)
    }
}

import Foundation
import SceneKit

enum GerberLoader {
    static func load(from url: URL) -> SCNNode? {
        guard let content = (try? String(contentsOf: url, encoding: .utf8))
                        ?? (try? String(contentsOf: url, encoding: .ascii)) else {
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
        var decDigits = 4
        var isMillimeters = true

        if let fsRange = content.range(
            of: #"FS[LT][AI]X(\d)(\d)Y\d\d"#, options: .regularExpression)
        {
            let fsStr = String(content[fsRange])
            let digits = fsStr.compactMap { $0.wholeNumberValue }
            if digits.count >= 2 {
                decDigits = digits[1]
            }
        }
        if content.contains("%MOIN*%") { isMillimeters = false }

        let scale: Float =
            (isMillimeters ? 1.0 : 25.4) / pow(10.0, Float(decDigits))

        var curX: Float = 0
        var curY: Float = 0
        var trackVertices: [SCNVector3] = []
        var trackIndices: [Int32] = []
        var flashPoints: [SCNVector3] = []

for rawBlock in content.split(separator: "*") {
            let block = rawBlock.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !block.isEmpty, !block.hasPrefix("%"), !block.hasPrefix("G04")
            else { continue }

            var nextX = curX
            var nextY = curY
            var dCode = 0

var idx = block.startIndex
            while idx < block.endIndex {
                let ch = block[idx]
                let nextIdx = block.index(after: idx)
                if ch == "X" || ch == "Y" || ch == "D" {
                    var numEnd = nextIdx
                    if numEnd < block.endIndex
                        && (block[numEnd] == "-" || block[numEnd] == "+")
                    {
                        numEnd = block.index(after: numEnd)
                    }
                    while numEnd < block.endIndex && block[numEnd].isNumber {
                        numEnd = block.index(after: numEnd)
                    }
                    let numSub = block[nextIdx..<numEnd]
                    if ch == "X", let val = Float(numSub) {
                        nextX = val * scale
                    } else if ch == "Y", let val = Float(numSub) {
                        nextY = val * scale
                    } else if ch == "D", let code = Int(numSub),
                        (1...3).contains(code)
                    {
                        dCode = code
                    }
                    idx = numEnd
                } else {
                    idx = nextIdx
                }
            }

            if dCode == 1 {
                let vIdx = Int32(trackVertices.count)
                trackVertices.append(SCNVector3(curX, 0, -curY))
                trackVertices.append(SCNVector3(nextX, 0, -nextY))
                trackIndices.append(contentsOf: [vIdx, vIdx + 1])
            } else if dCode == 3 {
                flashPoints.append(SCNVector3(nextX, 0, -nextY))
            }

            curX = nextX
            curY = nextY
        }

        let rootNode = SCNNode()

        if !trackVertices.isEmpty {
            let src = SCNGeometrySource(vertices: trackVertices)
            let el = SCNGeometryElement(
                indices: trackIndices, primitiveType: .line)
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
            padVertices.reserveCapacity(flashPoints.count * 24)
            padIndices.reserveCapacity(flashPoints.count * 24)

            let padRadius: CGFloat = 0.4
            for pt in flashPoints {
                for s in 0..<12 {
                    let a1 = CGFloat(s) / 12.0 * 2 * .pi
                    let a2 = CGFloat(s + 1) / 12.0 * 2 * .pi
                    let vIdx = Int32(padVertices.count)
                    padVertices.append(
                        SCNVector3(
                            pt.x + cos(a1) * padRadius, 0.01,
                            pt.z + sin(a1) * padRadius))
                    padVertices.append(
                        SCNVector3(
                            pt.x + cos(a2) * padRadius, 0.01,
                            pt.z + sin(a2) * padRadius))
                    padIndices.append(contentsOf: [vIdx, vIdx + 1])
                }
            }

            let src = SCNGeometrySource(vertices: padVertices)
            let el = SCNGeometryElement(
                indices: padIndices, primitiveType: .line)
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

        content.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("X") else { return }

            var xVal: Float?
            var yVal: Float?

            var idx = line.startIndex
            while idx < line.endIndex {
                let ch = line[idx]
                let nextIdx = line.index(after: idx)
                if ch == "X" || ch == "Y" {
                    var numEnd = nextIdx
                    if numEnd < line.endIndex
                        && (line[numEnd] == "-" || line[numEnd] == "+")
                    {
                        numEnd = line.index(after: numEnd)
                    }
                    while numEnd < line.endIndex
                        && (line[numEnd].isNumber || line[numEnd] == ".")
                    {
                        numEnd = line.index(after: numEnd)
                    }
                    let numSub = line[nextIdx..<numEnd]
                    if ch == "X" {
                        xVal = Float(numSub)
                    } else if ch == "Y" {
                        yVal = Float(numSub)
                    }
                    idx = numEnd
                } else {
                    idx = nextIdx
                }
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
        vertices.reserveCapacity(holes.count * 32)
        indices.reserveCapacity(holes.count * 32)
        let r: CGFloat = 0.4

        for pt in holes {
            for s in 0..<16 {
                let a1 = CGFloat(s) / 16.0 * 2 * .pi
                let a2 = CGFloat(s + 1) / 16.0 * 2 * .pi
                let vIdx = Int32(vertices.count)
                vertices.append(
                    SCNVector3(pt.x + cos(a1) * r, 0, pt.z + sin(a1) * r))
                vertices.append(
                    SCNVector3(pt.x + cos(a2) * r, 0, pt.z + sin(a2) * r))
                indices.append(contentsOf: [vIdx, vIdx + 1])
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

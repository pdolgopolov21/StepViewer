import Foundation
import SceneKit

enum VRMLLoader {
    static func load(
        from url: URL,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) -> SCNNode? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              !data.isEmpty
        else { return nil }

        let baseDirectory = url.deletingLastPathComponent()
        let root = SCNNode()
        root.name = "VRMLRoot"

        data.withUnsafeBytes { rawBuffer in
            guard let ptr = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuffer.count
            var idx = 0
            var lastReportedPct = -1

            @inline(__always)
            func reportProgress() {
                let pct = Int((Double(idx) / Double(max(1, count))) * 100.0)
                if pct - lastReportedPct >= 5 {
                    lastReportedPct = pct
                    progressHandler?(0.2 + 0.65 * (Double(idx) / Double(count)), "Parsing VRML (\(pct)%)...")
                }
            }

            @inline(__always)
            func skipWhitespaceAndComments() {
                while idx < count {
                    let b = ptr[idx]
                    if b <= 32 || b == 44 { // пробелы, переносы, запятые
                        idx += 1
                    } else if b == 35 { // '#' комментарий до конца строки
                        while idx < count && ptr[idx] != 10 && ptr[idx] != 13 { idx += 1 }
                    } else {
                        break
                    }
                }
            }

            @inline(__always)
            func readIdentifier() -> String? {
                skipWhitespaceAndComments()
                guard idx < count else { return nil }
                let start = idx
                let b0 = ptr[idx]
                if b0 == 123 || b0 == 125 || b0 == 91 || b0 == 93 || b0 == 34 { // { } [ ] "
                    idx += 1
                    return String(bytes: UnsafeBufferPointer(start: ptr + start, count: 1), encoding: .utf8)
                }
                while idx < count {
                    let b = ptr[idx]
                    if b <= 32 || b == 44 || b == 35 || b == 123 || b == 125 || b == 91 || b == 93 || b == 34 {
                        break
                    }
                    idx += 1
                }
                return String(bytes: UnsafeBufferPointer(start: ptr + start, count: idx - start), encoding: .utf8)
            }

            @inline(__always)
            func readQuotedString() -> String? {
                skipWhitespaceAndComments()
                guard idx < count, ptr[idx] == 34 else { return readIdentifier() }
                idx += 1
                let start = idx
                while idx < count && ptr[idx] != 34 { idx += 1 }
                let str = String(bytes: UnsafeBufferPointer(start: ptr + start, count: idx - start), encoding: .utf8)
                if idx < count && ptr[idx] == 34 { idx += 1 }
                return str
            }

            @inline(__always)
            func parseFloatFast() -> Float? {
                skipWhitespaceAndComments()
                guard idx < count else { return nil }
                var sign: Float = 1.0
                if ptr[idx] == 45 { sign = -1.0; idx += 1 }
                else if ptr[idx] == 43 { idx += 1 }

                var intPart: Float = 0
                var hasDigits = false
                while idx < count {
                    let b = ptr[idx]
                    if b >= 48 && b <= 57 {
                        intPart = intPart * 10.0 + Float(b - 48)
                        hasDigits = true
                        idx += 1
                    } else { break }
                }
                var fracPart: Float = 0
                var div: Float = 1.0
                if idx < count && ptr[idx] == 46 {
                    idx += 1
                    while idx < count {
                        let b = ptr[idx]
                        if b >= 48 && b <= 57 {
                            fracPart = fracPart * 10.0 + Float(b - 48)
                            div *= 10.0
                            hasDigits = true
                            idx += 1
                        } else { break }
                    }
                }
                guard hasDigits else { return nil }
                var val = sign * (intPart + fracPart / div)
                if idx < count && (ptr[idx] == 69 || ptr[idx] == 101) {
                    idx += 1
                    var expSign: Float = 1.0
                    if idx < count && ptr[idx] == 45 { expSign = -1.0; idx += 1 }
                    else if idx < count && ptr[idx] == 43 { idx += 1 }
                    var expVal: Float = 0
                    while idx < count && ptr[idx] >= 48 && ptr[idx] <= 57 {
                        expVal = expVal * 10.0 + Float(ptr[idx] - 48)
                        idx += 1
                    }
                    val *= powf(10.0, expSign * expVal)
                }
                return val
            }

            @inline(__always)
            func parseIntFast() -> Int32? {
                skipWhitespaceAndComments()
                guard idx < count else { return nil }
                var sign: Int32 = 1
                if ptr[idx] == 45 { sign = -1; idx += 1 }
                else if ptr[idx] == 43 { idx += 1 }
                var val: Int32 = 0
                var hasDigits = false
                while idx < count {
                    let b = ptr[idx]
                    if b >= 48 && b <= 57 {
                        val = val * 10 + Int32(b - 48)
                        hasDigits = true
                        idx += 1
                    } else { break }
                }
                return hasDigits ? (sign * val) : nil
            }

            func readFloatArray() -> [Float] {
                var arr: [Float] = []
                arr.reserveCapacity(4096)
                skipWhitespaceAndComments()
                if idx < count && ptr[idx] == 91 { // '['
                    idx += 1
                    while idx < count {
                        skipWhitespaceAndComments()
                        if idx < count && ptr[idx] == 93 { idx += 1; break }
                        if let f = parseFloatFast() {
                            arr.append(f)
                        } else {
                            idx += 1
                        }
                        if arr.count % 16384 == 0 {
                            if shouldCancel?() == true { return [] }
                            reportProgress()
                        }
                    }
                } else if let f = parseFloatFast() {
                    arr.append(f)
                }
                return arr
            }

            func readIntArray() -> [Int32] {
                var arr: [Int32] = []
                arr.reserveCapacity(4096)
                skipWhitespaceAndComments()
                if idx < count && ptr[idx] == 91 { // '['
                    idx += 1
                    while idx < count {
                        skipWhitespaceAndComments()
                        if idx < count && ptr[idx] == 93 { idx += 1; break }
                        if let v = parseIntFast() {
                            arr.append(v)
                        } else {
                            idx += 1
                        }
                        if arr.count % 16384 == 0 {
                            if shouldCancel?() == true { return [] }
                            reportProgress()
                        }
                    }
                } else if let v = parseIntFast() {
                    arr.append(v)
                }
                return arr
            }

            func parseShape() -> SCNNode? {
                skipWhitespaceAndComments()
                guard idx < count, ptr[idx] == 123 else { return nil } // '{'
                idx += 1

                var diffuseColor = NSColor(srgbRed: 0.75, green: 0.75, blue: 0.78, alpha: 1.0)
                var transparency: CGFloat = 0.0
                var textureImage: NSImage? = nil

                var points: [SCNVector3] = []
                var coordIndices: [Int32] = []
                var texCoords: [CGPoint] = []
                var texCoordIndices: [Int32] = []
                var colors: [SCNVector3] = []
                var colorIndices: [Int32] = []
                var colorPerVertex = true
                var inTexCoordBlock = false

                var depth = 1
                while idx < count && depth > 0 {
                    if shouldCancel?() == true { return nil }
                    guard let tok = readIdentifier() else { break }
                    if tok == "{" { depth += 1; continue }
                    if tok == "}" {
                        depth -= 1
                        inTexCoordBlock = false
                        continue
                    }

                    switch tok {
                    case "diffuseColor":
                        if let r = parseFloatFast(), let g = parseFloatFast(), let b = parseFloatFast() {
                            diffuseColor = NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0)
                        }
                    case "transparency":
                        if let t = parseFloatFast() { transparency = CGFloat(t) }
                    case "url":
                        skipWhitespaceAndComments()
                        var urls: [String] = []
                        if idx < count && ptr[idx] == 91 {
                            idx += 1
                            while idx < count {
                                skipWhitespaceAndComments()
                                if idx < count && ptr[idx] == 93 { idx += 1; break }
                                if let s = readQuotedString() { urls.append(s) }
                            }
                            } else if let s = readQuotedString() {
                            urls.append(s)
                            }
                            for fileName in urls {
                            let clean = fileName.replacingOccurrences(of: "\\", with: "/")
                            let directURL = baseDirectory.appendingPathComponent(clean)
                            if let img = NSImage(contentsOf: directURL) {
                            textureImage = img; break
                            }
                            let fallbackURL = baseDirectory.appendingPathComponent((clean as NSString).lastPathComponent)
                            if let img = NSImage(contentsOf: fallbackURL) {
                            textureImage = img; break
                            }
                            }
                            case "texCoord", "TextureCoordinate":
                            inTexCoordBlock = true
                            case "coord", "Coordinate":
                            inTexCoordBlock = false
                            case "colorPerVertex":
                            if let flag = readIdentifier() {
                            colorPerVertex = (flag.uppercased() == "TRUE")
                            }
                            case "point":
                            let nums = readFloatArray()
                            if inTexCoordBlock {
                            texCoords.reserveCapacity(nums.count / 2)
                            for k in stride(from: 0, to: nums.count - 1, by: 2) {
                            texCoords.append(CGPoint(x: CGFloat(nums[k]), y: CGFloat(1.0 - nums[k + 1])))
                            }
                            } else {
                            points.reserveCapacity(nums.count / 3)
                            for k in stride(from: 0, to: nums.count - 2, by: 3) {
                            points.append(SCNVector3(nums[k], nums[k + 1], nums[k + 2]))
                            }
                            }
                            case "coordIndex":
                            coordIndices = readIntArray()
                            case "texCoordIndex":
                            texCoordIndices = readIntArray()
                            case "color":
                            skipWhitespaceAndComments()
                            if idx < count && ptr[idx] == 91 {
                            let nums = readFloatArray()
                            colors.reserveCapacity(nums.count / 3)
                            for k in stride(from: 0, to: nums.count - 2, by: 3) {
                            colors.append(SCNVector3(nums[k], nums[k + 1], nums[k + 2]))
                            }
                            }
                            case "colorIndex":
                            colorIndices = readIntArray()
                            default:
                            break
                            }
                            }
                            guard !points.isEmpty, !coordIndices.isEmpty else { return nil }
                            var triVertices: [SCNVector3] = []
                            var triTexCoords: [CGPoint] = []
                            var triColors: [SCNVector3] = []
                            var triIndices: [Int32] = []
                            let estTris = coordIndices.count
                            triVertices.reserveCapacity(estTris)
                            triIndices.reserveCapacity(estTris)
                            if !texCoords.isEmpty { triTexCoords.reserveCapacity(estTris) }
                            if !colors.isEmpty { triColors.reserveCapacity(estTris) }
                            var faceVerts: [Int] = []
                            var faceTexRefs: [Int] = []
                            var faceColorRefs: [Int] = []
                            var faceIndex = 0
                            @inline(__always)
                            func flushFace() {
                            guard faceVerts.count >= 3 else {
                            faceVerts.removeAll(keepingCapacity: true)
                            faceTexRefs.removeAll(keepingCapacity: true)
                            faceColorRefs.removeAll(keepingCapacity: true)
                            return
                            }
                            for k in 1..<(faceVerts.count - 1) {
                            for corner in [0, k, k + 1] {
                            let vIdx = faceVerts[corner]
                            guard vIdx >= 0 && vIdx < points.count else { continue }
                            let outIdx = Int32(triVertices.count)
                            triVertices.append(points[vIdx])
                            triIndices.append(outIdx)
                            if !texCoords.isEmpty {
                            let tIdx = (corner < faceTexRefs.count) ? faceTexRefs[corner] : vIdx
                            triTexCoords.append((tIdx >= 0 && tIdx < texCoords.count) ? texCoords[tIdx] : .zero)
                            }
                            if !colors.isEmpty {
                            let cIdx = colorPerVertex
                            ? ((corner < faceColorRefs.count) ? faceColorRefs[corner] : vIdx)
                            : ((faceIndex < colorIndices.count) ? Int(colorIndices[faceIndex]) : faceIndex)
                            triColors.append((cIdx >= 0 && cIdx < colors.count) ? colors[cIdx] : SCNVector3(0.8, 0.8, 0.8))
                            }
                            }
                            }
                            faceIndex += 1
                            faceVerts.removeAll(keepingCapacity: true)
                            faceTexRefs.removeAll(keepingCapacity: true)
                            faceColorRefs.removeAll(keepingCapacity: true)
                            }
                            for (pos, rawIdx) in coordIndices.enumerated() {
                            if rawIdx == -1 {
                            flushFace()
                            } else {
                            faceVerts.append(Int(rawIdx))
                            if pos < texCoordIndices.count { faceTexRefs.append(Int(texCoordIndices[pos])) }
                            if pos < colorIndices.count { faceColorRefs.append(Int(colorIndices[pos])) }
                            }
                            }
                            flushFace()
                            guard !triVertices.isEmpty else { return nil }
                            var sources: [SCNGeometrySource] = [SCNGeometrySource(vertices: triVertices)]
                            if triTexCoords.count == triVertices.count {
                            sources.append(SCNGeometrySource(textureCoordinates: triTexCoords))
                            }
                            if triColors.count == triVertices.count {
                            let colorData = triColors.withUnsafeBufferPointer { Data(buffer: $0) }
                            sources.append(SCNGeometrySource(
                            data: colorData,
                            semantic: .color,
                            vectorCount: triColors.count,
                            usesFloatComponents: true,
                            componentsPerVector: 3,
                            bytesPerComponent: 4,
                            dataOffset: 0,
                            dataStride: MemoryLayout<SCNVector3>.stride
                            ))
                            }
                            let element = SCNGeometryElement(indices: triIndices, primitiveType: .triangles)
                            let geo = SCNGeometry(sources: sources, elements: [element])
                            let mat = SCNMaterial()
                            if let img = textureImage {
                            mat.diffuse.contents = img
                            mat.diffuse.wrapS = .repeat
                            mat.diffuse.wrapT = .repeat
                            } else {
                            mat.diffuse.contents = triColors.isEmpty ? diffuseColor : NSColor.white
                            }
                            mat.transparency = max(0.05, 1.0 - transparency)
                            mat.lightingModel = .blinn
                            mat.isDoubleSided = true
                            geo.materials = [mat]
                            return SCNNode(geometry: geo)
                            }
                            while idx < count {
                            if shouldCancel?() == true { return }
                            guard let tok = readIdentifier() else { break }
                            if tok == "Shape" {
                            if let shapeNode = parseShape() {
                            root.addChildNode(shapeNode)
                            }
                            }
                            reportProgress()
                            }
                            }
                            return root.childNodes.isEmpty ? nil : root
                            }
                            }

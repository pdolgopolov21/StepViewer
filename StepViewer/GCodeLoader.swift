import Foundation
import SceneKit

struct GCodeLayerMap {
 
    let extrudeIndexCounts: [Int]
 
    let layerZHeights: [Float]
}

enum GCodeLoader {
    private static var layerMaps: [ObjectIdentifier: GCodeLayerMap] = [:]
    private static let lock = NSLock()

    static func layerMap(for node: SCNNode) -> GCodeLayerMap? {
        lock.lock()
        defer { lock.unlock() }
        return layerMaps[ObjectIdentifier(node)]
    }

    static func applyLayerLimit(_ maxLayerIndex: Int, to rootNode: SCNNode) {
        guard let map = layerMap(for: rootNode),
            !map.extrudeIndexCounts.isEmpty,
            let extNode = rootNode.childNode(
                withName: "ExtrusionPaths", recursively: false),
            let fullGeo = extNode.geometry,
            let vSource = fullGeo.sources(for: .vertex).first,
            let fullElement = fullGeo.elements.first
        else { return }

        let clampedLayer = max(
            0, min(maxLayerIndex, map.extrudeIndexCounts.count - 1))
        let targetIndexCount = map.extrudeIndexCounts[clampedLayer]
        let primitiveCount = targetIndexCount / 2

        let slicedElement = SCNGeometryElement(
            data: fullElement.data,
            primitiveType: .line,
            primitiveCount: primitiveCount,
            bytesPerIndex: fullElement.bytesPerIndex
        )
        let slicedGeo = SCNGeometry(
            sources: [vSource], elements: [slicedElement])
        slicedGeo.materials = fullGeo.materials
        extNode.geometry = slicedGeo

let isFullModel = (clampedLayer == map.extrudeIndexCounts.count - 1)
        rootNode.childNode(withName: "TravelPaths", recursively: false)?
            .isHidden = !isFullModel
    }

    static func load(from url: URL) -> SCNNode? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            !data.isEmpty
        else {
            return nil
        }

if data.count >= 4,
            data[0] == 0x47, data[1] == 0x43, data[2] == 0x44, data[3] == 0x45
        {
            return nil
        }

        let rootNode = SCNNode()
        rootNode.name = "GCodeRoot"

        var curX: Float = 0
        var curY: Float = 0
        var curZ: Float = 0
        var curE: Float = 0
        var isAbsoluteXYZ = true
        var isAbsoluteE = true
        var lastMotionCmd: Int = 1 

        let estimatedLines = max(16, data.count / 25)
        var extrudeVertices: [SCNVector3] = []
        var extrudeIndices: [Int32] = []
        extrudeVertices.reserveCapacity(estimatedLines * 2)
        extrudeIndices.reserveCapacity(estimatedLines * 2)

        var travelVertices: [SCNVector3] = []
        var travelIndices: [Int32] = []
        travelVertices.reserveCapacity(estimatedLines / 4)
        travelIndices.reserveCapacity(estimatedLines / 4)

        var layerIndexCounts: [Int] = []
        var layerZHeights: [Float] = []
        var lastLayerZ: Float = -Float.greatestFiniteMagnitude

        data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.bindMemory(to: UInt8.self).baseAddress
            else { return }
            let count = rawBuffer.count
            var idx = 0

if count >= 3 && basePtr[0] == 0xEF && basePtr[1] == 0xBB
                && basePtr[2] == 0xBF
            {
                idx = 3
            }

            @inline(__always)
            func skipSpacesAndParenComments() {
                while idx < count {
                    let b = basePtr[idx]
                    if b == 32 || b == 9 { 
                        idx += 1
                    } else if b == 40 { 
                        idx += 1
                        while idx < count && basePtr[idx] != 41
                            && basePtr[idx] != 10
                        {
                            idx += 1
                        }
                        if idx < count && basePtr[idx] == 41 { idx += 1 }
                    } else {
                        break
                    }
                }
            }

            @inline(__always)
            func skipToNextLine() {
                while idx < count && basePtr[idx] != 10 { idx += 1 }
                if idx < count { idx += 1 }
            }

            @inline(__always)
            func parseFloat() -> (Float, Bool) {
                skipSpacesAndParenComments()
                var sign: Float = 1.0
                if idx < count {
                    if basePtr[idx] == 45 {
                        sign = -1.0
                        idx += 1
                    } else if basePtr[idx] == 43 {
                        idx += 1
                    }
                }
                var intPart: Float = 0.0
                var hasDigits = false
                while idx < count {
                    let b = basePtr[idx]
                    if b >= 48 && b <= 57 {
                        intPart = intPart * 10.0 + Float(b - 48)
                        hasDigits = true
                        idx += 1
                    } else {
                        break
                    }
                }
                var fracPart: Float = 0.0
                var divisor: Float = 1.0
                // Point support.'and comma ','
                if idx < count && (basePtr[idx] == 46 || basePtr[idx] == 44) {
                    idx += 1
                    while idx < count {
                        let b = basePtr[idx]
                        if b >= 48 && b <= 57 {
                            fracPart = fracPart * 10.0 + Float(b - 48)
                            divisor *= 10.0
                            hasDigits = true
                            idx += 1
                        } else {
                            break
                        }
                    }
                }
                var value = sign * (intPart + fracPart / divisor)

                // Support for scientific notation (e.g. 1.5 e-4)
                if hasDigits && idx < count
                    && (basePtr[idx] == 69 || basePtr[idx] == 101)
                {
                    let savedIdx = idx
                    idx += 1
                    var expSign: Float = 1.0
                    if idx < count && basePtr[idx] == 45 {
                        expSign = -1.0
                        idx += 1
                    } else if idx < count && basePtr[idx] == 43 {
                        idx += 1
                    }
                    var expVal: Float = 0.0
                    var hasExpDigits = false
                    while idx < count && basePtr[idx] >= 48
                        && basePtr[idx] <= 57
                    {
                        expVal = expVal * 10.0 + Float(basePtr[idx] - 48)
                        hasExpDigits = true
                        idx += 1
                    }
                    if hasExpDigits {
                        value *= powf(10.0, expSign * expVal)
                    } else {
                        idx = savedIdx
                    }
                }
                return (value, hasDigits)
            }

            @inline(__always)
            func emitSegment(
                fromX: Float, fromY: Float, fromZ: Float,
                toX: Float, toY: Float, toZ: Float,
                isExtruding: Bool
            ) {
                let p1 = SCNVector3(fromX, fromZ, -fromY)
                let p2 = SCNVector3(toX, toZ, -toY)

                if isExtruding {
 
                    if abs(toZ - lastLayerZ) > 0.01 {
                        if !extrudeIndices.isEmpty {
                            layerIndexCounts.append(extrudeIndices.count)
                            layerZHeights.append(lastLayerZ)
                        }
                        lastLayerZ = toZ
                    }

                    let vIdx = Int32(extrudeVertices.count)
                    extrudeVertices.append(p1)
                    extrudeVertices.append(p2)
                    extrudeIndices.append(vIdx)
                    extrudeIndices.append(vIdx + 1)
                } else if fromX != toX || fromY != toY || fromZ != toZ {
                    let vIdx = Int32(travelVertices.count)
                    travelVertices.append(p1)
                    travelVertices.append(p2)
                    travelIndices.append(vIdx)
                    travelIndices.append(vIdx + 1)
                }
            }

            while idx < count {
                skipSpacesAndParenComments()
                if idx >= count { break }

                let b0 = basePtr[idx]
                if b0 == 10 || b0 == 13 || b0 == 59 || b0 == 37 {  // \n, \r, ;, %
                    skipToNextLine()
                    continue
                }

if b0 == 78 || b0 == 110 {  // 'N' or 'n'
                    idx += 1
                    _ = parseFloat()
                    skipSpacesAndParenComments()
                    if idx >= count || basePtr[idx] == 10 || basePtr[idx] == 13
                        || basePtr[idx] == 59
                    {
                        skipToNextLine()
                        continue
                    }
                }

                let firstByte = basePtr[idx]
                let upperFirst =
                    (firstByte >= 97 && firstByte <= 122)
                    ? (firstByte - 32) : firstByte

let isDirectAxis =
                    (upperFirst == 88 || upperFirst == 89 || upperFirst == 90
                        || upperFirst == 69 || upperFirst == 70
                        || upperFirst == 73 || upperFirst == 74)

                var cmdLetter: UInt8 = 0

                var cmdNum: Int = -1
                if isDirectAxis {
                    cmdLetter = 71  // 'G'
                    cmdNum = lastMotionCmd
                } else {
                    cmdLetter = upperFirst
                    idx += 1
                    let (cmdNumFloat, hasCmdNum) = parseFloat()
                    cmdNum = hasCmdNum ? Int(cmdNumFloat) : -1
                }
                if cmdLetter == 71 {  // 'G'
                    if cmdNum == 90 {
                        isAbsoluteXYZ = true
                        isAbsoluteE = true
                        skipToNextLine()
                        continue
                    }
                    if cmdNum == 91 {
                        isAbsoluteXYZ = false
                        isAbsoluteE = false
                        skipToNextLine()
                        continue
                    }
                    if cmdNum == 92 {
                        while idx < count && basePtr[idx] != 10
                            && basePtr[idx] != 13 && basePtr[idx] != 59
                        {
                            skipSpacesAndParenComments()
                            if idx >= count || basePtr[idx] == 10
                                || basePtr[idx] == 13 || basePtr[idx] == 59
                            {
                                break
                            }
                            let p = basePtr[idx]
                            let param = (p >= 97 && p <= 122) ? (p - 32) : p
                            idx += 1
                            let (val, ok) = parseFloat()
                            if ok {
                                if param == 88 {
                                    curX = val
                                } else if param == 89 {
                                    curY = val
                                } else if param == 90 {
                                    curZ = val
                                } else if param == 69 {
                                    curE = val
                                }
                            } else {
                                while idx < count && basePtr[idx] > 32
                                    && basePtr[idx] != 59
                                {
                                    idx += 1
                                }
                            }
                        }
                        skipToNextLine()
                        continue
                    }
                    // Support linear movements (G0, G1) and arc (G2, G3)
                    if cmdNum == 0 || cmdNum == 1 || cmdNum == 2 || cmdNum == 3
                    {
                        lastMotionCmd = cmdNum
                        var nextX = curX
                        var nextY = curY
                        var nextZ = curZ
                        var nextE = curE
                        var hasE = false
                        var offsetI: Float = 0
                        var offsetJ: Float = 0
                        var radiusR: Float? = nil
                        while idx < count && basePtr[idx] != 10
                            && basePtr[idx] != 13 && basePtr[idx] != 59
                        {
                            skipSpacesAndParenComments()
                            if idx >= count || basePtr[idx] == 10
                                || basePtr[idx] == 13 || basePtr[idx] == 59
                            {
                                break
                            }
                            let p = basePtr[idx]
                            let param = (p >= 97 && p <= 122) ? (p - 32) : p
                            idx += 1
                            let (val, ok) = parseFloat()
                            if ok {
                                switch param {
                                case 88:  // X
                                    nextX = isAbsoluteXYZ ? val : curX + val
                                case 89:  // Y
                                    nextY = isAbsoluteXYZ ? val : curY + val
                                case 90:  // Z
                                    nextZ = isAbsoluteXYZ ? val : curZ + val
                                case 69:  // E
                                    hasE = true
                                    nextE = isAbsoluteE ? val : curE + val
                                case 73:  // I
                                    offsetI = val
                                case 74:  // J
                                    offsetJ = val
                                case 82:  // R
                                    radiusR = val
                                default:
                                    break
                                }
                            } else {
                                while idx < count && basePtr[idx] > 32
                                    && basePtr[idx] != 59
                                {
                                    idx += 1
                                }
                            }
                        }
                        let isExtruding =
                            (cmdNum != 0) && hasE && (nextE - curE) > 0.00001
                        if cmdNum == 0 || cmdNum == 1 {
                            emitSegment(
                                fromX: curX, fromY: curY, fromZ: curZ,
                                toX: nextX, toY: nextY, toZ: nextZ,
                                isExtruding: isExtruding
                            )
                        } else {
 
                            var centerX = curX + offsetI
                            var centerY = curY + offsetJ
                            if let r = radiusR, offsetI == 0 && offsetJ == 0 {
                                let dx = nextX - curX
                                let dy = nextY - curY
                                let d = hypotf(dx, dy)
                                if d > 1e-6 {
                                    let h = sqrtf(max(0, r * r - (d * d) / 4.0))
                                    let sign: Float = (cmdNum == 2) ? -1.0 : 1.0
                                    centerX =
                                        (curX + nextX) / 2.0 + sign * h
                                        * (-dy / d)
                                    centerY =
                                        (curY + nextY) / 2.0 + sign * h
                                        * (dx / d)
                                }
                            }
                            let startAngle = atan2f(
                                curY - centerY, curX - centerX)
                            let endAngle = atan2f(
                                nextY - centerY, nextX - centerX)
                            let radius = hypotf(curX - centerX, curY - centerY)
                            var sweep = endAngle - startAngle
                            if cmdNum == 2 { 
                                if sweep >= 0 { sweep -= 2 * .pi }
                            } else { 
                                if sweep <= 0 { sweep += 2 * .pi }
                            }
                            let arcLen = abs(sweep) * radius
                            let steps = max(4, min(64, Int(arcLen / 0.5))) 
                            var prevX = curX
                            var prevY = curY
                            var prevZ = curZ
                            for s in 1...steps {
                                let t = Float(s) / Float(steps)
                                let angle = startAngle + sweep * t
                                let sx =
                                    (s == steps)
                                    ? nextX : (centerX + radius * cosf(angle))
                                let sy =
                                    (s == steps)
                                    ? nextY : (centerY + radius * sinf(angle))
                                let sz = curZ + (nextZ - curZ) * t
                                emitSegment(
                                    fromX: prevX, fromY: prevY, fromZ: prevZ,
                                    toX: sx, toY: sy, toZ: sz,
                                    isExtruding: isExtruding
                                )
                                prevX = sx
                                prevY = sy
                                prevZ = sz
                            }
                        }
                        curX = nextX
                        curY = nextY
                        curZ = nextZ
                        curE = nextE
                    }
                } else if cmdLetter == 77 {  // 'M'
                    if cmdNum == 82 {
                        isAbsoluteE = true
                    } else if cmdNum == 83 {
                        isAbsoluteE = false
                    }
                }
                skipToNextLine()
            }
        }
        if !extrudeIndices.isEmpty {
            layerIndexCounts.append(extrudeIndices.count)
            layerZHeights.append(
                lastLayerZ == -Float.greatestFiniteMagnitude ? curZ : lastLayerZ
            )
            let src = SCNGeometrySource(vertices: extrudeVertices)
            let el = SCNGeometryElement(
                indices: extrudeIndices, primitiveType: .line)
            let geo = SCNGeometry(sources: [src], elements: [el])
            let mat = SCNMaterial()
            mat.diffuse.contents = NSColor(
                red: 0.0, green: 0.75, blue: 0.95, alpha: 1.0)
            mat.lightingModel = .constant
            geo.materials = [mat]
            let node = SCNNode(geometry: geo)
            node.name = "ExtrusionPaths"
            rootNode.addChildNode(node)
            lock.lock()
            layerMaps[ObjectIdentifier(rootNode)] = GCodeLayerMap(
                extrudeIndexCounts: layerIndexCounts,
                layerZHeights: layerZHeights
            )
            lock.unlock()
        }
        if !travelVertices.isEmpty {
            let src = SCNGeometrySource(vertices: travelVertices)
            let el = SCNGeometryElement(
                indices: travelIndices, primitiveType: .line)
            let geo = SCNGeometry(sources: [src], elements: [el])
            let mat = SCNMaterial()
            mat.diffuse.contents = NSColor.systemGray.withAlphaComponent(0.25)
            mat.lightingModel = .constant
            geo.materials = [mat]
            let node = SCNNode(geometry: geo)
            node.name = "TravelPaths"
            rootNode.addChildNode(node)
        }
        return rootNode.childNodes.isEmpty ? nil : rootNode
    }
}

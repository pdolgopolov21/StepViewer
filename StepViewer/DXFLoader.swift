import Foundation
import SceneKit
import AppKit

enum DXFLoader {
    private struct Seg2D {
        let x1: Float, y1: Float
        let x2: Float, y2: Float
        let z: Float
    }
    
    static func load(from url: URL) -> SCNNode? {
        let content: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            content = utf8
        } else if let latin1 = try? String(contentsOf: url, encoding: .isoLatin1) {
            content = latin1
        } else {
            return nil
        }
        
        let lines = content.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var lineVertices: [SCNVector3] = []
        var lineIndices: [Int32] = []
        var closedPolygons: [[(Float, Float)]] = []
        var raw2DSegments: [Seg2D] = []
        
        var faceVertices: [SCNVector3] = []
        var faceNormals: [SCNVector3] = []
        var faceIndices: [Int32] = []
        
        func addSegment(_ p1: SCNVector3, _ p2: SCNVector3) {
            let idx = Int32(lineVertices.count)
            lineVertices.append(p1)
            lineVertices.append(p2)
            lineIndices.append(contentsOf: [idx, idx + 1])
            
            if abs(p1.y - p2.y) < 0.001 {
                raw2DSegments.append(Seg2D(x1: Float(p1.x), y1: Float(-p1.z), x2: Float(p2.x), y2: Float(-p2.z), z: Float(p1.y)))
            }
        }
        
        func addTriangle(_ p1: SCNVector3, _ p2: SCNVector3, _ p3: SCNVector3) {
            let ux = p2.x - p1.x, uy = p2.y - p1.y, uz = p2.z - p1.z
            let vx = p3.x - p1.x, vy = p3.y - p1.y, vz = p3.z - p1.z
            var nx = uy * vz - uz * vy
            var ny = uz * vx - ux * vz
            var nz = ux * vy - uy * vx
            let len = sqrt(nx * nx + ny * ny + nz * nz)
            if len > 1e-7 {
                nx /= len; ny /= len; nz /= len
            } else {
                ny = 1
            }
            let normal = SCNVector3(nx, ny, nz)
            let baseIdx = Int32(faceVertices.count)
            faceVertices.append(contentsOf: [p1, p2, p3])
            faceNormals.append(contentsOf: [normal, normal, normal])
            faceIndices.append(contentsOf: [baseIdx, baseIdx + 1, baseIdx + 2])
        }
        
        var i = 0
        var inEntities = false
        var currentEntity = ""
        
        var x1: Float = 0, y1: Float = 0, z1: Float = 0
        var x2: Float = 0, y2: Float = 0, z2: Float = 0
        var x3: Float = 0, y3: Float = 0, z3: Float = 0
        var x4: Float = 0, y4: Float = 0, z4: Float = 0
        var has4thVertex = false
        
        var radius: Float = 0
        var startAngle: Float = 0, endAngle: Float = 360
        var polyPoints: [(Float, Float)] = []
        var polyClosed = false
        var tempX: Float? = nil
        var inOldPolyline = false
        
        func flushEntity() {
            switch currentEntity {
            case "3DFACE":
                let p1 = SCNVector3(x1, z1, -y1)
                let p2 = SCNVector3(x2, z2, -y2)
                let p3 = SCNVector3(x3, z3, -y3)
                addTriangle(p1, p2, p3)
                if has4thVertex && (x3 != x4 || y3 != y4 || z3 != z4) {
                    let p4 = SCNVector3(x4, z4, -y4)
                    addTriangle(p1, p3, p4)
                }
                
            case "LINE":
                addSegment(SCNVector3(x1, z1, -y1), SCNVector3(x2, z2, -y2))
                
            case "CIRCLE":
                let segments = 64
                var circlePts: [(Float, Float)] = []
                for s in 0..<segments {
                    let a1 = Float(s) / Float(segments) * 2 * .pi
                    let a2 = Float(s + 1) / Float(segments) * 2 * .pi
                    let px1 = x1 + cos(a1) * radius
                    let py1 = y1 + sin(a1) * radius
                    let px2 = x1 + cos(a2) * radius
                    let py2 = y1 + sin(a2) * radius
                    addSegment(SCNVector3(px1, z1, -py1), SCNVector3(px2, z1, -py2))
                    circlePts.append((px1, py1))
                }
                if circlePts.count >= 3 {
                    closedPolygons.append(circlePts)
                }
                
            case "ARC":
                var sweep = endAngle - startAngle
                if sweep <= 0 { sweep += 360 }
                let segments = max(12, Int(sweep / 5.0))
                for s in 0..<segments {
                    let a1 = (startAngle + sweep * Float(s) / Float(segments)) * .pi / 180.0
                    let a2 = (startAngle + sweep * Float(s + 1) / Float(segments)) * .pi / 180.0
                    let p1 = SCNVector3(x1 + cos(a1) * radius, z1, -(y1 + sin(a1) * radius))
                    let p2 = SCNVector3(x1 + cos(a2) * radius, z1, -(y1 + sin(a2) * radius))
                    addSegment(p1, p2)
                }
                
            case "LWPOLYLINE", "SPLINE":
                if polyPoints.count >= 2 {
                    for pIdx in 0..<(polyPoints.count - 1) {
                        let a = polyPoints[pIdx]
                        let b = polyPoints[pIdx + 1]
                        addSegment(SCNVector3(a.0, z1, -a.1), SCNVector3(b.0, z1, -b.1))
                    }
                    let first = polyPoints.first!
                    let last = polyPoints.last!
                    let isImplicitlyClosed = hypot(first.0 - last.0, first.1 - last.1) < 0.001
                    
                    if polyClosed || isImplicitlyClosed {
                        if !isImplicitlyClosed {
                            addSegment(SCNVector3(last.0, z1, -last.1), SCNVector3(first.0, z1, -first.1))
                        }
                        if polyPoints.count >= 3 {
                            closedPolygons.append(polyPoints)
                        }
                    }
                }
            default:
                break
            }
            
            x1 = 0; y1 = 0; z1 = 0; x2 = 0; y2 = 0; z2 = 0
            x3 = 0; y3 = 0; z3 = 0; x4 = 0; y4 = 0; z4 = 0
            has4thVertex = false; radius = 0; startAngle = 0; endAngle = 360
            polyPoints.removeAll(); polyClosed = false; tempX = nil
        }
        
        while i + 1 < lines.count {
            let code = lines[i]
            let val = lines[i + 1]
            i += 2
            
            if code == "2" && val == "ENTITIES" {
                inEntities = true
                continue
            }
            if code == "0" && val == "ENDSEC" && inEntities {
                flushEntity()
                break
            }
            guard inEntities else { continue }
            
            if code == "0" {
                if val == "POLYLINE" {
                    flushEntity()
                    inOldPolyline = true
                    currentEntity = "LWPOLYLINE"
                    continue
                } else if val == "VERTEX" && inOldPolyline {
                    continue
                } else if val == "SEQEND" && inOldPolyline {
                    inOldPolyline = false
                    flushEntity()
                    currentEntity = ""
                    continue
                } else {
                    flushEntity()
                    currentEntity = val
                    continue
                }
            }
            
            switch code {
            case "10":
                if currentEntity == "LWPOLYLINE" || currentEntity == "SPLINE" {
                    tempX = Float(val)
                } else {
                    x1 = Float(val) ?? 0
                }
            case "20":
                if (currentEntity == "LWPOLYLINE" || currentEntity == "SPLINE"), let tx = tempX {
                    polyPoints.append((tx, Float(val) ?? 0))
                    tempX = nil
                } else {
                    y1 = Float(val) ?? 0
                }
            case "30": z1 = Float(val) ?? 0
            case "11": x2 = Float(val) ?? 0
            case "21": y2 = Float(val) ?? 0
            case "31": z2 = Float(val) ?? 0
            case "12": x3 = Float(val) ?? 0
            case "22": y3 = Float(val) ?? 0
            case "32": z3 = Float(val) ?? 0
            case "13": x4 = Float(val) ?? 0; has4thVertex = true
            case "23": y4 = Float(val) ?? 0; has4thVertex = true
            case "33": z4 = Float(val) ?? 0; has4thVertex = true
            case "40": radius = Float(val) ?? 0
            case "50": startAngle = Float(val) ?? 0
            case "51": endAngle = Float(val) ?? 360
            case "70": polyClosed = ((Int(val) ?? 0) & 1) == 1
            default: break
            }
        }
        
        let rootNode = SCNNode() 
        if !faceVertices.isEmpty {
            let vSrc = SCNGeometrySource(vertices: faceVertices)
            let nSrc = SCNGeometrySource(normals: faceNormals)
            let el = SCNGeometryElement(indices: faceIndices, primitiveType: .triangles)
            let geo = SCNGeometry(sources: [vSrc, nSrc], elements: [el])
            
            let mat = SCNMaterial()
            mat.diffuse.contents = NSColor.systemTeal
            mat.lightingModel = .physicallyBased
            mat.isDoubleSided = true
            geo.materials = [mat]
            
            rootNode.addChildNode(SCNNode(geometry: geo))
        } 
        if faceVertices.isEmpty {
            let stitchedByZ = stitchSegmentsByZ(raw2DSegments)
            for (zLevel, loops) in stitchedByZ {
                let combinedPath = NSBezierPath()
                combinedPath.windingRule = .evenOdd 
                
                for loop in loops where loop.count >= 3 {
                    combinedPath.move(to: NSPoint(x: CGFloat(loop[0].0), y: CGFloat(loop[0].1)))
                    for pt in loop.dropFirst() {
                        combinedPath.line(to: NSPoint(x: CGFloat(pt.0), y: CGFloat(pt.1)))
                    }
                    combinedPath.close()
                }
                
                if !combinedPath.isEmpty {
                    let shape = SCNShape(path: combinedPath, extrusionDepth: 0.02)
                    let fillMat = SCNMaterial()
                    fillMat.diffuse.contents = NSColor.systemTeal.withAlphaComponent(0.55)
                    fillMat.lightingModel = .physicallyBased
                    fillMat.isDoubleSided = true
                    shape.materials = [fillMat]
                    let faceNode = SCNNode(geometry: shape)
                    faceNode.eulerAngles.x = -.pi / 2
                    faceNode.position.y = CGFloat(zLevel)
                    rootNode.addChildNode(faceNode)
                }
            } 
            let sortedZ = stitchedByZ.keys.sorted()
            if sortedZ.count == 2, let zMin = sortedZ.first, let zMax = sortedZ.last, (zMax - zMin) > 0.01 {
                let bottomSegs = raw2DSegments.filter { abs($0.z - zMin) < 0.01 }
                for seg in bottomSegs {
                    let b1 = SCNVector3(seg.x1, zMin, -seg.y1)
                    let b2 = SCNVector3(seg.x2, zMin, -seg.y2)
                    let t1 = SCNVector3(seg.x1, zMax, -seg.y1)
                    let t2 = SCNVector3(seg.x2, zMax, -seg.y2)
                    addTriangle(b1, b2, t2)
                    addTriangle(b1, t2, t1)
                }
                if !faceVertices.isEmpty {
                    let vSrc = SCNGeometrySource(vertices: faceVertices)
                    let nSrc = SCNGeometrySource(normals: faceNormals)
                    let el = SCNGeometryElement(indices: faceIndices, primitiveType: .triangles)
                    let geo = SCNGeometry(sources: [vSrc, nSrc], elements: [el])
                    let mat = SCNMaterial()
                    mat.diffuse.contents = NSColor.systemTeal.withAlphaComponent(0.55)
                    mat.lightingModel = .physicallyBased
                    mat.isDoubleSided = true
                    geo.materials = [mat]
                    rootNode.addChildNode(SCNNode(geometry: geo))
                }
            }
        } 
        if !lineVertices.isEmpty {
            let src = SCNGeometrySource(vertices: lineVertices)
            let el = SCNGeometryElement(indices: lineIndices, primitiveType: .line)
            let geo = SCNGeometry(sources: [src], elements: [el])
            let lineMat = SCNMaterial()
            lineMat.diffuse.contents = NSColor.systemGreen
            lineMat.lightingModel = .constant
            geo.materials = [lineMat]
            rootNode.addChildNode(SCNNode(geometry: geo))
        }
        return rootNode.childNodes.isEmpty ? nil : rootNode
    } 
    private struct PointKey: Hashable {
        let gx: Int
        let gy: Int
        
        init(_ x: Float, _ y: Float, eps: Float) {
            self.gx = Int((x / eps).rounded())
            self.gy = Int((y / eps).rounded())
        }
    } 
    private static func stitchSegmentsByZ(_ segments: [Seg2D]) -> [Float: [[(Float, Float)]]] { 
        guard segments.count <= 15_000 else { return [:] }
        
        var byZ: [Float: [Seg2D]] = [:]
        for seg in segments {
            let key = (seg.z * 100).rounded() / 100
            byZ[key, default: []].append(seg)
        }
        
        var result: [Float: [[(Float, Float)]]] = [:]
        let eps: Float = 0.02
        
        for (z, segs) in byZ { 
            var endpointMap: [PointKey: [Int]] = [:]
            endpointMap.reserveCapacity(segs.count * 2)
            
            for (idx, s) in segs.enumerated() {
                let k1 = PointKey(s.x1, s.y1, eps: eps)
                let k2 = PointKey(s.x2, s.y2, eps: eps)
                endpointMap[k1, default: []].append(idx)
                endpointMap[k2, default: []].append(idx)
            }
            
            var used = Array(repeating: false, count: segs.count)
            var loops: [[(Float, Float)]] = []
            
            for startIdx in 0..<segs.count where !used[startIdx] {
                used[startIdx] = true
                var chain: [(Float, Float)] = [(segs[startIdx].x1, segs[startIdx].y1), (segs[startIdx].x2, segs[startIdx].y2)]
                
                while true {
                    let tail = chain.last!
                    let tailKey = PointKey(tail.0, tail.1, eps: eps) 
                    var foundNext = false
                    outerLoop: for dx in -1...1 {
                        for dy in -1...1 {
                            let neighborKey = PointKey(tail.0 + Float(dx) * eps, tail.1 + Float(dy) * eps, eps: eps)
                            guard let candidates = endpointMap[neighborKey] else { continue }
                            
                            for nextIdx in candidates where !used[nextIdx] {
                                let s = segs[nextIdx]
                                if hypot(s.x1 - tail.0, s.y1 - tail.1) < eps {
                                    used[nextIdx] = true
                                    chain.append((s.x2, s.y2))
                                    foundNext = true
                                    break outerLoop
                                } else if hypot(s.x2 - tail.0, s.y2 - tail.1) < eps {
                                    used[nextIdx] = true
                                    chain.append((s.x1, s.y1))
                                    foundNext = true
                                    break outerLoop
                                }
                            }
                        }
                    }
                    
                    if !foundNext { break }
                    if chain.count > 4000 { break } 
                }
                
                if chain.count >= 4, let first = chain.first, let last = chain.last, hypot(first.0 - last.0, first.1 - last.1) < eps {
                    chain.removeLast() 
                    if chain.count <= 1500 {
                        loops.append(chain)
                    }
                }
            }
            
            if !loops.isEmpty {
                result[z] = loops
            }
        }
        return result
    }
}

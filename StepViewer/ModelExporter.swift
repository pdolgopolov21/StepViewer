import Foundation
import ModelIO
import SceneKit
import SceneKit.ModelIO
import simd

enum ExportFormat: String, CaseIterable, Identifiable {
    case stl
    case obj
    case usdz
    case dae
    case ply
    case threemf = "3mf"
    case wrl
    case step
    case iges
    case brep

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stl: return "STL Mesh (.stl)"
        case .obj: return "Wavefront OBJ (.obj)"
        case .usdz: return "Apple USDZ (.usdz)"
        case .dae: return "Collada 3D (.dae)"
        case .ply: return "Stanford PLY (.ply)"
        case .threemf: return "3MF Multicolor (.3mf)"
        case .wrl: return "VRML 2.0 (.wrl)"
        case .step: return "STEP CAD (.step)"
        case .iges: return "IGES CAD (.igs)"
        case .brep: return "OpenCascade BREP (.brep)"
        }
    }

    var isCADFormat: Bool {
        switch self {
        case .step, .iges, .brep:
            return true
        default:
            return false
        }
    }
}

enum ModelExporter {
    static let cadExtensions: Set<String> = ["step", "stp", "igs", "iges", "brep"]

    static func convertFile(
        from sourceURL: URL,
        to outputURL: URL,
        repair: Bool = true,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws {
        if shouldCancel?() == true { throw CancellationError() }
        progressHandler?(0.05, "Reading CAD model...")

        guard let loaded = ModelAnalyzer.loadModel(
            from: sourceURL,
            progressHandler: { p, stage in
                progressHandler?(0.05 + p * 0.55, stage)
            },
            shouldCancel: shouldCancel
        ) else {
            throw NSError(
                domain: "ModelExporter",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Failed to read source file \(sourceURL.lastPathComponent)"
                ]
            )
        }

        if shouldCancel?() == true { throw CancellationError() }

        let srcExt = sourceURL.pathExtension.lowercased()
        let isTrusted = cadExtensions.contains(srcExt) || srcExt == "stl"

        try exportNode(
            loaded.node,
            to: outputURL,
            repairMesh: repair,
            trustWinding: isTrusted,
            progressHandler: { p, stage in
                progressHandler?(0.60 + p * 0.40, stage)
            },
            shouldCancel: shouldCancel
        )
    }

    static func exportNode(
        _ node: SCNNode,
        to outputURL: URL,
        repairMesh: Bool = true,
        trustWinding: Bool = false,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws {
        if shouldCancel?() == true { throw CancellationError() }
        progressHandler?(0.05, "Preparing export...")

        let outExt = outputURL.pathExtension.lowercased()
        let dir = outputURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
        }

        let (preparedNode, generatedFromLines) = try prepareNodeForMeshExport(
            node,
            progressHandler: { p, stage in
                progressHandler?(0.05 + p * 0.25, stage)
            },
            shouldCancel: shouldCancel
        )
        let effectiveTrustWinding = trustWinding || generatedFromLines
        let baseProgress = generatedFromLines ? 0.30 : 0.05

        if outExt == "usdz" || outExt == "dae" {
            progressHandler?(max(baseProgress, 0.35), "Writing \(outExt.uppercased()) scene...")
            let scene = SCNScene()
            let clonedNode = preparedNode.clone()
            clonedNode.position = SCNVector3(0, 0, 0)
            scene.rootNode.addChildNode(clonedNode)
            let success = scene.write(
                to: outputURL, options: nil, delegate: nil, progressHandler: nil
            )
            if !success {
                throw NSError(
                    domain: "ModelExporter",
                    code: 3,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "SceneKit failed to write \(outputURL.lastPathComponent)"
                    ]
                )
            }
            progressHandler?(1.0, "Done")
            return
        }

        if outExt == "stl" {
            let exportContainer = preparedNode.clone()
            exportContainer.position = SCNVector3(0, 0, 0)
            try exportBinarySTL(
                from: exportContainer,
                to: outputURL,
                trustWinding: effectiveTrustWinding,
                progressHandler: { p, stage in
                    progressHandler?(baseProgress + p * (1.0 - baseProgress), stage)
                },
                shouldCancel: shouldCancel
            )
            return
        }

        if outExt == "obj" {
            let exportContainer = preparedNode.clone()
            exportContainer.position = SCNVector3(0, 0, 0)
            try exportOBJ(
                from: exportContainer,
                to: outputURL,
                progressHandler: { p, stage in
                    progressHandler?(baseProgress + p * (1.0 - baseProgress), stage)
                },
                shouldCancel: shouldCancel
            )
            return
        }

        if outExt == "3mf" {
            let exportContainer = preparedNode.clone()
            exportContainer.position = SCNVector3(0, 0, 0)
            try export3MF(
                node: exportContainer,
                to: outputURL,
                progressHandler: { p, stage in
                    progressHandler?(baseProgress + p * (1.0 - baseProgress), stage)
                },
                shouldCancel: shouldCancel
            )
            return
        }

        if outExt == "wrl" {
            let exportContainer = preparedNode.clone()
            exportContainer.position = SCNVector3(0, 0, 0)
            try exportVRML(
                node: exportContainer,
                to: outputURL,
                progressHandler: { p, stage in
                    progressHandler?(baseProgress + p * (1.0 - baseProgress), stage)
                },
                shouldCancel: shouldCancel
            )
            return
        }

        progressHandler?(max(baseProgress, 0.35), "Building \(outExt.uppercased()) mesh...")
        let asset = MDLAsset()
        let exportContainer = preparedNode.clone()
        exportContainer.position = SCNVector3(0, 0, 0)
        let mdlObject = MDLObject(scnNode: exportContainer)
        if repairMesh && !generatedFromLines {
            progressHandler?(0.55, "Repairing normals...")
            repairMDLHierarchy(mdlObject)
        }
        asset.add(mdlObject)

        guard MDLAsset.canExportFileExtension(outExt) else {
            throw NSError(
                domain: "ModelExporter",
                code: 4,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Unsupported export format: .\(outExt)"
                ]
            )
        }

        if shouldCancel?() == true { throw CancellationError() }
        progressHandler?(0.75, "Writing \(outExt.uppercased()) to disk...")
        try asset.export(to: outputURL)
        progressHandler?(1.0, "Done")
    }


    // MARK: - Binary STL Export

    private static func exportBinarySTL(
        from rootNode: SCNNode,
        to outputURL: URL,
        trustWinding: Bool,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws {
        progressHandler?(0.1, "Collecting triangles...")

        struct Triangle {
            var v0: SIMD3<Float>
            var v1: SIMD3<Float>
            var v2: SIMD3<Float>
            var normal: SIMD3<Float>
        }

        var triangles: [Triangle] = []
        let rootInverse = simd_inverse(simd_float4x4(rootNode.worldTransform))

        rootNode.enumerateHierarchy { node, stop in
            if shouldCancel?() == true {
                stop.pointee = true
                return
            }
            guard !node.isHidden, let geometry = node.geometry else { return }
            guard let vSource = geometry.sources(for: .vertex).first else { return }

            let vertices = extractVectors(from: vSource)
            let nSource = geometry.sources(for: .normal).first
            let normals = nSource.map { extractVectors(from: $0) } ?? []

            let localTransform = rootInverse * simd_float4x4(node.worldTransform)
            let normalMatrix = simd_float3x3(
                SIMD3<Float>(localTransform.columns.0.x, localTransform.columns.0.y, localTransform.columns.0.z),
                SIMD3<Float>(localTransform.columns.1.x, localTransform.columns.1.y, localTransform.columns.1.z),
                SIMD3<Float>(localTransform.columns.2.x, localTransform.columns.2.y, localTransform.columns.2.z)
            )

            for element in geometry.elements where element.primitiveType == .triangles {
                let indices = extractTriangleIndices(from: element)
                let totalTris = indices.count / 3
                let hasRange = element.primitiveRange.location != NSNotFound && element.primitiveRange.length > 0
                let startTri = hasRange ? max(0, element.primitiveRange.location) : 0
                let triCount = hasRange
                    ? min(element.primitiveRange.length, totalTris - startTri)
                    : totalTris

                guard triCount > 0, startTri + triCount <= totalTris else { continue }

                triangles.reserveCapacity(triangles.count + triCount)

                for t in startTri..<(startTri + triCount) {
                    if shouldCancel?() == true {
                        stop.pointee = true
                        return
                    }
                    let i0 = indices[t * 3]
                    let i1 = indices[t * 3 + 1]
                    let i2 = indices[t * 3 + 2]
                    guard i0 < vertices.count, i1 < vertices.count, i2 < vertices.count else { continue }

                    let p04 = localTransform * SIMD4<Float>(vertices[i0], 1.0)
                    let p14 = localTransform * SIMD4<Float>(vertices[i1], 1.0)
                    let p24 = localTransform * SIMD4<Float>(vertices[i2], 1.0)

                    var p0 = SIMD3<Float>(p04.x, p04.y, p04.z)
                    var p1 = SIMD3<Float>(p14.x, p14.y, p14.z)
                    var p2 = SIMD3<Float>(p24.x, p24.y, p24.z)

                    var faceNormal = simd_cross(p1 - p0, p2 - p0)
                    let len = simd_length(faceNormal)
                    if len > 1e-12 {
                        faceNormal /= len
                    } else {
                        faceNormal = SIMD3<Float>(0, 0, 1)
                    }

                    if !trustWinding, i0 < normals.count, i1 < normals.count, i2 < normals.count {
                        let avgN = simd_normalize(normalMatrix * (normals[i0] + normals[i1] + normals[i2]))
                        if simd_length_squared(avgN) > 0.5 && simd_dot(faceNormal, avgN) < 0 {
                            swap(&p1, &p2)
                            faceNormal = -faceNormal
                        }
                    }

                    triangles.append(Triangle(v0: p0, v1: p1, v2: p2, normal: faceNormal))
                }
            }
        }

        if shouldCancel?() == true { throw CancellationError() }

        guard !triangles.isEmpty else {
            throw NSError(
                domain: "ModelExporter",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "No exportable 3D geometry found in model."
                ]
            )
        }

        progressHandler?(0.65, "Writing binary STL (\(triangles.count) triangles)...")

        let headerSize = 80
        let countSize = 4
        let recordSize = 50
        let totalBytes = headerSize + countSize + triangles.count * recordSize
        var data = Data(count: totalBytes)

        data.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }

            let headerText = "Exported by StepViewer"
            if let headerData = headerText.data(using: .ascii) {
                headerData.withUnsafeBytes { hRaw in
                    if let hBase = hRaw.baseAddress {
                        memcpy(base, hBase, min(headerSize, headerData.count))
                    }
                }
            }

            var triCountLE = UInt32(triangles.count).littleEndian
            memcpy(base.advanced(by: headerSize), &triCountLE, 4)

            var offset = headerSize + countSize
            for tri in triangles {
                var floats: [Float] = [
                    tri.normal.x, tri.normal.y, tri.normal.z,
                    tri.v0.x, tri.v0.y, tri.v0.z,
                    tri.v1.x, tri.v1.y, tri.v1.z,
                    tri.v2.x, tri.v2.y, tri.v2.z,
                ]
                memcpy(base.advanced(by: offset), &floats, 48)
                offset += 50 
            }
        }

        if shouldCancel?() == true { throw CancellationError() }
        progressHandler?(0.90, "Saving to disk...")
        try data.write(to: outputURL, options: .atomic)
        progressHandler?(1.0, "Done")
    }
    
    private static func repairMDLHierarchy(_ object: MDLObject) {
        if let mesh = object as? MDLMesh {
            mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.5)
        }
        for child in object.children.objects {
            repairMDLHierarchy(child)
        }
    }

    // MARK: - Line-to-Mesh Conversion (G-code, DXF, Gerber)

    private static func prepareNodeForMeshExport(
        _ rootNode: SCNNode,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> (node: SCNNode, generatedFromLines: Bool) {
        var hasTriangles = false
        var lineSegmentsCount = 0

        rootNode.enumerateHierarchy { node, _ in
            guard !node.isHidden, let geometry = node.geometry else { return }
            let nodeName = (node.name ?? "").lowercased()
            if nodeName.contains("travel") || nodeName.contains("rapid") {
                return
            }
            for element in geometry.elements {
                if element.primitiveType == .triangles {
                    hasTriangles = true
                } else if element.primitiveType == .line {
                    let count = element.primitiveRange.length > 0
                        ? element.primitiveRange.length
                        : element.primitiveCount
                    lineSegmentsCount += count
                }
            }
        }

        if hasTriangles || lineSegmentsCount == 0 {
            return (rootNode, false)
        }

        progressHandler?(0.05, "Meshing \(max(1, lineSegmentsCount / 1000))k toolpath segments...")

        let (minB, maxB) = rootNode.boundingBox
        let dx = Float(maxB.x - minB.x)
        let dy = Float(maxB.y - minB.y)
        let dz = Float(maxB.z - minB.z)
        let maxDim = max(dx, max(dy, dz))

        let isGCode = rootNode.childNode(withName: "ExtrusionPaths", recursively: true) != nil
            || (rootNode.name ?? "").lowercased().contains("gcode")
        let radius: Float
        if isGCode {
            radius = maxDim > 0 ? min(0.2, max(0.05, maxDim * 0.0025)) : 0.2
        } else {
            radius = maxDim > 0 ? max(0.02, maxDim * 0.0015) : 0.05
        }

        let sides = 4
        let totalVerts = lineSegmentsCount * sides * 2
        let totalIndices = lineSegmentsCount * sides * 6

        var vData = Data(count: totalVerts * MemoryLayout<SIMD3<Float>>.stride)
        var nData = Data(count: totalVerts * MemoryLayout<SIMD3<Float>>.stride)
        var iData = Data(count: totalIndices * MemoryLayout<UInt32>.stride)

        var actualVerts = 0
        var actualIndices = 0
        var processedSegments = 0
        let updateStep = max(25_000, lineSegmentsCount / 20)

        try vData.withUnsafeMutableBytes { vRaw in
            try nData.withUnsafeMutableBytes { nRaw in
                try iData.withUnsafeMutableBytes { iRaw in
                    guard let vPtr = vRaw.bindMemory(to: SIMD3<Float>.self).baseAddress,
                          let nPtr = nRaw.bindMemory(to: SIMD3<Float>.self).baseAddress,
                          let iPtr = iRaw.bindMemory(to: UInt32.self).baseAddress else { return }

                    let rootInverse = simd_inverse(simd_float4x4(rootNode.worldTransform))

                    rootNode.enumerateHierarchy { node, stop in
                        if shouldCancel?() == true {
                            stop.pointee = true
                            return
                        }
                        guard !node.isHidden, let geometry = node.geometry else { return }
                        let nodeName = (node.name ?? "").lowercased()
                        if nodeName.contains("travel") || nodeName.contains("rapid") {
                            return
                        }
                        guard let vSource = geometry.sources(for: .vertex).first else { return }
                        let vertices = extractVectors(from: vSource)
                        let localTransform = rootInverse * simd_float4x4(node.worldTransform)

                        for element in geometry.elements where element.primitiveType == .line {
                            let allIndices = extractLineIndices(from: element)
                            let hasRange = element.primitiveRange.location != NSNotFound && element.primitiveRange.length > 0
                            let startSeg = hasRange ? max(0, element.primitiveRange.location) : 0
                            let segCount = hasRange
                                ? min(element.primitiveRange.length, allIndices.count / 2 - startSeg)
                                : (allIndices.count / 2)

                            guard segCount > 0, startSeg + segCount <= allIndices.count / 2 else { continue }

                            for sIdx in startSeg..<(startSeg + segCount) {
                                let idx0 = allIndices[sIdx * 2]
                                let idx1 = allIndices[sIdx * 2 + 1]
                                guard idx0 < vertices.count, idx1 < vertices.count else { continue }

                                let p04 = localTransform * SIMD4<Float>(vertices[idx0], 1.0)
                                let p14 = localTransform * SIMD4<Float>(vertices[idx1], 1.0)
                                let a = SIMD3<Float>(p04.x, p04.y, p04.z)
                                let b = SIMD3<Float>(p14.x, p14.y, p14.z)

                                let dir = b - a
                                let lenSq = simd_length_squared(dir)
                                guard lenSq > 1e-10 else { continue }

                                let forward = dir * simd_rsqrt(lenSq)
                                let upRef = abs(forward.y) < 0.99
                                    ? SIMD3<Float>(0, 1, 0)
                                    : SIMD3<Float>(1, 0, 0)
                                let right = simd_normalize(simd_cross(forward, upRef))
                                let up = simd_cross(right, forward)
                                let dirs: [SIMD3<Float>] = [right, up, -right, -up]

                                let baseV = UInt32(actualVerts)
                                for s in 0..<4 {
                                    let n = dirs[s]
                                    let offset = n * radius
                                    vPtr[actualVerts] = a + offset
                                    nPtr[actualVerts] = n
                                    actualVerts += 1
                                    vPtr[actualVerts] = b + offset
                                    nPtr[actualVerts] = n
                                    actualVerts += 1
                                }

                                for s in 0..<4 {
                                    let nextS = (s + 1) & 3
                                    let a0 = baseV + UInt32(s * 2)
                                    let b0 = baseV + UInt32(s * 2 + 1)
                                    let a1 = baseV + UInt32(nextS * 2)
                                    let b1 = baseV + UInt32(nextS * 2 + 1)
                                    iPtr[actualIndices] = a0
                                    iPtr[actualIndices + 1] = b0
                                    iPtr[actualIndices + 2] = b1
                                    iPtr[actualIndices + 3] = a0
                                    iPtr[actualIndices + 4] = b1
                                    iPtr[actualIndices + 5] = a1
                                    actualIndices += 6
                                }

                                processedSegments += 1
                                if processedSegments % updateStep == 0 {
                                    if shouldCancel?() == true {
                                        stop.pointee = true
                                        return
                                    }
                                    let ratio = Double(processedSegments) / Double(lineSegmentsCount)
                                    progressHandler?(0.05 + ratio * 0.90, "Meshing toolpath...")
                                }
                            }
                        }
                    }
                }
            }
        }

        if shouldCancel?() == true { throw CancellationError() }
        guard actualIndices > 0 else {
            return (rootNode, false)
        }

        vData.count = actualVerts * MemoryLayout<SIMD3<Float>>.stride
        nData.count = actualVerts * MemoryLayout<SIMD3<Float>>.stride
        iData.count = actualIndices * MemoryLayout<UInt32>.stride

        let vSrc = SCNGeometrySource(
            data: vData,
            semantic: .vertex,
            vectorCount: actualVerts,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: 4,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let nSrc = SCNGeometrySource(
            data: nData,
            semantic: .normal,
            vectorCount: actualVerts,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: 4,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let el = SCNGeometryElement(
            data: iData,
            primitiveType: .triangles,
            primitiveCount: actualIndices / 3,
            bytesPerIndex: 4
        )
        let meshGeo = SCNGeometry(sources: [vSrc, nSrc], elements: [el])
        let meshNode = SCNNode(geometry: meshGeo)
        meshNode.name = "GeneratedToolpathMesh"
        return (meshNode, true)
    }
    
    // MARK: - OBJ Export (Fast, Buffered)

    private static func exportOBJ(
        from rootNode: SCNNode,
        to outputURL: URL,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws {
        progressHandler?(0.05, "Collecting OBJ mesh...")

FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: outputURL) else {
            throw NSError(
                domain: "ModelExporter",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "Cannot open OBJ file for writing"]
            )
        }
        defer { try? handle.close() }

handle.write(Data("# Exported by StepViewer\n".utf8))

        var buffer = Data()
        buffer.reserveCapacity(1024 * 1024) 
        var vertexOffset = 1
        let rootInverse = simd_inverse(simd_float4x4(rootNode.worldTransform))
        var cancelled = false

        func flushBufferIfNeeded(force: Bool = false) {
            if buffer.count >= 1024 * 1024 || (force && !buffer.isEmpty) {
                handle.write(buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }

        rootNode.enumerateHierarchy { node, stop in
            if shouldCancel?() == true {
                stop.pointee = true
                cancelled = true
                return
            }
            guard !node.isHidden, let geo = node.geometry,
                  let vSrc = geo.sources(for: .vertex).first else { return }

            let verts = extractVectors(from: vSrc)
            let nSrc = geo.sources(for: .normal).first
            let norms = nSrc.map { extractVectors(from: $0) } ?? []
            let hasNormals = !norms.isEmpty

let localTransform = rootInverse * simd_float4x4(node.worldTransform)
            let normalMatrix = simd_float3x3(
                SIMD3<Float>(localTransform.columns.0.x, localTransform.columns.0.y, localTransform.columns.0.z),
                SIMD3<Float>(localTransform.columns.1.x, localTransform.columns.1.y, localTransform.columns.1.z),
                SIMD3<Float>(localTransform.columns.2.x, localTransform.columns.2.y, localTransform.columns.2.z)
            )

            for el in geo.elements where el.primitiveType == .triangles {
                let idx = extractTriangleIndices(from: el)
                let totalTris = idx.count / 3
                let hasRange = el.primitiveRange.location != NSNotFound && el.primitiveRange.length > 0
                let startTri = hasRange ? max(0, el.primitiveRange.location) : 0
                let triCount = hasRange
                    ? min(el.primitiveRange.length, totalTris - startTri)
                    : totalTris

                guard triCount > 0, startTri + triCount <= totalTris else { continue }

                for t in startTri..<(startTri + triCount) {
                    if shouldCancel?() == true {
                        stop.pointee = true
                        cancelled = true
                        return
                    }
                    let i0 = idx[t * 3]
                    let i1 = idx[t * 3 + 1]
                    let i2 = idx[t * 3 + 2]
                    guard i0 < verts.count, i1 < verts.count, i2 < verts.count else { continue }

                    let p0 = localTransform * SIMD4<Float>(verts[i0], 1)
                    let p1 = localTransform * SIMD4<Float>(verts[i1], 1)
                    let p2 = localTransform * SIMD4<Float>(verts[i2], 1)

                    buffer.append("v \(p0.x) \(p0.y) \(p0.z)\n".data(using: .utf8)!)
                    buffer.append("v \(p1.x) \(p1.y) \(p1.z)\n".data(using: .utf8)!)
                    buffer.append("v \(p2.x) \(p2.y) \(p2.z)\n".data(using: .utf8)!)

                    if hasNormals, i0 < norms.count, i1 < norms.count, i2 < norms.count {
                        let n0 = simd_normalize(normalMatrix * norms[i0])
                        let n1 = simd_normalize(normalMatrix * norms[i1])
                        let n2 = simd_normalize(normalMatrix * norms[i2])
                        buffer.append("vn \(n0.x) \(n0.y) \(n0.z)\n".data(using: .utf8)!)
                        buffer.append("vn \(n1.x) \(n1.y) \(n1.z)\n".data(using: .utf8)!)
                        buffer.append("vn \(n2.x) \(n2.y) \(n2.z)\n".data(using: .utf8)!)
                        let nBase = vertexOffset
                        buffer.append("f \(vertexOffset)//\(nBase) \(vertexOffset+1)//\(nBase+1) \(vertexOffset+2)//\(nBase+2)\n".data(using: .utf8)!)
                    } else {
                        buffer.append("f \(vertexOffset) \(vertexOffset+1) \(vertexOffset+2)\n".data(using: .utf8)!)
                    }

                    vertexOffset += 3
                    flushBufferIfNeeded()
                }
            }
        }

        if cancelled || shouldCancel?() == true {
            throw CancellationError()
        }

        progressHandler?(1.0, "Done")
    }

    // MARK: - Geometry Extraction Helpers

    private static func extractTriangleIndices(from element: SCNGeometryElement) -> [Int] {
        var result: [Int] = []
        let count = element.primitiveCount * 3
        result.reserveCapacity(count)
        let bpi = element.bytesPerIndex
        element.data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            for i in 0..<count {
                let ptr = base.advanced(by: i * bpi)
                switch bpi {
                case 2:
                    result.append(Int(ptr.assumingMemoryBound(to: UInt16.self).pointee))
                case 4:
                    result.append(Int(ptr.assumingMemoryBound(to: UInt32.self).pointee))
                case 1:
                    result.append(Int(ptr.assumingMemoryBound(to: UInt8.self).pointee))
                default:
                    break
                }
            }
        }
        return result
    }

    private static func extractLineIndices(from element: SCNGeometryElement) -> [Int] {
        var result: [Int] = []
        let count = element.primitiveCount * 2
        result.reserveCapacity(count)
        let bpi = element.bytesPerIndex
        element.data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            for i in 0..<count {
                let ptr = base.advanced(by: i * bpi)
                switch bpi {
                case 2:
                    result.append(Int(ptr.assumingMemoryBound(to: UInt16.self).pointee))
                case 4:
                    result.append(Int(ptr.assumingMemoryBound(to: UInt32.self).pointee))
                case 1:
                    result.append(Int(ptr.assumingMemoryBound(to: UInt8.self).pointee))
                default:
                    break
                }
            }
        }
        return result
    }

    private static func extractVectors(from source: SCNGeometrySource) -> [SIMD3<Float>] {
        let count = source.vectorCount
        guard count > 0, source.componentsPerVector >= 3 else { return [] }
        var result = [SIMD3<Float>](repeating: .zero, count: count)
        let stride = source.dataStride
        let offset = source.dataOffset
        let bytesPerComp = source.bytesPerComponent
        source.data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            if source.usesFloatComponents && bytesPerComp == 4 {
                for i in 0..<count {
                    let ptr = base.advanced(by: offset + i * stride)
                    let x = ptr.loadUnaligned(fromByteOffset: 0, as: Float.self)
                    let y = ptr.loadUnaligned(fromByteOffset: 4, as: Float.self)
                    let z = ptr.loadUnaligned(fromByteOffset: 8, as: Float.self)
                    result[i] = SIMD3<Float>(x, y, z)
                }
            } else if source.usesFloatComponents && bytesPerComp == 8 {
                for i in 0..<count {
                    let ptr = base.advanced(by: offset + i * stride)
                    let x = Float(ptr.loadUnaligned(fromByteOffset: 0, as: Double.self))
                    let y = Float(ptr.loadUnaligned(fromByteOffset: 8, as: Double.self))
                    let z = Float(ptr.loadUnaligned(fromByteOffset: 16, as: Double.self))
                    result[i] = SIMD3<Float>(x, y, z)
                }
            }
        }
        return result
    }
    
        //-------
    
    // MARK: - 3MF Multicolor Export
    private static func export3MF(
        node: SCNNode,
        to url: URL,
        progressHandler: ((Double, String) -> Void)?,
        shouldCancel: (() -> Bool)?
    ) throws {
        progressHandler?(0.15, "Collecting geometry and colors...")

        var vertices: [SCNVector3] = []
        var colorHexList: [String] = []
        var colorIndexByHex: [String: Int] = [:]
        var triangles: [(v1: Int, v2: Int, v3: Int, p1: Int)] = []

        func registerColor(_ material: SCNMaterial?) -> Int {
            let nsColor = (material?.diffuse.contents as? NSColor)?
                .usingColorSpace(.sRGB)
                ?? NSColor(srgbRed: 0.75, green: 0.75, blue: 0.78, alpha: 1.0)
            let r = Int(round(max(0, min(1, nsColor.redComponent)) * 255))
            let g = Int(round(max(0, min(1, nsColor.greenComponent)) * 255))
            let b = Int(round(max(0, min(1, nsColor.blueComponent)) * 255))
            let hex = String(format: "#%02X%02X%02X", r, g, b)
            if let existing = colorIndexByHex[hex] {
                return existing
            }
            let idx = colorHexList.count
            colorHexList.append(hex)
            colorIndexByHex[hex] = idx
            return idx
        }

        node.enumerateHierarchy { child, _ in
            if shouldCancel?() == true { return }
            guard let geo = child.geometry else { return }
            let transform = child.presentation.worldTransform

            guard let vSource = geo.sources(for: .vertex).first else { return }
            let baseVertexOffset = vertices.count
            let vCount = vSource.vectorCount

            vSource.data.withUnsafeBytes { rawBuf in
                guard let basePtr = rawBuf.baseAddress else { return }
                for i in 0..<vCount {
                    let ptr = basePtr.advanced(by: vSource.dataOffset + i * vSource.dataStride)
                        .assumingMemoryBound(to: Float.self)
                    let local = SCNVector3(CGFloat(ptr[0]), CGFloat(ptr[1]), CGFloat(ptr[2]))
                    let world = transformPoint(local, by: transform)
                    // Конвертируем Y-up (SceneKit) обратно в Z-up (3MF)
                    vertices.append(SCNVector3(world.x, -world.z, world.y))
                }
            }

            for (elIdx, element) in geo.elements.enumerated() where element.primitiveType == .triangles {
                let mat = geo.materials.isEmpty ? nil : geo.materials[elIdx % geo.materials.count]
                let colorIdx = registerColor(mat)

                element.data.withUnsafeBytes { rawBuf in
                    guard let basePtr = rawBuf.baseAddress else { return }
                    let idxCount = element.primitiveCount * 3
                    for i in 0..<idxCount {
                        let vIdx: Int
                        if element.bytesPerIndex == 2 {
                            vIdx = Int(basePtr.assumingMemoryBound(to: UInt16.self)[i])
                        } else {
                            vIdx = Int(basePtr.assumingMemoryBound(to: UInt32.self)[i])
                        }
                        if i % 3 == 0 {
                            triangles.append((baseVertexOffset + vIdx, 0, 0, colorIdx))
                        } else if i % 3 == 1 {
                            triangles[triangles.count - 1].v2 = baseVertexOffset + vIdx
                        } else {
                            triangles[triangles.count - 1].v3 = baseVertexOffset + vIdx
                        }
                    }
                }
            }
        }

        if shouldCancel?() == true { throw CancellationError() }
        guard !vertices.isEmpty, !triangles.isEmpty else {
            throw NSError(domain: "ModelExporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "No triangle geometry to export."])
        }

        progressHandler?(0.55, "Building 3MF XML structure...")

        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="http://microsoft.com">
          <resources>
            <basematerials id="1">
        """
        for (idx, hex) in colorHexList.enumerated() {
            xml += "\n      <base name=\"Material_\(idx)\" displaycolor=\"\(hex)\" />"
        }
        xml += """

            </basematerials>
            <object id="2" type="model" pid="1" pindex="0">
              <mesh>
                <vertices>
        """
        for v in vertices {
            xml += String(format: "\n          <vertex x=\"%.5f\" y=\"%.5f\" z=\"%.5f\" />", v.x, v.y, v.z)
        }
        xml += "\n        </vertices>\n        <triangles>"
        for t in triangles {
            xml += "\n          <triangle v1=\"\(t.v1)\" v2=\"\(t.v2)\" v3=\"\(t.v3)\" pid=\"1\" p1=\"\(t.p1)\" />"
        }
        xml += """

                </triangles>
              </mesh>
            </object>
          </resources>
          <build>
            <item objectid="2" />
          </build>
        </model>
        """

        let contentTypesXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://openxmlformats.org">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml" />
          <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml" />
        </Types>
        """

        let relsXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://openxmlformats.org">
          <Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://microsoft.com" />
        </Relationships>
        """

        progressHandler?(0.80, "Compressing 3MF archive...")

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let relsDir = tempDir.appendingPathComponent("_rels")
        let modelDir = tempDir.appendingPathComponent("3D")
        try FileManager.default.createDirectory(at: relsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)

        try contentTypesXML.write(to: tempDir.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
        try relsXML.write(to: relsDir.appendingPathComponent(".rels"), atomically: true, encoding: .utf8)
        try xml.write(to: modelDir.appendingPathComponent("3dmodel.model"), atomically: true, encoding: .utf8)

        let tempZip = tempDir.appendingPathComponent("output.3mf")
        let zipProcess = Process()
        zipProcess.currentDirectoryURL = tempDir
        zipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProcess.arguments = ["-qr", tempZip.path, "[Content_Types].xml", "_rels", "3D"]
        try zipProcess.run()
        zipProcess.waitUntilExit()

        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.moveItem(at: tempZip, to: url)
        progressHandler?(1.0, "Done")
    }

    // MARK: - VRML 2.0 (.wrl) Export
    private static func exportVRML(
        node: SCNNode,
        to url: URL,
        progressHandler: ((Double, String) -> Void)?,
        shouldCancel: (() -> Bool)?
    ) throws {
        progressHandler?(0.20, "Generating VRML 2.0...")

        var out = "#VRML V2.0 utf8\n# Exported by StepViewer\n\n"

        node.enumerateHierarchy { child, _ in
            if shouldCancel?() == true { return }
            guard let geo = child.geometry,
                  let vSource = geo.sources(for: .vertex).first else { return }

            let transform = child.presentation.worldTransform
            var pts: [SCNVector3] = []
            vSource.data.withUnsafeBytes { rawBuf in
                guard let basePtr = rawBuf.baseAddress else { return }
                for i in 0..<vSource.vectorCount {
                    let ptr = basePtr.advanced(by: vSource.dataOffset + i * vSource.dataStride)
                        .assumingMemoryBound(to: Float.self)
                    let local = SCNVector3(CGFloat(ptr[0]), CGFloat(ptr[1]), CGFloat(ptr[2]))
                    pts.append(transformPoint(local, by: transform))
                }
            }

            for (elIdx, element) in geo.elements.enumerated() where element.primitiveType == .triangles {
                let mat = geo.materials.isEmpty ? nil : geo.materials[elIdx % geo.materials.count]
                let nsColor = (mat?.diffuse.contents as? NSColor)?
                    .usingColorSpace(.sRGB)
                    ?? NSColor(srgbRed: 0.75, green: 0.75, blue: 0.78, alpha: 1.0)

                out += "Shape {\n  appearance Appearance {\n    material Material {\n"
                out += String(format: "      diffuseColor %.4f %.4f %.4f\n", nsColor.redComponent, nsColor.greenComponent, nsColor.blueComponent)
                out += "    }\n  }\n  geometry IndexedFaceSet {\n    solid FALSE\n    coord Coordinate {\n      point [\n"
                for p in pts {
                    out += String(format: "        %.5f %.5f %.5f,\n", p.x, p.y, p.z)
                }
                out += "      ]\n    }\n    coordIndex [\n"

                element.data.withUnsafeBytes { rawBuf in
                    guard let basePtr = rawBuf.baseAddress else { return }
                    for t in 0..<element.primitiveCount {
                        let i0: Int, i1: Int, i2: Int
                        if element.bytesPerIndex == 2 {
                            let p = basePtr.assumingMemoryBound(to: UInt16.self)
                            i0 = Int(p[t * 3]); i1 = Int(p[t * 3 + 1]); i2 = Int(p[t * 3 + 2])
                            } else {
                            let p = basePtr.assumingMemoryBound(to: UInt32.self)
                            i0 = Int(p[t * 3]); i1 = Int(p[t * 3 + 1]); i2 = Int(p[t * 3 + 2])
                            }
                            out += "        (i0), (i1), (i2), -1,\n"
                            }
                            }
                            out += "    ]\n  }\n}\n\n"
                            }
                            }
                            if shouldCancel?() == true { throw CancellationError() }
                            progressHandler?(0.85, "Writing .wrl file...")
                            try out.write(to: url, atomically: true, encoding: .utf8)
                            progressHandler?(1.0, "Done")
                            }
                            private static func transformPoint(_ p: SCNVector3, by m: SCNMatrix4) -> SCNVector3 {
                            let x = m.m11 * p.x + m.m21 * p.y + m.m31 * p.z + m.m41
                            let y = m.m12 * p.x + m.m22 * p.y + m.m32 * p.z + m.m42
                            let z = m.m13 * p.x + m.m23 * p.y + m.m33 * p.z + m.m43
                            return SCNVector3(x, y, z)
                            }
}

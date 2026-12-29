import SceneKit
import SwiftUI
import simd
import ModelIO
import SceneKit.ModelIO

enum CameraPreset: Equatable {
    case isometric
    case front
    case back
    case left
    case right
    case top
    case bottom
}

struct CameraTrigger: Equatable {
    let preset: CameraPreset
    let id = UUID()
}

enum SnapType: String {
    case vertex = "Vertex"
    case midpoint = "Midpoint"
    case holeCenter = "Hole Center"
    case surface = "Surface"
}

struct SnapResult {
    let worldPoint: SCNVector3
    let type: SnapType
}

struct InteractiveSceneView: NSViewRepresentable {
    let scene: SCNScene
    var isMeasureMode: Bool
    var isWireframe: Bool
    var isXRay: Bool
    var isSmoothShading: Bool
    let hasOwnColors: Bool
    var isOrthographic: Bool
    var cameraPresetTrigger: CameraTrigger?
    var snapshotTrigger: UUID?
    var onPointPicked: (SnapResult) -> Void
    var onSnapHover: ((SnapResult?) -> Void)?
    var onSnapshotReady: (NSImage) -> Void

    func makeNSView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.scene = scene
        scnView.allowsCameraControl = true
        scnView.autoenablesDefaultLighting = false
        scnView.antialiasingMode = .multisampling4X

        let clickRecognizer = NSClickGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleClick(_:))
        )
        scnView.addGestureRecognizer(clickRecognizer)

        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: context.coordinator,
            userInfo: nil
        )
        scnView.addTrackingArea(trackingArea)

        context.coordinator.scnView = scnView
        scnView.delegate = context.coordinator
        return scnView
    }

    func updateNSView(_ scnView: SCNView, context: Context) {
        let isNewScene = (scnView.scene !== scene)
        if isNewScene {
            scnView.scene = scene
            context.coordinator.invalidateSnapCache()
            context.coordinator.lastSmoothShadingState = nil
            if let mainCam = scene.rootNode.childNode(
                withName: "MainCamera", recursively: false)
            {
                scnView.pointOfView = mainCam
                let (center, _, radius) = computeModelWorldBounds(in: scene)
                let safeRadius = max(1.0, radius)
                scnView.defaultCameraController.target = center

                if let camera = mainCam.camera {
                    camera.wantsHDR = true
                    camera.wantsExposureAdaptation = false
                    camera.screenSpaceAmbientOcclusionIntensity = 0.0 
                }

            }
            ensureStudioLighting(in: scene)
   
        }

        context.coordinator.isMeasureMode = isMeasureMode
        context.coordinator.isWireframe = isWireframe
        context.coordinator.isXRay = isXRay
        context.coordinator.onPointPicked = onPointPicked
        context.coordinator.onSnapHover = onSnapHover

        if !isMeasureMode {
            context.coordinator.clearHoverMarker()
        }

if isNewScene || context.coordinator.lastSmoothShadingState != isSmoothShading {
            context.coordinator.lastSmoothShadingState = isSmoothShading
            applySmoothShading(in: scene, enabled: isSmoothShading)
        }

        applyShadingModes(
            in: scene,
            wireframe: isWireframe,
            xray: isXRay,
            hasOwnColors: hasOwnColors
        )

        let activeCamNode =
            scnView.pointOfView
            ?? scene.rootNode.childNode(
                withName: "MainCamera", recursively: false)
        if let camera = activeCamNode?.camera {
            if camera.usesOrthographicProjection != isOrthographic {
                camera.usesOrthographicProjection = isOrthographic
                if isOrthographic {
                    let (_, _, radius) = computeModelWorldBounds(in: scene)
                    camera.orthographicScale = Double(max(1.0, radius * 1.15))
                }
            }
        }

        if let trigger = cameraPresetTrigger,
            trigger.id != context.coordinator.lastCameraTriggerID
        {
            context.coordinator.lastCameraTriggerID = trigger.id
            applyCameraPreset(trigger.preset, in: scnView, scene: scene)
        }

        if let snapID = snapshotTrigger,
            snapID != context.coordinator.lastSnapshotID
        {
            context.coordinator.lastSnapshotID = snapID
            DispatchQueue.main.async {
                let image = scnView.snapshot()
                onSnapshotReady(image)
            }
        }
    }

private func ensureStudioLighting(in scene: SCNScene) {
        var hasLights = false
        scene.rootNode.enumerateHierarchy { node, _ in
            if node.light != nil { hasLights = true }
        }
        guard !hasLights else { return }

let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 900
        let keyNode = SCNNode()
        keyNode.light = keyLight
        keyNode.eulerAngles = SCNVector3(-CGFloat.pi / 4.0, -CGFloat.pi / 5.0, 0)
        scene.rootNode.addChildNode(keyNode)

let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.intensity = 520
        let fillNode = SCNNode()
        fillNode.light = fillLight
        fillNode.eulerAngles = SCNVector3(CGFloat.pi / 5.0, CGFloat.pi * 0.65, 0)
        scene.rootNode.addChildNode(fillNode)

let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.intensity = 450
        let ambientNode = SCNNode()
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)
    }

    private func buildCreaseEdgesNode(for geometry: SCNGeometry, angleThresholdDegrees: Float = 32.0) -> SCNNode? {
        guard let vertexSource = geometry.sources(for: .vertex).first else { return nil }
        let vertexCount = vertexSource.vectorCount
        guard vertexCount > 0 else { return nil }

        var positions = [SIMD3<Float>](repeating: .zero, count: vertexCount)
        vertexSource.data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            for i in 0..<vertexCount {
                let offset = vertexSource.dataOffset + i * vertexSource.dataStride
                let ptr = basePtr.advanced(by: offset).assumingMemoryBound(to: Float.self)
                positions[i] = SIMD3<Float>(ptr[0], ptr[1], ptr[2])
            }
        }

        let (bMin, bMax) = geometry.boundingBox
        let diag = simd_length(SIMD3<Float>(
            Float(bMax.x - bMin.x),
            Float(bMax.y - bMin.y),
            Float(bMax.z - bMin.z)
        ))
        let safeDiag = max(diag, 1e-4)
        let weldScale: Float = 100_000.0 / safeDiag
 
        let surfaceOffset: Float = 0.0

        var triangles: [(Int, Int, Int)] = []
        for element in geometry.elements where element.primitiveType == .triangles {
            let bpi = element.bytesPerIndex
            element.data.withUnsafeBytes { rawBuffer in
                guard let basePtr = rawBuffer.baseAddress else { return }
                for t in 0..<element.primitiveCount {
                    func idx(_ k: Int) -> Int {
                        let off = (t * 3 + k) * bpi
                        switch bpi {
                        case 2: return Int(basePtr.advanced(by: off).assumingMemoryBound(to: UInt16.self).pointee)
                        case 4: return Int(basePtr.advanced(by: off).assumingMemoryBound(to: UInt32.self).pointee)
                        default: return Int(basePtr.advanced(by: off).assumingMemoryBound(to: UInt8.self).pointee)
                        }
                    }
                    triangles.append((idx(0), idx(1), idx(2)))
                }
            }
        }

        struct WeldKey: Hashable {
            let x: Int64, y: Int64, z: Int64
            init(_ v: SIMD3<Float>, scale: Float) {
                x = Int64((v.x * scale).rounded())
                y = Int64((v.y * scale).rounded())
                z = Int64((v.z * scale).rounded())
            }
        }
        struct EdgeKey: Hashable {
            let a: WeldKey, b: WeldKey
            init(_ p1: SIMD3<Float>, _ p2: SIMD3<Float>, scale: Float) {
                let k1 = WeldKey(p1, scale: scale), k2 = WeldKey(p2, scale: scale)
                if (k1.x, k1.y, k1.z) < (k2.x, k2.y, k2.z) { a = k1; b = k2 } else { a = k2; b = k1 }
            }
        }

        var edgeFaces: [EdgeKey: [(p0: SIMD3<Float>, p1: SIMD3<Float>, normal: SIMD3<Float>)]] = [:]
        for (i0, i1, i2) in triangles {
            guard i0 < vertexCount, i1 < vertexCount, i2 < vertexCount else { continue }
            let p0 = positions[i0], p1 = positions[i1], p2 = positions[i2]
            let crossP = simd_cross(p1 - p0, p2 - p0)
            let len = simd_length(crossP)
            guard len > 1e-12 else { continue }
            let n = crossP / len

            for (u, v) in [(p0, p1), (p1, p2), (p2, p0)] {
                edgeFaces[EdgeKey(u, v, scale: weldScale), default: []].append((u, v, n))
            }
        }

        let cosLimit = cos(angleThresholdDegrees * .pi / 180.0)
        var lineVertices: [SCNVector3] = []
        var lineIndices: [UInt32] = []

        for (_, faces) in edgeFaces {
            let isCrease = faces.count == 1 || (faces.count >= 2 && simd_dot(faces[0].normal, faces[1].normal) < cosLimit)
            guard isCrease else { continue }

            var avgNormal = faces[0].normal
            if faces.count >= 2 {
                let sum = faces[0].normal + faces[1].normal
                let sLen = simd_length(sum)
                if sLen > 1e-6 { avgNormal = sum / sLen }
            }

            let v0 = faces[0].p0 + avgNormal * surfaceOffset
            let v1 = faces[0].p1 + avgNormal * surfaceOffset

            let baseIdx = UInt32(lineVertices.count)
            lineVertices.append(SCNVector3(v0.x, v0.y, v0.z))
            lineVertices.append(SCNVector3(v1.x, v1.y, v1.z))
            lineIndices.append(baseIdx)
            lineIndices.append(baseIdx + 1)
        }

        guard !lineIndices.isEmpty else { return nil }

let outVertexSource = SCNGeometrySource(vertices: lineVertices)
        let lineElement = SCNGeometryElement(indices: lineIndices, primitiveType: .line)
        let lineGeo = SCNGeometry(sources: [outVertexSource], elements: [lineElement])

        let lineMat = SCNMaterial()
        lineMat.lightingModel = .constant
        lineMat.diffuse.contents = NSColor(white: 0.08, alpha: 0.95)
        lineMat.writesToDepthBuffer = false
        lineMat.readsFromDepthBuffer = true
        lineMat.shaderModifiers = [
            .geometry: """
            #pragma body
            float4 clipPos = scn_node.modelViewProjectionTransform * float4(_geometry.position.xyz, 1.0);
            float bias = 0.002 * clipPos.w;
            float4 viewPos = scn_node.modelViewTransform * float4(_geometry.position.xyz, 1.0);
            viewPos.z += abs(viewPos.z) * 0.0025;
            _geometry.position.xyz = (scn_node.inverseModelViewTransform * viewPos).xyz;
            """
        ]
        lineGeo.materials = [lineMat]

let edgeNode = SCNNode(geometry: lineGeo)
        edgeNode.name = "CreaseEdgesOverlay"
        edgeNode.renderingOrder = 10
        return edgeNode
    }

private func computeSmoothNormals(for geometry: SCNGeometry, angleThresholdDegrees: Float) -> SCNGeometrySource? {
        guard let vertexSource = geometry.sources(for: .vertex).first else { return nil }
        
        let vertexCount = vertexSource.vectorCount
        guard vertexCount > 0 else { return nil }

var positions = [SIMD3<Float>](repeating: .zero, count: vertexCount)
        vertexSource.data.withUnsafeBytes { rawBuffer in
            let basePtr = rawBuffer.baseAddress!
            for i in 0..<vertexCount {
                let offset = vertexSource.dataOffset + i * vertexSource.dataStride
                let floatPtr = basePtr.advanced(by: offset).assumingMemoryBound(to: Float.self)
                positions[i] = SIMD3<Float>(floatPtr[0], floatPtr[1], floatPtr[2])
            }
        }

var triangleIndices: [(Int, Int, Int)] = []
        for element in geometry.elements where element.primitiveType == .triangles {
            let count = element.primitiveCount
            let bpi = element.bytesPerIndex
            element.data.withUnsafeBytes { rawBuffer in
                let basePtr = rawBuffer.baseAddress!
                for t in 0..<count {
                    func readIndex(_ idx: Int) -> Int {
                        let offset = idx * bpi
                        switch bpi {
                        case 2: return Int(basePtr.advanced(by: offset).assumingMemoryBound(to: UInt16.self).pointee)
                        case 4: return Int(basePtr.advanced(by: offset).assumingMemoryBound(to: UInt32.self).pointee)
                        default: return Int(basePtr.advanced(by: offset).assumingMemoryBound(to: UInt8.self).pointee)
                        }
                    }
                    triangleIndices.append((readIndex(t * 3), readIndex(t * 3 + 1), readIndex(t * 3 + 2)))
                }
            }
        }
        
        guard !triangleIndices.isEmpty else { return nil }

struct WeldKey: Hashable {
            let x: Int64, y: Int64, z: Int64
            init(_ v: SIMD3<Float>) {
                x = Int64((v.x * 10000.0).rounded())
                y = Int64((v.y * 10000.0).rounded())
                z = Int64((v.z * 10000.0).rounded())
            }
        }

var weldedMap: [WeldKey: [(triIndex: Int, normal: SIMD3<Float>)]] = [:]
        var faceNormals = [SIMD3<Float>](repeating: .zero, count: triangleIndices.count)
        
        for (tIdx, (i0, i1, i2)) in triangleIndices.enumerated() {
            let p0 = positions[i0], p1 = positions[i1], p2 = positions[i2]
            let crossProd = simd_cross(p1 - p0, p2 - p0)
            let len = simd_length(crossProd)
            let unitN = len > 1e-8 ? (crossProd / len) : SIMD3<Float>(0, 1, 0)
            faceNormals[tIdx] = unitN

for idx in [i0, i1, i2] {
                weldedMap[WeldKey(positions[idx]), default: []].append((tIdx, crossProd))
            }
        }

let cosThreshold = cos(angleThresholdDegrees * .pi / 180.0)
        var outNormals = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: vertexCount)
        
        for (tIdx, (i0, i1, i2)) in triangleIndices.enumerated() {
            let baseN = faceNormals[tIdx]
            for idx in [i0, i1, i2] {
                let neighbors = weldedMap[WeldKey(positions[idx])] ?? []
                var sum = SIMD3<Float>.zero
                for (nTriIdx, weightedN) in neighbors {
                    if simd_dot(baseN, faceNormals[nTriIdx]) >= cosThreshold {
                        sum += weightedN
                    }
                }
                let sLen = simd_length(sum)
                outNormals[idx] = sLen > 1e-8 ? (sum / sLen) : baseN
            }
        }
        
        let scnNormals = outNormals.map { SCNVector3($0.x, $0.y, $0.z) }
        return SCNGeometrySource(normals: scnNormals)
    }

    private func computeModelWorldBounds(in scene: SCNScene) -> (
        center: SCNVector3, size: SCNVector3, radius: CGFloat
    ) {
        guard
            let modelRoot = scene.rootNode.childNode(
                withName: "LoadedModelRoot", recursively: false)
        else {
            return (SCNVector3Zero, SCNVector3(50, 50, 50), 43.3)
        }

        var minW = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var maxW = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        var hasPoints = false

        modelRoot.enumerateHierarchy { node, _ in
            if node.name == "CadEdgesOverlay" { return }
            guard !node.isHidden, let geo = node.geometry else { return }
            let (bMin, bMax) = geo.boundingBox
            guard bMin.x <= bMax.x && bMin.y <= bMax.y && bMin.z <= bMax.z
            else { return }

            let corners: [SIMD4<Float>] = [
                SIMD4<Float>(Float(bMin.x), Float(bMin.y), Float(bMin.z), 1),
                SIMD4<Float>(Float(bMax.x), Float(bMin.y), Float(bMin.z), 1),
                SIMD4<Float>(Float(bMin.x), Float(bMax.y), Float(bMin.z), 1),
                SIMD4<Float>(Float(bMax.x), Float(bMax.y), Float(bMin.z), 1),
                SIMD4<Float>(Float(bMin.x), Float(bMin.y), Float(bMax.z), 1),
                SIMD4<Float>(Float(bMax.x), Float(bMin.y), Float(bMax.z), 1),
                SIMD4<Float>(Float(bMin.x), Float(bMax.y), Float(bMax.z), 1),
                SIMD4<Float>(Float(bMax.x), Float(bMax.y), Float(bMax.z), 1),
            ]

            let m = node.simdWorldTransform
            for c in corners {
                let w = simd_mul(m, c)
                let p = SIMD3<Float>(w.x, w.y, w.z)
                minW = simd_min(minW, p)
                maxW = simd_max(maxW, p)
                hasPoints = true
            }
        }

        if !hasPoints {
            let (bMin, bMax) = modelRoot.boundingBox
            let center = SCNVector3(
                (bMin.x + bMax.x) * 0.5, (bMin.y + bMax.y) * 0.5,
                (bMin.z + bMax.z) * 0.5)
            let sx = max(0.001, bMax.x - bMin.x)
            let sy = max(0.001, bMax.y - bMin.y)
            let sz = max(0.001, bMax.z - bMin.z)
            let rad = sqrt(sx * sx + sy * sy + sz * sz) * 0.5
            return (center, SCNVector3(sx, sy, sz), max(0.01, rad))
        }

        let centerV = (minW + maxW) * 0.5
        let sizeV = maxW - minW
        let radius = max(0.001, simd_length(sizeV) * 0.5)
        return (
            SCNVector3(
                CGFloat(centerV.x), CGFloat(centerV.y), CGFloat(centerV.z)),
            SCNVector3(CGFloat(sizeV.x), CGFloat(sizeV.y), CGFloat(sizeV.z)),
            CGFloat(radius)
        )
    }

    private func applyShadingModes(
        in scene: SCNScene,
        wireframe: Bool,
        xray: Bool,
        hasOwnColors: Bool
    ) {
        guard let modelNode = scene.rootNode.childNode(
            withName: "LoadedModelRoot", recursively: false
        ) else { return }

        modelNode.enumerateHierarchy { node, _ in
            if node.name == "CadEdgesOverlay" {
                node.isHidden = wireframe
                return
            }
            if node.name == "ExtrusionPaths" || node.name == "TravelPaths" { return }

            guard let geometry = node.geometry else { return }
            for material in geometry.materials {
                if material.lightingModel == .constant { continue }

                if material.value(forKey: "origLightingModel") == nil {
                    material.setValue(material.lightingModel.rawValue, forKey: "origLightingModel")
                }

                if #available(macOS 11.0, *) {
                    material.fillMode = wireframe ? .lines : .fill
                }

                if xray {
                    material.lightingModel = .blinn
                    material.transparency = 0.35
                    material.writesToDepthBuffer = false

                    let isUserTinted = (material.value(forKey: "origDiffuse") != nil)
                    let preserveOriginalColor = hasOwnColors || isUserTinted

                    if preserveOriginalColor {
                        material.transparencyMode = .aOne
                        material.blendMode = .alpha
                        material.isDoubleSided = false
                        material.multiply.contents = NSColor.white
                        material.emission.contents = NSColor.black
                        material.emission.intensity = 0.0
                    } else {
                        material.transparencyMode = .default
                        material.blendMode = .alpha
                        material.isDoubleSided = true
                        material.multiply.contents = NSColor(
                            red: 0.35, green: 0.62, blue: 0.95, alpha: 1.0
                        )
                        material.emission.contents = NSColor(
                            red: 0.10, green: 0.35, blue: 0.85, alpha: 1.0
                        )
                        material.emission.intensity = 0.45
                    }
                } else {
                    if let rawModel = material.value(forKey: "origLightingModel") as? String {
                        material.lightingModel = SCNMaterial.LightingModel(rawValue: rawModel)
                    }
                    material.transparency = 1.0
                    material.transparencyMode = .default
                    material.blendMode = .replace
                    material.writesToDepthBuffer = true
                    material.isDoubleSided = false
                    material.multiply.contents = NSColor.white
                    material.emission.contents = NSColor.black
                    material.emission.intensity = 0.0
                }
            }
        }
    }

    private func applySmoothShading(in scene: SCNScene, enabled: Bool) {
        guard let modelNode = scene.rootNode.childNode(
            withName: "LoadedModelRoot", recursively: false
        ) else { return }

        modelNode.enumerateHierarchy { node, _ in
            if node.name == "ExtrusionPaths" || node.name == "TravelPaths" || node.name == "CadEdgesOverlay" {
                return
            }
            guard let geo = node.geometry else { return }

            if enabled {
 
                if node.value(forKey: "origNormalsSource") == nil,
                   let origNormal = geo.sources(for: .normal).first {
                    node.setValue(origNormal, forKey: "origNormalsSource")
                }

                if node.value(forKey: "smoothNormalsSource") == nil {
                    if let smoothNormal = computeSmoothNormals(for: geo, angleThresholdDegrees: 30.0) {
                        node.setValue(smoothNormal, forKey: "smoothNormalsSource")
                    }
                }

                if let smoothNormal = node.value(forKey: "smoothNormalsSource") as? SCNGeometrySource {
                    replaceNormalSource(on: node, with: smoothNormal)
                }
            } else {
 
                guard let origNormal = node.value(forKey: "origNormalsSource") as? SCNGeometrySource else {
                    return
                }
                replaceNormalSource(on: node, with: origNormal)
            }
        }
    }

private func replaceNormalSource(on node: SCNNode, with normalSource: SCNGeometrySource) {
        guard let geo = node.geometry else { return }
        let otherSources = geo.sources.filter { $0.semantic != .normal }
        let newGeo = SCNGeometry(sources: otherSources + [normalSource], elements: geo.elements)
        newGeo.materials = geo.materials
        node.geometry = newGeo
    }

private func applyCameraPreset(
        _ preset: CameraPreset, in scnView: SCNView, scene: SCNScene
    ) {
        guard
            let mainCam = scene.rootNode.childNode(
                withName: "MainCamera", recursively: false),
            let camera = mainCam.camera
        else { return }

        let (center, _, radius) = computeModelWorldBounds(in: scene)
        let safeRadius = max(1.0, radius)

        camera.zNear = Double(max(0.01, safeRadius * 0.001))
        camera.zFar = Double(max(10_000.0, safeRadius * 100.0))

        let fovRad = CGFloat(camera.fieldOfView) * .pi / 180.0
        let fitDist = (safeRadius / sin(max(0.2, fovRad * 0.5))) * 1.35
        let distance = max(safeRadius * 2.2, fitDist)

        camera.usesOrthographicProjection = isOrthographic
        camera.orthographicScale = Double(safeRadius * 1.25)

        let dirX: CGFloat
        let dirY: CGFloat
        let dirZ: CGFloat

        switch preset {
        case .isometric:
            let ix: CGFloat = 0.75
            let iy: CGFloat = 0.55
            let iz: CGFloat = 0.95
            let len = sqrt(ix * ix + iy * iy + iz * iz)
            dirX = ix / len
            dirY = iy / len
            dirZ = iz / len
        case .front:
            dirX = 0.0
            dirY = 0.0
            dirZ = 1.0
        case .back:
            dirX = 0.0001
            dirY = 0.0
            dirZ = -1.0
        case .left:
            dirX = -1.0
            dirY = 0.0
            dirZ = 0.0
        case .right:
            dirX = 1.0
            dirY = 0.0
            dirZ = 0.0
        case .top:
            dirX = 0.0
            dirY = 1.0
            dirZ = 0.0001
        case .bottom:
            dirX = 0.0
            dirY = -1.0
            dirZ = 0.0001
        }

        let newPos = SCNVector3(
            center.x + dirX * distance,
            center.y + dirY * distance,
            center.z + dirZ * distance
        )

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.0

        mainCam.removeAllAnimations()
        scnView.pointOfView = mainCam
        mainCam.position = newPos
        mainCam.look(
            at: center, up: SCNVector3(0, 1, 0),
            localFront: SCNVector3(0, 0, -1))

        let controller = scnView.defaultCameraController
        controller.target = center
        controller.clearRoll()

        SCNTransaction.commit()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isMeasureMode: isMeasureMode,
            isWireframe: isWireframe,
            isXRay: isXRay,
            onPointPicked: onPointPicked,
            onSnapHover: onSnapHover
        )
    }

    // MARK: - Coordinator & Engineering Snapping

    class Coordinator: NSResponder {
        weak var scnView: SCNView?
        var isMeasureMode: Bool
        var isWireframe: Bool
        var isXRay: Bool
        var lastSmoothShadingState: Bool?
        var onPointPicked: (SnapResult) -> Void
        var onSnapHover: ((SnapResult?) -> Void)?
        var lastCameraTriggerID: UUID?
        var lastSnapshotID: UUID?
        
        private var cachedSnapVertices: [SIMD3<Float>] = []
        private var cachedMidpoints: [SIMD3<Float>] = []
        private var cachedHoleCenters: [(center: SIMD3<Float>, radius: Float)] = []
        private var cachedEdgeSegments: [(SIMD3<Float>, SIMD3<Float>)] = []
        private var isCacheBuilt = false
        private var currentSnap: SnapResult?
        
        private var hoverMarkerBaseRadius: CGFloat = 1.0
        private let markerScaleQueue = DispatchQueue(label: "StepViewer.markerScale")
        
        private var hoverMarkerNode: SCNNode?
               private var hoverSphereMat: SCNMaterial?
               private var hoverCrossMat: SCNMaterial?
        
        init(
            isMeasureMode: Bool,
            isWireframe: Bool,
            isXRay: Bool,
            onPointPicked: @escaping (SnapResult) -> Void,
            onSnapHover: ((SnapResult?) -> Void)?
        ) {
            self.isMeasureMode = isMeasureMode
            self.isWireframe = isWireframe
            self.isXRay = isXRay
            self.onPointPicked = onPointPicked
            self.onSnapHover = onSnapHover
            super.init()
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func invalidateSnapCache() {
            hoverMarkerNode = nil
            cachedSnapVertices.removeAll()
            cachedMidpoints.removeAll()
            cachedHoleCenters.removeAll()
            cachedEdgeSegments.removeAll()
            isCacheBuilt = false
            currentSnap = nil
        }
        
        func clearHoverMarker() {
                    currentSnap = nil
                    SCNTransaction.begin()
                    SCNTransaction.animationDuration = 0
                    hoverMarkerNode?.isHidden = true
                    SCNTransaction.commit()
                }
        
        private func ensureHoverMarker(in scene: SCNScene) -> SCNNode {
                    if let existing = hoverMarkerNode, existing.parent === scene.rootNode {
                        return existing
                    }

                    let markerNode = SCNNode()
                    markerNode.name = "SnapHoverMarker"
                    markerNode.isHidden = true

                    let sphere = SCNSphere(radius: 1.0)
                    sphere.segmentCount = 24
                    let sphereMat = SCNMaterial()
                    sphereMat.transparencyMode = .aOne
                    sphereMat.lightingModel = .constant
                    sphereMat.writesToDepthBuffer = false
                    sphereMat.readsFromDepthBuffer = false
                    sphereMat.blendMode = .alpha
                    sphere.materials = [sphereMat]

                    let sphereNode = SCNNode(geometry: sphere)
                    sphereNode.renderingOrder = 200
                    markerNode.addChildNode(sphereNode)

                    let crossMat = SCNMaterial()
                    crossMat.diffuse.contents = NSColor.white.withAlphaComponent(0.95)
                    crossMat.lightingModel = .constant
                    crossMat.writesToDepthBuffer = false
                    crossMat.readsFromDepthBuffer = false

                    let armH = SCNBox(width: 1.85, height: 0.11, length: 0.11, chamferRadius: 0)
                    let armV = SCNBox(width: 0.11, height: 1.85, length: 0.11, chamferRadius: 0)
                    armH.materials = [crossMat]
                    armV.materials = [crossMat]

                    let nodeH = SCNNode(geometry: armH)
                    let nodeV = SCNNode(geometry: armV)
                    nodeH.renderingOrder = 199
                    nodeV.renderingOrder = 199
                    markerNode.addChildNode(nodeH)
                    markerNode.addChildNode(nodeV)

                    let billboard = SCNBillboardConstraint()
                    billboard.freeAxes = .all
                    markerNode.constraints = [billboard]

                    scene.rootNode.addChildNode(markerNode)
                    self.hoverMarkerNode = markerNode
                    self.hoverSphereMat = sphereMat
                    self.hoverCrossMat = crossMat
                    return markerNode
                }
        
        override func mouseMoved(with event: NSEvent) {
            guard isMeasureMode, let view = scnView else { return }
            let location = view.convert(event.locationInWindow, from: nil)
            let snap = findBestSnapPoint(at: location, in: view)
            currentSnap = snap
            updateHoverMarker(snap, in: view)
            onSnapHover?(snap)
        }
        
        @objc func handleClick(_ recognizer: NSClickGestureRecognizer) {
            guard isMeasureMode, let view = scnView else { return }
            let location = recognizer.location(in: view)
            guard let snap = findBestSnapPoint(at: location, in: view) else {
                return
            }
            currentSnap = snap
            updateHoverMarker(snap, in: view)
            onPointPicked(snap)
        }
        
        private func screenConstantRadius(
            at worldPos: SCNVector3, desiredPixels: CGFloat, in view: SCNView
        ) -> CGFloat {
            let p0 = view.projectPoint(worldPos)
            let p1 = SCNVector3(p0.x + desiredPixels, p0.y, p0.z)
            let w1 = view.unprojectPoint(p1)
            let dx = w1.x - worldPos.x
            let dy = w1.y - worldPos.y
            let dz = w1.z - worldPos.z
            let r = sqrt(dx * dx + dy * dy + dz * dz)
            return max(0.00001, r)
        }
        
        func screenConstantWorldRadius(
            _ pixels: CGFloat, at worldPos: SCNVector3, in view: SCNView
        ) -> CGFloat {
            let p0 = view.projectPoint(worldPos)
            let p1 = SCNVector3(p0.x + pixels, p0.y, p0.z)
            let w1 = view.unprojectPoint(p1)
            let dx = w1.x - worldPos.x
            let dy = w1.y - worldPos.y
            let dz = w1.z - worldPos.z
            return max(0.000001, sqrt(dx * dx + dy * dy + dz * dz))
        }
        
        private func updateHoverMarker(_ snap: SnapResult?, in view: SCNView) {
                  guard let scene = view.scene else { return }

                  SCNTransaction.begin()
                  SCNTransaction.animationDuration = 0
                  defer { SCNTransaction.commit() }

                  guard let snap = snap else {
                      hoverMarkerNode?.isHidden = true
                      return
                  }

                  let markerNode = ensureHoverMarker(in: scene)
                  markerNode.position = snap.worldPoint

                  let desiredWorld = screenConstantRadius(
                      at: snap.worldPoint, desiredPixels: 11.0, in: view)
                  let initialScale = desiredWorld / max(0.000001, hoverMarkerBaseRadius)
                  markerNode.scale = SCNVector3(initialScale, initialScale, initialScale)

                  let snapColor: NSColor
                  switch snap.type {
                  case .holeCenter: snapColor = NSColor.systemGreen
                  case .vertex: snapColor = NSColor.systemBlue
                  case .midpoint: snapColor = NSColor.systemOrange
                  case .surface: snapColor = NSColor.systemYellow
                  }

                  hoverSphereMat?.diffuse.contents = snapColor.withAlphaComponent(0.40)
                  hoverSphereMat?.transparent.contents = NSColor(white: 1.0, alpha: 0.40)
                  hoverCrossMat?.emission.contents = snapColor.withAlphaComponent(0.85)
                  markerNode.isHidden = false
              }
        
        private func findBestSnapPoint(
            at screenPoint: NSPoint, in view: SCNView
        ) -> SnapResult? {
            guard let scene = view.scene,
                  let modelRoot = scene.rootNode.childNode(
                    withName: "LoadedModelRoot", recursively: false)
            else {
                return nil
            }
            if !isCacheBuilt {
                buildSnapCache(from: modelRoot)
            }
            
            let snapRadiusPx: CGFloat = 20.0
            
            if let centerPt = nearestHoleCenter(to: screenPoint, in: view) {
                return SnapResult(worldPoint: centerPt, type: .holeCenter)
            }
            
            if let vertexPt = nearestProjectedPoint(
                in: cachedSnapVertices, to: screenPoint, maxPx: snapRadiusPx,
                in: view)
            {
                return SnapResult(worldPoint: vertexPt, type: .vertex)
            }
            if let midPt = nearestProjectedPoint(
                in: cachedMidpoints, to: screenPoint, maxPx: snapRadiusPx,
                in: view)
            {
                return SnapResult(worldPoint: midPt, type: .midpoint)
            }
            
            if isWireframe || isXRay {
                if let edgePt = nearestPointOnProjectedEdges(
                    to: screenPoint, maxPx: snapRadiusPx, in: view)
                {
                    return SnapResult(worldPoint: edgePt, type: .surface)
                }
            }
            
            let hitOptions: [SCNHitTestOption: Any] = [
                .searchMode: SCNHitTestSearchMode.closest.rawValue,
                .ignoreHiddenNodes: true,
                .boundingBoxOnly: false,
            ]
            
            let hits = view.hitTest(screenPoint, options: hitOptions)
            let validHit = hits.first(where: { hit in
                var cur: SCNNode? = hit.node
                while let n = cur {
                    if n.name == "GridNode" || n.name == "MeasureOverlay"
                        || n.name == "SnapHoverMarker"
                    {
                        return false
                    }
                    cur = n.parent
                }
                return true
            })
            
            if let hit = validHit {
                return SnapResult(
                    worldPoint: hit.worldCoordinates, type: .surface)
            }
            
            if let edgePt = nearestPointOnProjectedEdges(
                to: screenPoint, maxPx: snapRadiusPx, in: view)
            {
                return SnapResult(worldPoint: edgePt, type: .surface)
            }
            
            return nil
        }
        
        private func nearestPointOnProjectedEdges(
            to screenPoint: NSPoint,
            maxPx: CGFloat,
            in view: SCNView
        ) -> SCNVector3? {
            guard !cachedEdgeSegments.isEmpty else { return nil }
            var bestDistSq = maxPx * maxPx
            var bestWorld: SCNVector3?
            
            let step = max(1, cachedEdgeSegments.count / 40_000)
            var i = 0
            while i < cachedEdgeSegments.count {
                let (a, b) = cachedEdgeSegments[i]
                let wA = SCNVector3(CGFloat(a.x), CGFloat(a.y), CGFloat(a.z))
                let wB = SCNVector3(CGFloat(b.x), CGFloat(b.y), CGFloat(b.z))
                let pA = view.projectPoint(wA)
                let pB = view.projectPoint(wB)
                
                if pA.z > 0 && pA.z < 1.0 && pB.z > 0 && pB.z < 1.0 {
                    let vx = pB.x - pA.x
                    let vy = pB.y - pA.y
                    let lenSq = vx * vx + vy * vy
                    let t: CGFloat
                    if lenSq > 1e-6 {
                        t = max(
                            0.0,
                            min(
                                1.0,
                                ((screenPoint.x - pA.x) * vx
                                 + (screenPoint.y - pA.y) * vy) / lenSq))
                    } else {
                        t = 0.0
                    }
                    let projX = pA.x + t * vx
                    let projY = pA.y + t * vy
                    let dx = projX - screenPoint.x
                    let dy = projY - screenPoint.y
                    let dSq = dx * dx + dy * dy
                    if dSq < bestDistSq {
                        bestDistSq = dSq
                        bestWorld = SCNVector3(
                            wA.x + t * (wB.x - wA.x),
                            wA.y + t * (wB.y - wA.y),
                            wA.z + t * (wB.z - wA.z)
                        )
                    }
                }
                i += step
            }
            return bestWorld
        }

private func nearestHoleCenter(
            to screenPoint: NSPoint, in view: SCNView
        ) -> SCNVector3? {
            guard !cachedHoleCenters.isEmpty else { return nil }
            var bestDistSq = CGFloat.greatestFiniteMagnitude
            var bestWorld: SCNVector3?
            let step = max(1, cachedHoleCenters.count / 80_000)
            var i = 0
            while i < cachedHoleCenters.count {
                let (c, rWorld) = cachedHoleCenters[i]
                let w = SCNVector3(CGFloat(c.x), CGFloat(c.y), CGFloat(c.z))
                let p = view.projectPoint(w)
                guard p.z > 0 && p.z < 1.0 else { i += step; continue }

                let wOffsetX = SCNVector3(CGFloat(c.x + rWorld), CGFloat(c.y), CGFloat(c.z))
                let wOffsetY = SCNVector3(CGFloat(c.x), CGFloat(c.y + rWorld), CGFloat(c.z))
                let pX = view.projectPoint(wOffsetX)
                let pY = view.projectPoint(wOffsetY)
                let rPxX = sqrt((pX.x - p.x) * (pX.x - p.x) + (pX.y - p.y) * (pX.y - p.y))
                let rPxY = sqrt((pY.x - p.x) * (pY.x - p.x) + (pY.y - p.y) * (pY.y - p.y))
                let rPx = (rPxX + rPxY) * 0.5

let snapR = max(5.0, min(16.0, rPx * 0.85))

                let dx = p.x - screenPoint.x
                let dy = p.y - screenPoint.y
                let dSq = dx * dx + dy * dy

                if dSq <= snapR * snapR && dSq < bestDistSq {
                    bestDistSq = dSq
                    bestWorld = w
                }
                i += step
            }
            return bestWorld
        }
        
        private func nearestProjectedPoint(
            in points: [SIMD3<Float>],
            to screenPoint: NSPoint,
            maxPx: CGFloat,
            in view: SCNView
        ) -> SCNVector3? {
            guard !points.isEmpty else { return nil }
            var bestDistSq = maxPx * maxPx
            var bestWorld: SCNVector3?
            let step = max(1, points.count / 80_000)
            var i = 0
            while i < points.count {
                let p = points[i]
                let world = SCNVector3(CGFloat(p.x), CGFloat(p.y), CGFloat(p.z))
                let proj = view.projectPoint(world)
                if proj.z > 0 && proj.z < 1.0 {
                    let dx = proj.x - screenPoint.x
                    let dy = proj.y - screenPoint.y
                    let dSq = dx * dx + dy * dy
                    if dSq < bestDistSq {
                        bestDistSq = dSq
                        bestWorld = world
                    }
                }
                i += step
            }
            return bestWorld
        }
        
        private func buildSnapCache(from modelRoot: SCNNode) {
            isCacheBuilt = true
            var uniqueVertices = Set<SIMD3<Int32>>()
            var verts: [SIMD3<Float>] = []
            var mids: [SIMD3<Float>] = []
            var centers: [(center: SIMD3<Float>, radius: Float)] = []
            var edges: [(SIMD3<Float>, SIMD3<Float>)] = []
            var uniqueCenters = Set<SIMD3<Int32>>()
            
            func quantize(_ v: SIMD3<Float>, scale: Float = 100.0) -> SIMD3<
                Int32
            > {
                SIMD3<Int32>(
                    Int32((v.x * scale).rounded()),
                    Int32((v.y * scale).rounded()),
                    Int32((v.z * scale).rounded())
                )
            }
            
            modelRoot.enumerateHierarchy { node, _ in
                guard !node.isHidden,
                      let geometry = node.geometry,
                      let vSource = geometry.sources(for: .vertex).first
                else { return }
                let stride = vSource.dataStride
                let offset = vSource.dataOffset
                guard vSource.componentsPerVector >= 3,
                      vSource.bytesPerComponent == 4
                else { return }
                let transform = node.simdWorldTransform
                var nodeVerts: [SIMD3<Float>] = []
                nodeVerts.reserveCapacity(vSource.vectorCount)
                
                vSource.data.withUnsafeBytes { rawBuffer in
                    guard let baseAddr = rawBuffer.baseAddress else { return }
                    for i in 0..<vSource.vectorCount {
                        let ptr = baseAddr.advanced(by: i * stride + offset)
                            .assumingMemoryBound(to: Float.self)
                        let local = SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1.0)
                        let world4 = simd_mul(transform, local)
                        let w = SIMD3<Float>(world4.x, world4.y, world4.z)
                        nodeVerts.append(w)
                        let key = quantize(w)
                        if uniqueVertices.insert(key).inserted {
                            verts.append(w)
                        }
                    }
                }
                
                for element in geometry.elements {
                    let bpi = element.bytesPerIndex
                    element.data.withUnsafeBytes { idxBuf in
                        guard let idxBase = idxBuf.baseAddress else { return }
                        func readIdx(_ pos: Int) -> Int {
                            if bpi == 2 {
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
                        
                        if element.primitiveType == .triangles {
                            let step = max(1, element.primitiveCount / 25_000)
                            var t = 0
                            while t < element.primitiveCount {
                                let i0 = readIdx(t * 3)
                                let i1 = readIdx(t * 3 + 1)
                                let i2 = readIdx(t * 3 + 2)
                                if i0 < nodeVerts.count && i1 < nodeVerts.count
                                    && i2 < nodeVerts.count
                                {
                                    let a = nodeVerts[i0]
                                    let b = nodeVerts[i1]
                                    let c = nodeVerts[i2]
                                    mids.append((a + b) * 0.5)
                                    mids.append((b + c) * 0.5)
                                    mids.append((c + a) * 0.5)
                                    edges.append((a, b))
                                    edges.append((b, c))
                                    edges.append((c, a))
                                }
                                t += step
                            }
                        } else if element.primitiveType == .line {
                            var arcChain: [SIMD3<Float>] = []
                            let step = max(1, element.primitiveCount / 30_000)
                            var l = 0
                            while l < element.primitiveCount {
                                let i0 = readIdx(l * 2)
                                let i1 = readIdx(l * 2 + 1)
                                if i0 < nodeVerts.count && i1 < nodeVerts.count
                                {
                                    let a = nodeVerts[i0]
                                    let b = nodeVerts[i1]
                                    mids.append((a + b) * 0.5)
                                    edges.append((a, b))
                                    if arcChain.isEmpty {
                                        arcChain.append(a)
                                        arcChain.append(b)
                                    } else if simd_distance(arcChain.last!, a)
                                                < 0.01
                                    {
                                        arcChain.append(b)
                                        if arcChain.count >= 4 {
                                            let pA = arcChain[
                                                arcChain.count - 4]
                                            let pB = arcChain[
                                                arcChain.count - 3]
                                            let pC = arcChain[
                                                arcChain.count - 2]
                                            let pD = arcChain[
                                                arcChain.count - 1]
                                            
                                            if let c1 = circumcenter3D(pA, pB, pC),
                                               let c2 = circumcenter3D(pB, pC, pD),
                                               simd_distance(c1, c2) < 0.05
                                            {
                                                let cKey = quantize(c1, scale: 20.0)
                                                if uniqueCenters.insert(cKey).inserted {
                                                    let r = (simd_distance(c1, pA) + simd_distance(c1, pD)) * 0.5
                                                    centers.append((c1, max(0.0001, r)))
                                                }
                                            }
                                            
                                        }
                                    } else {
                                        arcChain = [a, b]
                                    }
                                }
                                l += step
                            }
                        }
                    }
                }
            }
            
            if verts.count >= 12 {
                detectMeshHoleCenters(
                    from: modelRoot, into: &centers, uniqueKeys: &uniqueCenters)
            }
            self.cachedSnapVertices = verts
            self.cachedMidpoints = mids
            self.cachedHoleCenters = centers
            self.cachedEdgeSegments = edges
        }
        
        private func detectMeshHoleCenters(
            from modelRoot: SCNNode,
            into centers: inout [(center: SIMD3<Float>, radius: Float)],
            uniqueKeys: inout Set<SIMD3<Int32>>
        ) {
            struct EdgeKey: Hashable {
                let a: SIMD3<Int32>
                let b: SIMD3<Int32>
                init(_ p1: SIMD3<Float>, _ p2: SIMD3<Float>) {
                    let q1 = SIMD3<Int32>(
                        Int32((p1.x * 100).rounded()),
                        Int32((p1.y * 100).rounded()),
                        Int32((p1.z * 100).rounded()))
                    let q2 = SIMD3<Int32>(
                        Int32((p2.x * 100).rounded()),
                        Int32((p2.y * 100).rounded()),
                        Int32((p2.z * 100).rounded()))
                    if (q1.x, q1.y, q1.z) < (q2.x, q2.y, q2.z) {
                        self.a = q1
                        self.b = q2
                    } else {
                        self.a = q2
                        self.b = q1
                    }
                }
            }
            
            modelRoot.enumerateHierarchy { node, _ in
                guard !node.isHidden,
                      let geo = node.geometry,
                      let vSource = geo.sources(for: .vertex).first
                else { return }
                let stride = vSource.dataStride
                let offset = vSource.dataOffset
                guard vSource.componentsPerVector >= 3,
                      vSource.bytesPerComponent == 4
                else { return }
                let transform = node.simdWorldTransform
                var pts: [SIMD3<Float>] = []
                pts.reserveCapacity(vSource.vectorCount)
                
                vSource.data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    for i in 0..<vSource.vectorCount {
                        let ptr = base.advanced(by: i * stride + offset)
                            .assumingMemoryBound(to: Float.self)
                        let w4 = simd_mul(
                            transform, SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1.0)
                        )
                        pts.append(SIMD3<Float>(w4.x, w4.y, w4.z))
                    }
                }
                
                var edgeNormals:
                [EdgeKey: (
                    n: SIMD3<Float>, p1: SIMD3<Float>, p2: SIMD3<Float>,
                    isSharp: Bool
                )] = [:]
                for el in geo.elements where el.primitiveType == .triangles {
                    let bpi = el.bytesPerIndex
                    guard el.primitiveCount <= 120_000 else { continue }
                    el.data.withUnsafeBytes { idxBuf in
                        guard let idxBase = idxBuf.baseAddress else { return }
                        func idx(_ p: Int) -> Int {
                            bpi == 2
                            ? Int(
                                idxBase.advanced(by: p * 2)
                                    .assumingMemoryBound(to: UInt16.self)
                                    .pointee)
                            : Int(
                                idxBase.advanced(by: p * 4)
                                    .assumingMemoryBound(to: UInt32.self)
                                    .pointee)
                        }
                        for t in 0..<el.primitiveCount {
                            let i0 = idx(t * 3)
                            let i1 = idx(t * 3 + 1)
                            let i2 = idx(t * 3 + 2)
                            guard i0 < pts.count, i1 < pts.count, i2 < pts.count
                            else { continue }
                            let a = pts[i0]
                            let b = pts[i1]
                            let c = pts[i2]
                            let n = simd_normalize(simd_cross(b - a, c - a))
                            guard !n.x.isNaN else { continue }
                            for (p1, p2) in [(a, b), (b, c), (c, a)] {
                                let key = EdgeKey(p1, p2)
                                if let existing = edgeNormals[key] {
                                    if simd_dot(existing.n, n) < 0.8 {
                                        edgeNormals[key] = (
                                            existing.n, p1, p2, true
                                        )
                                    }
                                } else {
                                    edgeNormals[key] = (n, p1, p2, false)
                                }
                            }
                        }
                    }
                }
                
                let sharpEdges = edgeNormals.values.filter { $0.isSharp }
                var adj: [SIMD3<Int32>: [SIMD3<Float>]] = [:]
                func qKey(_ v: SIMD3<Float>) -> SIMD3<Int32> {
                    SIMD3<Int32>(
                        Int32((v.x * 100).rounded()),
                        Int32((v.y * 100).rounded()),
                        Int32((v.z * 100).rounded()))
                }
                for e in sharpEdges {
                    adj[qKey(e.p1), default: []].append(e.p2)
                    adj[qKey(e.p2), default: []].append(e.p1)
                }
                
                for (k, neighbors) in adj where neighbors.count == 2 {
                    let pB = SIMD3<Float>(
                        Float(k.x) / 100, Float(k.y) / 100, Float(k.z) / 100)
                    let pA = neighbors[0]
                    let pC = neighbors[1]
                    if let center = circumcenter3D(pA, pB, pC) {
                        let cKey = SIMD3<Int32>(
                            Int32((center.x * 10).rounded()),
                            Int32((center.y * 10).rounded()),
                            Int32((center.z * 10).rounded())
                        )
                        if uniqueKeys.insert(cKey).inserted {
                            let r = (simd_distance(center, pA) + simd_distance(center, pC)) * 0.5
                            centers.append((center, max(0.0001, r)))
                        }
                    }
                }
            }
        }
        
        private func circumcenter3D(
            _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>
        ) -> SIMD3<Float>? {
            let ac = c - a
            let ab = b - a
            let abXac = simd_cross(ab, ac)
            let denom = 2.0 * simd_length_squared(abXac)
            guard denom > 1e-6 else { return nil }
            let term1 = simd_cross(abXac, ab) * simd_length_squared(ac)
            let term2 = simd_cross(ac, abXac) * simd_length_squared(ab)
            let center = a + (term1 + term2) / denom
            let radius = simd_distance(center, a)
            guard radius > 0.1 && radius < 500.0 else { return nil }
            return center
        }
        // MARK: - Screen-constant marker scaling
        
        private func currentWorldRadiusForPixels(
            _ pixels: CGFloat, at worldPos: SCNVector3, in view: SCNView
        ) -> CGFloat {
            let p0 = view.projectPoint(worldPos)
            let p1 = SCNVector3(p0.x + pixels, p0.y, p0.z)
            let w1 = view.unprojectPoint(p1)
            let dx = w1.x - worldPos.x
            let dy = w1.y - worldPos.y
            let dz = w1.z - worldPos.z
            return max(0.000001, sqrt(dx * dx + dy * dy + dz * dz))
        }
    }

} 

extension InteractiveSceneView.Coordinator: SCNSceneRendererDelegate {
    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let view = scnView else { return }

        SCNTransaction.lock()
        defer { SCNTransaction.unlock() }

if let marker = hoverMarkerNode, !marker.isHidden, let snap = currentSnap {
            let desired = screenConstantRadius(
                at: snap.worldPoint, desiredPixels: 11.0, in: view)
            let scale = desired / max(0.000001, hoverMarkerBaseRadius)
            marker.scale = SCNVector3(scale, scale, scale)
        }

if let overlay = view.scene?.rootNode.childNode(
            withName: "MeasureOverlay", recursively: false)
        {
            overlay.enumerateChildNodes { child, _ in
                guard child.name == "MeasurePointMarker" else { return }
                let desired = screenConstantRadius(
                    at: child.worldPosition, desiredPixels: 9.0, in: view)
                child.scale = SCNVector3(desired, desired, desired)
            }
        }
    }
}

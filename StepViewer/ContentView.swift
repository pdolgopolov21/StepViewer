import ObjectiveC
import SceneKit
import SwiftUI
import UniformTypeIdentifiers

final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _isCancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCancelled
    }

    func cancel() {
        lock.lock()
        _isCancelled = true
        lock.unlock()
    }
}

struct ContentView: View {
    @Binding var isImporting: Bool
    @Binding var isExporting: Bool
    @Binding var externalFileURL: URL?
    @Binding var showDarkGrid: Bool
    @Binding var showModelInfo: Bool
    
    @Binding var isWireframe: Bool
    @Binding var isXRay: Bool
    @Binding var isOrthographic: Bool
    @Binding var isMeasureMode: Bool
    @Binding var isLightPanelVisible: Bool
    @Binding var cameraPresetTrigger: CameraTrigger?
    @Binding var snapshotTrigger: UUID?
    
    @State private var scene = SCNScene()
    @State private var windowTitle: String = "StepViewer"
    @State private var isDropTargeted = false
    @State private var hasLoadedModel = false
    @State private var isLoading = false
    @State private var loadingFileName = ""
    @State private var modelStats: ModelStats?
    
    @State private var loadProgress: Double = 0.0
    @State private var loadStage: String = ""
    
    @State private var currentFileURL: URL?
    @State private var currentFileIsSecurityScoped = false
    @State private var currentModelNode: SCNNode?
    
    @State private var measurePoint1: SCNVector3?
    @State private var measurePoint2: SCNVector3?
    @State private var hoverSnapType: SnapType?
    
    @State private var gcodeLayerMap: GCodeLayerMap?
    @State private var selectedGCodeLayer: Double = 0
    
    @State private var currentCancellationToken: CancellationToken?
    @State private var spinnerWorkItem: DispatchWorkItem?
    
    @State private var oceanBackground: OceanBackgroundScene?
    @State private var oceanTimer: Timer?
    
    private let darkGridBackgroundColor = NSColor( red: 0.18, green: 0.19, blue: 0.22, alpha: 1.0)
    
    @State private var lightIntensity: Double = 0.7
    @State private var tintColor: Color = Color(red: 0.55, green: 0.55, blue: 0.58)
    @State private var tintNSColor: NSColor = NSColor(red: 0.55, green: 0.55, blue: 0.58, alpha: 1.0)
    @State private var isTintUserApplied = false
    
    private static let presetColors: [Color] = [
        Color(red: 0.55, green: 0.55, blue: 0.58),
        Color(red: 0.85, green: 0.25, blue: 0.25),
        Color(red: 0.25, green: 0.65, blue: 0.35),
        Color(red: 0.25, green: 0.45, blue: 0.85),
        Color(red: 0.71, green: 0.51, blue: 0.35),
        Color(red: 0.55, green: 0.35, blue: 0.75),
    ]
    
    private func applyConstantLineBrightness(intensity: Float, in rootNode: SCNNode) {
        let t = max(0.0, min(1.0, (intensity - 0.1) / 3.9))
        let linearFactor = 0.25 + Double(t) * 1.25
        let perceptual = CGFloat(pow(linearFactor, 1.0 / 2.2))
        let multColor = NSColor(srgbRed: perceptual, green: perceptual, blue: perceptual, alpha: 1.0)

        rootNode.enumerateHierarchy { node, _ in
            if node.name == "TravelPaths" { return }
            guard let geometry = node.geometry else { return }
            for material in geometry.materials where material.lightingModel == .constant {
                material.multiply.contents = multColor
            }
        }
    }

    
    private let supportedExtensions = [
        "step", "stp",
        "igs", "iges", "brep",
        "stl", "obj", "ply",
        "3ds", "dae", "3mf", "wrl",
        "gcode", "nc", "tap",
        "dxf",
        "gbr", "ger", "gtl", "gbl", "gts", "gbs", "gto", "gbo", "drl",
    ]
    
    private var supportedTypes: [UTType] {
        supportedExtensions.compactMap { UTType(filenameExtension: $0) }
    }
    
    private static let gcodeExtensions: Set<String> = [
        "gcode", "nc", "tap"
    ]

    private func isGCodeFormat(_ url: URL) -> Bool {
        Self.gcodeExtensions.contains(url.pathExtension.lowercased())
    }

    private static let ownColorExtensions: Set<String> = [
        "step", "stp", "igs", "iges", "obj", "dae", "3mf", "wrl"
    ]

    private static let lineExtensions: Set<String> = [
        "gcode", "nc", "tap",
        "dxf",
        "gbr", "ger", "gtl", "gbl", "gts", "gbs", "gto", "gbo", "drl"
    ]


    private func formatHasOwnColors(_ url: URL) -> Bool {
        Self.ownColorExtensions.contains(url.pathExtension.lowercased())
    }

    private func isLineFormat(_ url: URL) -> Bool {
        Self.lineExtensions.contains(url.pathExtension.lowercased())
    }
    
        /*private func applyLighting(intensity: Float) {
        let base = CGFloat(intensity)

        // 1. Key light — направленный (directional), даёт объём и тени
        if let keyNode = scene.rootNode.childNode(withName: "KeyLight", recursively: false) {
            keyNode.light?.intensity = max(300, base * 900)
        } else {
            let light = SCNLight()
            light.type = .directional
            light.intensity = max(300, base * 900)
            light.color = NSColor.white
            light.castsShadow = false
            let node = SCNNode()
            node.name = "KeyLight"
            node.light = light
            // Направление света: сверху-спереди-справа
            node.eulerAngles = SCNVector3(-CGFloat.pi / 4, CGFloat.pi / 4, 0)
            scene.rootNode.addChildNode(node)
        }

        // 2. Fill light — мягкий заполняющий (omni), чтобы тени не были чёрными
        if let fillNode = scene.rootNode.childNode(withName: "FillLight", recursively: false) {
            fillNode.light?.intensity = max(150, base * 400)
        } else {
            let fill = SCNLight()
            fill.type = .omni
            fill.intensity = max(150, base * 400)
            fill.color = NSColor(white: 0.85, alpha: 1.0)
            fill.attenuationStartDistance = 0
            fill.attenuationEndDistance = 0
            let node = SCNNode()
            node.name = "FillLight"
            node.light = fill
            node.position = SCNVector3(-80, 60, -80) // с противоположной стороны
            scene.rootNode.addChildNode(node)
        }

        // 3. Ambient — базовый минимум, чтобы силуэт всегда читался
        if let ambientNode = scene.rootNode.childNode(withName: "AmbientLight", recursively: false) {
            ambientNode.light?.intensity = max(250, base * 300)
        } else {
            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.intensity = max(250, base * 300)
            ambient.color = NSColor(white: 0.85, alpha: 1.0)
            let node = SCNNode()
            node.name = "AmbientLight"
            node.light = ambient
            scene.rootNode.addChildNode(node)
        }
        
        if let url = currentFileURL, isLineFormat(url),
           let modelRoot = scene.rootNode.childNode(withName: "LoadedModelRoot", recursively: false) {
            applyConstantLineBrightness(intensity: intensity, in: modelRoot)
        }

    } */
    
    private func applyLighting(intensity: Float) {
        let base = CGFloat(intensity)

        // 1. Key Light — основной направленный свет сверху-спереди-справа
        if let keyNode = scene.rootNode.childNode(withName: "KeyLight", recursively: false) {
            keyNode.light?.intensity = max(400, base * 1050)
        } else {
            let light = SCNLight()
            light.type = .directional
            light.intensity = max(400, base * 1050)
            light.color = NSColor(white: 1.0, alpha: 1.0)
            light.castsShadow = false
            let node = SCNNode()
            node.name = "KeyLight"
            node.light = light
            node.eulerAngles = SCNVector3(-CGFloat.pi / 3.5, CGFloat.pi / 4.5, 0)
            scene.rootNode.addChildNode(node)
        }

        // 2. Fill Light — направленный заполняющий свет с противоположной стороны (ниже по интенсивности)
        // Замена .omni на .directional дает четкий градиент между соседними гранями
        if let fillNode = scene.rootNode.childNode(withName: "FillLight", recursively: false) {
            fillNode.light?.intensity = max(120, base * 320)
        } else {
            let fill = SCNLight()
            fill.type = .directional
            fill.intensity = max(120, base * 320)
            fill.color = NSColor(srgbRed: 0.88, green: 0.92, blue: 1.0, alpha: 1.0) // слегка холодный оттенок
            fill.castsShadow = false
            let node = SCNNode()
            node.name = "FillLight"
            node.light = fill
            node.eulerAngles = SCNVector3(-CGFloat.pi / 6, -CGFloat.pi * 0.72, 0)
            scene.rootNode.addChildNode(node)
        }

        // 3. Rim Light — контровой свет сзади-сверху, отделяющий ребра и силуэт от фона
        if let rimNode = scene.rootNode.childNode(withName: "RimLight", recursively: false) {
            rimNode.light?.intensity = max(180, base * 450)
        } else {
            let rim = SCNLight()
            rim.type = .directional
            rim.intensity = max(180, base * 450)
            rim.color = NSColor(srgbRed: 1.0, green: 0.97, blue: 0.92, alpha: 1.0)
            rim.castsShadow = false
            let node = SCNNode()
            node.name = "RimLight"
            node.light = rim
            node.eulerAngles = SCNVector3(CGFloat.pi / 4.5, CGFloat.pi * 0.9, 0)
            scene.rootNode.addChildNode(node)
        }

        // 4. Ambient — минимальный фоновый свет, чтобы тени были глубокими, а грани не сливались
        if let ambientNode = scene.rootNode.childNode(withName: "AmbientLight", recursively: false) {
            ambientNode.light?.intensity = max(70, base * 110)
        } else {
            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.intensity = max(70, base * 110)
            ambient.color = NSColor(white: 0.80, alpha: 1.0)
            let node = SCNNode()
            node.name = "AmbientLight"
            node.light = ambient
            scene.rootNode.addChildNode(node)
        }
        
        if let url = currentFileURL, isLineFormat(url),
           let modelRoot = scene.rootNode.childNode(withName: "LoadedModelRoot", recursively: false) {
            applyConstantLineBrightness(intensity: intensity, in: modelRoot)
        }
    }

    
    private func applyTint(color: NSColor) {
        guard let modelRoot = scene.rootNode.childNode(
            withName: "LoadedModelRoot", recursively: false
        ) else { return }

        if let url = currentFileURL, isGCodeFormat(url) {
            GCodeLoader.updateColors(primary: color, in: modelRoot)
            isTintUserApplied = true
            return
        }

        modelRoot.enumerateHierarchy { node, _ in
            if node.name == "TravelPaths" { return }
            guard let geometry = node.geometry else { return }
            for material in geometry.materials {
                if material.value(forKey: "origDiffuse") == nil {
                    material.setValue(material.diffuse.contents, forKey: "origDiffuse")
                }
                if let origColor = material.value(forKey: "origDiffuse") as? NSColor,
                   origColor.alphaComponent < 0.99 {
                    material.diffuse.contents = color.withAlphaComponent(origColor.alphaComponent)
                } else {
                    material.diffuse.contents = color
                }
            }
        }
        isTintUserApplied = true
    }


    private func resetTint() {
        guard let modelRoot = scene.rootNode.childNode(
            withName: "LoadedModelRoot", recursively: false
        ) else { return }

        if let url = currentFileURL, isGCodeFormat(url) {
            GCodeLoader.resetColors(in: modelRoot)
            applyConstantLineBrightness(intensity: Float(lightIntensity), in: modelRoot)
            isTintUserApplied = false
            return
        }

        modelRoot.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            for material in geometry.materials {
                if let orig = material.value(forKey: "origDiffuse") {
                    material.diffuse.contents = orig
                }
                material.emission.contents = NSColor.black
                material.emission.intensity = 0.0
                if material.lightingModel != .constant {
                    material.multiply.contents = NSColor.white
                }
            }
        }

        if let url = currentFileURL, isLineFormat(url) {
            applyConstantLineBrightness(intensity: Float(lightIntensity), in: modelRoot)
        }
        isTintUserApplied = false
    }


    
    var body: some View {
        ZStack {
            InteractiveSceneView(
                scene: scene,
                isMeasureMode: isMeasureMode,
                isWireframe: isWireframe,
                isXRay: isXRay,
                hasOwnColors: currentFileURL.map { formatHasOwnColors($0) } ?? false,
                isOrthographic: isOrthographic,
                cameraPresetTrigger: cameraPresetTrigger,
                snapshotTrigger: snapshotTrigger,
                onPointPicked: { snap in
                    handleMeasureClick(snap)
                },
                onSnapHover: { snap in
                    hoverSnapType = snap?.type
                },
                onSnapshotReady: { image in
                    saveSnapshotPNG(image)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // Soft smoke / darkness from bottom in the style of native Quick Look (when dark grid is turned off)
            if !hasLoadedModel || !showDarkGrid {
                VStack {
                    Spacer()
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: Color.clear, location: 0.0),
                            .init(
                                color: Color.black.opacity(0.04), location: 0.55
                            ),
                            .init(
                                color: Color.black.opacity(0.11), location: 1.0),
                        ]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 160)
                }
                
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            
            // Distance measurement tool die (Measure Mode)
            if hasLoadedModel && !isLoading && (isMeasureMode || isLightPanelVisible) {
                VStack(spacing: 10) {
                    if isMeasureMode {
                        HStack(spacing: 10) {
                            Image(systemName: "ruler")
                                .foregroundColor(.accentColor)
                            
                            if let p1 = measurePoint1, let p2 = measurePoint2 {
                                let dx = abs(Double(p2.x - p1.x))
                                let dy = abs(Double(p2.y - p1.y))
                                let dz = abs(Double(p2.z - p1.z))
                                let dist = sqrt(dx * dx + dy * dy + dz * dz)
                                let text = String(
                                    format:
                                        "L: %.2f mm  (ΔX: %.2f, ΔY: %.2f, ΔZ: %.2f)",
                                    dist, dx, dy, dz
                                )
                                
                                Text(text)
                                    .font(
                                        .system(
                                            size: 12, weight: .medium,
                                            design: .monospaced))
                                
                                Button(action: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(
                                        text, forType: .string)
                                }) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .help("Copy measurement")
                                
                                Button("Clear") {
                                    clearMeasurement()
                                }
                                .buttonStyle(.plain)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            } else if measurePoint1 != nil {
                                Text("Click second point...")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            } else {
                                Text("Click first point (Press M to exit)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            
                            if let snapType = hoverSnapType {
                                Text(snapType.rawValue)
                                    .font(
                                        .system(
                                            size: 10, weight: .semibold,
                                            design: .monospaced)
                                    )
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        snapBadgeColor(for: snapType).opacity(0.22)
                                    )
                                    .foregroundColor(snapBadgeColor(for: snapType))
                                    .cornerRadius(4)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            VisualEffectBlur(
                                material: .hudWindow, blendingMode: .withinWindow)
                        )
                        .cornerRadius(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(0.15), radius: 8, y: 3)
                        .padding(.top, 14)
                        
                    }
                    if isLightPanelVisible {
                        HStack(spacing: 10) {
                            Text("Lighting")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundColor(.primary)
                            
                            Slider(value: $lightIntensity, in: 0.1...4.0)
                                .frame(width: 150)
                                .controlSize(.mini)
                                .onChange(of: lightIntensity) { newVal in
                                    applyLighting(intensity: Float(newVal))
                                }
                            
                            Text("Color")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundColor(.primary)
                            
                            ForEach(Self.presetColors, id: \.self) { c in
                                Circle()
                                    .fill(c)
                                    .frame(width: 14, height: 14)
                                    .overlay(
                                        Circle().stroke(
                                            tintColor == c
                                            ? Color.accentColor
                                            : Color.primary.opacity(0.2),
                                            lineWidth: tintColor == c ? 2 : 1
                                        )
                                    )
                                    .onTapGesture {
                                        tintColor = c
                                        tintNSColor = NSColor(c)
                                        if c == Self.presetColors[0] {
                                            resetTint()
                                        } else {
                                            applyTint(color: tintNSColor)
                                        }
                                    }
                            }
                            
                            ColorPicker("", selection: $tintColor)
                                .labelsHidden()
                                .frame(width: 20, height: 14)
                                .controlSize(.mini)
                                .onChange(of: tintColor) { newVal in
                                    tintNSColor = NSColor(newVal)
                                    applyTint(color: tintNSColor)
                                }
                            
                            Button("Reset") {
                                tintColor = Self.presetColors[0]
                                tintNSColor = NSColor(Self.presetColors[0])
                                resetTint()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            VisualEffectBlur(material: .hudWindow, blendingMode: .withinWindow)
                        )
                        .cornerRadius(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(0.15), radius: 8, y: 3)
                    }
                }
                
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 14)
            }
            
            if !hasLoadedModel {
                    VStack(spacing: 12) {
                        Image(systemName: "cube.transparent")
                            .font(.system(size: 46, weight: .light))
                            .foregroundColor(.secondary)
                        
                        Text("StepViewer")
                            .font(.title2)
                            .fontWeight(.semibold)
                        
                        Text(
                            "Supported formats: STEP (.step, .stp), IGES (.igs, .iges), BREP, STL, OBJ, PLY, 3DS, DAE, G-code, DXF, and Gerber."
                        )
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        
                        Text(
                            "Drag and drop files into this window, use File → Open (⌘O),\nor open directly from Finder via \"Open With\"."
                        )
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                    }
                    .padding(30)
                    .background(
                        VisualEffectBlur(material: .hudWindow, blendingMode: .withinWindow)
                            .opacity(0.55)
                    )
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                    .padding(32)
                    .allowsHitTesting(false)
                }
                
                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView(value: loadProgress, total: 1.0)
                            .progressViewStyle(.linear)
                            .frame(width: 240)
                        
                        HStack {
                            Text(loadStage.isEmpty ? "Loading \(loadingFileName)..." : loadStage)
                                .font(.subheadline)
                                .foregroundColor(.primary)
                            Spacer()
                            Text("\(Int(loadProgress * 100))%")
                                .font(.system(.subheadline, design: .monospaced))
                                .fontWeight(.semibold)
                                .foregroundColor(.secondary)
                        }
                        .frame(width: 240)
                        Text("Press ESC to cancel")
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.8))
                        Button("") {
                            cancelLoading()
                        }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                    }
                    .padding(20)
                    .background(
                        VisualEffectBlur(
                            material: .hudWindow, blendingMode: .withinWindow)
                    )
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
                }
                
                if hasLoadedModel && !isLoading {
                    VStack {
                        Spacer()
                        HStack(alignment: .bottom, spacing: 16) {
                            if showModelInfo, let stats = modelStats {
                                let infoText = stats.formattedDescription
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Model Information")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.primary)
                                        Spacer()
                                        Button(action: {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(
                                                infoText, forType: .string)
                                        }) {
                                            Image(systemName: "doc.on.doc")
                                                .font(.system(size: 11))
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Copy model information")
                                    }
                                    Divider()
                                    if #available(macOS 12.0, *) {
                                        Text(infoText)
                                            .font(
                                                .system(
                                                    size: 11, design: .monospaced)
                                            )
                                            .foregroundColor(.secondary)
                                            .lineSpacing(3)
                                            .fixedSize(
                                                horizontal: true, vertical: false
                                            )
                                            .textSelection(.enabled)
                                    } else {
                                        Text(infoText)
                                            .font(
                                                .system(
                                                    size: 11, design: .monospaced)
                                            )
                                            .foregroundColor(.secondary)
                                            .lineSpacing(3)
                                            .fixedSize(
                                                horizontal: true, vertical: false)
                                    }
                                }
                                .frame(width: 245)
                                .padding(12)
                                .background(
                                    VisualEffectBlur(
                                        material: .hudWindow,
                                        blendingMode: .withinWindow)
                                )
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(
                                            Color.primary.opacity(0.15),
                                            lineWidth: 0.5)
                                )
                                .shadow(
                                    color: Color.black.opacity(0.12), radius: 8,
                                    y: 3)
                            }
                            Spacer()
                            
                            if let layerMap = gcodeLayerMap,
                               layerMap.layerZHeights.count > 1
                            {
                                let maxIdx = layerMap.layerZHeights.count - 1
                                let currentIdx = max(
                                    0,
                                    min(Int(selectedGCodeLayer.rounded()), maxIdx))
                                let zVal = layerMap.layerZHeights[currentIdx]
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Layer: \(currentIdx + 1) / \(maxIdx + 1)")
                                            .font(
                                                .system(
                                                    size: 11, weight: .semibold,
                                                    design: .monospaced))
                                        Spacer()
                                        Text(String(format: "Z: %.2f mm", zVal))
                                            .font(
                                                .system(
                                                    size: 11, design: .monospaced)
                                            )
                                            .foregroundColor(.secondary)
                                    }
                                    Slider(
                                        value: $selectedGCodeLayer,
                                        in: 0...Double(maxIdx),
                                        step: 1.0
                                    )
                                    .onChange(of: selectedGCodeLayer) { newVal in
                                        if let modelNode = currentModelNode {
                                            GCodeLoader.applyLayerLimit(
                                                Int(newVal.rounded()), to: modelNode
                                            )
                                        }
                                    }
                                }
                                .frame(width: 250)
                                .padding(12)
                                .background(
                                    VisualEffectBlur(
                                        material: .hudWindow,
                                        blendingMode: .withinWindow)
                                )
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(
                                            Color.primary.opacity(0.15),
                                            lineWidth: 0.5)
                                )
                                .shadow(
                                    color: Color.black.opacity(0.12), radius: 8,
                                    y: 3)
                            }
                        }
                    }
                    .padding(16)
                }
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.accentColor, lineWidth: 4)
                        .background(Color.accentColor.opacity(0.08))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
    
                    .navigationTitle(windowTitle)
                    .onAppear {
                        setupEmptyScene()
                        checkCommandLineArguments()
                        DispatchQueue.main.async {
                            NSApp.setActivationPolicy(.regular)
                            NSApp.activate(ignoringOtherApps: true)
                            for window in NSApp.windows {
                                if window.isMiniaturized {
                                    window.deminiaturize(nil)
                                }
                                window.makeKeyAndOrderFront(nil)
                            }
                        }
                    }
                    .onDisappear {
                        cancelLoading()
                        oceanTimer?.invalidate()
                        oceanTimer = nil
                    }
                    .onReceive(
                        NotificationCenter.default.publisher(for: .stepViewerCancelAll)
                    ) { _ in
                        cancelLoading()
                    }
                    .onOpenURL { url in
                        loadModel(from: url, isSecurityScoped: false)
                    }
                    .onChange(of: showDarkGrid) { isEnabled in
                        updateAppearance(for: scene, isDarkGridEnabled: isEnabled)
                    }
                    .onChange(of: isMeasureMode) { enabled in
                        if !enabled {
                            clearMeasurement()
                        }
                    }
                    .onChange(of: isExporting) { exporting in
                        guard exporting else { return }
                        isExporting = false
                        presentExportPanel()
                    }
                    .onChange(of: externalFileURL) { newURL in
                        guard let url = newURL else { return }
                        externalFileURL = nil
                        loadModel(from: url, isSecurityScoped: false)
                    }
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        guard let provider = providers.first else { return false }
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url = url else { return }
                            let ext = url.pathExtension.lowercased()
                            if supportedExtensions.contains(ext) {
                                DispatchQueue.main.async {
                                    loadModel(from: url, isSecurityScoped: false)
                                }
                            }
                        }
                        return true
                    }
                    .fileImporter(
                        isPresented: $isImporting,
                        allowedContentTypes: supportedTypes,
                        allowsMultipleSelection: false
                    ) { result in
                        if case .success(let urls) = result, let url = urls.first {
                            loadModel(from: url, isSecurityScoped: true)
                        }
                    }
            
  }
    // MARK: - Appearance
    
    private func updateAppearance(for targetScene: SCNScene, isDarkGridEnabled: Bool) {
        
        guard hasLoadedModel else {
            
            return
        }
        let useDark = isDarkGridEnabled
        targetScene.background.contents = useDark
        ? darkGridBackgroundColor
        : NSColor.windowBackgroundColor
        targetScene.rootNode.childNode(withName: "GridNode", recursively: false)?.isHidden = !useDark
    }
    
    private func startOceanAnimation() {
        oceanTimer?.invalidate()
        oceanTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { _ in
            guard let ocean = oceanBackground else { return }
            ocean.update(deltaTime: 1.0 / 30.0)
        }
        if let timer = oceanTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    
    /*
     private func setupEmptyScene() {
     let newScene = SCNScene()
     let grid = createAdaptiveGridNode(forDimension: 100.0)
     grid.isHidden = true
     newScene.rootNode.addChildNode(grid)
     let cameraNode = SCNNode()
     cameraNode.name = "MainCamera"
     cameraNode.camera = SCNCamera()
     cameraNode.camera?.zNear = 0.1
     cameraNode.camera?.zFar = 5000.0
     cameraNode.position = SCNVector3(80, 60, 100)
     cameraNode.look(at: SCNVector3(0, 0, 0))
     newScene.rootNode.addChildNode(cameraNode)
     newScene.background.contents = NSColor.windowBackgroundColor
     
     self.scene = newScene
     }
     */
    
    private func setupEmptyScene() {
        
        let ocean = OceanBackgroundScene()
        self.oceanBackground = ocean
        self.scene = ocean.scene
        startOceanAnimation()
        
    }
    private func checkCommandLineArguments() {
        let args = CommandLine.arguments.dropFirst()
        for arg in args {
            if arg.hasPrefix("-") { continue }
            let url = URL(fileURLWithPath: arg)
            if FileManager.default.fileExists(atPath: url.path) {
                loadModel(from: url, isSecurityScoped: false)
                break
            }
        }
    }
    private func cancelLoading() {
        spinnerWorkItem?.cancel()
        spinnerWorkItem = nil
        currentCancellationToken?.cancel()
        currentCancellationToken = nil
        isLoading = false
        windowTitle =
        hasLoadedModel
        ? (currentFileURL?.lastPathComponent ?? "StepViewer") : "StepViewer"
    }
    // MARK: - Loading
    private func loadModel(from url: URL, isSecurityScoped: Bool) {
        currentCancellationToken?.cancel()
        spinnerWorkItem?.cancel()
        let token = CancellationToken()
        currentCancellationToken = token
        loadingFileName = url.lastPathComponent
        loadProgress = 0.05
        loadStage = "Opening \(url.lastPathComponent)..."
        windowTitle = "Loading \(url.lastPathComponent)..."
        let delayItem = DispatchWorkItem {
            if !token.isCancelled {
                self.isLoading = true
            }
        }
        spinnerWorkItem = delayItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 0.35, execute: delayItem)
        DispatchQueue.global(qos: .userInitiated).async {
            if isSecurityScoped {
                guard url.startAccessingSecurityScopedResource() else {
                    DispatchQueue.main.async {
                        self.spinnerWorkItem?.cancel()
                        self.isLoading = false
                        self.windowTitle = "Access denied: \(url.lastPathComponent)"
                    }
                    return
                }
            }
            defer {
                if isSecurityScoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let loaded = ModelAnalyzer.loadModel(
                from: url,
                progressHandler: { progress, stage in
                    DispatchQueue.main.async {
                        if !token.isCancelled {
                            self.loadProgress = progress
                            self.loadStage = stage
                        }
                    }
                },
                shouldCancel: {
                    token.isCancelled
                }
            )
            guard !token.isCancelled, let model = loaded else {
                DispatchQueue.main.async {
                    self.spinnerWorkItem?.cancel()
                    if !token.isCancelled {
                        self.isLoading = false
                        self.windowTitle = "Failed to load: \(url.lastPathComponent)"
                    }
                }
                return
            }
            let bounds =
            model.precomputedBounds
            ?? ModelAnalyzer.computeWorldBounds(for: model.node)
            let stats =
            model.precomputedStats
            ?? ModelAnalyzer.calculateStats(
                for: model.node, precomputedBounds: bounds)
            guard !token.isCancelled else { return }
            DispatchQueue.main.async {
                guard !token.isCancelled else { return }
                self.spinnerWorkItem?.cancel()
                self.modelStats = stats
                self.windowTitle = url.lastPathComponent
                self.hasLoadedModel = true
                self.currentFileURL = url
                self.currentFileIsSecurityScoped = isSecurityScoped
                self.currentModelNode = model.node
                self.clearMeasurement()
                if let map = GCodeLoader.layerMap(for: model.node),
                   !map.layerZHeights.isEmpty
                {
                    self.gcodeLayerMap = map
                    self.selectedGCodeLayer = Double(
                        map.layerZHeights.count - 1)
                } else {
                    self.gcodeLayerMap = nil
                    self.selectedGCodeLayer = 0
                }
                RecentFilesBuffer.shared.add(url)
                
                let hasOwnColors = self.formatHasOwnColors(url)
                if hasOwnColors {
                    self.isTintUserApplied = false
                }
                
                oceanTimer?.invalidate()
                oceanTimer = nil
                oceanBackground = nil
                
                self.setupScene(with: model.node, bounds: bounds, stats: stats)
                
                self.isLoading = false
            }
        }
    }
    // MARK: - Scene setup
    private func setupScene(
        with modelNode: SCNNode,
        bounds: (min: SCNVector3, max: SCNVector3),
        stats: ModelStats
    ) {
        
        oceanTimer?.invalidate()
        oceanTimer = nil
        oceanBackground = nil
        
        let newScene = SCNScene()
        let (minVec, maxVec) = bounds
        let sizeX = CGFloat(maxVec.x - minVec.x)
        let sizeY = CGFloat(maxVec.y - minVec.y)
        let sizeZ = CGFloat(maxVec.z - minVec.z)
        let center = SCNVector3(
            (minVec.x + maxVec.x) / 2,
            (minVec.y + maxVec.y) / 2,
            (minVec.z + maxVec.z) / 2
        )
        let maxDimension = Swift.max(sizeX, Swift.max(sizeY, sizeZ))
        let safeDimension = maxDimension > 0.0001 ? maxDimension : 10.0
        modelNode.name = "LoadedModelRoot"
        modelNode.position = SCNVector3(-center.x, -minVec.y, -center.z)
        newScene.rootNode.addChildNode(modelNode)
        let gridNode = createAdaptiveGridNode(forDimension: safeDimension)
        newScene.rootNode.addChildNode(gridNode)
        updateAppearance(for: newScene, isDarkGridEnabled: showDarkGrid)
        let boundingRadius =
        sqrt(sizeX * sizeX + sizeY * sizeY + sizeZ * sizeZ) * 0.5
        let safeRadius = boundingRadius > 0.0001 ? boundingRadius : 5.0
        let windowSize =
        NSApp.keyWindow?.contentView?.bounds.size
        ?? NSSize(width: 1000, height: 700)
        let aspectRatio =
        windowSize.height > 1
        ? (windowSize.width / windowSize.height) : (1000.0 / 700.0)
        let camera = SCNCamera()
        let verticalFOVDegrees: CGFloat = 45.0
        camera.fieldOfView = verticalFOVDegrees
        camera.usesOrthographicProjection = isOrthographic
        camera.zNear = Double(safeRadius) * 0.005
        camera.zFar = Double(safeRadius) * 100.0
        let vFOVRad = verticalFOVDegrees * .pi / 180.0
        let hFOVRad = 2.0 * atan(tan(vFOVRad / 2.0) * aspectRatio)
        let limitingHalfFOV = min(vFOVRad, hFOVRad) / 2.0
        let paddingFactor: CGFloat = 1.25
        let distance = (safeRadius / sin(limitingHalfFOV)) * paddingFactor
        let orthoScale = Double(safeRadius * paddingFactor)
        camera.orthographicScale = orthoScale
        let targetPoint = SCNVector3(0, sizeY / 2, 0)
        let dirX: CGFloat = 0.75
        let dirY: CGFloat = 0.55
        let dirZ: CGFloat = 0.95
        let dirLen = sqrt(dirX * dirX + dirY * dirY + dirZ * dirZ)
        let cameraNode = SCNNode()
        cameraNode.name = "MainCamera"
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(
            targetPoint.x + (dirX / dirLen) * distance,
            targetPoint.y + (dirY / dirLen) * distance,
            targetPoint.z + (dirZ / dirLen) * distance
        )
        cameraNode.look(at: targetPoint)
        cameraNode.setValue(Double(targetPoint.x), forKey: "targetX")
        cameraNode.setValue(Double(targetPoint.y), forKey: "targetY")
        cameraNode.setValue(Double(targetPoint.z), forKey: "targetZ")
        cameraNode.setValue(Double(distance), forKey: "fitDistance")
        cameraNode.setValue(orthoScale, forKey: "fitOrthoScale")
        newScene.rootNode.addChildNode(cameraNode)
        self.scene = newScene
        
        applyLighting(intensity: Float(lightIntensity))
        
        modelNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            for material in geometry.materials where material.lightingModel != .constant {
                if material.specular.contents as? NSColor == NSColor.black || material.specular.contents == nil {
                    material.specular.contents = NSColor(white: 0.28, alpha: 1.0)
                    material.shininess = 0.25
                }
            }
        }
        
//        let hasOwnColors = currentFileURL.map { formatHasOwnColors($0) } ?? false
//        if !hasOwnColors && isTintUserApplied {
//            applyTint(color: tintNSColor)
//        }
        
        
        let hasOwnColors = currentFileURL.map { formatHasOwnColors($0) } ?? false
        if !hasOwnColors && isTintUserApplied {
            applyTint(color: tintNSColor)
        }
        
    }
    // MARK: - Measure Tool
    private func snapBadgeColor(for type: SnapType) -> Color {
        switch type {
        case .holeCenter: return Color(red: 0.0, green: 0.55, blue: 0.20)
        case .vertex: return Color(red: 0.10, green: 0.35, blue: 0.85)
        case .midpoint: return Color(red: 0.85, green: 0.40, blue: 0.0)
        case .surface: return Color(red: 0.65, green: 0.50, blue: 0.0)
        }
    }
    private func handleMeasureClick(_ snap: SnapResult) {
        let point = snap.worldPoint
        if measurePoint1 == nil
            || (measurePoint1 != nil && measurePoint2 != nil)
        {
            measurePoint1 = point
            measurePoint2 = nil
            updateMeasureOverlay()
        } else {
            measurePoint2 = point
            updateMeasureOverlay()
        }
    }
    private func clearMeasurement() {
        measurePoint1 = nil
        measurePoint2 = nil
        hoverSnapType = nil
        scene.rootNode.childNode(
            withName: "MeasureOverlay", recursively: false)?
            .removeFromParentNode()
    }
    private func makePickedPointMarker(
        at position: SCNVector3, color: NSColor = .systemRed,
        markerRadius: CGFloat
    ) -> SCNNode {
        let markerNode = SCNNode()
        markerNode.name = "MeasurePointMarker"
        markerNode.position = position
        markerNode.scale = SCNVector3(markerRadius, markerRadius, markerRadius)
        let sphere = SCNSphere(radius: 1.0)
        sphere.segmentCount = 24
        let sphereMat = SCNMaterial()
        sphereMat.diffuse.contents = color.withAlphaComponent(0.56)
        sphereMat.transparent.contents = NSColor(white: 1.0, alpha: 0.56)
        sphereMat.transparencyMode = .aOne
        sphereMat.lightingModel = .constant
        sphereMat.writesToDepthBuffer = false
        sphereMat.readsFromDepthBuffer = false
        sphereMat.blendMode = .alpha
        sphere.materials = [sphereMat]
        let sphereNode = SCNNode(geometry: sphere)
        sphereNode.renderingOrder = 160
        markerNode.addChildNode(sphereNode)
        let crossDiameter: CGFloat = 1.85
        let lineThickness: CGFloat = 0.12
        let crossMat = SCNMaterial()
        crossMat.diffuse.contents = NSColor.white.withAlphaComponent(0.95)
        crossMat.emission.contents = color.withAlphaComponent(0.90)
        crossMat.lightingModel = .constant
        crossMat.writesToDepthBuffer = false
        crossMat.readsFromDepthBuffer = false
        let armH = SCNBox(
            width: crossDiameter, height: lineThickness, length: lineThickness,
            chamferRadius: 0)
        let armV = SCNBox(
            width: lineThickness, height: crossDiameter, length: lineThickness,
            chamferRadius: 0)
        armH.materials = [crossMat]
        armV.materials = [crossMat]
        let nodeH = SCNNode(geometry: armH)
        let nodeV = SCNNode(geometry: armV)
        nodeH.renderingOrder = 159
        nodeV.renderingOrder = 159
        markerNode.addChildNode(nodeH)
        markerNode.addChildNode(nodeV)
        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all
        markerNode.constraints = [billboard]
        return markerNode
    }
    private func updateMeasureOverlay() {
        scene.rootNode.childNode(
            withName: "MeasureOverlay", recursively: false)?
            .removeFromParentNode()
        guard let p1 = measurePoint1 else { return }
        let overlay = SCNNode()
        overlay.name = "MeasureOverlay"
        let markerRadius: CGFloat = 1.0
        let n1 = makePickedPointMarker(
            at: p1, color: .systemRed, markerRadius: markerRadius)
        overlay.addChildNode(n1)
        if let p2 = measurePoint2 {
            let n2 = makePickedPointMarker(
                at: p2, color: .systemRed, markerRadius: markerRadius)
            overlay.addChildNode(n2)
            let lineSrc = SCNGeometrySource(vertices: [p1, p2])
            let lineEl = SCNGeometryElement(
                indices: [0, 1] as [Int32], primitiveType: .line)
            let lineGeo = SCNGeometry(sources: [lineSrc], elements: [lineEl])
            let lineMat = SCNMaterial()
            lineMat.diffuse.contents = NSColor.systemYellow
            lineMat.lightingModel = .constant
            lineMat.writesToDepthBuffer = false
            lineMat.readsFromDepthBuffer = false
            lineGeo.materials = [lineMat]
            let lineNode = SCNNode(geometry: lineGeo)
            lineNode.renderingOrder = 158
            overlay.addChildNode(lineNode)
        }
        scene.rootNode.addChildNode(overlay)
    }
    // MARK: - Grid
    private func createAdaptiveGridNode(forDimension dimension: CGFloat)
    -> SCNNode
    {
        let container = SCNNode()
        container.name = "GridNode"
        let rawStep = Double(dimension) / 10.0
        let magnitude = pow(10.0, floor(log10(rawStep)))
        let residual = rawStep / magnitude
        let niceStep: Double
        if residual < 1.5 {
            niceStep = 1.0 * magnitude
        } else if residual < 3.5 {
            niceStep = 2.0 * magnitude
        } else if residual < 7.5 {
            niceStep = 5.0 * magnitude
        } else {
            niceStep = 10.0 * magnitude
        }
        let step = Float(niceStep)
        let halfCells = 20
        let halfSize = Float(halfCells) * step
        var gridVertices: [SCNVector3] = []
        var gridIndices: [Int32] = []
        for i in -halfCells...halfCells {
            if i == 0 { continue }
            let offset = Float(i) * step
            let baseIdx = Int32(gridVertices.count)
            gridVertices.append(SCNVector3(offset, 0, -halfSize))
            gridVertices.append(SCNVector3(offset, 0, halfSize))
            gridIndices.append(contentsOf: [baseIdx, baseIdx + 1])
            gridVertices.append(SCNVector3(-halfSize, 0, offset))
            gridVertices.append(SCNVector3(halfSize, 0, offset))
            gridIndices.append(contentsOf: [baseIdx + 2, baseIdx + 3])
        }
        let gridSource = SCNGeometrySource(vertices: gridVertices)
        let gridElement = SCNGeometryElement(
            indices: gridIndices, primitiveType: .line)
        let gridGeometry = SCNGeometry(
            sources: [gridSource], elements: [gridElement])
        let gridMaterial = SCNMaterial()
        gridMaterial.diffuse.contents = NSColor(white: 1.0, alpha: 0.25)
        gridMaterial.lightingModel = .constant
        gridGeometry.materials = [gridMaterial]
        container.addChildNode(SCNNode(geometry: gridGeometry))
        container.addChildNode(
            createAxisLine(
                from: SCNVector3(-halfSize, 0, 0),
                to: SCNVector3(halfSize, 0, 0),
                color: NSColor.systemRed.withAlphaComponent(0.85)
            ))
        container.addChildNode(
            createAxisLine(
                from: SCNVector3(0, 0, -halfSize),
                to: SCNVector3(0, 0, halfSize),
                color: NSColor.systemBlue.withAlphaComponent(0.85)
            ))
        return container
    }
    private func createAxisLine(
        from start: SCNVector3, to end: SCNVector3, color: NSColor
    ) -> SCNNode {
        let source = SCNGeometrySource(vertices: [start, end])
        let element = SCNGeometryElement(
            indices: [0, 1] as [Int32], primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .constant
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }
    // MARK: - Export Model & Screenshot
    private func saveSnapshotPNG(_ image: NSImage) {
        let panel = NSSavePanel()
        panel.title = "Export Screenshot"
        let rawName =
        currentFileURL?.deletingPathExtension().lastPathComponent
        ?? "StepViewer_Snapshot"
        let baseName = rawName.isEmpty ? "StepViewer_Snapshot" : rawName
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: Date())
        panel.nameFieldStringValue = "\(baseName)_\(timestamp).png"
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.png]
        }
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK,
                  let destURL = panel.url,
                  let tiffData = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiffData),
                  let pngData = bitmap.representation(
                    using: .png, properties: [:])
            else { return }
            try? pngData.write(to: destURL)
        }
    }
    private func presentExportPanel() {
        guard hasLoadedModel, let modelNode = currentModelNode else { return }
        let panel = NSSavePanel()
        panel.title = "Export 3D Model"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let baseName =
        currentFileURL?.deletingPathExtension().lastPathComponent
        ?? "ExportedModel"
        let inExt = currentFileURL?.pathExtension.lowercased() ?? ""
        let isSourceCAD = ModelExporter.cadExtensions.contains(inExt)
        let availableFormats = ExportFormat.allCases.filter { fmt in
            fmt.isCADFormat ? isSourceCAD : true
        }
        let defaultFormat: ExportFormat = availableFormats.first ?? .stl
        panel.nameFieldStringValue = "\(baseName).\(defaultFormat.rawValue)"
        let popup = NSPopUpButton(
            frame: NSRect(x: 0, y: 0, width: 250, height: 28), pullsDown: false)
        for fmt in availableFormats {
            popup.addItem(withTitle: fmt.displayName)
            popup.lastItem?.representedObject = fmt
        }
        class FormatPickerHandler: NSObject {
            weak var panel: NSSavePanel?
            let baseFileName: String
            init(panel: NSSavePanel, baseFileName: String) {
                self.panel = panel
                self.baseFileName = baseFileName
            }
            @objc func formatChanged(_ sender: NSPopUpButton) {
                guard
                    let fmt = sender.selectedItem?.representedObject
                        as? ExportFormat,
                    let panel = panel
                else { return }
                let typedName = (panel.nameFieldStringValue as NSString)
                    .deletingPathExtension
                let finalBase = typedName.isEmpty ? baseFileName : typedName
                panel.nameFieldStringValue = "\(finalBase).\(fmt.rawValue)"
            }
        }
        let handler = FormatPickerHandler(panel: panel, baseFileName: baseName)
        popup.target = handler
        popup.action = #selector(FormatPickerHandler.formatChanged(_:))
        objc_setAssociatedObject(
            panel, "formatHandler", handler, .OBJC_ASSOCIATION_RETAIN)
        let accessory = NSStackView(views: [
            NSTextField(labelWithString: "Format:"), popup,
        ])
        accessory.orientation = .horizontal
        accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(
            top: 8, left: 16, bottom: 8, right: 16)
        panel.accessoryView = accessory
        panel.begin { response in
            guard response == .OK, var destURL = panel.url else { return }
            let sourceURL = self.currentFileURL
            let needsSecurityScope = self.currentFileIsSecurityScoped
            let selectedFmt =
            popup.selectedItem?.representedObject as? ExportFormat
            if let fmt = selectedFmt,
               destURL.pathExtension.lowercased() != fmt.rawValue
            {
                destURL = destURL.deletingPathExtension()
                    .appendingPathExtension(fmt.rawValue)
            }
            self.currentCancellationToken?.cancel()
            let token = CancellationToken()
            self.currentCancellationToken = token
            self.loadingFileName = destURL.lastPathComponent
            self.loadProgress = 0.05
            self.loadStage = "Preparing export..."
            self.isLoading = true
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let isSourceCAD =
                    sourceURL.map {
                        ModelExporter.cadExtensions.contains(
                            $0.pathExtension.lowercased()
                        )
                    } ?? false
                    if let src = sourceURL, isSourceCAD {
                        if needsSecurityScope {
                            _ = src.startAccessingSecurityScopedResource()
                        }
                        defer {
                            if needsSecurityScope {
                                src.stopAccessingSecurityScopedResource()
                            }
                        }
                        try ModelExporter.convertFile(
                            from: src,
                            to: destURL,
                            repair: true,
                            progressHandler: { progress, stage in
                                DispatchQueue.main.async {
                                    if !token.isCancelled {
                                        self.loadProgress = progress
                                        self.loadStage = stage
                                    }
                                }
                            },
                            shouldCancel: {
                                token.isCancelled
                            }
                        )
                    } else {
                        let srcExt = sourceURL?.pathExtension.lowercased() ?? ""
                        let isTrustedSource = [
                            "step", "stp", "igs", "iges", "brep", "stl",
                        ].contains(srcExt)
                        try ModelExporter.exportNode(
                            modelNode,
                            to: destURL,
                            repairMesh: true,
                            trustWinding: isTrustedSource,
                            progressHandler: { progress, stage in
                                DispatchQueue.main.async {
                                    if !token.isCancelled {
                                        self.loadProgress = progress
                                        self.loadStage = stage
                                    }
                                }
                            },
                            shouldCancel: {
                                token.isCancelled
                            }
                        )
                    }
                    DispatchQueue.main.async {
                        self.isLoading = false
                    }
                } catch is CancellationError {
                    DispatchQueue.main.async {
                        self.isLoading = false
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.isLoading = false
                        let alert = NSAlert()
                        alert.messageText = "Export Failed"
                        alert.informativeText = error.localizedDescription
                        alert.runModal()
                    }
                }
            }
        }
    }
    }
    

    // MARK: - macOS 11+ Translucent Blur Effect
    struct VisualEffectBlur: NSViewRepresentable {
        var material: NSVisualEffectView.Material = .hudWindow
        var blendingMode: NSVisualEffectView.BlendingMode = .withinWindow
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = material
            view.blendingMode = blendingMode
            view.state = .active
            return view
        }
        func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
            nsView.material = material
            nsView.blendingMode = blendingMode
        }
    }
    

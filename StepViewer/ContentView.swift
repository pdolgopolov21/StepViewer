import SwiftUI
import SceneKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Binding var isImporting: Bool
    @Binding var externalFileURL: URL?
    @Binding var showDarkGrid: Bool
    @Binding var showModelInfo: Bool

    @State private var scene = SCNScene()
    @State private var windowTitle: String = "StepViewer"
    @State private var isDropTargeted = false
    @State private var hasLoadedModel = false
    @State private var modelStats: ModelStats?

    private let darkGridBackgroundColor = NSColor(red: 0.18, green: 0.19, blue: 0.22, alpha: 1.0)

    private let supportedTypes: [UTType] = [
        UTType(filenameExtension: "step")!,
        UTType(filenameExtension: "stp")!,
        UTType(filenameExtension: "stl")!,
        UTType(filenameExtension: "obj")!
    ]

    var body: some View {
        ZStack {
            SceneView(
                scene: scene,
                options: [.allowsCameraControl, .autoenablesDefaultLighting]
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Приветственная надпись, если окно пустое и сетка выключена
            if !hasLoadedModel && !showDarkGrid {
                VStack(spacing: 12) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 46, weight: .light))
                        .foregroundColor(.secondary)

                    Text("StepViewer")
                        .font(.title2)
                        .fontWeight(.semibold)

                    Text("Supported formats: STEP (.step, .stp), STL (.stl), and OBJ (.obj).")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)

                    Text("Drag and drop files into this window, use StepViewer → Open (⌘O),\nor open directly from Finder via \"Open With\".")
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
                .padding(30)
                .background(Color(NSColor.windowBackgroundColor).opacity(0.85))
                .cornerRadius(14)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .padding(32)
                .allowsHitTesting(false)
            }

            // Панель информации о модели в левом нижнем углу (Cmd + I)
            if hasLoadedModel && showModelInfo, let stats = modelStats {
                let infoText = stats.formattedDescription

                VStack {
                    Spacer()
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Model Information")
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.primary)

                                Spacer()

                                // Кнопка быстрого копирования в буфер обмена
                                Button(action: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(infoText, forType: .string)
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
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .textSelection(.enabled)
                            } else {
                                Text(infoText)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                        }
                        .frame(width: 245)
                        .padding(12)
                        .background(Color(NSColor.windowBackgroundColor).opacity(0.9))
                        .cornerRadius(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                        )

                        Spacer()
                    }
                }
                .padding(16)
            }

            // Подсветка рамки при перетаскивании файла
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

        .onOpenURL { url in
            loadModel(from: url, isSecurityScoped: false)
        }
        .onChange(of: showDarkGrid) { isEnabled in
            updateAppearance(for: scene, isDarkGridEnabled: isEnabled)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                let ext = url.pathExtension.lowercased()
                if ["step", "stp", "stl", "obj"].contains(ext) {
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

    private func updateAppearance(for targetScene: SCNScene, isDarkGridEnabled: Bool) {
        targetScene.background.contents = isDarkGridEnabled
            ? darkGridBackgroundColor
            : NSColor.windowBackgroundColor
        
        targetScene.rootNode.childNode(withName: "GridNode", recursively: false)?.isHidden = !isDarkGridEnabled
    }

    private func setupEmptyScene() {
        let newScene = SCNScene()
        let grid = createAdaptiveGridNode(forDimension: 100.0)
        newScene.rootNode.addChildNode(grid)

        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.zNear = 0.1
        cameraNode.camera?.zFar = 5000.0
        cameraNode.position = SCNVector3(80, 60, 100)
        cameraNode.look(at: SCNVector3(0, 0, 0))
        newScene.rootNode.addChildNode(cameraNode)

        updateAppearance(for: newScene, isDarkGridEnabled: showDarkGrid)
        self.scene = newScene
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

    private func loadModel(from url: URL, isSecurityScoped: Bool) {
        if isSecurityScoped {
            guard url.startAccessingSecurityScopedResource() else { return }
        }
        defer {
            if isSecurityScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        // Загружаем модель через общий модуль ModelAnalyzer
        guard let modelNode = ModelAnalyzer.loadNode(from: url) else {
            windowTitle = "Failed to load: \(url.lastPathComponent)"
            return
        }

        windowTitle = url.lastPathComponent
        hasLoadedModel = true
        setupScene(with: modelNode)
    }

    private func setupScene(with modelNode: SCNNode) {
        let newScene = SCNScene()

        // Используем ModelAnalyzer для расчёта границ и статистики
        let (minVec, maxVec) = ModelAnalyzer.computeWorldBounds(for: modelNode)
        let stats = ModelAnalyzer.calculateStats(for: modelNode)
        self.modelStats = stats

        let center = SCNVector3(
            (minVec.x + maxVec.x) / 2,
            (minVec.y + maxVec.y) / 2,
            (minVec.z + maxVec.z) / 2
        )

        let maxDimension = Swift.max(CGFloat(stats.sizeX), Swift.max(CGFloat(stats.sizeY), CGFloat(stats.sizeZ)))
        let safeDimension = maxDimension > 0.0001 ? maxDimension : 10.0

        modelNode.position = SCNVector3(-center.x, -minVec.y, -center.z)
        newScene.rootNode.addChildNode(modelNode)

        let gridNode = createAdaptiveGridNode(forDimension: safeDimension)
        newScene.rootNode.addChildNode(gridNode)

        updateAppearance(for: newScene, isDarkGridEnabled: showDarkGrid)

        let distance = safeDimension * 1.8
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.zNear = Double(safeDimension) * 0.001
        cameraNode.camera?.zFar = Double(safeDimension) * 100.0
        cameraNode.position = SCNVector3(distance * 0.75, distance * 0.55, distance * 0.95)
        cameraNode.look(at: SCNVector3(0, CGFloat(stats.sizeY) / 2, 0))
        newScene.rootNode.addChildNode(cameraNode)
        self.scene = newScene
        }
        private func createAdaptiveGridNode(forDimension dimension: CGFloat) -> SCNNode {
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
        let gridElement = SCNGeometryElement(indices: gridIndices, primitiveType: .line)
        let gridGeometry = SCNGeometry(sources: [gridSource], elements: [gridElement])
        let gridMaterial = SCNMaterial()
        gridMaterial.diffuse.contents = NSColor(white: 1.0, alpha: 0.25)
        gridMaterial.lightingModel = .constant
        gridGeometry.materials = [gridMaterial]
        container.addChildNode(SCNNode(geometry: gridGeometry))
        container.addChildNode(createAxisLine(
        from: SCNVector3(-halfSize, 0, 0),
        to: SCNVector3(halfSize, 0, 0),
        color: NSColor.systemRed.withAlphaComponent(0.85)
        ))
        container.addChildNode(createAxisLine(
        from: SCNVector3(0, 0, -halfSize),
        to: SCNVector3(0, 0, halfSize),
        color: NSColor.systemBlue.withAlphaComponent(0.85)
        ))
        return container
        }
        private func createAxisLine(from start: SCNVector3, to end: SCNVector3, color: NSColor) -> SCNNode {
        let source = SCNGeometrySource(vertices: [start, end])
        let element = SCNGeometryElement(indices: [0, 1] as [Int32], primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .constant
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
        }
        }

import Cocoa
import Quartz
import SceneKit

class PreviewViewController: NSViewController, QLPreviewingController {

    private var sceneView: SCNView!
    private var messageLabel: NSTextField?

private weak var cameraNode: SCNNode?
    private var modelBoundingRadius: CGFloat = 0
    private var userInteractedWithCamera = false

private let maxQuickLookFileSizeBytes: Int64 = 60 * 1024 * 1024

    override func loadView() {
        let initialSize = NSSize(width: 800, height: 600)
        self.preferredContentSize = initialSize

        let container = NSView(frame: NSRect(origin: .zero, size: initialSize))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

sceneView = TrackingSCNView(frame: container.bounds) { [weak self] in
            self?.userInteractedWithCamera = true
        }
        sceneView.autoresizingMask = [.width, .height]
        sceneView.allowsCameraControl = true
        sceneView.autoenablesDefaultLighting = false
        sceneView.antialiasingMode = .none
        sceneView.wantsLayer = true
        sceneView.layer?.isOpaque = false
        sceneView.backgroundColor = .clear
        container.addSubview(sceneView)

        // Soft bottom gradient smoke (as in system view)
        let vignetteView = BottomVignetteView(
            frame: NSRect(x: 0, y: 0, width: initialSize.width, height: 150)
        )
        vignetteView.autoresizingMask = [.width, .maxYMargin]
        container.addSubview(vignetteView)

        self.view = container
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if let window = view.window {
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()

if !userInteractedWithCamera {
            updateCameraFraming(for: sceneView.bounds.size)
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
 
        sceneView?.allowsCameraControl = false
        sceneView?.stop(nil)
        sceneView?.scene?.rootNode.childNodes.forEach {
            $0.removeFromParentNode()
        }
        sceneView?.scene = nil
        cameraNode = nil
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        modelBoundingRadius = 0
        userInteractedWithCamera = false
    }
    
 
    private func setupLightingAndMaterial(for scene: SCNScene, modelNode: SCNNode) {
 
        modelNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            for material in geometry.materials {
                material.diffuse.contents = NSColor(white: 0.78, alpha: 1.0)
                material.specular.contents = NSColor(white: 0.2, alpha: 1.0)
                material.shininess = 0.15
            }
        }

 
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 750
        let keyNode = SCNNode()
        keyNode.light = keyLight
        keyNode.eulerAngles = SCNVector3(-CGFloat.pi / 3.5, CGFloat.pi / 4.5, 0)
        scene.rootNode.addChildNode(keyNode)

 
        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.intensity = 220
        fillLight.color = NSColor(srgbRed: 0.9, green: 0.93, blue: 1.0, alpha: 1.0)
        let fillNode = SCNNode()
        fillNode.light = fillLight
        fillNode.eulerAngles = SCNVector3(-CGFloat.pi / 6, -CGFloat.pi * 0.72, 0)
        scene.rootNode.addChildNode(fillNode)

 
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.intensity = 120
        let ambientNode = SCNNode()
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)
    }

    private func updateCameraFraming(for viewSize: NSSize) {
        guard modelBoundingRadius > 0.0001,
            let camNode = cameraNode,
            let camera = camNode.camera,
            viewSize.width > 1,
            viewSize.height > 1
        else { return }

        let verticalFOVDegrees: CGFloat = 45.0
        let aspectRatio = viewSize.width / viewSize.height
        let vFOVRad = verticalFOVDegrees * .pi / 180.0
        let hFOVRad = 2.0 * atan(tan(vFOVRad / 2.0) * aspectRatio)
        let limitingHalfFOV = min(vFOVRad, hFOVRad) / 2.0

let paddingFactor: CGFloat = 0.80
        let distance =
            (modelBoundingRadius / sin(limitingHalfFOV)) * paddingFactor

        camera.fieldOfView = verticalFOVDegrees
        camera.zNear = Double(modelBoundingRadius) * 0.005
        camera.zFar = Double(modelBoundingRadius) * 100.0

        let dirX: CGFloat = 0.75
        let dirY: CGFloat = 0.55
        let dirZ: CGFloat = 0.95
        let dirLen = sqrt(dirX * dirX + dirY * dirY + dirZ * dirZ)

let targetY = -modelBoundingRadius * 0.03
        let targetPoint = SCNVector3(0, targetY, 0)

        camNode.position = SCNVector3(
            targetPoint.x + (dirX / dirLen) * distance,
            targetPoint.y + (dirY / dirLen) * distance,
            targetPoint.z + (dirZ / dirLen) * distance
        )
        camNode.look(at: targetPoint)
    }

    func preparePreviewOfFile(
        at url: URL, completionHandler handler: @escaping (Error?) -> Void
    ) {
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            if let fileSize = self.getFileSize(at: url),
                fileSize > self.maxQuickLookFileSizeBytes
            {
                let sizeMB = Double(fileSize) / (1024.0 * 1024.0)
                DispatchQueue.main.async {
                    self.showLargeFilePlaceholder(
                        fileName: url.lastPathComponent, sizeMB: sizeMB)
                    handler(nil)
                }
                return
            }

            var loadedNode: SCNNode?
            autoreleasepool {
                loadedNode = ModelAnalyzer.loadNode(from: url)
            }

            guard let modelNode = loadedNode else {
                let err = NSError(
                    domain: "StepViewerQuickLook",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Failed to parse 3D file: \(url.lastPathComponent)"
                    ]
                )
                DispatchQueue.main.async {
                    handler(err)
                }
                return
            }

            let scene = SCNScene()
            scene.background.contents = NSColor.clear

            let (minVec, maxVec) = ModelAnalyzer.computeWorldBounds(
                for: modelNode)
            let center = SCNVector3(
                (minVec.x + maxVec.x) / 2,
                (minVec.y + maxVec.y) / 2,
                (minVec.z + maxVec.z) / 2
            )

            let sizeX = CGFloat(maxVec.x - minVec.x)
            let sizeY = CGFloat(maxVec.y - minVec.y)
            let sizeZ = CGFloat(maxVec.z - minVec.z)

            modelNode.position = SCNVector3(-center.x, -center.y, -center.z)
            scene.rootNode.addChildNode(modelNode)

            let boundingRadius =
                sqrt(sizeX * sizeX + sizeY * sizeY + sizeZ * sizeZ) * 0.5
            let safeRadius = boundingRadius > 0.0001 ? boundingRadius : 5.0

            let newCameraNode = SCNNode()
            newCameraNode.camera = SCNCamera()
            scene.rootNode.addChildNode(newCameraNode)
            
            self.setupLightingAndMaterial(for: scene, modelNode: modelNode)

            DispatchQueue.main.async {
                self.messageLabel?.removeFromSuperview()
                self.messageLabel = nil
                self.modelBoundingRadius = safeRadius
                self.cameraNode = newCameraNode
                self.userInteractedWithCamera = false

                let currentSize =
                    self.sceneView.bounds.size.width > 1
                    ? self.sceneView.bounds.size
                    : NSSize(width: 800, height: 600)
                self.updateCameraFraming(for: currentSize)

                self.sceneView.scene = scene
                handler(nil)
            }
        }
    }

    private func getFileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
            let size = values.fileSize
        else {
            return nil
        }
        return Int64(size)
    }

    private func showLargeFilePlaceholder(fileName: String, sizeMB: Double) {
        sceneView.scene = nil
        cameraNode = nil
        modelBoundingRadius = 0
        messageLabel?.removeFromSuperview()

        let label = NSTextField(
            wrappingLabelWithString: String(
                format:
                    "%@ (%.1f MB)\n\nFile is too large for Quick Look memory limits.\nPress ⌘O or double-click to open in StepViewer.",
                fileName,
                sizeMB
            ))
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        sceneView.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: sceneView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: sceneView.centerYAnchor),
            label.widthAnchor.constraint(
                lessThanOrEqualTo: sceneView.widthAnchor, multiplier: 0.8),
        ])
        self.messageLabel = label
    }
}

// MARK: - SCNView subclass to track manual rotation/zoom user
private final class TrackingSCNView: SCNView {
    private let onUserInteract: () -> Void

    init(frame: NSRect, onUserInteract: @escaping () -> Void) {
        self.onUserInteract = onUserInteract
        super.init(frame: frame, options: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onUserInteract()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onUserInteract()
        super.rightMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserInteract()
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        onUserInteract()
        super.magnify(with: event)
    }
}

// MARK: - Bottom gradient (haze) over SCNView without intercepting clicks
private final class BottomVignetteView: NSView {
    private let gradientLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradientLayer.colors = [
            NSColor.black.withAlphaComponent(0.11).cgColor,
            NSColor.black.withAlphaComponent(0.04).cgColor,
            NSColor.clear.cgColor,
        ]
        gradientLayer.locations = [0.0, 0.45, 1.0]
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer?.addSublayer(gradientLayer)
    }
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

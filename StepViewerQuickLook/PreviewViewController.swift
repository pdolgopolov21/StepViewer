import Cocoa
import Quartz
import SceneKit

class PreviewViewController: NSViewController, QLPreviewingController {

    private var sceneView: SCNView!

    override func loadView() {
        sceneView = SCNView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        sceneView.allowsCameraControl = true
        sceneView.autoenablesDefaultLighting = true
        sceneView.backgroundColor = NSColor(red: 0.16, green: 0.17, blue: 0.20, alpha: 1.0)
        self.view = sceneView
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            guard let modelNode = ModelAnalyzer.loadNode(from: url) else {
                let err = NSError(
                    domain: "StepViewerQuickLook",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to parse 3D file: \(url.lastPathComponent)"]
                )
                DispatchQueue.main.async {
                    handler(err)
                }
                return
            }

            let scene = SCNScene()
            let (minVec, maxVec) = ModelAnalyzer.computeWorldBounds(for: modelNode)
            let center = SCNVector3(
                (minVec.x + maxVec.x) / 2,
                (minVec.y + maxVec.y) / 2,
                (minVec.z + maxVec.z) / 2
            )

            let sizeX = maxVec.x - minVec.x
            let sizeY = maxVec.y - minVec.y
            let sizeZ = maxVec.z - minVec.z
            let maxDim = max(sizeX, max(sizeY, sizeZ))
            let safeDim = maxDim > 0.0001 ? maxDim : 10.0

            modelNode.position = SCNVector3(-center.x, -center.y, -center.z)
            scene.rootNode.addChildNode(modelNode)

            let distance = safeDim * 1.8
            let cameraNode = SCNNode()
            cameraNode.camera = SCNCamera()
            cameraNode.camera?.zNear = Double(safeDim) * 0.001
            cameraNode.camera?.zFar = Double(safeDim) * 100.0
            cameraNode.position = SCNVector3(distance * 0.75, distance * 0.55, distance * 0.95)
            cameraNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(cameraNode)

            DispatchQueue.main.async {
                self.sceneView.scene = scene
                handler(nil)
            }
        }
    }
}

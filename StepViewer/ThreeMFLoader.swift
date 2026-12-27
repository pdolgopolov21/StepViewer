//
//  ThreeMFLoader.swift
//  StepViewer
//
//  Created by Pavel Dolgopolov on 27.12.2026.
//

import Foundation
import SceneKit

enum ThreeMFLoader {
    static func load(
        from url: URL,
        progressHandler: ((Double, String) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) -> SCNNode? {
        if shouldCancel?() == true { return nil }
        progressHandler?(0.10, "Unpacking 3MF archive...")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-q", url.path, "-d", tempDir.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
        } catch {
            return nil
        }

        if shouldCancel?() == true { return nil }

        // Ищем все .model файлы (основной и вложенные сборки)
        guard let enumerator = FileManager.default.enumerator(at: tempDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        var modelXMLURLs: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension.lowercased() == "model" {
                modelXMLURLs.append(fileURL)
            }
        }
        // Сортируем так, чтобы 3D/3dmodel.model обрабатывался первым
        modelXMLURLs.sort { $0.path.count < $1.path.count }
        guard let primaryXML = modelXMLURLs.first else { return nil }

        let root = SCNNode()
        root.name = "ThreeMFRoot"

        for (idx, xmlURL) in modelXMLURLs.enumerated() {
            if shouldCancel?() == true { return nil }
            let baseProgress = 0.25 + (Double(idx) / Double(max(1, modelXMLURLs.count))) * 0.55
            progressHandler?(baseProgress, "Parsing 3MF model...")

            guard let xmlData = try? Data(contentsOf: xmlURL, options: .mappedIfSafe) else { continue }
            let parserDelegate = ThreeMFParserDelegate(
                archiveRoot: tempDir,
                shouldCancel: shouldCancel
            )
            let parser = XMLParser(data: xmlData)
            parser.delegate = parserDelegate
            if parser.parse(), let subNode = parserDelegate.buildRootNode() {
                root.addChildNode(subNode)
            }
        }

        progressHandler?(0.85, "Finalizing 3MF scene...")
        return root.childNodes.isEmpty ? nil : root
    }
}

private final class ThreeMFParserDelegate: NSObject, XMLParserDelegate {
    struct TriangleItem {
        let v1: Int32
        let v2: Int32
        let v3: Int32
        let pid: String
        let p1: Int
        let p2: Int
        let p3: Int
    }

    struct MeshData {
        var vertices: [SCNVector3] = []
        var triangles: [TriangleItem] = []
    }

    struct TextureGroup {
        let texID: String
        var uvs: [CGPoint] = []
    }

    private let archiveRoot: URL
    private let shouldCancel: (() -> Bool)?

    private var colorsByKey: [String: NSColor] = [:] // "groupID:index" -> NSColor
    private var texturesByID: [String: NSImage] = [:] // texID -> NSImage
    private var textureGroups: [String: TextureGroup] = [:] // groupID -> TextureGroup

    private var currentGroupID: String = ""
    private var currentGroupIndex: Int = 0
    private var currentTexGroup: TextureGroup?

    private var meshes: [String: MeshData] = [:]
    private var currentObjectID: String = ""
    private var currentDefaultPID: String?
    private var currentDefaultPIndex: Int = 0
    private var currentMesh: MeshData?

    init(archiveRoot: URL, shouldCancel: (() -> Bool)?) {
        self.archiveRoot = archiveRoot
        self.shouldCancel = shouldCancel
        super.init()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if shouldCancel?() == true {
            parser.abortParsing()
            return
        }

        let localName = elementName.components(separatedBy: ":").last ?? elementName

        switch localName {
        case "basematerials", "colorgroup":
            currentGroupID = attributeDict["id"] ?? ""
            currentGroupIndex = 0

        case "base", "color":
            let hex = attributeDict["displaycolor"] ?? attributeDict["color"] ?? "#CCCCCC"
            if let color = parseHexColor(hex) {
                colorsByKey["\(currentGroupID):\(currentGroupIndex)"] = color
            }
            currentGroupIndex += 1

        case "texture2d":
            if let id = attributeDict["id"], let rawPath = attributeDict["path"] {
                let cleanPath = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
                let texURL = archiveRoot.appendingPathComponent(cleanPath)
                if let img = NSImage(contentsOf: texURL) {
                    texturesByID[id] = img
                }
            }

        case "texture2dgroup":
            if let id = attributeDict["id"], let texID = attributeDict["texid"] {
                currentGroupID = id
                currentTexGroup = TextureGroup(texID: texID, uvs: [])
            }

        case "tex2coord":
            if let uStr = attributeDict["u"], let vStr = attributeDict["v"],
               let u = Double(uStr), let v = Double(vStr) {
                // В 3MF V=0 снизу, в SceneKit V=0 сверху -> инвертируем (1.0 - v)
                currentTexGroup?.uvs.append(CGPoint(x: CGFloat(u), y: CGFloat(1.0 - v)))
            }

        case "object":
            currentObjectID = attributeDict["id"] ?? UUID().uuidString
            currentDefaultPID = attributeDict["pid"]
            currentDefaultPIndex = Int(attributeDict["pindex"] ?? "0") ?? 0

        case "mesh":
            currentMesh = MeshData()
            currentMesh?.vertices.reserveCapacity(4096)
            currentMesh?.triangles.reserveCapacity(4096)

        case "vertex":
            if let xStr = attributeDict["x"], let yStr = attributeDict["y"], let zStr = attributeDict["z"],
               let x = Float(xStr), let y = Float(yStr), let z = Float(zStr) {
                // Конвертируем Z-up (3MF) в Y-up (SceneKit)
                currentMesh?.vertices.append(SCNVector3(x, z, -y))
            }

        case "triangle":
            if let v1Str = attributeDict["v1"], let v2Str = attributeDict["v2"], let v3Str = attributeDict["v3"],
               let v1 = Int32(v1Str), let v2 = Int32(v2Str), let v3 = Int32(v3Str) {
                let pid = attributeDict["pid"] ?? currentDefaultPID ?? "default"
                let p1 = Int(attributeDict["p1"] ?? "") ?? currentDefaultPIndex
                let p2 = Int(attributeDict["p2"] ?? "") ?? p1
                let p3 = Int(attributeDict["p3"] ?? "") ?? p1
                currentMesh?.triangles.append(
                    TriangleItem(v1: v1, v2: v2, v3: v3, pid: pid, p1: p1, p2: p2, p3: p3)
                )
            }

        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        if localName == "texture2dgroup", let group = currentTexGroup {
            textureGroups[currentGroupID] = group
            currentTexGroup = nil
        } else if localName == "mesh", let mesh = currentMesh {
            meshes[currentObjectID] = mesh
            currentMesh = nil
        }
    }

    func buildRootNode() -> SCNNode? {
        let root = SCNNode()

        for (objID, mesh) in meshes where !mesh.vertices.isEmpty && !mesh.triangles.isEmpty {
            // Группируем треугольники по материалу или текстуре
            var colorBuckets: [String: [Int32]] = [:]
            var textureBuckets: [String: [TriangleItem]] = [:]

            for tri in mesh.triangles {
                if textureGroups[tri.pid] != nil {
                    textureBuckets[tri.pid, default: []].append(tri)
                } else {
                    let key = "\(tri.pid):\(tri.p1)"
                    colorBuckets[key, default: []].append(contentsOf: [tri.v1, tri.v2, tri.v3])
                }
            }

            // 1. Строим геометрию для цветных зон (basematerials / colorgroup)
            if !colorBuckets.isEmpty {
                let vSource = SCNGeometrySource(vertices: mesh.vertices)
                var elements: [SCNGeometryElement] = []
                var materials: [SCNMaterial] = []

                for (key, indices) in colorBuckets where !indices.isEmpty {
                    elements.append(SCNGeometryElement(indices: indices, primitiveType: .triangles))
                    let mat = SCNMaterial()
                    mat.diffuse.contents = colorsByKey[key] ?? NSColor(srgbRed: 0.75, green: 0.75, blue: 0.78, alpha: 1.0)
                    mat.lightingModel = .blinn
                    mat.isDoubleSided = true
                    materials.append(mat)
                }

                let geo = SCNGeometry(sources: [vSource], elements: elements)
                geo.materials = materials
                let node = SCNNode(geometry: geo)
                node.name = "3MFColorMesh_\(objID)"
                root.addChildNode(node)
            }

            // 2. Строим геометрию для текстурированных зон (texture2dgroup)
            for (groupID, tris) in textureBuckets {
                guard let texGroup = textureGroups[groupID],
                      let image = texturesByID[texGroup.texID],
                      !tris.isEmpty else { continue }

                var outVerts: [SCNVector3] = []

                var outUVs: [CGPoint] = []
                var outIndices: [Int32] = []
                outVerts.reserveCapacity(tris.count * 3)
                outUVs.reserveCapacity(tris.count * 3)
                outIndices.reserveCapacity(tris.count * 3)
                for tri in tris {
                let vRefs = [Int(tri.v1), Int(tri.v2), Int(tri.v3)]
                let uvRefs = [tri.p1, tri.p2, tri.p3]
                for k in 0..<3 {
                let vIdx = vRefs[k]
                guard vIdx >= 0 && vIdx < mesh.vertices.count else { continue }
                let outIdx = Int32(outVerts.count)
                outVerts.append(mesh.vertices[vIdx])
                outIndices.append(outIdx)
                let uvIdx = uvRefs[k]
                if uvIdx >= 0 && uvIdx < texGroup.uvs.count {
                outUVs.append(texGroup.uvs[uvIdx])
                } else {
                outUVs.append(.zero)
                }
                }
                }
                guard !outVerts.isEmpty else { continue }
                let vSource = SCNGeometrySource(vertices: outVerts)
                let uvSource = SCNGeometrySource(textureCoordinates: outUVs)
                let el = SCNGeometryElement(indices: outIndices, primitiveType: .triangles)
                let geo = SCNGeometry(sources: [vSource, uvSource], elements: [el])
                let mat = SCNMaterial()
                mat.diffuse.contents = image
                mat.diffuse.wrapS = .repeat
                mat.diffuse.wrapT = .repeat
                mat.lightingModel = .blinn
                mat.isDoubleSided = true
                geo.materials = [mat]
                let node = SCNNode(geometry: geo)
                node.name = "3MFTexMesh_(objID)_(groupID)"
                root.addChildNode(node)
                }
                }
                return root.childNodes.isEmpty ? nil : root
                }
                private func parseHexColor(_ hex: String) -> NSColor? {
                var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.hasPrefix("#") { clean.removeFirst() }
                guard clean.count == 6 || clean.count == 8,
                let val = UInt64(clean, radix: 16) else { return nil }
                if clean.count == 8 {
                let r = CGFloat((val >> 24) & 0xFF) / 255.0
                let g = CGFloat((val >> 16) & 0xFF) / 255.0
                let b = CGFloat((val >> 8) & 0xFF) / 255.0
                let a = CGFloat(val & 0xFF) / 255.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
                } else {
                let r = CGFloat((val >> 16) & 0xFF) / 255.0
                let g = CGFloat((val >> 8) & 0xFF) / 255.0
                let b = CGFloat(val & 0xFF) / 255.0
                return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
                }
                }
                }

import AppKit
import SwiftUI

extension Notification.Name {
    static let stepViewerCommand = Notification.Name("stepViewerCommand")
    static let stepViewerCancelAll = Notification.Name("stepViewerCancelAll")
    static let stepViewerRecentChanged = Notification.Name(
        "stepViewerRecentChanged")
    static let stepViewerToggleLightPanel = Notification.Name(
        "stepViewerToggleLightPanel")
}

enum ViewerMenuCommand: Hashable {
    case about
    case openFile
    case exportFile
    case openRecent(URL)
    case toggleDarkGrid
    case toggleModelInfo
    case toggleWireframe
    case toggleXRay
    case toggleSmoothShading
    case toggleMeasure
    case toggleProjection
    case cameraPreset(CameraPreset)
    case snapshot
    case toggleLightPanel
}

// MARK: - Ring Buffer for Recent Files (RAM only)

final class RecentFilesBuffer: ObservableObject {
    static let shared = RecentFilesBuffer(capacity: 10)

    let capacity: Int
    @Published private(set) var urls: [URL] = []

    init(capacity: Int = 10) {
        self.capacity = capacity
    }

    func add(_ url: URL) {
        urls.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        urls.insert(url, at: 0)
        if urls.count > capacity {
            urls.removeLast(urls.count - capacity)
        }
        NotificationCenter.default.post(
            name: .stepViewerRecentChanged, object: nil)
    }

    func clear() {
        urls.removeAll()
        NotificationCenter.default.post(
            name: .stepViewerRecentChanged, object: nil)
    }
}

// MARK: - AppDelegate

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var keyMonitor: Any?
    private var menuRemoveObserver: NSObjectProtocol?
    private var menuAddObserver: NSObjectProtocol?
    private var isUpdatingMenu = false
    var onSingleKeyShortcut: ((String) -> Bool)?
    private var recentObserver: NSObjectProtocol?

 
    private var toggleMenuItems: [ViewerMenuCommand: NSMenuItem] = [:]
    private var lastKnownStates: [ViewerMenuCommand: Bool] = [:]

    @objc private func clearRecentFiles() {
        RecentFilesBuffer.shared.clear()
        ensureNativeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.setActivationPolicy(.regular)

        setupSingleKeyMonitor()
        ensureNativeMainMenu()

        let center = NotificationCenter.default
        let handler: (Notification) -> Void = { [weak self] note in
            if let menu = note.object as? NSMenu, menu === NSApp.mainMenu {
                self?.ensureNativeMainMenu()
            }
        }
        menuRemoveObserver = center.addObserver(
            forName: NSMenu.didRemoveItemNotification, object: nil,
            queue: .main, using: handler)
        menuAddObserver = center.addObserver(
            forName: NSMenu.didAddItemNotification, object: nil, queue: .main,
            using: handler)

        recentObserver = center.addObserver(
            forName: .stepViewerRecentChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.ensureNativeMainMenu()
        }

        DispatchQueue.main.async {
            self.ensureNativeMainMenu()
            self.bringWindowToFront(centerWindow: true)
        }
    }

    func updateMenuCheckmarks(
        darkGrid: Bool,
        modelInfo: Bool,
        wireframe: Bool,
        xray: Bool,
        smoothShading: Bool,
        lightPanel: Bool,
        measure: Bool,
        orthographic: Bool
    ) {
        lastKnownStates = [
            .toggleDarkGrid: darkGrid,
            .toggleModelInfo: modelInfo,
            .toggleWireframe: wireframe,
            .toggleXRay: xray,
            .toggleSmoothShading: smoothShading,
            .toggleLightPanel: lightPanel,
            .toggleMeasure: measure,
            .toggleProjection: orthographic,
        ]
        applySavedCheckmarks()
    }

    private func applySavedCheckmarks() {
        for (command, isOn) in lastKnownStates {
            toggleMenuItems[command]?.state = isOn ? .on : .off
        }
    }

    private func ensureNativeMainMenu() {
        guard !isUpdatingMenu else { return }
        let items = NSApp.mainMenu?.items ?? []

        let recentTitles = RecentFilesBuffer.shared.urls.map {
            $0.lastPathComponent
        }
        let recentMenuTitles =
            items.first(where: { $0.title == "File" })?
            .submenu?.items
            .first(where: { $0.title == "Open Recent" })?
            .submenu?.items
            .compactMap { $0.isSeparatorItem ? nil : $0.title } ?? []
        let recentOk =
            recentTitles.isEmpty
            ? recentMenuTitles == ["No Recent Files"]
            : recentMenuTitles.starts(with: recentTitles)

        let isExactMatch =
            items.count == 3
            && items[1].title == "File"
            && items[2].title == "View"
            && (items[2].submenu?.items.contains(where: {
                $0.title == "Toggle Dark Grid Background"
            }) ?? false)
            && recentOk

        if !isExactMatch {
            isUpdatingMenu = true
            buildNativeMainMenu()
            NSApp.mainMenu?.delegate = self
            applySavedCheckmarks()
            isUpdatingMenu = false
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        ensureNativeMainMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === NSApp.mainMenu {
            ensureNativeMainMenu()
        }
        applySavedCheckmarks()
    }

    private func buildNativeMainMenu() {
        toggleMenuItems.removeAll()
        let mainMenu = NSMenu()

        // 1. App Menu (StepViewer)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()

        let aboutItem = NSMenuItem(
            title: "About StepViewer",
            action: #selector(handleMenuAction(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = self
        aboutItem.representedObject = ViewerMenuCommand.about
        appMenu.addItem(aboutItem)

        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: "Quit StepViewer",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File Menu
        let fileMenuItem = NSMenuItem(
            title: "File", action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: "File")

        addMenuItem(
            to: fileMenu, title: "Open...", key: "o", modifiers: .command,
            command: .openFile)

        // --- Open Recent ---
        let recentItem = NSMenuItem(
            title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        if RecentFilesBuffer.shared.urls.isEmpty {
            let empty = NSMenuItem(
                title: "No Recent Files", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
        } else {
            for url in RecentFilesBuffer.shared.urls {
                let item = NSMenuItem(
                    title: url.lastPathComponent,
                    action: #selector(handleMenuAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = ViewerMenuCommand.openRecent(url)
                recentMenu.addItem(item)
            }
            recentMenu.addItem(NSMenuItem.separator())
            let clearItem = NSMenuItem(
                title: "Clear",
                action: #selector(clearRecentFiles),
                keyEquivalent: ""
            )
            clearItem.target = self
            recentMenu.addItem(clearItem)
        }
        recentItem.submenu = recentMenu
        fileMenu.addItem(recentItem)

        fileMenu.addItem(NSMenuItem.separator())
        addMenuItem(
            to: fileMenu, title: "Export As...", key: "e", modifiers: .command,
            command: .exportFile)

        addMenuItem(
            to: fileMenu, title: "Export Screenshot (PNG)...", key: "s",
            modifiers: [.command, .shift], command: .snapshot)

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. View Menu
        let viewMenuItem = NSMenuItem(
            title: "View", action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: "View")
        viewMenu.delegate = self

        addMenuItem(
            to: viewMenu, title: "Toggle Dark Grid Background", key: "g",
            modifiers: .command, command: .toggleDarkGrid)
        addMenuItem(
            to: viewMenu, title: "Toggle Model Information", key: "i",
            modifiers: .command, command: .toggleModelInfo)
        viewMenu.addItem(NSMenuItem.separator())
        addMenuItem(
            to: viewMenu, title: "Wireframe Mode", key: "z", modifiers: [],
            command: .toggleWireframe)
        addMenuItem(
            to: viewMenu, title: "X-Ray Mode", key: "x", modifiers: [],
            command: .toggleXRay)
        addMenuItem(
            to: viewMenu, title: "Smooth Shading", key: "s", modifiers: [],
            command: .toggleSmoothShading)

        addMenuItem(
            to: viewMenu, title: "Lighting & Color", key: "c", modifiers: [],
            command: .toggleLightPanel)

        addMenuItem(
            to: viewMenu, title: "Measure Distance", key: "m", modifiers: [],
            command: .toggleMeasure)
        viewMenu.addItem(NSMenuItem.separator())
        addMenuItem(
            to: viewMenu, title: "Toggle Perspective / Orthographic", key: "p",
            modifiers: [], command: .toggleProjection)
        viewMenu.addItem(NSMenuItem.separator())
        addMenuItem(
            to: viewMenu, title: "Reset / Isometric", key: "r", modifiers: [],
            command: .cameraPreset(.isometric))
        addMenuItem(
            to: viewMenu, title: "Front", key: "1", modifiers: [],
            command: .cameraPreset(.front))
        addMenuItem(
            to: viewMenu, title: "Back", key: "2", modifiers: [],
            command: .cameraPreset(.back))
        addMenuItem(
            to: viewMenu, title: "Left", key: "3", modifiers: [],
            command: .cameraPreset(.left))
        addMenuItem(
            to: viewMenu, title: "Right", key: "4", modifiers: [],
            command: .cameraPreset(.right))
        addMenuItem(
            to: viewMenu, title: "Top", key: "5", modifiers: [],
            command: .cameraPreset(.top))
        addMenuItem(
            to: viewMenu, title: "Bottom", key: "6", modifiers: [],
            command: .cameraPreset(.bottom))
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)
        NSApp.mainMenu = mainMenu
    }
    private func addMenuItem(
        to menu: NSMenu,
        title: String,
        key: String,
        modifiers: NSEvent.ModifierFlags,
        command: ViewerMenuCommand
    ) {
        let item = NSMenuItem(
            title: title,
            action: #selector(handleMenuAction(_:)),
            keyEquivalent: key
        )
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.representedObject = command
        menu.addItem(item)
        toggleMenuItems[command] = item
    }
    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        guard let cmd = sender.representedObject as? ViewerMenuCommand else {
            return
        }
        NotificationCenter.default.post(name: .stepViewerCommand, object: cmd)
    }
    private func setupSingleKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard let self = self else { return event }
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return event
            }
            let mods = event.modifierFlags.intersection([
                .command, .control, .option,
            ])
            guard mods.isEmpty,
                let chars = event.charactersIgnoringModifiers?.lowercased(),
                !chars.isEmpty
            else {
                return event
            }
            if self.onSingleKeyShortcut?(chars) == true {
                return nil
            }
            return event
        }
    }
    private func bringWindowToFront(centerWindow: Bool) {
        NSRunningApplication.current.activate(options: [
            .activateAllWindows, .activateIgnoringOtherApps,
        ])
        for window in NSApp.windows where window.canBecomeMain {
            window.tabbingMode = .disallowed
            if window.isMiniaturized { window.deminiaturize(nil) }
            if centerWindow {
                window.setContentSize(NSSize(width: 1000, height: 700))
                window.center()
            }
            window.makeKeyAndOrderFront(nil)
        }
    }
    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows flag: Bool
    ) -> Bool {
        bringWindowToFront(centerWindow: !flag)
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        return true
    }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool
    {
        return true
    }
    private func hideExtraMenus() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let allowedTitles: Set = ["File", "Файл", "View", "Вид"]
        for index in 1..<mainMenu.items.count {
            let item = mainMenu.items[index]
            item.isHidden = !allowedTitles.contains(item.title)
        }
    }
    deinit {
        if let observer = recentObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
// MARK: - App
@main
struct StepViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var recentFiles = RecentFilesBuffer.shared
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var selectedFileURL: URL?
    @State private var showDarkGrid = false
    @State private var showModelInfo = false
    @State private var isWireframe = false
    @State private var isXRay = false
    @State private var isSmoothShading = false
    @State private var isOrthographic = false
    @State private var isMeasureMode = false
    @State private var isLightPanelVisible = false
    @State private var cameraPresetTrigger: CameraTrigger? = nil
    @State private var snapshotTrigger: UUID? = nil
    init() {
        UserDefaults.standard.set("manual", forKey: "AppleWindowTabbingMode")
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let userArgs = rawArgs.filter { arg in
            !arg.hasPrefix("-NSDocument") && !arg.hasPrefix("-psn_")
                && !arg.hasPrefix("-Apple")
        }
        let isTerminal = ProcessInfo.processInfo.environment["TERM"] != nil
        if userArgs.contains("-h") || userArgs.contains("--help")
            || (isTerminal && userArgs.isEmpty)
        {
            Self.printHelp()
            exit(0)
        }
        if userArgs.contains("-o") || userArgs.contains("--output")
            || userArgs.contains("--export-dir")
        {
            Self.runHeadlessBatchConversion(args: userArgs)
            exit(0)
        }
        if let infoIndex = userArgs.firstIndex(where: {
            $0 == "-i" || $0 == "--info"
        }) {
            let fileIndex = userArgs.index(after: infoIndex)
            guard fileIndex < userArgs.endIndex else {
                fputs(
                    "Error: Missing file path after (userArgs[infoIndex])\n",
                    stderr)
                exit(1)
            }
            let path = userArgs[fileIndex]
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                fputs("Error: File not found at '(path)'\n", stderr)
                exit(1)
            }
            _ = NSApplication.shared
            guard let loaded = ModelAnalyzer.loadModel(from: url) else {
                fputs(
                    "Error: Unsupported or corrupted file '(path)'\n", stderr)
                exit(1)
            }
            let stats =
                loaded.precomputedStats
                ?? ModelAnalyzer.calculateStats(for: loaded.node)
            print("File: (url.lastPathComponent)")
            print(stats.formattedDescription)
            exit(0)
        }
    }
    // MARK: - Scene
    var body: some Scene {
        WindowGroup {
            ContentView(
                isImporting: $isImporting,
                isExporting: $isExporting,
                externalFileURL: $selectedFileURL,
                showDarkGrid: $showDarkGrid,
                showModelInfo: $showModelInfo,
                isWireframe: $isWireframe,
                isXRay: $isXRay,
                isSmoothShading: $isSmoothShading,
                isOrthographic: $isOrthographic,
                isMeasureMode: $isMeasureMode,
                isLightPanelVisible: $isLightPanelVisible,
                cameraPresetTrigger: $cameraPresetTrigger,
                snapshotTrigger: $snapshotTrigger
            )
            .frame(minWidth: 700, minHeight: 500)
            .onAppear {
                appDelegate.onSingleKeyShortcut = { key in
                    handleSingleKey(key)
                }
                syncMenuCheckmarks()
            }
            .onChange(of: showDarkGrid) { _ in syncMenuCheckmarks() }
            .onChange(of: showModelInfo) { _ in syncMenuCheckmarks() }
            .onChange(of: isWireframe) { _ in syncMenuCheckmarks() }
            .onChange(of: isXRay) { _ in syncMenuCheckmarks() }
            .onChange(of: isSmoothShading) { _ in syncMenuCheckmarks() }
            .onChange(of: isLightPanelVisible) { _ in syncMenuCheckmarks() }
            .onChange(of: isMeasureMode) { _ in syncMenuCheckmarks() }
            .onChange(of: isOrthographic) { _ in syncMenuCheckmarks() }
            .onReceive(
                NotificationCenter.default.publisher(for: .stepViewerCommand)
            ) { note in
                guard let cmd = note.object as? ViewerMenuCommand else {
                    return
                }
                applyCommand(cmd)
            }
        }
    }
    private func syncMenuCheckmarks() {
        appDelegate.updateMenuCheckmarks(
            darkGrid: showDarkGrid,
            modelInfo: showModelInfo,
            wireframe: isWireframe,
            xray: isXRay,
            smoothShading: isSmoothShading,
            lightPanel: isLightPanelVisible,
            measure: isMeasureMode,
            orthographic: isOrthographic
        )
    }
    private func applyCommand(_ cmd: ViewerMenuCommand) {
        switch cmd {
        case .about:
            showAboutPanel()
        case .openFile:
            isImporting = true
        case .exportFile:
            isExporting = true
        case .openRecent(let url):
            selectedFileURL = url
        case .toggleDarkGrid:
            showDarkGrid.toggle()
        case .toggleModelInfo:
            showModelInfo.toggle()
        case .toggleWireframe:
            isWireframe.toggle()
            if isWireframe { isXRay = false }
        case .toggleXRay:
            isXRay.toggle()
            if isXRay { isWireframe = false }
        case .toggleSmoothShading:
            isSmoothShading.toggle()
        case .toggleMeasure:
            isMeasureMode.toggle()
        case .toggleProjection:
            isOrthographic.toggle()
        case .cameraPreset(let preset):
            cameraPresetTrigger = CameraTrigger(preset: preset)
        case .snapshot:
            snapshotTrigger = UUID()
        case .toggleLightPanel:
            isLightPanelVisible.toggle()
        }
    }
    private func handleSingleKey(_ key: String) -> Bool {
        switch key {
        case "1":
            applyCommand(.cameraPreset(.front))
        case "2":
            applyCommand(.cameraPreset(.back))
        case "3":
            applyCommand(.cameraPreset(.left))
        case "4":
            applyCommand(.cameraPreset(.right))
        case "5":
            applyCommand(.cameraPreset(.top))
        case "6":
            applyCommand(.cameraPreset(.bottom))
        case "r":
            applyCommand(.cameraPreset(.isometric))
        case "z":
            applyCommand(.toggleWireframe)
        case "x":
            applyCommand(.toggleXRay)
        case "s":
            applyCommand(.toggleSmoothShading)
        case "c":
            applyCommand(.toggleLightPanel)
        case "m":
            applyCommand(.toggleMeasure)
        case "p":
            applyCommand(.toggleProjection)
        default:
            return false
        }
        return true
    }

    // MARK: - About
    private func showAboutPanel() {
        let credits = NSMutableAttributedString()
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        paragraphStyle.lineSpacing = 4
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle,
        ]
        credits.append(
            NSAttributedString(
                string:
                    "Author: Pavel Dolgopolov.\nEmail: p.dolgopolov21@gmail.com\n\n",
                attributes: baseAttrs
            ))
        let githubURL = "https://github.com/pdolgopolov21"
        var linkAttrs = baseAttrs

        if let url = URL(string: githubURL) {
            linkAttrs[.link] = url
        }

        linkAttrs[.foregroundColor] = NSColor.linkColor
        credits.append(
            NSAttributedString(string: githubURL, attributes: linkAttrs))
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            .applicationVersion: Bundle.main.infoDictionary?[
                "CFBundleShortVersionString"] as? String ?? "1.2.0",
        ])
    }

    // MARK: - Headless CLI conversion
    private static func runHeadlessBatchConversion(args: [String]) {
        _ = NSApplication.shared
        var inputPaths: [String] = []
        var singleOutputPath: String?
        var exportDirPath: String?
        var targetFormat: String = "stl"
        var repair = true
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-o", "--output":
                if i + 1 < args.count {
                    singleOutputPath = args[i + 1]
                    i += 1
                }
            case "--export-dir":
                if i + 1 < args.count {
                    exportDirPath = args[i + 1]
                    i += 1
                }
            case "-f", "--format":
                if i + 1 < args.count {
                    targetFormat = args[i + 1]
                        .lowercased()
                        .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    i += 1
                }
            case "--no-repair":
                repair = false
            default:
                if !arg.hasPrefix("-") {
                    inputPaths.append(arg)
                }
            }
            i += 1
        }
        guard !inputPaths.isEmpty else {
            fputs("Error: No input files specified.\n", stderr)
            exit(1)
        }
        if let outPath = singleOutputPath {
            let inURL = URL(fileURLWithPath: inputPaths[0])
            let outURL = URL(fileURLWithPath: outPath)
            do {

                print(
                    "Converting \(inURL.lastPathComponent) -> \(outURL.lastPathComponent)..."
                )
                try ModelExporter.convertFile(
                    from: inURL, to: outURL, repair: repair)
                print("Done: \(outURL.path)")
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
            return
        }
        guard let dirPath = exportDirPath else {
            fputs(
                "Error: Specify either -o <file> or --export-dir <directory>\n",
                stderr)
            exit(1)
        }
        let exportDirURL = URL(fileURLWithPath: dirPath)
        var successCount = 0
        var failCount = 0
        for path in inputPaths {
            let inURL = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: inURL.path) else {
                fputs("[SKIP] File not found: \(path)\n", stderr)
                failCount += 1
                continue
            }
            try? FileManager.default.createDirectory(
                at: exportDirURL, withIntermediateDirectories: true)

            let baseName = inURL.deletingPathExtension().lastPathComponent
            let outURL = exportDirURL.appendingPathComponent(
                "\(baseName).\(targetFormat)")
            do {
                print(
                    "[\(successCount + failCount + 1)/\(inputPaths.count)] \(inURL.lastPathComponent) -> \(outURL.lastPathComponent)"
                )
                try ModelExporter.convertFile(
                    from: inURL, to: outURL, repair: repair)
                successCount += 1
            } catch {
                fputs(
                    "[FAIL] \(inURL.lastPathComponent): \(error.localizedDescription)\n",
                    stderr)
                failCount += 1
            }
        }
        print(
            "Batch finished: \(successCount) succeeded, \(failCount) failed.")
        if failCount > 0 { exit(1) }
    }

    // MARK: - Help
    private static func printHelp() {
        print(
            """
            StepViewer — 3D CAD & Mesh Viewer for macOS (STEP, STL, OBJ, IGES, BREP)
            Version 1.3.0
            Usage:
            stepviewer [options] [file...]
            Options:
            -o, --output <file>        Convert input file to target format (.stl, .obj, .usdz, .dae, .ply, .step, .igs, .brep)
            --export-dir <dir>         Batch convert multiple files into output directory
            -f, --format <ext>         Target format for batch conversion (default: stl)
            --no-repair                Disable automatic geometry/topology repair during conversion
            -i, --info <file>          Print 3D model dimensions, volume, and estimated weight
            -h, --help                 Show this help message
            Examples:
            stepviewer part.step -o part.stl
            stepviewer *.step --export-dir ./stl_output --format stl
            stepviewer broken.step -o fixed.step
            stepviewer -i part.step
            open -n StepViewer.app --args part.step
            """)
    }
}

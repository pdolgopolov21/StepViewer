import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        hideExtraMenus()

        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didAddItemNotification,
            object: NSApp.mainMenu,
            queue: .main
        ) { [weak self] _ in
            self?.hideExtraMenus()
        }

        bringWindowToFront(centerWindow: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        bringWindowToFront(centerWindow: !flag)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

    private func bringWindowToFront(centerWindow: Bool) {
        NSApp.setActivationPolicy(.regular)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            NSApp.activate(ignoringOtherApps: true)

            for window in NSApp.windows {
                guard window.canBecomeMain else { continue }

                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                if centerWindow {
                    window.setContentSize(NSSize(width: 1000, height: 700))
                    window.center()
                }
                
                // Выталкиваем окно поверх терминала и возвращаем обычный уровень
                window.level = .floating
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    window.level = .normal
                }
            }
        }
    }


    private func hideExtraMenus() {
        guard let mainMenu = NSApp.mainMenu else { return }
        for index in 1..<mainMenu.items.count {
            mainMenu.items[index].isHidden = true
        }
    }

    deinit {
        if let observer = menuObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}


@main
struct StepViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var isImporting = false
    @State private var selectedFileURL: URL?
    @State private var showDarkGrid = false
    @State private var showModelInfo = false
    
    init() {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let userArgs = rawArgs.filter { arg in
            !arg.hasPrefix("-NSDocument") && !arg.hasPrefix("-psn_") && !arg.hasPrefix("-Apple")
        }

        let isTerminal = ProcessInfo.processInfo.environment["TERM"] != nil
        let wantsHelp = userArgs.contains("-h") || userArgs.contains("--help")
        let wantsInfo = userArgs.contains("-i") || userArgs.contains("--info")

        if wantsHelp || (isTerminal && userArgs.isEmpty) {
            printHelp()
            exit(0)
        }

        if wantsInfo {
            guard let filePath = userArgs.first(where: { !$0.hasPrefix("-") }) else {
                fputs("Error: Missing file path.\n\n", stderr)
                printHelp()
                exit(1)
            }

            let url = URL(fileURLWithPath: filePath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                fputs("Error: File not found at \(url.path)\n", stderr)
                exit(1)
            }

            _ = NSApplication.shared

            guard let node = ModelAnalyzer.loadNode(from: url) else {
                fputs("Error: Failed to parse model \(url.lastPathComponent)\n", stderr)
                exit(1)
            }

            let stats = ModelAnalyzer.calculateStats(for: node)
            print("File: \(url.lastPathComponent)")
            print(stats.formattedDescription)
            exit(0)
        }
    }

    private func printHelp() {
        let helpText = """
        StepViewer — 3D CAD & Mesh Viewer for macOS (STEP, STL, OBJ)

        Usage:
          StepViewer [options] [file]

        Options:
          -i, --info <file>    Print model dimensions, volume, and estimated print weight to console
          -h, --help           Show this help message and exit

        Examples:
          StepViewer part.step                Open 3D model in GUI window
          StepViewer -i part.step             Show model info in terminal without opening GUI
          open -n StepViewer.app --args part.step
        """
        print(helpText)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                isImporting: $isImporting,
                externalFileURL: $selectedFileURL,
                showDarkGrid: $showDarkGrid,
                showModelInfo: $showModelInfo
            )
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About StepViewer") {
                    showAboutPanel()
                }

                Divider()

                Button("Open...") {
                    isImporting = true
                }
                .keyboardShortcut("o", modifiers: .command)

                Toggle("Dark Background & Grid", isOn: $showDarkGrid)
                    .keyboardShortcut("g", modifiers: .command)

                Toggle("Model Info", isOn: $showModelInfo)
                    .keyboardShortcut("i", modifiers: .command)
            }
        }
    }

    private func showAboutPanel() {
        let credits = NSMutableAttributedString()
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        paragraphStyle.lineSpacing = 4

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle
        ]

        credits.append(NSAttributedString(
            string: "Author: Pavel Dolgopolov.\nEmail: p.dolgopolov21@gmail.com\n\n",
            attributes: baseAttrs
        ))

        let githubURL = "https://github.com/pdolgopolov21"
        var linkAttrs = baseAttrs
        linkAttrs[.link] = URL(string: githubURL)!
        linkAttrs[.foregroundColor] = NSColor.linkColor
        
        credits.append(NSAttributedString(string: githubURL, attributes: linkAttrs))

        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            .applicationVersion: "1.0"
        ])
    }
}

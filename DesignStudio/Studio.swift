import AppKit
import UniformTypeIdentifiers
import WebKit

// Kel Engage Studio: a Mac window around the design canvas in web/. This side does what a web page can't: files,
// menus, SF Symbols, pictures of the canvas and screenshots from the iOS Simulator. Nothing here uses the network.

/// Serves the bundled canvas and any SF Symbol (`/sym/<name>.png`) on the app's own address.
final class StudioFiles: NSObject, WKURLSchemeHandler {
    private var symbols: [String: Data] = [:]

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String(url.path.dropFirst())
        var data: Data?, type = "text/html"
        if path.hasPrefix("sym/") {
            data = symbol(String(path.dropFirst(4).dropLast(4)))
            type = "image/png"
        } else if !path.contains(".."), let root = Bundle.main.resourceURL {
            data = try? Data(contentsOf: root.appending(path: "web/" + path))
            type = path.hasSuffix(".js") ? "text/javascript" : path.hasSuffix(".css") ? "text/css" : "text/html"
        }
        let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: nil,
                                       headerFields: ["Content-Type": type + (type.hasPrefix("text") ? "; charset=utf-8" : "")])!
        task.didReceive(response)
        task.didReceive(data ?? Data())
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    /// Every symbol sits in the same square at the same point size, so they keep their real sizes next to each other.
    private func symbol(_ name: String) -> Data? {
        if let known = symbols[name] { return known }
        let look = NSImage.SymbolConfiguration(pointSize: 64, weight: .medium)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return nil }
        let side: CGFloat = 104, fit = min(1, side / max(image.size.width, image.size.height))
        let size = NSSize(width: image.size.width * fit, height: image.size.height * fit)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 208, pixelsHigh: 208, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        let png = rep.representation(using: .png, properties: [:])
        symbols[name] = png
        return png
    }

    static let symbolNames: [String] = {
        let path = "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist"
        let plist = NSDictionary(contentsOfFile: path)?["symbols"] as? [String: Any]
        return (plist?.keys.map { $0 } ?? []).sorted()
    }()
}

final class Studio: NSObject, NSApplicationDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var window: NSWindow!
    private var web: WKWebView!
    private let files = StudioFiles()
    private var isClosing = false

    /// `--home <folder>` and `--script <file>` are for the tests: a throwaway design and a script to run in it.
    private static func argument(_ name: String) -> String? {
        let all = CommandLine.arguments
        return all.firstIndex(of: name).flatMap { all.indices.contains($0 + 1) ? all[$0 + 1] : nil }
    }
    private let home: URL = argument("--home").map { URL(filePath: $0) }
        ?? URL.applicationSupportDirectory.appending(path: "Kel Engage Studio")
    private var design: URL { home.appending(path: "design.json") }
    private var versions: URL { home.appending(path: "versions") }

    func applicationDidFinishLaunching(_ note: Notification) {
        try? FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(files, forURLScheme: "studio")
        setup.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "studio")
        setup.preferences.setValue(true, forKey: "developerExtrasEnabled")
        web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsMagnification = false
        web.underPageBackgroundColor = .windowBackgroundColor

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 1000)
        let isTest = Self.argument("--script") != nil
        window = NSWindow(contentRect: isTest ? NSRect(x: 0, y: 0, width: 2200, height: 1300) : screen,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Kel Engage Studio"
        window.minSize = NSSize(width: 1000, height: 640)
        window.contentView = web
        window.delegate = self
        window.tabbingMode = .disallowed
        if !isTest { window.setFrameAutosaveName("Studio"); window.makeKeyAndOrderFront(nil) }
        buildMenus()
        web.load(URLRequest(url: URL(string: "studio://app/index.html")!))
        if !isTest { NSApp.activate() }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isClosing, FileManager.default.fileExists(atPath: self.home.appending(path: "finished.json").path(percentEncoded: false)) else { return }
                self.web.evaluateJavaScript("window.studioLook?.()", completionHandler: nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// The last edit may still be waiting to save.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard !isClosing, web?.url != nil else { return .terminateNow }
        isClosing = true
        web.callAsyncJavaScript("await window.studioFlush?.()", in: nil, in: .page) { _ in app.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        web.window?.makeFirstResponder(web)
        guard let path = Self.argument("--script"), let script = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        web.callAsyncJavaScript(script, in: nil, in: .page) { result in
            switch result {
            case .success(let value): print(value)
            case .failure where self.web.isLoading: return   // The canvas started again; the script runs again with it.
            case .failure(let error): print("FAILED:", (error as NSError).userInfo)
            }
            fflush(stdout)
            exit(0)
        }
    }

    // The canvas is the only page: a link never replaces it.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == "studio" ? .allow : .cancel
    }

    // MARK: What the canvas asks for

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let what = body["do"] as? String else { return (nil, "Unknown request") }
        let text = body["text"] as? String ?? "", name = body["name"] as? String ?? "Design"
        do {
            switch what {
            case "load":
                return (try? String(contentsOf: design, encoding: .utf8), nil)
            case "save":
                try Data(text.utf8).write(to: design, options: .atomic)
            case "keepBroken":
                try FileManager.default.copyItem(at: design, to: home.appending(path: "design-unreadable-\(Int(Date.now.timeIntervalSince1970)).json"))
            case "handoff":
                let url = home.appending(path: "handoff.md")
                try Data(text.utf8).write(to: url, options: .atomic)
                return (url.path(percentEncoded: false), nil)
            case "copy":
                board.clearContents()
                board.setString(text, forType: .string)
            case "finished":
                return (try? String(contentsOf: home.appending(path: "finished.json"), encoding: .utf8), nil)
            case "finishedTaken":   // Only the list that was taken in: one written since stays for next time.
                let url = home.appending(path: "finished.json")
                if (try? String(contentsOf: url, encoding: .utf8)) == text { try FileManager.default.removeItem(at: url) }
            case "symbols":
                return (StudioFiles.symbolNames, nil)
            case "saveVersion":
                let safe = name.replacing("/", with: "-").replacing(":", with: "-").prefix(80)
                try Data(text.utf8).write(to: versions.appending(path: "\(Int(Date.now.timeIntervalSince1970)) \(safe).json"), options: .atomic)
            case "versions":
                return (try FileManager.default.contentsOfDirectory(atPath: versions.path(percentEncoded: false)).filter { $0.hasSuffix(".json") }.sorted(by: >), nil)
            case "openVersion":
                guard !name.contains("/") else { return (nil, "Unknown version") }
                return (try String(contentsOf: versions.appending(path: name), encoding: .utf8), nil)
            case "export":
                let panel = NSSavePanel()
                panel.nameFieldStringValue = name + ".json"
                panel.allowedContentTypes = [.json]
                guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return (nil, nil) }
                try Data(text.utf8).write(to: url, options: .atomic)
                return (url.lastPathComponent, nil)
            case "import":
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.json]
                guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return (nil, nil) }
                return (try String(contentsOf: url, encoding: .utf8), nil)
            case "picture":
                return (try await picture(body, name: name), nil)
            case "simulator":
                return (try await simulatorScreenshot(of: body["family"] as? String ?? "iOS"), nil)
            case "clipboardPicture":
                return (clipboardPicture(), nil)
            default:
                return (nil, "Unknown request: \(what)")
            }
            return (true, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// A PNG of part of the canvas, to a file Kel picks (or straight to `path` in tests).
    private func picture(_ body: [String: Any], name: String) async throws -> String? {
        let look = WKSnapshotConfiguration()
        if let r = body["rect"] as? [Double], r.count == 4 { look.rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) }
        if let width = body["width"] as? Double { look.snapshotWidth = NSNumber(value: width) }
        let image = try await web.takeSnapshot(configuration: look)
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if Self.argument("--script") != nil, let path = body["path"] as? String {
            try png.write(to: URL(filePath: path))
            return path
        }
        if body["copy"] as? Bool == true {
            board.clearContents()
            board.setData(png, forType: .png)
            return "Clipboard"
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + ".png"
        panel.allowedContentTypes = [.png]
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return nil }
        try png.write(to: url)
        return url.lastPathComponent
    }

    private struct SimulatorError: LocalizedError { let errorDescription: String? }

    /// Tests use a clipboard of their own, so they never touch Kel's.
    private let board = CommandLine.arguments.contains("--script") ? NSPasteboard(name: .init("studio-test")) : NSPasteboard.general

    /// A picture copied in another app, or a picture file copied in the Finder, as a data URI.
    private func clipboardPicture() -> String? {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL]
        // A copied file also carries its icon as a picture: the file itself is what was meant.
        let copiedFile = board.types?.contains(.fileURL) == true
        guard let image = files?.first.flatMap(NSImage.init(contentsOf:)) ?? (copiedFile ? nil : NSImage(pasteboard: board)),
              let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    /// What the running iPhone or Watch simulator shows, as a data URI.
    private func simulatorScreenshot(of family: String) async throws -> String {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let status: Int32 = try await Task.detached {
            // Both kinds can be running at once: take the one this tab is about.
            let list = Process(), out = Pipe()
            list.executableURL = URL(filePath: "/usr/bin/xcrun")
            list.arguments = ["simctl", "list", "devices", "booted", "-j"]
            list.standardOutput = out
            list.standardError = FileHandle.nullDevice
            try list.run()
            let found = try JSONSerialization.jsonObject(with: out.fileHandleForReading.readDataToEndOfFile()) as? [String: Any]
            let devices = found?["devices"] as? [String: [[String: Any]]] ?? [:]
            guard let id = devices.filter({ $0.key.contains(".\(family)-") }).values.joined().first?["udid"] as? String else { return 1 }
            let run = Process()
            run.executableURL = URL(filePath: "/usr/bin/xcrun")
            run.arguments = ["simctl", "io", id, "screenshot", file.path(percentEncoded: false)]
            run.standardOutput = FileHandle.nullDevice
            run.standardError = FileHandle.nullDevice
            try run.run()
            run.waitUntilExit()
            return run.terminationStatus
        }.value
        guard status == 0, let data = try? Data(contentsOf: file) else {
            throw SimulatorError(errorDescription: "No \(family == "watchOS" ? "Apple Watch" : "iPhone") simulator is running. Start one in Xcode, open the screen, then try again.")
        }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    // MARK: Alerts the page asks for

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    // MARK: Menus (each item runs a command in the canvas)

    @objc private func command(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        // Typing in a field: the usual text commands go to the field.
        web.callAsyncJavaScript("return window.studioCommand(id)", arguments: ["id": id], in: nil, in: .page) { [weak self] result in
            guard case .success(let value) = result, value as? String == "native" else { return }
            let native: [String: Selector] = ["cut": #selector(NSText.cut(_:)), "copy": #selector(NSText.copy(_:)), "paste": #selector(NSText.paste(_:)),
                                              "selectAll": #selector(NSText.selectAll(_:)), "undo": Selector(("undo:")), "redo": Selector(("redo:"))]
            if let action = native[id] { NSApp.sendAction(action, to: nil, from: self) }
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { true }

    private func buildMenus() {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            top.submenu = menu
            bar.addItem(top)
        }
        func item(_ title: String, _ id: String, _ key: String = "", _ keys: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(command), keyEquivalent: key)
            item.keyEquivalentModifierMask = keys
            item.representedObject = id
            item.target = self
            return item
        }
        let line = { NSMenuItem.separator() }
        menu("Kel Engage Studio", [
            NSMenuItem(title: "About Kel Engage Studio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""), line(),
            NSMenuItem(title: "Hide Kel Engage Studio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"), line(),
            NSMenuItem(title: "Quit Kel Engage Studio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        menu("File", [
            item("New Screen", "newScreen", "n"), item("Add Simulator Screenshot", "simulator"), line(),
            item("Save Version…", "saveVersion", "s"), item("Versions…", "versions"), line(),
            item("Open Design File…", "import", "o"), item("Save a Copy…", "export", "s", [.command, .shift]), line(),
            item("Export Picture…", "picture", "e"), item("Copy Picture", "copyPicture", "c", [.command, .shift]), item("Copy Changes for Claude", "handoff", "e", [.command, .shift]), line(),
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        menu("Edit", [
            item("Undo", "undo", "z"), item("Redo", "redo", "z", [.command, .shift]), line(),
            item("Cut", "cut", "x"), item("Copy", "copy", "c"), item("Paste", "paste", "v"), item("Duplicate", "duplicate", "d"),
            item("Delete", "delete"), item("Select All", "selectAll", "a"), line(),
            item("Find Screen or Command…", "find", "k"), item("Replace Text…", "replace", "f"),
        ])
        menu("View", [
            item("iPhone", "tab1", "1"), item("Watch", "tab2", "2"), item("Complications", "tab3", "3"), line(),
            item("Zoom In", "zoomIn", "+"), item("Zoom Out", "zoomOut", "-"), item("Actual Size", "zoom100", "0"),
            item("Show Everything", "zoomFit", "9"), item("Zoom to Selection", "zoomSel", "8"), line(),
            item("Play Flow", "play", "\r"), item("Flow Lines", "flow", "l"), item("Dark Appearance", "dark"), item("Large Text", "largeText"),
            item("Show Original", "original"), item("Hide Side Panels", "panels", "\\"), line(), item("Tidy Up", "tidy"),
            { let f = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"); f.keyEquivalentModifierMask = [.command, .control]; return f }(),
        ])
        menu("Window", [NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")])
        menu("Help", [item("Shortcuts", "help", "/")])
        NSApp.mainMenu = bar
    }
}

@main enum Main {
    static func main() {
        let app = NSApplication.shared, studio = Studio()
        app.delegate = studio
        app.setActivationPolicy(CommandLine.arguments.contains("--script") ? .prohibited : .regular)
        app.run()
        withExtendedLifetime(studio) {}
    }
}

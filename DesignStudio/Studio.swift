import AppKit
import UniformTypeIdentifiers
import WebKit

// Kel Engage Studio: a Mac window around the design canvas in web/. This side does what a web page can't: files,
// menus, SF Symbols, pictures of the canvas and screenshots from the iOS Simulator. Nothing here uses the network.

/// Serves the bundled canvas and any SF Symbol (`/sym/<name>.png`) on the app's own address.
final class StudioFiles: NSObject, WKURLSchemeHandler {
    private var symbols: [String: Data] = [:]
    /// Small pictures of the phone screens (organize.js), shown while they're small or moving.
    var pictures = URL.temporaryDirectory

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String(url.path.dropFirst())
        var data: Data?, type = "text/html"
        if path.hasPrefix("sym/") {
            data = symbol(String(path.dropFirst(4).dropLast(4)))
            type = "image/png"
        } else if path.hasPrefix("picture/"), !path.contains("..") {
            data = try? Data(contentsOf: pictures.appending(path: String(path.dropFirst(8))))
            type = "image/png"
        } else if !path.contains(".."), let root = Bundle.main.resourceURL {
            data = try? Data(contentsOf: root.appending(path: "web/" + path))
            type = path.hasSuffix(".js") ? "text/javascript" : path.hasSuffix(".css") ? "text/css" : path.hasSuffix(".png") ? "image/png" : "text/html"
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

/// The Claude app's sessions about this project, newest first. It keeps each one in a file of its own; only the title, folder
/// and times are used. The files aren't a documented format, so anything unexpected is skipped and "New Session" still works.
nonisolated enum ClaudeSessions {
    static func list(in folder: URL, repo: String) -> [[String: String]] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard !repo.isEmpty, let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
        let files = all.compactMap { $0 as? URL }.filter { $0.lastPathComponent.hasPrefix("local_") && $0.pathExtension == "json" }
            .map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }.prefix(150)
        var found: [(at: Double, id: String, title: String)] = []
        for (file, _) in files {
            guard let data = try? Data(contentsOf: file), let one = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = one["sessionId"] as? String, one["cwd"] as? String == repo || one["originCwd"] as? String == repo,
                  one["isArchived"] as? Bool != true, one["scheduledTaskId"] as? String == nil else { continue }
            found.append((one["lastActivityAt"] as? Double ?? 0, id, one["title"] as? String ?? "Untitled session"))
        }
        return found.sorted { $0.at > $1.at }.prefix(12).map { ["id": $0.id, "title": $0.title] }
    }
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
            case "sessions":
                let folder = sessionsFolder, repo = Self.repo
                let list = await Task.detached { ClaudeSessions.list(in: folder, repo: repo) }.value
                return (["list": list, "chosen": chosenSession], nil)
            case "chooseSession":
                chosenSession = name
            case "send":
                return try send(text, to: name)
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
            case "pictures":
                return (startPictures(), nil)
            case "takePicture":
                try await takePicture(name, html: text, size: CGSize(width: body["w"] as? Double ?? 440, height: body["h"] as? Double ?? 956))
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

    // MARK: Send to Claude

    private static let repo = Bundle.main.object(forInfoDictionaryKey: "StudioRepo") as? String ?? ""
    private static let isTest = argument("--script") != nil || argument("--home") != nil
    private var sessionsFolder: URL {
        Self.isTest ? home.appending(path: "claude-sessions") : URL.applicationSupportDirectory.appending(path: "Claude/claude-code-sessions")
    }
    private var testChoice = ""
    /// A session id, "new", or "" when Kel hasn't picked one.
    private var chosenSession: String {
        get { Self.isTest ? testChoice : UserDefaults.standard.string(forKey: "claudeSession") ?? "" }
        set { if Self.isTest { testChoice = newValue } else { UserDefaults.standard.set(newValue, forKey: "claudeSession") } }
    }

    /// Opens the Claude app at a session with the message on the clipboard, or at a new one with the message typed in.
    /// Claude's links can't type into a session that already exists. Tests get the link back and nothing opens.
    private func send(_ text: String, to session: String) throws -> (Any?, String?) {
        var link = URLComponents()
        link.scheme = "claude"
        if session == "new" {
            link.host = "code"
            link.path = "/new"
            link.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "folder", value: Self.repo)]
        } else {
            guard session.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil else { return (nil, "That isn’t a Claude session.") }
            link.host = "claude.ai"
            link.path = "/epitaxy/" + session
        }
        guard let url = link.url else { return (nil, "The link to Claude couldn’t be made.") }
        if Self.isTest { return (url.absoluteString, nil) }
        board.clearContents()   // For a new session too, in case its message box comes up empty.
        board.setString(text, forType: .string)
        guard NSWorkspace.shared.open(url) else { return (nil, "The Claude app didn’t open. Your message is copied.") }
        return (true, nil)
    }

    // MARK: Pictures of screens

    /// Draws one screen at a time, off screen, so the canvas itself is never held up.
    private lazy var painter: WKWebView = {
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(files, forURLScheme: "studio")
        return WKWebView(frame: NSRect(x: 0, y: 0, width: 440, height: 956), configuration: setup)
    }()
    private var isPainterReady = false

    /// The names of the pictures there are. A new build of Studio may draw screens differently, so it starts over.
    private func startPictures() -> [String] {
        let folder = home.appending(path: "pictures"), stamp = folder.appending(path: "build")
        files.pictures = folder
        let build = (Bundle.main.executableURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate })?.description ?? ""
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))?.filter { $0.hasSuffix(".png") } ?? []
        if (try? String(contentsOf: stamp, encoding: .utf8)) != build || names.count > 1500 {
            for name in names { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(build.utf8).write(to: stamp)
            return []
        }
        return names.map { String($0.dropLast(4)) }
    }

    private func takePicture(_ name: String, html: String, size: CGSize) async throws {
        guard name.range(of: "^[a-z0-9]{1,20}$", options: .regularExpression) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        if !isPainterReady {
            painter.load(URLRequest(url: URL(string: "studio://app/painter.html")!))
            for _ in 0..<100 where !isPainterReady {
                try await Task.sleep(for: .milliseconds(50))
                isPainterReady = (try? await painter.evaluateJavaScript("document.readyState === 'complete' && !!window.paint")) as? Bool == true
            }
        }
        painter.frame.size = size
        _ = try await painter.callAsyncJavaScript("await paint(html)", arguments: ["html": html], contentWorld: .page)
        let look = WKSnapshotConfiguration()
        look.rect = CGRect(origin: .zero, size: size)
        look.snapshotWidth = NSNumber(value: size.width * 0.6)
        let image = try await painter.takeSnapshot(configuration: look)
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: files.pictures.appending(path: name + ".png"), options: .atomic)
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
            item("New Screen", "newScreen", "n"), item("New Watch Face…", "newFace", "n", [.command, .shift]), item("Add Simulator Screenshot", "simulator"), line(),
            item("Save Version…", "saveVersion", "s"), item("Versions…", "versions"), line(),
            item("Open Design File…", "import", "o"), item("Save a Copy…", "export", "s", [.command, .shift]), line(),
            item("Export Picture…", "picture", "e"), item("Copy Picture", "copyPicture", "c", [.command, .shift]), item("Send to Claude", "send", "e", [.command, .shift]), item("Copy Changes as Text", "handoff"), line(),
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        menu("Edit", [
            item("Undo", "undo", "z"), item("Redo", "redo", "z", [.command, .shift]), line(),
            item("Cut", "cut", "x"), item("Copy", "copy", "c"), item("Paste", "paste", "v"), item("Duplicate", "duplicate", "d"),
            item("Delete", "delete"), item("Select All", "selectAll", "a"), line(),
            item("Find…", "find", "k"), item("Replace Text…", "replace", "f"),
        ])
        menu("View", [
            item("iPhone", "tab1", "1"), item("Watch", "tab2", "2"), item("Complications", "tab3", "3"), line(),
            item("Zoom In", "zoomIn", "+"), item("Zoom Out", "zoomOut", "-"), item("Actual Size", "zoom100", "0"),
            item("Show Everything", "zoomFit", "9"), item("Zoom to Selection", "zoomSel", "8"), line(),
            item("Play Flow", "play", "\r"), item("Flow Lines", "flow", "l"), item("Dark Appearance", "dark"), item("Large Text", "largeText"),
            item("Show Original", "original"), item("Hide Side Panels", "panels", "\\"), line(), item("Tidy Up", "tidy"), item("Show Only This Feature", "focusHere"), item("Show All Features", "showAll"), item("Move to a Feature…", "feature"),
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

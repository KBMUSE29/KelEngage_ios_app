// THROWAWAY: the embed test of IPHONE_PLAN.md §8 (KBMUSE29/KelEngage, H-20261222-9). Not for main.
//
// Rules (§8): Kel signs in and taps himself. This screen never reads or stores claude.ai cookies or the session, never
// injects script, and never loads the page hidden or in the background. The web view uses the default (persistent)
// website data store, as Safari-style apps do; the only things kept here are load times in seconds.
#if os(iOS)
import SafariServices
import SwiftUI
import WebKit

let embedTestURL = URL(string: "https://claude.ai/artifact/DViwNjvjEJbyGd46UHe64y")!

struct EmbedTestView: View {
    @Environment(\.openURL) private var openURL
    @State private var showSafari = false
    @AppStorage("embedTest.times") private var times = ""

    var body: some View {
        Form {
            Section {
                NavigationLink("1. Inside the app (web view)") { EmbedWebScreen() }
                Button("2. Safari sheet") { showSafari = true }
                Button("3. Plain link (opens Safari or Claude)") { openURL(embedTestURL) }
            } footer: {
                Text("Try 1 first. Sign in yourself; the app never sees your password or session.")
            }
            Section("Load times (seconds)") {
                if times.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                ForEach(times.split(separator: "\n").map(String.init), id: \.self) { Text($0).font(.footnote.monospaced()) }
                if !times.isEmpty { Button("Clear times", role: .destructive) { times = "" } }
            }
        }
        .navigationTitle("Embed Test")
        .fullScreenCover(isPresented: $showSafari) { SafariSheet(url: embedTestURL).ignoresSafeArea() }
    }
}

/// The artifact in a WKWebView, with a clock: loaded = the page's first finished navigation, usable = Kel's tap.
struct EmbedWebScreen: View {
    @State private var model = EmbedWebModel()
    @AppStorage("embedTest.times") private var times = ""

    var body: some View {
        EmbedWebView(model: model)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Kel Engage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(model.loaded.map { String(format: "loaded %.1fs", $0) } ?? "loading…").font(.caption.monospaced())
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(model.usable == nil ? "Usable" : String(format: "%.1fs", model.usable!)) {
                        guard model.usable == nil else { return }
                        model.usable = Date().timeIntervalSince(model.opened)
                        let run = model.isFirstRun ? "first" : "again"
                        times += (times.isEmpty ? "" : "\n") + String(format: "%@ %@: loaded %.1f, usable %.1f",
                            Date().formatted(date: .abbreviated, time: .shortened), run, model.loaded ?? -1, model.usable!)
                    }
                }
                ToolbarItem(placement: .secondaryAction) { Button("Reload") { model.reload() } }
            }
    }
}

@Observable
final class EmbedWebModel: NSObject, WKNavigationDelegate, WKUIDelegate {
    let opened = Date()
    var loaded: Double?
    var usable: Double?
    let isFirstRun: Bool
    @ObservationIgnored weak var webView: WKWebView?

    override init() {
        isFirstRun = !UserDefaults.standard.bool(forKey: "embedTest.opened")
        UserDefaults.standard.set(true, forKey: "embedTest.opened")
    }

    func reload() { webView?.load(URLRequest(url: embedTestURL)) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if loaded == nil { loaded = Date().timeIntervalSince(opened) }
    }

    /// A sign-in page that opens a new window (window.open, target=_blank) loads in this same view instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

struct EmbedWebView: UIViewRepresentable {
    let model: EmbedWebModel

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = model
        view.uiDelegate = model
        view.allowsBackForwardNavigationGestures = true
        model.webView = view
        view.load(URLRequest(url: embedTestURL))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

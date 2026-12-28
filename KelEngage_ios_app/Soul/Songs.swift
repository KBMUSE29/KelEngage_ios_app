import SwiftUI
import UIKit

// Soul's songs (Kel, 2026-12-26): one to memorize something, or about a moment. Claude writes it through the Companion
// (POST /api/draft/song); Kel makes it in Suno, which has no way in for other apps, and pastes the song's link back here.

/// What `KEPhone.soulSongs` returns (derive-soul.js).
struct SoulSong: Decodable, Identifiable {
    let id: String, title: String, kind: String, style: String, created: String?, making: Bool, takes: [String], playlist: String?
}

/// A song being made. Kept on this iPhone, since each one costs a request to Claude.
struct SongDraft: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case topic, entry }
    struct Song: Codable, Equatable { var title: String, style: String, lyrics: String }
    var kind = Kind.topic
    var text = "", style = ""
    var song: Song?

    static let file = URL.applicationSupportDirectory.appending(path: "song-draft.json")
    static func load(_ file: URL = file) -> SongDraft {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SongDraft.self, from: $0) } ?? SongDraft()
    }
    func keep(_ file: URL = file) {
        guard self != SongDraft() else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

enum SunoLink {
    static let create = URL(string: "https://suno.com/create")!
    /// The song's id in a link to it: suno.com/song/<id>.
    static func song(_ url: URL) -> String? {
        guard url.scheme == "https", ["suno.com", "www.suno.com"].contains(url.host()) else { return nil }
        let parts = url.pathComponents
        guard parts.count >= 3, parts[1] == "song", let id = UUID(uuidString: parts[2]) else { return nil }
        return id.uuidString.lowercased()
    }
    /// The links in what was pasted. Suno's Share gives a short link (suno.com/s/…), which is opened to see where it goes.
    static func songs(in text: String, follow: (URL) async throws -> URL? = follow) async throws -> [String] {
        var ids: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            guard var url = URL(string: String(word)) else { continue }
            if url.scheme == "https", ["suno.com", "www.suno.com"].contains(url.host()), url.pathComponents.dropFirst().first == "s", let long = try await follow(url) { url = long }
            if let id = song(url), !ids.contains(id) { ids.append(id) }
        }
        return ids
    }
    static func follow(_ url: URL) async throws -> URL? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        return try await URLSession.shared.data(for: request).1.url
    }
}

extension StoreCopy.Save {
    static func song(_ draft: SongDraft, clips: [String]) -> Self {
        .change(.init(kind: "song_save", data: .object([
            "kind": .string(draft.kind.rawValue), "source": .string(draft.text), "clips": .array(clips.map(JSONValue.string)),
            "song": .object(["title": .string(draft.song?.title ?? ""), "style": .string(draft.song?.style ?? "")]),
        ]), newID: StoreCopy.newID("soul-song")))
    }
}

struct SoulSongsView: View {
    @Environment(StoreCopy.self) private var copy
    @State private var model = DerivedModel<[SoulSong]>("soulSongs")
    @State private var isMaking = false

    var body: some View {
        List {
            Section { Button("Make a Song", systemImage: "music.note") { isMaking = true } } footer: {
                Text("A song to help you memorize something, or one about a moment you want to keep.")
            }
            ForEach(model.lists ?? []) { song in
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.headline)
                        Text([song.kind, song.created.flatMap(DayText.short)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if song.making { Text("Suno was still making this one. Check it in Engage web.").font(.callout).foregroundStyle(.secondary) }
                    ForEach(Array(song.takes.enumerated()), id: \.offset) { n, take in
                        if let url = URL(string: take) { Link(destination: url) { Label(song.takes.count > 1 ? "Play Take \(n + 1)" : "Play", systemImage: "play.circle") } }
                    }
                    if let playlist = song.playlist.flatMap(URL.init(string:)) { Link(destination: playlist) { Label("Open the Playlist", systemImage: "music.note.list") } }
                }
            }
        }
        .navigationTitle("Songs")
        .appPage()
        .refreshable { await copy.refresh() }
        .sheet(isPresented: $isMaking) { MakeSongSheet() }
        .onChange(of: copy.revision, initial: true) { model.update(copy: copy) }
    }
}

struct MakeSongSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft = SongDraft.load()
    @State private var link = ""
    @State private var clips: [String] = []
    @State private var isChecking = false
    @State private var linkIsWrong = false
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var isAsking = false
    @State private var copied: String?
    @State private var asksToStartOver = false
    @State private var safety: JournalWriter.Plan.Safety?

    private var words: String { draft.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if let safety { SafetyCard(card: safety) } else if let song = draft.song { result(song) } else { asking }
                if let problem, safety == nil { Text(problem).foregroundStyle(.red) }
            }
            .modifier(ThinkingOverlay(words: isAsking ? "Claude is writing…" : nil))
            .navigationTitle(draft.song == nil ? "Make a Song" : "Your Song").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if safety != nil { Button("Back") { safety = nil } } else { Button("Close") { task?.cancel(); draft.keep(); dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if draft.song != nil {
                        SaveFormButton(problem: $problem) { .song(draft, clips: clips) } done: { _ in draft = SongDraft(); draft.keep(); dismiss() }
                            .disabled(clips.isEmpty)
                    } else if safety == nil {
                        Button("Write It") { ask() }.disabled(isAsking || words.isEmpty)
                    }
                }
            }
            .confirmationDialog("Start over? These lyrics will be gone.", isPresented: $asksToStartOver, titleVisibility: .visible) {
                Button("Start Over", role: .destructive) { draft.song = nil; draft.keep(); clips = []; link = "" }
            }
        }
        .interactiveDismissDisabled(isAsking)
        .onDisappear { draft.keep() }
    }

    @ViewBuilder private var asking: some View {
        Section {
            Picker("Song", selection: $draft.kind) {
                Text("Memorize").tag(SongDraft.Kind.topic)
                Text("A Moment").tag(SongDraft.Kind.entry)
            }
            .pickerStyle(.segmented)
            TextField(draft.kind == .topic ? "What do you want to remember?" : "What happened? Names and small details help.", text: $draft.text, axis: .vertical).lineLimit(4...14)
            TextField("Style (optional): folk, upbeat pop…", text: $draft.style)
        } footer: {
            Text("What you write here goes to Claude for the song. A moment's words aren't saved in Kel Engage.")
        }
    }

    @ViewBuilder private func result(_ song: SongDraft.Song) -> some View {
        Section {
            part("Title", song.title)
            part("Style", song.style)
            part("Lyrics", song.lyrics)
        } header: { Text("1. Copy Into Suno") } footer: { Text("In Suno, choose Custom, then paste each part.") }
        Section { Button("Open Suno", systemImage: "arrow.up.forward.app") { openURL(SunoLink.create) } }
        Section {
            TextField("Paste the song's link", text: $link, axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            if !clips.isEmpty {
                Label(clips.count == 1 ? "Song found. Tap Save." : "\(clips.count) takes found. Tap Save.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if isChecking {
                ProgressView()
            } else if linkIsWrong {
                Text("That isn't a link to a Suno song. In Suno, open the song, then tap Share and Copy Link.").foregroundStyle(.red)
            }
        } header: { Text("2. Keep It Here") } footer: { Text("In Suno, tap Share, then Copy Link. Add both takes if you like them both.") }
        .task(id: link) { await check() }
        Section { Button("Start Over", role: .destructive) { asksToStartOver = true } }
    }

    private func part(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(copied == name ? "Copied" : "Copy", systemImage: copied == name ? "checkmark" : "doc.on.doc") { UIPasteboard.general.string = text; copied = name }
                    .buttonStyle(.borderless).font(.callout).accessibilityLabel("Copy \(name)")
            }
            Text(verbatim: text).textSelection(.enabled)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// Runs again with each change to the link; the last one counts.
    private func check() async {
        clips = []
        linkIsWrong = false
        guard !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        isChecking = true
        let found = (try? await SunoLink.songs(in: link)) ?? []
        guard !Task.isCancelled else { return }
        isChecking = false
        clips = found
        linkIsWrong = found.isEmpty
    }

    private func ask() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        struct Safety: Decodable { let card: JournalWriter.Plan.Safety? }
        problem = nil
        func derive<T: Decodable>(_ name: String, _ arg: String, as type: T.Type) throws -> T {
            try Rules.shared.derive(name, state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), arg: arg, as: type)
        }
        do {
            // Never sent without this check.
            if let card = try derive("soulSafety", words + "\n" + draft.style, as: Safety.self).card { safety = card; return }
        } catch { problem = error.localizedDescription; return }
        let body = ["kind": draft.kind.rawValue, "text": String(words.prefix(6000)), "style": String(draft.style.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))]
        draft.keep()
        isAsking = true
        task = Task {
            defer { isAsking = false }
            do {
                let answer = try await api.draft("song", body, field: "song")
                guard !Task.isCancelled else { return }
                draft.song = try derive("songDraft", String(decoding: JSONEncoder().encode(answer), as: UTF8.self), as: SongDraft.Song.self)
                draft.keep()
            } catch {
                if !Task.isCancelled { problem = (error as? Rules.RulesError)?.plain ?? error.localizedDescription }
            }
        }
    }
}

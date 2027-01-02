#if os(iOS)
import SwiftUI
import UIKit

/// Settings › Setup Guide.
struct SetupGuideView: View {
    @Environment(UploadStore.self) private var uploadStore
    @AppStorage(SetupGuide.storageKey) private var stored = ""

    var body: some View {
        let guides = SetupGuide.all(server: uploadStore.serverURL, bundleID: Bundle.main.bundleIdentifier ?? "")
        let done = SetupGuide.done(stored)
        Form {
            Section {
                Text("The steps only you can do, in case you need them again. Keep every key in your password manager, never in a chat.")
                    .foregroundStyle(.secondary)
            }
            ForEach(SetupGuide.Part.allCases, id: \.self) { part in
                Section {
                    ForEach(guides.filter { $0.part == part }) { guide in
                        let count = guide.doneCount(done)
                        NavigationLink { SetupStepsView(guide: guide) } label: {
                            LabeledContent {
                                if count == guide.steps.count {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Done")
                                } else if count > 0 {
                                    Text("\(count) of \(guide.steps.count)")
                                }
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(guide.title)
                                        if guide.isBeingBuilt { Text("Still being built").font(.footnote).foregroundStyle(.secondary) }
                                    }
                                } icon: { Image(systemName: guide.icon) }
                            }
                        }
                    }
                } header: { Text(part.rawValue) } footer: { Text(part.note) }
            }
        }
        .navigationTitle("Setup Guide")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SetupStepsView: View {
    let guide: SetupGuide
    @AppStorage(SetupGuide.storageKey) private var stored = ""
    @State private var copied: String?

    var body: some View {
        let done = SetupGuide.done(stored)
        Form {
            Section { Text(guide.why) } footer: { if let note = guide.note { Text(note) } }
            ForEach(Array(guide.steps.enumerated()), id: \.element.id) { index, step in
                let key = guide.key(step), isDone = done.contains(key)
                Section {
                    Button {
                        stored = SetupGuide.stored(isDone ? done.subtracting([key]) : done.union([key]))
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isDone ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                            Text(step.text).foregroundStyle(isDone ? .secondary : .primary).multilineTextAlignment(.leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isDone ? .isSelected : [])
                    ForEach(step.copy, id: \.self) { text in
                        Button {
                            UIPasteboard.general.string = text
                            copied = text
                        } label: {
                            LabeledContent {
                                Image(systemName: copied == text ? "checkmark" : "doc.on.doc").foregroundStyle(.tint)
                            } label: { Text(text).font(.callout.monospaced()).foregroundStyle(.primary) }
                        }
                        .accessibilityLabel("Copy \(text)")
                    }
                    if let link = step.link, let url = URL(string: link.url) {
                        Link(destination: url) { Label(link.title, systemImage: "arrow.up.right.square") }
                    }
                } header: { Text("Step \(index + 1)") }
            }
            if guide.doneCount(done) > 0 {
                Section {
                    Button("Start Over") { stored = SetupGuide.stored(guide.cleared(from: done)) }
                } footer: { Text("Clears these ticks. Nothing you set up changes.") }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle(guide.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

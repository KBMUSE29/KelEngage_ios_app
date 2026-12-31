import SwiftUI

/// Settings and Feedback open over the whole app, from any page.
enum AppSheet: String, Identifiable {
    case settings, feedback
    var id: String { rawValue }
}

/// Settings at the top right of every page (Kel, 2026-12-30). Not inside sheets: those have their own buttons there.
private struct AppPage: ViewModifier {
    @Environment(\.isInSheet) private var isInSheet

    func body(content: Content) -> some View {
        content.toolbar {
            if !isInSheet {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { AppRouter.shared.sheet = .settings }
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// A page shown inside a sheet, like Recipes in Log Food.
    @Entry var isInSheet = false
}

/// The + at the bottom right of every page, as in Engage web: a to-do, a meal or another log from anywhere, and Feedback.
private struct QuickAdd: ViewModifier {
    @State private var sheet: LogSheet?

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, 76, for: .scrollContent)   // the last row scrolls clear of the button
            .overlay { QuickAddButton(sheet: $sheet) }
            .logSheets($sheet)
            .storeSaving()
    }
}

private struct QuickAddButton: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.storeSave) private var storeSave
    @Binding var sheet: LogSheet?

    var body: some View {
        VStack {
            if uploadStore.isConfigured {
                Menu {
                    Button("To-Do", systemImage: "checklist") { sheet = .todo }
                    Button("Meal", systemImage: "fork.knife") { sheet = .meal }
                    Button("Scan Food", systemImage: "barcode.viewfinder") { sheet = .scan }
                    Button("Weight", systemImage: "scalemass") { sheet = .weight }
                    if storeSave != nil {
                        Button("Exercise", systemImage: "figure.strengthtraining.traditional") { sheet = .exercise }
                    }
                    if uploadStore.usesDeviceToken {
                        Button("Feedback", systemImage: "exclamationmark.bubble") {
                            FeedbackOverlay.shared.rememberPlace()
                            AppRouter.shared.sheet = .feedback
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(.tint, in: .circle)
                        .contentShape(.circle)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Add")
                .padding(.trailing, 16)
                .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .ignoresSafeArea(.keyboard)   // stays behind the keyboard while searching
    }
}

extension View {
    func appPage() -> some View { modifier(AppPage()) }
    func quickAdd() -> some View { modifier(QuickAdd()) }
}

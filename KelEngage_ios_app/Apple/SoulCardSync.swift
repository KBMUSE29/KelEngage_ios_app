#if os(iOS)
import Foundation
import WidgetKit

/// Fetches the Soul widget's card for the widget (contract 4.4). Only a paired iPhone with the Soul permission
/// (work page › the device's Soul widget switch) gets it; otherwise the widget says what to do.
enum SoulCardSync {
    static func refresh(api: CompanionAPI?, usesDeviceToken: Bool) async {
        var state = SoulWidgetState.load()
        guard let api, usesDeviceToken else {
            state.problem = "Pair this iPhone with a code in Kel Engage's Settings to see Soul here."
            if state.save() { reload() }
            return
        }
        do {
            let data = try await api.send("api/soul-card", method: "GET")
            struct Answer: Decodable { let card: SoulCard? }
            state.card = try JSONDecoder().decode(Answer.self, from: data).card
            state.fetchedAt = .now
            state.problem = state.card == nil ? "Open Kel Engage in Claude once so Soul reaches this iPhone." : nil
        } catch CompanionAPI.APIError.rejected(403, _) {
            state.card = nil
            state.problem = "On the work page, tap Pair a watch and turn on Soul widget for this iPhone."
        } catch CompanionAPI.APIError.rejected(404, _) {
            state.problem = "The Companion doesn't have the Soul card yet."
        } catch {
            // Offline: keep the last card.
            return
        }
        if state.save() { reload() }
    }

    private static func reload() { WidgetCenter.shared.reloadTimelines(ofKind: SoulWidgetState.widgetKind) }
}
#endif

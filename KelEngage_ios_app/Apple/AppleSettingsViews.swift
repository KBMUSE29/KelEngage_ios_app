#if os(iOS)
import EventKit
import SwiftUI

/// Settings › Calendar & Reminders.
struct CalendarSettingsView: View {
    @Environment(AppleCalendarStore.self) private var calendar
    @Environment(UploadStore.self) private var uploadStore
    let sync: () async -> Void

    var body: some View {
        @Bindable var calendar = calendar
        Form {
            if !uploadStore.usesDeviceToken {
                Section {
                    Label("Pair this iPhone with a code first (Settings › Pair with a code). The calendar only works with the phone's own key.", systemImage: "link")
                }
            }
            Section {
                Toggle("Show in Kel Engage", isOn: Binding(get: { calendar.sharesCalendar }, set: setSharing))
                    .disabled(!uploadStore.usesDeviceToken && !calendar.sharesCalendar)
                if calendar.sharesCalendar {
                    ForEach(calendar.eventCalendars, id: \.calendarIdentifier) { item in
                        CalendarPickRow(item: item, isOn: isShared(item)) { toggle(item) }
                    }
                    LabeledContent("Last sent") {
                        if let date = calendar.lastShared { Text(date, format: .relative(presentation: .named)) } else { Text("Not yet") }
                    }
                }
                if let problem = calendar.calendarProblem { Text(problem).font(.footnote).foregroundStyle(.orange) }
            } header: {
                Text("Apple Calendar")
            } footer: {
                Text("Titles, times and places from the checked calendars, a week back to 75 days ahead, go to your Companion for Kel Engage's week. Leave a work calendar unchecked. Events you create in Kel Engage are added here.")
            }

            Section {
                Toggle("Reminders for due dates", isOn: Binding(get: { calendar.usesReminders }, set: setReminders))
                if calendar.usesReminders {
                    Picker("List", selection: $calendar.reminderListID) {
                        Text("Kel Engage (made for you)").tag(String?.none)
                        ForEach(calendar.reminderLists.filter { $0.title != AppleCalendarStore.listName }, id: \.calendarIdentifier) { list in
                            Text(list.title).tag(Optional(list.calendarIdentifier))
                        }
                    }
                }
                if let problem = calendar.reminderProblem { Text(problem).font(.footnote).foregroundStyle(.orange) }
            } header: {
                Text("Apple Reminders")
            } footer: {
                Text("Each to-do's due date and each Waiting follow-up gets a reminder at 9 AM that day. Completing a to-do's reminder checks it off in Kel Engage. Completing a follow-up doesn't: mark it received in Kel Engage.")
            }
        }
        .navigationTitle("Calendar & Reminders")
        .onChange(of: calendar.reminderListID) { Task { await sync() } }
    }

    private func isShared(_ item: EKCalendar) -> Bool {
        calendar.sharedCalendars.contains { $0.calendarIdentifier == item.calendarIdentifier }
    }

    private func toggle(_ item: EKCalendar) {
        var picked = Set(calendar.sharedCalendars.map(\.calendarIdentifier))
        if picked.remove(item.calendarIdentifier) == nil { picked.insert(item.calendarIdentifier) }
        // At least one stays checked; turning sharing off is the toggle's job.
        guard !picked.isEmpty else { return }
        calendar.calendarIDs = picked
        Task { await sync() }
    }

    private func setSharing(_ isOn: Bool) {
        Task {
            if isOn {
                calendar.sharesCalendar = await calendar.requestCalendarAccess()
                if calendar.sharesCalendar { await sync() }
            } else {
                _ = await calendar.stopSharing(with: uploadStore.companion)
            }
        }
    }

    private func setReminders(_ isOn: Bool) {
        guard isOn else { calendar.usesReminders = false; return }
        Task {
            calendar.usesReminders = await calendar.requestReminderAccess()
            if calendar.usesReminders { await sync() }
        }
    }
}

private struct CalendarPickRow: View {
    let item: EKCalendar
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Circle().fill(Color(cgColor: item.cgColor)).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(item.title)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Settings › Notifications.
struct NotificationSettingsView: View {
    @Environment(NotificationScheduler.self) private var notifications
    @Environment(AppleCalendarStore.self) private var calendar
    let sync: () async -> Void

    var body: some View {
        @Bindable var notifications = notifications
        Form {
            if notifications.isDenied {
                Section {
                    Text("Notifications are off for Kel Engage in the iPhone's Settings.")
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { Link("Open Settings", destination: url) }
                }
            }
            Section {
                Toggle("The week ahead", isOn: toggle(\.weekAhead))
                if notifications.settings.weekAhead { TimePicker(title: "Sundays at", minutes: $notifications.settings.weekAheadTime) }
            } footer: { Text("What's due Sunday to Saturday, with follow-ups.") }
            Section {
                Toggle("Due tomorrow", isOn: toggle(\.dueTomorrow))
                if notifications.settings.dueTomorrow { TimePicker(title: "The day before at", minutes: $notifications.settings.dueTomorrowTime) }
            }
            Section {
                Toggle("Birthdays and important dates", isOn: Binding(get: { notifications.settings.importantDates }, set: setImportantDates))
                if notifications.settings.importantDates {
                    TimePicker(title: "A week before at", minutes: $notifications.settings.importantDatesTime)
                    if AppleCalendarStore.hasCalendarAccess {
                        Picker("Also from calendar", selection: $notifications.settings.importantCalendarID) {
                            Text("One named Important Dates").tag(String?.none)
                            ForEach(calendar.eventCalendars, id: \.calendarIdentifier) { item in
                                Text(item.title).tag(Optional(item.calendarIdentifier))
                            }
                        }
                    }
                    if !NotificationScheduler.hasContacts { Text("Contacts access is off, so birthdays aren't included.").font(.footnote).foregroundStyle(.orange) }
                }
            } footer: {
                Text("Birthdays and anniversaries from Contacts, and all-day events in the calendar you pick (turn on Apple Calendar first). They never leave this iPhone.")
            }
            Section {
                LabeledContent("Scheduled", value: notifications.scheduled.formatted())
            } footer: {
                Text("Covers the next 30 days, from the lists Kel Engage last sent.")
            }
        }
        .navigationTitle("Notifications")
        .onChange(of: notifications.settings) { Task { await sync() } }
    }

    private func toggle(_ setting: WritableKeyPath<NoticeSettings, Bool>) -> Binding<Bool> {
        Binding(get: { notifications.settings[keyPath: setting] }, set: { isOn in
            guard isOn else { notifications.settings[keyPath: setting] = false; return }
            Task { if await notifications.requestAccess() { notifications.settings[keyPath: setting] = true } }
        })
    }

    private func setImportantDates(_ isOn: Bool) {
        guard isOn else { notifications.settings.importantDates = false; return }
        Task {
            guard await notifications.requestAccess() else { return }
            _ = await notifications.requestContacts()
            notifications.settings.importantDates = true
        }
    }
}

/// A time of day kept as minutes after midnight.
private struct TimePicker: View {
    let title: String
    @Binding var minutes: Int

    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0) }
        ), displayedComponents: .hourAndMinute)
    }
}
#endif

import NextMeetingCore
import SwiftUI

/// The settings, in their own window so the panel never grows to hold them.
struct SettingsView: View {
    @ObservedObject var agenda: Agenda

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("General") { general }
                if !agenda.calendars.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Calendars").font(Theme.Font.heading).foregroundStyle(Theme.text)
                            Spacer()
                            Text("Free events count as meetings").font(Theme.Font.detail).foregroundStyle(Theme.text2)
                        }
                        .padding(.horizontal, 4)
                        ForEach(accounts, id: \.self) { account in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(account.uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.text2)
                                    .padding(.horizontal, 4)
                                group {
                                    let calendars = agenda.calendars.filter { $0.account == account }
                                    ForEach(Array(calendars.enumerated()), id: \.element.id) { index, calendar in
                                        if index > 0 { separator }
                                        CalendarSettingsRow(
                                            calendar: calendar,
                                            shown: calendarBinding(calendar.id),
                                            freeEvents: freeEventsBinding(calendar.id)
                                        )
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                    }
                                }
                            }
                            .padding(.bottom, 6)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .toggleStyle(.checkbox)
        .font(Theme.Font.body)
        .foregroundStyle(Theme.text)
        .frame(width: 520)
        .frame(minHeight: 360)
        .background(Theme.surface)
    }

    private var general: some View {
        group {
            HStack {
                Text("Show the next meeting in the menu bar within")
                Spacer(minLength: 8)
                Picker("", selection: $agenda.lookahead) {
                    ForEach(Agenda.lookaheadChoices, id: \.self) { choice in
                        Text(LabelFormat.duration(choice)).tag(choice)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            separator
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Remind me to join 1 minute before", isOn: $agenda.remindersEnabled)
                if agenda.remindersEnabled && !agenda.remindersStayOnScreen {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Reminders leave the screen after a few seconds.")
                            .font(Theme.Font.detail)
                            .foregroundStyle(Theme.text2)
                        Button("Keep them on screen") { agenda.openNotificationSettings() }
                            .buttonStyle(ThemeButtonStyle(.secondary))
                    }
                    .padding(.leading, 20)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            separator
            Toggle("Compact menu bar label", isOn: $agenda.compactLabel)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            separator
            Toggle("Open at login", isOn: launchAtLoginBinding)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.Font.heading).foregroundStyle(Theme.text).padding(.horizontal, 4)
            content()
        }
    }

    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.surface).fill(Theme.group))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.surface).strokeBorder(Theme.line, lineWidth: Theme.hairline))
    }

    private var separator: some View {
        ThemeSeparator()
    }

    private var accounts: [String] {
        var seen = Set<String>()
        return agenda.calendars.map(\.account).filter { seen.insert($0).inserted }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(get: { agenda.launchAtLogin }, set: { agenda.setLaunchAtLogin($0) })
    }

    private func freeEventsBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { agenda.freeEventCalendarIDs.contains(id) },
            set: { agenda.setFreeEvents(id, included: $0) }
        )
    }

    private func calendarBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !agenda.excludedCalendarIDs.contains(id) },
            set: { agenda.setCalendar(id, included: $0) }
        )
    }
}

/// One calendar in Settings: show it, and count its free events.
struct CalendarSettingsRow: View {
    let calendar: CalendarInfo
    @Binding var shown: Bool
    @Binding var freeEvents: Bool

    var body: some View {
        HStack {
            Toggle(isOn: $shown) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(nsColor: calendar.color))
                        .frame(width: 8, height: 8)
                    Text(calendar.title).foregroundStyle(shown ? Theme.text : Theme.text2)
                }
            }
            Spacer(minLength: 8)
            Toggle("Free events", isOn: $freeEvents)
                .font(Theme.Font.detail)
                .foregroundStyle(Theme.text2)
                .disabled(!shown)
                .help(shown
                    ? "Count events marked Free, such as games on a team calendar, like meetings"
                    : "Show this calendar to count its free events")
                .accessibilityLabel("Include free events from \(calendar.title)")
        }
    }
}

/// The one Settings window. A menu bar app has no main window, so this
/// activates the app to bring it to the front.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func makeWindow(contentRect: NSRect) -> NSWindow {
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "Settings"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Theme.surface)
        return window
    }

    static func show(agenda: Agenda) {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = makeWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560))
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(agenda: agenda))
        window.contentMinSize = NSSize(width: 520, height: 360)
        window.contentMaxSize = NSSize(width: 520, height: 2000)
        window.setFrameAutosaveName("Settings")
        if !window.setFrameUsingName("Settings") { window.center() }
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

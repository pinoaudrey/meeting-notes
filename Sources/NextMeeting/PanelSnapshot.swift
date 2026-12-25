import AppKit
import NextMeetingCore
import SwiftUI

/// `MeetingNotes --render-panel <dir>` draws the panel and the Settings
/// window offscreen to PNGs, from a made-up day. It reads no calendar and
/// no real meeting, so it needs no permission.
@MainActor
enum PanelSnapshot {
    static func run(outputDirectory: String) {
        _ = NSApplication.shared
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ hour: Int, _ minute: Int) -> Date { day.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60)) }
        func event(_ id: String, _ title: String, _ start: Date, minutes: Int, link: String? = nil) -> CalendarEvent {
            CalendarEvent(
                eventIdentifier: id, title: title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                url: link.flatMap(URL.init(string:))
            )
        }
        func meeting(_ title: String, _ start: Date, _ status: MeetingStatus, event: String? = nil) -> MeetingSummary {
            MeetingSummary(
                folder: MeetingFolder(url: URL(fileURLWithPath: "/tmp/meeting-notes-snapshot/\(title)")),
                record: MeetingRecord(title: title, start: start, kind: .call, calendarEventID: event, status: status)
            )
        }

        let zoom = "https://example.zoom.us/j/123456"
        let meet = "https://meet.google.com/abc-defg-hij"
        let events = [
            event("standup", "Daily standup", at(9, 30), minutes: 15, link: zoom),
            event("product", "Product sync", at(10, 0), minutes: 60, link: meet),
            event("sam", "Sam / Alex sync", at(13, 30), minutes: 30, link: zoom),
            event("kickoff", "Website kickoff", at(15, 0), minutes: 60, link: meet),
            event("design", "Design review", at(16, 30), minutes: 30, link: zoom),
        ]
        let attendees = ["sam": ["Sam"], "kickoff": ["Sam", "Morgan", "Riley", "Casey"]]
        let earlier = [
            meeting("Daily standup", at(9, 30), .notesDone, event: "standup"),
            meeting("In-person conversation", at(10, 30), .ready),
            meeting("Product sync", at(10, 0), .needsPeople, event: "product"),
        ]
        let problem = Recorder.Notice(
            topic: .starting,
            message: "Meeting Notes can't record the call audio. Allow it under Screen & System Audio Recording, "
                + "then press Record again. Or record your mic only.",
            isProblem: true,
            actions: [.openSystemAudioSettings, .recordMicOnly(Recorder.Request(title: "", kind: .call, calendarEventID: nil, attendees: []))]
        )

        let morning = Agenda.snapshot(events: events, now: at(11, 47), attendees: attendees)
        let duringSync = Agenda.snapshot(events: events, now: at(13, 42), attendees: attendees)
        let idle = Recorder.snapshot(recording: false, transcribing: [], modelProgress: nil, notices: [], meetings: earlier)
        let recordingSync = Recorder.snapshot(
            recording: true, transcribing: [], modelProgress: nil, notices: [],
            meetings: earlier + [meeting("Sam / Alex sync", at(13, 31), .recording, event: "sam")],
            recordingTitle: "Sam / Alex sync"
        )
        let recordingNote = Recorder.snapshot(
            recording: true, transcribing: [], modelProgress: nil, notices: [],
            meetings: earlier + [meeting("Voice note", at(11, 40), .recording)],
            recordingTitle: "Voice note"
        )
        let troubled = Recorder.snapshot(recording: false, transcribing: [], modelProgress: 0.42, notices: [problem], meetings: earlier)
        let noAccess = Agenda.snapshot(events: [], now: at(11, 47), hasAccess: false)
        let duringRecordedSync = Agenda.snapshot(events: events, now: at(10, 20), attendees: attendees)
        let inPerson = event("coffee", "Coffee with Casey", at(12, 15), minutes: 30)
        let beforeInPerson = Agenda.snapshot(events: events + [inPerson], now: at(12, 0), attendees: attendees)

        let panels: [(String, Agenda, Recorder, Bool, NSAppearance.Name)] = [
            ("panel-today-light", morning, idle, false, .aqua),
            ("panel-today-dark", morning, idle, false, .darkAqua),
            ("panel-card-recorded-light", duringRecordedSync, idle, false, .aqua),
            ("panel-card-no-link-light", beforeInPerson, idle, false, .aqua),
            ("panel-recording-meeting-light", duringSync, recordingSync, false, .aqua),
            ("panel-recording-meeting-dark", duringSync, recordingSync, false, .darkAqua),
            ("panel-recording-no-meeting-light", morning, recordingNote, false, .aqua),
            ("panel-choose-kind-light", morning, idle, true, .aqua),
            ("panel-problem-light", morning, troubled, false, .aqua),
            ("panel-no-access-light", noAccess, Recorder.snapshot(recording: false, transcribing: [], modelProgress: nil, notices: []), false, .aqua),
        ]
        for (name, agenda, recorder, choosing, appearance) in panels {
            write(AgendaView(agenda: agenda, recorder: recorder, choosingKind: choosing), name: name, appearance: appearance, outputDirectory: outputDirectory)
        }

        let calendars = [
            CalendarInfo(id: "alex", title: "Alex", account: "Work · Google", color: .systemBlue),
            CalendarInfo(id: "releases", title: "Releases", account: "Work · Google", color: .systemPurple),
            CalendarInfo(id: "holidays", title: "Holidays in United States", account: "Work · Google", color: .systemGreen),
            CalendarInfo(id: "home", title: "Home", account: "iCloud", color: .systemTeal),
            CalendarInfo(id: "team", title: "Soccer team", account: "iCloud", color: .systemRed),
        ]
        let settingsAgenda = Agenda.snapshot(events: [], now: at(11, 47), calendars: calendars)
        for (name, appearance) in [("settings-light", NSAppearance.Name.aqua), ("settings-dark", .darkAqua)] {
            // The settings scroll, so they have no height of their own.
            write(SettingsView(agenda: settingsAgenda), name: name, appearance: appearance, outputDirectory: outputDirectory,
                  size: NSSize(width: 520, height: 560))
        }
    }

    private static func write<Content: View>(
        _ view: Content, name: String, appearance: NSAppearance.Name, outputDirectory: String, size: NSSize? = nil
    ) {
        let host = NSHostingView(rootView: view)
        host.frame.size = size ?? host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(name).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("Wrote \(url.path)")
    }
}

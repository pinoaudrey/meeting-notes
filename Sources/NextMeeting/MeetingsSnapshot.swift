import AppKit
import NextMeetingCore
import SwiftUI

/// `MeetingNotes --render-meetings <dir>` draws the meetings window offscreen
/// from made-up meetings in a temporary folder. It reads no real meeting.
@MainActor
enum MeetingsSnapshot {
    static func run(outputDirectory: String) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-notes-window-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try seed(root)
        } catch {
            print("Couldn't write the sample meetings: \(error.localizedDescription). Check that \(root.deletingLastPathComponent().path) is writable.")
            return
        }
        let recorder = Recorder(root: root, resume: false)
        recorder.refreshMeetings()
        func id(_ title: String) -> URL? { recorder.allMeetings.first { $0.title == title }?.id }
        for (name, appearance, tab, meeting) in [
            ("meetings-notes-light", NSAppearance.Name.aqua, MeetingsModel.Tab.notes, id("Website kickoff")),
            ("meetings-notes-dark", .darkAqua, .notes, id("Website kickoff")),
            ("meetings-transcript-light", .aqua, .transcript, id("Website kickoff")),
            ("meetings-shared-mic-light", .aqua, .transcript, id("In-person conversation")),
            ("meetings-draft-notes-light", .aqua, .notes, id("In-person conversation")),
            ("meetings-unnamed-voices-light", .aqua, .notes, id("Product sync")),
            ("meetings-failed-light", .aqua, .transcript, id("Vendor call")),
        ] {
            let model = MeetingsModel(recorder: recorder)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            if let meeting { model.open(meeting, tab: tab) } else { model.tab = tab }
            if name == "meetings-transcript-light" { model.focusedTurn = 2 }
            let host = NSHostingView(rootView: MeetingsView(model: model))
            host.frame.size = NSSize(width: 900, height: 600)
            let window = MeetingsWindow.makeWindow(contentRect: host.frame)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let frameView = host.superview ?? host
            guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { continue }
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("Wrote \(url.path)")
        }
    }

    private static func seed(_ root: URL) throws {
        let today = Calendar.current.startOfDay(for: Date())
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int) -> Date {
            today.addingTimeInterval(TimeInterval(dayOffset * 86_400 + hour * 3600 + minute * 60))
        }
        try PeopleStore(root: root).update(meName: "Alex") { people in
            people.append(Person(id: "sam", name: "Sam"))
            people.append(Person(id: "morgan", name: "Morgan"))
        }

        let kickoff = try MeetingFolder.create(root: root, start: at(0, 13, 0), title: "Website kickoff")
        try kickoff.writeRecord(MeetingRecord(
            title: "Website kickoff", start: at(0, 13, 0), end: at(0, 13, 48), kind: .call,
            attendees: [Attendee(name: "Sam", email: nil), Attendee(name: "Morgan", email: nil), Attendee(name: "Riley", email: nil)],
            present: ["me", "sam", "morgan"], speakers: ["S1": "sam", "S2": "morgan"], status: .notesDone
        ))
        try kickoff.writeTranscript([
            TranscriptSegment(start: 2, end: 6, track: .mic, speaker: "me", text: "Thanks for joining. Let's start with the launch date."),
            TranscriptSegment(start: 751, end: 756, track: .system, speaker: "S1", text: "February third works, but the copy has to be done first."),
            TranscriptSegment(start: 760, end: 766, track: .system, speaker: "S2", text: "I'll send you the final copy this week."),
            TranscriptSegment(start: 772, end: 775, track: .mic, speaker: "me", text: "Great, then February third it is."),
        ])
        try Data("""
        # Website kickoff

        ## Summary

        The new website launches on February third. The open risk is the copy, which has to be done first.

        ## Decisions

        - The new website launches on February third [12:52]

        ## Action items

        - Morgan, send the final copy, due this week [12:40]

        ## Open questions

        None.
        """.utf8).write(to: kickoff.notesURL)

        let talkStart = at(0, 10, 30)
        let talk = try MeetingFolder.create(root: root, start: talkStart, title: "In-person conversation")
        try talk.writeRecord(MeetingRecord(
            title: "In-person conversation", start: talkStart, end: at(0, 10, 52), kind: .inPerson, status: .ready
        ))
        try talk.writeTranscript([
            TranscriptSegment(start: 3, end: 7, track: .mic, speaker: "S1", text: "Can we move the design review to Thursday?"),
            TranscriptSegment(start: 8, end: 11, track: .mic, speaker: "S1", text: "Thursday works if Morgan can join."),
            TranscriptSegment(start: 14, end: 18, track: .mic, speaker: "S2", text: "I'll ask and send the invite today."),
        ])
        try talk.writeSpeakerEmbeddings([:])

        for (offset, title, status) in [
            (-1, "Daily standup", MeetingStatus.notesDone),
            (-1, "Product sync", .needsPeople),
            (-3, "Vendor call", .failed),
        ] {
            let start = at(offset, 10 + abs(offset), 30)
            let folder = try MeetingFolder.create(root: root, start: start, title: title)
            try folder.writeRecord(MeetingRecord(title: title, start: start, kind: .call, status: status))
        }
    }
}

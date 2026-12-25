import AppKit
import SwiftUI

@main
enum Entry {
    static func main() {
        // Owner-only files: meeting audio and transcripts can hold private conversations.
        umask(0o077)
        if CommandLine.arguments.contains("--sample") {
            SampleCLI.run()
            return
        }
        if let status = MeetingCLI.run(arguments: CommandLine.arguments) {
            exit(status)
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--render-review"),
           CommandLine.arguments.indices.contains(flag + 2) {
            let arguments = CommandLine.arguments
            MainActor.assumeIsolated { RecorderSnapshot.renderReview(folder: arguments[flag + 1], outputDirectory: arguments[flag + 2]) }
            return
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--render-meetings"),
           CommandLine.arguments.indices.contains(flag + 1) {
            let output = CommandLine.arguments[flag + 1]
            MainActor.assumeIsolated { MeetingsSnapshot.run(outputDirectory: output) }
            return
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--render-panel"),
           CommandLine.arguments.indices.contains(flag + 1) {
            MainActor.assumeIsolated { PanelSnapshot.run(outputDirectory: CommandLine.arguments[flag + 1]) }
            return
        }
        DispatchQueue.main.async {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        NextMeetingApp.main()
    }
}

struct NextMeetingApp: App {
    @StateObject private var agenda: Agenda
    @StateObject private var recorder: Recorder

    init() {
        let agenda = Agenda()
        let recorder = Recorder(labelModel: agenda.labelModel, reminders: agenda.reminders)
        agenda.reminders.onJoin = { [weak agenda, weak recorder] eventID, link, record in
            guard let agenda, let recorder else {
                NSWorkspace.shared.open(link)
                return
            }
            agenda.joinFromReminder(eventID: eventID, link: link, record: record, recorder: recorder)
        }
        agenda.reminders.onOpenJoinProblem = { [weak recorder] in
            guard let recorder else { return }
            MeetingsWindow.show(recorder: recorder)
        }
        _agenda = StateObject(wrappedValue: agenda)
        _recorder = StateObject(wrappedValue: recorder)
    }

    var body: some Scene {
        MenuBarExtra {
            AgendaView(agenda: agenda, recorder: recorder)
        } label: {
            MenuBarLabelView(model: agenda.labelModel)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabelView: View {
    @ObservedObject var model: LabelModel

    var body: some View {
        // Drawn image, not `Text` (whose color this scene strips) and not a
        // `Label` (which renders icon-only in a MenuBarExtra).
        Image(nsImage: model.recordingImage ?? model.image)
    }
}

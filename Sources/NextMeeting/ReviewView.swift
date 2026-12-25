import AppKit
import NextMeetingCore
import SwiftUI

/// "Who was in it?": the people who were there, then a name for each voice.
struct ReviewView: View {
    @ObservedObject var model: ReviewModel
    let onDone: (_ saved: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ThemeSeparator()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    presentSection
                    if !model.speakers.isEmpty { speakersSection }
                }
                .padding(16)
            }
            ThemeSeparator()
            footer
        }
        .foregroundStyle(Theme.text)
        .background(Theme.surface)
        .frame(width: 460)
        .frame(minHeight: 360, maxHeight: 640)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Who was in \(model.title)?")
                .font(Theme.Font.cardTitle)
                .lineLimit(2)
            Text(model.date.formatted(date: .abbreviated, time: .shortened))
                .font(Theme.Font.detail)
                .foregroundStyle(Theme.text2)
        }
        .padding(16)
    }

    // MARK: Present

    private var presentSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("There")
            Toggle(model.meName, isOn: .constant(true))
                .disabled(true)
            ForEach(model.listed) { person in
                Toggle(person.name, isOn: Binding(
                    get: { model.present.contains(person.id) },
                    set: { _ in model.togglePresent(person.id) }
                ))
            }
            HStack(spacing: 6) {
                TextField("Add someone", text: $model.newPersonName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.addPerson() }
                Button("Add") { model.addPerson() }
                    .buttonStyle(ThemeButtonStyle(.secondary))
                    .disabled(model.newPersonName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 2)
        }
        .toggleStyle(.checkbox)
    }

    // MARK: Speakers

    private var speakersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Voices")
            ForEach(Array(model.speakers.enumerated()), id: \.element) { index, speaker in
                SpeakerRow(model: model, speaker: speaker, color: SpeakerPalette.color(index))
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Names stay on this Mac and help suggest voices next time.")
                    .font(Theme.Font.detail)
                    .foregroundStyle(Theme.text2)
                Spacer()
                Button("Later") { onDone(false) }
                    .buttonStyle(ThemeButtonStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if model.save() { onDone(true) }
                }
                .buttonStyle(ThemeButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .background(Theme.group)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(Theme.Font.heading)
    }
}

private struct SpeakerRow: View {
    @ObservedObject var model: ReviewModel
    let speaker: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(TranscriptMarkdown.displayName(speaker, names: [:]))
                    .font(Theme.Font.heading)
                    .foregroundStyle(color)
                Button {
                    model.playing == speaker ? model.stop() : model.play(speaker)
                } label: {
                    Image(systemName: model.playing == speaker ? "stop.fill" : "play.fill")
                }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel(model.playing == speaker ? "Stop" : "Play 5 seconds")
                .help(model.playing == speaker ? "Stop" : "Play 5 seconds")
                Spacer()
                Picker("", selection: assignment) {
                    Text("Not sure").tag(String?.none)
                    Divider()
                    Text(model.meName).tag(String?.some(Person.meID))
                    ForEach(model.pickable) { person in
                        Text(person.name).tag(String?.some(person.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            ForEach(model.samples(of: speaker), id: \.start) { line in
                Text("“\(line.text)”")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(2)
                    .padding(.leading, 17)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.surface).fill(Theme.group))
    }

    private var assignment: Binding<String?> {
        Binding(
            get: { model.assignments[speaker] ?? nil },
            set: { model.assignments[speaker] = $0 }
        )
    }
}

/// Opens the review sheet in its own window. A menu bar app has no main
/// window, so this activates the app to bring the sheet to the front.
@MainActor
enum ReviewWindow {
    /// Why a sheet didn't open, so the notice can offer the fix for that cause.
    enum OpenProblem {
        case notAMeeting
        case peopleFile(URL, String)
        case meetingFiles(String)
    }

    private static var windows: [URL: NSWindow] = [:]
    private static var closeObservers: [URL: NSObjectProtocol] = [:]

    /// `onDone` runs with true after a save. Returns an error message when
    /// the meeting can't be read.
    /// `folderURL` must be a meeting folder directly inside `root`.
    @discardableResult
    static func open(_ folderURL: URL, root: URL, onDone: @escaping (Bool) -> Void) -> OpenProblem? {
        guard folderURL.standardizedFileURL.deletingLastPathComponent().path == root.standardizedFileURL.path else {
            return .notAMeeting
        }
        if let window = windows[folderURL] {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return nil
        }
        let store = PeopleStore(root: root)
        do {
            _ = try store.load()
        } catch {
            return .peopleFile(store.url, error.localizedDescription)
        }
        let review: MeetingReview
        do {
            review = try MeetingReview(folder: MeetingFolder(url: folderURL), store: store)
        } catch {
            return .meetingFiles(error.localizedDescription)
        }
        let model = ReviewModel(review: review)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "Who was there"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ReviewView(model: model) { saved in
            windows[folderURL]?.close()
            onDone(saved)
        })
        window.center()
        windows[folderURL] = window
        closeObservers[folderURL] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            Task { @MainActor in
                model.stop()
                windows[folderURL] = nil
                closeObservers.removeValue(forKey: folderURL).map(NotificationCenter.default.removeObserver)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return nil
    }
}

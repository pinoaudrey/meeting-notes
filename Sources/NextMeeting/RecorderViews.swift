import NextMeetingCore
import SwiftUI

/// The top card while recording: the time, the title, Pause and Stop.
struct RecordingCard: View {
    @ObservedObject var recorder: Recorder

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(recorder.isPaused ? Theme.text2 : Theme.danger)
                        .frame(width: 7, height: 7)
                    Text("\(recorder.isPaused ? "Paused" : "Recording") · \(elapsed)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(recorder.isPaused ? Theme.text2 : Theme.dangerText)
                }
                Text(title)
                    .font(Theme.Font.cardTitle)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    recorder.togglePause()
                } label: {
                    Label(recorder.isPaused ? "Resume" : "Pause", systemImage: recorder.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(ThemeButtonStyle(.secondary, fillsWidth: true))
                Button {
                    recorder.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(ThemeButtonStyle(.destructive, fillsWidth: true))
            }
        }
        .themeCard(Theme.dangerTint)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording \(title), \(elapsed)")
    }

    private var elapsed: String {
        TranscriptMarkdown.timestamp(TimeInterval(recorder.elapsedSeconds))
    }

    private var title: String {
        if case .recording(let title, _) = recorder.phase { return title }
        return ""
    }
}

/// The first-run model download. Each meeting's own progress shows as its
/// status word in the Today list.
struct ModelDownloadCard: View {
    @ObservedObject var recorder: Recorder

    var body: some View {
        if let progress = recorder.modelProgress {
            VStack(alignment: .leading, spacing: 6) {
                Text("Getting the speech model ready (first run only)")
                    .font(Theme.Font.detail)
                    .foregroundStyle(Theme.text2)
                ProgressView(value: progress).tint(Theme.accent)
            }
            .themeCard(Theme.group)
        }
    }
}

/// Each notice names the problem and offers its fix as buttons.
struct NoticeList: View {
    @ObservedObject var recorder: Recorder
    var problemsOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(recorder.notices.filter { !problemsOnly || $0.isProblem }) { notice in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: notice.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(notice.isProblem ? Theme.warning : Theme.success)
                        Text(notice.message)
                            .font(Theme.Font.body)
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button {
                            recorder.dismiss(notice)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(IconButtonStyle())
                        .help("Dismiss")
                        .accessibilityLabel("Dismiss")
                    }
                    if !notice.actions.isEmpty {
                        // Side by side when the labels fit, else one per line.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { actionButtons(notice, fillsWidth: false) }
                            VStack(spacing: 6) { actionButtons(notice, fillsWidth: true) }
                        }
                    }
                }
                .themeCard(Theme.group)
            }
        }
    }

    private func actionButtons(_ notice: Recorder.Notice, fillsWidth: Bool) -> some View {
        ForEach(Array(notice.actions.enumerated()), id: \.offset) { _, action in
            Button(title(for: action)) { recorder.perform(action, from: notice) }
                .buttonStyle(ThemeButtonStyle(.secondary, fillsWidth: fillsWidth))
        }
    }

    private func title(for action: Recorder.Notice.Action) -> String {
        switch action {
        case .openMicrophoneSettings: "Open Microphone Settings"
        case .openSystemAudioSettings: "Open Settings"
        case .recordMicOnly: "Record mic only"
        case .retry: "Retry"
        case .tryAgain: "Try again"
        case .review: "Mark who was there"
        case .openTranscript: "Open transcript"
        case .showInFinder: "Show in Finder"
        case .writeNotes: "Try again"
        case .openNotes: "Open notes"
        }
    }
}

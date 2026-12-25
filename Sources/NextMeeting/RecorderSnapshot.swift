import AppKit
import NextMeetingCore
import SwiftUI

/// `--render-review` draws the review sheet offscreen.
@MainActor
enum RecorderSnapshot {
    /// `--render-review <meeting folder> <dir>` draws the review sheet for a
    /// meeting offscreen, in light and dark. It reads no calendar.
    static func renderReview(folder: String, outputDirectory: String) {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: folder).standardizedFileURL
        // The PNGs show transcript lines and names, so real meetings stay out.
        // The volume ignores letter case and a symlink can point inside, so
        // compare resolved, case-folded paths.
        let resolved = url.resolvingSymlinksInPath().path.lowercased()
        let realRoot = MeetingFolder.defaultRoot.resolvingSymlinksInPath().path.lowercased() + "/"
        guard !resolved.hasPrefix(realRoot) else {
            print("--render-review takes a synthetic meeting only, not one in \(MeetingFolder.defaultRoot.path). "
                + "Copy a test meeting elsewhere, or make one with say and --transcribe.")
            return
        }
        guard let review = try? MeetingReview(folder: MeetingFolder(url: url), store: PeopleStore(root: url.deletingLastPathComponent())) else {
            print("Can't read the meeting at \(folder). Pass a meeting folder that holds meeting.json and transcript.json.")
            return
        }
        for (name, appearance) in [("review-light", NSAppearance.Name.aqua), ("review-dark", .darkAqua)] {
            let model = ReviewModel(review: review)
            if let first = review.speakers.first { model.assignments[first] = model.pickable.first?.id }
            let host = NSHostingView(rootView: ReviewView(model: model) { _ in }.background(Color(nsColor: .windowBackgroundColor)))
            host.frame.size = NSSize(width: 460, height: max(360, min(640, host.fittingSize.height)))
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let out = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
            print("Wrote \(out.path)")
        }
    }
}

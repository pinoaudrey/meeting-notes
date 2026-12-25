import AppKit
import NextMeetingCore

/// Draws the menu bar label into an image so it can carry a color.
///
/// SwiftUI strips `foregroundStyle` from a `MenuBarExtra` label and tints
/// the rendered text as a template mask, so an image is the one path that
/// keeps a color. Calm labels stay templates so macOS keeps tinting them for
/// light/dark and inverting them while the panel is open. A colored label
/// opts out of that, so its title draws in `labelColor`, which the drawing
/// handler resolves against the menu bar's appearance at draw time.
enum MenuBarLabel {
    static func image(title: String?, time: String?, urgency: LabelUrgency) -> NSImage {
        guard let title else { return idleIcon() }
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
            weight: .regular
        )
        let timeColor = color(for: urgency)
        let string = NSMutableAttributedString(
            string: title,
            attributes: [.font: font, .foregroundColor: timeColor == nil ? NSColor.black : NSColor.labelColor]
        )
        if let timeColor, let time {
            let timeRange = (title as NSString).range(of: time, options: [.backwards, .anchored])
            string.addAttribute(.foregroundColor, value: timeColor, range: timeRange)
        }
        let size = string.size()
        let image = NSImage(
            size: NSSize(width: ceil(size.width), height: ceil(size.height)),
            flipped: false
        ) { rect in
            string.draw(in: rect)
            return true
        }
        image.isTemplate = timeColor == nil
        return image
    }

    /// A red dot and the elapsed time. Paused shows a pause symbol in gray.
    static func recordingImage(time: String, paused: Bool) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
            weight: .regular
        )
        let mark = paused ? "❚❚ " : "● "
        let string = NSMutableAttributedString(
            string: mark + time,
            attributes: [.font: font, .foregroundColor: NSColor.labelColor]
        )
        string.addAttribute(
            .foregroundColor,
            value: paused ? NSColor.secondaryLabelColor : NSColor.systemRed,
            range: NSRange(location: 0, length: (mark as NSString).length)
        )
        let size = string.size()
        let image = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { rect in
            string.draw(in: rect)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = paused ? "Recording paused, \(time)" : "Recording, \(time)"
        return image
    }

    private static func color(for urgency: LabelUrgency) -> NSColor? {
        switch urgency {
        case .calm: nil
        case .withinHour: .systemYellow
        case .withinHalfHour: .systemOrange
        case .withinTenMinutes: .systemRed
        }
    }

    private static func idleIcon() -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        let image = NSImage(systemSymbolName: "calendar", accessibilityDescription: "No upcoming meeting")?
            .withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        return image
    }
}

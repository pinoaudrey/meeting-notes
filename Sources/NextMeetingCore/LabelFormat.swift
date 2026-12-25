import Foundation

public enum LabelFormat {
    public static let defaultMaxTitleLength = 20

    /// Whole minutes rounded UP (61s -> 2m). Under 60 minutes: "12m". Otherwise "1h 5m", or "2h" when the minute part is 0. Values <= 0 seconds -> "0m".
    public static func duration(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "0m" }
        let minutes = Int(ceil(seconds / 60))
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        if hours == 0 { return "\(minutes)m" }
        if remainingMinutes == 0 { return "\(hours)h" }
        return "\(hours)h \(remainingMinutes)m"
    }

    /// Trims whitespace/newlines. Empty -> "Untitled". Longer than maxLength characters -> first (maxLength - 1) characters, trailing whitespace trimmed, plus "…" (single ellipsis char).
    public static func shortTitle(_ title: String, maxLength: Int = defaultMaxTitleLength) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Untitled" }
        guard trimmed.count > maxLength else { return trimmed }
        guard maxLength > 0 else { return "" }
        let prefix = String(trimmed.prefix(maxLength - 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + "…"
    }

    /// upcoming, full:     "<shortTitle> · <duration(start - now)>"        e.g. "Standup · 12m"
    /// inProgress, full:   "<shortTitle> · <duration(end - now)> left"     e.g. "Standup · 18m left"
    /// compact drops the title: "12m" / "18m left". The separator is " · " (U+00B7 with spaces).
    public static func title(
        for focus: Focus,
        now: Date,
        compact: Bool,
        maxTitleLength: Int = defaultMaxTitleLength
    ) -> String {
        let time = timeText(for: focus, now: now)
        return compact ? time : "\(shortTitle(focus.event.title, maxLength: maxTitleLength)) · \(time)"
    }

    /// The time part that ends every label: "12m" or "18m left".
    public static func timeText(for focus: Focus, now: Date) -> String {
        switch focus {
        case .upcoming(let event):
            duration(event.start.timeIntervalSince(now))
        case .inProgress(let event):
            "\(duration(event.end.timeIntervalSince(now))) left"
        }
    }
}

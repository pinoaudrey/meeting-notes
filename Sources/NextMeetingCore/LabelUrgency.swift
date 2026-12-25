import Foundation

/// How close the next start is, which sets the color of the label's time.
/// Only an upcoming event has an urgency; an event in progress stays calm.
public enum LabelUrgency: Equatable, Sendable {
    case calm
    case withinHour
    case withinHalfHour
    case withinTenMinutes

    public static func of(_ focus: Focus?, now: Date) -> LabelUrgency {
        guard case .upcoming(let event) = focus else { return .calm }
        let untilStart = event.start.timeIntervalSince(now)
        if untilStart <= 10 * 60 { return .withinTenMinutes }
        if untilStart <= 30 * 60 { return .withinHalfHour }
        if untilStart <= 60 * 60 { return .withinHour }
        return .calm
    }
}

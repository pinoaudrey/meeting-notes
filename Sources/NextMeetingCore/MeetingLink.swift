import Foundation

public enum MeetingLink {
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// The first video-meeting URL in the event's URL field, then its
    /// location, then its notes. Google writes Meet links into the notes.
    /// Hosts match exactly or by subdomain, so lookalikes such as
    /// "notzoom.us" or "zoom.us.evil.com" do not count.
    public static func find(in event: CalendarEvent) -> URL? {
        if let url = event.url, isMeetingURL(url) { return url }
        guard let detector = linkDetector else { return nil }
        for text in [event.location, event.notes].compactMap({ $0 }) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url, isMeetingURL(url) { return url }
            }
        }
        return nil
    }

    /// The service's name for a meeting URL, as the panel shows it.
    public static func serviceName(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        if host == "meet.google.com" { return "Google Meet" }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") { return "Zoom" }
        if host == "teams.microsoft.com" || host == "teams.live.com" { return "Teams" }
        if host.hasSuffix(".webex.com") { return "Webex" }
        return "Video call"
    }

    /// Google Meet, Zoom, Microsoft Teams, or Webex.
    public static func isMeetingURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else { return false }
        let path = url.path
        if host == "meet.google.com" { return !path.isEmpty && path != "/" }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") {
            return ["/j/", "/my/", "/w/"].contains { path.hasPrefix($0) }
        }
        if host == "teams.microsoft.com" { return path.hasPrefix("/l/meetup-join/") }
        if host == "teams.live.com" { return path.hasPrefix("/meet/") }
        return host.hasSuffix(".webex.com")
    }
}

import Foundation

/// Code shared by the app, the widget extension and the notification extension.
enum Shared {
    /// `group.<bundle id>` — written into each target's Info.plist by project.yml.
    static var appGroupID: String {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""
    }

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// Small copy of the partner's profile picture for widgets.
    static var partnerAvatarURL: URL? {
        containerURL?.appendingPathComponent("partner-avatar.jpg")
    }

    static let widgetKinds = ["OnlyUsCountdown", "OnlyUsLatest"]
}

/// Everything the widgets need, written by the app whenever data changes.
struct WidgetSnapshot: Codable, Equatable {
    var paired = false
    var myName = ""
    var partnerName = ""
    var meetDate: Date?
    var meetTitle = ""
    /// Latest thing the partner sent, e.g. "sent you a kiss".
    var lastText: String?
    var lastSymbol: String?
    var lastDate: Date?
    /// Today's note from the partner, if they wrote one.
    var note: String?
    var noteDay: String?

    static let key = "widget.snapshot.v1"

    static func load() -> WidgetSnapshot {
        guard let data = Shared.defaults.data(forKey: key),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return WidgetSnapshot()
        }
        return snap
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            Shared.defaults.set(data, forKey: WidgetSnapshot.key)
        }
    }

    /// Whole days from today until the meet date (0 = today, nil = not set / passed).
    func daysUntilMeet(from now: Date = Date()) -> Int? {
        guard let meetDate else { return nil }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: meetDate)).day ?? 0
        return days >= 0 ? days : nil
    }
}

enum DayKey {
    /// "2026-12-28" in the device's own calendar day.
    static func string(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}

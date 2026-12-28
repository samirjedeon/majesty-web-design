import Foundation
import FirebaseFirestore

// MARK: - Love buttons

enum LoveKind: String, CaseIterable, Identifiable {
    case thinking, miss, kiss, hug, beauty, morning, night, attention

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thinking: return "Thinking of You"
        case .miss: return "I Miss You"
        case .kiss: return "Send a Kiss"
        case .hug: return "Send a Hug"
        case .beauty: return "Wake Up, Sleeping Beauty"
        case .morning: return "Good Morning"
        case .night: return "Goodnight"
        case .attention: return "I Want Your Attention"
        }
    }

    var symbol: String {
        switch self {
        case .thinking: return "sparkles"
        case .miss: return "heart.fill"
        case .kiss: return "mouth.fill"
        case .hug: return "figure.2.arms.open"
        case .beauty: return "bell.fill"
        case .morning: return "sun.max.fill"
        case .night: return "moon.stars.fill"
        case .attention: return "hand.wave.fill"
        }
    }

    /// Bundled sound, also used as the push notification sound.
    var sound: String { "love-\(rawValue).wav" }

    /// How it reads in history and on the receiving screen: "<name> …".
    func received(from name: String) -> String {
        switch self {
        case .thinking: return "\(name) is thinking of you"
        case .miss: return "\(name) misses you"
        case .kiss: return "\(name) sent you a kiss"
        case .hug: return "\(name) sent you a hug"
        case .beauty: return "Wake up, sleeping beauty"
        case .morning: return "Good morning from \(name)"
        case .night: return "Goodnight from \(name)"
        case .attention: return "\(name) wants your attention"
        }
    }

    var sentText: String {
        switch self {
        case .thinking: return "You let them know you're thinking of them"
        case .miss: return "You said you miss them"
        case .kiss: return "You sent a kiss"
        case .hug: return "You sent a hug"
        case .beauty: return "You woke your sleeping beauty"
        case .morning: return "You said good morning"
        case .night: return "You said goodnight"
        case .attention: return "You asked for attention"
        }
    }
}

// MARK: - Firestore decoding helpers

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String { self[k] as? String ?? "" }
    func optStr(_ k: String) -> String? { (self[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    func bool(_ k: String, _ fallback: Bool) -> Bool { self[k] as? Bool ?? fallback }
    func int(_ k: String) -> Int { (self[k] as? NSNumber)?.intValue ?? 0 }
    func double(_ k: String) -> Double { (self[k] as? NSNumber)?.doubleValue ?? 0 }
    func date(_ k: String) -> Date? { (self[k] as? Timestamp)?.dateValue() }
}

// MARK: - Documents

struct Couple: Equatable {
    var id: String
    var members: [String]
    var createdBy: String
    var inviteCode: String
    var pendingUid: String?
    var pendingName: String?
    var meetDate: Date?
    var meetTitle: String
    var createdAt: Date?
    var connectedAt: Date?

    init(id: String, data d: [String: Any]) {
        self.id = id
        members = d["members"] as? [String] ?? []
        createdBy = d.str("createdBy")
        inviteCode = d.str("inviteCode")
        pendingUid = d.optStr("pendingUid")
        pendingName = d.optStr("pendingName")
        meetDate = d.date("meetDate")
        meetTitle = d.str("meetTitle")
        createdAt = d.date("createdAt")
        connectedAt = d.date("connectedAt")
    }
}

struct Member: Equatable {
    var uid: String
    var name: String
    var photoVersion: Int
    var mutedUntil: Date?
    var allowWake: Bool
    var quietLove: Bool
    var allowHeartbeat: Bool

    init(uid: String, data d: [String: Any]) {
        self.uid = uid
        name = d.str("name")
        photoVersion = d.int("photoVersion")
        mutedUntil = d.date("mutedUntil")
        allowWake = d.bool("allowWake", true)
        quietLove = d.bool("quietLove", false)
        allowHeartbeat = d.bool("allowHeartbeat", true)
    }

    var isPaused: Bool { (mutedUntil ?? .distantPast) > Date() }

    var firestoreData: [String: Any] {
        [
            "name": name,
            "photoVersion": photoVersion,
            "mutedUntil": mutedUntil.map { Timestamp(date: $0) } ?? NSNull(),
            "allowWake": allowWake,
            "quietLove": quietLove,
            "allowHeartbeat": allowHeartbeat,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
    }
}

/// Delivery state shared by love events and alarms.
enum DeliveryStatus: String {
    case sent            // saved to the server
    case pushed          // handed to Apple's push service
    case delivered       // the other iPhone confirmed it arrived
    case seen            // opened in the app (events)
    case scheduled       // armed with AlarmKit on the other iPhone (alarms)
    case ringing         // currently ringing (alarms)
    case acknowledged    // "I'm Awake" tapped (alarms)
    case cancelled
    case declined        // blocked by the receiver's own settings (alarms)
    case held            // receiver has paused interactions (events)
    case failed
    case noDevice = "no_device"
    case pushFailed = "push_failed"

    var label: String {
        switch self {
        case .sent: return "Sent"
        case .pushed: return "Sent"
        case .delivered: return "Delivered"
        case .seen: return "Seen"
        case .scheduled: return "Scheduled"
        case .ringing: return "Ringing"
        case .acknowledged: return "Awake"
        case .cancelled: return "Cancelled"
        case .declined: return "Not allowed"
        case .held: return "Paused"
        case .failed: return "Couldn't arm"
        case .noDevice: return "No device"
        case .pushFailed: return "Not delivered"
        }
    }
}

struct LoveEvent: Identifiable, Equatable {
    var id: String
    var type: String        // love | heartbeat | sync | voice | photo | note
    var kind: LoveKind?
    var from: String
    var to: String
    var status: DeliveryStatus
    var text: String?
    var createdAt: Date

    init(id: String, data d: [String: Any]) {
        self.id = id
        type = d.str("type")
        kind = LoveKind(rawValue: d.str("kind"))
        from = d.str("from")
        to = d.str("to")
        status = DeliveryStatus(rawValue: d.str("status")) ?? .sent
        text = d.optStr("text")
        createdAt = d.date("createdAt") ?? Date()
    }
}

struct WakeAlarm: Identifiable, Equatable {
    var id: String          // a UUID string — also the AlarmKit alarm id
    var from: String
    var to: String
    var fireAt: Date
    var instant: Bool
    var label: String
    var sound: String       // bundled file name, or "voice"
    var voicePath: String?
    var status: DeliveryStatus
    var failReason: String?
    var createdAt: Date
    var ackAt: Date?

    init(id: String, data d: [String: Any]) {
        self.id = id
        from = d.str("from")
        to = d.str("to")
        fireAt = d.date("fireAt") ?? Date()
        instant = d.bool("instant", false)
        label = d.str("label")
        sound = d.optStr("sound") ?? AlarmSound.sunrise.rawValue
        voicePath = d.optStr("voicePath")
        status = DeliveryStatus(rawValue: d.str("status")) ?? .sent
        failReason = d.optStr("failReason")
        createdAt = d.date("createdAt") ?? Date()
        ackAt = d.date("ackAt")
    }

    /// Still waiting to be armed on the receiver's phone.
    var needsArming: Bool {
        [.sent, .pushed, .delivered, .noDevice, .pushFailed].contains(status)
    }

    var isOpen: Bool {
        ![.acknowledged, .cancelled, .declined, .failed].contains(status)
    }

    /// The time passed and the receiver's phone never confirmed arming it.
    var wasMissed: Bool {
        needsArming && fireAt.addingTimeInterval(120) < Date()
    }
}

enum AlarmSound: String, CaseIterable, Identifiable {
    case sunrise = "alarm-sunrise.wav"
    case chimes = "alarm-chimes.wav"
    case pulse = "alarm-pulse.wav"
    case bells = "alarm-bells.wav"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sunrise: return "Sunrise"
        case .chimes: return "Soft Chimes"
        case .pulse: return "Heartbeat"
        case .bells: return "Morning Bells"
        }
    }
    static let voice = "voice"
}

struct Memory: Identifiable, Equatable {
    var id: String
    var by: String
    var path: String
    var caption: String
    var createdAt: Date

    init(id: String, data d: [String: Any]) {
        self.id = id
        by = d.str("by")
        path = d.str("path")
        caption = d.str("caption")
        createdAt = d.date("createdAt") ?? Date()
    }
}

struct VoiceNote: Identifiable, Equatable {
    var id: String
    var by: String
    var path: String
    var duration: Double
    var createdAt: Date
    var playedAt: Date?

    init(id: String, data d: [String: Any]) {
        self.id = id
        by = d.str("by")
        path = d.str("path")
        duration = d.double("duration")
        createdAt = d.date("createdAt") ?? Date()
        playedAt = d.date("playedAt")
    }
}

struct DailyNote: Identifiable, Equatable {
    var id: String
    var by: String
    var text: String
    var day: String

    init(id: String, data d: [String: Any]) {
        self.id = id
        by = d.str("by")
        text = d.str("text")
        day = d.str("day")
    }
}

struct LiveState: Equatable {
    var holding = false
    var active = false
    var seen: Date?

    init() {}
    init(data d: [String: Any]) {
        holding = d.bool("holding", false)
        active = d.bool("active", false)
        seen = d.date("seen")
    }

    /// In the app right now (their phone checked in within the last 50 seconds).
    func isPresent(now: Date) -> Bool {
        guard active, let seen else { return false }
        return now.timeIntervalSince(seen) < 50
    }
}

/// Gentle lines shown on days when your partner hasn't written a note.
enum BuiltInNotes {
    static let lines = [
        "%@ is somewhere under the same sky, thinking about you.",
        "Distance is only the space between two hellos. Say one to %@.",
        "Somewhere today, %@ smiled because of you.",
        "The best part of any day is the part with %@ in it.",
        "Every mile between you and %@ is one you'll close.",
        "%@ would love to hear your voice today.",
        "A small hello to %@ can turn a whole day around.",
        "You and %@ are closer than the map says.",
        "Tell %@ one thing you noticed today that made you think of them.",
        "Some people feel like home. %@ is one of them.",
        "Today is one day closer to seeing %@.",
        "%@ is lucky. So are you.",
    ]

    static func line(for date: Date, partner: String) -> String {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
        return String(format: lines[day % lines.count], partner)
    }
}

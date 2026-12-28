import FirebaseFirestore
import Foundation

/// Preview mode, used only for simulator screenshots: launching with the
/// `-demo` argument fills the app with sample data and talks to no backend.
/// It can't be switched on from inside the app.
enum DemoMode {
    /// A build made for trying the app on one iPhone with no account or backend.
    static let isPreviewBuild = (Bundle.main.object(forInfoDictionaryKey: "PreviewBuild") as? String) == "YES"
    static let isOn = isPreviewBuild || ProcessInfo.processInfo.arguments.contains("-demo")

    static func value(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static var tab: AppTab {
        switch value("-demoTab") {
        case "love": return .love
        case "wake": return .wake
        case "us": return .us
        default: return .home
        }
    }

    @MainActor
    static func makeStore() -> CoupleStore {
        let me = "me", her = "her"
        let store = CoupleStore(cid: "demo", me: me)
        store.isDemo = true
        func ago(_ minutes: Double) -> Timestamp { Timestamp(date: Date().addingTimeInterval(-minutes * 60)) }

        store.couple = Couple(id: "demo", data: [
            "members": [me, her], "createdBy": me, "inviteCode": "",
            "meetDate": Timestamp(date: Date().addingTimeInterval(12 * 86_400)), "meetTitle": "Airport, gate B4",
            "connectedAt": ago(60 * 24 * 14),
        ])
        store.members = [
            me: Member(uid: me, data: ["name": "Samir"]),
            her: Member(uid: her, data: ["name": "Maryana"]),
        ]
        var live = LiveState()
        live.active = true
        live.seen = Date().addingTimeInterval(3600)
        live.holding = ProcessInfo.processInfo.arguments.contains("-demoHold")
        store.partnerLive = live
        store.holding = live.holding

        store.events = [
            LoveEvent(id: "1", data: ["type": "love", "kind": "kiss", "from": her, "to": me, "status": "seen", "createdAt": ago(18)]),
            LoveEvent(id: "2", data: ["type": "love", "kind": "thinking", "from": me, "to": her, "status": "delivered", "createdAt": ago(42)]),
            LoveEvent(id: "3", data: ["type": "sync", "from": me, "to": her, "status": "sent", "createdAt": ago(95)]),
            LoveEvent(id: "4", data: ["type": "voice", "from": her, "to": me, "status": "seen", "createdAt": ago(200)]),
            LoveEvent(id: "5", data: ["type": "love", "kind": "morning", "from": me, "to": her, "status": "seen", "createdAt": ago(700)]),
            LoveEvent(id: "6", data: ["type": "love", "kind": "night", "from": her, "to": me, "status": "seen", "createdAt": ago(1300)]),
        ]
        let tomorrow7 = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date().addingTimeInterval(86_400)) ?? Date()
        let today630 = Calendar.current.date(bySettingHour: 6, minute: 30, second: 0, of: Date()) ?? Date()
        store.alarms = [
            WakeAlarm(id: "A1", data: ["from": me, "to": her, "fireAt": Timestamp(date: tomorrow7), "instant": false,
                                       "label": "Good morning, beautiful", "sound": "alarm-sunrise.wav", "status": "scheduled", "createdAt": ago(30)]),
            WakeAlarm(id: "A2", data: ["from": me, "to": her, "fireAt": Timestamp(date: today630), "instant": false,
                                       "label": "", "sound": "alarm-chimes.wav", "status": "acknowledged",
                                       "createdAt": ago(900), "ackAt": Timestamp(date: today630.addingTimeInterval(240))]),
        ]
        store.voiceNotes = [
            VoiceNote(id: "V1", data: ["by": her, "path": "", "duration": 24.0, "createdAt": ago(200)]),
            VoiceNote(id: "V2", data: ["by": me, "path": "", "duration": 12.0, "createdAt": ago(1500), "playedAt": ago(1400)]),
        ]
        store.notes = [
            DailyNote(id: "n1", data: ["by": her, "day": DayKey.string(),
                                        "text": "Somewhere between your good morning and your goodnight, my whole day happens."]),
        ]
        return store
    }
}

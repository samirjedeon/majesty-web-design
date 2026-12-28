import ActivityKit
import AlarmKit
import AppIntents
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import FirebaseStorage
import SwiftUI

enum FirebaseBoot {
    /// Safe to call from anywhere (app launch, background push, alarm intents).
    static func ensure() {
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
    }
}

struct WakeMetadata: AlarmMetadata {
    var fromName: String
}

/// Thin wrapper around AlarmKit. Alarms armed here are owned by iOS: once
/// scheduled they ring through Silent mode and Focus, even with no network
/// and even if OnlyUs is not running.
enum AlarmService {
    static var isAuthorized: Bool { AlarmManager.shared.authorizationState == .authorized }
    static var isDenied: Bool { AlarmManager.shared.authorizationState == .denied }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        switch AlarmManager.shared.authorizationState {
        case .authorized: return true
        case .notDetermined: return ((try? await AlarmManager.shared.requestAuthorization()) == .authorized)
        default: return false
        }
    }

    /// Arms `alarm` on this iPhone. `date` may differ from `alarm.fireAt` for instant wake-ups.
    static func arm(_ alarm: WakeAlarm, at date: Date, fromName: String, cid: String) async throws {
        guard let id = UUID(uuidString: alarm.id) else { throw AlarmError.badID }

        let sound = await resolveSound(for: alarm, cid: cid)
        let title = alarm.label.isEmpty ? "\(fromName) is waking you up" : alarm.label
        let stop = AlarmButton(text: "I'm Awake", textColor: .white, systemImageName: "sun.max.fill")
        let open = AlarmButton(text: "Open", textColor: .white, systemImageName: "heart.fill")
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(String.LocalizationValue(title)),
            stopButton: stop,
            secondaryButton: open,
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<WakeMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: WakeMetadata(fromName: fromName),
            tintColor: Color(red: 0.70, green: 0.23, blue: 0.33)
        )
        let configuration = AlarmManager.AlarmConfiguration<WakeMetadata>(
            countdownDuration: nil,
            schedule: .fixed(date),
            attributes: attributes,
            stopIntent: ImAwakeIntent(alarmID: alarm.id),
            secondaryIntent: OpenWakeIntent(alarmID: alarm.id),
            sound: sound
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    static func cancel(id: String) {
        guard let uuid = UUID(uuidString: id) else { return }
        try? AlarmManager.shared.cancel(id: uuid)
    }

    static func stop(id: String) {
        guard let uuid = UUID(uuidString: id) else { return }
        try? AlarmManager.shared.stop(id: uuid)
    }

    static func isArmed(id: String) -> Bool {
        guard let uuid = UUID(uuidString: id), let alarms = try? AlarmManager.shared.alarms else { return false }
        return alarms.contains { $0.id == uuid }
    }

    /// Bundled sounds are referenced by file name. A recorded voice message is
    /// downloaded into Library/Sounds, the location Apple documents for custom
    /// alarm sounds; if that fails we fall back to a bundled sound.
    private static func resolveSound(for alarm: WakeAlarm, cid: String) async -> AlertConfiguration.AlertSound {
        if alarm.sound == AlarmSound.voice, let path = alarm.voicePath {
            let name = "wake-\(alarm.id).wav"
            if let dir = soundsDirectory() {
                let dest = dir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: dest.path) { return .named(name) }
                if let data = try? await Storage.storage().reference(withPath: path).data(maxSize: 6 * 1024 * 1024),
                   (try? data.write(to: dest, options: .atomic)) != nil {
                    return .named(name)
                }
            }
            return .named(AlarmSound.sunrise.rawValue)
        }
        if AlarmSound(rawValue: alarm.sound) != nil { return .named(alarm.sound) }
        return .named(AlarmSound.sunrise.rawValue)
    }

    private static func soundsDirectory() -> URL? {
        guard let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let dir = lib.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Removes downloaded voice alarm sounds that are no longer needed.
    static func pruneVoiceSounds(keeping ids: Set<String>) {
        guard let dir = soundsDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix("wake-") {
            let id = file.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "wake-", with: "")
            if !ids.contains(id) { try? FileManager.default.removeItem(at: file) }
        }
    }

    enum AlarmError: Error { case badID }
}

/// Writes alarm state back to the sender. Works without any UI so it can run
/// from the alarm's own buttons and from background pushes.
enum AlarmSync {
    static let coupleKey = "session.coupleId"

    static var coupleID: String? { Shared.defaults.string(forKey: coupleKey) }

    static func ref(_ alarmID: String, cid: String? = nil) -> DocumentReference? {
        FirebaseBoot.ensure()
        guard let cid = cid ?? coupleID else { return nil }
        return Firestore.firestore().collection("couples").document(cid).collection("alarms").document(alarmID)
    }

    static func acknowledge(_ alarmID: String) async {
        AlarmService.stop(id: alarmID)
        AlarmService.cancel(id: alarmID)
        guard !DemoMode.isOn else { return }
        guard Auth.auth().currentUser != nil, let ref = ref(alarmID) else { return }
        try? await ref.updateData(["status": DeliveryStatus.acknowledged.rawValue, "ackAt": FieldValue.serverTimestamp()])
    }

    static func mark(_ alarmID: String, cid: String? = nil, _ status: DeliveryStatus, stamp: String? = nil, reason: String? = nil) async {
        guard !DemoMode.isOn else { return }
        guard Auth.auth().currentUser != nil, let ref = ref(alarmID, cid: cid) else { return }
        var data: [String: Any] = ["status": status.rawValue]
        if let stamp { data[stamp] = FieldValue.serverTimestamp() }
        if let reason { data["failReason"] = reason }
        try? await ref.updateData(data)
    }
}

// MARK: - Intents run by the alarm's own buttons

/// "I'm Awake" on the ringing alarm: silences it and tells the sender.
struct ImAwakeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "I'm Awake"
    static var description = IntentDescription("Stops the alarm and lets your person know you're awake.")
    static var openAppWhenRun = false

    @Parameter(title: "Alarm")
    var alarmID: String

    init() { self.alarmID = "" }
    init(alarmID: String) { self.alarmID = alarmID }

    func perform() async throws -> some IntentResult {
        await AlarmSync.acknowledge(alarmID)
        return .result()
    }
}

/// "Open" on the ringing alarm: stops it, confirms, and opens the Wake tab
/// (where a recorded voice message plays).
struct OpenWakeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Open OnlyUs"
    static var openAppWhenRun = true

    @Parameter(title: "Alarm")
    var alarmID: String

    init() { self.alarmID = "" }
    init(alarmID: String) { self.alarmID = alarmID }

    func perform() async throws -> some IntentResult {
        await AlarmSync.acknowledge(alarmID)
        Shared.defaults.set(alarmID, forKey: "wake.openedAlarm")
        return .result()
    }
}

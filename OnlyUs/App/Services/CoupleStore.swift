import AlarmKit
import FirebaseFirestore
import FirebaseStorage
import SwiftUI
import UIKit
import WidgetKit

struct HistoryItem: Identifiable, Equatable {
    var id: String
    var symbol: String
    var text: String
    var date: Date
    var status: String?
    var mine: Bool
}

/// Live, real-time state of one connection: everything both people share.
@MainActor
final class CoupleStore: ObservableObject {
    let cid: String
    let me: String

    @Published var couple: Couple?
    @Published var members: [String: Member] = [:]
    @Published var events: [LoveEvent] = []
    @Published var alarms: [WakeAlarm] = []
    @Published var memories: [Memory] = []
    @Published var voiceNotes: [VoiceNote] = []
    @Published var notes: [DailyNote] = []
    @Published var partnerLive = LiveState()
    @Published var holding = false
    @Published var now = Date()

    /// A love tap that just arrived and should play full-screen.
    @Published var incoming: LoveEvent?
    /// The love tap I just sent (plays its own animation).
    @Published var outgoing: LoveKind?
    /// An instant wake-up that arrived while the app is open.
    @Published var ringing: WakeAlarm?
    /// Alarm whose voice message should play after being opened from the alarm.
    @Published var openedAlarmID: String?

    /// Sample-data preview (see DemoMode): no listeners, no writes.
    var isDemo = false

    private var db: Firestore { Firestore.firestore() }
    private var listeners: [ListenerRegistration] = []
    private var liveListener: ListenerRegistration?
    private var liveFor: String?
    private var pulse: Timer?
    private var tick = 0
    private var appActive = false
    private var wasSynced = false
    private var incomingQueue: [LoveEvent] = []
    private var shown = Set<String>()
    private var lastSent: [String: Date] = [:]
    private var alarmWatch: Task<Void, Never>?
    private var lastSnapshot: WidgetSnapshot?

    init(cid: String, me: String) {
        self.cid = cid
        self.me = me
    }

    private var root: DocumentReference { db.collection("couples").document(cid) }

    // MARK: Derived

    var partnerUid: String? { couple?.members.first { $0 != me } }
    var partner: Member? { partnerUid.flatMap { members[$0] } }
    var myMember: Member? { members[me] }
    var myName: String { myMember?.name ?? "You" }
    var partnerName: String { partner?.name ?? "Your person" }
    var isComplete: Bool { partnerUid != nil }
    var partnerPresent: Bool { partnerLive.isPresent(now: now) }
    var partnerHolding: Bool { partnerPresent && partnerLive.holding }
    var bothHolding: Bool { holding && partnerHolding }

    func avatarPath(_ uid: String) -> String { "couples/\(cid)/avatars/\(uid).jpg" }

    var todayNoteFromPartner: DailyNote? {
        let today = DayKey.string()
        return notes.first { $0.day == today && $0.by != me }
    }

    func myNote(for day: String) -> DailyNote? {
        notes.first { $0.day == day && $0.by == me }
    }

    // MARK: Lifecycle

    func start() {
        guard !isDemo else { return }
        listeners.append(root.addSnapshotListener { [weak self] snap, _ in
            Task { @MainActor in
                guard let self, let snap, snap.exists, let data = snap.data() else { return }
                self.couple = Couple(id: snap.documentID, data: data)
                self.attachLive()
                self.refreshWidgets()
            }
        })
        listeners.append(root.collection("members").addSnapshotListener { [weak self] snap, _ in
            Task { @MainActor in
                guard let self, let snap else { return }
                var out: [String: Member] = [:]
                for d in snap.documents { out[d.documentID] = Member(uid: d.documentID, data: d.data()) }
                self.members = out
                self.refreshWidgets()
                self.cachePartnerAvatar()
            }
        })
        listeners.append(root.collection("events").order(by: "createdAt", descending: true).limit(to: 150)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor in
                    guard let self, let snap else { return }
                    self.events = snap.documents.map { LoveEvent(id: $0.documentID, data: $0.data(with: .estimate)) }
                    self.processIncomingEvents()
                    self.refreshWidgets()
                }
            })
        listeners.append(root.collection("alarms").order(by: "createdAt", descending: true).limit(to: 60)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor in
                    guard let self, let snap else { return }
                    self.alarms = snap.documents.map { WakeAlarm(id: $0.documentID, data: $0.data(with: .estimate)) }
                    self.reconcileAlarms()
                }
            })
        listeners.append(root.collection("memories").order(by: "createdAt", descending: true).limit(to: 300)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor in
                    guard let self, let snap else { return }
                    self.memories = snap.documents.map { Memory(id: $0.documentID, data: $0.data(with: .estimate)) }
                }
            })
        listeners.append(root.collection("voiceNotes").order(by: "createdAt", descending: true).limit(to: 100)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor in
                    guard let self, let snap else { return }
                    self.voiceNotes = snap.documents.map { VoiceNote(id: $0.documentID, data: $0.data(with: .estimate)) }
                }
            })
        listeners.append(root.collection("notes").order(by: "day", descending: true).limit(to: 60)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor in
                    guard let self, let snap else { return }
                    self.notes = snap.documents.map { DailyNote(id: $0.documentID, data: $0.data()) }
                    self.refreshWidgets()
                }
            })

        alarmWatch = Task { [weak self] in
            for await list in AlarmManager.shared.alarmUpdates {
                guard let self else { return }
                for alarm in list where alarm.state == .alerting {
                    await self.noteRinging(alarm.id.uuidString)
                }
            }
        }
        if UIApplication.shared.applicationState == .active { setActive(true) }
    }

    func stop() {
        setActive(false)
        listeners.forEach { $0.remove() }
        listeners = []
        liveListener?.remove()
        liveListener = nil
        alarmWatch?.cancel()
        pulse?.invalidate()
    }

    private func attachLive() {
        guard let partnerUid, liveFor != partnerUid else { return }
        liveListener?.remove()
        liveFor = partnerUid
        liveListener = root.collection("live").document(partnerUid).addSnapshotListener { [weak self] snap, _ in
            Task { @MainActor in
                guard let self else { return }
                self.partnerLive = LiveState(data: snap?.data(with: .estimate) ?? [:])
                self.now = Date()
                self.checkSync()
            }
        }
    }

    // MARK: Presence & heartbeat

    /// Called as the app enters / leaves the foreground.
    func setActive(_ active: Bool) {
        appActive = active
        pulse?.invalidate()
        pulse = nil
        if active {
            now = Date()
            writeLive()
            pulse = Timer.scheduledTimer(withTimeInterval: 0.86, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.onPulse() }
            }
            processIncomingEvents()
            reconcileAlarms()
            if let opened = Shared.defaults.string(forKey: "wake.openedAlarm") {
                Shared.defaults.removeObject(forKey: "wake.openedAlarm")
                openedAlarmID = opened
                Session.shared.selectedTab = .wake
            }
        } else {
            holding = false
            wasSynced = false
            writeLive()
        }
    }

    private func onPulse() {
        tick += 1
        if tick % 5 == 0 { now = Date() }
        if tick % 23 == 0 { writeLive() } // check in roughly every 20 seconds
        if holding {
            Haptics.shared.heartbeat(strong: bothHolding)
        } else if partnerHolding, Session.shared.selectedTab == .home, myMember?.allowHeartbeat != false {
            Haptics.shared.heartbeat() // feel their heartbeat
        }
    }

    private func writeLive() {
        guard !isDemo else { return }
        root.collection("live").document(me).setData([
            "holding": holding, "active": appActive, "seen": FieldValue.serverTimestamp(),
        ])
    }

    func setHolding(_ on: Bool) {
        guard holding != on else { return }
        holding = on
        writeLive()
        if on {
            Haptics.shared.heartbeat()
            if !partnerPresent { sendEvent(type: "heartbeat", throttle: 60) }
        }
        if isDemo {
            // Preview: the sample partner joins in after a moment.
            if on {
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    guard holding else { return }
                    partnerLive.holding = true
                    checkSync()
                }
            } else {
                partnerLive.holding = false
            }
        }
        checkSync()
    }

    private func checkSync() {
        let synced = bothHolding
        if synced && !wasSynced {
            Haptics.shared.sync()
            AudioService.shared.playBundled("love-heartbeat.wav")
            // One of the two phones records the moment in history.
            if let partnerUid, me < partnerUid { sendEvent(type: "sync", throttle: 30) }
        }
        wasSynced = synced
    }

    // MARK: Love taps

    @discardableResult
    private func sendEvent(type: String, kind: LoveKind? = nil, text: String? = nil, throttle: TimeInterval = 0) -> Bool {
        guard let partnerUid else { return false }
        let key = type + (kind?.rawValue ?? "")
        if throttle > 0, let last = lastSent[key], Date().timeIntervalSince(last) < throttle { return false }
        lastSent[key] = Date()
        guard !isDemo else { return true }
        var data: [String: Any] = [
            "type": type, "from": me, "to": partnerUid,
            "status": DeliveryStatus.sent.rawValue, "createdAt": FieldValue.serverTimestamp(),
        ]
        if let kind { data["kind"] = kind.rawValue }
        if let text, !text.isEmpty { data["text"] = String(text.prefix(500)) }
        root.collection("events").addDocument(data: data)
        return true
    }

    func sendLove(_ kind: LoveKind) {
        guard sendEvent(type: "love", kind: kind, throttle: 2) else { return }
        Haptics.shared.love(kind)
        AudioService.shared.playBundled(kind.sound)
        outgoing = kind
        if isDemo, let partnerUid {
            // Preview: show what receiving one feels like.
            Task {
                try? await Task.sleep(for: .seconds(4.5))
                incomingQueue.append(LoveEvent(id: UUID().uuidString, data: [
                    "type": "love", "kind": kind.rawValue, "from": partnerUid, "to": me, "status": "seen",
                ]))
                presentNextIncoming()
            }
        }
    }

    private func processIncomingEvents() {
        guard !isDemo else { return }
        for e in events where e.to == me && e.status != .seen && e.status != .held {
            let ref = root.collection("events").document(e.id)
            if appActive {
                let fresh = e.createdAt > Date().addingTimeInterval(-12 * 3600)
                if (e.type == "love" || e.type == "heartbeat"), fresh, !shown.contains(e.id) {
                    shown.insert(e.id)
                    incomingQueue.append(e)
                }
                ref.updateData(["status": DeliveryStatus.seen.rawValue, "seenAt": FieldValue.serverTimestamp()])
            } else if e.status != .delivered {
                ref.updateData(["status": DeliveryStatus.delivered.rawValue, "deliveredAt": FieldValue.serverTimestamp()])
            }
        }
        presentNextIncoming()
    }

    private func presentNextIncoming() {
        guard incoming == nil, !incomingQueue.isEmpty else { return }
        // Oldest first, so a burst plays in the order it was sent.
        incomingQueue.sort { $0.createdAt < $1.createdAt }
        let next = incomingQueue.removeFirst()
        incoming = next
        if let kind = next.kind {
            Haptics.shared.love(kind)
            AudioService.shared.playBundled(kind.sound)
        } else {
            Haptics.shared.heartbeat(strong: true)
            AudioService.shared.playBundled("love-heartbeat.wav")
        }
    }

    func finishIncoming() {
        incoming = nil
        presentNextIncoming()
    }

    // MARK: Alarms

    func createAlarm(fireAt: Date, instant: Bool, label: String, sound: String, voiceFile: URL?) async throws {
        guard let partnerUid else { return }
        if isDemo {
            try await previewAlarm(fireAt: fireAt, instant: instant, label: label, sound: sound, partnerUid: partnerUid)
            return
        }
        let id = UUID().uuidString
        var data: [String: Any] = [
            "from": me, "to": partnerUid, "status": DeliveryStatus.sent.rawValue,
            "createdAt": FieldValue.serverTimestamp(), "fireAt": Timestamp(date: fireAt),
            "instant": instant, "label": String(label.prefix(60)), "sound": sound,
        ]
        if sound == AlarmSound.voice, let voiceFile {
            let path = "couples/\(cid)/alarmVoices/\(id).wav"
            let meta = StorageMetadata()
            meta.contentType = "audio/wav"
            _ = try await Storage.storage().reference(withPath: path).putFileAsync(from: voiceFile, metadata: meta)
            data["voicePath"] = path
        } else if sound == AlarmSound.voice {
            data["sound"] = AlarmSound.sunrise.rawValue
        }
        try await root.collection("alarms").document(id).setData(data)
    }

    /// Preview only: the alarm is armed on this iPhone, so it can be heard for real.
    private func previewAlarm(fireAt: Date, instant: Bool, label: String, sound: String, partnerUid: String) async throws {
        let chosen = AlarmSound(rawValue: sound)?.rawValue ?? AlarmSound.sunrise.rawValue
        var alarm = WakeAlarm(id: UUID().uuidString, data: [
            "from": partnerUid, "to": me, "instant": instant, "label": label, "sound": chosen, "status": "scheduled",
        ])
        alarm.fireAt = fireAt
        if instant {
            try? await Task.sleep(for: .seconds(2))
            alarm.status = .ringing
            alarms.insert(alarm, at: 0)
            ringing = alarm
            return
        }
        guard await AlarmService.requestAuthorization() else { throw PreviewError.alarmsNotAllowed }
        try await AlarmService.arm(alarm, at: fireAt, fromName: partnerName, cid: cid)
        alarms.insert(alarm, at: 0)
    }

    enum PreviewError: LocalizedError {
        case alarmsNotAllowed
        var errorDescription: String? { "Allow alarms for OnlyUs in iOS Settings to try this." }
    }

    func cancelAlarm(_ alarm: WakeAlarm) {
        if isDemo {
            AlarmService.cancel(id: alarm.id)
            alarms.removeAll { $0.id == alarm.id }
            return
        }
        root.collection("alarms").document(alarm.id)
            .updateData(["status": DeliveryStatus.cancelled.rawValue, "cancelledAt": FieldValue.serverTimestamp()])
    }

    /// "I'm Awake" from inside the app.
    func acknowledge(_ alarm: WakeAlarm) {
        if isDemo, let i = alarms.firstIndex(where: { $0.id == alarm.id }) {
            alarms[i].status = .acknowledged
            alarms[i].ackAt = Date()
        }
        if ringing?.id == alarm.id { ringing = nil }
        AudioService.shared.stopPlayback()
        Haptics.shared.success()
        Task { await AlarmSync.acknowledge(alarm.id) }
    }

    func cancelAllLocalAlarms() {
        for a in alarms where a.to == me { AlarmService.cancel(id: a.id) }
    }

    private func noteRinging(_ id: String) async {
        guard let a = alarms.first(where: { $0.id == id }), a.to == me, a.status == .scheduled else { return }
        await AlarmSync.mark(id, cid: cid, .ringing, stamp: "ringingAt")
    }

    /// Makes this iPhone match what the server says about alarms meant for me.
    func reconcileAlarms() {
        guard !isDemo else { return }
        var keep = Set<String>()
        for a in alarms where a.to == me {
            if a.isOpen, a.sound == AlarmSound.voice { keep.insert(a.id) }
            if a.status == .cancelled {
                AlarmService.cancel(id: a.id)
                if ringing?.id == a.id { ringing = nil; AudioService.shared.stopPlayback() }
                continue
            }
            if a.status == .acknowledged, ringing?.id == a.id { ringing = nil }
            guard a.needsArming else { continue }
            let fromName = members[a.from]?.name ?? "Your person"
            Task {
                let outcome = await AlarmArming.process(a, cid: cid, fromName: fromName, appActive: appActive)
                if outcome == .ringInApp, ringing == nil { ringing = a }
            }
        }
        AlarmService.pruneVoiceSounds(keeping: keep)
    }

    /// Asks for AlarmKit permission, then arms anything that was waiting on it.
    func enableAlarms() async -> Bool {
        let ok = await AlarmService.requestAuthorization()
        if ok { reconcileAlarms() }
        objectWillChange.send()
        return ok
    }

    // MARK: Memories, voice notes, daily notes

    func addMemory(_ image: UIImage, caption: String) async throws {
        guard !isDemo else { return }
        guard let packed = image.jpeg(maxSide: 1800) else { return }
        let id = UUID().uuidString
        let path = "couples/\(cid)/memories/\(id).jpg"
        let meta = StorageMetadata()
        meta.contentType = "image/jpeg"
        _ = try await Storage.storage().reference(withPath: path).putDataAsync(packed.data, metadata: meta)
        MediaCache.store(packed.image, data: packed.data, path: path)
        try await root.collection("memories").document(id).setData([
            "by": me, "path": path, "caption": String(caption.prefix(200)), "createdAt": FieldValue.serverTimestamp(),
        ])
        sendEvent(type: "photo")
    }

    func deleteMemory(_ memory: Memory) async {
        guard !isDemo else { return }
        try? await root.collection("memories").document(memory.id).delete()
        try? await Storage.storage().reference(withPath: memory.path).delete()
    }

    func addVoiceNote(file: URL, duration: Double) async throws {
        guard !isDemo else { return }
        let id = UUID().uuidString
        let path = "couples/\(cid)/voiceNotes/\(id).m4a"
        let meta = StorageMetadata()
        meta.contentType = "audio/mp4"
        _ = try await Storage.storage().reference(withPath: path).putFileAsync(from: file, metadata: meta)
        try await root.collection("voiceNotes").document(id).setData([
            "by": me, "path": path, "duration": duration, "createdAt": FieldValue.serverTimestamp(),
        ])
        sendEvent(type: "voice")
    }

    func deleteVoiceNote(_ note: VoiceNote) async {
        guard !isDemo else { return }
        try? await root.collection("voiceNotes").document(note.id).delete()
        try? await Storage.storage().reference(withPath: note.path).delete()
    }

    func play(_ note: VoiceNote) async {
        guard !isDemo else { return }
        let audio = AudioService.shared
        if audio.playingID == note.id { audio.stopPlayback(); return }
        guard let url = try? await MediaCache.file(path: note.path) else { return }
        audio.play(url: url, id: note.id)
        if note.by != me, note.playedAt == nil {
            try? await root.collection("voiceNotes").document(note.id).updateData(["playedAt": FieldValue.serverTimestamp()])
        }
    }

    /// Plays the recorded voice message attached to an alarm.
    func playVoice(of alarm: WakeAlarm) async {
        guard let path = alarm.voicePath, let url = try? await MediaCache.file(path: path) else { return }
        AudioService.shared.play(url: url, id: alarm.id)
    }

    func saveNote(text: String, day: String) async {
        guard !isDemo else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ref = root.collection("notes").document("\(day)_\(me)")
        if trimmed.isEmpty {
            try? await ref.delete()
            return
        }
        try? await ref.setData(["by": me, "text": String(trimmed.prefix(500)), "day": day,
                                "updatedAt": FieldValue.serverTimestamp()])
        if day == DayKey.string() { sendEvent(type: "note", text: trimmed, throttle: 20) }
    }

    // MARK: Profile, limits, countdown

    func updateMe(_ change: (inout Member) -> Void) {
        guard var member = myMember else { return }
        change(&member)
        members[me] = member
        guard !isDemo else { return }
        root.collection("members").document(me).setData(member.firestoreData)
    }

    func setPhoto(_ image: UIImage) async throws {
        guard !isDemo else { return }
        guard let packed = image.jpeg(maxSide: 600), let current = myMember else { return }
        let meta = StorageMetadata()
        meta.contentType = "image/jpeg"
        _ = try await Storage.storage().reference(withPath: avatarPath(me)).putDataAsync(packed.data, metadata: meta)
        let version = current.photoVersion + 1
        MediaCache.store(packed.image, data: packed.data, path: avatarPath(me), version: version)
        updateMe { $0.photoVersion = version }
    }

    func setCountdown(date: Date?, title: String) {
        guard !isDemo else { return }
        root.updateData([
            "meetDate": date.map { Timestamp(date: $0) } ?? NSNull(),
            "meetTitle": String(title.prefix(60)),
        ])
    }

    // MARK: History

    var history: [HistoryItem] {
        var items: [HistoryItem] = []
        let them = partnerName
        for e in events {
            let mine = e.from == me
            var symbol = "heart.fill"
            var text = ""
            switch e.type {
            case "love":
                guard let kind = e.kind else { continue }
                symbol = kind.symbol
                text = mine ? kind.sentText : kind.received(from: them)
            case "heartbeat":
                symbol = "waveform.path.ecg"
                text = mine ? "You sent your heartbeat" : "\(them) sent a heartbeat"
            case "sync":
                symbol = "heart.circle.fill"
                text = "You held your hearts together"
            case "voice":
                symbol = "mic.fill"
                text = mine ? "You left a voice note" : "\(them) left a voice note"
            case "photo":
                symbol = "photo.fill"
                text = mine ? "You added a memory" : "\(them) added a memory"
            case "note":
                symbol = "text.quote"
                text = mine ? "You wrote a note" : "\(them) wrote you a note"
            default:
                continue
            }
            let status: String? = (mine && e.type != "sync") ? e.status.label : nil
            items.append(HistoryItem(id: "e-" + e.id, symbol: symbol, text: text, date: e.createdAt, status: status, mine: mine))
        }
        for a in alarms {
            let mine = a.from == me
            let what = a.instant ? "a wake-up" : "an alarm for \(a.fireAt.formatted(date: .omitted, time: .shortened))"
            items.append(HistoryItem(
                id: "a-" + a.id, symbol: "alarm.fill",
                text: mine ? "You sent \(what)" : "\(them) sent \(what)",
                date: a.createdAt, status: a.wasMissed ? "Missed" : a.status.label, mine: mine
            ))
        }
        if let connected = couple?.connectedAt {
            items.append(HistoryItem(id: "connected", symbol: "link", text: "You connected", date: connected, status: nil, mine: false))
        }
        return items.sorted { $0.date > $1.date }
    }

    // MARK: Widgets

    private func refreshWidgets() {
        var snap = WidgetSnapshot()
        snap.paired = isComplete
        snap.myName = myName
        snap.partnerName = partnerName
        snap.meetDate = couple?.meetDate
        snap.meetTitle = couple?.meetTitle ?? ""
        if let last = events.first(where: { $0.from != me && $0.type == "love" && $0.status != .held }), let kind = last.kind {
            snap.lastText = kind.received(from: partnerName)
            snap.lastSymbol = kind.symbol
            snap.lastDate = last.createdAt
        }
        if let note = todayNoteFromPartner {
            snap.note = note.text
            snap.noteDay = note.day
        }
        guard snap != lastSnapshot else { return }
        lastSnapshot = snap
        snap.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func cachePartnerAvatar() {
        guard let partner, let dest = Shared.partnerAvatarURL else { return }
        let stampKey = "widget.avatarVersion"
        guard Shared.defaults.integer(forKey: stampKey) != partner.photoVersion else { return }
        if partner.photoVersion == 0 {
            try? FileManager.default.removeItem(at: dest)
            Shared.defaults.set(0, forKey: stampKey)
            return
        }
        let path = avatarPath(partner.uid)
        let version = partner.photoVersion
        Task {
            guard let image = await MediaCache.image(path: path, version: version),
                  let small = image.jpeg(maxSide: 240) else { return }
            try? small.data.write(to: dest, options: .atomic)
            Shared.defaults.set(version, forKey: stampKey)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

// MARK: - Arming logic shared by the foreground store and background pushes

@MainActor
enum AlarmArming {
    enum Outcome { case armed, ringInApp, waitingForPermission, failed, skipped }

    private static var inFlight = Set<String>()

    static func process(_ a: WakeAlarm, cid: String, fromName: String, appActive: Bool) async -> Outcome {
        guard a.needsArming, !inFlight.contains(a.id) else { return .skipped }
        inFlight.insert(a.id)
        defer { inFlight.remove(a.id) }

        let now = Date()
        if AlarmService.isArmed(id: a.id) {
            await AlarmSync.mark(a.id, cid: cid, .scheduled, stamp: "scheduledAt")
            return .armed
        }

        var fireDate = a.fireAt
        if a.instant {
            // Never ring a "wake up now" that is no longer now.
            guard now.timeIntervalSince(a.createdAt) < 15 * 60 else {
                await AlarmSync.mark(a.id, cid: cid, .failed, reason: "expired")
                return .failed
            }
            if appActive {
                await AlarmSync.mark(a.id, cid: cid, .ringing, stamp: "ringingAt")
                return .ringInApp
            }
            fireDate = now.addingTimeInterval(6)
        } else if a.fireAt < now.addingTimeInterval(5) {
            await AlarmSync.mark(a.id, cid: cid, .failed, reason: "missed")
            return .failed
        }

        // The permission prompt can only be shown while the app is on screen.
        let authorized = appActive ? await AlarmService.requestAuthorization() : AlarmService.isAuthorized
        guard authorized else {
            if a.status != .delivered { await AlarmSync.mark(a.id, cid: cid, .delivered, stamp: "deliveredAt") }
            return .waitingForPermission
        }
        do {
            try await AlarmService.arm(a, at: fireDate, fromName: fromName, cid: cid)
            await AlarmSync.mark(a.id, cid: cid, .scheduled, stamp: "scheduledAt")
            return .armed
        } catch {
            await AlarmSync.mark(a.id, cid: cid, .failed, reason: "alarmkit")
            return .failed
        }
    }
}

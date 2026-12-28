import AVFoundation
import SwiftUI

struct WakeView: View {
    @ObservedObject var store: CoupleStore
    @ObservedObject private var audio = AudioService.shared
    @State private var confirmWake = false
    @State private var scheduling = false
    @State private var sending = false
    @State private var error: String?

    private var outgoing: [WakeAlarm] { store.alarms.filter { $0.from == store.me } }
    private var incoming: [WakeAlarm] { store.alarms.filter { $0.to == store.me } }
    private var blockedReason: String? {
        guard let partner = store.partner else { return nil }
        if !partner.allowWake { return "\(partner.name) has wake-ups turned off right now." }
        if partner.isPaused { return "\(partner.name) has paused everything for now." }
        return nil
    }

    /// The most recent wake-up I sent that is still in flight (or just finished).
    private var tracked: WakeAlarm? {
        outgoing.first { $0.instant && $0.createdAt > Date().addingTimeInterval(-30 * 60) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ScreenTitle(title: "Wake \(store.partnerName)", subtitle: "A real alarm on their iPhone, set by you.")
                    .padding(.top, 8)

                if DemoMode.isPreviewBuild {
                    PreviewNote(text: "Preview: alarms you set here ring on this iPhone, so you can hear exactly what Maryana would.")
                }

                wakeNowCard

                Button {
                    scheduling = true
                } label: {
                    Label("Schedule an alarm for \(store.partnerName)", systemImage: "plus")
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(blockedReason != nil)
                .opacity(blockedReason == nil ? 1 : 0.5)

                if !AlarmService.isAuthorized, !store.isDemo {
                    permissionCard
                }

                if !incoming.isEmpty {
                    SectionLabel("Alarms for me")
                    VStack(spacing: 0) {
                        ForEach(incoming.prefix(8)) { alarm in
                            AlarmRow(store: store, alarm: alarm, mine: false)
                            if alarm.id != incoming.prefix(8).last?.id { Divider().overlay(Palette.line) }
                        }
                    }
                    .card(padding: 4)
                }

                if !outgoing.isEmpty {
                    SectionLabel("Alarms I set for \(store.partnerName)")
                    VStack(spacing: 0) {
                        ForEach(outgoing.prefix(8)) { alarm in
                            AlarmRow(store: store, alarm: alarm, mine: true)
                            if alarm.id != outgoing.prefix(8).last?.id { Divider().overlay(Palette.line) }
                        }
                    }
                    .card(padding: 4)
                }

                Text("Scheduled alarms are the most dependable: once \(store.partnerName)'s iPhone shows “Scheduled”, iOS itself will ring it, even on Silent, in a Focus, or with no signal. “Wake now” depends on the push reaching their phone.")
                    .font(.footnote).foregroundStyle(Palette.sub)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .onlyUsBackground()
        .sheet(isPresented: $scheduling) { ScheduleAlarmSheet(store: store) }
        .confirmationDialog("Wake \(store.partnerName) right now?", isPresented: $confirmWake, titleVisibility: .visible) {
            Button("Wake \(store.partnerName)") { wakeNow() }
        } message: {
            Text("Their iPhone will ring as soon as it gets the message.")
        }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onChange(of: store.openedAlarmID) { _, id in playOpened(id) }
        .onAppear { playOpened(store.openedAlarmID) }
    }

    private func playOpened(_ id: String?) {
        guard let id, let alarm = store.alarms.first(where: { $0.id == id }) else { return }
        store.openedAlarmID = nil
        Task { await store.playVoice(of: alarm) }
    }

    private func wakeNow() {
        sending = true
        Haptics.shared.love(.beauty)
        Task {
            defer { sending = false }
            do {
                try await store.createAlarm(fireAt: Date(), instant: true, label: "", sound: AlarmSound.sunrise.rawValue, voiceFile: nil)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private var wakeNowCard: some View {
        VStack(spacing: 18) {
            Button {
                confirmWake = true
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "bell.and.waves.left.and.right.fill").font(.system(size: 32))
                    Text(sending ? "Sending" : "Wake now").font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(width: 150, height: 150)
                .background(Palette.heart, in: Circle())
                .shadow(color: Palette.heartBottom.opacity(0.3), radius: 16, y: 10)
            }
            .buttonStyle(PressableStyle())
            .disabled(blockedReason != nil || sending)
            .opacity(blockedReason == nil ? 1 : 0.45)

            if let blockedReason {
                Text(blockedReason).font(.footnote).foregroundStyle(Palette.sub).multilineTextAlignment(.center)
            } else if let tracked {
                WakeTracker(alarm: tracked, partnerName: store.partnerName)
            } else {
                Text("Rings on \(store.partnerName)'s iPhone until they tap “I'm Awake”.")
                    .font(.footnote).foregroundStyle(Palette.sub).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .card(radius: 26, padding: 22)
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Let \(store.partnerName) wake you", systemImage: "alarm.waves.left.and.right.fill")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(AlarmService.isDenied
                 ? "Alarms are turned off for OnlyUs. Turn them on in Settings › Apps › OnlyUs so their alarms can ring through Silent."
                 : "Allow alarms so the ones \(store.partnerName) sets can ring on this iPhone, even on Silent or in a Focus.")
                .font(.footnote).foregroundStyle(Palette.sub)
            Button(AlarmService.isDenied ? "Open Settings" : "Allow alarms") {
                if AlarmService.isDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                } else {
                    Task { _ = await store.enableAlarms() }
                }
            }
            .buttonStyle(SoftButtonStyle())
        }
        .card()
    }
}

/// Sent → Delivered → Ringing → Awake, each step lit only when it truly happened.
struct WakeTracker: View {
    let alarm: WakeAlarm
    let partnerName: String

    private var step: Int {
        switch alarm.status {
        case .sent, .pushed, .noDevice, .pushFailed: return 0
        case .delivered: return 1
        case .scheduled, .ringing: return 2
        case .acknowledged: return 3
        default: return -1
        }
    }

    private var note: String {
        switch alarm.status {
        case .sent: return "Leaving your iPhone"
        case .pushed: return "Handed to Apple, waiting for \(partnerName)'s iPhone"
        case .delivered: return "Reached \(partnerName)'s iPhone"
        case .scheduled, .ringing: return "Ringing on \(partnerName)'s iPhone"
        case .acknowledged: return "\(partnerName) tapped I'm Awake" + (alarm.ackAt.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
        case .declined: return "\(partnerName) isn't accepting wake-ups right now"
        case .noDevice: return "\(partnerName)'s iPhone isn't registered for notifications yet"
        case .pushFailed: return "Apple couldn't deliver this one"
        case .failed: return alarm.failReason == "expired" ? "It arrived too late to ring" : "Their iPhone couldn't ring it"
        case .cancelled: return "Cancelled"
        default: return ""
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                ForEach(Array(["Sent", "Delivered", "Ringing", "Awake"].enumerated()), id: \.offset) { index, label in
                    VStack(spacing: 6) {
                        Circle()
                            .fill(index <= step ? Palette.accent : Color.clear)
                            .overlay(Circle().strokeBorder(Palette.accent, lineWidth: 1.5))
                            .frame(width: 12, height: 12)
                        Text(label)
                            .font(.system(size: 12, weight: index == step ? .semibold : .regular))
                            .foregroundStyle(index <= step ? Palette.ink : Palette.sub)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Text(note).font(.footnote).foregroundStyle(Palette.sub).multilineTextAlignment(.center)
        }
        .animation(.easeInOut(duration: 0.3), value: step)
    }
}

struct AlarmRow: View {
    @ObservedObject var store: CoupleStore
    let alarm: WakeAlarm
    let mine: Bool

    private var chip: String {
        if alarm.wasMissed { return "Missed" }
        if !mine, alarm.status == .delivered, !AlarmService.isAuthorized { return "Needs permission" }
        return alarm.status.label
    }

    private var detail: String {
        var parts: [String] = [alarm.instant ? "Wake now" : alarm.fireAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())]
        if !alarm.label.isEmpty { parts.append(alarm.label) }
        if alarm.sound == AlarmSound.voice { parts.append("voice message") }
        else if let sound = AlarmSound(rawValue: alarm.sound), !alarm.instant { parts.append(sound.title) }
        if alarm.status == .acknowledged, let at = alarm.ackAt {
            parts.append("awake at \(at.formatted(date: .omitted, time: .shortened))")
        }
        if alarm.wasMissed { parts.append(mine ? "their iPhone never armed it" : "this iPhone never armed it") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text((alarm.instant ? alarm.createdAt : alarm.fireAt).formatted(date: .omitted, time: .shortened))
                    .font(.display(26)).foregroundStyle(Palette.ink)
                Text(detail).font(.footnote).foregroundStyle(Palette.sub)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                StatusChip(text: chip, filled: alarm.isOpen && !alarm.wasMissed)
                HStack(spacing: 10) {
                    if alarm.voicePath != nil {
                        Button {
                            Task { await store.playVoice(of: alarm) }
                        } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 26)).foregroundStyle(Palette.accent)
                        }
                        .accessibilityLabel("Play voice message")
                    }
                    if mine, alarm.isOpen, !alarm.instant, !alarm.wasMissed {
                        Button("Cancel") { store.cancelAlarm(alarm) }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Palette.sub)
                            .frame(minWidth: 44, minHeight: 32)
                    } else if !mine, [.scheduled, .ringing].contains(alarm.status), alarm.fireAt < Date() {
                        Button("I'm awake") { store.acknowledge(alarm) }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Palette.accent)
                            .frame(minWidth: 44, minHeight: 32)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

// MARK: - Schedule sheet

struct ScheduleAlarmSheet: View {
    @ObservedObject var store: CoupleStore
    @ObservedObject private var audio = AudioService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var date = Calendar.current.date(byAdding: .hour, value: 8, to: Date()) ?? Date()
    @State private var label = ""
    @State private var sound = AlarmSound.sunrise.rawValue
    @State private var voice: (url: URL, duration: Double)?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Time", selection: $date, in: Date().addingTimeInterval(120)..., displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text("This is in your time. It rings at the same moment for \(store.partnerName), wherever they are.")
                }
                Section("Message on the alarm") {
                    TextField("Good morning, beautiful", text: $label)
                }
                Section {
                    ForEach(AlarmSound.allCases) { option in
                        soundRow(title: option.title, value: option.rawValue) {
                            audio.playingID == option.rawValue ? audio.stopPlayback() : audio.playBundled(option.rawValue)
                        }
                    }
                    soundRow(title: voice == nil ? "My voice message" : "My voice message · \(formatDuration(voice?.duration ?? 0))",
                             value: AlarmSound.voice) {
                        if let voice {
                            audio.playingID == "preview" ? audio.stopPlayback() : audio.play(url: voice.url, id: "preview")
                        }
                    }
                    if sound == AlarmSound.voice {
                        Button {
                            toggleRecording()
                        } label: {
                            Label(audio.isRecording ? "Stop · \(formatDuration(audio.recordSeconds))" : (voice == nil ? "Record (up to 29 seconds)" : "Record again"),
                                  systemImage: audio.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        }
                    }
                } header: {
                    Text("Sound")
                } footer: {
                    Text("A voice message is used as the alarm sound where iOS allows it, and always plays when they open the alarm. If iOS declines the custom sound, Sunrise rings instead.")
                }
            }
            .navigationTitle("Alarm for \(store.partnerName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") { save() }
                        .disabled(saving || audio.isRecording || (sound == AlarmSound.voice && voice == nil))
                }
            }
            .alert("Couldn't set the alarm", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }

    private func soundRow(title: String, value: String, preview: @escaping () -> Void) -> some View {
        HStack {
            Button {
                sound = value
                Haptics.shared.select()
            } label: {
                HStack {
                    Image(systemName: sound == value ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(sound == value ? Palette.accent : Palette.sub)
                    Text(title).foregroundStyle(Palette.ink)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            Button(action: preview) {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Palette.accent).frame(width: 44, height: 30)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Preview \(title)")
        }
    }

    private func toggleRecording() {
        if audio.isRecording {
            voice = audio.stopRecording()
        } else {
            Task {
                let ok = await audio.startRecording(format: .alarm, maxDuration: 29) {
                    voice = audio.stopRecording()
                }
                if !ok { error = "OnlyUs needs microphone access to record. You can turn it on in Settings." }
            }
        }
    }

    private func close() {
        if audio.isRecording { _ = audio.stopRecording() }
        audio.stopPlayback()
        dismiss()
    }

    private func save() {
        saving = true
        audio.stopPlayback()
        Task {
            defer { saving = false }
            do {
                try await store.createAlarm(fireAt: date, instant: false, label: label, sound: sound, voiceFile: voice?.url)
                Haptics.shared.success()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Ringing inside the app

/// Shown when a "wake now" arrives while the app is already open.
struct WakeRingView: View {
    @ObservedObject var store: CoupleStore
    let alarm: WakeAlarm
    @State private var player = RingPlayer()

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            PulseRings(size: 200, filled: true)
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: "bell.fill").font(.system(size: 72)).foregroundStyle(Palette.heart)
                    .symbolEffect(.bounce, options: .repeating)
                Text(alarm.label.isEmpty ? "\(store.partnerName) is waking you up" : alarm.label)
                    .font(.display(32)).multilineTextAlignment(.center).foregroundStyle(Palette.ink)
                Text("Wake up, sleeping beauty").font(.display(20)).italic().foregroundStyle(Palette.sub)
                Spacer()
                Button("I'm Awake") { store.acknowledge(alarm) }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(28)
        }
        .interactiveDismissDisabled()
        .onAppear { player.start() }
        .onDisappear { player.stop() }
    }
}

/// Loops the alarm sound, loud, regardless of the Silent switch.
final class RingPlayer {
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func start() {
        guard let url = Bundle.main.url(forResource: "alarm-sunrise", withExtension: "wav") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        player?.play()
        timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
            Task { @MainActor in Haptics.shared.love(.beauty) }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
    }
}

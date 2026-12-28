import AVFoundation
import SwiftUI

/// Plays bundled sounds and recordings, and records voice notes.
@MainActor
final class AudioService: NSObject, ObservableObject, AVAudioPlayerDelegate, AVAudioRecorderDelegate {
    static let shared = AudioService()

    @Published var playingID: String?
    @Published var isRecording = false
    @Published var recordSeconds: Double = 0

    private var player: AVAudioPlayer?
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var maxDuration: Double = 60
    private var onAutoStop: (() -> Void)?

    enum Format {
        /// Compact AAC for ordinary voice notes.
        case note
        /// Linear PCM WAV — the format iOS accepts for alarm / notification sounds.
        case alarm
    }

    // MARK: Playback

    /// Short interface sounds; respects the Silent switch.
    func playBundled(_ file: String, id: String? = nil) {
        let parts = file.split(separator: ".")
        guard parts.count == 2,
              let url = Bundle.main.url(forResource: String(parts[0]), withExtension: String(parts[1])) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        start(url: url, id: id ?? file)
    }

    /// Recordings the user chose to listen to; plays even on Silent.
    func play(url: URL, id: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        start(url: url, id: id)
    }

    private func start(url: URL, id: String) {
        player?.stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { playingID = nil; return }
        p.delegate = self
        player = p
        playingID = id
        p.play()
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        playingID = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playingID = nil }
    }

    // MARK: Recording

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    private static func scratchURL(_ format: Format) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-\(UUID().uuidString)")
            .appendingPathExtension(format == .alarm ? "wav" : "m4a")
    }

    /// Starts recording. Returns false if the microphone isn't available.
    func startRecording(format: Format, maxDuration: Double, onAutoStop: @escaping () -> Void) async -> Bool {
        guard await AudioService.requestMicrophone() else { return false }
        stopPlayback()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let settings: [String: Any]
            switch format {
            case .note:
                settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                            AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
            case .alarm:
                settings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 22_050,
                            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
            }
            let rec = try AVAudioRecorder(url: AudioService.scratchURL(format), settings: settings)
            rec.delegate = self
            guard rec.record(forDuration: maxDuration) else { return false }
            recorder = rec
            self.maxDuration = maxDuration
            self.onAutoStop = onAutoStop
            isRecording = true
            recordSeconds = 0
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let rec = self.recorder, rec.isRecording else { return }
                    self.recordSeconds = rec.currentTime
                }
            }
            return true
        } catch {
            return false
        }
    }

    /// Stops and returns the file and its length, or nil if it was too short.
    func stopRecording() -> (url: URL, duration: Double)? {
        guard let rec = recorder else { return nil }
        let duration = max(rec.currentTime, recordSeconds)
        rec.stop()
        timer?.invalidate()
        timer = nil
        recorder = nil
        isRecording = false
        onAutoStop = nil
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        guard duration >= 0.7 else {
            try? FileManager.default.removeItem(at: rec.url)
            return nil
        }
        return (rec.url, duration)
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        // Fires when the maximum length is reached while still recording.
        Task { @MainActor in
            if self.isRecording, let cb = self.onAutoStop {
                self.recordSeconds = self.maxDuration
                cb()
            }
        }
    }
}

func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

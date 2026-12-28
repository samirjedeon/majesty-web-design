import CoreHaptics
import UIKit

/// Custom Core Haptics patterns, one per interaction. Falls back to simple
/// impact feedback on hardware without a Taptic Engine.
@MainActor
final class Haptics {
    static let shared = Haptics()

    private var engine: CHHapticEngine?
    private let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    private init() { prepare() }

    private func prepare() {
        guard supported, engine == nil else { return }
        do {
            let engine = try CHHapticEngine()
            engine.isAutoShutdownEnabled = true
            engine.resetHandler = { [weak self] in
                Task { @MainActor in try? self?.engine?.start() }
            }
            self.engine = engine
        } catch {
            engine = nil
        }
    }

    /// (time, intensity, sharpness) transient taps, plus optional (time, duration, intensity) hums.
    private func play(taps: [(Double, Float, Float)], hums: [(Double, Double, Float)] = []) {
        guard supported else {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            return
        }
        prepare()
        var events: [CHHapticEvent] = taps.map { t in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: t.1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: t.2),
            ], relativeTime: t.0)
        }
        events += hums.map { h in
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: h.2),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.15),
            ], relativeTime: h.0, duration: h.1)
        }
        do {
            try engine?.start()
            let pattern = try CHHapticPattern(events: events, parameters: [])
            try engine?.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    // MARK: Patterns

    /// One "lub-dub".
    func heartbeat(strong: Bool = false) {
        let a: Float = strong ? 1.0 : 0.75
        play(taps: [(0, a, 0.25), (0.16, a * 0.7, 0.15)])
    }

    func tap() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    func select() { UISelectionFeedbackGenerator().selectionChanged() }
    func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }

    /// The swell when both hearts are held at once.
    func sync() {
        play(taps: [(0, 1, 0.3), (0.16, 0.8, 0.2), (0.6, 1, 0.5)], hums: [(0.2, 0.5, 0.45)])
    }

    func love(_ kind: LoveKind) {
        switch kind {
        case .thinking: // three light sparkles
            play(taps: [(0, 0.4, 0.9), (0.14, 0.55, 0.9), (0.3, 0.75, 0.9)])
        case .miss:     // a slow ache: two soft heartbeats
            play(taps: [(0, 0.7, 0.2), (0.18, 0.5, 0.1), (0.75, 0.6, 0.2), (0.93, 0.4, 0.1)])
        case .kiss:     // a quick peck and a flutter
            play(taps: [(0, 1, 0.8), (0.2, 0.35, 0.6), (0.28, 0.3, 0.6)])
        case .hug:      // a long, warm squeeze
            play(taps: [(0, 0.5, 0.1), (0.9, 0.7, 0.2)], hums: [(0.05, 0.8, 0.6)])
        case .beauty:   // bell: ding-ding … ding-ding
            play(taps: [(0, 1, 1), (0.12, 0.8, 1), (0.5, 1, 1), (0.62, 0.8, 1)])
        case .morning:  // rising warmth
            play(taps: [(0, 0.3, 0.4), (0.15, 0.5, 0.5), (0.3, 0.7, 0.6), (0.45, 1, 0.7)])
        case .night:    // settling down
            play(taps: [(0, 0.8, 0.3), (0.25, 0.55, 0.2), (0.55, 0.3, 0.1)], hums: [(0.6, 0.5, 0.2)])
        case .attention: // insistent triple knock, twice
            play(taps: [(0, 1, 0.7), (0.1, 1, 0.7), (0.2, 1, 0.7), (0.5, 1, 0.7), (0.6, 1, 0.7), (0.7, 1, 0.7)])
        }
    }
}

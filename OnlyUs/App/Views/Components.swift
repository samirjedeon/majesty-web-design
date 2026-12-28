import SwiftUI

/// The centrepiece: a heart with a real "lub-dub" rhythm.
struct BeatingHeart: View {
    var size: CGFloat = 160
    /// Faster, stronger beat while a heartbeat is being shared.
    var fast = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func scale(at date: Date, fast: Bool) -> CGFloat {
        let period = fast ? 0.86 : 1.3
        let p = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        func bump(_ center: Double) -> Double { exp(-pow((p - center) / 0.055, 2)) }
        let strength = fast ? 1.35 : 1.0
        return 1 + CGFloat((0.085 * bump(0.10) + 0.055 * bump(0.32)) * strength)
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            Image(systemName: "heart.fill")
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .foregroundStyle(Palette.heart)
                .shadow(color: Palette.heartBottom.opacity(0.35), radius: size * 0.12, y: size * 0.08)
                .scaleEffect(reduceMotion ? 1 : BeatingHeart.scale(at: context.date, fast: fast))
        }
        .accessibilityHidden(true)
    }
}

/// Rings that ripple outward from the heart.
struct PulseRings: View {
    var color: Color = Palette.heartTop
    var size: CGFloat = 160
    var filled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let p = (t / 1.72 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Group {
                        if filled {
                            Circle().fill(color.opacity(0.22))
                        } else {
                            Circle().strokeBorder(color, lineWidth: 1.5)
                        }
                    }
                    .frame(width: size, height: size)
                    .scaleEffect(0.7 + p * 1.5)
                    .opacity(reduceMotion ? 0.2 : (1 - p) * 0.6)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Shown only in the free preview build.
struct PreviewNote: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "eye")
            .font(.footnote)
            .foregroundStyle(Palette.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Palette.blush.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A small green dot + label shown when both people are in the app.
struct LivePill: View {
    let text: String
    var live = true
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(live ? Palette.live : Palette.sub.opacity(0.4)).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.sub)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Palette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
    }
}

// MARK: - Love animations

/// Each love button has its own motion: sparkles twinkle, kisses burst,
/// hugs close in, goodnights drift down like stars.
struct LoveBurst: View {
    let kind: LoveKind
    var duration: Double = 2.4
    var onDone: () -> Void = {}

    @State private var start = Date()
    @State private var iconIn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func rnd(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i * 127 + salt * 311) * 12.9898) * 43758.5453
        return x - floor(x)
    }

    private var particleSymbol: String {
        switch kind {
        case .thinking: return "sparkle"
        case .miss, .kiss, .hug, .attention: return "heart.fill"
        case .beauty: return "bell.fill"
        case .morning: return "sun.max.fill"
        case .night: return "star.fill"
        }
    }

    private var count: Int {
        switch kind {
        case .thinking, .night: return 26
        case .kiss, .attention: return 22
        default: return 18
        }
    }

    /// Position, scale, opacity and rotation of particle `i` at progress `p` (0…1).
    private func particle(_ i: Int, _ p: Double, in size: CGSize) -> (CGPoint, Double, Double, Double) {
        let r1 = LoveBurst.rnd(i, 1), r2 = LoveBurst.rnd(i, 2), r3 = LoveBurst.rnd(i, 3)
        let w = Double(size.width), h = Double(size.height)
        let cx = w / 2, cy = h * 0.42
        let ease = 1 - pow(1 - p, 3)
        let fade = sin(.pi * p)
        switch kind {
        case .thinking: // twinkle in place, one after another
            let local = min(max((p - r3 * 0.5) / 0.45, 0), 1)
            return (CGPoint(x: r1 * w, y: r2 * h * 0.8 + h * 0.05), 0.7 + r3 * 1.6, sin(.pi * local), local * 0.6)
        case .miss: // drift slowly upward, swaying
            let x = r1 * w + sin(p * 6 + Double(i)) * 14
            return (CGPoint(x: x, y: h * (1.08 - p * (0.75 + r2 * 0.5))), 0.9 + r3 * 1.5, fade, 0)
        case .kiss: // burst out from the centre
            let angle = r1 * 2 * .pi, dist = ease * (110 + r2 * 190)
            return (CGPoint(x: cx + cos(angle) * dist, y: cy + sin(angle) * dist), 0.8 + r3 * 1.4, 1 - p, 0)
        case .hug: // close in around the centre and hold
            let angle = Double(i) / Double(count) * 2 * .pi + p * 1.2, dist = 60 + (1 - ease) * 240
            let hold: Double = p > 0.8 ? (1 - p) * 5 : 1
            let opacity: Double = min(1, p * 3) * hold
            return (CGPoint(x: cx + cos(angle) * dist, y: cy + sin(angle) * dist), 1.2 + r3, opacity, 0)
        case .beauty: // bells swinging
            return (CGPoint(x: r1 * w, y: r2 * h * 0.55 + h * 0.08 + p * 20), 1.1 + r3 * 1.4, fade, sin(p * 26 + Double(i)) * 0.45)
        case .morning: // light rising and spreading from below
            let spread: Double = (Double(i) + r1) / Double(count)
            let angle: Double = -Double.pi * (0.12 + 0.76 * spread)
            let dist: Double = ease * h * (0.5 + r2 * 0.45)
            return (CGPoint(x: cx + cos(angle) * dist, y: h * 0.95 + sin(angle) * dist), 0.8 + r3 * 1.5, fade, p * 2)
        case .night: // stars settling down
            let twinkle: Double = 0.6 + 0.4 * sin(p * 20 + r1 * 6)
            return (CGPoint(x: r1 * w, y: -20 + p * h * (0.45 + r2 * 0.6)), 0.6 + r3 * 1.3, fade * twinkle, 0)
        case .attention: // insistent pulses near the centre
            let angle = r1 * 2 * .pi, dist = 50 + r2 * 150
            let pulse = abs(sin(p * 4 * .pi + r3 * 2))
            return (CGPoint(x: cx + cos(angle) * dist, y: cy + sin(angle) * dist), 0.7 + pulse * 1.6, fade * pulse, 0)
        }
    }

    var body: some View {
        ZStack {
            if !reduceMotion {
                TimelineView(.animation) { context in
                    Canvas { ctx, size in
                        let p = min(max(context.date.timeIntervalSince(start) / duration, 0), 1)
                        var symbol = ctx.resolve(Image(systemName: particleSymbol))
                        symbol.shading = .color(Palette.heartTop)
                        for i in 0..<count {
                            let (point, scale, opacity, rotation) = particle(i, p, in: size)
                            guard opacity > 0.01 else { continue }
                            var layer = ctx
                            layer.opacity = opacity
                            layer.translateBy(x: point.x, y: point.y)
                            layer.rotate(by: .radians(rotation))
                            layer.scaleBy(x: scale, y: scale)
                            layer.draw(symbol, at: .zero)
                        }
                    }
                }
                .ignoresSafeArea()
            }
            Image(systemName: kind.symbol)
                .font(.system(size: 92))
                .foregroundStyle(Palette.heart)
                .shadow(color: Palette.heartBottom.opacity(0.3), radius: 18, y: 10)
                .scaleEffect(iconIn ? 1 : 0.3)
                .opacity(iconIn ? 1 : 0)
                .offset(y: -40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            start = Date()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { iconIn = true }
            try? await Task.sleep(for: .seconds(duration - 0.45))
            withAnimation(.easeOut(duration: 0.4)) { iconIn = false }
            try? await Task.sleep(for: .seconds(0.45))
            onDone()
        }
        .accessibilityHidden(true)
    }
}

/// Full-screen moment when something arrives while the app is open.
struct IncomingLoveOverlay: View {
    let event: LoveEvent
    let fromName: String
    var onReply: ((LoveKind) -> Void)?
    var onDone: () -> Void

    private var message: String {
        if let kind = event.kind { return kind.received(from: fromName) }
        return "\(fromName) is sending you a heartbeat"
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            if let kind = event.kind {
                LoveBurst(kind: kind, duration: 3.6)
            } else {
                PulseRings(size: 180, filled: true)
                BeatingHeart(size: 120, fast: true).offset(y: -40)
            }
            VStack(spacing: 14) {
                Spacer()
                Text(message)
                    .font(.display(30))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.ink)
                Text(event.createdAt.shortStamp).font(.footnote).foregroundStyle(Palette.sub)
                if let kind = event.kind, let onReply {
                    Button("Send one back") { onReply(kind) }
                        .buttonStyle(PrimaryButtonStyle())
                        .padding(.top, 10)
                }
                Button("Close") { onDone() }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.sub)
                    .frame(minHeight: 44)
            }
            .padding(28)
            .padding(.bottom, 40)
        }
        .contentShape(Rectangle())
        .task {
            try? await Task.sleep(for: .seconds(7))
            onDone()
        }
        .accessibilityAddTraits(.isModal)
    }
}

import SwiftUI
import WidgetKit

// Colours are duplicated here (rather than shared with the app's Theme) so the
// widget extension stays tiny.
private enum W {
    static let burgundy = Color(red: 0.48, green: 0.12, blue: 0.20)
    static let rose = Color(red: 0.94, green: 0.68, blue: 0.73)
    static let cream = Color(red: 0.98, green: 0.96, blue: 0.93)
    static let blush = Color(red: 0.96, green: 0.89, blue: 0.89)
    static let wine = Color(red: 0.09, green: 0.04, blue: 0.06)
    static let wineWarm = Color(red: 0.17, green: 0.07, blue: 0.10)
    static let heart = LinearGradient(colors: [Color(red: 0.70, green: 0.23, blue: 0.33), Color(red: 0.43, green: 0.08, blue: 0.16)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct Provider: TimelineProvider {
    typealias Entry = SnapshotEntry

    func placeholder(in context: Context) -> Entry {
        var snap = WidgetSnapshot()
        snap.paired = true
        snap.myName = "You"
        snap.partnerName = "Your person"
        snap.meetDate = Date().addingTimeInterval(12 * 86_400)
        snap.lastText = "Thinking of you"
        snap.lastSymbol = "sparkles"
        snap.lastDate = Date()
        return Entry(date: Date(), snapshot: snap)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // One entry now and one at each of the next few midnights, so the
        // day count and "today's note" roll over without the app running.
        let snapshot = WidgetSnapshot.load()
        let cal = Calendar.current
        var entries = [Entry(date: Date(), snapshot: snapshot)]
        var day = cal.startOfDay(for: Date())
        for _ in 0..<4 {
            day = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            entries.append(Entry(date: day, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private extension View {
    func widgetBackdrop() -> some View {
        containerBackground(for: .widget) { WidgetBackdrop() }
    }
}

private struct WidgetBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(colors: scheme == .dark ? [W.wine, W.wineWarm] : [W.cream, W.blush], startPoint: .top, endPoint: .bottom)
    }
}

private struct PartnerPhoto: View {
    let name: String
    var size: CGFloat = 30
    var body: some View {
        ZStack {
            Circle().fill(W.rose.opacity(0.4))
            if let url = Shared.partnerAvatarURL, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFill().clipShape(Circle())
            } else {
                Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.45, weight: .regular, design: .serif))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Countdown

struct CountdownWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var days: Int? { entry.snapshot.daysUntilMeet(from: entry.date) }
    private var ink: Color { scheme == .dark ? W.cream : W.burgundy }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -2) {
                    Text(days.map(String.init) ?? "–").font(.system(size: 22, weight: .semibold, design: .serif)).minimumScaleFactor(0.6)
                    Image(systemName: "heart.fill").font(.system(size: 9))
                }
            }
        case .accessoryInline:
            if let days {
                Label(days == 0 ? "Together today" : "\(days) \(days == 1 ? "day" : "days") until \(entry.snapshot.partnerName)", systemImage: "heart.fill")
            } else {
                Label("OnlyUs", systemImage: "heart.fill")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(entry.snapshot.partnerName.isEmpty ? "OnlyUs" : entry.snapshot.partnerName, systemImage: "heart.fill")
                    .font(.headline).widgetAccentable()
                if let days {
                    Text(days == 0 ? "Together today" : "\(days) \(days == 1 ? "day" : "days") to go")
                    if !entry.snapshot.meetTitle.isEmpty { Text(entry.snapshot.meetTitle).foregroundStyle(.secondary) }
                } else {
                    Text("Set a date in OnlyUs").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    PartnerPhoto(name: entry.snapshot.partnerName)
                    Spacer()
                    Image(systemName: "heart.fill").foregroundStyle(W.heart)
                }
                Spacer(minLength: 0)
                if !entry.snapshot.paired {
                    Text("Open OnlyUs to connect").font(.system(size: 15, design: .serif)).foregroundStyle(ink)
                } else if let days {
                    Text(days == 0 ? "Today" : "\(days)")
                        .font(.system(size: days == 0 ? 34 : 46, weight: .regular, design: .serif))
                        .foregroundStyle(ink)
                        .minimumScaleFactor(0.5)
                    Text(days == 0 ? "you're together" : "\(days == 1 ? "day" : "days") until \(entry.snapshot.partnerName)")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(ink.opacity(0.75))
                        .lineLimit(2)
                } else {
                    Text("Set the day you'll see \(entry.snapshot.partnerName)")
                        .font(.system(size: 15, design: .serif)).foregroundStyle(ink)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OnlyUsCountdown", provider: Provider()) { entry in
            CountdownWidgetView(entry: entry).widgetBackdrop()
        }
        .configurationDisplayName("Until We're Together")
        .description("Counts down the days until you see each other.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Latest from your person

struct LatestWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? W.cream : W.burgundy }

    /// Today's note if there is one, otherwise the last thing they sent.
    private var headline: String {
        let s = entry.snapshot
        if let note = s.note, s.noteDay == DayKey.string(for: entry.date) { return "“\(note)”" }
        return s.lastText ?? (s.paired ? "Nothing new yet. Send \(s.partnerName) something." : "Open OnlyUs to connect")
    }

    private var footnote: String? {
        let s = entry.snapshot
        if s.note != nil, s.noteDay == DayKey.string(for: entry.date) { return "Today's note from \(s.partnerName)" }
        return s.lastDate.map { $0.formatted(.relative(presentation: .named)) }
    }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(entry.snapshot.partnerName.isEmpty ? "OnlyUs" : entry.snapshot.partnerName,
                      systemImage: entry.snapshot.lastSymbol ?? "heart.fill")
                    .font(.headline).widgetAccentable()
                Text(headline).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    PartnerPhoto(name: entry.snapshot.partnerName, size: 28)
                    Text(entry.snapshot.partnerName).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.opacity(0.75))
                    Spacer()
                    Image(systemName: entry.snapshot.lastSymbol ?? "heart.fill").foregroundStyle(W.heart)
                }
                Spacer(minLength: 0)
                Text(headline)
                    .font(.system(size: family == .systemMedium ? 19 : 16, design: .serif))
                    .italic()
                    .foregroundStyle(ink)
                    .lineLimit(family == .systemMedium ? 3 : 4)
                    .minimumScaleFactor(0.8)
                if let footnote {
                    Text(footnote).font(.system(size: 11, weight: .medium)).foregroundStyle(ink.opacity(0.7))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

struct LatestWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OnlyUsLatest", provider: Provider()) { entry in
            LatestWidgetView(entry: entry).widgetBackdrop()
        }
        .configurationDisplayName("From Your Person")
        .description("Today's note, or the last thing they sent you.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

@main
struct OnlyUsWidgetBundle: WidgetBundle {
    var body: some Widget {
        CountdownWidget()
        LatestWidget()
    }
}

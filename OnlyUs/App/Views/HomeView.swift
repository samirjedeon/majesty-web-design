import SwiftUI

struct HomeView: View {
    @ObservedObject var store: CoupleStore

    private var heartTitle: String {
        if store.bothHolding { return "Two hearts, one rhythm" }
        if store.holding { return "Sending your heartbeat" }
        if store.partnerHolding { return "\(store.partnerName) is holding their heart" }
        return "Press and hold"
    }

    private var heartSubtitle: String {
        if store.bothHolding { return "You're both holding on right now" }
        if store.holding {
            return store.partnerPresent ? "\(store.partnerName) feels each beat" : "\(store.partnerName) will be told you're here"
        }
        if store.partnerHolding { return "Hold yours to join them" }
        if store.partner?.allowHeartbeat == false { return "\(store.partnerName) has heartbeats turned off for now" }
        return "so \(store.partnerName) can feel your heartbeat"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                LivePill(
                    text: store.partnerPresent ? "\(store.partnerName) is here with you" : "\(store.partnerName) isn't in the app right now",
                    live: store.partnerPresent
                )
                .padding(.top, 8)

                if DemoMode.isPreviewBuild { PreviewNote(text: "Preview with sample data. Nothing here is sent anywhere.") }

                HStack(spacing: 14) {
                    Avatar(name: store.myName, path: store.avatarPath(store.me), version: store.myMember?.photoVersion ?? 0)
                    (Text(store.myName) + Text(" & ").italic().foregroundStyle(Palette.accent) + Text(store.partnerName))
                        .font(.display(32))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let partner = store.partner {
                        Avatar(name: partner.name, path: store.avatarPath(partner.uid), version: partner.photoVersion)
                    }
                }

                heart

                VStack(spacing: 4) {
                    Text(heartTitle).font(.display(21)).foregroundStyle(Palette.ink)
                    Text(heartSubtitle).font(.footnote).foregroundStyle(Palette.sub).multilineTextAlignment(.center)
                }
                .frame(minHeight: 48)
                .animation(.easeInOut(duration: 0.25), value: heartTitle)

                CountdownCard(store: store)
                DailyNoteCard(store: store)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .onlyUsBackground()
        .onDisappear { store.setHolding(false) }
    }

    private var heart: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Palette.blush, Palette.blush.opacity(0)], center: .center, startRadius: 10, endRadius: 120))
                .frame(width: 240, height: 240)
            if store.holding || store.partnerHolding {
                PulseRings(size: 150, filled: store.bothHolding)
            }
            if store.bothHolding {
                // Their heart, beating beside yours.
                BeatingHeart(size: 150, fast: true)
                    .opacity(0.55)
                    .offset(x: 38)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            BeatingHeart(size: 164, fast: store.holding || store.partnerHolding)
                .offset(x: store.bothHolding ? -22 : 0)
                .scaleEffect(store.holding ? 1.06 : 1)
        }
        .frame(height: 226)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .animation(.spring(response: 0.5, dampingFraction: 0.65), value: store.bothHolding)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: store.holding)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in store.setHolding(true) }
                .onEnded { _ in store.setHolding(false) }
        )
        .accessibilityElement()
        .accessibilityLabel("Heart")
        .accessibilityHint("Press and hold to send your heartbeat")
        .accessibilityAddTraits(.isButton)
    }
}

struct CountdownCard: View {
    @ObservedObject var store: CoupleStore
    @State private var editing = false

    var body: some View {
        Button {
            editing = true
        } label: {
            HStack(spacing: 16) {
                if let date = store.couple?.meetDate, let days = daysUntil(date) {
                    Text("\(days)")
                        .font(.display(46))
                        .foregroundStyle(Palette.accent)
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(days == 0 ? "Today's the day" : (days == 1 ? "day until we're together" : "days until we're together"))
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text(subtitle(date)).font(.footnote).foregroundStyle(Palette.sub)
                    }
                } else {
                    Image(systemName: "calendar.badge.plus").font(.system(size: 26)).foregroundStyle(Palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("When do you see each other next?")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text("Set a date and count down together").font(.footnote).foregroundStyle(Palette.sub)
                    }
                }
                Spacer(minLength: 0)
            }
            .card()
        }
        .buttonStyle(PressableStyle())
        .sheet(isPresented: $editing) { CountdownEditor(store: store) }
    }

    private func daysUntil(_ date: Date) -> Int? {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: store.now), to: cal.startOfDay(for: date)).day ?? 0
        return days >= 0 ? days : nil
    }

    private func subtitle(_ date: Date) -> String {
        let day = date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let title = store.couple?.meetTitle ?? ""
        return title.isEmpty ? day : "\(title) · \(day)"
    }
}

struct CountdownEditor: View {
    @ObservedObject var store: CoupleStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(7 * 86_400)
    @State private var title = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("The day") {
                    DatePicker("Date", selection: $date, in: Date()..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                Section("What's happening") {
                    TextField("e.g. Flight lands at 6", text: $title)
                }
                if store.couple?.meetDate != nil {
                    Section {
                        Button("Remove countdown", role: .destructive) {
                            store.setCountdown(date: nil, title: "")
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Countdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.setCountdown(date: Calendar.current.startOfDay(for: date).addingTimeInterval(12 * 3600), title: title)
                        Haptics.shared.success()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let existing = store.couple?.meetDate, existing > Date() { date = existing }
                title = store.couple?.meetTitle ?? ""
            }
        }
    }
}

/// Today's note from your person — or a gentle line from the app when they
/// haven't written one (clearly labelled as such).
struct DailyNoteCard: View {
    @ObservedObject var store: CoupleStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let note = store.todayNoteFromPartner {
                SectionLabel("Today's note from \(store.partnerName)")
                Text(note.text).font(.display(19)).italic().foregroundStyle(Palette.ink)
            } else {
                SectionLabel("For today")
                Text(BuiltInNotes.line(for: store.now, partner: store.partnerName))
                    .font(.display(19)).italic().foregroundStyle(Palette.ink)
            }
        }
        .card()
    }
}

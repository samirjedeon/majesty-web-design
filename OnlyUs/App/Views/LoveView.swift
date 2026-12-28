import SwiftUI

struct LoveView: View {
    @ObservedObject var store: CoupleStore
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var lastSent: LoveEvent? {
        store.events.first { $0.from == store.me && $0.type == "love" }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ScreenTitle(title: "For \(store.partnerName)", subtitle: "One tap. They feel it wherever they are.")
                    .padding(.top, 8)

                if store.partner?.isPaused == true {
                    Label("\(store.partnerName) has paused notifications for now. What you send will wait quietly in your history.",
                          systemImage: "moon.zzz.fill")
                        .font(.footnote).foregroundStyle(Palette.sub).card(padding: 14)
                }

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(LoveKind.allCases) { kind in
                        Button {
                            store.sendLove(kind)
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Image(systemName: kind.symbol)
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundStyle(Palette.accent)
                                    .frame(width: 42, height: 42)
                                    .background(Palette.blush, in: Circle())
                                Spacer(minLength: 10)
                                Text(kind.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Palette.ink)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                            .card(padding: 16)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }

                if let last = lastSent, let kind = last.kind {
                    HStack {
                        Image(systemName: kind.symbol).foregroundStyle(Palette.accent)
                        Text(kind.sentText).font(.footnote).foregroundStyle(Palette.ink)
                        Spacer()
                        Text("\(last.status.label) · \(last.createdAt.shortStamp)").font(.footnote).foregroundStyle(Palette.sub)
                    }
                    .card(padding: 14)
                    .animation(.easeInOut, value: last.status)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .onlyUsBackground()
    }
}

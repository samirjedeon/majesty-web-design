import AuthenticationServices
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var session: Session

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            switch session.phase {
            case .loading:
                BeatingHeart(size: 96)
            case .signedOut:
                WelcomeView()
            case .needsName:
                NameView()
            case .unpaired:
                PairView()
            case .waiting:
                WaitingView()
            case .paired:
                if let store = session.store {
                    PairedRoot(store: store)
                } else {
                    BeatingHeart(size: 96)
                }
            }
        }
        .animation(.easeInOut(duration: 0.35), value: session.phase)
        .alert("Something went wrong", isPresented: Binding(
            get: { session.errorMessage != nil },
            set: { if !$0 { session.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.errorMessage ?? "")
        }
    }
}

/// Paired, but possibly still waiting for the second person.
private struct PairedRoot: View {
    @ObservedObject var store: CoupleStore

    var body: some View {
        if store.couple == nil {
            BeatingHeart(size: 96)
        } else if store.isComplete {
            MainTabs(store: store)
        } else {
            InviteView(store: store)
        }
    }
}

// MARK: - Welcome

struct WelcomeView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            BeatingHeart(size: 132)
            VStack(spacing: 10) {
                Text("OnlyUs").font(.display(48)).foregroundStyle(Palette.ink)
                Text("A private little world\nfor exactly two people.")
                    .font(.display(20)).italic()
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.sub)
            }
            Spacer()
            SignInWithAppleButton(.continue) { request in
                session.prepareAppleRequest(request)
            } onCompletion: { result in
                session.completeAppleSignIn(result)
            }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
            .frame(height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .disabled(session.busy)

            Text("Your name, photos and messages are only ever visible to the one person you connect with.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.sub)
        }
        .padding(28)
    }
}

// MARK: - Name

struct NameView: View {
    @EnvironmentObject private var session: Session
    @State private var name = UserDefaults.standard.string(forKey: "profile.suggestedName") ?? ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer()
            ScreenTitle(title: "What should they call you?", subtitle: "This is the name your person will see.")
            TextField("Your first name", text: $name)
                .font(.display(26))
                .textContentType(.givenName)
                .submitLabel(.done)
                .focused($focused)
                .card()
            Button("Continue") {
                Task { await session.saveName(name) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
            Button("Sign out") { session.signOut() }
                .font(.footnote).foregroundStyle(Palette.sub)
                .frame(maxWidth: .infinity)
        }
        .padding(28)
        .onAppear { focused = true }
    }
}

// MARK: - Pair

struct PairView: View {
    @EnvironmentObject private var session: Session
    @State private var code = ""

    private var cleanCode: String {
        String(code.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                BeatingHeart(size: 84).padding(.top, 36)
                ScreenTitle(title: "Hello, \(session.name)", subtitle: "OnlyUs connects exactly two people. Start by inviting your person, or enter the code they sent you.")

                VStack(alignment: .leading, spacing: 14) {
                    Text("Invite your person").font(.display(22)).foregroundStyle(Palette.ink)
                    Text("You'll get a private code to send. Nobody joins until you approve them.")
                        .font(.subheadline).foregroundStyle(Palette.sub)
                    Button("Create our invitation") {
                        Task { await session.createInvitation() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                .card()

                VStack(alignment: .leading, spacing: 14) {
                    Text("I have a code").font(.display(22)).foregroundStyle(Palette.ink)
                    TextField("8-character code", text: $code)
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(Palette.blush.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Button("Ask to connect") {
                        Task { await session.requestJoin(code: cleanCode) }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(cleanCode.count != 8)
                    .opacity(cleanCode.count == 8 ? 1 : 0.5)
                }
                .card()

                Button("Sign out") { session.signOut() }
                    .font(.footnote).foregroundStyle(Palette.sub)
            }
            .padding(24)
        }
        .disabled(session.busy)
        .onAppear { if !session.prefilledCode.isEmpty { code = session.prefilledCode } }
        .onChange(of: session.prefilledCode) { _, new in if !new.isEmpty { code = new } }
    }
}

// MARK: - Waiting for approval (joiner)

struct WaitingView: View {
    @EnvironmentObject private var session: Session

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            BeatingHeart(size: 110)
            Text(session.waitingFor.isEmpty ? "Waiting for them to accept" : "Waiting for \(session.waitingFor)")
                .font(.display(28)).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
            Text("They've been asked to confirm it's really you. This screen will open up the moment they accept.")
                .font(.subheadline).foregroundStyle(Palette.sub).multilineTextAlignment(.center)
            Spacer()
            Button("Cancel request") { Task { await session.cancelJoin() } }
                .buttonStyle(SoftButtonStyle())
                .disabled(session.busy)
        }
        .padding(28)
        .task { await session.requestNotificationPermission() }
    }
}

// MARK: - Invitation (creator)

struct InviteView: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var store: CoupleStore
    @State private var confirmCancel = false

    var body: some View {
        let code = store.couple?.inviteCode ?? ""
        ScrollView {
            VStack(spacing: 22) {
                BeatingHeart(size: 84).padding(.top, 36)

                if let pending = store.couple?.pendingName {
                    ScreenTitle(title: "\(pending) wants to connect", subtitle: "Only accept if this is the person you invited. Once you accept, the invitation closes for good.")
                    Button("Accept \(pending)") { Task { await session.respondToJoin(accept: true) } }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("That's not them") { Task { await session.respondToJoin(accept: false) } }
                        .buttonStyle(SoftButtonStyle())
                } else {
                    ScreenTitle(title: "Your invitation", subtitle: "Send this code to your person. It works once, for one person, and you approve them before anything is shared.")
                    Text(code)
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .kerning(4)
                        .foregroundStyle(Palette.accent)
                        .frame(maxWidth: .infinity)
                        .card(padding: 26)
                        .textSelection(.enabled)
                    ShareLink(item: Session.inviteMessage(code: code, from: session.name)) {
                        Label("Send the invitation", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Text("Waiting for them to enter the code…")
                        .font(.footnote).foregroundStyle(Palette.sub)
                }

                Button("Cancel this invitation") { confirmCancel = true }
                    .font(.footnote).foregroundStyle(Palette.sub).padding(.top, 8)
            }
            .padding(24)
        }
        .disabled(session.busy)
        .task { await session.requestNotificationPermission() }
        .confirmationDialog("Cancel this invitation?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel invitation", role: .destructive) { Task { await session.disconnect() } }
        }
    }
}

// MARK: - Main tabs

struct MainTabs: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var store: CoupleStore

    var body: some View {
        TabView(selection: $session.selectedTab) {
            Tab("Home", systemImage: "heart.fill", value: AppTab.home) { HomeView(store: store) }
            Tab("Love", systemImage: "paperplane.fill", value: AppTab.love) { LoveView(store: store) }
            Tab("Wake", systemImage: "alarm.fill", value: AppTab.wake) { WakeView(store: store) }
            Tab("Us", systemImage: "photo.on.rectangle.angled", value: AppTab.us) { UsView(store: store) }
        }
        .overlay {
            if let event = store.incoming {
                IncomingLoveOverlay(event: event, fromName: store.partnerName, onReply: { kind in
                    store.finishIncoming()
                    store.sendLove(kind)
                }) { store.finishIncoming() }
                    .transition(.opacity)
                    .id(event.id)
            } else if let kind = store.outgoing {
                LoveBurst(kind: kind) { store.outgoing = nil }
                    .allowsHitTesting(false)
                    .id(kind.rawValue)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: store.incoming?.id)
        .fullScreenCover(item: $store.ringing) { alarm in
            WakeRingView(store: store, alarm: alarm)
        }
        .onChange(of: session.selectedTab) { _, _ in Haptics.shared.select() }
        .onAppear { if store.isDemo { store.setActive(true) } }
        .task {
            await session.requestNotificationPermission()
        }
    }
}

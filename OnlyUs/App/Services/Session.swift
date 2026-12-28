import AuthenticationServices
import CryptoKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import SwiftUI
import UserNotifications
import WidgetKit

enum AppTab: Hashable { case home, love, wake, us }

/// Who is signed in and whether they are connected to their person.
@MainActor
final class Session: ObservableObject {
    static let shared = Session()

    enum Phase: Equatable { case loading, signedOut, needsName, unpaired, waiting, paired }

    @Published var phase: Phase = .loading
    @Published var uid: String?
    @Published var name = ""
    @Published var store: CoupleStore?
    @Published var selectedTab: AppTab = .home
    @Published var prefilledCode = ""
    @Published var waitingFor = UserDefaults.standard.string(forKey: "pairing.waitingFor") ?? ""
    @Published var busy = false
    @Published var errorMessage: String?

    private var authHandle: AuthStateDidChangeListenerHandle?
    private var userListener: ListenerRegistration?
    private var fcmToken: String?
    private var currentNonce: String?
    private lazy var functions = Functions.functions()

    private init() {
        if DemoMode.isOn {
            uid = "me"
            name = "Samir"
            store = DemoMode.makeStore()
            selectedTab = DemoMode.tab
            phase = .paired
            return
        }
        FirebaseBoot.ensure()
        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in self?.authChanged(user) }
        }
    }

    private var userRef: DocumentReference? {
        uid.map { Firestore.firestore().collection("users").document($0) }
    }

    // MARK: Auth state

    private func authChanged(_ user: User?) {
        userListener?.remove()
        userListener = nil
        guard let user else {
            uid = nil
            name = ""
            dropStore()
            phase = .signedOut
            return
        }
        uid = user.uid
        userListener = Firestore.firestore().collection("users").document(user.uid)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor in self?.userChanged(snap) }
            }
    }

    private func userChanged(_ snap: DocumentSnapshot?) {
        guard let snap, let uid else { return }
        let data = snap.data() ?? [:]
        name = data.str("name")
        let coupleId = data.optStr("coupleId")
        let pending = data.optStr("pendingCoupleId")

        if let coupleId {
            if store?.cid != coupleId {
                dropStore()
                Shared.defaults.set(coupleId, forKey: AlarmSync.coupleKey)
                let s = CoupleStore(cid: coupleId, me: uid)
                store = s
                s.start()
            }
            phase = .paired
        } else {
            dropStore()
            if name.isEmpty { phase = .needsName } else if pending != nil { phase = .waiting } else { phase = .unpaired }
        }
        syncDevice()
    }

    private func dropStore() {
        guard store != nil else {
            return
        }
        store?.stop()
        store = nil
        Shared.defaults.removeObject(forKey: AlarmSync.coupleKey)
        WidgetSnapshot().save()
        WidgetCenter.shared.reloadAllTimelines()
        MediaCache.clear()
    }

    // MARK: Sign in with Apple

    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Session.randomNonce()
        currentNonce = nonce
        request.requestedScopes = [.fullName]
        request.nonce = Session.sha256(nonce)
    }

    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { errorMessage = error.localizedDescription }
        case .success(let auth):
            guard let apple = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = apple.identityToken,
                  let token = String(data: tokenData, encoding: .utf8),
                  let nonce = currentNonce else {
                errorMessage = "Apple didn't return a sign-in token. Please try again."
                return
            }
            let suggested = apple.fullName?.givenName
            let credential = OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce, fullName: apple.fullName)
            busy = true
            Task {
                defer { busy = false }
                do {
                    _ = try await Auth.auth().signIn(with: credential)
                    if let suggested, !suggested.isEmpty { UserDefaults.standard.set(suggested, forKey: "profile.suggestedName") }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func signOut() {
        guard !DemoMode.isOn else { return }
        let ref = userRef
        store?.setActive(false)
        Task {
            try? await ref?.updateData(["fcmToken": FieldValue.delete()])
            try? Auth.auth().signOut()
        }
    }

    private static func randomNonce(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Profile & device

    func saveName(_ newName: String) async {
        guard !DemoMode.isOn else { return }
        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !trimmed.isEmpty, let userRef else { return }
        do {
            try await userRef.setData(["name": trimmed, "tz": TimeZone.current.identifier,
                                       "updatedAt": FieldValue.serverTimestamp()], merge: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateFCMToken(_ token: String?) {
        fcmToken = token
        syncDevice()
    }

    /// Keeps this phone's push token and time zone on the server.
    private func syncDevice() {
        guard let userRef, let fcmToken, !name.isEmpty else { return }
        userRef.setData(["fcmToken": fcmToken, "tz": TimeZone.current.identifier,
                         "updatedAt": FieldValue.serverTimestamp()], merge: true)
    }

    func requestNotificationPermission() async {
        guard !DemoMode.isOn else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        UIApplication.shared.registerForRemoteNotifications()
    }

    // MARK: Pairing (all enforced by Cloud Functions)

    private func call(_ function: String, _ data: [String: Any] = [:]) async throws -> [String: Any] {
        let result = try await functions.httpsCallable(function).call(data)
        return result.data as? [String: Any] ?? [:]
    }

    private func run(_ work: @escaping () async throws -> Void) async {
        guard !DemoMode.isOn else { return }
        busy = true
        defer { busy = false }
        do { try await work() } catch { errorMessage = error.localizedDescription }
    }

    func createInvitation() async {
        await run { _ = try await self.call("createCouple", ["name": self.name]) }
    }

    func requestJoin(code: String) async {
        await run {
            let result = try await self.call("requestJoin", ["code": code, "name": self.name])
            self.waitingFor = result["creatorName"] as? String ?? ""
            UserDefaults.standard.set(self.waitingFor, forKey: "pairing.waitingFor")
            self.prefilledCode = ""
        }
    }

    func cancelJoin() async {
        await run { _ = try await self.call("cancelJoin") }
    }

    func respondToJoin(accept: Bool) async {
        await run { _ = try await self.call("respondJoin", ["accept": accept]) }
    }

    /// Ends the connection and permanently deletes everything shared in it.
    func disconnect() async {
        store?.cancelAllLocalAlarms()
        await run { _ = try await self.call("leaveCouple") }
    }

    // MARK: Links

    /// onlyus://join?code=ABCD2345
    func handle(url: URL) {
        guard url.scheme == "onlyus", url.host == "join",
              let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "code" })?.value else { return }
        prefilledCode = code.uppercased()
    }

    static func inviteMessage(code: String, from name: String) -> String {
        "\(name) made something just for the two of you. Open OnlyUs and enter this code: \(code)\n\nonlyus://join?code=\(code)"
    }
}

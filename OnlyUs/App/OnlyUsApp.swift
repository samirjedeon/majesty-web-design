import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

@main
struct OnlyUsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var session = Session.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .tint(Palette.accent)
                .onOpenURL { session.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            session.store?.setActive(phase == .active)
            if phase == .active {
                UNUserNotificationCenter.current().setBadgeCount(0)
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if DemoMode.isOn { return true }
        FirebaseBoot.ensure()
        UNUserNotificationCenter.current().delegate = self
        Messaging.messaging().delegate = self
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task { @MainActor in Session.shared.updateFCMToken(fcmToken) }
    }

    /// Pushes that arrive while the app is in the background (or closed but
    /// still launchable by iOS) land here. This is where a remote alarm gets
    /// armed without her touching the phone.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        if DemoMode.isOn { return .noData }
        await BackgroundSync.handle(userInfo)
        return .newData
    }

    // Foreground presentation.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let type = notification.request.content.userInfo["type"] as? String ?? ""
        switch type {
        case "love", "heartbeat", "alarm":
            return [] // the app plays its own full-screen moment instead
        default:
            return [.banner, .sound, .list]
        }
    }

    // Tapping a notification opens the matching tab.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let type = response.notification.request.content.userInfo["type"] as? String ?? ""
        await MainActor.run {
            switch type {
            case "alarm", "awake", "alarm_status", "alarm_cancel": Session.shared.selectedTab = .wake
            case "voice", "photo", "note": Session.shared.selectedTab = .us
            default: Session.shared.selectedTab = .home
            }
        }
    }
}

/// Work done when a push wakes the app without any UI.
@MainActor
enum BackgroundSync {
    static func handle(_ userInfo: [AnyHashable: Any]) async {
        FirebaseBoot.ensure()
        guard let type = userInfo["type"] as? String,
              let cid = userInfo["cid"] as? String,
              let id = userInfo["id"] as? String,
              let me = Auth.auth().currentUser?.uid else { return }
        let root = Firestore.firestore().collection("couples").document(cid)
        let appActive = UIApplication.shared.applicationState == .active

        switch type {
        case "alarm":
            guard let snap = try? await root.collection("alarms").document(id).getDocument(),
                  let data = snap.data() else { return }
            let alarm = WakeAlarm(id: id, data: data)
            guard alarm.to == me else { return }
            if appActive, Session.shared.store != nil {
                Session.shared.store?.reconcileAlarms() // the open app handles it
                return
            }
            let fromName = ((try? await root.collection("members").document(alarm.from).getDocument())?.data()?["name"] as? String) ?? "Your person"
            _ = await AlarmArming.process(alarm, cid: cid, fromName: fromName, appActive: false)

        case "alarm_cancel":
            AlarmService.cancel(id: id)

        case "love", "heartbeat", "voice", "photo", "note":
            // Confirm delivery (the notification extension normally beats us to it).
            let ref = root.collection("events").document(id)
            if !appActive, let snap = try? await ref.getDocument(),
               let status = snap.data()?["status"] as? String, status == "sent" || status == "pushed" {
                try? await ref.updateData(["status": "delivered", "deliveredAt": FieldValue.serverTimestamp()])
            }
            if type == "love", let kind = LoveKind(rawValue: userInfo["kind"] as? String ?? "") {
                var snap = WidgetSnapshot.load()
                let name = snap.partnerName.isEmpty ? "Your person" : snap.partnerName
                snap.lastText = kind.received(from: name)
                snap.lastSymbol = kind.symbol
                snap.lastDate = Date()
                snap.save()
                WidgetCenter.shared.reloadAllTimelines()
            }

        default:
            break
        }
    }
}

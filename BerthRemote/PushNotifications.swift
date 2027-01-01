import UIKit
import UserNotifications
import WidgetKit

final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        _ = RemoteMacs.shared.liveActivities
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        RemoteMacs.shared.pushToken = deviceToken.map { String(format: "%02x", $0) }.joined()
    }

    func application(_: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        Self.updateWidget(from: userInfo) ? .newData : .noData
    }

    static func updateWidget(from userInfo: [AnyHashable: Any]) -> Bool {
        guard let sessionID = userInfo["sessionID"] as? String,
              let status = userInfo["status"] as? String,
              let title = (userInfo["aps"] as? [String: Any]).flatMap({ $0["alert"] as? [String: Any] })?["title"] as? String
        else { return false }

        let current = WidgetSnapshot.load() ?? WidgetSnapshot(needsYou: [])
        let updated = current.applying(pushStatus: status, sessionID: sessionID, title: title)
        guard updated != current else { return false }

        updated.save()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
        return true
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        guard let sessionID = notification.request.content.userInfo["sessionID"] as? String, sessionID == UserDefaults.standard.string(forKey: "remoteSession") else { return [.banner, .list] }

        return []
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        Self.open(sessionID: userInfo["sessionID"] as? String, status: userInfo["status"] as? String)
    }

    static func open(sessionID: String?, status: String?) {
        guard let sessionID, status != "test" else { return }

        RemoteMacs.shared.openedSessionID = sessionID
    }
}

#if DEBUG
func runSnapshotPushTap() async {
    guard let file = UserDefaults.standard.string(forKey: "snapshotPushPayload"),
          let data = await Task.detached(operation: { try? Data(contentsOf: URL(filePath: file)) }).value,
          let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let sessionID = payload["sessionID"] as? String
    else { return }

    PushDelegate.open(sessionID: sessionID, status: payload["status"] as? String)
    print("snapshotPushPayload opened \(sessionID), widget updated \(PushDelegate.updateWidget(from: payload))")
}
#endif

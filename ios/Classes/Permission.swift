import UIKit
import UserNotifications

/// Notification permission as the channel names it: granted, denied, provisional, not_determined.
enum Permission {
  static func name(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "granted"
    case .denied: return "denied"
    case .provisional: return "provisional"
    case .notDetermined: return "not_determined"
    default:
      if #available(iOS 14.0, *), status == .ephemeral { return "granted" }
      return "not_determined"
    }
  }

  static func canRequest(_ status: UNAuthorizationStatus) -> Bool {
    status == .notDetermined || status == .provisional
  }

  static func current(_ completion: @escaping (UNAuthorizationStatus) -> Void) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      DispatchQueue.main.async { completion(settings.authorizationStatus) }
    }
  }

  /// Shows the system prompt when it can still appear, or opens Settings when denied and asked to.
  /// Calls back on the main thread with the status after the prompt.
  static func request(
    provisional: Bool,
    fallbackToSettings: Bool,
    completion: @escaping (UNAuthorizationStatus) -> Void
  ) {
    current { status in
      if status == .denied {
        if fallbackToSettings { openSettings() }
        completion(status)
        return
      }
      guard canRequest(status) else {
        completion(status)
        return
      }
      var options: UNAuthorizationOptions = [.alert, .badge, .sound]
      if provisional { options.insert(.provisional) }
      UNUserNotificationCenter.current().requestAuthorization(options: options) { _, _ in
        current(completion)
      }
    }
  }

  private static func openSettings() {
    let link: String
    if #available(iOS 16.0, *) {
      link = UIApplication.openNotificationSettingsURLString
    } else {
      link = UIApplication.openSettingsURLString
    }
    guard let url = URL(string: link) else { return }
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
  }
}

import Flutter
import UIKit
import UserNotifications

/// Native side of the `signalpost_flutter` channels described in CHANNEL.md.
public class SignalpostFlutterPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, UNUserNotificationCenterDelegate {
  private static let tokenKey = "signalpost_flutter.apns_token"

  private let presenter = ForegroundPresenter()
  private var sink: FlutterEventSink?
  private var buffered: [[String: Any]] = []
  private var lastPermission: String?
  /// The app's own notification delegate, if it had one; it keeps notifications from other senders.
  private weak var previousDelegate: UNUserNotificationCenterDelegate?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = SignalpostFlutterPlugin()
    let methods = FlutterMethodChannel(name: "signalpost_flutter", binaryMessenger: registrar.messenger())
    let events = FlutterEventChannel(name: "signalpost_flutter/events", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: methods)
    events.setStreamHandler(instance)
    registrar.addApplicationDelegate(instance)

    let center = UNUserNotificationCenter.current()
    // FlutterAppDelegate hands notification callbacks back to plugins, so forwarding to it would loop.
    if let existing = center.delegate, !(existing is FlutterAppDelegate) {
      instance.previousDelegate = existing
    }
    center.delegate = instance

    NotificationCenter.default.addObserver(
      instance,
      selector: #selector(appDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
  }

  // MARK: Method channel

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "initialize":
      Permission.current { status in
        let permission = Permission.name(status)
        self.lastPermission = permission
        result(DeviceInfo.map(permission: permission, token: UserDefaults.standard.string(forKey: Self.tokenKey)))
        UIApplication.shared.registerForRemoteNotifications()
      }
    case "getPermission":
      Permission.current { result(Permission.name($0)) }
    case "requestPermission":
      Permission.request(
        provisional: args["provisional"] as? Bool ?? false,
        fallbackToSettings: args["fallbackToSettings"] as? Bool ?? false
      ) { status in
        let permission = Permission.name(status)
        self.publishPermission(permission)
        result(permission)
      }
    case "canRequestPermission":
      Permission.current { result(Permission.canRequest($0)) }
    case "completeForegroundDisplay":
      if let handle = args["handle"] as? String {
        presenter.complete(handle: handle, display: args["display"] as? Bool ?? true)
      }
      result(nil)
    case "displayNotification":
      if let handle = args["handle"] as? String {
        presenter.display(handle: handle)
      }
      result(nil)
    case "clearAll":
      clearAll()
      result(nil)
    case "removeNotification", "removeGroupedNotifications":
      result(nil)
    case "setReceiptTarget":
      SignalpostReceipts.saveTarget(call.arguments as? [String: Any])
      result(nil)
    case "openUrl":
      guard let url = args["url"] as? String else { return result(false) }
      UrlOpener.open(url, inApp: args["inApp"] as? Bool ?? false) { result($0) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func clearAll() {
    let center = UNUserNotificationCenter.current()
    center.removeAllDeliveredNotifications()
    SignalpostBadge.store(0)
    if #available(iOS 16.0, *) {
      center.setBadgeCount(0, withCompletionHandler: nil)
    } else {
      UIApplication.shared.applicationIconBadgeNumber = 0
    }
  }

  // MARK: Event channel

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    let queued = buffered
    buffered.removeAll()
    queued.forEach { events($0) }
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  /// Sends an event to Dart, or keeps it until Dart listens.
  private func emit(_ event: [String: Any]) {
    if let sink = sink {
      sink(event)
    } else {
      buffered.append(event)
    }
  }

  private func publishPermission(_ permission: String) {
    let previous = lastPermission
    lastPermission = permission
    if let previous = previous, previous != permission {
      emit(["type": "permission", "permission": permission])
    }
  }

  @objc private func appDidBecomeActive() {
    Permission.current { self.publishPermission(Permission.name($0)) }
  }

  private static func payload(_ userInfo: [AnyHashable: Any]) -> [String: Any] {
    ["format": "apns", "userInfo": userInfo]
  }

  private static func isOurs(_ userInfo: [AnyHashable: Any]) -> Bool {
    userInfo["signalpost_notification_id"] != nil
  }

  // MARK: Application delegate

  public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    UserDefaults.standard.set(token, forKey: Self.tokenKey)
    emit(["type": "token", "token": token])
  }

  public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    NSLog("Signalpost: APNs registration failed: %@", error.localizedDescription)
  }

  public func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) -> Bool {
    // A visible push in the foreground also reaches willPresent, which sends `foreground` instead.
    if Self.isOurs(userInfo) { SignalpostReceipts.post(userInfo: userInfo) }
    let aps = userInfo["aps"] as? [String: Any]
    let visible = aps?["alert"] != nil
    if !(visible && application.applicationState == .active) {
      emit(["type": "received", "payload": Self.payload(userInfo)])
    }
    completionHandler(.noData)
    return true
  }

  // MARK: Notification center delegate

  public func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    DispatchQueue.main.async {
      if self.presenter.presentReposted(notification, complete: completionHandler) { return }
      let userInfo = notification.request.content.userInfo
      if Self.isOurs(userInfo) { SignalpostReceipts.post(userInfo: userInfo) }
      if !Self.isOurs(userInfo),
        self.previousDelegate?.userNotificationCenter?(
          center, willPresent: notification, withCompletionHandler: completionHandler) != nil
      {
        return
      }
      guard self.sink != nil else {
        completionHandler(ForegroundPresenter.showOptions)
        return
      }
      let handle = self.presenter.hold(notification, complete: completionHandler)
      self.emit(["type": "foreground", "handle": handle, "payload": Self.payload(userInfo)])
    }
  }

  public func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      let userInfo = response.notification.request.content.userInfo
      if !Self.isOurs(userInfo),
        self.previousDelegate?.userNotificationCenter?(
          center, didReceive: response, withCompletionHandler: completionHandler) != nil
      {
        return
      }
      let action = response.actionIdentifier
      let actionId: Any = action == UNNotificationDefaultActionIdentifier ? NSNull() : action
      self.emit(["type": "click", "payload": Self.payload(userInfo), "actionId": actionId])
      completionHandler()
    }
  }
}

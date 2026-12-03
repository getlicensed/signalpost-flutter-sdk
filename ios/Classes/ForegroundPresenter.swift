import UserNotifications

/// Holds foreground notifications while Dart decides whether to show them.
/// Every method runs on the main thread.
final class ForegroundPresenter {
  static let timeout: TimeInterval = 25

  private struct Pending {
    let content: UNNotificationContent
    let complete: (UNNotificationPresentationOptions) -> Void
  }

  private var pending: [String: Pending] = [:]
  private var heldBack: [String: UNNotificationContent] = [:]
  /// Identifiers of local notifications posted by `display`, shown without asking Dart again.
  private var reposted: Set<String> = []

  static var showOptions: UNNotificationPresentationOptions {
    if #available(iOS 14.0, *) {
      return [.banner, .list, .sound, .badge]
    }
    return [.alert, .sound, .badge]
  }

  /// True when this is a notification `display` posted; it is shown at once.
  func presentReposted(_ notification: UNNotification, complete: (UNNotificationPresentationOptions) -> Void) -> Bool {
    guard reposted.remove(notification.request.identifier) != nil else { return false }
    complete(Self.showOptions)
    return true
  }

  /// Starts waiting for Dart and returns the handle to send with the `foreground` event.
  func hold(_ notification: UNNotification, complete: @escaping (UNNotificationPresentationOptions) -> Void) -> String {
    let handle = UUID().uuidString
    pending[handle] = Pending(content: notification.request.content, complete: complete)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
      self?.complete(handle: handle, display: true)
    }
    return handle
  }

  func complete(handle: String, display: Bool) {
    guard let entry = pending.removeValue(forKey: handle) else { return }
    if display {
      entry.complete(Self.showOptions)
    } else {
      heldBack[handle] = entry.content
      entry.complete([])
    }
  }

  func display(handle: String) {
    guard let content = heldBack.removeValue(forKey: handle) else { return }
    reposted.insert(handle)
    let request = UNNotificationRequest(identifier: handle, content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { [weak self] error in
      guard error != nil else { return }
      DispatchQueue.main.async { self?.reposted.remove(handle) }
    }
  }
}

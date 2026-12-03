import Foundation
import UserNotifications

/// Notification Service Extension base class for Signalpost pushes.
/// It attaches `image_url` and turns `signalpost_buttons` into a notification category.
/// Subclass it in the app's extension target; see NotificationService.swift.
open class SignalpostNotificationService: UNNotificationServiceExtension {
  struct Button: Equatable {
    let id: String
    let text: String
  }

  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 20
    return URLSession(configuration: config)
  }()

  private let lock = NSLock()
  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var content: UNMutableNotificationContent?
  private var download: URLSessionDownloadTask?

  open override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      contentHandler(request.content)
      return
    }
    locked {
      self.contentHandler = contentHandler
      self.content = content
    }

    let userInfo = content.userInfo
    let group = DispatchGroup()

    let buttons = Self.buttons(from: userInfo["signalpost_buttons"])
    if !buttons.isEmpty {
      group.enter()
      Self.registerCategory(for: buttons) { identifier in
        self.locked { content.categoryIdentifier = identifier }
        group.leave()
      }
    }

    if let link = userInfo["image_url"] as? String, let url = URL(string: link),
      let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
    {
      group.enter()
      let task = Self.session.downloadTask(with: url) { location, response, _ in
        defer { group.leave() }
        guard let location = location, let attachment = Self.attachment(at: location, response: response) else { return }
        self.locked { content.attachments = [attachment] }
      }
      locked { download = task }
      task.resume()
    }

    group.notify(queue: .main) { self.deliver() }
  }

  open override func serviceExtensionTimeWillExpire() {
    locked { download }?.cancel()
    deliver()
  }

  /// Hands the content to the system once, whichever of completion and expiry comes first.
  private func deliver() {
    let pending: (((UNNotificationContent) -> Void), UNNotificationContent)? = locked {
      defer { contentHandler = nil }
      guard let handler = contentHandler, let content = content else { return nil }
      return (handler, content)
    }
    guard let (handler, content) = pending else { return }
    handler(content)
  }

  private func locked<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  /// Reads `signalpost_buttons` as a JSON string or an array of `{id, text}`, keeping at most 3.
  static func buttons(from raw: Any?) -> [Button] {
    var items = raw as? [Any]
    if let text = raw as? String, let data = text.data(using: .utf8) {
      items = (try? JSONSerialization.jsonObject(with: data)) as? [Any]
    }
    let buttons = (items ?? []).compactMap { item -> Button? in
      guard let fields = item as? [String: Any],
        let id = fields["id"] as? String, !id.isEmpty,
        let text = fields["text"] as? String, !text.isEmpty
      else { return nil }
      return Button(id: id, text: text)
    }
    return Array(buttons.prefix(3))
  }

  /// A stable name for a set of buttons, so the same buttons reuse one category across pushes.
  static func categoryIdentifier(for buttons: [Button]) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in buttons.map({ "\($0.id)\u{1F}\($0.text)" }).joined(separator: "\u{1E}").utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x100_0000_01b3
    }
    return "signalpost_" + String(hash, radix: 16)
  }

  private static func registerCategory(for buttons: [Button], completion: @escaping (String) -> Void) {
    let identifier = categoryIdentifier(for: buttons)
    let center = UNUserNotificationCenter.current()
    center.getNotificationCategories { existing in
      if existing.contains(where: { $0.identifier == identifier }) {
        completion(identifier)
        return
      }
      let actions = buttons.map { UNNotificationAction(identifier: $0.id, title: $0.text, options: [.foreground]) }
      let category = UNNotificationCategory(identifier: identifier, actions: actions, intentIdentifiers: [], options: [])
      center.setNotificationCategories(existing.union([category]))
      // Setting categories is applied asynchronously; reading them back waits until it has landed.
      center.getNotificationCategories { _ in completion(identifier) }
    }
  }

  private static func attachment(at location: URL, response: URLResponse?) -> UNNotificationAttachment? {
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
    let ext = fileExtension(mimeType: response?.mimeType) ?? response?.url?.pathExtension.nilIfEmpty ?? "jpg"
    let destination = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(ext)
    do {
      try FileManager.default.moveItem(at: location, to: destination)
      return try UNNotificationAttachment(identifier: "image", url: destination, options: nil)
    } catch {
      return nil
    }
  }

  private static func fileExtension(mimeType: String?) -> String? {
    switch mimeType?.lowercased() {
    case "image/jpeg", "image/jpg": return "jpg"
    case "image/png": return "png"
    case "image/gif": return "gif"
    case "video/mp4": return "mp4"
    case "audio/mpeg": return "mp3"
    default: return nil
    }
  }
}

private extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}

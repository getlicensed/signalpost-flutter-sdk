import Foundation

/// Posts `POST /v1/events/received` once per Signalpost push. The plugin stores the target in the App Group's
/// defaults, so the Notification Service Extension, a separate process, can read it. Without the App Group the
/// extension finds no target and posts nothing; the app still posts for pushes it sees itself.
public enum SignalpostReceipts {
  static let targetKey = "signalpost.receipt_target"
  static let receivedKey = "signalpost.received"
  static let capacity = 200

  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 10
    config.timeoutIntervalForResource = 15
    return URLSession(configuration: config)
  }()

  private static let lock = NSLock()

  /// `SignalpostAppGroup` from Info.plist, else `group.<app bundle id>.signalpost`. In an extension the app bundle
  /// id is the extension's without its last component.
  static func appGroup(bundle: Bundle = .main) -> String? {
    if let name = bundle.object(forInfoDictionaryKey: "SignalpostAppGroup") as? String, !name.isEmpty {
      return name
    }
    guard var id = bundle.bundleIdentifier else { return nil }
    if bundle.bundleURL.pathExtension == "appex", let dot = id.lastIndex(of: ".") {
      id = String(id[..<dot])
    }
    return "group.\(id).signalpost"
  }

  static var defaults: UserDefaults? = appGroup().flatMap { UserDefaults(suiteName: $0) }

  /// Stores the target from Dart's `setReceiptTarget`; nil clears it.
  public static func saveTarget(_ target: [String: Any]?) {
    guard let defaults = defaults else { return }
    if let target = target,
      let apiUrl = target["apiUrl"] as? String,
      let clientKey = target["clientKey"] as? String,
      let deviceId = target["deviceId"] as? String
    {
      defaults.set(["apiUrl": apiUrl, "clientKey": clientKey, "deviceId": deviceId], forKey: targetKey)
    } else {
      defaults.removeObject(forKey: targetKey)
    }
  }

  /// Posts the receipt for `userInfo` and calls `completion` when done, at once when there is nothing to send.
  /// Never throws and never retries.
  public static func post(userInfo: [AnyHashable: Any], completion: @escaping () -> Void = {}) {
    guard let notificationId = userInfo["signalpost_notification_id"] as? String,
      let defaults = defaults,
      let target = defaults.dictionary(forKey: targetKey) as? [String: String],
      let apiUrl = target["apiUrl"], let clientKey = target["clientKey"], let deviceId = target["deviceId"],
      let url = URL(string: apiUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/events/received"),
      claim(notificationId, in: defaults)
    else {
      completion()
      return
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let body: [String: String] = [
      "notification_id": notificationId,
      "device_id": deviceId,
      "received_at": formatter.string(from: Date()),
    ]
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(clientKey)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)
    session.dataTask(with: request) { _, response, error in
      if let error = error {
        NSLog("Signalpost: received receipt failed: %@", error.localizedDescription)
      } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        NSLog("Signalpost: received receipt answered HTTP %d", http.statusCode)
      }
      completion()
    }.resume()
  }

  /// Records `id` and returns true the first time it is seen; remembers the latest `capacity` ids.
  static func claim(_ id: String, in defaults: UserDefaults) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    var seen = defaults.stringArray(forKey: receivedKey) ?? []
    if seen.contains(id) { return false }
    seen.append(id)
    defaults.set(Array(seen.suffix(capacity)), forKey: receivedKey)
    return true
  }
}

/// Applies `ios.badge_type: increase`. APNs cannot increment a badge, so the server sends the top-level integer
/// `signalpost_badge_increment` and the Notification Service Extension adds it to a count kept in the App Group's
/// defaults. A push with `aps.badge` and the app's `clearAll` overwrite that count, so increments start from them.
public enum SignalpostBadge {
  static let countKey = "signalpost.badge"
  static let incrementKey = "signalpost_badge_increment"

  private static let lock = NSLock()

  /// Records the badge a push sets, or returns the badge an increment push should show (0 or more).
  /// Returns nil, leaving the badge as sent, for other pushes and when there is no App Group.
  static func apply(userInfo: [AnyHashable: Any], defaults: UserDefaults? = SignalpostReceipts.defaults) -> Int? {
    guard let defaults = defaults else { return nil }
    if let set = (userInfo["aps"] as? [String: Any])?["badge"] as? Int {
      store(set, in: defaults)
      return nil
    }
    guard let increment = userInfo[incrementKey] as? Int else { return nil }
    lock.lock()
    defer { lock.unlock() }
    let badge = max(0, defaults.integer(forKey: countKey) + increment)
    defaults.set(badge, forKey: countKey)
    return badge
  }

  /// Records a badge the app set, so the next increment starts from it.
  public static func store(_ badge: Int) {
    store(badge, in: SignalpostReceipts.defaults)
  }

  static func store(_ badge: Int, in defaults: UserDefaults?) {
    lock.lock()
    defer { lock.unlock() }
    defaults?.set(max(0, badge), forKey: countKey)
  }
}

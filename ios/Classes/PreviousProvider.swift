import Foundation

/// Reads the push subscription id the previous push SDK left on this install, so the first registration
/// can claim the device imported under that id. Read-only. Not verified on a device; the layout comes
/// from the OneSignal iOS SDK 5.x source: the string OSUD_PUSH_SUBSCRIPTION_ID in the App Group suite
/// (Info.plist OneSignal_app_groups_key, else group.<bundle id>.onesignal), then in UserDefaults.standard
/// (an app without an App Group), then the subscription_id
/// field of onesignal_identity.json in that group's container or in Application Support.
enum PreviousProvider {
  static func subscriptionId() -> String? {
    let group = Bundle.main.object(forInfoDictionaryKey: "OneSignal_app_groups_key") as? String
      ?? Bundle.main.bundleIdentifier.map { "group.\($0).onesignal" }
    // An app without an App Group keeps the SDK's defaults in UserDefaults.standard instead.
    let suites = [group.flatMap { UserDefaults(suiteName: $0) }, UserDefaults.standard]
    for case let defaults? in suites {
      if let id = defaults.string(forKey: "OSUD_PUSH_SUBSCRIPTION_ID"), usable(id) {
        return id
      }
    }
    var files: [URL] = []
    if let group = group, let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
      files.append(dir.appendingPathComponent("onesignal_identity.json"))
    }
    if let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
      files.append(dir.appendingPathComponent("onesignal_identity.json"))
    }
    for file in files {
      guard let data = try? Data(contentsOf: file),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let id = obj["subscription_id"] as? String, usable(id) else { continue }
      return id
    }
    return nil
  }

  // Ids starting with "local-" were never confirmed by the provider's server, so no export holds them.
  private static func usable(_ id: String) -> Bool {
    !id.isEmpty && id.count <= 128 && !id.hasPrefix("local-")
  }
}

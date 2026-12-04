import UIKit

enum DeviceInfo {
  static func map(permission: String, token: String?) -> [String: Any] {
    [
      "platform": "ios",
      "provider": "apns",
      "osVersion": UIDevice.current.systemVersion,
      "deviceModel": modelIdentifier(),
      "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
      "language": Locale.preferredLanguages.first ?? "en",
      "timezone": TimeZone.current.identifier,
      "country": country() ?? NSNull(),
      "permission": permission,
      "token": token ?? NSNull(),
      "legacyId": PreviousProvider.subscriptionId() ?? NSNull(),
    ]
  }

  /// The hardware identifier such as iPhone15,2. The simulator reports its host CPU, so read the simulated model instead.
  private static func modelIdentifier() -> String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
      return simulated
    }
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
  }

  private static func country() -> String? {
    let code: String?
    if #available(iOS 16.0, *) {
      code = Locale.current.region?.identifier
    } else {
      code = Locale.current.regionCode
    }
    guard let code = code, code.count == 2, code.allSatisfy({ $0.isLetter }) else { return nil }
    return code.uppercased()
  }
}

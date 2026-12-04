import SafariServices
import UIKit

/// Opens the links of in-app message buttons.
enum UrlOpener {
  /// An http(s) page with `inApp` opens in a Safari view over the app. Anything else goes to
  /// `UIApplication.open`, which needs no `LSApplicationQueriesSchemes` entry for custom schemes.
  /// Schemes that run code or read local data; the server and the Dart side refuse the same list.
  static let deniedSchemes: Set<String> = [
    "javascript", "data", "file", "content", "intent", "vbscript", "blob", "about", "chrome",
  ]

  static func open(_ string: String, inApp: Bool, completion: @escaping (Bool) -> Void) {
    guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
      !deniedSchemes.contains(scheme)
    else { return completion(false) }
    let web = url.scheme == "http" || url.scheme == "https"
    if inApp && web, let top = topViewController() {
      top.present(SFSafariViewController(url: url), animated: true)
      return completion(true)
    }
    UIApplication.shared.open(url, options: [:], completionHandler: completion)
  }

  private static func topViewController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first { $0.isKeyWindow }
    var top = window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}

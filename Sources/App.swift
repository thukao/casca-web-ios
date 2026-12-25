// The app: one window with a web page that comes inside it (`www/`), at an address of its own.
// It knows nothing about what the page does; `shell.json` says the scheme, the colours and the
// page's security policy.
//
// SPDX-License-Identifier: MIT
import UIKit

struct Config {
    /// The page's address is `<scheme>://localhost/`: `localhost` makes it a secure page
    /// (camera, WebCodecs and workers ask for one).
    var scheme = "shell"
    /// The Content-Security-Policy sent with every HTML file.
    var policy = ""
    var dark = UIColor.black
    var light = UIColor.white
    /// Shows the page in Safari's developer tools.
    var inspectable = false
    /// Lets the page write `Documents/report.json` (only the test's bundle turns it on).
    var report = false

    static func read() -> Config {
        var c = Config()
        guard let data = try? Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("shell.json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return c }
        if let v = obj["scheme"] as? String, !v.isEmpty { c.scheme = v }
        if let v = obj["policy"] as? String { c.policy = v }
        if let v = obj["dark"] as? String, let color = UIColor(hex: v) { c.dark = color }
        if let v = obj["light"] as? String, let color = UIColor(hex: v) { c.light = color }
        if let v = obj["inspectable"] as? Bool { c.inspectable = v }
        if let v = obj["report"] as? Bool { c.report = v }
        return c
    }
}

extension UIColor {
    convenience init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

@main
final class App: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }
}

/// Named in Info.plist: newer systems don't open an app without scenes.
@objc(ShellScene)
final class ShellScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = Screen(config: Config.read())
        window.makeKeyAndVisible()
        self.window = window
    }
}

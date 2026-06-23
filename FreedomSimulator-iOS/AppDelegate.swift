import UIKit

@main
class IosAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        print("🚀 Freedom Simulator (iOS) started")
        window = UIWindow(frame: UIScreen.main.bounds)
        // New SwiftUI main screen; it provides its own navigation chrome.
        window?.rootViewController = MainSimulatorHostingController()
        window?.makeKeyAndVisible()
        return true
    }
}

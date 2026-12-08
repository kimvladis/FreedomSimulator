import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        // New SwiftUI main screen; it provides its own navigation chrome.
        window.rootViewController = MainSimulatorHostingController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

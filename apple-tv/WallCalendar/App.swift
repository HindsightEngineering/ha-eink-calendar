import SwiftUI
import UIKit

/// Wall Calendar for Apple TV: the same calendar the iPad page shows, drawn
/// natively because tvOS has no web view for apps to use.
///
/// It's a UIKit app on the outside so that `CalendarWindow` can see every
/// press of the remote. SwiftUI only reports presses to the focused view, and
/// the slideshow needs to know about all of them: to tell when nobody has
/// touched the remote, and to keep the press that wakes the screen from also
/// clicking whatever is behind the photo.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let model = AppModel()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = CalendarWindow(windowScene: scene)
        window.model = model
        // The TV may be set to a light appearance. This app is dark on
        // purpose: a bright page left on all day is hard on an OLED.
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: RootView().environment(model))
        window.makeKeyAndVisible()
        self.window = window
    }

    func sceneDidBecomeActive(_ scene: UIScene) { model.start() }
    func sceneDidEnterBackground(_ scene: UIScene) { model.stop() }
}

final class CalendarWindow: UIWindow {
    weak var model: AppModel?
    /// The rest of the press or swipe that woke the screen is ignored too.
    private var ignoringUntil = Date.distantPast

    override func sendEvent(_ event: UIEvent) {
        if event.type == .presses || event.type == .touches {
            if model?.pressed() == true { ignoringUntil = Date().addingTimeInterval(0.6) }
            if Date() < ignoringUntil { return }
        }
        super.sendEvent(event)
    }
}

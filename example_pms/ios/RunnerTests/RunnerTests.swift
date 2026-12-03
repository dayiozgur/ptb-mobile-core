import Flutter
import UIKit
import XCTest

// Hosted in Runner.app (TEST_HOST): the app is really launched on the simulator before these
// run, so a crash during launch fails the whole test action (Xcode Cloud "Test - iOS").
class RunnerTests: XCTestCase {

  // Launch smoke: the UIScene life cycle connected a window scene and Flutter's view controller
  // is its root (Info.plist UIApplicationSceneManifest + FlutterSceneDelegate + Main.storyboard).
  // Fails if the app comes up without a scene/window, e.g. a broken scene manifest.
  func testAppLaunchesWithFlutterView() {
    let deadline = Date().addingTimeInterval(30)
    var found = false
    while !found && Date() < deadline {
      found = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .contains { scene in
          scene.windows.contains { $0.rootViewController is FlutterViewController }
        }
      if !found {
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
      }
    }
    XCTAssertTrue(found, "no window scene with a FlutterViewController root within 30 s of launch")
  }

}

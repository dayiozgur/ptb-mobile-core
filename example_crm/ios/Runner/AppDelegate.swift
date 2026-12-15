import Flutter
import UIKit
import UserNotifications

// UIScene life cycle (zorunlu: iOS 27 SDK / Xcode 27 ile derlenen UIKit uygulaması
// sahne yaşam döngüsünü benimsemezse AÇILMAZ). Sahne, Info.plist'teki
// UIApplicationSceneManifest + FlutterSceneDelegate ile kurulur; motor ve pencere
// didFinishLaunching'de henüz YOKTUR → eklenti kaydı ve uygulama kanalları
// didInitializeImplicitFlutterEngine içinde yapılır.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var apnsChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Bildirim tap/foreground olaylarını yakalamak için delegate ol. Açılış bitmeden
    // atanmalıdır, bu yüzden burada kalır (sahne bağlanmasını beklemez).
    UNUserNotificationCenter.current().delegate = self

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // APNs push köprüsü — Firebase YOK. Dart 'ptb/apns' kanalından
    // registerForRemoteNotifications tetiklenir; token geri gönderilir.
    let channel = FlutterMethodChannel(
      name: "ptb/apns",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    apnsChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "register":
        guard let self = self else {
          result(false)
          return
        }
        self.requestPushAuthorization { granted in
          // İzin yanıtı arka plan kuyruğunda gelir → kayıt ve Dart yanıtı ana kuyrukta.
          DispatchQueue.main.async {
            if granted {
              UIApplication.shared.registerForRemoteNotifications()
            }
            result(granted)
          }
        }
      case "setBadge":
        // App-icon rozetini güncelle (okunmamış sayısı). 0 → rozet kaybolur.
        let count = (call.arguments as? [String: Any])?["count"] as? Int ?? 0
        DispatchQueue.main.async {
          if #available(iOS 16.0, *) {
            UNUserNotificationCenter.current().setBadgeCount(count)
          } else {
            UIApplication.shared.applicationIconBadgeNumber = count
          }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func requestPushAuthorization(_ completion: @escaping (Bool) -> Void) {
    UNUserNotificationCenter.current().requestAuthorization(
      options: [.alert, .badge, .sound]) { granted, _ in
      completion(granted)
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    let bundleId = Bundle.main.bundleIdentifier ?? ""
    apnsChannel?.invokeMethod("onToken", arguments: ["token": token, "bundleId": bundleId])
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    apnsChannel?.invokeMethod("onError", arguments: error.localizedDescription)
  }

  // Uygulama ÖN PLANDAYKEN push gelince banner+ses göster (yoksa sessiz düşer).
  // completionHandler TAM BİR KEZ çağrılır: super'e iletilmez, çünkü local
  // notifications eklentisi kendi bildirimleri için aynı handler'ı ikinci kez çağırır.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list, .badge, .sound])
    } else {
      completionHandler([.alert, .badge, .sound])
    }
  }

  // Bildirime TIKLANINCA → payload'ı (route/entityId/type) Dart'a ilet (deep-link).
  // Local notifications eklentisinin de işleyebilmesi için super çağrılır.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    var payload: [String: Any] = [:]
    for (key, value) in userInfo {
      if let k = key as? String { payload[k] = value }
    }
    apnsChannel?.invokeMethod("onNotificationTap", arguments: payload)
    super.userNotificationCenter(center, didReceive: response,
                                 withCompletionHandler: completionHandler)
  }
}

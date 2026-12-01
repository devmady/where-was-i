import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets the daily reading reminder show while the app is open.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    keepOutOfBackups()
    // The database is created after launch, so check again whenever the app
    // goes to the background. That is before the system makes any backup.
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.keepOutOfBackups()
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  // Where Was I? never backs anything up by itself. The reader makes a backup
  // in the app, only when they want one. So the folders that hold the books
  // and the cover pictures are kept out of iCloud and computer backups.
  private func keepOutOfBackups() {
    let fileManager = FileManager.default
    let places: [FileManager.SearchPathDirectory] = [.documentDirectory, .applicationSupportDirectory]
    for place in places {
      guard let folder = fileManager.urls(for: place, in: .userDomainMask).first else { continue }
      excludeFromBackup(folder)
      let items = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
      for item in items {
        excludeFromBackup(item)
      }
    }
  }

  private func excludeFromBackup(_ url: URL) {
    var target = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? target.setResourceValues(values)
  }
}

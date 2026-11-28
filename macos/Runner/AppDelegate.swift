import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override init() {
    super.init()
    // The database is created after launch, so check again whenever the app
    // stops being the active one.
    let center = NotificationCenter.default
    center.addObserver(
      forName: NSApplication.didFinishLaunchingNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.keepOutOfBackups()
    }
    center.addObserver(
      forName: NSApplication.didResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.keepOutOfBackups()
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  // Where Was I? never backs anything up by itself. The reader makes a backup
  // in the app, only when they want one. So the folders that hold the books
  // and the cover pictures are kept out of Time Machine backups.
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

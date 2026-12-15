#if canImport(Sparkle)
import Sparkle
import SwiftUI

@MainActor final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
  @Published private(set) var canCheck = false
  @Published private(set) var daily = false
  @Published private(set) var automatic = false
  @Published private(set) var lastCheck: Date?
  private var controller: SPUStandardUpdaterController?
  private weak var studio: Studio?

  func start(_ studio: Studio) {
    guard controller == nil, !CommandLine.arguments.contains("--self-test") else { return }
    self.studio = studio
    let controller = SPUStandardUpdaterController(
      startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    self.controller = controller
    controller.startUpdater()
    let updater = controller.updater
    updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$daily)
    updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automatic)
    updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
  }

  func setDaily(_ enabled: Bool) {
    if !enabled { setAutomatic(false) }
    controller?.updater.automaticallyChecksForUpdates = enabled
  }

  func setAutomatic(_ enabled: Bool) {
    controller?.updater.automaticallyDownloadsUpdates = enabled
  }

  func check() {
    guard canCheck else { return }
    controller?.checkForUpdates(nil)
  }

  func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
    guard let studio else { return false }
    // A download may finish after the user has started editing or analysing.
    if studio.canRestartForUpdate { return true }
    let alert = NSAlert()
    alert.messageText = "Guitar Lessons will stay open."
    alert.informativeText = "Finish your work and quit Guitar Lessons to complete the update."
    alert.runModal()
    return false
  }
}

struct UpdatePreferences: View {
  @EnvironmentObject var updates: AppUpdates
  @EnvironmentObject var studio: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Software updates").font(.headline)
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
          Text(version).foregroundStyle(Color.dim)
        }
        Spacer()
        Button("Check for Updates…") {
          studio.panel = nil
          updates.check()
        }.disabled(!updates.canCheck)
      }
      Toggle("Check daily while Guitar Lessons is open",
             isOn: Binding(get: { updates.daily }, set: updates.setDaily))
      Toggle("Download updates automatically and install when I quit",
             isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
        .disabled(!updates.daily)
      if let date = updates.lastCheck {
        Text("Last check · " + date.formatted(date: .abbreviated, time: .shortened))
          .font(.caption).foregroundStyle(Color.dim)
      }
    }
  }
}
#endif

extension Studio {
  var canRestartForUpdate: Bool {
    !playing && !creating && panel == nil && !TabFolders.shared.busy
      && !queue.jobs.contains(where: \.pending)
  }
}

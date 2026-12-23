import AppKit
import Sparkle

final class Updates: NSObject, SPUUpdaterDelegate {
    nonisolated static let feed = Env.test ? ProcessInfo.processInfo.environment["BRIDGE_FEED_URL"] : nil
    static let enabled = Env.test ? feed != nil : Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
    static let quiet: TimeInterval = Env.test ? 1 : 300

    private(set) var install: (() -> Void)?
    private(set) var version: String?
    var onReady: () -> Void = {}
    lazy var controller = SPUStandardUpdaterController(startingUpdater: Self.enabled, updaterDelegate: self, userDriverDelegate: nil)

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? { Self.feed }

    nonisolated func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !Env.test }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        install = immediateInstallHandler
        version = item.versionString
        onReady()
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        install = nil
        version = nil
        Model.remember(nil, "updatedHidden")
        onReady()
    }
}

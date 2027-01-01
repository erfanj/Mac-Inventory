import Combine
import Observation
import Sparkle

/// Keeps the app up to date. Sparkle does the work: it looks for a new version, checks that it really comes from the
/// maker of the app, and installs it once the app quits.
@MainActor @Observable
final class Updates {
    /// Missing if there's no key to check updates with, such as in an app that someone has built from the source code.
    static let shared = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") == nil ? nil : Updates()

    private(set) var canCheck = false

    /// If this is off, the app only looks for a new version when it's told to.
    var isAutomatic: Bool {
        didSet {
            controller.updater.automaticallyChecksForUpdates = isAutomatic
            controller.updater.automaticallyDownloadsUpdates = isAutomatic
        }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observer: AnyCancellable?

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        isAutomatic =
            controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates
        observer = controller.updater.publisher(for: \.canCheckForUpdates).sink { [weak self] canCheck in
            MainActor.assumeIsolated { self?.canCheck = canCheck }
        }
    }

    func check() { controller.checkForUpdates(nil) }
}

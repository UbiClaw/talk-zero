import AppKit
import Combine
import Sparkle
import AppUpdates

struct ReleaseConfiguration {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    static let published = Bundle.main.object(forInfoDictionaryKey: "AKPublished") as? Bool ?? false
    static var releasesURL: URL { PublicReleaseLinks.downloadURL(Bundle.main.object(forInfoDictionaryKey: "AKDownloadURL") as? String) }
    static func issueURL(kind: ReportKind, body: String) -> URL? {
        guard published else { return nil }
        return PublicReleaseLinks.reportURL(Bundle.main.object(forInfoDictionaryKey: "AKSupportURL") as? String,
                                           title: kind.title, body: body)
    }
}

@MainActor
final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = UpdateController()
    @Published private(set) var automaticChecks = true
    private var started = false
    private var installationTask: Task<Void, Never>?
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    func start() {
        guard ReleaseConfiguration.published, !started else { return }
        started = true
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "TalkZero.nativeUpdateNotice") {
            defaults.removeObject(forKey: "SUEnableAutomaticChecks")
            defaults.set(true, forKey: "TalkZero.nativeUpdateNotice")
        }
        do {
            try UpdatePolicy.start(controller.updater)
            automaticChecks = controller.updater.automaticallyChecksForUpdates
        } catch {
            started = false
        }
    }

    func setAutomaticChecks(_ enabled: Bool) {
        start()
        guard started else { return }
        controller.updater.automaticallyChecksForUpdates = enabled
        automaticChecks = controller.updater.automaticallyChecksForUpdates
    }

    func check() {
        start()
        guard started else { return }
        controller.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard AppModel.shared.busy else { return false }
        installationTask?.cancel()
        installationTask = Task {
            while AppModel.shared.busy && !Task.isCancelled { try? await Task.sleep(nanoseconds: 500_000_000) }
            guard !Task.isCancelled else { return }; installHandler()
        }
        return true
    }
}

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published private(set) var snapshot: PatchSnapshot = .missing
    @Published private(set) var appManagement: AppManagementPermission = .unavailable
    @Published private(set) var appManagementMessage: String?
    var appManagementAllowed: Bool { appManagement == .allowed }
    @Published private(set) var fileAccess: FileAccessCheck?
    @Published private(set) var checkingFileAccess = false
    @Published private(set) var busy = false
    @Published var message = ""
    @Published var operationError = false
    @Published var diagnostics = ""
    @Published var showDiagnostics = false
    @Published var report: ReportKind?
    @Published var showTerminalPermissionHelp = false
    @Published private(set) var retryAction: PatchAction?
    private let catalog: PatchCatalog?
    let script: URL?
    private var kakaoLaunchObserver: NSObjectProtocol?
    private var lastObserved = ""
    static let layoutOwnerCommand = #"sudo /usr/sbin/chown -h "$(/usr/bin/id -u)" '/Applications/KakaoTalk.app/Contents/Resources/FSMainViewController.nib'"#
    static let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
    init() {
        let resources = Bundle.main.resourceURL!
        catalog = try? PatchCatalog(url: resources.appendingPathComponent("Tools/PatchCatalog.plist"))
        script = resources.appendingPathComponent("Tools/patch-layout.zsh")
    }
    func start() {
        guard kakaoLaunchObserver == nil else { return }
        kakaoLaunchObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.kakao.KakaoTalkMac" else { return }
            Task { @MainActor in self?.refresh() }
        }
    }

    func checkAppManagement() {
        guard !busy else { return }
        let permission = AppManagementPermission.check()
        guard permission != appManagement else { return }
        appManagement = permission
        appManagementMessage = nil
        guard appManagementAllowed else {
            fileAccess = nil
            showDiagnostics = false
            report = nil
            return
        }
        refresh()
    }

    func openAppManagementSettings(beside window: NSWindow? = nil) {
        guard appManagement == .needsAuthorization,
              !AppManagementSettings.requiresInstallation(at: Bundle.main.bundleURL) else { return }
        if !AppManagementSettings.open(beside: window ?? NSApp.keyWindow,
                                       while: { [weak self] in self?.appManagement == .needsAuthorization }) {
            appManagementMessage = "시스템 설정 → 개인정보 보호 및 보안 → 앱 관리"
        }
    }

    var appURL: URL? {
        KakaoLocation.find(preferredPath: UserDefaults.standard.string(forKey: "selectedKakaoPath"),
                           defaultPaths: ["/Applications/KakaoTalk.app", NSHomeDirectory() + "/Applications/KakaoTalk.app"])
    }
    func refresh() {
        guard appManagementAllowed, !busy else { return }
        guard let catalog else {
            message = "앱에 포함된 지원 정보를 읽지 못했습니다. 앱을 다시 설치해 주세요."; operationError = true; return
        }
        let next = PatchSnapshot.inspect(appURL: appURL, catalog: catalog)
        let previous = snapshot
        if next != previous {
            snapshot = next
            fileAccess = nil
        }
        if fileAccess == nil { checkLayoutAccess() }
        if !lastObserved.isEmpty, previous.kind == .applied, next.kind != .applied, next.kind != .missing, next.fingerprint != lastObserved {
            message = next.kind == .ready ? "카카오톡 파일이 바뀌었어요. 광고 제거를 다시 적용할 수 있습니다." : "카카오톡이 업데이트됐어요. 새 지원 버전을 확인해 주세요."
            operationError = false
        }
        lastObserved = next.fingerprint
    }
    func chooseKakao() {
        guard appManagementAllowed else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.allowsMultipleSelection = false
        panel.title = "카카오톡 선택"
        panel.prompt = "선택"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let catalog, PatchSnapshot.inspect(appURL: url, catalog: catalog).kind != .missing else {
            message = "카카오톡 앱을 선택해 주세요."; operationError = true; return
        }
        UserDefaults.standard.set(url.path, forKey: "selectedKakaoPath"); refresh()
    }
    func checkLayoutAccess(then action: PatchAction? = nil) {
        guard appManagementAllowed, !busy, !checkingFileAccess, let app = snapshot.appURL, let script,
              PatchAction.checkPermissions.isAllowed(in: snapshot.kind) else { return }
        let checkedSnapshot = snapshot
        checkingFileAccess = true
        Task {
            let result = try? await Task.detached(priority: .userInitiated) {
                try PatchRunner.run(script: script, action: .checkPermissions, app: app)
            }.value
            refresh()
            checkingFileAccess = false
            guard appManagementAllowed else { return }
            guard snapshot == checkedSnapshot else {
                checkLayoutAccess()
                return
            }
            let access = FileAccessCheck(result)
            fileAccess = access
            guard let action else { return }
            if access.canContinue {
                performAuthorized(action)
            } else if access == .failed {
                reportFailure(action, output: result?.output ?? "")
            }
        }
    }

    private func reportFailure(_ action: PatchAction, output: String) {
        if PatchFailure.needsManualLayoutOwner(output) {
            fileAccess = .layoutOwnerRequired
            message = ""
            diagnostics = ""
            retryAction = nil
            return
        }
        operationError = true
        diagnostics = output
        message = PatchFailure.message(for: output)
        retryAction = action.retryAfterFailure(in: snapshot.kind)
    }

    func perform(_ action: PatchAction) {
        guard !busy, !checkingFileAccess else { return }
        checkAppManagement()
        refresh()
        guard appManagementAllowed, fileAccess?.canContinue == true, action.isAllowed(in: snapshot.kind) else { return }
        checkLayoutAccess(then: action)
    }

    private func performAuthorized(_ action: PatchAction) {
        guard appManagementAllowed, !busy, let app = snapshot.appURL, let script else { return }
        guard action.isAllowed(in: snapshot.kind) else { return }
        busy = true; operationError = false; diagnostics = ""; retryAction = nil
        switch action {
        case .apply: message = "광고 영역을 정리하고 있어요…"
        case .restore: message = "원래 화면으로 복원하고 있어요…"
        case .checkPermissions: message = "카카오톡 설치 상태와 필요한 권한을 확인하고 있어요…"
        }
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try PatchRunner.run(script: script, action: action, app: app) }.value
                busy = false; refresh(); diagnostics = result.output
                if result.code == 0 {
                    switch action {
                    case .apply: message = "광고 제거를 적용했어요."
                    case .restore: message = "카카오톡의 원래 화면으로 복원했어요."
                    case .checkPermissions: message = "설치 상태와 파일 작업 권한을 확인했어요. 카카오톡 화면 파일은 변경하지 않았습니다."
                    }

                } else {
                    reportFailure(action, output: result.output)
                }
            } catch {
                busy = false; operationError = true; message = "작업을 시작하지 못했어요. 다시 시도해 주세요."; diagnostics = error.localizedDescription
                retryAction = action.isAllowed(in: snapshot.kind) ? action : nil
            }
        }
    }
    var needsAutomation: Bool { operationError && diagnostics.contains("-1743") }
    func copyLayoutOwnerCommand() {
        guard appManagementAllowed, fileAccess == .layoutOwnerRequired else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.layoutOwnerCommand, forType: .string)
    }
    func openTerminal() {
        guard appManagementAllowed, fileAccess == .layoutOwnerRequired,
              let terminal = Self.terminalURL else { return }
        NSWorkspace.shared.open(terminal)
    }
    func openAutomationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")!)
    }
    var stateTitle: String {
        switch snapshot.kind {
        case .applied: return "광고 제거가 적용됐어요"
        case .ready: return "광고를 제거할 준비가 됐어요"
        case .recoverable: return "원본 복구가 필요해요"
        case .unsupported: return "새 카카오톡 버전을 확인해 주세요"
        case .missing: return "카카오톡을 찾지 못했어요"
        case .unreadable: return "카카오톡 파일을 확인하지 못했어요"
        }
    }
    var stateDetail: String {
        switch snapshot.kind {
        case .applied: return "하단 광고 영역을 숨기는 화면 배치가 적용됐습니다."
        case .ready: return "하단 광고 영역을 숨기고 목록 공간을 늘립니다."
        case .recoverable: return "화면 파일이 없거나 수정이 중단됐어요. 검증된 백업으로 원본 복구를 할 수 있습니다."
        case .unsupported: return "이 버전은 아직 지원하지 않습니다. 업데이트를 확인하거나 새 버전을 신고해 주세요."
        case .missing: return "응용 프로그램 폴더의 카카오톡을 선택해 주세요."
        case .unreadable: return "파일이 없거나 읽을 수 없습니다. 설치 위치를 확인해 주세요."
        }
    }
}

enum ReportKind: String, Identifiable {
    case bug, compatibility
    var id: String { rawValue }
    var title: String { self == .bug ? "버그 신고" : "카카오톡 업데이트 신고" }
}

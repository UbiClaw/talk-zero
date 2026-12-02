import AppKit
import AppUpdates
import SwiftUI

struct TalkZeroSettingsView: View {
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var updates = UpdateController.shared
    @AppStorage(TalkZeroAppearance.preferenceKey) private var dark: Bool?

    var body: some View {
        ProductSettings("Talk Zero", slug: "talk-zero",
                        automatic: Binding(get: { updates.automaticChecks }, set: updates.setAutomaticChecks),
                        available: ReleaseConfiguration.published, check: updates.check,
                        permissionKeywords: "앱 관리 카카오톡 자동화 개인정보 시스템 설정",
                        restoreGeneral: { dark = nil }, panes: [
            ProductSettingsPane("kakao", "카카오톡", symbol: "bubble.left.fill",
                                summary: "Talk Zero에서 사용할 카카오톡 앱을 선택합니다.",
                                keywords: "사용할 앱 카카오 설치 경로 버전 Finder") { kakaoSettings },
        ]) {
            ProductSettingsGroup {
                ProductAppearancePicker(dark: $dark, lightPreview: TalkZeroAppearance.preview(dark: false),
                                        darkPreview: TalkZeroAppearance.preview(dark: true))
                    .onChange(of: dark) { selected in TalkZeroAppearance.apply(dark: selected, to: NSApp) }
            }
        } permissions: {
            ProductSettingsGroup("개인정보 보호 및 보안") {
                LabeledContent("앱 관리") { managementStatus }
                Button("앱 관리 설정 열기") { _ = AppManagementSettings.open(beside: nil, while: { false }) }
                LabeledContent("카카오톡 자동화") { Button("자동화 설정 열기", action: model.openAutomationSettings) }
            }
        }

    }

    private var kakaoSettings: some View {
        ProductSettingsGroup("사용할 앱") {
            if let url = model.appURL {
                LabeledContent("카카오톡", value: url.lastPathComponent)
                Text(url.path(percentEncoded: false)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } else {
                Text("카카오톡을 선택해 주세요.").foregroundStyle(.secondary)
            }
            Button("카카오톡 선택…", action: model.chooseKakao)
                .disabled(!model.appManagementAllowed || model.busy)
        }
    }

    private var managementStatus: ProductSettingsStatus {
        switch model.appManagement {
        case .allowed: ProductSettingsStatus("허용됨", state: .ready)
        case .needsAuthorization: ProductSettingsStatus("허용 필요", state: .needsAttention)
        case .unavailable: ProductSettingsStatus("상태 확인 불가", state: .unavailable)
        }
    }
}

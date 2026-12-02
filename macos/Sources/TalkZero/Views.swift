import AppUpdates
import AppKit
import SwiftUI

let inkAccent = Color(red: 0.96, green: 0.80, blue: 0.25)
let cardSurface = Color.primary.opacity(0.035)

struct MainView: View {
    @ObservedObject var model = AppModel.shared
    @ObservedObject var updates = UpdateController.shared
    var body: some View {
        ViewThatFits(in: .vertical) {
            mainContent
            ScrollView { mainContent }
        }
        .frame(width: 520)
        .sheet(item: $model.report) { ReportView(kind: $0, snapshot: model.snapshot).productInterfaceScale() }
        .sheet(isPresented: $model.showDiagnostics) { DiagnosticsView(text: model.diagnostics).productInterfaceScale() }
    }

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            kakaoCard
            if model.appManagementAllowed && !model.message.isEmpty { operationStatus }
            updateRow
            if model.appManagementAllowed { footer }
        }
        .padding(28)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 14) {
            BrandMark(size: 52)
            VStack(alignment: .leading, spacing: 5) {
                Text("Talk Zero · 톡제로").font(.system(size: 25, weight: .semibold, design: .rounded))
                Text("광고 자리는 줄이고, 채팅 목록은 넓게.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            ProductSettingsButton("Talk Zero") {
                NSApp.sendAction(#selector(AppDelegate.showSettings), to: NSApp.delegate, from: nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 17, weight: .medium))
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var layoutReady: Bool {
        model.appManagementAllowed && model.fileAccess?.canContinue == true
    }

    private var kakaoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("카카오톡", systemImage: "bubble.left.and.bubble.right")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                if model.appManagementAllowed, !model.snapshot.version.isEmpty {
                    Text("v\(model.snapshot.version)")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: layoutReady ? 4 : 10) {
                stepRow(1, "앱 관리 권한", complete: model.appManagementAllowed)
                if !model.appManagementAllowed {
                    AppManagementSetupView(model: model)
                        .accessibilityIdentifier("app-management-required")
                }
                stepRow(
                    2, model.fileAccess == .layoutOwnerRequired ? "화면 배치 파일 소유자 변경" : "화면 배치 파일",
                    complete: layoutReady, locked: !model.appManagementAllowed
                )
                if model.appManagementAllowed && !layoutReady { layoutSetup }
            }
            Divider()
            stepRow(3, "광고 제거 및 복원", locked: !layoutReady)
            if layoutReady { adControls }
        }
        .padding(20).background(cardSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.07)))
    }

    private func stepRow(_ number: Int, _ title: String, complete: Bool = false, locked: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text("\(number)").font(.system(size: 10, weight: .semibold, design: .monospaced))
                .frame(width: 20, height: 20)
                .background(complete || locked ? cardSurface : inkAccent.opacity(0.20), in: Circle())
            Text(title).font(.system(size: 12, weight: complete ? .regular : .semibold))
            Spacer()
            if complete {
                Label("완료", systemImage: "checkmark").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if locked {
                Image(systemName: "lock").font(.system(size: 10)).accessibilityLabel("이전 단계 완료 후 사용")
            }
        }
        .foregroundStyle(complete || locked ? .secondary : .primary)
        .accessibilityElement(children: .combine)
    }

    private var layoutSetup: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !PatchAction.checkPermissions.isAllowed(in: model.snapshot.kind) {
                Text(model.stateDetail)
                if model.snapshot.kind == .missing || model.snapshot.kind == .unreadable {
                    Button("카카오톡 위치 선택…") { model.chooseKakao() }
                }
            } else if model.fileAccess == .layoutOwnerRequired {
                Text("아래 명령을 터미널에서 한 번 실행해 소유자를 바꿔 주세요.")
                Text(AppModel.layoutOwnerCommand)
                    .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardSurface, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("layout-owner-command")
                HStack(spacing: 8) {
                    Button("명령 복사") { model.copyLayoutOwnerCommand() }
                        .accessibilityIdentifier("copy-layout-owner-command")
                    Button("터미널 열기") { model.openTerminal() }
                        .accessibilityIdentifier("open-terminal-for-ownership")
                    Button("파일 확인") { model.checkLayoutAccess() }
                        .disabled(model.checkingFileAccess)
                }
                if let terminalURL = AppModel.terminalURL {
                    TerminalAppManagementHelp(appURL: terminalURL, isExpanded: $model.showTerminalPermissionHelp)
                }
            } else if model.fileAccess == .failed && !model.checkingFileAccess {
                Text("화면 배치 파일을 변경할 수 있는지 확인하지 못했어요.")
                HStack(spacing: 8) {
                    Button("다시 확인") { model.checkLayoutAccess() }
                    Button("카카오톡 위치 선택…") { model.chooseKakao() }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("화면 배치 파일을 확인하고 있어요…")
                }
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("layout-file-setup")
    }

    private var adControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                WindowSketch(applied: model.snapshot.kind == .applied)
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.stateTitle).font(.system(size: 16, weight: .semibold)).accessibilityIdentifier("patch-status")
                    Text(model.stateDetail).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button { model.perform(.apply) } label: {
                    Label(model.snapshot.kind == .applied ? "광고 제거됨" : "광고 제거",
                          systemImage: model.snapshot.kind == .applied ? "checkmark" : "sparkles")
                }
                .buttonStyle(PatchButtonStyle(prominent: true))
                .disabled(model.busy || model.checkingFileAccess || model.snapshot.kind != .ready)
                .accessibilityIdentifier("apply-ad-removal")
                Button { model.perform(.restore) } label: {
                    Label(model.snapshot.kind == .recoverable ? "원본 복구" : "광고 복원", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(PatchButtonStyle())
                .disabled(model.busy || model.checkingFileAccess || !PatchAction.restore.isAllowed(in: model.snapshot.kind))
                .accessibilityIdentifier("restore-ads")
            }
            if model.snapshot.kind != .recoverable {
                Text("광고 제거 후 문제가 생기면 ‘광고 복원’을 눌러 주세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var operationStatus: some View {
        HStack(alignment: .top, spacing: 9) {
            if model.busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: model.operationError ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(model.operationError ? Color.orange : Color.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(model.message).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if model.needsAutomation {
                    Button("자동화 설정 열기") { model.openAutomationSettings() }
                        .buttonStyle(.link).font(.system(size: 12))
                }
                if layoutReady, model.operationError, let action = model.retryAction {
                    Button("다시 시도") { model.perform(action) }
                        .buttonStyle(.link).font(.system(size: 12)).disabled(model.busy || model.checkingFileAccess)
                        .accessibilityIdentifier("retry-patch")
                }
                if model.operationError && !model.diagnostics.isEmpty {
                    Button("자세히 보기") { model.showDiagnostics = true }
                        .buttonStyle(.link).font(.system(size: 11))
                }
            }
        }.padding(.horizontal, 2)
    }

    private var updateRow: some View {
        HStack(spacing: 12) {
            Text("v\(ReleaseConfiguration.version)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(AppMenuText.check, action: updates.check)
                .disabled(!ReleaseConfiguration.published || model.busy)
                .accessibilityIdentifier("check-updates")
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Button { model.report = .bug } label: { Label("버그 신고", systemImage: "ladybug") }
            Button { model.report = .compatibility } label: { Label("카카오톡 업데이트 신고", systemImage: "bubble.left.and.exclamationmark.bubble.right") }
            Spacer()
            Button("종료") { NSApp.terminate(nil) }
        }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary).disabled(model.busy)
    }
}

struct BrandMark: View {
    var size: CGFloat
    var body: some View {
        Canvas { context, canvasSize in
            context.scaleBy(x: canvasSize.width / 1024, y: canvasSize.height / 1024)
            context.fill(Path(BrandArtwork.backgroundPath), with: .color(Color(cgColor: BrandArtwork.background)))
            context.stroke(Path(BrandArtwork.bubblePath), with: .color(Color(cgColor: BrandArtwork.ink)), style: StrokeStyle(lineWidth: BrandArtwork.lineWidth, lineCap: .round, lineJoin: .round))
            context.fill(Path(BrandArtwork.sparklePath), with: .color(Color(cgColor: BrandArtwork.ink)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
struct WindowSketch: View {
    let applied: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) { ForEach(0..<3) { _ in Circle().fill(Color.secondary.opacity(0.35)).frame(width: 3, height: 3) }; Spacer() }.padding(7)
            Divider().opacity(0.5)
            HStack(spacing: 0) {
                Rectangle().fill(Color.secondary.opacity(0.09)).frame(width: 13)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<(applied ? 4 : 3), id: \.self) { i in
                        HStack(spacing: 4) {
                            Circle().fill(Color.secondary.opacity(0.22)).frame(width: 8, height: 8)
                            RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.18)).frame(width: i % 2 == 0 ? 28 : 21, height: 3)
                        }
                    }
                }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if !applied { Rectangle().fill(inkAccent.opacity(0.65)).frame(height: 15) }
        }
        .frame(width: 80, height: 90).background(Color.primary.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.13))).accessibilityHidden(true)
    }
}
private struct PatchButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        let ink = prominent ? (enabled ? Color.black.opacity(0.9) : Color.primary.opacity(0.45))
                            : Color.primary.opacity(enabled ? 0.85 : 0.3)
        let fill = prominent ? (enabled ? inkAccent.opacity(configuration.isPressed ? 0.8 : 1) : Color.primary.opacity(0.07))
                             : Color.primary.opacity(configuration.isPressed ? 0.10 : 0.035)
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 26)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .foregroundStyle(ink)
            .background(fill, in: shape)
            .overlay {
                if !prominent {
                    shape.strokeBorder(Color.primary.opacity(enabled ? 0.15 : 0.06))
                }
            }
            .contentShape(shape)
    }
}

@MainActor
final class ReportDraft: ObservableObject {
    @Published var text = ""
    @Published var copied = false
}

struct ReportView: View {
    @Environment(\.dismiss) var dismiss
    let kind: ReportKind
    let snapshot: PatchSnapshot
    @StateObject private var draft = ReportDraft()
    private var bodyText: String {
        """
        ## \(kind.title)
        \(draft.text.isEmpty ? "증상을 적어 주세요." : draft.text)

        ## 환경
        - Talk Zero: \(ReleaseConfiguration.version)
        - macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        - KakaoTalk: \(snapshot.version) (\(snapshot.build))
        - 상태: \(snapshot.kind.rawValue)
        - 배치 파일 SHA-256: \(snapshot.hash.isEmpty ? "확인 불가" : snapshot.hash)
        """
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(kind.title).font(.system(size: 21, weight: .semibold))
            Text("증상을 적어 주세요. 앱·카카오톡 버전과 배치 파일 정보가 함께 첨부됩니다.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $draft.text).font(.system(size: 13)).frame(height: 110).padding(7).background(cardSurface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
            Text("대화 내용이나 계정 정보는 포함하지 않습니다.").font(.system(size: 11)).foregroundStyle(.secondary)
            if !ReleaseConfiguration.published {
                Text("신고 창구를 준비 중입니다. 내용을 복사해 개발자에게 전달할 수 있어요.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(draft.copied ? "복사됨" : "내용 복사") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(bodyText, forType: .string); draft.copied = true
                }
                if ReleaseConfiguration.published {
                    Button("이메일로 신고") {
                        if let url = ReleaseConfiguration.issueURL(kind: kind, body: bodyText) { NSWorkspace.shared.open(url) }
                    }.buttonStyle(.borderedProminent).tint(inkAccent).foregroundStyle(.black)
                }
            }
        }.padding(26).frame(width: 450)
    }
}
struct DiagnosticsView: View {
    @Environment(\.dismiss) var dismiss
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("작업 상세").font(.headline)
            ScrollView { Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 230)
            HStack { Spacer(); Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 500)
    }
}

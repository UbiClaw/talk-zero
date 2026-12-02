import AppUpdates
import AppKit
import SwiftUI

@MainActor
enum AppManagementSettings {
    static func requiresInstallation(at appURL: URL) -> Bool {
        let url = appURL.resolvingSymlinksInPath()
        return url.pathComponents.contains("AppTranslocation") ||
            (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }

    static func open(beside window: NSWindow?, while shouldPosition: @escaping () -> Bool) -> Bool {
        let pane = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles")!
        guard NSWorkspace.shared.open(pane) else { return false }
        if let window {
            positionBesideSettings(window, while: shouldPosition)
        }
        return true
    }

    private static func positionBesideSettings(_ window: NSWindow, while shouldPosition: @escaping () -> Bool) {
        let origin = window.frame.origin
        Task { @MainActor [weak window] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(150))
                guard let window, window.isVisible, window.frame.origin == origin,
                      shouldPosition() else { return }
                if let settings = SettingsGuidePlacement.settingsWindowFrame() {
                    let frame = SettingsGuidePlacement.frame(
                        size: window.frame.size, beside: settings,
                        screens: NSScreen.screens.map(\.visibleFrame), preferBelow: false, gap: 8
                    )
                    window.setFrameOrigin(frame.origin)
                    window.orderFrontRegardless()
                    return
                }
            }
        }
    }
}

struct AppManagementSetupView: View {
    @ObservedObject var model: AppModel
    private let appURL = Bundle.main.bundleURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.appManagement == .unavailable {
                Text("macOS에서 권한 상태를 읽지 못했어요. 자동으로 다시 확인하고 있어요.")
            } else if AppManagementSettings.requiresInstallation(at: appURL) {
                Text("Talk Zero를 응용 프로그램 폴더에 복사한 뒤 다시 열어 주세요.")
            } else {
                PermissionGuide("앱 관리 권한이 필요해요",
                                reason: "카카오톡의 화면 배치 파일을 변경하고 복원하는 데 사용해요.") {
                    Text("앱 관리 목록으로 아래 아이콘을 드래그한 뒤 Talk Zero를 켜세요.")
                    AppBundleDragTile(appURL: appURL, name: "Talk Zero").frame(height: 132)
                    Text(model.appManagementMessage ?? "현재 상태 · 허용 필요")
                        .accessibilityIdentifier("app-management-check-result")
                } actions: {
                    Button("시스템 설정 열기") { model.openAppManagementSettings() }
                }
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct TerminalAppManagementHelp: View {
    let appURL: URL
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("‘Operation not permitted’가 뜨면 앱 관리 목록에 터미널을 추가하고 켠 뒤 명령을 다시 실행해 주세요.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("앱 관리 설정 열기") {
                    _ = AppManagementSettings.open(beside: NSApp.keyWindow, while: { isExpanded })
                }
                AppBundleDragTile(appURL: appURL, name: "터미널").frame(height: 132)
            }
            .padding(.top, 8)
        } label: {
            Text("터미널에서 명령이 막혔나요?").font(.caption)
        }
    }
}

private struct AppBundleDragTile: NSViewRepresentable {
    let appURL: URL
    let name: String
    func makeNSView(context: Context) -> AppBundleDragView { AppBundleDragView(appURL: appURL, name: name) }
    func updateNSView(_ nsView: AppBundleDragView, context: Context) {}
}

/// Drag the app bundle itself so System Settings can add it to App Management.
@MainActor
private final class AppBundleDragView: NSView, NSDraggingSource {
    let appURL: URL
    private let name: String
    private let icon: NSImage
    private var mouseDownPoint: NSPoint?

    init(appURL: URL, name: String) {
        self.appURL = appURL
        self.name = name
        icon = NSWorkspace.shared.icon(forFile: appURL.path)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("앱 관리 목록으로 드래그할 \(name) 앱")
        toolTip = "이 아이콘을 시스템 설정의 앱 목록으로 드래그하세요."
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
        NSColor.controlAccentColor.withAlphaComponent(0.07).setFill()
        card.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.34).setStroke()
        card.lineWidth = 1
        card.setLineDash([5, 4], count: 2, phase: 0)
        card.stroke()
        icon.draw(in: NSRect(x: bounds.midX - 30, y: 65, width: 60, height: 60))
        drawCentered(name, y: 38, font: .systemFont(ofSize: 14, weight: .semibold), color: .labelColor)
        drawCentered("설정 목록으로 드래그 ↗", y: 16, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
    }

    private func drawCentered(_ text: String, y: CGFloat, font: NSFont, color: NSColor) {
        let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        label.draw(at: NSPoint(x: bounds.midX - label.size().width / 2, y: y))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { mouseDownPoint = convert(event.locationInWindow, from: nil) }
    override func mouseUp(with event: NSEvent) { mouseDownPoint = nil }

    func draggingItem(at point: NSPoint) -> NSDraggingItem {
        let file = NSPasteboardItem()
        file.setString(appURL.absoluteString, forType: .fileURL)
        let item = NSDraggingItem(pasteboardWriter: file)
        item.setDraggingFrame(NSRect(x: point.x - 30, y: point.y - 30, width: 60, height: 60), contents: icon)
        return item
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let start = mouseDownPoint, hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
        mouseDownPoint = nil
        let session = beginDraggingSession(with: [draggingItem(at: point)], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}

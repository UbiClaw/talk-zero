import AppUpdates
import AppKit
import Combine
import SwiftUI
import Darwin

@main
struct TalkZero {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == AppManagementPermission.probeArgument {
            exit(AppManagementPermission.probeCurrentProcess().rawValue)
        }
        if CommandLine.arguments.dropFirst().first == "--write-layout" {
            exit(LayoutFileWriter.run(arguments: Array(CommandLine.arguments.dropFirst(2))))
        }
        let application = NSApplication.shared
        TalkZeroAppearance.restore(on: application)
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var window: NSWindow!
    private let settingsWindow = ProductSettingsWindow()
    private var permissionTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        LaunchBehavior.retireBackgroundFeatures()
        guard LaunchBehavior.shouldShowMainWindow(event: event, arguments: CommandLine.arguments) else {
            NSApp.terminate(nil)
            return
        }
        let host = NSHostingView(rootView: MainView().productInterfaceScale())
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 580), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Talk Zero · 톡제로"; window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false
        window.contentView = host; window.delegate = self
        resizeMainWindow()
        window.center()
        installMenus()
        AppModel.shared.start()
        let sizeChanges = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in ProductInterfaceSize.current }
            .prepend(ProductInterfaceSize.current)
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
        Publishers.Merge3(AppModel.shared.objectWillChange, UpdateController.shared.objectWillChange, sizeChanges)
            .debounce(for: .milliseconds(80), scheduler: RunLoop.main).sink { [weak self] _ in
            self?.resizeMainWindow()
        }.store(in: &cancellables)
        AppModel.shared.$appManagement.removeDuplicates().sink { [weak self] permission in
            self?.monitorPermissionSetup(permission)
        }.store(in: &cancellables)
        showWindow()
        AppModel.shared.openAppManagementSettings(beside: window)
        UpdateController.shared.start()
    }

    private func resizeMainWindow() {
        guard let window, let content = window.contentView else { return }
        var target = content.fittingSize
        let screen = window.screen ?? NSScreen.main
        if let screen {
            let frameHeight = window.frameRect(forContentRect: NSRect(origin: .zero, size: target)).height
            let chromeHeight = frameHeight - target.height
            target.height = min(target.height, screen.visibleFrame.height - chromeHeight)
        }
        window.setContentSize(target)
        if let screen {
            let frame = window.constrainFrameRect(window.frame, to: screen)
            if frame != window.frame { window.setFrame(frame, display: true) }
        }
    }

    private func monitorPermissionSetup(_ permission: AppManagementPermission) {
        if permission == .allowed {
            permissionTimer?.invalidate()
            permissionTimer = nil
            return
        }
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.window.isVisible, !self.window.isMiniaturized else { return }
                let settingsActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
                if NSApp.isActive || settingsActive { AppModel.shared.checkAppManagement() }
            }
        }
    }
    private func item(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let result = NSMenuItem(title: title, action: action, keyEquivalent: key); result.target = self; return result
    }
    private func installMenus() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(item("Talk Zero 열기", action: #selector(showWindow)))
        appMenu.addItem(item(AppMenuText.check, action: #selector(checkForUpdates)))
        appMenu.addItem(item(AppMenuText.settings, action: #selector(showSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Talk Zero 종료", action: #selector(quit), key: "q"))
        let editItem = NSMenuItem(); main.addItem(editItem)
        let editMenu = NSMenu(title: "편집"); editItem.submenu = editMenu
        for (title, selector, key) in [("실행 취소", "undo:", "z"), ("오려두기", "cut:", "x"), ("복사", "copy:", "c"), ("붙여넣기", "paste:", "v"), ("전체 선택", "selectAll:", "a")] {
            editMenu.addItem(NSMenuItem(title: title, action: NSSelectorFromString(selector), keyEquivalent: key))
        }
        let helpItem = NSMenuItem()
        main.addItem(helpItem)
        let helpMenu = NSMenu(title: "도움말")
        helpItem.submenu = helpMenu
        helpMenu.addItem(item("웹사이트 열기", action: #selector(openWebsite)))
        helpMenu.addItem(item("문제 제보…", action: #selector(reportProblem)))
        NSApp.helpMenu = helpMenu
        NSApp.mainMenu = main
    }
    @objc func showWindow() {
        let model = AppModel.shared
        model.checkAppManagement()
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        model.refresh()
        model.checkLayoutAccess()
    }
    @objc private func openWebsite() { ProductSupport.openWebsite("talk-zero") }
    @objc private func reportProblem() {
        showWindow()
        AppModel.shared.report = .bug
    }

    @objc func showSettings() {
        settingsWindow.show("Talk Zero") { TalkZeroSettingsView() }
    }

    @objc func checkForUpdates() {
        guard !AppModel.shared.busy else { return }
        UpdateController.shared.check()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(checkForUpdates) || (ReleaseConfiguration.published && !AppModel.shared.busy)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        let model = AppModel.shared
        model.checkAppManagement()
        model.refresh()
        if window?.isVisible == true { model.checkLayoutAccess() }
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !AppModel.shared.busy }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppModel.shared.busy {
            AppModel.shared.message = "파일 작업을 마친 뒤 종료할 수 있어요."; return .terminateCancel
        }
        return .terminateNow
    }
}

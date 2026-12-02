import Foundation
import CryptoKit

@main struct StateChecks {
    static func hash(_ data:Data)->String { SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined() }
    static func main() throws {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appendingPathComponent("talk-zero-state-"+UUID().uuidString)
        defer{try? fm.removeItem(at:root)}
        let app=root.appendingPathComponent("KakaoTalk.app")
        let resources=app.appendingPathComponent("Contents/Resources")
        try fm.createDirectory(at:resources,withIntermediateDirectories:true)
        let original=Data("original fixture".utf8), patched=Data("patched fixture".utf8)
        let catalogURL=root.appendingPathComponent("catalog.plist")
        try PropertyListSerialization.data(fromPropertyList: [
            "2006": ["Version": "26.9.0", "ConstraintOffset": 16623,
                     "OriginalSHA256": hash(original), "PatchedSHA256": hash(patched)]
        ], format: .xml, options: 0).write(to: catalogURL)
        let catalog = try PatchCatalog(url: catalogURL)
        let infoURL=app.appendingPathComponent("Contents/Info.plist")
        var info=["CFBundleIdentifier":"com.kakao.KakaoTalkMac","CFBundleShortVersionString":"26.9.0","CFBundleVersion":"2006"]
        func saveInfo() throws {try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:infoURL)}
        try saveInfo()
        precondition(KakaoLocation.find(preferredPath: root.appendingPathComponent("old-mac/KakaoTalk.app").path,
                                       defaultPaths: [app.path])?.path == app.path)
        precondition(KakaoLocation.find(preferredPath: root.path, defaultPaths: [app.path])?.path == app.path)
        precondition(KakaoLocation.find(preferredPath: nil, defaultPaths: [app.path])?.path == app.path)
        let target=resources.appendingPathComponent("FSMainViewController.nib")
        try original.write(to:target)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog).kind == .ready)
        try patched.write(to:target)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog).kind == .applied)
        info["CFBundleVersion"]="2007";try saveInfo()
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog).kind == .unsupported)
        info["CFBundleVersion"]="2006";try saveInfo()
        try Data("unknown resource".utf8).write(to:target)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog).kind == .unsupported)
        try fm.removeItem(at:target)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog).kind == .unreadable)
        let backup=root.appendingPathComponent("original-backup.nib")
        try original.write(to:backup)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog,backupURL:backup).kind == .recoverable)
        info["CFBundleVersion"]="2007";try saveInfo()
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog,backupURL:backup).kind != .recoverable)
        info["CFBundleVersion"]="2006";try saveInfo()
        try Data("bad backup".utf8).write(to:backup)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog,backupURL:backup).kind == .unreadable)
        try original.write(to:backup)
        let link=root.appendingPathComponent("linked-backup.nib")
        try fm.createSymbolicLink(at:link,withDestinationURL:backup)
        precondition(PatchSnapshot.inspect(appURL:app,catalog:catalog,backupURL:link).kind == .unreadable)
        precondition(PatchAction.apply.isAllowed(in:.ready))
        precondition(PatchAction.restore.isAllowed(in:.applied))
        precondition(PatchAction.restore.isAllowed(in:.recoverable))
        precondition(PatchAction.checkPermissions.isAllowed(in:.applied))
        precondition(PatchAction.checkPermissions.retryAfterFailure(in:.recoverable) == .checkPermissions)
        precondition(PatchAction.apply.retryAfterFailure(in:.recoverable) == .restore)
        precondition(!PatchAction.apply.isAllowed(in:.recoverable))
        precondition(!PatchAction.restore.isAllowed(in:.unsupported))
        precondition(PatchFailure.message(for:"execution error -128").contains("다시 시도"))
        precondition(PatchFailure.message(for:"authentication failed").contains("올바른 암호"))
        precondition(PatchFailure.message(for:"mktemp: Operation not permitted").contains("화면 파일 변경"))
        let ownerRequired = "TALK_ZERO_OWNER_CHANGE_REQUIRED: 기본 카카오톡의 화면 파일이 관리자 소유입니다."
        precondition(PatchFailure.needsManualLayoutOwner(ownerRequired))
        precondition(PatchFailure.message(for: ownerRequired).contains("터미널"))
        precondition(FileAccessCheck(.init(code: 77, output: ownerRequired)) == .layoutOwnerRequired)
        precondition(!FileAccessCheck(.init(code: 77, output: ownerRequired)).canContinue)
        precondition(FileAccessCheck(.init(code: 0, output: "")) == .writable)
        precondition(FileAccessCheck(.init(code: 0, output: "")).canContinue)
        precondition(FileAccessCheck(.init(code: 77, output: "")) == .administratorRequired)
        precondition(FileAccessCheck(.init(code: 77, output: "")).canContinue)
        precondition(FileAccessCheck(.init(code: 1, output: "Operation not permitted")) == .failed)
        precondition(FileAccessCheck(.init(code: 1, output: "Permission denied")) == .failed)
        precondition(AppManagementPermission(preflightResult: 0) == .allowed)
        precondition(AppManagementPermission(preflightResult: 1) == .needsAuthorization)
        precondition(AppManagementPermission(preflightResult: 2) == .needsAuthorization)
        precondition(AppManagementPermission(preflightResult: nil) == .unavailable)
        precondition(AppManagementPermission(preflightResult: -1) == .unavailable)
        precondition(PatchSnapshot.inspect(appURL:nil,catalog:catalog).kind == .missing)
        print("Swift state checks passed: compatibility, verified backup recovery, rejected backup/version/symlink, retry eligibility and authentication feedback.")
    }
}

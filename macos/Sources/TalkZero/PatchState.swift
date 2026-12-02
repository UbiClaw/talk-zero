import AppKit
import CryptoKit
import Foundation

enum KakaoLocation {
    static func find(preferredPath: String?, defaultPaths: [String]) -> URL? {
        for path in ([preferredPath].compactMap { $0 } + defaultPaths) {
            let app = URL(fileURLWithPath: path)
            let info = app.appendingPathComponent("Contents/Info.plist")
            guard let bytes = try? Data(contentsOf: info),
                  let values = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
                  values["CFBundleIdentifier"] as? String == "com.kakao.KakaoTalkMac" else { continue }
            return app
        }
        return nil
    }
}

struct PatchSpec: Decodable {
    let version: String
    let constraintOffset: Int
    let originalHash: String
    let patchedHash: String

    enum CodingKeys: String, CodingKey {
        case version = "Version"
        case constraintOffset = "ConstraintOffset"
        case originalHash = "OriginalSHA256"
        case patchedHash = "PatchedSHA256"
    }

    var patchedBytes: [Int: UInt8] {
        [constraintOffset: 8, constraintOffset + 6: 3, constraintOffset + 9: 3]
    }
}

struct PatchCatalog {
    private let builds: [String: PatchSpec]

    init(url: URL) throws {
        builds = try PropertyListDecoder().decode([String: PatchSpec].self, from: Data(contentsOf: url))
        guard !builds.isEmpty, builds.values.allSatisfy({ (0...(Int.max - 10)).contains($0.constraintOffset) }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func spec(version: String, build: String) -> PatchSpec? {
        guard let spec = builds[build], spec.version == version else { return nil }
        return spec
    }
}

enum PatchKind: String { case missing, ready, applied, recoverable, unsupported, unreadable }
struct PatchSnapshot: Equatable {
    let kind: PatchKind
    let appURL: URL?
    let version: String
    let build: String
    let hash: String
    var fingerprint: String { "\(kind.rawValue)|\(version)|\(build)|\(hash)" }
    static let missing = PatchSnapshot(kind: .missing, appURL: nil, version: "", build: "", hash: "")
    static func inspect(appURL: URL?, catalog: PatchCatalog, backupURL: URL? = nil) -> PatchSnapshot {
        guard let appURL else { return .missing }
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "com.kakao.KakaoTalkMac" else { return .missing }
        let version = info["CFBundleShortVersionString"] as? String ?? "알 수 없음"
        let build = info["CFBundleVersion"] as? String ?? ""
        let spec = catalog.spec(version: version, build: build)
        let target = appURL.appendingPathComponent("Contents/Resources/FSMainViewController.nib")
        for folder in [appURL.appendingPathComponent("Contents"), target.deletingLastPathComponent()] {
            guard let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else {
                return .init(kind: .unreadable, appURL: appURL, version: version, build: build, hash: "")
            }
        }
        if !FileManager.default.fileExists(atPath: target.path),
           (try? FileManager.default.attributesOfItem(atPath: target.path)) == nil,
           let spec, verifiedBackup(backupURL, for: spec) != nil {
            return .init(kind: .recoverable, appURL: appURL, version: version, build: build, hash: "")
        }
        guard let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = try? Data(contentsOf: target) else {
            return .init(kind: .unreadable, appURL: appURL, version: version, build: build, hash: "")
        }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard let spec else {
            return .init(kind: .unsupported, appURL: appURL, version: version, build: build, hash: digest)
        }
        let kind: PatchKind
        if digest == spec.originalHash { kind = .ready }
        else if digest == spec.patchedHash { kind = .applied }
        else if let original = verifiedBackup(backupURL, for: spec),
                isKnownPartial(bytes, original: original, spec: spec) { kind = .recoverable }
        else { kind = .unsupported }
        return .init(kind: kind, appURL: appURL, version: version, build: build, hash: digest)
    }

    private static func verifiedBackup(_ backupURL: URL?, for spec: PatchSpec) -> Data? {
        let backup = backupURL ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Talk Zero/Backups")
            .appendingPathComponent(spec.originalHash).appendingPathComponent("FSMainViewController.nib")
        guard let values = try? backup.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = try? Data(contentsOf: backup),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == spec.originalHash else { return nil }
        return bytes
    }
    private static func isKnownPartial(_ bytes: Data, original: Data, spec: PatchSpec) -> Bool {
        guard bytes.count == original.count, bytes.count > spec.constraintOffset + 9 else { return false }
        let patched = spec.patchedBytes
        for index in bytes.indices where bytes[index] != original[index] {
            guard patched[index] == bytes[index] else { return false }
        }
        return true
    }
}

enum PatchAction: String {
    case apply, restore
    case checkPermissions = "check-permissions"
    func isAllowed(in kind: PatchKind) -> Bool {
        switch self {
        case .apply: return kind == .ready
        case .restore: return kind == .applied || kind == .recoverable
        case .checkPermissions: return kind == .ready || kind == .applied || kind == .recoverable
        }
    }
    func retryAfterFailure(in kind: PatchKind) -> PatchAction? {
        if self != .checkPermissions && kind == .recoverable { return .restore }
        return isAllowed(in: kind) ? self : nil
    }
}
enum PatchFailure {
    static func needsManualLayoutOwner(_ output: String) -> Bool {
        output.contains("TALK_ZERO_OWNER_CHANGE_REQUIRED:")
    }
    static func message(for output: String) -> String {
        if needsManualLayoutOwner(output) {
            return "화면 파일이 관리자 소유예요. 터미널에서 아래 명령을 한 번 실행한 뒤 계속해 주세요."
        }
        if output.contains("-128") || output.contains("User canceled") {
            return "인증을 취소했어요. 다시 시도를 눌러 인증할 수 있습니다."
        }
        if output.contains("-1743") { return "카카오톡 제어가 허용되지 않았어요. 자동화 설정을 확인한 뒤 다시 시도해 주세요." }
        if output.lowercased().contains("operation not permitted") {
            return "macOS가 화면 파일 변경을 차단했어요. 자세한 내용을 확인해 주세요."
        }
        if output.contains("authentication") || output.contains("password") || output.contains("인증에 실패") {
            return "인증을 완료하지 못했어요. 다시 시도를 눌러 올바른 암호로 인증해 주세요."
        }
        if output.contains("카카오톡을 자동으로 열지 못했습니다.") {
            return "카카오톡을 자동으로 열지 못했어요. 카카오톡을 직접 열어 주세요."
        }
        return "작업을 완료하지 못했어요. 자세한 내용을 확인한 뒤 다시 시도해 주세요."
    }
}
struct CommandResult: Sendable { let code: Int32; let output: String }
enum FileAccessCheck: Equatable {
    case writable
    case layoutOwnerRequired
    case administratorRequired
    case failed

    var canContinue: Bool { self == .writable || self == .administratorRequired }

    init(_ result: CommandResult?) {
        switch result?.code {
        case 0: self = .writable
        case 77 where PatchFailure.needsManualLayoutOwner(result?.output ?? ""): self = .layoutOwnerRequired
        case 77: self = .administratorRequired
        default: self = .failed
        }
    }
}

enum PatchRunner {
    static func run(script: URL, action: PatchAction, app: URL) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [script.path, "--\(action.rawValue)", "--app", app.path] +
            (action == .checkPermissions ? [] : ["--open-after"])
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(code: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

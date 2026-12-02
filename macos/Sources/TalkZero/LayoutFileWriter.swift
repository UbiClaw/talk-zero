import Foundation
import CryptoKit
import Darwin

/// A writable resource inside a protected app folder does not require replacing
/// its directory entry. Keep its inode and length, and write only the known span.
enum LayoutFileWriter {
    typealias Writer = (Int32, [UInt8], off_t) -> Int
    static let systemWrite: Writer = { fd, bytes, offset in
        bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress!, $0.count, offset) }
    }
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func problem(_ message: String) -> NSError {
        NSError(domain: "TalkZero.LayoutWrite", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static func replace(arguments: [String], spec: PatchSpec, checkOnly: Bool = false, write: Writer = systemWrite) throws {
        guard arguments.count == 6 else { throw problem("파일 쓰기 인수가 올바르지 않습니다.") }
        let source = URL(fileURLWithPath: arguments[0]), target = URL(fileURLWithPath: arguments[1])
        let info = URL(fileURLWithPath: arguments[4])
        guard target.lastPathComponent == "FSMainViewController.nib",
              target.deletingLastPathComponent().lastPathComponent == "Resources",
              target.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist") == info else {
            throw problem("지원하지 않는 화면 파일 경로입니다.")
        }
        let replacement = try Data(contentsOf: source)
        guard digest(replacement) == arguments[3] else { throw problem("수정본 검증에 실패했습니다.") }
        if checkOnly && access(target.path, W_OK) != 0 {
            throw problem(String(cString: strerror(errno)))
        }
        let fd = open(target.path, (checkOnly ? O_RDONLY : O_RDWR) | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw problem(String(cString: strerror(errno))) }
        defer { close(fd) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        func read() throws -> Data {
            try handle.seek(toOffset: 0)
            return try handle.readToEnd() ?? Data()
        }
        func validate() throws {
            var opened = stat(), current = stat()
            let infoData = try Data(contentsOf: info)
            let values = try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any]
            for folder in [info.deletingLastPathComponent(), target.deletingLastPathComponent()] {
                let metadata = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard metadata.isDirectory == true, metadata.isSymbolicLink != true else {
                    throw problem("지원하지 않는 화면 파일 경로입니다.")
                }
            }
            guard fstat(fd, &opened) == 0, lstat(target.path, &current) == 0,
                  opened.st_ino == current.st_ino, opened.st_dev == current.st_dev,
                  current.st_mode & S_IFMT == S_IFREG,
                  values?["CFBundleIdentifier"] as? String == "com.kakao.KakaoTalkMac",
                  digest(infoData) == arguments[5] else {
                throw problem("작업 중 카카오톡이 변경되었습니다. 다시 확인해 주세요.")
            }
        }
        try validate()
        let original = try read()
        let range = spec.constraintOffset..<(spec.constraintOffset + 10)
        guard digest(original) == arguments[2], original.count == replacement.count,
              original.count >= range.upperBound else { throw problem("기존 화면 파일 검증에 실패했습니다.") }
        let allowed = Set(spec.patchedBytes.keys)
        let changed = Set(zip(original, replacement).enumerated().compactMap { index, bytes in
            bytes.0 == bytes.1 ? nil : index
        })
        guard changed.isSubset(of: allowed) else { throw problem("지원하지 않는 바이트 변경입니다.") }
        guard !checkOnly, !changed.isEmpty else { return }
        let previous = Array(original[range]), next = Array(replacement[range])
        try validate()
        do {
            guard write(fd, next, off_t(range.lowerBound)) == next.count else {
                throw problem(String(cString: strerror(errno)))
            }
            guard fsync(fd) == 0 else { throw problem(String(cString: strerror(errno))) }
            guard digest(try read()) == arguments[3] else { throw problem("수정 후 검증에 실패했습니다.") }
        } catch {
            let failure = error
            if digest(try read()) != arguments[2] {
                guard write(fd, previous, off_t(range.lowerBound)) == previous.count,
                      fsync(fd) == 0, digest(try read()) == arguments[2] else {
                    throw problem("직전 바이트 복구에 실패했습니다. 검증된 원본 백업으로 복구해 주세요.")
                }
            }
            throw failure
        }
    }
    static func run(arguments: [String]) -> Int32 {
        do {
            let checkOnly = arguments.count == 7 && arguments.last == "check"
            guard arguments.count == 6 || checkOnly, let resources = Bundle.main.resourceURL else {
                throw problem("파일 쓰기 인수가 올바르지 않습니다.")
            }
            let catalog = try PatchCatalog(url: resources.appendingPathComponent("Tools/PatchCatalog.plist"))
            let infoData = try Data(contentsOf: URL(fileURLWithPath: arguments[4]))
            let info = try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any]
            guard digest(infoData) == arguments[5],
                  let version = info?["CFBundleShortVersionString"] as? String,
                  let build = info?["CFBundleVersion"] as? String,
                  let spec = catalog.spec(version: version, build: build),
                  [spec.originalHash, spec.patchedHash].contains(arguments[3]) else {
                throw problem("지원하지 않는 카카오톡 또는 수정본입니다.")
            }
            try replace(arguments: Array(arguments.prefix(6)), spec: spec, checkOnly: checkOnly)
            return 0
        }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 1
        }
    }
}

import Foundation
import Darwin

@main struct WriteChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("talk-zero-write-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let resources = root.appendingPathComponent("KakaoTalk.app/Contents/Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        let target = resources.appendingPathComponent("FSMainViewController.nib")
        let info = resources.deletingLastPathComponent().appendingPathComponent("Info.plist")
        let infoData = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "com.kakao.KakaoTalkMac",
            "CFBundleShortVersionString": "26.10.0", "CFBundleVersion": "2010"
        ], format: .xml, options: 0)
        try infoData.write(to: info)
        var original = Data((0..<20831).map { UInt8(($0 * 37) % 256) })
        original[16683] = 19; original[16689] = 4; original[16692] = 4
        var patched = original
        patched[16683] = 8; patched[16689] = 3; patched[16692] = 3
        let catalogURL = root.appendingPathComponent("catalog.plist")
        try PropertyListSerialization.data(fromPropertyList: [
            "2010": ["Version": "26.10.0", "ConstraintOffset": 16683,
                     "OriginalSHA256": LayoutFileWriter.digest(original),
                     "PatchedSHA256": LayoutFileWriter.digest(patched)]
        ], format: .xml, options: 0).write(to: catalogURL)
        let catalog = try PatchCatalog(url: catalogURL)
        guard let spec = catalog.spec(version: "26.10.0", build: "2010") else {
            fatalError("The new build must have a patch profile")
        }
        precondition(catalog.spec(version: "26.9.0", build: "2010") == nil)
        try original.write(to: target)
        let source = root.appendingPathComponent("replacement.nib")
        func arguments(_ before: Data, _ after: Data) throws -> [String] {
            try after.write(to: source)
            return [source.path, target.path, LayoutFileWriter.digest(before),
                    LayoutFileWriter.digest(after), info.path, LayoutFileWriter.digest(infoData)]
        }
        let inode = try fm.attributesOfItem(atPath: target.path)[.systemFileNumber] as! NSNumber
        do {
            try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: resources.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: resources.path) }
            let hash = LayoutFileWriter.digest(original)
            let preflight = [target.path, target.path, hash, hash, info.path, LayoutFileWriter.digest(infoData)]
            try LayoutFileWriter.replace(arguments: preflight, spec: spec, checkOnly: true) { _, _, _ in
                fatalError("Permission checks must never write to the layout")
            }
            precondition((try! Data(contentsOf: target)) == original)
            try LayoutFileWriter.replace(arguments: arguments(original, patched), spec: spec)
            precondition((try! Data(contentsOf: target)) == patched)
            try LayoutFileWriter.replace(arguments: arguments(patched, original), spec: spec)
            precondition((try! Data(contentsOf: target)) == original)
        }
        let finalInode = try fm.attributesOfItem(atPath: target.path)[.systemFileNumber] as! NSNumber
        precondition(finalInode == inode)
        let backup = root.appendingPathComponent("original-backup.nib")
        try original.write(to: backup)
        var partial = original; partial[16683] = 8
        try partial.write(to: target)
        precondition(PatchSnapshot.inspect(appURL: resources.deletingLastPathComponent().deletingLastPathComponent(),
                                          catalog: catalog, backupURL: backup).kind == .recoverable)
        try LayoutFileWriter.replace(arguments: arguments(partial, original), spec: spec)
        precondition((try! Data(contentsOf: target)) == original)
        var calls = 0
        do {
            try LayoutFileWriter.replace(arguments: arguments(original, patched), spec: spec, write: { fd, bytes, offset in
                calls += 1
                return LayoutFileWriter.systemWrite(fd, calls == 1 ? Array(bytes.prefix(2)) : bytes, offset)
            })
            fatalError("Partial write must fail")
        } catch {}
        precondition(calls == 2)
        precondition((try! Data(contentsOf: target)) == original)
        var invalid = patched; invalid[10] ^= 1
        do {
            try LayoutFileWriter.replace(arguments: arguments(original, invalid), spec: spec)
            fatalError("Unexpected byte must be rejected")
        } catch {}
        precondition((try! Data(contentsOf: target)) == original)
        let changedInfoArgs = try arguments(original, patched)
        try (infoData + Data("\n".utf8)).write(to: info)
        do {
            try LayoutFileWriter.replace(arguments: changedInfoArgs, spec: spec)
            fatalError("Changed app must be rejected")
        } catch {}
        precondition((try! Data(contentsOf: target)) == original)
        try infoData.write(to: info)
        let outside = root.appendingPathComponent("outside.nib")
        try original.write(to: outside)
        try fm.removeItem(at: target)
        try fm.createSymbolicLink(at: target, withDestinationURL: outside)
        do {
            try LayoutFileWriter.replace(arguments: arguments(original, patched), spec: spec)
            fatalError("Symlink must be rejected")
        } catch {}
        precondition((try! Data(contentsOf: outside)) == original)
        print("Writable-file checks passed: protected parent, apply/restore, inode retained, partial write rollback, unexpected bytes, changed app, symlink.")
    }
}

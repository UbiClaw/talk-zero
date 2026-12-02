import Foundation
import CoreFoundation
import Darwin

enum AppManagementPermission: Int32 {
    case allowed = 0
    case needsAuthorization = 1
    case unavailable = 2

    static let probeArgument = "--check-app-management"

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32

    // macOS has no public App Management query. Ask TCC about this process
    // without requesting access or opening another app's files for writing.
    private static let preflight: Preflight? = {
        guard let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY | RTLD_LOCAL),
              let symbol = dlsym(framework, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    static func probeCurrentProcess() -> Self {
        Self(preflightResult: preflight?("kTCCServiceSystemPolicyAppBundles" as CFString, nil))
    }

    static func check() -> Self {
        guard let executable = Bundle.main.executableURL else { return .unavailable }
        // TCC preflight can cache its first answer for the lifetime of a process.
        // Run the same signed executable again so it checks its own current grant.
        let probe = Process()
        probe.executableURL = executable
        probe.arguments = [probeArgument]
        do {
            try probe.run()
            probe.waitUntilExit()
        } catch {
            return .unavailable
        }
        guard probe.terminationReason == .exit else { return .unavailable }
        return Self(rawValue: probe.terminationStatus) ?? .unavailable
    }

    init(preflightResult: Int32?) {
        switch preflightResult {
        case 0: self = .allowed
        case 1, 2: self = .needsAuthorization
        default: self = .unavailable
        }
    }
}

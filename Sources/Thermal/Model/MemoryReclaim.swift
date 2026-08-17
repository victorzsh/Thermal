import Foundation

/// Reclaiming memory machine-wide on macOS means `/usr/sbin/purge`, which drops
/// the unified buffer cache and lets the compressor give its pages back.
///
/// There is no unprivileged path to it: `purge` is `root:wheel` and not setuid,
/// and the sysctls behind `memory_pressure` are equally root-only. So this asks
/// for authorisation every time, through AppleScript's `do shell script … with
/// administrator privileges` — the dialog is then attributed to Thermal, and no
/// privileged helper has to be installed, signed, and kept alive to hold a
/// permission the app needs a few seconds a day.
///
/// The deliberate non-goal is the trick the "memory cleaner" apps use:
/// allocating a large block to force everything else out. That does lower the
/// used figure, and it does it by pushing live working sets into swap, which is
/// slower afterwards than doing nothing at all.
enum MemoryReclaim {
    enum Failure: Error {
        /// The authorisation dialog was dismissed. Not an error worth reporting.
        case cancelled
        case unavailable
        case failed(String)

        var message: String {
            switch self {
            case .cancelled: ""
            case .unavailable: "This Mac has no /usr/sbin/purge, so there is nothing to run."
            case .failed(let detail): detail
            }
        }
    }

    private static let purgePath = "/usr/sbin/purge"

    /// `NSAppleScript` is not thread-safe, so every use goes through this one
    /// queue — off the main thread, because `purge` takes seconds on a machine
    /// with a large cache and the authorisation dialog is modal on top of that.
    private static let queue = DispatchQueue(label: "com.thermal.reclaim")

    static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: purgePath)
    }

    static func purge() async throws {
        guard isAvailable else { throw Failure.unavailable }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard
                    let script = NSAppleScript(
                        source: "do shell script \"\(purgePath)\" with administrator privileges")
                else {
                    continuation.resume(throwing: Failure.failed("Could not build the request."))
                    return
                }

                var error: NSDictionary?
                script.executeAndReturnError(&error)

                guard let error else {
                    continuation.resume()
                    return
                }

                // -128 is userCanceledErr: the password dialog was dismissed.
                let code = error[NSAppleScript.errorNumber] as? Int ?? 0
                if code == -128 {
                    continuation.resume(throwing: Failure.cancelled)
                } else {
                    let detail =
                        error[NSAppleScript.errorMessage] as? String
                        ?? "purge failed (error \(code))."
                    continuation.resume(throwing: Failure.failed(detail))
                }
            }
        }
    }
}

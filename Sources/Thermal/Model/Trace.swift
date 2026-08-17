import Foundation

/// Opt-in timing output, enabled with `THERMAL_TRACE=1`. Off by default so it
/// costs nothing in normal use — a monitor that profiles itself on every tick
/// would defeat the point.
enum Trace {
    static let enabled = ProcessInfo.processInfo.environment["THERMAL_TRACE"] == "1"

    static func ms(from start: DispatchTime, to end: DispatchTime) -> Double {
        Double(end.uptimeNanoseconds &- start.uptimeNanoseconds) / 1_000_000
    }

    static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        FileHandle.standardError.write(Data(("[thermal] " + message() + "\n").utf8))
    }

    /// Times a block and reports it under `label`.
    @discardableResult
    static func measure<T>(_ label: String, _ body: () -> T) -> T {
        guard enabled else { return body() }
        let start = DispatchTime.now()
        let result = body()
        log("\(label) \(String(format: "%.1f", ms(from: start, to: .now()))) ms")
        return result
    }
}

import Foundation

/// One app's share of the machine, with its processes folded together.
///
/// A modern app is not one process. Chrome runs one per tab, Xcode farms out
/// to a dozen helpers, and an Electron app splits into a main process and a
/// renderer. Ranking raw processes puts five "Google Chrome Helper" rows in the
/// top ten and answers no question the user actually has.
struct AppUsage: Identifiable, Sendable {
    var id: String { name }

    let name: String
    /// Percent of one core, summed over the app's processes.
    let cpuPercent: Double
    let memBytes: UInt64
    /// CPU-seconds accumulated by the app's processes over their lifetimes.
    let cpuTotalSeconds: Double
    let processCount: Int
    /// The oldest of the app's processes, which is when the app itself started.
    let startSec: UInt64
    /// True when every process folded in here is restricted, so the figures are
    /// unknown rather than zero.
    let restricted: Bool
    /// Where the group's heaviest process lives on disk. A name like
    /// `com.apple.WebKit.WebContent` is accurate but says nothing on its own;
    /// the path is what lets someone place it.
    let samplePath: String
    /// Every process folded into this entry that we are allowed to signal.
    /// Quitting an app means asking all of them, not just the busiest one.
    let killablePids: [Int32]

    var canQuit: Bool { !killablePids.isEmpty }

    /// Whether quitting this would actually stick.
    ///
    /// A launchd-managed daemon comes straight back — `cloudd` is running again
    /// seconds after it is signalled — so offering to close one is advice that
    /// cannot work. Apps in a bundle, and dev servers the user started, stay
    /// closed.
    let staysClosed: Bool

    /// What this process does, in one plain sentence, when it is one of the
    /// system daemons people find at the top of the list and cannot identify.
    var explanation: String? { ProcessGlossary.describe(name) }

    static func group(_ processes: [ProcessRow]) -> [AppUsage] {
        var byName: [String: Accumulator] = [:]
        byName.reserveCapacity(256)
        for process in processes {
            byName[appName(for: process), default: Accumulator()].add(process)
        }
        return byName.map { AppUsage(name: $0.key, accumulator: $0.value) }
    }

    private init(name: String, accumulator: Accumulator) {
        self.name = name
        cpuPercent = accumulator.cpuPercent
        memBytes = accumulator.memBytes
        cpuTotalSeconds = accumulator.cpuTotalSeconds
        processCount = accumulator.processCount
        startSec = accumulator.startSec
        restricted = accumulator.readableCount == 0
        samplePath = accumulator.samplePath
        killablePids = accumulator.killablePids
        staysClosed = accumulator.fromBundle || accumulator.isDev
    }

    private struct Accumulator {
        var cpuPercent: Double = 0
        var memBytes: UInt64 = 0
        var cpuTotalSeconds: Double = 0
        var processCount = 0
        var readableCount = 0
        var startSec: UInt64 = .max
        var samplePath = ""
        var killablePids: [Int32] = []
        var fromBundle = false
        var isDev = false
        private var samplePathWeight: UInt64 = 0

        mutating func add(_ process: ProcessRow) {
            processCount += 1
            if process.startSec > 0 { startSec = min(startSec, process.startSec) }
            if process.killable { killablePids.append(process.pid) }
            if process.path.contains(".app/") { fromBundle = true }
            if process.kind == .dev { isDev = true }
            if process.path.isEmpty == false, process.memBytes >= samplePathWeight {
                samplePathWeight = process.memBytes
                samplePath = process.path
            }
            guard !process.restricted else { return }
            readableCount += 1
            cpuPercent += process.cpuPercent
            memBytes += process.memBytes
            cpuTotalSeconds += process.cpuTotalSeconds
        }
    }

    /// The name to file a process under.
    ///
    /// The outermost `.app` in the path, because helpers are nested inside
    /// their parent's bundle — a Chrome renderer lives at
    /// `/Applications/Google Chrome.app/Contents/Frameworks/…/Google Chrome
    /// Helper.app/Contents/MacOS/…`, and the first bundle in that path is the
    /// one the user recognises. Anything that is not in a bundle — daemons,
    /// CLI tools, dev servers — keeps its own name.
    static func appName(for process: ProcessRow) -> String {
        guard let bundle = outermostBundleName(in: process.path) else {
            return process.name.isEmpty ? "—" : process.name
        }
        return bundle
    }

    private static func outermostBundleName(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        let uptoBundle = path[path.startIndex ..< range.lowerBound]
        guard let lastSlash = uptoBundle.lastIndex(of: "/") else { return nil }
        let name = uptoBundle[uptoBundle.index(after: lastSlash)...]
        return name.isEmpty ? nil : String(name)
    }

    /// The heaviest `limit` entries by `value`, picked without sorting the whole
    /// list. Only ever a handful are shown, and this runs on every redraw.
    static func top(_ apps: [AppUsage], limit: Int, by value: (AppUsage) -> Double) -> [AppUsage] {
        var top: [AppUsage] = []
        top.reserveCapacity(limit + 1)
        for app in apps {
            let score = value(app)
            guard score > 0 else { continue }
            if top.count == limit, score <= value(top[limit - 1]) { continue }
            let slot = top.firstIndex { score > value($0) } ?? top.count
            top.insert(app, at: slot)
            if top.count > limit { top.removeLast() }
        }
        return top
    }
}

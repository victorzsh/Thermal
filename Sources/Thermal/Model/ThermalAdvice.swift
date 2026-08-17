import Foundation

/// One suggestion for a Mac that is running hot, with the action that carries
/// it out when there is one.
struct ThermalTip: Identifiable {
    enum Action {
        /// Ask an app to quit, the same SIGTERM every other action here sends.
        case quit(AppUsage)
        /// Shut down every booted simulator.
        case shutDownSimulators(Int)
    }

    let id: String
    let symbol: String
    let text: String
    var action: Action?
}

/// Turns a snapshot into advice.
///
/// The point of this file is that generic advice is worthless — "close
/// unnecessary apps" is something the user already knew and cannot act on. What
/// is worth saying is *which* app, with its figure, and a button that closes it.
/// So every tip here is derived from what is actually running, and the two or
/// three lines of general advice at the end are the ones no reading of the
/// process list could produce: where the heat physically goes.
enum ThermalAdvice {
    /// Above this an app is genuinely part of why the machine is hot, rather
    /// than merely the top of a quiet list.
    private static let hogThreshold: Double = 40

    static func tips(
        snapshot: Snapshot,
        apps: [AppUsage],
        pressure: ProcessInfo.ThermalState,
        ownPid: Int32
    ) -> [ThermalTip] {
        var tips: [ThermalTip] = []

        if pressure == .serious || pressure == .critical {
            tips.append(
                ThermalTip(
                    id: "pressure",
                    symbol: "exclamationmark.triangle.fill",
                    text: "macOS has put this Mac at "
                        + "\(pressure == .critical ? "critical" : "serious")"
                        + " thermal pressure — it is already slowing the chip down and holding "
                        + "back background work. Whatever you close now buys speed back "
                        + "immediately."
                ))
        }

        // The heaviest apps, named with their figures. Restricted to what we can
        // actually signal: suggesting that a system daemon be closed is advice
        // that cannot be taken, and launchd would restart it in seconds anyway.
        let hogs = AppUsage.top(apps, limit: 3, by: \.cpuPercent)
            .filter { $0.cpuPercent >= hogThreshold && $0.canQuit && $0.staysClosed }
            .filter { !$0.killablePids.contains(ownPid) }
        for app in hogs.prefix(2) {
            tips.append(
                ThermalTip(
                    id: "app-\(app.name)",
                    symbol: "bolt.fill",
                    text: "\(app.name) is using \(Format.percent(app.cpuPercent)) of a core"
                        + (app.processCount > 1 ? " across \(app.processCount) processes" : "")
                        + ". Work is what makes heat — closing it is the fastest way down.",
                    action: .quit(app)
                ))
        }

        let simulators = snapshot.simulators.filter(\.booted)
        if !simulators.isEmpty {
            let cpu = simulators.reduce(0) { $0 + $1.cpuPercent }
            let processes = simulators.reduce(0) { $0 + $1.processCount }
            tips.append(
                ThermalTip(
                    id: "simulators",
                    symbol: "iphone.gen3",
                    text: (simulators.count == 1
                        ? "One simulator is booted"
                        : "\(simulators.count) simulators are booted")
                        + " — \(processes) processes drawing "
                        + "\(Format.percent(cpu)) of a core between them, whether or not you are "
                        + "using them.",
                    action: .shutDownSimulators(simulators.count)
                ))
        }

        // Heat with nothing running is a different problem from heat under
        // load, and the useful advice for it is the opposite one.
        if snapshot.system.cpuBusy < 25, hogs.isEmpty {
            tips.append(
                ThermalTip(
                    id: "idle-heat",
                    symbol: "sun.max.fill",
                    text: "Barely anything is using the CPU, so this heat is not coming from "
                        + "work. Direct sunlight, a warm room, or a blocked vent will do it — "
                        + "as will a Spotlight re-index or a Time Machine backup that has just "
                        + "finished."
                ))
        }

        if let fanLoad = snapshot.thermals.fanLoad {
            tips.append(
                fanLoad >= 0.85
                    ? ThermalTip(
                        id: "fans",
                        symbol: "fan.fill",
                        text: "The fans are at \(Format.decimal(fanLoad * 100, places: 0))% of "
                            + "their ceiling, so cooling has nothing left to give. From here the "
                            + "chip slows down instead."
                    )
                    : ThermalTip(
                        id: "fans",
                        symbol: "fan",
                        text: "The fans are at \(Format.decimal(fanLoad * 100, places: 0))% of "
                            + "their ceiling — there is cooling headroom left, so expect this Mac "
                            + "to get louder before it gets slower."
                    ))
        } else if snapshot.thermals.fans.isEmpty {
            tips.append(
                ThermalTip(
                    id: "fanless",
                    symbol: "wind",
                    text: "This Mac has no fan — it sheds heat through its case. Air around the "
                        + "case is the whole of its cooling, so what it is sitting on matters "
                        + "more here than on any other Mac."
                ))
        }

        tips.append(
            ThermalTip(
                id: "surface",
                symbol: "laptopcomputer",
                text: "Cushions, beds and laps block the vents and the case both. A hard flat "
                    + "surface, or anything that lifts the back edge, is worth several degrees."
            ))

        if snapshot.battery.present, snapshot.battery.charging {
            tips.append(
                ThermalTip(
                    id: "charging",
                    symbol: "bolt.badge.clock",
                    text: "It is charging, which puts a few watts of its own heat right next to "
                        + "the logic board. On a full battery, unplugging while it cools helps."
                ))
        }

        return tips
    }
}

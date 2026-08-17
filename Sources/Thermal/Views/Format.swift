import SwiftUI

enum Format {
    /// Compact byte sizes. Values are already in the MB-to-GB range for almost
    /// every row, so the unit is chosen per value rather than fixed.
    static func bytes(_ value: UInt64) -> String {
        let mb = Double(value) / 1_048_576
        if mb >= 1024 {
            return decimal(mb / 1024, places: 2) + " GB"
        }
        if mb >= 100 {
            return decimal(mb, places: 0) + " MB"
        }
        return decimal(mb, places: 1) + " MB"
    }

    static func percent(_ value: Double) -> String {
        value >= 100 ? decimal(value, places: 0) + "%" : decimal(value, places: 1) + "%"
    }

    /// Fixed-point formatting done in integer arithmetic.
    ///
    /// `String(format:)` goes through NSString and costs a few microseconds a
    /// call. Every visible table cell formats two or three numbers on every
    /// tick, so this is one of the few places in the UI where the difference
    /// between "cheap" and "almost free" is measurable.
    static func decimal(_ value: Double, places: Int) -> String {
        guard value.isFinite else { return "0" }

        let scale: Double = places == 0 ? 1 : (places == 1 ? 10 : 100)
        let scaled = (value * scale).rounded()
        // Beyond this the Int64 conversion is meaningless anyway, and no figure
        // this app reports gets near it.
        guard abs(scaled) < 9e15 else { return "0" }

        let negative = scaled < 0
        let units = Int64(abs(scaled))
        if places == 0 {
            return negative ? "-\(units)" : "\(units)"
        }

        let divisor: Int64 = places == 1 ? 10 : 100
        var text = negative ? "-" : ""
        text += String(units / divisor)
        text += "."
        let fraction = units % divisor
        if places == 2 && fraction < 10 { text += "0" }
        text += String(fraction)
        return text
    }

    /// A span of CPU time, as "3h 12m" / "12m 30s" / "45s". Distinct from
    /// `uptime` in that it takes a duration rather than a start instant.
    static func duration(seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total <= 0 { return "0s" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(total % 60)s" }
        return "\(total)s"
    }

    /// How long the machine has been up, led by days because that is the unit
    /// the question is usually asked in.
    static func uptimeSpan(seconds: UInt64) -> String {
        guard seconds > 0 else { return "—" }
        let total = Int(seconds)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        if days > 0 { return days == 1 ? "1 day, \(hours)h" : "\(days) days, \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    /// A count of minutes, as "2h 15m" or "45m".
    static func minutes(_ value: Int) -> String {
        guard value > 0 else { return "—" }
        let hours = value / 60
        return hours > 0 ? "\(hours)h \(value % 60)m" : "\(value)m"
    }

    /// Wall-clock age of a process, as "2d 4h" / "3h 12m" / "45s".
    static func uptime(since startSec: UInt64) -> String {
        guard startSec > 0 else { return "—" }
        let seconds = Int(Date().timeIntervalSince1970) - Int(startSec)
        guard seconds > 0 else { return "0s" }

        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(seconds)s"
    }
}

/// Colour ramp shared by every meter and CPU cell, so "how loaded is this"
/// reads the same everywhere.
func loadColor(forPercent value: Double) -> Color {
    switch value {
    case ..<50: .green
    case ..<80: .orange
    default: .red
    }
}

extension TemperatureZone {
    /// The same green-orange-red ramp every load in the app uses, with a cool
    /// blue below it. Heat is the one quantity where the low end means
    /// something of its own rather than just "less" — a chip that is cold is
    /// idle, which is worth a colour rather than a paler green.
    var color: Color {
        switch self {
        case .cool: .blue
        case .normal: .green
        case .warm: .orange
        case .hot: .red
        }
    }
}

import SwiftUI

/// A labelled bar with a sparkline of its recent history behind it.
struct Meter: View {
    let title: String
    /// 0-100.
    let value: Double
    let caption: String
    let history: [Double]
    /// What the figure means, in plain language, on hover.
    var help: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Both shrink rather than wrap. A caption that takes a second line
            // pushes its meter's bar below the ones beside it, which is the
            // difference between three meters and three loose panels.
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text(caption)
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }

            ZStack(alignment: .leading) {
                Sparkline(values: history)
                    .stroke(loadColor(forPercent: value).opacity(0.7), lineWidth: 1.5)
                    .background(
                        Sparkline(values: history, closed: true)
                            .fill(loadColor(forPercent: value).opacity(0.15))
                    )
                    .frame(height: 34)
            }
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 5))

            ProgressView(value: min(max(value, 0), 100), total: 100)
                .tint(loadColor(forPercent: value))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help(help)
    }
}

/// Plots values (each 0-100) left to right, oldest first.
struct Sparkline: Shape {
    let values: [Double]
    var closed = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }

        let step = rect.width / CGFloat(values.count - 1)
        func point(_ index: Int) -> CGPoint {
            let clamped = min(max(values[index], 0), 100) / 100
            return CGPoint(
                x: rect.minX + CGFloat(index) * step,
                y: rect.maxY - CGFloat(clamped) * rect.height
            )
        }

        path.move(to: point(0))
        for index in 1 ..< values.count {
            path.addLine(to: point(index))
        }

        if closed {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

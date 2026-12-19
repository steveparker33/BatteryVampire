import SwiftUI
import Charts

/// How hard the Mac is using the battery right now.
enum PowerLevel: Equatable {
    case calm
    case busy
    case drainingFast

    var title: String {
        switch self {
        case .calm: return "Calm"
        case .busy: return "Busy"
        case .drainingFast: return "Draining fast"
        }
    }

    var color: Color {
        switch self {
        case .calm: return .green
        case .busy: return .yellow
        case .drainingFast: return .red
        }
    }

    /// Uses battery % per hour, so a small battery reaches "Busy" at fewer watts than a big one.
    static func from(watts: Double, fullBatteryWh: Double) -> PowerLevel {
        guard fullBatteryWh > 0 else { return .calm }
        let percentPerHour = watts / fullBatteryWh * 100
        if percentPerHour < Thresholds.calmMaxBatteryPercentPerHour { return .calm }
        if percentPerHour < Thresholds.drainingFastMinBatteryPercentPerHour { return .busy }
        return .drainingFast
    }
}

/// One point of the sparkline.
struct WattPoint: Identifiable, Equatable {
    let time: Date
    let watts: Double
    var id: Date { time }
}

/// The card at the top of the popup: big watts number, level label, last-hour sparkline, one sentence.
struct PowerCard: View {
    let watts: Double
    let level: PowerLevel
    let sentence: String
    let points: [WattPoint]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Self.wattsText(watts))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("W")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .fixedSize()  // never wrap "31 W" onto two lines; the sparkline shrinks instead
                StatusLabel(title: level.title, color: level.color)
                Spacer(minLength: 8)
                sparkline
            }
            Text(sentence)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
        .accessibilityElement(children: .combine)
    }

    /// Needs at least 2 points to draw a line; until then the space stays empty.
    @ViewBuilder private var sparkline: some View {
        if points.count >= 2 {
            Chart(points) { point in
                LineMark(x: .value("Time", point.time), y: .value("Watts", point.watts))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(level.color)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .frame(minWidth: 40, maxWidth: 100)
            .frame(height: 30)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Pure logic (tested)

    /// Whole watts; "<1" for tiny values so it never says "0".
    static func wattsText(_ watts: Double) -> String {
        watts < 0.5 ? "<1" : "\(Int(watts.rounded()))"
    }

    /// "About 9 hours left at this rate" on battery, "Charging" / "Plugged in" otherwise.
    static func sentence(watts: Double, remainingWh: Double, isCharging: Bool, isPluggedIn: Bool) -> String {
        if isCharging { return "Charging" }
        if isPluggedIn { return "Plugged in" }  // e.g. battery full or charging paused at 80%
        guard watts > 0 else { return "" }
        return timeLeftText(hours: max(0, remainingWh) / watts)
    }

    static func timeLeftText(hours: Double) -> String {
        if hours >= 24 { return "More than a day left at this rate" }
        let minutes = Int((hours * 60 / 5).rounded()) * 5  // nearest 5 minutes
        if minutes < 5 { return "Less than 5 minutes left at this rate" }
        if minutes < 60 { return "About \(minutes) minutes left at this rate" }
        let wholeHours = max(1, Int(hours.rounded()))
        return wholeHours == 1 ? "About 1 hour left at this rate" : "About \(wholeHours) hours left at this rate"
    }

    /// Watts from the last hour of samples, plus the reading taken right now at the end.
    static func sparklinePoints(samples: [HistorySample], now: Date, currentWatts: Double) -> [WattPoint] {
        let cutoff = now.addingTimeInterval(-60 * 60)
        let saved = samples
            .filter { $0.time >= cutoff && $0.time < now }
            .compactMap { sample in sample.watts.map { WattPoint(time: sample.time, watts: $0) } }
        return saved + [WattPoint(time: now, watts: currentWatts)]
    }
}

/// Colored dot + text on a light tint. The text stays .primary so yellow is readable in light mode.
struct StatusLabel: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.18), in: Capsule())
        .fixedSize()
    }
}

extension View {
    /// The rounded card look of the popup: soft background and thin border, fine in light and dark mode.
    func cardStyle() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08)))
    }
}

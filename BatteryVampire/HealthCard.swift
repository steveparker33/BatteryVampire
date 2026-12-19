import SwiftUI

/// How worn out the battery is, from the health %.
enum HealthLevel: Equatable {
    case good
    case fair
    case replaceSoon

    var title: String {
        switch self {
        case .good: return "Good"
        case .fair: return "Fair"
        case .replaceSoon: return "Replace soon"
        }
    }

    var color: Color {
        switch self {
        case .good: return .green
        case .fair: return .yellow
        case .replaceSoon: return .red
        }
    }

    var sentence: String {
        switch self {
        case .good: return "Your battery is in good shape."
        case .fair: return "Your battery is getting older, but it still works fine."
        case .replaceSoon: return "Your battery is getting old. Consider a battery service."
        }
    }

    /// Uses the rounded % the user sees, so "80%" is never labeled "Fair".
    static func from(healthPercent: Double) -> HealthLevel {
        let shown = healthPercent.rounded()
        if shown >= Thresholds.goodMinHealthPercent { return .good }
        if shown >= Thresholds.fairMinHealthPercent { return .fair }
        return .replaceSoon
    }
}

/// One line of the details grid, e.g. "Cycles" – "36".
struct HealthFact: Equatable {
    let label: String
    let value: String
}

/// Compact "Battery health" row near the bottom of the popup. Click it to see the details.
struct HealthCard: View {
    let health: BatteryHealth
    @State private var isExpanded = false

    private var level: HealthLevel { .from(healthPercent: health.healthPercent) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)

            if isExpanded {
                details.transition(.opacity)
            }
        }
        .cardStyle()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "battery.100percent")
                .foregroundStyle(.secondary)
            Text("Battery health")
            Spacer(minLength: 8)
            Text(Self.percentText(health.healthPercent))
                .fontWeight(.semibold)
                .monospacedDigit()
            StatusLabel(title: level.title, color: level.color)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .contentShape(Rectangle())  // the whole row is clickable, not only the text
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                ring
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(Self.facts(health), id: \.label) { fact in
                        GridRow {
                            Text(fact.label).foregroundStyle(.secondary)
                            Text(fact.value).monospacedDigit()
                        }
                    }
                }
                .font(.callout)
            }
            Text(level.sentence)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Small ring gauge: the colored part is the health %.
    private var ring: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.1), lineWidth: 6)
            Circle()
                .trim(from: 0, to: health.healthPercent / 100)
                .stroke(level.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))  // start at the top
            Text(Self.percentText(health.healthPercent))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 54, height: 54)
        .accessibilityHidden(true)  // the same % is already in the row above
    }

    // MARK: - Pure logic (tested)

    static func percentText(_ percent: Double) -> String {
        "\(Int(percent.rounded()))%"
    }

    static func temperatureText(_ celsius: Double) -> String {
        "\(Int(celsius.rounded())) °C"
    }

    /// Only the facts this Mac reports; missing ones are left out (not shown as "0").
    static func facts(_ health: BatteryHealth) -> [HealthFact] {
        var facts: [HealthFact] = []
        if let cycles = health.cycleCount {
            facts.append(HealthFact(label: "Cycles", value: "\(cycles)"))
        }
        if let celsius = health.temperatureCelsius {
            facts.append(HealthFact(label: "Temperature", value: temperatureText(celsius)))
        }
        if let condition = health.condition {
            facts.append(HealthFact(label: "Condition", value: condition))
        }
        return facts
    }
}

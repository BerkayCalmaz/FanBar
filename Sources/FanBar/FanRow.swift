import SwiftUI

struct FanRow: View {
    let fan: FanReading
    let animating: Bool

    private var controlDescription: String {
        if fan.forced {
            return fan.rpm < fan.minRpm ? "spinning up to \(fan.targetRpm.formatted())" : "target \(fan.targetRpm.formatted())"
        }
        return fan.rpm == 0 ? "stopped by macOS" : "macOS control"
    }

    var body: some View {
        HStack(spacing: 12) {
            SpinningFanIcon(rpm: fan.rpm, animating: animating)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Fan \(fan.index + 1)").font(.callout.weight(.medium))
                    Spacer()
                    Text(fan.rpm.formatted())
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Text("rpm").font(.caption).foregroundStyle(.secondary)
                }
                RangeBar(actualFraction: fan.actualFraction,
                         targetFraction: fan.forced ? fan.targetFraction : nil,
                         tint: fan.forced ? .accentColor : .gray)
                Text("\(fan.minRpm.formatted())–\(fan.maxRpm.formatted()) rpm · \(controlDescription)")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

struct RangeBar: View {
    let actualFraction: Double
    let targetFraction: Double?
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(tint.gradient)
                    .frame(width: max(6, geometry.size.width * actualFraction))
                if let targetFraction {
                    Rectangle().fill(Color.primary.opacity(0.55))
                        .frame(width: 2, height: geometry.size.height + 4)
                        .offset(x: (geometry.size.width - 2) * targetFraction)
                }
            }
        }
        .frame(height: 6)
        .opacity(actualFraction == 0 && targetFraction == nil ? 0.5 : 1)
        .animation(.easeOut(duration: 0.6), value: actualFraction)
    }
}

struct SpinningFanIcon: View {
    let rpm: Int
    let animating: Bool
    @State private var spin = SpinState()

    var body: some View {
        // NSPopover keeps this view alive while closed; an unpaused timeline re-lays out the panel every frame.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { context in
            // Spinning at the real rpm would alias into a strobe, so the speed is scaled down.
            Image(systemName: "fan.fill")
                .font(.system(size: 20))
                .rotationEffect(.degrees(spin.advance(to: context.date, degreesPerSecond: Double(rpm) * 0.13)))
        }
        .frame(width: 28, height: 28)
        .foregroundStyle(.secondary)
    }
}

private final class SpinState {
    private var angle = 0.0
    private var lastDate: Date?

    func advance(to date: Date, degreesPerSecond: Double) -> Double {
        if let lastDate { angle += date.timeIntervalSince(lastDate) * degreesPerSecond }
        lastDate = date
        angle = angle.truncatingRemainder(dividingBy: 360)
        return angle
    }
}

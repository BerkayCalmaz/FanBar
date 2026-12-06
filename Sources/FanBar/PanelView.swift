import AppKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: FanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if let message = model.readError ?? model.commandError { errorBanner(message) }
            controlSection
            if let snapshot = model.snapshot {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Fans")
                    ForEach(snapshot.fans) { FanRow(fan: $0, animating: model.panelVisible) }
                }
                temperatureGrid(snapshot.temperatures)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 330)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text("CPU").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                if let cpu = model.snapshot?.cpu {
                    Text(String(format: "%.0f°", cpu.maxCelsius))
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .foregroundStyle(heatColor(cpu.maxCelsius))
                        .monospacedDigit()
                } else {
                    Text("—").font(.system(size: 38, weight: .semibold, design: .rounded))
                }
            }
            Spacer()
            Picker("", selection: Binding(
                get: { model.isManual },
                set: { manual in manual ? model.apply(percent: Int(model.manualPercent)) : model.setAuto() }
            )) {
                Text("Auto").tag(false)
                Text("Manual").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
        }
    }

    private var controlSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel(text: "Speed")
                Spacer()
                ProgressView().controlSize(.mini).opacity(model.pendingSetting == nil ? 0 : 1)
                Text("\(Int(model.manualPercent))%")
                    .font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
            }
            Slider(value: $model.manualPercent, in: 0...100, step: 1) { editing in
                model.isDragging = editing
                if !editing { model.apply(percent: Int(model.manualPercent)) }
            }
            .opacity(model.isManual || model.isDragging ? 1 : 0.55)

            HStack {
                if let fans = model.snapshot?.fans {
                    Text("≈ " + fans.map { $0.rpm(atPercent: Int(model.manualPercent)).formatted() }
                        .joined(separator: " / ") + " rpm")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                ForEach([25, 50, 75], id: \.self) { percent in
                    Button("\(percent)") { model.apply(percent: percent) }
                }
                Button("Max") { model.apply(percent: 100) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if !model.isManual {
                Text("macOS is controlling the fans. Drag the slider or pick a preset to take over.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func temperatureGrid(_ temperatures: [TemperatureReading]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Temperatures")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(temperatures) { temperature in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(temperature.group).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        Text(String(format: "%.0f°", temperature.maxCelsius))
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .foregroundStyle(heatColor(temperature.maxCelsius))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).font(.caption).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.12)))
    }

    private var footer: some View {
        HStack {
            Toggle("Open at Login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                .toggleStyle(.switch).controlSize(.mini).font(.caption)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless).font(.caption)
        }
    }
}

private struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.6)
    }
}

private func heatColor(_ celsius: Double) -> Color {
    switch celsius {
    case ..<60: return .green
    case ..<75: return .yellow
    case ..<88: return .orange
    default: return .red
    }
}

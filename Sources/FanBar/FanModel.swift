import Combine
import Foundation
import ServiceManagement

struct FanSetting: Equatable {
    let manual: Bool
    let percent: Int

    static let automatic = FanSetting(manual: false, percent: 0)
    var label: String { manual ? "\(percent)%" : "Auto" }
    var helperArguments: [String] { manual ? ["pct", String(percent)] : ["auto"] }

    func isReflected(in snapshot: Snapshot) -> Bool {
        guard manual else { return !snapshot.anyForced }
        return snapshot.fans.allSatisfy { $0.forced && abs($0.targetPercent - percent) <= 1 }
    }
}

final class FanModel: ObservableObject {
    // The SMC keeps reporting the previous mode and target for up to ~1 s after a write.
    private static let settleTimeout: TimeInterval = 5

    @Published var snapshot: Snapshot?
    @Published var readError: String?
    @Published var commandError: String?
    @Published var manualPercent: Double = 50
    @Published var isDragging = false
    @Published private(set) var pendingSetting: FanSetting?
    @Published private(set) var commandInFlight = false
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled
    @Published var panelVisible = false

    private let workQueue = DispatchQueue(label: "fanbar.work")
    private var readingInFlight = false
    private var queuedSetting: FanSetting?
    private var pendingDeadline: Date?
    // Bumped after every write so reads that raced a write are thrown away.
    private var writeGeneration = 0

    var isManual: Bool { pendingSetting?.manual ?? snapshot?.anyForced ?? false }

    func refresh() {
        if readingInFlight { return }
        readingInFlight = true
        let generationAtStart = writeGeneration
        workQueue.async {
            var parsed: Snapshot?
            var errorMessage: String?
            do {
                let result = try Helper.readStatus()
                if result.exitCode == 0 {
                    parsed = try parseStatus(result.stdout)
                } else {
                    errorMessage = "smcfan status exited \(result.exitCode): \(result.stderr)"
                }
            } catch let error as StatusParseError {
                errorMessage = error.description
            } catch {
                errorMessage = "Could not run \(Helper.path): \(error.localizedDescription)\n\(Helper.installHint)"
            }
            DispatchQueue.main.async {
                self.readingInFlight = false
                if self.commandInFlight { return }
                if generationAtStart != self.writeGeneration {
                    self.refresh()
                    return
                }
                self.accept(parsed, readError: errorMessage)
            }
        }
    }

    func apply(percent: Int) {
        request(FanSetting(manual: true, percent: percent))
    }

    func setAuto() {
        request(.automatic)
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            commandError = nil
        } catch {
            commandError = "Could not change Open at Login: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func accept(_ parsed: Snapshot?, readError errorMessage: String?) {
        readError = errorMessage
        snapshot = parsed
        guard let parsed else { return }
        if let pendingSetting {
            if pendingSetting.isReflected(in: parsed) {
                self.pendingSetting = nil
            } else if let pendingDeadline, Date() > pendingDeadline {
                self.pendingSetting = nil
                commandError = "Fans did not switch to \(pendingSetting.label) within \(Int(Self.settleTimeout)) s; "
                    + "the SMC still reports " + parsed.fans.map {
                        "fan \($0.index + 1) \($0.forced ? "forced, target \($0.targetPercent)%" : "auto")"
                    }.joined(separator: ", ") + "."
            }
        }
        if pendingSetting == nil, !isDragging, parsed.anyForced, let firstFan = parsed.fans.first {
            manualPercent = Double(firstFan.targetPercent)
        }
    }

    private func request(_ setting: FanSetting) {
        pendingSetting = setting
        pendingDeadline = nil
        if setting.manual { manualPercent = Double(setting.percent) }
        if commandInFlight {
            queuedSetting = setting
        } else {
            write(setting)
        }
    }

    private func write(_ setting: FanSetting) {
        commandInFlight = true
        workQueue.async {
            var failure: String?
            do {
                let result = try Helper.write(setting.helperArguments)
                if result.exitCode != 0 {
                    failure = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.writeGeneration += 1
                if let failure {
                    self.commandError = "Could not set fans to \(setting.label): \(failure)\n"
                        + "If sudo asked for a password, the helper is not installed. \(Helper.installHint)"
                    if self.pendingSetting == setting { self.pendingSetting = nil }
                } else {
                    self.commandError = nil
                }
                if let next = self.queuedSetting {
                    self.queuedSetting = nil
                    self.write(next)
                    return
                }
                self.commandInFlight = false
                self.pendingDeadline = Date().addingTimeInterval(Self.settleTimeout)
                self.refresh()
            }
        }
    }
}

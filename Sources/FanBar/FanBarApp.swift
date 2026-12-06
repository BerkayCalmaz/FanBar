import AppKit
import Combine
import SwiftUI

@main
enum FanBarMain {
    static func main() {
        let application = NSApplication.shared
        let appDelegate = AppDelegate()
        application.delegate = appDelegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(appDelegate) {
            application.run()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let panelOpenPollInterval: TimeInterval = 2
    private static let panelClosedPollInterval: TimeInterval = 10

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let model = FanModel()
    private var subscriptions = Set<AnyCancellable>()
    private var pollTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hostingController = NSHostingController(rootView: PanelView(model: model))
        hostingController.sizingOptions = .preferredContentSize
        popover.contentViewController = hostingController
        popover.behavior = .transient
        popover.delegate = self

        statusItem.autosaveName = "FanBar"
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.imagePosition = .imageLeading
        }

        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderStatusItem() }
            .store(in: &subscriptions)

        schedulePolling(every: Self.panelClosedPollInterval)
        model.refresh()
    }

    func popoverWillShow(_ notification: Notification) {
        model.panelVisible = true
        schedulePolling(every: Self.panelOpenPollInterval)
    }

    func popoverDidClose(_ notification: Notification) {
        model.panelVisible = false
        schedulePolling(every: Self.panelClosedPollInterval)
    }

    private func schedulePolling(every interval: TimeInterval) {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.model.refresh() }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.refresh()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func renderStatusItem() {
        guard let button = statusItem.button else { return }
        let symbol = model.readError != nil ? "exclamationmark.triangle" : (model.isManual ? "fan.fill" : "fan")
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Fans")
        // Monospaced digits keep the width fixed; next to the notch, any growth pushes the item under it.
        let title = model.snapshot?.cpu.map { String(format: " %.0f°", $0.maxCelsius) } ?? ""
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
    }
}

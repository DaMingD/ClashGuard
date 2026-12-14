import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class ClashGuardMain: NSObject, NSApplicationDelegate {
    private let store = StatusStore()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var statusObservation: AnyCancellable?

    static func main() {
        let app = NSApplication.shared
        let delegate = ClashGuardMain()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        updateIcon()

        popover.behavior = .transient
        popover.contentSize = NSSize(width: 480, height: 600)
        popover.contentViewController = NSHostingController(rootView: PanelView(store: store))
        statusObservation = store.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.updateIcon() }
        }
        store.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
    }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil) } else { showPanel() }
    }

    private func showPanel() {
        guard !popover.isShown, let button = item?.button else { return }
        NSApplication.shared.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateIcon() {
        let health = store.health
        let description = "ClashGuard · \(health.title)"
        let icon = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: description)?
            .withSymbolConfiguration(.init(paletteColors: [NSColor(health.color)]))
        icon?.isTemplate = false
        item?.button?.image = icon
        item?.button?.toolTip = description
        item?.button?.setAccessibilityLabel(description)
    }
}

extension Health {
    var color: Color {
        switch self {
        case .healthy: .green
        case .exitFailed, .mismatch: .red
        case .kernelUnavailable, .unavailable, .unconfigured: .gray
        }
    }
}

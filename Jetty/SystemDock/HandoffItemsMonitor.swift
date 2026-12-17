import Foundation

/// Keeps the macOS Dock's Handoff items current while Settings ▸ Permissions ▸ From the
/// macOS Dock ▸ Handoff is on. The Dock announces no change Jetty Prime can observe, so
/// this asks it every few seconds, off the main thread, and reports changes only.
final class HandoffItemsMonitor {

    /// Called on the main thread when `items` changes.
    var onChange: (() -> Void)?
    private(set) var items: [HandoffItemInfo] = []
    var isRunning: Bool { timer != nil }

    /// A Handoff offer lasts minutes, so a few seconds' delay is fine; each look is a
    /// few dozen Accessibility messages to the Dock.
    private static let interval: TimeInterval = 5

    private var timer: Timer?
    private let queue = DispatchQueue(label: "ch.lkmc.Jetty.handoff", qos: .utility)
    /// Bumped by `stop()`, so a read that finishes afterwards is dropped.
    private var generation = 0

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        generation += 1
        publish([])
    }

    private func refresh() {
        let generation = self.generation
        queue.async { [weak self] in
            let items = SystemDockReader.handoffItems()
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.publish(items)
            }
        }
    }

    private func publish(_ items: [HandoffItemInfo]) {
        guard items != self.items else { return }
        self.items = items
        onChange?()
    }
}

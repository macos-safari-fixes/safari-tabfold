import Foundation

final class Watcher<Node: Accessible> {
    private var history = SelectionHistory<Node>()
    private var last: (window: Node, outline: Node, selected: [Node], time: TimeInterval)?
    private let labels: SidebarLabels
    private(set) var status = "Waiting for Safari"
    private(set) var diagnostic = "No scan yet"
    private(set) var lastAction = "No switches yet"
    private var lastMiss: (window: Node, time: TimeInterval)?
    var nowSeconds: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var settle: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    init(labels: SidebarLabels = SidebarLabels()) { self.labels = labels }

    private func scan(window: Node) -> Snapshot<Node>? {
        let region = Region.find(in: window, labels: labels)
        var log = ["Visited \(region.visited) controls, \(region.outlines.count) outlines, picker \(region.picker != nil)"]
        var matches = [Snapshot<Node>]()
        for outline in region.outlines {
            let result = Snapshot(outline: outline, labels: labels, picker: region.picker)
            log.append(result.diagnostic)
            if result.layout != nil { matches.append(result) }
        }
        diagnostic = log.joined(separator: "\n")
        guard matches.count == 1 else {
            status = region.outlines.isEmpty ? "Show Safari’s Tab Groups sidebar" : "Can’t identify one active group"
            return nil
        }
        return matches[0]
    }

    func update(window: Node, expand: Bool, force: Bool = false, stillCurrent: () -> Bool) {
        let now = nowSeconds()
        if !force {
            // Cheap steady-state check. Avoid enumerating all tab rows when idle.
            if let hit = last, hit.window == window, now - hit.time < 20,
               !hit.selected.isEmpty,
               hit.outline.read(["AXSelectedRows"])["AXSelectedRows"] as? [Node] == hit.selected { return }
            if let miss = lastMiss, miss.window == window, now - miss.time < 1.1 { return }
        }
        last = nil
        lastMiss = nil
        guard let initial = scan(window: window), let selection = initial.layout else {
            lastMiss = (window, now)
            return
        }
        guard stillCurrent() else { return }
        // Commit only after a stable observation. A mouse-down, a focus
        // change or a transient AX failure can otherwise consume the switch.
        var staged = history
        let switched = staged.switched(window: window, to: selection.active)
        func remember(_ result: Snapshot<Node>) {
            history = staged
            last = (window, result.outline, result.reportedSelection, now)
            if result.reportedSelection.isEmpty { lastMiss = (window, now) }
        }
        let ready = "Watching \(selection.groups.count) groups"
        if !force && !switched {
            remember(initial)
            status = ready
            return
        }
        // Safari may briefly select a different row during an animation.
        // Re-resolve after settling and before each change, including after a
        // previous disclosure has shifted AX row indices.
        settle(0.095)
        var finished = Set<Int>()
        var attempts = 0
        var rejected = 0
        while stillCurrent() {
            guard let fresh = scan(window: window), let layout = fresh.layout,
                  layout.active == selection.active, layout.groups.count == selection.groups.count else {
                lastAction = "Stopped because the selection changed"
                return
            }
            let pending = layout.changes(in: fresh.rows, expand: expand)
            guard let change = pending.first(where: { !finished.contains($0.ordinal) }) else {
                remember(fresh)
                if !fresh.rows.contains(where: { $0.open != nil || $0.triangle }) {
                    status = "No disclosure controls available"
                    lastAction = "Check Show Tabs in Sidebar"
                } else if pending.isEmpty {
                    status = ready
                    lastAction = attempts == 0 ? "Other groups already folded" : "Verified \(attempts) disclosure changes"
                } else {
                    status = "Safari didn’t apply every change"
                    lastAction = "\(pending.count) changes unconfirmed, \(rejected) rejected"
                }
                return
            }
            guard stillCurrent() else { return }
            if !fresh.reportedSelection.isEmpty {
                let latest = fresh.outline.read(["AXSelectedRows"])["AXSelectedRows"] as? [Node]
                guard latest == fresh.reportedSelection else { return }
            }
            let row = layout.groups[change.ordinal]
            let node = fresh.nodes[row]
            // A real switch can be followed by row recycling. Do not toggle a
            // disclosure twice even if the first update is slow to appear.
            finished.insert(change.ordinal)
            attempts += 1
            if !Snapshot<Node>.change(node, to: change.open) { rejected += 1 }
            settle(0.115)
        }
    }
}

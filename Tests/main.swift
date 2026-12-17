import Foundation

private var tests = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { print("FAILED: " + name); exit(1) }
    tests += 1
    print("PASS  " + name)
}

final class Mock: Accessible {
    var values: Attributes
    var writable = Set<String>()
    var presses = 0
    var writes = 0
    var reads = 0
    var refresh: (() -> Void)?
    var action: (() -> Void)?
    init(_ role: String, _ text: String = "", _ children: [Mock] = []) {
        values = ["AXRole": role, "AXTitle": text, "AXChildren": children]
    }
    static func ==(lhs: Mock, rhs: Mock) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    func read(_ attributes: [String]) -> Attributes {
        reads += 1
        return values.filter { attributes.contains($0.key) }
    }
    func set(_ name: String, _ value: Bool) -> Bool {
        guard writable.contains(name) else { return false }
        writes += 1
        values[name] = value
        refresh?()
        return true
    }
    func pressDisclosure() -> Bool {
        presses += 1
        action?()
        return true
    }
    var open: Bool { values["AXDisclosing"] as? Bool == true }
}

func row(_ label: String, _ depth: Int, _ open: Bool? = nil) -> Mock {
    let cell = Mock("AXCell", "", [Mock("AXStaticText", label)])
    let item = Mock("AXRow", "", [cell])
    item.values["AXDisclosureLevel"] = depth
    if let open {
        item.values["AXDisclosing"] = open
        item.writable.insert("AXDisclosing")
    }
    return item
}

let labels = SidebarLabels(usingSystemLabels: false)
let engine = Watcher<Mock>(labels: labels)
var time = 0.0
engine.nowSeconds = { time += 1.2; return time }
engine.settle = { _ in }
let web = Mock("AXWebArea", "", [Mock("AXOutline")])
let outline = Mock("AXOutline")
let window = Mock("AXWindow", "", [Mock("AXSplitGroup", "", [
    Mock("AXGroup", "", [Mock("AXScrollArea", "", [outline])]), web
])])
let local = row("2 Tabs", 0, true), header = row("Tab Groups", 0, true)
let a = row("Confidential Group", 1, true), b = row("Confidential Group", 1, true), c = row("Travel", 1, false)
let t1 = row("Saved", 2), t2 = row("Tab Groups", 2), t3 = row("Private page", 2)
let saved = row("Saved", 0, true), bookmarks = row("Bookmarks", 1, true), reading = row("Reading List", 1)
let icloud = row("iCloud Tabs", 0, true)
let children: [Mock: [Mock]] = [local: [row("Other tab", 1)], a: [t1, t2], b: [t3], c: [row("Sample", 2)]]
func sync() {
    var rows = [Mock]()
    for item in [local, header, a, b, c, saved, bookmarks, reading, icloud] {
        rows.append(item)
        if item.open, let tabs = children[item] {
            rows += tabs
            for tab in tabs { tab.values["AXDisclosedByRow"] = item }
        }
    }
    outline.values["AXRows"] = rows
}
for g in [local, a, b, c] { g.refresh = sync; g.values["AXDisclosedByRow"] = g == local ? nil : header }
sync()
func select(_ rows: [Mock], expand: Bool = false, force: Bool = false) {
    outline.values["AXSelectedRows"] = rows
    engine.update(window: window, expand: expand, force: force, stillCurrent: { true })
}
select([t1])
check(engine.status == "Watching 4 groups", "Detect local and named groups via nested static text")
check(a.open && b.open && local.open, "First observation makes no changes")
check(web.reads == 1 && (web.values["AXChildren"] as! [Mock])[0].reads == 0, "Do not descend into webpage controls")
check(!engine.diagnostic.contains("Confidential") && !engine.diagnostic.contains("Private page"), "Diagnostics omit group and tab names")
let previous = a.reads
select([t1])
check(a.reads == previous, "Idle check skips the row tree")
select([t2])
check(a.open && b.open && local.open, "Switching tabs within a group leaves other groups alone")
select([t3])
check(!a.open && b.open && !local.open && !c.open, "Switching groups folds the others even with duplicate names")
check(header.open && saved.open && icloud.open && bookmarks.open, "Leave section headers and bookmarks alone")
check(a.writes == 1 && local.writes == 1 && b.writes == 0, "Direct AX writes only for open inactive groups")
select([c])
check(!c.open && !b.open, "Default keeps selected group's disclosure state")
select([a], expand: true)
check(a.open && !c.open, "Optional expansion of the active group")
_ = b.set("AXDisclosing", true)
select([a])
check(b.open, "Allow manual expansion until the next switch")
select([a], force: true)
check(!b.open, "Manual fold command applies without a switch")
_ = b.set("AXDisclosing", true)
select([t1, t3])
check(a.open && b.open && engine.status.contains("Can’t"), "Ignore conflicting selections")
select([bookmarks])
check(a.open && b.open, "Ignore saved items")
select([a])
var jumped = false
engine.settle = { _ in if !jumped { jumped = true; outline.values["AXSelectedRows"] = [a] } }
select([b])
check(jumped && a.open && b.open, "Recheck a rapid selection change before applying")
engine.settle = { _ in }
select([a])
check(a.open && b.open, "Cancelled switches do not create a later false switch")
var accepted = true
engine.settle = { _ in accepted = false }
outline.values["AXSelectedRows"] = [b]
engine.update(window: window, expand: false, stillCurrent: { accepted })
check(a.open && b.open, "A focus change during settling interrupts the operation")
engine.settle = { _ in }
select([b])
check(!a.open && b.open, "Retry interrupted switch when Safari regains focus")
var history = SelectionHistory<Int>()
check(!history.switched(window: 10, to: 1) && !history.switched(window: 20, to: 2) &&
      !history.switched(window: 10, to: 1) && history.switched(window: 20, to: 1), "Independent window history")

let triangle = Mock("AXDisclosureTriangle")
let close = Mock("AXButton", "Close Tab")
let triRow = Mock("AXRow", "", [Mock("AXCell", "", [close, triangle])])
triangle.values["AXValue"] = 1
triangle.action = { triangle.values["AXValue"] = 0 }
check(Snapshot.change(triRow, to: false) && triangle.presses == 1 && close.presses == 0, "Fallback uses only the disclosure triangle")
check(Snapshot.change(triRow, to: false) && triangle.presses == 1, "Never toggle a collapsed triangle open by accident")
let readonly = Mock("AXRow", "", [close])
readonly.values["AXDisclosing"] = true
check(!Snapshot.change(readonly, to: false) && close.presses == 0 && readonly.presses == 0, "No writable control means no action")
let cell = Mock("AXCell")
cell.values["AXExpanded"] = true
cell.writable = ["AXExpanded"]
let cellRow = Mock("AXRow", "", [cell])
check(Snapshot.change(cellRow, to: false) && cell.writes == 1, "Expanded cell attribute fallback")

let german = Mock("AXOutline")
let g1 = row("Forschung", 0, true), g2 = row("Lesen", 0, true)
german.values["AXRows"] = [row("Tabgruppen", 0), g1, g2, row("Gesichert", 0)]
let name = labels.pickerName(in: ["Tabgruppenauswahl: Lesen Tabgruppe ist derzeit ausgewählt"])
let snap = Snapshot(outline: german, labels: labels, picker: name)
check(snap.layout?.active == 1 && snap.layout?.selectionSource == "picker", "German sidebar with picker-only selection")
german.values["AXSelectedRows"] = [g1]
check(Snapshot(outline: german, labels: labels, picker: name).layout == nil, "Ignore picker and selection disagreement")
let other = Mock("AXOutline")
other.values["AXRows"] = [row("Favorites", 0, true), g1, g2]
other.values["AXSelectedRows"] = [g2]
check(Snapshot(outline: other, labels: labels, picker: nil).layout == nil, "Reject unrelated outlines")
var flat = [SidebarRow(depth: 0, marker: .groups, selected: false, open: true),
            SidebarRow(depth: 0, marker: .ordinary, selected: false, open: true),
            SidebarRow(depth: 1, marker: .ordinary, selected: true, open: nil),
            SidebarRow(depth: 0, marker: .ordinary, selected: false, open: true)]
check(Layout.identify(flat)?.active == 0, "Use indentation if parent metadata is absent")
flat[1].selected = true
check(Layout.identify(flat)?.active == 0, "Simultaneously selected group and child resolve to one group")
var cases = 0
for count in 2...7 {
    for active in 0..<count {
        for mask in 0..<(1 << count) {
            let rows = (0..<count).map { i in
                SidebarRow(depth: 0, marker: .group, selected: i == active, open: mask & (1 << i) != 0)
            }
            let plan = Layout.identify(rows)!
            for expand in [false, true] {
                let changes = plan.changes(in: rows, expand: expand)
                var final = rows.map { $0.open! }
                for change in changes { final[change.ordinal] = change.open }
                for i in 0..<count {
                    precondition(final[i] == (i == active && (expand || rows[i].open!)))
                }
                cases += 1
            }
        }
    }
}
print("\(tests) checks passed and \(cases) generated disclosure cases passed")

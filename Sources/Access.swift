import ApplicationServices
import Foundation

protocol Accessible: Hashable {
    func read(_ attributes: [String]) -> [String: Any]
    func set(_ name: String, _ value: Bool) -> Bool
    func pressDisclosure() -> Bool
}

struct AXNode: Accessible {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }

    static func == (a: Self, b: Self) -> Bool { CFEqual(a.element, b.element) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }

    func read(_ attributes: [String]) -> [String: Any] {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &raw) == .success,
              let values = raw as? [AnyObject] else { return [:] }
        var result: [String: Any] = [:]
        for (name, value) in zip(attributes, values) {
            switch CFGetTypeID(value) {
            case AXUIElementGetTypeID():
                result[name] = AXNode(value as! AXUIElement)
            case CFArrayGetTypeID():
                if let array = value as? [AnyObject] {
                    result[name] = array.compactMap { obj in
                        CFGetTypeID(obj) == AXUIElementGetTypeID() ? AXNode(obj as! AXUIElement) : nil
                    }
                }
            case CFStringGetTypeID(), CFBooleanGetTypeID(), CFNumberGetTypeID():
                result[name] = value
            default: break // AXValue errors for individual missing attributes
            }
        }
        return result
    }

    func set(_ name: String, _ value: Bool) -> Bool {
        guard name == "AXDisclosing" || name == "AXExpanded" else { return false }
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, name as CFString, &writable) == .success, writable.boolValue else { return false }
        return AXUIElementSetAttributeValue(element, name as CFString, value ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    func pressDisclosure() -> Bool {
        let attrs = read(["AXRole", "AXSubrole"])
        guard attrs.isTriangle else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
}

typealias Attributes = [String: Any]
extension Dictionary where Key == String, Value == Any {
    var role: String { self["AXRole"] as? String ?? "" }
    var isTriangle: Bool {
        role == "AXDisclosureTriangle" || (role == "AXButton" && self["AXSubrole"] as? String == "AXDisclosureTriangle")
    }
    var strings: [String] {
        ["AXTitle", "AXValue", "AXDescription", "AXRoleDescription", "AXHelp"].compactMap { self[$0] as? String }
    }
    var disclosure: Bool? { (self["AXDisclosing"] as? Bool) ?? (self["AXExpanded"] as? Bool) }
    func children<N: Accessible>() -> [N] { self["AXChildren"] as? [N] ?? [] }
}

struct Region<Node: Accessible> {
    var outlines = [Node]()
    var picker: String?
    var visited = 0

    // Never descend into a web view, a menu, a sheet or the page tab strip.
    static func find(in window: Node, labels: SidebarLabels) -> Self {
        var result = Self()
        func walk(_ node: Node, depth: Int, toolbar: Bool) {
            guard depth < 11 && result.visited < 180 else { return }
            result.visited += 1
            let a = node.read(["AXRole"])
            if a.role == "AXOutline" || a.role == "AXTable" {
                if !toolbar { result.outlines.append(node) }
                return
            }
            if ["AXButton", "AXPopUpButton", "AXMenuButton"].contains(a.role) {
                if result.picker == nil {
                    let attrs = node.read(["AXDescription", "AXHelp", "AXTitle"])
                    result.picker = labels.pickerName(in: attrs.strings)
                }
                return
            }
            guard ["AXWindow", "AXSplitGroup", "AXGroup", "AXScrollArea", "AXToolbar",
                   "AXLayoutArea", "AXList", "AXUnknown"].contains(a.role) else { return }
            let children: [Node] = node.read(["AXChildren"]).children()
            for child in children { walk(child, depth: depth + 1, toolbar: toolbar || a.role == "AXToolbar") }
        }
        walk(window, depth: 0, toolbar: false)
        return result
    }
}

private let detailAttributes = ["AXRole", "AXSubrole", "AXIdentifier", "AXTitle", "AXValue", "AXDescription",
                               "AXRoleDescription", "AXChildren", "AXSelected", "AXExpanded", "AXDisclosing"]

struct RowDetail<Node: Accessible> {
    var strings = [String]()
    var identifier = ""
    var triangle: Node?
    var triangleState: Bool?
    var selected = false
    var expandedCell: Node?
    var cellState: Bool?
    var roles = [String]()
    var inspected = 0

    init(_ node: Node, initial: Attributes? = nil) {
        func visit(_ item: Node, _ depth: Int, _ existing: Attributes? = nil) {
            guard depth <= 4 && inspected < 30 else { return }
            inspected += 1
            let a = existing ?? item.read(detailAttributes)
            if !a.role.isEmpty { roles.append(a.role) }
            if a.isTriangle {
                triangle = item
                triangleState = (a["AXValue"] as? NSNumber)?.boolValue ?? a.disclosure
                return
            }
            guard ["AXRow", "AXCell", "AXGroup", "AXStaticText", "AXTextField", "AXImage",
                   "AXHeading", "AXButton", "AXRadioButton"].contains(a.role) else { return }
            if a.role != "AXButton" {
                strings.append(contentsOf: a.strings)
                identifier += (a["AXIdentifier"] as? String ?? "")
                selected = selected || (a["AXSelected"] as? Bool == true)
            }
            if a.role == "AXCell", let state = a["AXExpanded"] as? Bool {
                expandedCell = item
                cellState = state
            }
            if ["AXRow", "AXCell", "AXGroup", "AXHeading"].contains(a.role) {
                for child: Node in a.children() { visit(child, depth + 1) }
            }
        }
        visit(node, 0, initial)
    }
}

struct Snapshot<Node: Accessible> {
    let outline: Node
    let nodes: [Node]
    let rows: [SidebarRow]
    let layout: Layout?
    let reportedSelection: [Node]
    let diagnostic: String

    init(outline: Node, labels: SidebarLabels, picker: String?) {
        self.outline = outline
        let data = outline.read(["AXRows", "AXSelectedRows", "AXIdentifier", "AXDescription", "AXTitle"])
        let elements = data["AXRows"] as? [Node] ?? []
        nodes = elements
        let selected = data["AXSelectedRows"] as? [Node] ?? []
        reportedSelection = selected
        let positions = Dictionary(elements.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let outlineHint = labels.marker(data.strings, id: data["AXIdentifier"] as? String ?? "")
        var parsed = [SidebarRow]()
        var summary = [String]()
        let names = detailAttributes + ["AXDisclosureLevel", "AXDisclosedByRow"]
        var valid = selected.allSatisfy { positions[$0] != nil }
        for (i, element) in elements.enumerated() {
            let a = element.read(names)
            guard a.role == "AXRow" else { valid = false; break }
            let parent = (a["AXDisclosedByRow"] as? Node).flatMap { positions[$0] }
            let derived = parent.flatMap { $0 < i ? parsed[$0].depth + 1 : nil } ?? 0
            let depth = max(derived, a["AXDisclosureLevel"] as? Int ?? 0)
            // A standard sidebar has section, group and tab levels. Avoid
            // walking into individual tab cells once their parent is known.
            let isTab = depth > 0 && parent.map { $0 < i && parsed[$0].marker != .groups &&
                parsed[$0].marker != .saved && parsed[$0].marker != .cloud } == true
            let detail = isTab && !selected.isEmpty ? nil : RowDetail(element, initial: a)
            let strings = isTab ? [] : (detail?.strings ?? [])
            let marker = labels.marker(strings, id: detail?.identifier ?? "")
            let state = detail?.triangleState ?? a.disclosure ?? detail?.cellState
            let isSelected = selected.contains(element) || (a["AXSelected"] as? Bool == true) ||
                             (selected.isEmpty && detail?.selected == true)
            let match = picker.map { target in strings.contains { SidebarLabels.normalized($0) == target } } ?? false
            let row = SidebarRow(depth: depth, marker: marker, selected: isSelected, open: state,
                                 matchesPicker: match, triangle: detail?.triangle != nil, parent: parent)
            parsed.append(row)
            if i < 50 {
                let flag = isSelected ? "*" : "-"
                let kind = state.map { $0 ? "open" : "closed" } ?? "leaf"
                let roles = detail?.roles.map { role in
                    let safe = ["AXRow", "AXCell", "AXStaticText", "AXGroup", "AXButton", "AXDisclosureTriangle",
                                "AXTextField", "AXRadioButton", "AXImage", "AXHeading", "AXCheckBox"]
                    return safe.contains(role) ? role : "other"
                }.joined(separator: "/") ?? "child"
                summary.append("\(flag)\(i) L\(depth) \(marker.rawValue) \(kind) \(roles)")
            }
        }
        rows = parsed
        let resolved = valid ? Layout.identify(parsed, identifiedOutline: outlineHint == .groups || outlineHint == .group) : nil
        layout = resolved
        let status = resolved.map { "\($0.groups.count) groups, active \($0.active + 1) via \($0.selectionSource)" } ?? "no reliable selection"
        diagnostic = "\(elements.count) rows, \(selected.count) AX selections, \(status)\n" + summary.joined(separator: "\n")
    }

    // Only mutate a disclosure attribute or a verified disclosure triangle.
    // Never press a row, a generic button, a menu item or a close control.
    static func change(_ node: Node, to desired: Bool) -> Bool {
        let a = node.read(detailAttributes)
        guard a.role == "AXRow" else { return false }
        let detail = RowDetail(node, initial: a)
        guard let current = detail.triangleState ?? a.disclosure ?? detail.cellState else { return false }
        if desired == current { return true }
        if a["AXDisclosing"] != nil && node.set("AXDisclosing", desired) { return true }
        if a["AXExpanded"] != nil && node.set("AXExpanded", desired) { return true }
        if let cell = detail.expandedCell, cell.set("AXExpanded", desired) { return true }
        if let triangle = detail.triangle {
            let fresh = triangle.read(["AXRole", "AXSubrole", "AXValue", "AXExpanded"])
            guard fresh.isTriangle else { return false }
            let state = (fresh["AXValue"] as? NSNumber)?.boolValue ?? fresh.disclosure ?? current
            return state == desired || triangle.pressDisclosure()
        }
        return false
    }
}

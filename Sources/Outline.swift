import Foundation

// Use only role information, relative indentation and anonymous identifiers
// after the sidebar has been read. A tab title is never a group identifier.
enum Marker: String {
    case groups, saved, cloud, bookmarks, readingList, group, ordinary
    var boundary: Bool {
        switch self {
        case .saved, .cloud, .bookmarks, .readingList: return true
        default: return false
        }
    }
}

struct SidebarRow {
    var depth: Int
    var marker: Marker
    var selected: Bool
    var open: Bool?
    var matchesPicker = false
    var triangle = false
    var parent: Int?
}

struct Layout {
    let groups: [Int]         // absolute AX row indices, in sidebar order
    let active: Int           // ordinal among groups, stable as tabs come and go
    let selectionSource: String

    static func identify(_ rows: [SidebarRow], identifiedOutline: Bool = false) -> Layout? {
        guard !rows.isEmpty else { return nil }
        let root = rows.map(\.depth).min() ?? 0
        let indices = rows.indices
        // A page may be called "Saved" or "Tab Groups". Only trust section
        // labels at the shallowest outline level.
        let header = indices.first { rows[$0].depth == root && rows[$0].marker == .groups }
        let start = header.map { $0 + 1 } ?? 0
        let end = indices.first {
            $0 >= start && rows[$0].depth == root && rows[$0].marker.boundary
        } ?? rows.count
        let home = rows.contains { $0.marker == .saved } &&
            rows.contains { $0.marker == .bookmarks || $0.marker == .readingList }
        let hints = rows[..<end].contains { $0.marker == .group || $0.matchesPicker }
        guard header != nil || home || hints || identifiedOutline else { return nil }

        var groups = [Int]()
        if let header {
            // The current window's ungrouped tabs can precede the heading.
            let before = (0..<header).filter { rows[$0].depth == root && !rows[$0].marker.boundary }
            if let local = before.last, before.count == 1 || rows[local].open != nil {
                groups.append(local)
            }
        }
        if let level = rows[start..<end].map(\.depth).min() {
            for i in start..<end where rows[i].depth == level {
                let r = rows[i]
                if r.marker == .groups || r.marker.boundary { continue }
                // With no heading or other home-screen landmarks, require
                // positive evidence on individual group rows.
                if header == nil && !home && !identifiedOutline && r.marker != .group &&
                    !r.matchesPicker && r.open == nil && !r.triangle { continue }
                groups.append(i)
            }
        }
        guard !groups.isEmpty else { return nil }
        let selected = indices.filter { rows[$0].selected }
        let picker = groups.indices.filter { rows[groups[$0]].matchesPicker }
        if selected.isEmpty {
            guard picker.count == 1 else { return nil }
            return Layout(groups: groups, active: picker[0], selectionSource: "picker")
        }

        var choices = Set<Int>()
        for index in selected {
            guard index < end, index != header else { return nil }
            var cursor = index
            // Prefer the explicit outline parent. Fall back to indentation.
            while !groups.contains(cursor), let p = rows[cursor].parent, p >= 0, p < cursor {
                cursor = p
            }
            guard let group = groups.lastIndex(where: { $0 <= cursor }) else { return nil }
            let anchor = groups[group]
            guard !(anchor < start && cursor >= start),
                  anchor == cursor || rows[anchor].depth < rows[cursor].depth else { return nil }
            choices.insert(group)
        }
        guard choices.count == 1, let active = choices.first else { return nil }
        if picker.count == 1 && picker[0] != active { return nil }
        return Layout(groups: groups, active: active, selectionSource: "row")
    }

    struct Change: Equatable {
        let ordinal: Int
        let open: Bool
    }

    func changes(in rows: [SidebarRow], expand: Bool) -> [Change] {
        // Bottom-up so changing a row cannot renumber a later target.
        groups.indices.reversed().compactMap { i in
            let index = groups[i]
            if i == active {
                return expand && rows[index].open == false ? Change(ordinal: i, open: true) : nil
            }
            return rows[index].open == true ? Change(ordinal: i, open: false) : nil
        }
    }
}

// Switching windows or opening the app should not itself change a sidebar.
struct SelectionHistory<Key: Equatable> {
    private var history: [(key: Key, ordinal: Int)] = []
    mutating func switched(window: Key, to ordinal: Int) -> Bool {
        let prior = history.first { $0.key == window }?.ordinal
        history.removeAll { $0.key == window }
        history.insert((window, ordinal), at: 0)
        if history.count > 24 { history.removeLast() }
        return prior != nil && ordinal != prior
    }
}

// Safari's localized labels. The user's Safari can run in a different language
// than the helper. Support English and German even if system resources move.
struct SidebarLabels {
    private var labels: [String: Marker] = [:]
    private var groupHints = Set<String>()
    private var pickerTemplates = [String]()
    static func normalized(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    init(usingSystemLabels: Bool = true) {
        func add(_ s: String, _ marker: Marker) { labels[Self.normalized(s)] = marker }
        for s in ["Tab Groups", "Tabgruppen"] { add(s, .groups) }
        for s in ["Saved", "Gesichert"] { add(s, .saved) }
        for s in ["iCloud Tabs", "iCloud-Tabs"] { add(s, .cloud) }
        for s in ["Bookmarks", "Lesezeichen"] { add(s, .bookmarks) }
        for s in ["Reading List", "Leseliste"] { add(s, .readingList) }
        groupHints = ["tab group", "tabgruppe"]
        pickerTemplates = ["Tab Group picker, %@ Tab Group is currently selected",
                           "Tab Group picker; %@ Tab Group is currently selected",
                           "Tabgruppenauswahl: %@ Tabgruppe ist derzeit ausgewählt"]
        guard usingSystemLabels else { return }
        let roots = ["/System/Volumes/Preboot/Cryptexes/App/System/Library/StagedFrameworks/Safari/Safari.framework/Resources",
                     "/System/Library/StagedFrameworks/Safari/Safari.framework/Resources",
                     "/System/Library/PrivateFrameworks/Safari.framework/Resources"]
        for root in roots {
            guard let langs = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
            let codes = langs.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }
            for lang in Bundle.preferredLocalizations(from: codes) {
                let file = URL(fileURLWithPath: root).appendingPathComponent(lang + ".lproj/Localizable.strings")
                guard let raw = try? Data(contentsOf: file),
                      let table = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: String] else { continue }
                let keys: [String: Marker] = ["Tab Groups": .groups, "Saved (sidebar header)": .saved,
                    "iCloud Tabs (sidebar header)": .cloud, "Bookmarks (sidebar)": .bookmarks, "Reading List (sidebar)": .readingList]
                for (key, marker) in keys { if let value = table[key] { add(value, marker) } }
                if let group = table["Tab Group"] { groupHints.insert(Self.normalized(group)) }
                if let template = table[pickerTemplates[0]] { pickerTemplates.append(template) }
            }
            break
        }
    }

    func marker(_ strings: [String], id: String) -> Marker {
        let parts = strings.map(Self.normalized)
        for s in parts { if let label = labels[s] { return label } }
        if id.lowercased().contains("tabgroup") { return .group }
        for s in parts {
            if s.hasSuffix(" tab groups") || s.hasPrefix("tabgruppen „") { return .groups }
            if groupHints.contains(where: { s == $0 || s.hasPrefix($0 + ", ") || s.hasSuffix(", " + $0) }) { return .group }
        }
        return .ordinary
    }

    func pickerName(in strings: [String]) -> String? {
        for raw in pickerTemplates {
            let pattern = Self.normalized(raw).components(separatedBy: "%@")
            guard pattern.count == 2 else { continue }
            for s in strings.map(Self.normalized) where s.hasPrefix(pattern[0]) && s.hasSuffix(pattern[1]) &&
                    s.count > pattern[0].count + pattern[1].count {
                return String(s.dropFirst(pattern[0].count).dropLast(pattern[1].count))
            }
        }
        return nil
    }
}

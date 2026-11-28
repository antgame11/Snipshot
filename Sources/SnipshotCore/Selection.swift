// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Ported from the selection handling in ShareX's MainWindow.axaml.cs.

import Foundation

public struct Selection {
    /// Selected ids in the order they were selected.
    public private(set) var ids: [UUID] = []
    private var anchor: UUID?

    public init() {}

    public func contains(_ id: UUID) -> Bool { ids.contains(id) }
    public var isEmpty: Bool { ids.isEmpty }
    public var last: UUID? { ids.last }

    public mutating func clear() {
        ids = []
        anchor = nil
    }

    /// A click on item `index`: plain selects only it, `toggle` adds or removes it, and `extend`
    /// selects the range from the last plainly or toggle clicked item.
    public mutating func click(_ index: Int, ids all: [UUID], toggle: Bool, extend: Bool) {
        guard all.indices.contains(index) else { return }
        let id = all[index]

        if extend, let anchor, let start = all.firstIndex(of: anchor) {
            if !toggle { ids = [] }
            for i in stride(from: start, through: index, by: index >= start ? 1 : -1) where !ids.contains(all[i]) {
                ids.append(all[i])
            }
        } else if toggle {
            if let position = ids.firstIndex(of: id) {
                ids.remove(at: position)
            } else {
                ids.append(id)
            }
            anchor = id
        } else {
            ids = [id]
            anchor = id
        }
    }

    public mutating func selectAll(_ all: [UUID]) {
        ids = all
        anchor = all.first
    }

    /// Moves by `step` items from the last selected one and returns the new index.
    public mutating func move(by step: Int, ids all: [UUID], extend: Bool) -> Int? {
        guard !all.isEmpty else { return nil }
        let current = last.flatMap { all.firstIndex(of: $0) }
        let target: Int
        if let current {
            target = min(max(current + step, 0), all.count - 1)
        } else {
            target = step < 0 ? all.count - 1 : 0
        }

        if extend, let anchor, let start = all.firstIndex(of: anchor) {
            ids = stride(from: start, through: target, by: target >= start ? 1 : -1).map { all[$0] }
        } else {
            ids = [all[target]]
            anchor = all[target]
        }
        return target
    }

    /// Forgets items that are no longer listed.
    public mutating func prune(_ all: Set<UUID>) {
        ids.removeAll { !all.contains($0) }
        if let anchor, !all.contains(anchor) { self.anchor = nil }
    }
}

import Foundation

extension ConfigDocumentStore {
    /// Computes normalized line-level diff (removals before additions; normalizes CRLF).
    public static func computeDiff(oldJSON: String, newJSON: String) -> [ConfigDiffLine] {
        let oldLines = normalizeNewlines(oldJSON).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let newLines = normalizeNewlines(newJSON).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let diff = newLines.difference(from: oldLines)

        var removedIndices = Set<Int>()
        var insertedAt: [Int: [String]] = [:]
        for change in diff {
            switch change {
            case let .remove(offset, _, _):
                removedIndices.insert(offset)
            case let .insert(offset, element, _):
                insertedAt[offset, default: []].append(element)
            }
        }

        var output: [ConfigDiffLine] = []
        var nextID = 0
        var oldIdx = 0
        var newIdx = 0

        while oldIdx < oldLines.count || newIdx < newLines.count {
            if oldIdx < oldLines.count, removedIndices.contains(oldIdx) {
                output.append(ConfigDiffLine(id: nextID, kind: .removed, text: oldLines[oldIdx]))
                nextID += 1
                oldIdx += 1
            } else if let inserts = insertedAt.removeValue(forKey: newIdx) {
                for ins in inserts {
                    output.append(ConfigDiffLine(id: nextID, kind: .added, text: ins))
                    nextID += 1
                    newIdx += 1
                }
            } else if oldIdx < oldLines.count {
                output.append(ConfigDiffLine(id: nextID, kind: .context, text: oldLines[oldIdx]))
                nextID += 1
                oldIdx += 1
                newIdx += 1
            } else {
                break
            }
        }

        return output
    }

    /// Collapses unchanged context lines into unified-diff style hunks so large configs show real changes immediately.
    public static func computeUnifiedHunks(
        oldJSON: String,
        newJSON: String,
        contextLines: Int = 3
    ) -> [ConfigDiffLine] {
        let full = computeDiff(oldJSON: oldJSON, newJSON: newJSON)
        let changedIndices = full.enumerated().compactMap { idx, line in
            (line.kind == .added || line.kind == .removed) ? idx : nil
        }
        guard !changedIndices.isEmpty else { return [] }

        var visible = Set<Int>()
        for idx in changedIndices {
            let low = max(0, idx - contextLines)
            let high = min(full.count - 1, idx + contextLines)
            for pos in low...high {
                visible.insert(pos)
            }
        }

        var hunks: [ConfigDiffLine] = []
        var nextID = 0
        var lastIncluded = -1

        for idx in visible.sorted() {
            if lastIncluded >= 0 && idx > lastIncluded + 1 {
                let skipped = idx - lastIncluded - 1
                hunks.append(ConfigDiffLine(id: nextID, kind: .hunkHeader, text: "@@ … \(skipped) unchanged lines … @@"))
                nextID += 1
            }
            let item = full[idx]
            hunks.append(ConfigDiffLine(id: nextID, kind: item.kind, text: item.text))
            nextID += 1
            lastIncluded = idx
        }
        return hunks
    }

    private static func normalizeNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}

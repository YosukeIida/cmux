public import Foundation

/// Resolves file-system paths out of raw terminal text.
///
/// This is the shared path heuristics layer behind cmd-click QuickLook,
/// "open file at cursor", and terminal link opening. Candidate spellings come
/// from the pure `String` transforms in this domain (shell-token unquoting
/// and unescaping, trailing-punctuation trimming, visible-line
/// tokenization); the resolver expands them for `~`, resolves relative
/// candidates against the surface cwd, standardizes, and probes in order.
///
/// The resolver is an instantiated value because resolution is pure only up
/// to the file system: every resolve probes candidates for existence, so the
/// file-existence capability is injected at init. Production uses the real
/// file system; tests inject a fake probe. This mirrors
/// ``TerminalLinkRouter``'s injected `BrowserHostNormalizing` seam.
public struct TerminalPathResolver: Sendable {
    private struct WrappedPathState {
        let rawToken: String
        let startRow: Int
        let endRow: Int
        let cellRanges: [TerminalPathCellRange]
    }

    private static let maximumWrappedRows = 8
    private static let maximumWrappedStates = 64
    private static let maximumWrappedTokenLength = 1_024

    private let fileExists: @Sendable (String) -> Bool

    /// Creates a resolver that probes candidate paths through `fileExists`.
    ///
    /// - Parameter fileExists: The file-existence capability; defaults to the
    ///   real file system.
    public init(
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.fileExists = fileExists
    }

    /// Resolves raw terminal text to an existing file path for QuickLook.
    ///
    /// Candidates are derived from the raw text (as-is, shell-unescaped,
    /// shell-unquoted, and trailing-punctuation-trimmed variants), expanded
    /// for `~`, resolved against `cwd` when relative, standardized, and probed
    /// in order. The first existing path wins.
    ///
    /// - Parameters:
    ///   - rawText: The raw text under the cursor or selection.
    ///   - cwd: The surface's working directory used for relative candidates.
    /// - Returns: The first existing standardized path, or `nil`.
    public func resolveQuicklookPath(_ rawText: String, cwd: String?) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var seenPaths: Set<String> = []
        for token in trimmed.pathResolutionCandidates() {
            let normalizedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedToken.isEmpty else { continue }

            let expandedToken = (normalizedToken as NSString).expandingTildeInPath
            let candidatePath: String
            if expandedToken.hasPrefix("/") {
                candidatePath = expandedToken
            } else {
                guard let cwd, !cwd.isEmpty else { continue }
                candidatePath = (cwd as NSString).appendingPathComponent(expandedToken)
            }

            let standardizedPath = (candidatePath as NSString).standardizingPath
            guard seenPaths.insert(standardizedPath).inserted else { continue }
            if fileExists(standardizedPath) {
                return standardizedPath
            }
        }

        return nil
    }

    /// Resolves the path token under a column of a visible terminal line.
    ///
    /// Tries the raw whitespace-delimited segment around the column first,
    /// then the shell-escape-aware token, and resolves each through
    /// ``resolveQuicklookPath(_:cwd:)``.
    ///
    /// - Parameters:
    ///   - line: The visible line text.
    ///   - column: The zero-based column under the cursor.
    ///   - cwd: The surface's working directory.
    /// - Returns: The raw token plus its resolved path, or `nil`.
    public func resolveVisibleLinePath(
        _ line: String,
        column: Int,
        cwd: String
    ) -> (rawToken: String, path: String)? {
        resolveVisibleLineFragmentPath(line, column: column, cwd: cwd).map {
            ($0.rawToken, $0.path)
        }
    }

    /// Resolves the path token under a column of a physical terminal row,
    /// falling back to recovering a token split across adjacent rows.
    ///
    /// This recovers both terminal soft wraps and TUI-authored hard wraps.
    /// Hard wraps can add indentation or decorations such as `[file]` to a
    /// continuation row, so recovery joins path-shaped token fragments rather
    /// than concatenating whole rows. `lines` must be one entry per *physical*
    /// row (a capture taken with `unwrap: false`), not a Ghostty-unwrapped
    /// logical-line capture, or `visibleRow` won't line up with `column`.
    ///
    /// - Parameters:
    ///   - lines: One entry per physical row.
    ///   - visibleRow: The physical row under the cursor, indexing `lines`.
    ///   - column: The zero-based column under the cursor, within `visibleRow`.
    ///   - cwd: The surface's working directory.
    /// - Returns: The raw token plus its resolved path, or `nil`.
    public func resolveVisibleLinePath(
        lines: [String],
        visibleRow: Int,
        column: Int,
        cwd: String
    ) -> TerminalVisiblePathResolution? {
        guard visibleRow >= 0, visibleRow < lines.count else { return nil }

        let rowLocalHit = resolveVisibleLineFragmentPath(
            lines[visibleRow],
            column: column,
            cwd: cwd
        ).map {
            TerminalVisiblePathResolution(
                rawToken: $0.rawToken,
                path: $0.path,
                cellRanges: [TerminalPathCellRange(row: visibleRow, columns: $0.columnRange)]
            )
        }
        let simpleWrappedHit = resolveSimpleWrappedPath(
            lines: lines,
            visibleRow: visibleRow,
            column: column,
            cwd: cwd
        )
        let hardWrappedHit = resolveHardWrappedPath(
            lines: lines,
            visibleRow: visibleRow,
            column: column,
            cwd: cwd
        )

        return [rowLocalHit, simpleWrappedHit, hardWrappedHit]
            .compactMap { $0 }
            .max(by: isLessCompleteResolution)
    }

    private func resolveSimpleWrappedPath(
        lines: [String],
        visibleRow: Int,
        column: Int,
        cwd: String
    ) -> TerminalVisiblePathResolution? {
        let previous = visibleRow > 0 ? lines[visibleRow - 1] : nil
        let next = visibleRow < lines.count - 1 ? lines[visibleRow + 1] : nil
        var candidates: [TerminalVisiblePathResolution] = []

        if let previous {
            let joined = previous + lines[visibleRow]
            if let hit = resolveVisibleLineFragmentPath(
                joined,
                column: column + previous.count,
                cwd: cwd
            ) {
                candidates.append(visibleResolution(
                    hit,
                    joinedRows: [(visibleRow - 1, previous.count), (visibleRow, lines[visibleRow].count)]
                ))
            }
        }

        if let next {
            let joined = lines[visibleRow] + next
            if let hit = resolveVisibleLineFragmentPath(joined, column: column, cwd: cwd) {
                candidates.append(visibleResolution(
                    hit,
                    joinedRows: [(visibleRow, lines[visibleRow].count), (visibleRow + 1, next.count)]
                ))
            }
        }

        if let previous, let next {
            let joined = previous + lines[visibleRow] + next
            if let hit = resolveVisibleLineFragmentPath(
                joined,
                column: column + previous.count,
                cwd: cwd
            ) {
                candidates.append(visibleResolution(
                    hit,
                    joinedRows: [
                        (visibleRow - 1, previous.count),
                        (visibleRow, lines[visibleRow].count),
                        (visibleRow + 1, next.count),
                    ]
                ))
            }
        }

        return candidates.max(by: isLessCompleteResolution)
    }

    private func resolveHardWrappedPath(
        lines: [String],
        visibleRow: Int,
        column: Int,
        cwd: String
    ) -> TerminalVisiblePathResolution? {
        let seedFragments = lines[visibleRow].pathTokenFragments(containingColumn: column)
        guard !seedFragments.isEmpty else { return nil }

        var pendingStates: [WrappedPathState] = []
        var seenStates: Set<String> = []
        var bestResolution: TerminalVisiblePathResolution?
        for fragment in seedFragments {
            let state = WrappedPathState(
                rawToken: fragment.text,
                startRow: visibleRow,
                endRow: visibleRow,
                cellRanges: [
                    TerminalPathCellRange(row: visibleRow, columns: fragment.columnRange)
                ]
            )
            let key = wrappedStateKey(state)
            if seenStates.insert(key).inserted {
                pendingStates.append(state)
            }
        }

        var processedStateCount = 0
        while !pendingStates.isEmpty,
              processedStateCount < Self.maximumWrappedStates {
            let stateIndex = pendingStates.indices.max { lhs, rhs in
                isLessPromisingWrappedState(pendingStates[lhs], pendingStates[rhs])
            } ?? pendingStates.startIndex
            let state = pendingStates.remove(at: stateIndex)
            processedStateCount += 1

            if state.startRow > 0,
               let hit = expandWrappedState(
                   state,
                   with: lines[state.startRow - 1].hardWrappedPathFragments(),
                   prepending: true,
                   cwd: cwd,
                   pendingStates: &pendingStates,
                   seenStates: &seenStates
               ) {
                bestResolution = moreCompleteResolution(bestResolution, hit)
            }

            if state.endRow + 1 < lines.count,
               let hit = expandWrappedState(
                   state,
                   with: lines[state.endRow + 1].hardWrappedPathFragments(),
                   prepending: false,
                   cwd: cwd,
                   pendingStates: &pendingStates,
                   seenStates: &seenStates
               ) {
                bestResolution = moreCompleteResolution(bestResolution, hit)
            }
        }

        return bestResolution
    }

    private func expandWrappedState(
        _ state: WrappedPathState,
        with fragments: [TerminalPathFragment],
        prepending: Bool,
        cwd: String,
        pendingStates: inout [WrappedPathState],
        seenStates: inout Set<String>
    ) -> TerminalVisiblePathResolution? {
        let rowCount = state.endRow - state.startRow + 2
        guard rowCount <= Self.maximumWrappedRows else { return nil }

        var bestResolution: TerminalVisiblePathResolution?
        for fragment in fragments {
            let rawToken = prepending
                ? fragment.text + state.rawToken
                : state.rawToken + fragment.text
            guard rawToken.count <= Self.maximumWrappedTokenLength else { continue }

            let expandedState = WrappedPathState(
                rawToken: rawToken,
                startRow: prepending ? state.startRow - 1 : state.startRow,
                endRow: prepending ? state.endRow : state.endRow + 1,
                cellRanges: prepending
                    ? [TerminalPathCellRange(row: state.startRow - 1, columns: fragment.columnRange)] + state.cellRanges
                    : state.cellRanges + [TerminalPathCellRange(row: state.endRow + 1, columns: fragment.columnRange)]
            )
            let key = wrappedStateKey(expandedState)
            guard seenStates.insert(key).inserted else { continue }

            // Probe before applying the pending-frontier cap. The candidate
            // that completes a path must not be discarded merely because
            // adjacent prose produced many lower-priority branches.
            if hasExplicitPathAnchor(rawToken),
               let resolvedPath = resolveQuicklookPath(rawToken, cwd: cwd) {
                bestResolution = moreCompleteResolution(
                    bestResolution,
                    TerminalVisiblePathResolution(
                        rawToken: rawToken,
                        path: resolvedPath,
                        cellRanges: expandedState.cellRanges
                    )
                )
            }

            if pendingStates.count < Self.maximumWrappedStates {
                pendingStates.append(expandedState)
            }
        }

        return bestResolution
    }

    private func isLessPromisingWrappedState(
        _ lhs: WrappedPathState,
        _ rhs: WrappedPathState
    ) -> Bool {
        let lhsRooted = lhs.rawToken.hasPrefix("/") || lhs.rawToken.hasPrefix("~")
        let rhsRooted = rhs.rawToken.hasPrefix("/") || rhs.rawToken.hasPrefix("~")
        if lhsRooted != rhsRooted {
            return !lhsRooted && rhsRooted
        }

        let lhsRows = lhs.endRow - lhs.startRow + 1
        let rhsRows = rhs.endRow - rhs.startRow + 1
        if lhsRows != rhsRows {
            return lhsRows < rhsRows
        }

        let lhsSeparators = lhs.rawToken.reduce(into: 0) { count, character in
            if character == "/" { count += 1 }
        }
        let rhsSeparators = rhs.rawToken.reduce(into: 0) { count, character in
            if character == "/" { count += 1 }
        }
        if lhsSeparators != rhsSeparators {
            return lhsSeparators < rhsSeparators
        }

        return lhs.rawToken.count < rhs.rawToken.count
    }

    private func hasExplicitPathAnchor(_ rawToken: String) -> Bool {
        rawToken.contains("/") || rawToken.hasPrefix("~")
    }

    private func moreCompleteResolution(
        _ current: TerminalVisiblePathResolution?,
        _ candidate: TerminalVisiblePathResolution
    ) -> TerminalVisiblePathResolution {
        guard let current else { return candidate }
        return isLessCompleteResolution(current, candidate) ? candidate : current
    }

    private func isLessCompleteResolution(
        _ lhs: TerminalVisiblePathResolution,
        _ rhs: TerminalVisiblePathResolution
    ) -> Bool {
        let lhsCells = lhs.cellRanges.reduce(0) { $0 + $1.columns.count }
        let rhsCells = rhs.cellRanges.reduce(0) { $0 + $1.columns.count }
        if lhsCells != rhsCells {
            return lhsCells < rhsCells
        }
        if lhs.cellRanges.count != rhs.cellRanges.count {
            return lhs.cellRanges.count < rhs.cellRanges.count
        }
        return lhs.rawToken.count < rhs.rawToken.count
    }

    private func wrappedStateKey(_ state: WrappedPathState) -> String {
        "\(state.startRow):\(state.endRow):\(state.rawToken)"
    }

    private typealias VisibleLineFragmentPath = (
        rawToken: String,
        path: String,
        columnRange: Range<Int>
    )

    private func resolveVisibleLineFragmentPath(
        _ line: String,
        column: Int,
        cwd: String
    ) -> VisibleLineFragmentPath? {
        for fragment in line.pathTokenFragments(containingColumn: column) {
            if let resolvedPath = resolveQuicklookPath(fragment.text, cwd: cwd) {
                return (fragment.text, resolvedPath, fragment.columnRange)
            }
        }
        return nil
    }

    private func visibleResolution(
        _ hit: VisibleLineFragmentPath,
        joinedRows: [(row: Int, length: Int)]
    ) -> TerminalVisiblePathResolution {
        var joinedOffset = 0
        var cellRanges: [TerminalPathCellRange] = []
        for joinedRow in joinedRows {
            let joinedRange = joinedOffset..<(joinedOffset + joinedRow.length)
            let overlap = hit.columnRange.clamped(to: joinedRange)
            if !overlap.isEmpty {
                cellRanges.append(
                    TerminalPathCellRange(
                        row: joinedRow.row,
                        columns: (overlap.lowerBound - joinedOffset)..<(overlap.upperBound - joinedOffset)
                    )
                )
            }
            joinedOffset += joinedRow.length
        }
        return TerminalVisiblePathResolution(
            rawToken: hit.rawToken,
            path: hit.path,
            cellRanges: cellRanges
        )
    }

    /// Resolves an open-URL request payload to an existing file path.
    ///
    /// Text that parses as a URL with a scheme is never treated as a file
    /// path; everything else goes through ``resolveQuicklookPath(_:cwd:)``.
    ///
    /// - Parameters:
    ///   - rawText: The raw open-URL text from the runtime.
    ///   - cwd: The surface's working directory.
    /// - Returns: The first existing standardized path, or `nil`.
    public func resolveOpenURLFilePath(_ rawText: String, cwd: String?) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard URL(string: trimmed)?.scheme == nil else { return nil }
        return resolveQuicklookPath(trimmed, cwd: cwd)
    }
}

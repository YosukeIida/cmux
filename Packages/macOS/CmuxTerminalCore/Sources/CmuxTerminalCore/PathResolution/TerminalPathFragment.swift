/// A candidate token fragment occupying a range of terminal columns.
///
/// Physical terminal rows can split one path into multiple fragments. Keeping
/// the source range lets path recovery stay anchored to the fragment that the
/// user actually clicked instead of matching an unrelated path on the row.
struct TerminalPathFragment: Sendable, Equatable, Hashable {
    /// The fragment text without surrounding terminal whitespace.
    let text: String

    /// The zero-based character columns occupied by the source token.
    let columnRange: Range<Int>

    /// Whether the source token occupies `column`.
    func contains(column: Int) -> Bool {
        columnRange.contains(column)
    }
}

/// A contiguous part of a resolved terminal path on one physical grid row.
///
/// Keeping the exact source cells in the path-resolution result lets hover
/// decoration and command-click use one canonical decision. This is especially
/// important for TUI-authored wraps, where Ghostty cannot safely infer that two
/// independently painted physical rows belong to one path.
public struct TerminalPathCellRange: Sendable, Equatable, Hashable {
    /// The zero-based physical row counted from the top of the viewport.
    public let row: Int

    /// The half-open terminal-column range occupied by the path fragment.
    public let columns: Range<Int>

    public init(row: Int, columns: Range<Int>) {
        self.row = row
        self.columns = columns
    }
}

/// An existing file-system path resolved from visible terminal cells.
public struct TerminalVisiblePathResolution: Sendable, Equatable {
    /// The terminal spelling reconstructed from one or more physical rows.
    public let rawToken: String

    /// The standardized existing path.
    public let path: String

    /// Exact physical cells that contributed to `rawToken`.
    public let cellRanges: [TerminalPathCellRange]

    public init(
        rawToken: String,
        path: String,
        cellRanges: [TerminalPathCellRange]
    ) {
        self.rawToken = rawToken
        self.path = path
        self.cellRanges = cellRanges
    }
}

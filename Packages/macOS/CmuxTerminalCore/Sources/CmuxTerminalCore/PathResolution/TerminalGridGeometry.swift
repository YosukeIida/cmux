/// Logical terminal-grid geometry used to map a pointer to a physical cell.
///
/// All dimensions use the embedder's logical coordinate space. In AppKit this
/// means points, not backing pixels. Keeping the coordinate space explicit
/// prevents Retina scale from shifting pointer hit tests to the wrong row and
/// column.
public struct TerminalGridGeometry: Sendable, Equatable {
    /// A zero-based physical terminal cell.
    public struct Cell: Sendable, Equatable {
        /// The physical row counted from the top of the viewport.
        public let row: Int

        /// The column counted from the left of the viewport.
        public let column: Int

        /// Creates a physical terminal cell.
        ///
        /// - Parameters:
        ///   - row: The zero-based physical row from the top.
        ///   - column: The zero-based column from the left.
        public init(row: Int, column: Int) {
            self.row = row
            self.column = column
        }
    }

    /// A logical rectangle occupied by terminal cells, expressed from the
    /// viewport's top-left corner.
    public struct CellRect: Sendable, Equatable {
        public let x: Double
        public let yFromTop: Double
        public let width: Double
        public let height: Double

        public init(x: Double, yFromTop: Double, width: Double, height: Double) {
            self.x = x
            self.yFromTop = yFromTop
            self.width = width
            self.height = height
        }
    }

    /// The number of physical rows in the viewport.
    public let rows: Int

    /// The number of columns in the viewport.
    public let columns: Int

    /// One cell's width in logical coordinates.
    public let cellWidth: Double

    /// One cell's height in logical coordinates.
    public let cellHeight: Double

    /// The logical inset before the first column.
    public let leftInset: Double

    /// The logical inset before the first row.
    public let topInset: Double

    /// Creates logical terminal-grid geometry.
    ///
    /// - Parameters:
    ///   - rows: The number of physical rows in the viewport.
    ///   - columns: The number of columns in the viewport.
    ///   - cellWidth: One cell's width in logical coordinates.
    ///   - cellHeight: One cell's height in logical coordinates.
    ///   - leftInset: The logical inset before the first column.
    ///   - topInset: The logical inset before the first row.
    public init(
        rows: Int,
        columns: Int,
        cellWidth: Double,
        cellHeight: Double,
        leftInset: Double,
        topInset: Double
    ) {
        self.rows = rows
        self.columns = columns
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.leftInset = leftInset
        self.topInset = topInset
    }

    /// Maps a logical pointer location to its clamped physical terminal cell.
    ///
    /// - Parameters:
    ///   - x: The pointer's horizontal position from the view's left edge.
    ///   - yFromTop: The pointer's vertical position from the view's top edge.
    /// - Returns: The physical cell, or `nil` when the geometry is invalid.
    public func cell(atX x: Double, yFromTop: Double) -> Cell? {
        guard rows > 0,
              columns > 0,
              x.isFinite,
              yFromTop.isFinite,
              cellWidth.isFinite,
              cellWidth > 0,
              cellHeight.isFinite,
              cellHeight > 0,
              leftInset.isFinite,
              topInset.isFinite else {
            return nil
        }

        let rawColumn = (x - leftInset) / cellWidth
        let rawRow = (yFromTop - topInset) / cellHeight
        guard rawColumn.isFinite, rawRow.isFinite else { return nil }

        let column: Int
        if rawColumn <= 0 {
            column = 0
        } else if rawColumn >= Double(columns) {
            column = columns - 1
        } else {
            column = Int(rawColumn.rounded(.down))
        }

        let row: Int
        if rawRow <= 0 {
            row = 0
        } else if rawRow >= Double(rows) {
            row = rows - 1
        } else {
            row = Int(rawRow.rounded(.down))
        }

        return Cell(row: row, column: column)
    }

    /// Maps resolved physical path ranges to logical viewport rectangles.
    ///
    /// Invalid and off-grid ranges are discarded; partially visible ranges
    /// are clamped. The result preserves input order so a path reconstructed
    /// from multiple physical rows is decorated in reading order.
    public func cellRects(for ranges: [TerminalPathCellRange]) -> [CellRect] {
        guard rows > 0,
              columns > 0,
              cellWidth.isFinite,
              cellWidth > 0,
              cellHeight.isFinite,
              cellHeight > 0,
              leftInset.isFinite,
              topInset.isFinite else {
            return []
        }

        return ranges.compactMap { range in
            guard range.row >= 0, range.row < rows else { return nil }
            let lower = max(0, min(columns, range.columns.lowerBound))
            let upper = max(0, min(columns, range.columns.upperBound))
            guard lower < upper else { return nil }
            return CellRect(
                x: leftInset + (Double(lower) * cellWidth),
                yFromTop: topInset + (Double(range.row) * cellHeight),
                width: Double(upper - lower) * cellWidth,
                height: cellHeight
            )
        }
    }
}

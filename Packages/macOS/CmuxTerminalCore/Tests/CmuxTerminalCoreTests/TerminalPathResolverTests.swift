import Foundation
import Testing
import CmuxTerminalCore

private func existsIn(_ existingPaths: Set<String>) -> @Sendable (String) -> Bool {
    { path in existingPaths.contains((path as NSString).standardizingPath) }
}

@Suite struct TerminalPathTrailingPunctuationTests {
    @Test func trimsTrailingPeriodAfterMarkdownFile() {
        #expect(
            "~/ClaudeCode/feature-spec-template.md.".trimmingTrailingTerminalPunctuation()
                == "~/ClaudeCode/feature-spec-template.md"
        )
    }

    @Test func trimsTrailingCommaInList() {
        #expect(
            "/tmp/fixtures/first.txt,".trimmingTrailingTerminalPunctuation()
                == "/tmp/fixtures/first.txt"
        )
    }

    @Test func trimsTrailingCloseParenWhenNoBalancedOpenParen() {
        #expect(
            "/tmp/fixtures/notes.txt)".trimmingTrailingTerminalPunctuation()
                == "/tmp/fixtures/notes.txt"
        )
    }

    @Test func preservesBalancedParensInMiddleOfPath() {
        #expect(
            "/tmp/fixtures/report (draft)/notes.txt".trimmingTrailingTerminalPunctuation()
                == "/tmp/fixtures/report (draft)/notes.txt"
        )
    }

    @Test func stripsMultipleTrailingPunctuationCharacters() {
        #expect(
            "/tmp/fixtures/report (draft).md).,!?\"".trimmingTrailingTerminalPunctuation()
                == "/tmp/fixtures/report (draft).md"
        )
    }

    @Test func trimsTrailingClosingQuote() {
        #expect(
            "/tmp/fixtures/notes.txt\"".trimmingTrailingTerminalPunctuation()
                == "/tmp/fixtures/notes.txt"
        )
    }
}

@Suite struct TerminalQuicklookPathResolutionTests {
    @Test func fallsBackToStrippedPathWhenLiteralPathIsMissing() {
        let strippedPath = "/tmp/cmux-cmdclick-path.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([strippedPath])).resolveQuicklookPath(
                "\(strippedPath).",
                cwd: "/tmp"
            ) == strippedPath
        )
    }

    @Test func prefersLiteralPathThatReallyEndsWithDot() {
        let literalPath = "/tmp/cmux-cmdclick-literal-dot.md."
        let strippedPath = "/tmp/cmux-cmdclick-literal-dot.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([literalPath, strippedPath])).resolveQuicklookPath(
                literalPath,
                cwd: "/tmp"
            ) == literalPath
        )
    }

    @Test func prefersLiteralPathThatReallyEndsWithParen() {
        let literalPath = "/tmp/cmux-cmdclick-literal-paren)"
        let strippedPath = "/tmp/cmux-cmdclick-literal-paren"
        #expect(
            TerminalPathResolver(fileExists: existsIn([literalPath, strippedPath])).resolveQuicklookPath(
                literalPath,
                cwd: "/tmp"
            ) == literalPath
        )
    }

    @Test func resolvesRelativeMarkdownPathWithTrailingDot() {
        let cwd = "/Users/dev/project"
        let existingFile = "/Users/dev/project/docs/specs/2026-05-22-test.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveQuicklookPath(
                "docs/specs/2026-05-22-test.md.",
                cwd: cwd
            ) == existingFile
        )
    }

    @Test func resolvesRelativePathWithTrailingComma() {
        let cwd = "/Users/dev/project"
        let existingFile = "/Users/dev/project/src/main.swift"
        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveQuicklookPath(
                "src/main.swift,",
                cwd: cwd
            ) == existingFile
        )
    }

    @Test func returnsNilForRelativePathThatDoesNotExist() {
        #expect(
            TerminalPathResolver(fileExists: existsIn([])).resolveQuicklookPath(
                "docs/nonexistent.md.",
                cwd: "/Users/dev/project"
            ) == nil
        )
    }

    @Test func relativeCandidateWithoutCwdIsSkipped() {
        #expect(
            TerminalPathResolver(fileExists: { _ in true }).resolveQuicklookPath(
                "src/main.swift",
                cwd: nil
            ) == nil
        )
    }

    @Test func unquotesShellQuotedToken() {
        let existingFile = "/tmp/cmux quicklook spaced.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveQuicklookPath(
                "\"\(existingFile)\"",
                cwd: "/tmp"
            ) == existingFile
        )
    }

    @Test func unescapesBackslashEscapedSpaces() {
        let existingFile = "/tmp/cmux quicklook escaped.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveQuicklookPath(
                "/tmp/cmux\\ quicklook\\ escaped.md",
                cwd: "/tmp"
            ) == existingFile
        )
    }
}

@Suite struct TerminalOpenURLFilePathTests {
    @Test func resolvesAbsoluteMarkdownPathWithTrailingDot() {
        let existingFile = "/Users/dev/project/skills/marketing/data/lawrencecchen-tweets.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveOpenURLFilePath(
                "\(existingFile).",
                cwd: "/Users/dev/project"
            ) == existingFile
        )
    }

    @Test func resolvesQuotedAbsoluteMarkdownPathWithTrailingDot() {
        let existingFile = "/Users/dev/project/skills/marketing/data/lawrencecchen-tweets.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveOpenURLFilePath(
                "\"\(existingFile).\"",
                cwd: "/Users/dev/project"
            ) == existingFile
        )
    }

    @Test func textWithURLSchemeIsNeverTreatedAsFilePath() {
        #expect(
            TerminalPathResolver(fileExists: { _ in true }).resolveOpenURLFilePath(
                "file:///tmp/test.md",
                cwd: "/tmp"
            ) == nil
        )
        #expect(
            TerminalPathResolver(fileExists: { _ in true }).resolveOpenURLFilePath(
                "mailto:test@example.com",
                cwd: "/tmp"
            ) == nil
        )
    }

    @Test func schemelessRelativeAndAbsoluteTextStaysEligible() {
        let relative = "/Users/dev/project/docs/specs/2026-05-22-test.md"
        #expect(
            TerminalPathResolver(fileExists: existsIn([relative])).resolveOpenURLFilePath(
                "docs/specs/2026-05-22-test.md.",
                cwd: "/Users/dev/project"
            ) == relative
        )
    }
}

@Suite struct TerminalVisibleLineResolutionTests {
    @Test func visibleLinesKeepsTrailingRowsOnly() {
        let text = "one\ntwo\nthree\nfour"
        #expect(text.visibleLines(rows: 2) == ["three", "four"])
        #expect(text.visibleLines(rows: 10) == ["one", "two", "three", "four"])
    }

    @Test func visibleLinesPreservesEmptyLines() {
        #expect("a\n\nb".visibleLines(rows: 3) == ["a", "", "b"])
    }

    @Test func physicalViewportLinesPadsOmittedTrailingRowsAtBottom() {
        #expect(
            "header\npath-first-half\npath-second-half".physicalViewportLines(rows: 6) == [
                "header",
                "path-first-half",
                "path-second-half",
                "",
                "",
                "",
            ]
        )
    }

    @Test func resolvesTopDisplayedHardWrappedPathAtTopGridRows() throws {
        let cwd = "/Users/dev/project"
        let existingFile = cwd + "/research/docs/notes/2026-07-31_key_cost_volume_price_and_probability_floor.md"
        let firstPathFragment = "research/docs/notes/2026-07-31_key_cost_volume_price_and_probab"
        let secondPathFragment = "ility_floor.md"
        let viewportText = """
        CURRENT EXISTING PATHS
          - md: \(firstPathFragment)
        \(secondPathFragment)
        """
        let lines = viewportText.physicalViewportLines(rows: 42)
        #expect(lines[0] == "CURRENT EXISTING PATHS")
        #expect(lines[2] == "ility_floor.md")
        #expect(lines[41].isEmpty)

        let geometry = TerminalGridGeometry(
            rows: 42,
            columns: 69,
            cellWidth: 8,
            cellHeight: 15,
            leftInset: 0,
            topInset: 0
        )
        let displayedContinuationCell = try #require(
            geometry.cell(atX: 16, yFromTop: 37.5)
        )
        #expect(displayedContinuationCell == TerminalGridGeometry.Cell(row: 2, column: 2))

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: displayedContinuationCell.row,
                column: displayedContinuationCell.column,
                cwd: cwd
            )
        )
        #expect(resolution.path == existingFile)
        #expect(
            resolution.cellRanges == [
                TerminalPathCellRange(
                    row: 1,
                    columns: 8..<(8 + firstPathFragment.count)
                ),
                TerminalPathCellRange(
                    row: 2,
                    columns: 0..<secondPathFragment.count
                ),
            ]
        )
    }

    @Test(arguments: [1, 2])
    func clickableClaudePhysicalWrapProducesMatchingUnderlineCells(clickedRow: Int) throws {
        let cwd = "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code"
        let first = "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code/research/do"
        let second = "cs/notes/2026-07-31_key_cost_volume_price_and_probability_floor.md"
        let existingFile = first + second
        let lines = ["  - md:", first, second]
        let column = clickedRow == 1 ? 20 : 4

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: clickedRow,
                column: column,
                cwd: cwd
            )
        )

        #expect(resolution.path == existingFile)
        #expect(
            resolution.cellRanges == [
                TerminalPathCellRange(row: 1, columns: 0..<first.count),
                TerminalPathCellRange(row: 2, columns: 0..<second.count),
            ]
        )

        let geometry = TerminalGridGeometry(
            rows: 42,
            columns: 160,
            cellWidth: 8,
            cellHeight: 15,
            leftInset: 4,
            topInset: 3
        )
        #expect(
            geometry.cellRects(for: resolution.cellRanges) == [
                TerminalGridGeometry.CellRect(
                    x: 4,
                    yFromTop: 18,
                    width: Double(first.count) * 8,
                    height: 15
                ),
                TerminalGridGeometry.CellRect(
                    x: 4,
                    yFromTop: 33,
                    width: Double(second.count) * 8,
                    height: 15
                ),
            ]
        )
    }

    @Test(arguments: [0, 1, 2, 3])
    func fourRowClaudeWrapPrefersCompleteFileOverExistingDirectoryPrefix(
        clickedRow: Int
    ) throws {
        let cwd = "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code"
        let fragments = [
            "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code/research",
            "/docs/notes/2026-07-31_key_cost_vol",
            "ume_price_and_probability_floor.md",
        ]
        let firstDisplayFragment = "/Users/yosuke/workspace/githu"
        let secondDisplayFragment = "b.com/TMLlaboratory/s-code/research"
        let completeFile = fragments.joined()
        let existingDirectoryPrefix = fragments[0]
        let lines = [
            "  - md: \(firstDisplayFragment)",
            secondDisplayFragment,
            fragments[1],
            fragments[2],
        ]
        let clickedColumn = clickedRow == 0 ? 12 : 4

        let resolution = try #require(
            TerminalPathResolver(
                fileExists: existsIn([existingDirectoryPrefix, completeFile])
            ).resolveVisibleLinePath(
                lines: lines,
                visibleRow: clickedRow,
                column: clickedColumn,
                cwd: cwd
            )
        )

        #expect(resolution.path == completeFile)
        #expect(resolution.rawToken == completeFile)
        #expect(
            resolution.cellRanges == [
                TerminalPathCellRange(
                    row: 0,
                    columns: 8..<(8 + firstDisplayFragment.count)
                ),
                TerminalPathCellRange(
                    row: 1,
                    columns: 0..<secondDisplayFragment.count
                ),
                TerminalPathCellRange(row: 2, columns: 0..<fragments[1].count),
                TerminalPathCellRange(row: 3, columns: 0..<fragments[2].count),
            ]
        )
    }

    @Test func fourRowPathIgnoresAdjacentPathLikeOutput() throws {
        let cwd = "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code"
        let directory = "\(cwd)/research"
        let markdown = "\(directory)/docs/notes/2026-07-31_key_cost_volume_price_and_probability_floor.md"
        let html = "\(directory)/docs/notes/2026-07-31_scaffold_kl_foundations_and_measurement_limits.html"
        let lines = [
            "FOUR-ROW CMD+CLICK - hover and click any row:",
            "  - md: /Users/yosuke/workspace/githu",
            "b.com/TMLlaboratory/s-code/research",
            "/docs/notes/2026-07-31_key_cost_vol",
            "ume_price_and_probability_floor.md",
            "",
            "  - html: /Users/yosuke/workspace/githu",
            "b.com/TMLlaboratory/s-code/research",
            "/docs/notes/2026-07-31_scaffold_kl_fou",
            "ndations_and_measurement_limits.html",
            "yosuke@host:~/workspace/github.com/TMLlaboratory/s-code/ >",
        ]

        let resolution = try #require(
            TerminalPathResolver(
                fileExists: existsIn([directory, markdown, html])
            ).resolveVisibleLinePath(
                lines: lines,
                visibleRow: 2,
                column: 4,
                cwd: cwd
            )
        )

        #expect(resolution.path == markdown)
        #expect(resolution.cellRanges.map(\.row) == [1, 2, 3, 4])
    }

    @Test func resolvesRawSegmentUnderColumn() throws {
        let existingFile = "/tmp/cmux-visible-line.md"
        let line = "open /tmp/cmux-visible-line.md now"
        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                line,
                column: 8,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
        #expect(resolution.rawToken == "/tmp/cmux-visible-line.md")
    }

    @Test func resolvesShellEscapedTokenSpanningSpaces() throws {
        let existingFile = "/tmp/cmux visible escaped.md"
        let line = "cat /tmp/cmux\\ visible\\ escaped.md"
        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                line,
                column: 6,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
    }

    @Test func returnsNilWhenColumnSitsOnHardDelimiter() {
        #expect(
            TerminalPathResolver(fileExists: { _ in true }).resolveVisibleLinePath(
                "a\tb",
                column: 1,
                cwd: "/tmp"
            ) == nil
        )
    }

    // A path wider than the terminal soft-wraps across physical rows. `lines`
    // here mirrors a `ghostty_surface_read_text_no_unwrap` capture: one entry
    // per physical row, with the token split mid-string across two entries.
    @Test func resolvesPathThatSoftWrapsAcrossTwoPhysicalRows() throws {
        let existingFile = "/Users/yosuke/workspace/github.com/YosukeIida/dotfiles/README.md"
        let firstRow = "/Users/yosuke/workspace/github.com/YosukeIida/dotfiles/"
        let secondRow = "README.md"
        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: [firstRow, secondRow],
                visibleRow: 1,
                column: 0,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
    }

    @Test func resolvesPathThatSoftWrapsWhenClickLandsOnFirstRow() throws {
        let existingFile = "/Users/yosuke/workspace/github.com/YosukeIida/dotfiles/README.md"
        let firstRow = "/Users/yosuke/workspace/github.com/YosukeIida/dotfiles/"
        let secondRow = "README.md"
        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: [firstRow, secondRow],
                visibleRow: 0,
                column: 5,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
    }

    @Test func resolvesPathThatSoftWrapsAcrossThreePhysicalRows() throws {
        let existingFile = "/tmp/one/two/three/four/five/six/seven/eight/nine/ten.md"
        let firstRow = "/tmp/one/two/three/four/"
        let secondRow = "five/six/seven/eight/"
        let thirdRow = "nine/ten.md"
        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: [firstRow, secondRow, thirdRow],
                visibleRow: 1,
                column: 0,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
    }

    @Test(arguments: [0, 1])
    func resolvesClaudeCodeHardWrappedMarkdownListPath(clickedRow: Int) throws {
        let cwd = "/Users/dev/project"
        let relativePath = "research/docs/notes/20260731_key_cost_volume_price_and_probability_floor.md"
        let existingFile = "\(cwd)/\(relativePath)"
        let lines = [
            "  - md: research/docs/notes/20260731_key_cost_volume_price_and_probability_f",
            "  loor.md",
        ]
        let column = clickedRow == 0 ? 24 : 4

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: clickedRow,
                column: column,
                cwd: cwd
            )
        )

        #expect(resolution.path == existingFile)
        #expect(resolution.rawToken == relativePath)
    }

    @Test func resolvesReportedISODateHardWrappedNotePathsFromEitherRow() throws {
        let cwd = "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code"
        let cases: [(lines: [String], relativePath: String, columns: [Int])] = [
            (
                lines: [
                    "- md: research/docs/notes/2026-07-31_key_cost_volume_price_and_probab",
                    "ility_floor.md",
                ],
                relativePath: "research/docs/notes/2026-07-31_key_cost_volume_price_and_probability_floor.md",
                columns: [12, 4]
            ),
            (
                lines: [
                    "- html: research/docs/notes/2026-07-31_scaffold_kl_foundations_and_me",
                    "asurement_limits.html",
                ],
                relativePath: "research/docs/notes/2026-07-31_scaffold_kl_foundations_and_measurement_limits.html",
                columns: [14, 5]
            ),
        ]

        for testCase in cases {
            let existingFile = "\(cwd)/\(testCase.relativePath)"
            let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))

            for clickedRow in testCase.lines.indices {
                let resolution = try #require(
                    resolver.resolveVisibleLinePath(
                        lines: testCase.lines,
                        visibleRow: clickedRow,
                        column: testCase.columns[clickedRow],
                        cwd: cwd
                    )
                )

                #expect(resolution.path == existingFile)
                #expect(resolution.rawToken == testCase.relativePath)
            }
        }
    }

    @Test(arguments: [0, 1])
    func resolvesClaudeCodeHardWrappedFileAttachmentPath(clickedRow: Int) throws {
        let cwd = "/Users/dev/project"
        let relativePath = "research/docs/notes/20260731_key_cost_volume_price_and_probability_floor.md"
        let existingFile = "\(cwd)/\(relativePath)"
        let lines = [
            "  ›      research/docs/notes/20260731_key_cost_volume_price_and_probab ",
            "  [file] ility_floor.md                                               (12KB)",
        ]
        let column = clickedRow == 0 ? 22 : 12

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: clickedRow,
                column: column,
                cwd: cwd
            )
        )

        #expect(resolution.path == existingFile)
        #expect(resolution.rawToken == relativePath)
    }

    @Test(arguments: [0, 1])
    func resolvesClaudeCodeHardWrappedHTMLPathWithSplitSizeDecoration(clickedRow: Int) throws {
        let cwd = "/Users/dev/project"
        let relativePath = "research/docs/notes/20260731_scaffold_kl_foundations_and_measurement_limits.html"
        let existingFile = "\(cwd)/\(relativePath)"
        let lines = [
            "  ›      research/docs/notes/20260731_scaffold_kl_foundations_and_mea (59.8K",
            "  [file] surement_limits.html                                        B)",
        ]
        let column = clickedRow == 0 ? 22 : 14

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: clickedRow,
                column: column,
                cwd: cwd
            )
        )

        #expect(resolution.path == existingFile)
        #expect(resolution.rawToken == relativePath)
    }

    @Test func resolvesThreeRowHardWrapFromMiddleFragment() throws {
        let cwd = "/Users/dev/project"
        let relativePath = "research/docs/notes/claude_code_hard_wrapped.md"
        let existingFile = "\(cwd)/\(relativePath)"
        let lines = [
            "  - md: research/docs/notes/claude_",
            "    code_hard_",
            "  [file] wrapped.md (5KB)",
        ]

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: 1,
                column: 8,
                cwd: cwd
            )
        )

        #expect(resolution.path == existingFile)
        #expect(resolution.rawToken == relativePath)
    }

    @Test func prefersFullHardWrappedPathOverExistingSuffixDecoy() throws {
        let cwd = "/Users/dev/project"
        let fullPath = "\(cwd)/research/docs/notes/probability_floor.md"
        let suffixDecoy = "\(cwd)/floor.md"
        let lines = [
            "  - md: research/docs/notes/probability_",
            "  floor.md",
        ]

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([fullPath, suffixDecoy])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: 1,
                column: 4,
                cwd: cwd
            )
        )

        #expect(resolution.path == fullPath)
        #expect(resolution.rawToken == "research/docs/notes/probability_floor.md")
    }

    @Test(arguments: [(1, 3), (1, 58)])
    func doesNotResolveClaudeCodeAttachmentDecorations(clickedCell: (row: Int, column: Int)) {
        let cwd = "/Users/dev/project"
        let existingFile = "\(cwd)/research/docs/notes/probability_floor.md"
        let lines = [
            "  ›      research/docs/notes/probability_ ",
            "  [file] floor.md                                      (12KB)",
        ]

        #expect(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: clickedCell.row,
                column: clickedCell.column,
                cwd: cwd
            ) == nil
        )
    }

    @Test func doesNotJoinRowsWhenRowLocalTokenAlreadyResolves() throws {
        let existingFile = "/tmp/cmux-visible-line.md"
        let unrelatedNeighbor = "totally unrelated output that should never be consulted"
        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: [unrelatedNeighbor, "open \(existingFile) now", unrelatedNeighbor],
                visibleRow: 1,
                column: 8,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
    }

    @Test func returnsNilWhenNeitherRowLocalNorJoinedTokenResolves() {
        #expect(
            TerminalPathResolver(fileExists: { _ in false }).resolveVisibleLinePath(
                lines: ["some output", "more output"],
                visibleRow: 0,
                column: 2,
                cwd: "/tmp"
            ) == nil
        )
    }

    @Test func resolvesSoftWrappedPathUsingLogicalPointerGeometry() throws {
        let existingFile = "/Users/dev/project/a/long/path/README.md"
        var lines = Array(repeating: "", count: 42)
        lines[10] = "/Users/dev/project/a/long/path/"
        lines[11] = "README.md"

        // Mirrors a Retina terminal: Ghostty's raw cell height is 30 backing
        // pixels, while the pointer and logical grid metrics are in points.
        // Treating the raw pixel height as points maps this hover to row 5;
        // the logical geometry correctly maps it to wrapped row 11.
        let geometry = TerminalGridGeometry(
            rows: 42,
            columns: 65,
            cellWidth: 8,
            cellHeight: 15,
            leftInset: 4,
            topInset: 4
        )
        let cell = try #require(geometry.cell(atX: 24, yFromTop: 176))
        #expect(cell == TerminalGridGeometry.Cell(row: 11, column: 2))

        let resolution = try #require(
            TerminalPathResolver(fileExists: existsIn([existingFile])).resolveVisibleLinePath(
                lines: lines,
                visibleRow: cell.row,
                column: cell.column,
                cwd: "/tmp"
            )
        )
        #expect(resolution.path == existingFile)
    }
}

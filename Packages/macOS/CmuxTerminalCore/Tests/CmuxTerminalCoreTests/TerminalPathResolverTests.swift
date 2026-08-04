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
}

@Suite struct TerminalWrappedPathResolutionTests {
    // Exact repro from issue #8810: a hard wrap splits mid-word (no
    // punctuation before the break), e.g. `/…/TMLlaborator` on one row and
    // `y` alone on the next.
    @Test func resolvesExactReproAcrossHardWrap() throws {
        let existingFile = "/Users/dev/project/TMLlaborator" + "y"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        let clickedRow = "/Users/dev/project/TMLlaborator"

        let seed = try #require(
            resolver.wrappedPathSeed(in: clickedRow, column: clickedRow.count - 1, cwd: "/tmp")
        )
        #expect(seed.direction == .next)

        let candidate = try #require(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "y", cwd: "/tmp")
        )
        #expect(candidate.path == existingFile)
    }

    @Test func previousDirectionJoinsTrailingFragmentOfRowAbove() throws {
        let existingFile = "/Users/dev/project/very-long-directory-name/file.txt"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        // The previous row wrapped, leaving the tail of the path (no
        // leading `/`) at the start of the clicked row.
        let clickedRow = "file.txt"
        let previousRow = "/Users/dev/project/very-long-directory-name/"

        let seed = try #require(
            resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: "/tmp")
        )
        #expect(seed.direction == .previous)

        let candidate = try #require(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: previousRow, cwd: "/tmp")
        )
        #expect(candidate.path == existingFile)
    }

    @Test func rowLocalResolutionTakesPriorityOverWrapDetection() {
        let existingFile = "/tmp/cmux-wrap-row-local.md"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        #expect(
            resolver.wrappedPathSeed(
                in: existingFile,
                column: 2,
                cwd: "/tmp"
            ) == nil
        )
    }

    @Test func nonSlashTokenWithoutLeadingBoundaryReturnsNil() {
        let resolver = TerminalPathResolver(fileExists: existsIn([]))
        // A tab hard-delimits "bar" from "foo", but "foo" isn't just
        // spaces, so the leading boundary isn't touched.
        let clickedRow = "foo\tbar"
        #expect(
            resolver.wrappedPathSeed(in: clickedRow, column: 4, cwd: "/tmp") == nil
        )
    }

    @Test func slashPrefixedTokenWithoutTrailingBoundaryReturnsNil() {
        let resolver = TerminalPathResolver(fileExists: existsIn([]))
        // A tab hard-delimits "/subdir" from "extra", but "extra" isn't
        // whitespace, so the trailing boundary isn't touched.
        let clickedRow = "/subdir\textra"
        #expect(
            resolver.wrappedPathSeed(in: clickedRow, column: 1, cwd: "/tmp") == nil
        )
    }

    @Test func nonASCIIRowFailsClosed() {
        let resolver = TerminalPathResolver(fileExists: existsIn([]))
        let clickedRow = "/Users/dev/caf\u{e9}proj"
        #expect(
            resolver.wrappedPathSeed(in: clickedRow, column: 5, cwd: "/tmp") == nil
        )
    }

    @Test func coincidentalAdjacentFragmentThatAloneExistsIsRejected() {
        let joinedFile = "/Users/dev/project/TMLlaboratory"
        let fragmentAloneFile = "/tmp/y"
        let resolver = TerminalPathResolver(fileExists: existsIn([joinedFile, fragmentAloneFile]))
        let clickedRow = "/Users/dev/project/TMLlaborator"

        guard let seed = resolver.wrappedPathSeed(
            in: clickedRow,
            column: clickedRow.count - 1,
            cwd: "/tmp"
        ) else {
            Issue.record("Expected a seed for the clicked row")
            return
        }

        #expect(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "y", cwd: "/tmp") == nil
        )
    }

    @Test func candidateNotStartingWithSlashIsRejected() {
        let resolver = TerminalPathResolver(fileExists: existsIn([]))
        let clickedRow = "notAbsolute"
        // Not `/`-prefixed and touches the leading boundary, so direction
        // is `.previous`, but the joined candidate still won't start with
        // `/` since neither fragment does.
        let seed = resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: "/tmp")
        guard let seed else {
            Issue.record("Expected a seed for the non-slash token")
            return
        }
        #expect(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "prefix", cwd: "/tmp") == nil
        )
    }

    @Test func continuationIndentationBeyondLimitIsRejected() {
        let existingFile = "/Users/dev/project/TMLlaboratory"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        let clickedRow = "/Users/dev/project/TMLlaborator"
        let seed = resolver.wrappedPathSeed(in: clickedRow, column: clickedRow.count - 1, cwd: "/tmp")
        guard let seed else {
            Issue.record("Expected a seed for the clicked row")
            return
        }

        let deeplyIndentedAdjacentRow = String(repeating: " ", count: 17) + "y"
        #expect(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: deeplyIndentedAdjacentRow, cwd: "/tmp") == nil
        )
    }

    @Test func oversizedTokenIsRejected() {
        let resolver = TerminalPathResolver(fileExists: existsIn([]))
        let oversizedToken = "/" + String(repeating: "a", count: 2000)
        #expect(
            resolver.wrappedPathSeed(in: oversizedToken, column: 0, cwd: "/tmp") == nil
        )
    }

    @Test func nativeMatchKeyIsTheNormalizedClickedToken() throws {
        let existingFile = "/Users/dev/project/TMLlaboratory"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        let clickedRow = "/Users/dev/project/TMLlaborator"
        let seed = try #require(
            resolver.wrappedPathSeed(in: clickedRow, column: clickedRow.count - 1, cwd: "/tmp")
        )
        let candidate = try #require(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "y", cwd: "/tmp")
        )
        #expect(candidate.nativeMatchKey == clickedRow)
    }

    // Dogfood regression: a hard-wrapped previous row containing multiple
    // `/` characters (not just the single `/` in the v4/v5 "TMLlaborator"
    // fixture) must still join using the *whole* previous row as the
    // fragment, not just the segment after the last `/`. A last-segment-only
    // extraction would produce "notes/...html" (no leading `/`), which the
    // absolute-only guard rejects, silently falling through to Ghostty's own
    // (wrong) bare-relative-path match.
    @Test func previousDirectionJoinsWholeRowWithMultipleSlashes() throws {
        let row1 = "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code/research/docs/not"
        let row2 = "es/2026-07-31_scaffold_kl_foundations_and_measurement_limits.html"
        let joinedPath = row1 + row2
        let resolver = TerminalPathResolver(fileExists: existsIn([joinedPath]))

        for column in [0, 5, 30, row2.count - 1] {
            let seed = try #require(
                resolver.wrappedPathSeed(in: row2, column: column, cwd: "/tmp"),
                "Expected a seed at column \(column)"
            )
            #expect(seed.direction == .previous)

            let candidate = try #require(
                resolver.resolveWrappedCandidate(seed: seed, adjacentRow: row1, cwd: "/tmp"),
                "Expected a candidate at column \(column)"
            )
            #expect(candidate.path == joinedPath)
        }
    }
}

@Suite struct TerminalWrappedRelativePathResolutionTests {
    // Review counter-example: two unrelated bare words that happen to
    // concatenate into an existing relative path must not false-positive.
    // The per-fragment existence guard, ASCII, single-candidate, and A-B-A
    // checks don't rule this out on their own since none of them reason
    // about whether the join is a real path shape.
    @Test func unrelatedAdjacentWordsDoNotFalsePositiveOnCoincidentalJoin() {
        let coincidental = "/tmp/foobar"
        let resolver = TerminalPathResolver(fileExists: existsIn([coincidental]))
        let clickedRow = "bar"
        guard let seed = resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: "/tmp") else {
            Issue.record("Expected a seed for the non-slash token")
            return
        }
        #expect(seed.direction == .previous)
        #expect(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "foo", cwd: "/tmp") == nil
        )
    }

    // Path-shape constraint: a relative candidate with a dotted leaf but no
    // `/` at all is rejected, even though the joined path happens to exist
    // (existence alone is not enough — a bare filename join isn't
    // path-shaped the way Ghostty's own bare_relative_path_branch is).
    @Test func relativeCandidateWithoutSlashIsRejectedByPathShape() {
        let resolver = TerminalPathResolver(fileExists: existsIn(["/tmp/foo.txt"]))
        let clickedRow = ".txt"
        guard let seed = resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: "/tmp") else {
            Issue.record("Expected a seed for the non-slash token")
            return
        }
        #expect(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "foo", cwd: "/tmp") == nil
        )
    }

    // An explicit relative marker (`./`) is allowed even without a dotted
    // leaf requirement being separately satisfied by the marker itself, and
    // the resolved path is the cwd-joined, standardized absolute path —
    // never the raw "./..." string.
    @Test func explicitRelativePrefixIsAllowedAndResolvesToAbsolutePath() throws {
        let cwd = "/Users/dev/project"
        let existingFile = "/Users/dev/project/relproj/report.md"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        let clickedRow = "t.md"

        let seed = try #require(
            resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: cwd)
        )
        #expect(seed.direction == .previous)

        let candidate = try #require(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "./relproj/repor", cwd: cwd)
        )
        #expect(candidate.path == existingFile)
    }

    // Continuation-side click, bare relative candidate (no explicit marker):
    // contains `/` and has a dotted leaf, so it's path-shaped, and it
    // resolves against cwd to the standardized absolute path.
    @Test func continuationSideRelativeWrapSucceedsWithDottedBareRelative() throws {
        let cwd = "/Users/dev/project"
        let existingFile = "/Users/dev/project/notes/report.md"
        let resolver = TerminalPathResolver(fileExists: existsIn([existingFile]))
        let clickedRow = "t.md"

        let seed = try #require(
            resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: cwd)
        )
        #expect(seed.direction == .previous)

        let candidate = try #require(
            resolver.resolveWrappedCandidate(seed: seed, adjacentRow: "notes/repor", cwd: cwd)
        )
        #expect(candidate.path == existingFile)
        #expect(candidate.path != "notes/report.md")
    }

    // Leading-side click gap (issue #8810 follow-up): a bare-relative token
    // that touches both the leading and trailing boundary of its row (a
    // lone token filling the whole row, e.g. "research/docs/not" wrapping
    // to "es/report.html") is the *start* of the wrapped path, so it should
    // be resolvable via `.next`. Today's direction rule only ever reports
    // `.previous` for a non-`/`-prefixed token, regardless of which
    // boundary(ies) it touches, so a `.next` derivation is never even
    // attempted for the leading row of a wrapped relative path.
    @Test func bareRelativeTokenTouchingBothBoundariesCannotYetDeriveNextDirection() {
        let resolver = TerminalPathResolver(fileExists: existsIn([]))
        let clickedRow = "research/docs/not"
        let seed = resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: "/tmp")
        #expect(seed?.direction == .next)
    }
}

import CmuxTerminalCore
import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite("Terminal command-click arbitrator")
struct TerminalCommandClickArbitratorTests {
    private static let candidate = TerminalWrappedPathResolution(
        path: "/Users/dev/project/TMLlaboratory",
        nativeMatchKeys: [
            "/Users/dev/project/TMLlaborator" + "y",
            "/Users/dev/project/TMLlaborator",
            "y",
        ]
    )

    private static let otherCandidate = TerminalWrappedPathResolution(
        path: "/Users/dev/project/other",
        nativeMatchKeys: ["/Users/dev/project/other-token"]
    )

    // MARK: openURLCallbackResult

    @Test("An explicit scheme always passes through, even with a prepared candidate")
    func explicitSchemePassesThroughOverPreparedCandidate() {
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: .prepared(Self.candidate),
            hasExplicitScheme: true,
            matchKey: Self.candidate.nativeMatchKeys[0]
        )
        #expect(result.nextState == .nativePassthrough)
        #expect(result.shouldClaim == false)
    }

    @Test("file: scheme passes through like any other explicit scheme")
    func fileSchemePassesThrough() {
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: nil,
            hasExplicitScheme: true,
            matchKey: "file:///Users/dev/project/TMLlaboratory"
        )
        #expect(result.nextState == .nativePassthrough)
        #expect(result.shouldClaim == false)
    }

    // Any of the finite `nativeMatchKeys` claims — not just the first
    // (full-candidate) entry. Ghostty's own hard-wrap link continuation can
    // report either the whole joined match or just one row's independent
    // fragment for the same click, and both are legitimate native shapes
    // for the winning direction.
    @Test("An exact match against any of a prepared candidate's finite keys claims the URL", arguments: [0, 1, 2])
    func exactMatchAgainstAnyPreparedKeyClaims(keyIndex: Int) {
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: .prepared(Self.candidate),
            hasExplicitScheme: false,
            matchKey: Self.candidate.nativeMatchKeys[keyIndex]
        )
        #expect(result.nextState == .overridePending(Self.candidate))
        #expect(result.shouldClaim == true)
    }

    @Test("A mismatched key against a prepared candidate passes through")
    func mismatchedKeyPassesThrough() {
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: .prepared(Self.candidate),
            hasExplicitScheme: false,
            matchKey: Self.otherCandidate.nativeMatchKeys[0]
        )
        #expect(result.nextState == .nativePassthrough)
        #expect(result.shouldClaim == false)
    }

    // A fourth, unrelated target and any partial (substring/suffix) variant
    // of a real key must never claim — only an exact match against one of
    // the finite keys does.
    @Test(
        "Unknown or partial targets never claim",
        arguments: [
            "/Users/dev/project/unrelated-fourth-target",
            // A genuine suffix of key[0] that isn't itself equal to any key.
            String("/Users/dev/project/TMLlaboratory".dropFirst(5)),
        ]
    )
    func unknownOrPartialTargetsNeverClaim(matchKey: String) {
        #expect(!Self.candidate.nativeMatchKeys.contains(matchKey))
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: .prepared(Self.candidate),
            hasExplicitScheme: false,
            matchKey: matchKey
        )
        #expect(result.nextState == .nativePassthrough)
        #expect(result.shouldClaim == false)
    }

    @Test("No prepared state and no scheme still passes through (substring matching is never attempted)")
    func noPreparedStatePassesThrough() {
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: nil,
            hasExplicitScheme: false,
            matchKey: "/Users/dev/project/TMLlaboratory"
        )
        #expect(result.nextState == .nativePassthrough)
        #expect(result.shouldClaim == false)
    }

    @Test("nativePassthrough state never re-claims a later callback")
    func nativePassthroughStateDoesNotClaim() {
        let result = TerminalCommandClickArbitrator.openURLCallbackResult(
            currentState: .nativePassthrough,
            hasExplicitScheme: false,
            matchKey: Self.candidate.nativeMatchKeys[0]
        )
        #expect(result.nextState == .nativePassthrough)
        #expect(result.shouldClaim == false)
    }

    // MARK: releaseAction

    @Test("nil final state defers to the existing word-under-cursor logic")
    func nilFinalStateDefers() {
        #expect(
            TerminalCommandClickArbitrator.releaseAction(finalState: nil, ghosttyConsumed: false) == .none
        )
        #expect(
            TerminalCommandClickArbitrator.releaseAction(finalState: nil, ghosttyConsumed: true) == .none
        )
    }

    @Test("nativePassthrough final state never opens the wrapped candidate")
    func nativePassthroughFinalStateOpensNothing() {
        #expect(
            TerminalCommandClickArbitrator.releaseAction(finalState: .nativePassthrough, ghosttyConsumed: false) == .none
        )
        #expect(
            TerminalCommandClickArbitrator.releaseAction(finalState: .nativePassthrough, ghosttyConsumed: true) == .none
        )
    }

    @Test("overridePending opens the candidate regardless of ghosttyConsumed")
    func overridePendingAlwaysOpens() {
        #expect(
            TerminalCommandClickArbitrator.releaseAction(
                finalState: .overridePending(Self.candidate),
                ghosttyConsumed: false
            ) == .openWrappedCandidate(Self.candidate)
        )
        #expect(
            TerminalCommandClickArbitrator.releaseAction(
                finalState: .overridePending(Self.candidate),
                ghosttyConsumed: true
            ) == .openWrappedCandidate(Self.candidate)
        )
    }

    @Test("prepared opens the candidate only when Ghostty didn't consume the release")
    func preparedOpensOnlyWhenNotConsumed() {
        #expect(
            TerminalCommandClickArbitrator.releaseAction(
                finalState: .prepared(Self.candidate),
                ghosttyConsumed: false
            ) == .openWrappedCandidate(Self.candidate)
        )
        #expect(
            TerminalCommandClickArbitrator.releaseAction(
                finalState: .prepared(Self.candidate),
                ghosttyConsumed: true
            ) == .none
        )
    }

    @Test("prepared and overridePending open through the same action for the same candidate")
    func preparedAndOverridePendingAgreeOnPolicy() {
        // This is the regression this arbitrator exists to prevent: clicking
        // either wrapped row must open exactly once under the same policy,
        // whether or not Ghostty's own link detection fired for the other
        // row.
        let fromTopRowClick = TerminalCommandClickArbitrator.releaseAction(
            finalState: .prepared(Self.candidate),
            ghosttyConsumed: false
        )
        let fromBottomRowClickThatGhosttyPartiallyMatched = TerminalCommandClickArbitrator.releaseAction(
            finalState: .overridePending(Self.candidate),
            ghosttyConsumed: true
        )
        #expect(fromTopRowClick == fromBottomRowClickThatGhosttyPartiallyMatched)
    }

    // MARK: - review B4: production-shared click composition

    // review §B4 — `GhosttyNSView.resolveCommandClickWrappedCandidate`
    // is the EXACT "seed → shared resolve" step
    // `prepareCommandClickContext` calls (with `purpose: .click` fixed
    // inside it, not passed in) — not a hand-rewritten resolver call
    // that merely resembles production's. This pins that dropping
    // `gridColumns` (routing a stale/placeholder column count through)
    // or reverting the shared entry to the legacy overload would defeat
    // the fullness guard exactly the way B1's regression did.
    @Test("The shared click composition never falls back for a fullness-rejected, all-ASCII coincidental match")
    func sharedClickCompositionRejectsAFullnessRejectedCandidate() throws {
        let cwd = "/tmp"
        // `notes/report` (unlike a bare `short`) already contains `/`,
        // so the leading-piece-shape guard alone would happily pass this
        // — fullness is the ONLY guard standing between this and the
        // coincidental match, isolating exactly what a dropped/wrong
        // `gridColumns` would defeat.
        let clickedRow = "notes/report"
        let nextRow = ".md"
        let coincidental = "/tmp/notes/report.md"
        let resolver = TerminalPathResolver(fileExists: { $0 == coincidental })
        let rows = [clickedRow, nextRow]
        let seed = try #require(resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: cwd))

        // The real grid width (80) — `notes/report` is nowhere near the
        // strict right edge, so this must stay nil.
        #expect(
            GhosttyNSView.resolveCommandClickWrappedCandidate(
                resolver: resolver, seed: seed, rows: rows, clickedIndex: 0, columns: 80, cwd: cwd
            ) == nil
        )
        // `columns: 1` — the exact placeholder value
        // `clearExternalHoverCandidate`'s withdrawal request uses
        // elsewhere in this file (never real grid geometry). If the app
        // call site ever accidentally routed a stale/placeholder column
        // count into THIS composition instead of the real
        // `metrics.columns`, the fullness guard would be defeated (any
        // single non-whitespace character trivially "reaches" a
        // 1-column edge) and the coincidental match would wrongly open —
        // this is what this test would catch.
        #expect(
            GhosttyNSView.resolveCommandClickWrappedCandidate(
                resolver: resolver, seed: seed, rows: rows, clickedIndex: 0, columns: 1, cwd: cwd
            )?.path == coincidental
        )
    }

    // review §B4 closing requirement — connects this composition's
    // OUTPUT to the existing arbitrator tests above: a candidate this
    // function resolves, wrapped in `.prepared` exactly as
    // `prepareCommandClickContext` does, opens exactly once through the
    // SAME `releaseAction` this whole suite already exercises. Read
    // ordering (`prepareCommandClickContext` runs before
    // `ghostty_surface_mouse_button(RELEASE)`, per
    // `performCommandClickRelease`'s own doc) is a source-level property
    // of that unchanged method, not something this pure-value test can
    // execute directly.
    @Test("A candidate this composition resolves opens exactly once through the existing releaseAction")
    func sharedClickCompositionConnectsToReleaseActionOpenExactlyOnce() throws {
        let cwd = "/tmp"
        let previousRow = "/Users/dev/project/"
        let clickedRow = "notes/2026-report.md"
        let existingFile = previousRow + clickedRow
        let resolver = TerminalPathResolver(fileExists: { $0 == existingFile })
        let rows = [previousRow, clickedRow]
        let seed = try #require(resolver.wrappedPathSeed(in: clickedRow, column: 0, cwd: cwd))

        let candidate = try #require(GhosttyNSView.resolveCommandClickWrappedCandidate(
            resolver: resolver, seed: seed, rows: rows, clickedIndex: 1, columns: previousRow.count, cwd: cwd
        ))
        #expect(candidate.path == existingFile)
        #expect(
            TerminalCommandClickArbitrator.releaseAction(
                finalState: .prepared(candidate),
                ghosttyConsumed: false
            ) == .openWrappedCandidate(candidate)
        )
    }
}

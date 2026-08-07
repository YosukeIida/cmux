internal import Foundation
public import CmuxTerminalCore
public import GhosttyKit
#if DEBUG
internal import CMUXDebugLog
#endif

/// (B) ExternalHover — the actor that owns hover-candidate resolution,
/// caching, and every C read/set/clear call this mechanism makes.
///
/// Placed in `CmuxTerminal`, not `CmuxTerminalCore` (review Blocking 8):
/// it depends on `TerminalSurfaceRuntimeTeardownCoordinator` and
/// `RuntimeSurfaceLifetimeID`, both `CmuxTerminal`-only — `CmuxTerminal`
/// already depends on `CmuxTerminalCore`, so placing this service in Core
/// would be circular. `TerminalWrappedPathCellSpan`, the resolver, and the
/// mailbox/coordinator pure parts stay in Core; this actor is their sole
/// concrete consumer for (B).
///
/// One process-wide instance, injected the same way as
/// `TerminalSurfaceRuntimeTeardownCoordinator`. AppKit wiring (submitting
/// real requests from `GhosttyNSView`, and the concrete
/// `readPhysicalRows`/`callSetter`/`callClear` closures that actually call
/// `ghostty_surface_*`) is a later pass — this actor is complete and
/// independently testable with injected closures now.
public actor ExternalHoverWorkService {
    /// Reads the exact physical-row text for `[topRow, topRow+rowCount)`
    /// (viewport-relative, matching Ghostty's own contract), using the
    /// bounded C access `lease` borrows. `nil` on any failure.
    public typealias ReadPhysicalRows = @Sendable (
        _ lease: ExternalHoverSurfaceLease,
        _ topRow: UInt32,
        _ rowCount: UInt32
    ) -> String?

    /// Calls `ghostty_surface_set_external_link_hover` (or an injected
    /// double) using `lease`. `nil`/`.zero` on rejection. `hostEventID` is
    /// (C) diagnostics' correlation bridge (design v4 §2) — the exact
    /// `requestGeneration` value this candidate was resolved under, so a
    /// setter rejection or accepted-activation's later render entries can
    /// be attributed back to this specific request.
    public typealias CallSetter = @Sendable (
        _ lease: ExternalHoverSurfaceLease,
        _ topRow: UInt32,
        _ rowCount: UInt32,
        _ text: String,
        _ ranges: [ExternalHoverCellRangeValue],
        _ hostEventID: UInt64
    ) -> HoverActivationTokenValue?

    /// Calls `ghostty_surface_clear_external_link_hover` (or an injected
    /// double) using `lease`.
    public typealias CallClear = @Sendable (
        _ lease: ExternalHoverSurfaceLease,
        _ token: HoverActivationTokenValue
    ) -> Void

    /// (C) ExternalHover diagnostics — calls
    /// `ghostty_surface_drain_external_hover_diagnostics` (or an injected
    /// double) using `lease`, destructively draining up to `capacity`
    /// oldest live entries. Returns the entries copied plus the ring's
    /// raw monotonic cumulative dropped-count (NOT a delta — the actor
    /// computes its own delta per lifetime, design v4 §3.3).
    public typealias DrainDiagnostics = @Sendable (
        _ lease: ExternalHoverSurfaceLease,
        _ capacity: Int
    ) -> (entries: [ExternalHoverDiagEntryValue], droppedCountCumulative: UInt64)

    /// Bounded per-drain capacity — matches the Zig ring's own fixed
    /// capacity (64), so one drain call always empties the ring in a
    /// single round-trip under normal (non-pathological) hover rates.
    private static let diagnosticsDrainCapacity = 64

    private let teardownCoordinator: TerminalSurfaceRuntimeTeardownCoordinator
    private let resolver: TerminalPathResolver
    private let readPhysicalRows: ReadPhysicalRows
    private let callSetter: CallSetter
    private let callClear: CallClear
    private let drainDiagnostics: DrainDiagnostics

    /// (C) diagnostics — the ring's cumulative `dropped_count` last
    /// reported for this lifetime, so `droppedDelta` is only reported
    /// once per actual drop batch, never re-reported on a later drain
    /// that finds no NEW drops (design v4 §3.3).
    private var previousDroppedCountByLifetime: [RuntimeSurfaceLifetimeID: UInt64] = [:]

    private var cachesByLifetime: [RuntimeSurfaceLifetimeID: ExternalHoverCandidateCache] = [:]
    /// The highest `requestGeneration` seen for each lifetime, updated
    /// unconditionally at the START of every `process(_:)` call — this is
    /// an ADDITIONAL defense against an out-of-order actor-queue arrival
    /// (review Blocking 5), never the sole acceptance boundary; the
    /// mirror-based `isCurrent` check below is.
    private var latestRequestGenerationByLifetime: [RuntimeSurfaceLifetimeID: UInt64] = [:]
    /// Lifetimes `invalidateSurface` has tombstoned. A request for a
    /// closed lifetime can never rebuild a cache entry, even if it
    /// otherwise looks current by generation — review Blocking 5's fix
    /// for the contradiction in the original design doc ("dropCache" vs.
    /// "the next process rebuilds it").
    private var closedLifetimes: Set<RuntimeSurfaceLifetimeID> = []

    /// Test-only accessor — no production caller needs to read the cache
    /// from outside the actor's own pipeline.
    func debugCache(for lifetimeID: RuntimeSurfaceLifetimeID) -> ExternalHoverCandidateCache? {
        cachesByLifetime[lifetimeID]
    }

    /// (C) diagnostics test-only accessor — the ring's cumulative
    /// `dropped_count` last reported for `lifetimeID`, so a test can
    /// assert `droppedDelta` is computed against the PREVIOUS drain's
    /// cumulative value, not re-derived or re-reported from scratch.
    func debugPreviousDroppedCount(for lifetimeID: RuntimeSurfaceLifetimeID) -> UInt64? {
        previousDroppedCountByLifetime[lifetimeID]
    }

    public init(
        teardownCoordinator: TerminalSurfaceRuntimeTeardownCoordinator,
        resolver: TerminalPathResolver = TerminalPathResolver(),
        readPhysicalRows: @escaping ReadPhysicalRows,
        callSetter: @escaping CallSetter,
        callClear: @escaping CallClear,
        drainDiagnostics: @escaping DrainDiagnostics
    ) {
        self.teardownCoordinator = teardownCoordinator
        self.resolver = resolver
        self.readPhysicalRows = readPhysicalRows
        self.callSetter = callSetter
        self.callClear = callClear
        self.drainDiagnostics = drainDiagnostics
    }

    /// The ONLY entry point `GhosttyNSView`'s AppKit event path calls
    /// (wired in a later pass). `nonisolated` and fire-and-forget — the
    /// main-thread hot path never `await`s this actor (review Blocking 1:
    /// generalized past its literal "no `DispatchQueue.main.sync`" wording
    /// to "no synchronous wait on this actor from the main event path" at
    /// all).
    ///
    /// Returns the underlying `Task` so deterministic tests can
    /// `await task.value` instead of a real-time poll; production callers
    /// (Pass 2's AppKit wiring) discard it — `@discardableResult` keeps
    /// that a plain statement, not an error.
    @discardableResult
    public nonisolated func submit(_ request: ExternalHoverWorkRequest) -> Task<Void, Never> {
        Task { await self.process(request) }
    }

    /// (B) wiring review Blocking 5 — acceptance boundary. `mirror`'s
    /// CURRENT snapshot, not any value captured earlier, must match
    /// `request.lifetimeID`/`requestGeneration` and report both
    /// eligible and visible. A stale/superseded request fails this and
    /// the caller must do nothing observable — no setter, no clear, no
    /// cache write, and (for `withdrawCurrentCandidate`) no mailbox
    /// mutation, since a stale request must never clear a newer owner.
    /// (C) diagnostics — design v4 §6.1: ONE snapshot capture, then a
    /// single structured verdict derived from it, reused for BOTH the
    /// guard's accept/reject decision and the `stage=currentness` log
    /// line — never a second mirror read for "the reason" after the
    /// guard already decided. `checkpoint` names match the current
    /// code's own positions exactly (`processStart`/`afterResolve`/
    /// `beforeSetter`/`withdrawal`), per the design doc's explicit
    /// requirement not to invent new checkpoint names.
    enum CurrentnessVerdict: Equatable {
        case current
        case dropped(reason: String)

        var isCurrent: Bool { self == .current }
    }

    // `internal` (not `private`): test-only direct access via
    // `@testable import`, so currentness classification can be unit
    // tested against a real actor instance without duplicating this
    // logic in the test file (guard 1's "don't duplicate structured
    // judgment" applies to tests too, not just production call sites).
    func currentnessVerdict(_ request: ExternalHoverWorkRequest) -> CurrentnessVerdict {
        guard !closedLifetimes.contains(request.lifetimeID) else {
            return .dropped(reason: "closedLifetime")
        }
        let snapshot = request.mirror.captureHoverCallbackSnapshot()
        guard snapshot.lifetimeID == request.lifetimeID else {
            return .dropped(reason: "lifetimeMismatch")
        }
        guard snapshot.hoverEventID == request.requestGeneration else {
            return .dropped(reason: "eventMismatch")
        }
        guard snapshot.eligible else { return .dropped(reason: "ineligible") }
        guard snapshot.visible else { return .dropped(reason: "notVisible") }
        return .current
    }

    private func isCurrent(_ request: ExternalHoverWorkRequest, checkpoint: String) -> Bool {
        let verdict = currentnessVerdict(request)
#if DEBUG
        if ExternalHoverDiagnosticsGate.isEnabled {
            switch verdict {
            case .current:
                logDebugEvent(
                    "stage=currentness surfaceSerial=\(request.surfaceSerial) event=\(request.requestGeneration) " +
                    "checkpoint=\(checkpoint) outcome=current"
                )
            case .dropped(let reason):
                logDebugEvent(
                    "stage=currentness surfaceSerial=\(request.surfaceSerial) event=\(request.requestGeneration) " +
                    "checkpoint=\(checkpoint) outcome=dropped reason=\(reason)"
                )
            }
        }
#endif
        return verdict.isCurrent
    }

    private func process(_ request: ExternalHoverWorkRequest) async {
        latestRequestGenerationByLifetime[request.lifetimeID] = max(
            latestRequestGenerationByLifetime[request.lifetimeID] ?? 0,
            request.requestGeneration
        )
        // Checkpoint 1 (start).
        guard isCurrent(request, checkpoint: "processStart") else { return }

        if let cached = cachesByLifetime[request.lifetimeID],
           cached.cwd == request.cwd,
           cached.contains(cell: request.cell) {
            await applySetter(using: cached, request: request)
            return
        }

        guard let resolvedCache = await resolveFully(request) else {
            // resolver nil, read failure, or out-of-bounds — the shared
            // withdrawal path handles "no candidate" uniformly; a genuine
            // read/bounds failure that never got as far as attempting a
            // resolve also just withdraws (there is nothing stale to
            // leave behind either way).
            await withdrawCurrentCandidate(request: request, reason: "noCandidate")
            return
        }

        // Checkpoint 2 (after fs resolve).
        guard isCurrent(request, checkpoint: "afterResolve") else { return }
        await applySetter(using: resolvedCache, request: request)
    }

    /// Bounded 3-row read (clicked row + up to 1 adjacent each side,
    /// clamped to the viewport), resolved through the shared pure
    /// resolver (review Blocking 6's "reuse pure resolver/tokenizer only,
    /// never the click helper's whole-viewport read"). Returns a cache
    /// entry with `ranges` already materialized to absolute viewport
    /// coordinates, or `nil` on any failure (no candidate, no seed,
    /// unreadable text, or the read lease was refused).
    private func resolveFully(_ request: ExternalHoverWorkRequest) async -> ExternalHoverCandidateCache? {
#if DEBUG
        func logRead(outcome: String, reason: String? = nil, rowCount: UInt32 = 0, textBytes: Int = 0) {
            guard ExternalHoverDiagnosticsGate.isEnabled else { return }
            logDebugEvent(
                "stage=read surfaceSerial=\(request.surfaceSerial) event=\(request.requestGeneration) " +
                "expectedRows=\(rowCount) textBytes=\(textBytes) outcome=\(outcome)" +
                (reason.map { " reason=\($0)" } ?? "")
            )
        }
        func logResolve(outcome: String, reason: String? = nil, spanCount: Int = 0) {
            guard ExternalHoverDiagnosticsGate.isEnabled else { return }
            logDebugEvent(
                "stage=resolve surfaceSerial=\(request.surfaceSerial) event=\(request.requestGeneration) " +
                "spanCount=\(spanCount) outcome=\(outcome)" + (reason.map { " reason=\($0)" } ?? "")
            )
        }
#endif
        let clickedRow = request.cell.row
        let topRow = clickedRow > 0 ? clickedRow - 1 : clickedRow
        let rowCount = min(3, request.viewportRowCount - topRow)
        guard rowCount > 0 else {
#if DEBUG
            logRead(outcome: "rejected", reason: "noRowsInViewport")
#endif
            return nil
        }

        // Just-in-time read lease: acquired immediately before the C
        // call, released immediately after — never held across the fs
        // probe that follows (review Blocking 4).
        guard let readLease = await teardownCoordinator.acquireExternalHoverLease(
            lifetimeID: request.lifetimeID,
            surface: request.surface
        ) else {
#if DEBUG
            logRead(outcome: "rejected", reason: "leaseRefused", rowCount: rowCount)
#endif
            return nil
        }
        let text = readPhysicalRows(readLease, topRow, rowCount)
        await teardownCoordinator.releaseExternalHoverLease(readLease)
        guard let text else {
#if DEBUG
            logRead(outcome: "rejected", reason: "readFailed", rowCount: rowCount)
#endif
            return nil
        }

        guard let lines = text.splitPhysicalViewportRows(expectedRows: Int(rowCount)) else {
#if DEBUG
            logRead(outcome: "rejected", reason: "splitFailed", rowCount: rowCount, textBytes: text.utf8.count)
#endif
            return nil
        }
        let clickedIndex = Int(clickedRow - topRow)
        guard lines.indices.contains(clickedIndex) else {
#if DEBUG
            logRead(outcome: "rejected", reason: "clickedIndexOutOfBounds", rowCount: rowCount, textBytes: text.utf8.count)
#endif
            return nil
        }
        let clickedLine = lines[clickedIndex]
#if DEBUG
        logRead(outcome: "accepted", rowCount: rowCount, textBytes: text.utf8.count)
#endif

        guard let seed = resolver.wrappedPathSeed(in: clickedLine, column: request.cell.column, cwd: request.cwd) else {
#if DEBUG
            logResolve(outcome: "rejected", reason: "noSeed")
#endif
            return nil
        }
        let previousLine = clickedIndex > 0 ? lines[clickedIndex - 1] : nil
        let nextLine = clickedIndex + 1 < lines.count ? lines[clickedIndex + 1] : nil
        guard let resolved = resolver.resolveWrappedCandidate(
            seed: seed, previousRow: previousLine, nextRow: nextLine, cwd: request.cwd
        ) else {
#if DEBUG
            logResolve(outcome: "rejected", reason: "noCandidate")
#endif
            return nil
        }

        let ranges = resolved.cellSpans.compactMap { span -> ExternalHoverCellRangeValue? in
            let absoluteRow = Int(clickedRow) + span.rowOffsetFromClicked
            guard absoluteRow >= 0, absoluteRow <= UInt16.max,
                  span.startColumn >= 0, span.endColumn <= Int(UInt16.max) + 1 else { return nil }
            return ExternalHoverCellRangeValue(
                row: UInt16(absoluteRow),
                startColumn: UInt16(span.startColumn),
                endColumn: UInt16(span.endColumn)
            )
        }
        guard ranges.count == resolved.cellSpans.count else {
#if DEBUG
            logResolve(outcome: "rejected", reason: "rangeConversionFailed", spanCount: resolved.cellSpans.count)
#endif
            return nil
        }
#if DEBUG
        logResolve(outcome: "accepted", spanCount: ranges.count)
#endif

        return ExternalHoverCandidateCache(
            lifetimeID: request.lifetimeID,
            cwd: request.cwd,
            topRow: topRow,
            rowCount: rowCount,
            physicalRowsText: text,
            ranges: ranges,
            path: resolved.path,
            activationToken: nil
        )
    }

    /// Calls the setter — inside the SAME mailbox critical section
    /// `ExternalHoverOwnerCoordinator.callSetterAndRecordPending` already
    /// establishes (never a separate C call followed by a second pass
    /// that only hands the coordinator an already-minted token — that
    /// would defeat the B0-6 lock-ordering fix this coordinator exists
    /// for). The setter lease itself is acquired just before this call and
    /// released immediately after, bounding it to the synchronous C call
    /// only.
    private func applySetter(using cache: ExternalHoverCandidateCache, request: ExternalHoverWorkRequest) async {
        // Checkpoint 3 (immediately before the setter call/cache commit).
        guard isCurrent(request, checkpoint: "beforeSetter") else { return }

        guard let setterLease = await teardownCoordinator.acquireExternalHoverLease(
            lifetimeID: request.lifetimeID,
            surface: request.surface
        ) else {
            cachesByLifetime.removeValue(forKey: request.lifetimeID)
            return
        }
        let minted = request.coordinator.callSetterAndRecordPending(
            event: request.requestGeneration,
            path: cache.path
        ) {
            self.callSetter(
                setterLease, cache.topRow, cache.rowCount, cache.physicalRowsText, cache.ranges,
                request.requestGeneration
            )
        }
#if DEBUG
        if ExternalHoverDiagnosticsGate.isEnabled {
            logDebugEvent(
                "stage=setter surfaceSerial=\(request.surfaceSerial) event=\(request.requestGeneration) " +
                "rangeCount=\(cache.ranges.count) textBytes=\(cache.physicalRowsText.utf8.count) " +
                "scopeTopRow=\(cache.topRow) scopeRowCount=\(cache.rowCount) " +
                "outcome=\(minted != nil ? "accepted" : "rejected")"
            )
        }
#endif
        // (C) diagnostics — "setter 直後" trigger (design v4 §3.4):
        // drains synchronously while `setterLease` is still held, so a
        // rejected setter's ring entry (or a `renderQueueFailed` entry
        // right after an accepted one) reaches the host log without
        // depending on any later render frame.
        drainAndLog(setterLease, lifetimeID: request.lifetimeID, surfaceSerial: request.surfaceSerial)
        await teardownCoordinator.releaseExternalHoverLease(setterLease)

        guard let minted else {
            // Setter rejected (stale token, ineligible, out of scope,
            // etc.) — the mailbox's pending/owner state for this
            // candidate is untouched (callSetterAndRecordPending never
            // wrote anything), but this cache entry must not survive: the
            // next eligible request must fully re-resolve rather than
            // re-present a candidate the setter has already refused once.
            cachesByLifetime.removeValue(forKey: request.lifetimeID)
            return
        }
        var committed = cache
        committed.activationToken = minted
        cachesByLifetime[request.lifetimeID] = committed
    }

    /// (C) ExternalHover diagnostics — destructively drains up to
    /// `Self.diagnosticsDrainCapacity` entries via the injected
    /// `drainDiagnostics` closure and logs each one (DEBUG-only). No
    /// separate host-side gate check here: the real
    /// `ghostty_surface_drain_external_hover_diagnostics` call already
    /// respects Ghostty's OWN gate (returns 0 entries/0 dropped
    /// immediately, without touching the ring, when it's off — design v4
    /// §7 guard 4), so calling through unconditionally costs nothing of
    /// substance when diagnostics are disabled, and keeps this method
    /// testable with an injected fake regardless of the host gate's
    /// state (which a test process can't force on, since it's a
    /// memoized `static let` — see `ExternalHoverDiagnosticsGate`'s
    /// doc). Returns whether ANY entries were drained, so a
    /// render-triggered caller can decide whether to release its render
    /// demand.
    @discardableResult
    private func drainAndLog(
        _ lease: ExternalHoverSurfaceLease,
        lifetimeID: RuntimeSurfaceLifetimeID,
        surfaceSerial: UInt64
    ) -> Bool {
        let (entries, droppedCumulative) = drainDiagnostics(lease, Self.diagnosticsDrainCapacity)
#if DEBUG
        for entry in entries {
            logDebugEvent("link.externalHover.diag " + entry.describeLine(surfaceSerial: surfaceSerial))
        }
        let previousDropped = previousDroppedCountByLifetime[lifetimeID] ?? 0
        let droppedDelta = droppedCumulative &- previousDropped
        if droppedDelta > 0 {
            logDebugEvent(
                "stage=ghosttyDiag event=none aggregate=true droppedDelta=\(droppedDelta) surfaceSerial=\(surfaceSerial)"
            )
        }
#endif
        previousDroppedCountByLifetime[lifetimeID] = droppedCumulative
        return !entries.isEmpty
    }

    /// (C) ExternalHover diagnostics — the "render 後" trigger (design v4
    /// §3.4): called from the main-actor frame-delivery handler while an
    /// `externalHoverDiagnostics` render demand is retained. Acquires its
    /// OWN just-in-time lease (never one held across this `await`), same
    /// discipline as every other C access this actor makes. Returns
    /// whether any entries were recovered, so the caller can release its
    /// render demand once a terminal entry has actually been seen — a
    /// `false` return (surface already torn down, or nothing to drain
    /// yet) means the caller should keep the demand retained and try
    /// again on the next delivered frame.
    public func drainForRenderTrigger(
        lifetimeID: RuntimeSurfaceLifetimeID,
        surface: ExternalHoverRenderTriggerSurface,
        surfaceSerial: UInt64
    ) async -> Bool {
        guard let lease = await teardownCoordinator.acquireExternalHoverLease(
            lifetimeID: lifetimeID,
            surface: surface.surface
        ) else { return false }
        let drained = drainAndLog(lease, lifetimeID: lifetimeID, surfaceSerial: surfaceSerial)
        await teardownCoordinator.releaseExternalHoverLease(lease)
        return drained
    }

    /// (B) wiring review Blocking 7 — the ONE shared withdrawal path.
    /// Resolver nil, setter rejection, Cmd release, selection/remote/
    /// ineligible, cwd change, visibility loss, and surface
    /// replacement/teardown all route here.
    ///
    /// NEVER calls `receiveTransition` — that is Ghostty's real
    /// `external_link_hover` action-callback entry point exclusively
    /// (Pass 2's `GHOSTTY_ACTION_EXTERNAL_LINK_HOVER` handler); synthesizing
    /// an `inactive` call here would misrepresent to the ack reducer that
    /// Ghostty itself sent one. `public` because Pass 2's AppKit wiring
    /// (a different module) calls this directly for every non-resolver
    /// invalidation trigger (Cmd release, selection, remote, cwd/scroll/
    /// resize, visibility loss, teardown) — `reason` is diagnostic only.
    public func withdrawCurrentCandidate(request: ExternalHoverWorkRequest, reason: String) async {
        // A stale request must not clear a newer owner.
        guard isCurrent(request, checkpoint: "withdrawal") else { return }

        let removedToken = cachesByLifetime.removeValue(forKey: request.lifetimeID)?.activationToken
        let removedOwner = request.coordinator.withdrawUnconditionally()
        let tokenToClear = removedToken ?? removedOwner?.token
        guard let tokenToClear else { return }

        guard let lease = await teardownCoordinator.acquireExternalHoverLease(
            lifetimeID: request.lifetimeID,
            surface: request.surface
        ) else { return }
        callClear(lease, tokenToClear)
        // (C) diagnostics — design v4 §8 drain-liveness requirement 3:
        // "Cmd release後、追加のmouseMovedなしにinput invalidation/最終entry
        // が回収される". `withdrawCurrentCandidate` is exactly what a Cmd
        // release calls (via `clearExternalHoverCandidate`) — piggybacks
        // on the lease this clear call already acquired rather than
        // introducing a fourth trigger.
        drainAndLog(lease, lifetimeID: request.lifetimeID, surfaceSerial: request.surfaceSerial)
        await teardownCoordinator.releaseExternalHoverLease(lease)
    }

    /// A REAL `inactive` ack arrived (via the action-callback handler
    /// calling `receiveTransition`, wired in a later pass) for `token`.
    /// Non-blocking, cache-only: invalidates this lifetime's cache ONLY IF
    /// `token` still matches its `activationToken` — a core-side
    /// destructive invalidation the host didn't initiate must not be
    /// masked by a same-range cache hit reusing a token the render loop
    /// has already discarded (review Blocking 7's closing requirement).
    /// Never touches the mailbox — `receiveTransition` already did.
    /// Returns the underlying `Task` for deterministic tests; production
    /// callers discard it.
    @discardableResult
    public nonisolated func noteExternalInactive(
        lifetimeID: RuntimeSurfaceLifetimeID,
        token: HoverActivationTokenValue
    ) -> Task<Void, Never> {
        Task { await self.invalidateCacheIfTokenMatches(lifetimeID: lifetimeID, token: token) }
    }

    private func invalidateCacheIfTokenMatches(
        lifetimeID: RuntimeSurfaceLifetimeID,
        token: HoverActivationTokenValue
    ) {
        guard cachesByLifetime[lifetimeID]?.activationToken == token else { return }
        cachesByLifetime.removeValue(forKey: lifetimeID)
    }

    /// Surface replacement/teardown: closes `lifetimeID` (a monotonic
    /// tombstone, never reopened — a NEW lifetime for the same surfaceID
    /// gets its own fresh entry, never this one) and drops its cache and
    /// generation tracking. A request for this lifetime already in the
    /// actor's queue becomes a no-op via `isCurrent`'s
    /// `closedLifetimes` check, even if it would otherwise still look
    /// current by generation.
    @discardableResult
    public nonisolated func invalidateSurface(_ lifetimeID: RuntimeSurfaceLifetimeID) -> Task<Void, Never> {
        Task { await self.closeLifetime(lifetimeID) }
    }

    private func closeLifetime(_ lifetimeID: RuntimeSurfaceLifetimeID) {
        closedLifetimes.insert(lifetimeID)
        cachesByLifetime.removeValue(forKey: lifetimeID)
        latestRequestGenerationByLifetime.removeValue(forKey: lifetimeID)
    }
}

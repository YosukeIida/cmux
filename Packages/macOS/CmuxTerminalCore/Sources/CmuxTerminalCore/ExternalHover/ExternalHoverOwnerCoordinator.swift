import Foundation

/// (B) ExternalHover — the lock-protected coordinator around one surface's
/// `ExternalHoverMailbox`, and the only place the mailbox lock is taken.
///
/// Lock-section discipline (review checklist): the mailbox lock section
/// below never does main-thread dispatch, filesystem probes, or any other
/// Ghostty API call — the ONE exception is `setPendingThenCallSetter`,
/// which intentionally holds the lock continuously through the caller's
/// `setterCall` closure (the Ghostty setter call itself) precisely so that
/// Ghostty's own synchronous callback path can never observe `pending`
/// before it is published here (the B0-6 lock-ordering fix: mailbox ->
/// Ghostty setter, held continuously, unlocked only after). Every other
/// method here only mutates the mailbox value and computes what to
/// schedule; the actual `scheduler` call (main-thread dispatch) and
/// `project` call (the view mutation) always happen AFTER the lock is
/// released.
///
/// This class is plain value-holding state behind a lock, never an
/// `ObservableObject` and never referenced from a SwiftUI `body` — it is
/// meant to be held by a surface-scoped, non-observable owner (the
/// AppKit-side terminal surface), matching `Surface.zig`'s renderer-mutex
/// discipline on the Ghostty side.
public final class ExternalHoverOwnerCoordinator: @unchecked Sendable {
    public typealias MainTask = () -> Void
    public typealias Scheduler = (@escaping MainTask) -> Void
    public typealias Project = (ExternalHoverMailbox.Entry?) -> Void

    private let lock = NSLock()
    private var mailbox = ExternalHoverMailbox()

    private let scheduler: Scheduler
    private let project: Project

    /// - Parameters:
    ///   - scheduler: Enqueues a main-thread task. Production callers pass
    ///     `{ DispatchQueue.main.async(execute: $0) }`; tests pass a
    ///     deterministic seam (e.g. appending to an array of pending tasks
    ///     the test drains in whatever order it wants to exercise), never a
    ///     real-time `sleep`.
    ///   - project: Applies an accepted-owner snapshot (or `nil`) to the
    ///     view. Always called from a task the `scheduler` ran, never
    ///     synchronously from any of this type's own methods.
    public init(scheduler: @escaping Scheduler, project: @escaping Project) {
        self.scheduler = scheduler
        self.project = project
    }

    /// Read-only snapshot for tests and diagnostics; takes the lock briefly.
    public var currentMailbox: ExternalHoverMailbox {
        lock.lock()
        defer { lock.unlock() }
        return mailbox
    }

    /// Records `entry` as pending, then calls `setterCall` (the Ghostty
    /// setter) while STILL holding the mailbox lock — see the type doc.
    /// Never mutates `acceptedOwner`/`ownerRevision` itself; a pending-only
    /// write never schedules a projection (there is nothing new to project
    /// until an ack arrives via `acceptActive`/`inactive`).
    ///
    /// `setterCall` must never call back into any other method on this
    /// coordinator (or otherwise try to take this same lock) — `NSLock` is
    /// not reentrant, and the real Ghostty setter call this wraps returns
    /// without synchronously calling back into cmux, so a real caller never
    /// needs to.
    @discardableResult
    public func setPendingThenCallSetter<T>(
        _ entry: ExternalHoverMailbox.Entry,
        setterCall: () -> T
    ) -> T {
        lock.lock()
        defer { lock.unlock() }
        mailbox.setPending(entry)
        return setterCall()
    }

    /// Clears the pending candidate without touching the accepted owner or
    /// scheduling a projection (nothing accepted changed).
    public func clearPending() {
        lock.lock()
        defer { lock.unlock() }
        mailbox.clearPending()
    }

    /// Ghostty's activation ack arrived with `active == true`: this is
    /// synchronous acceptance into host logical ownership, not merely
    /// "enqueued". Always an owner mutation (advances `ownerRevision`),
    /// even if `entry` is identical to the current owner — the ack
    /// semantics table's `T1->T2` row treats every acceptance as
    /// unconditional. Schedules one projection of the new owner.
    public func acceptActive(_ entry: ExternalHoverMailbox.Entry) {
        let revision: UInt64 = {
            lock.lock()
            defer { lock.unlock() }
            mailbox.acceptActive(entry)
            return mailbox.ownerRevision
        }()
        enqueueProjection(atRevision: revision)
    }

    /// Ghostty's ack arrived with `active == false` (or an error/timeout)
    /// for `token`. Idempotent per final-spec: if `token` is not the
    /// current owner (already replaced by a newer accept, or already
    /// cleared), the postcondition already holds and this returns `true`
    /// without touching whatever newer owner is installed and without
    /// scheduling a projection (nothing observable changed) — this is what
    /// lets a stale core-side inactive retry terminate instead of racing a
    /// newer accept. Only clears and schedules a projection when `token`
    /// really was the current owner.
    @discardableResult
    public func inactive(token: HoverActivationTokenValue) -> Bool {
        var didClear = false
        let revision: UInt64 = {
            lock.lock()
            defer { lock.unlock() }
            let wasOwner = mailbox.acceptedOwner?.token == token
            _ = mailbox.inactive(token: token)
            didClear = wasOwner
            return mailbox.ownerRevision
        }()
        if didClear {
            enqueueProjection(atRevision: revision)
        }
        return true
    }

    /// Host-initiated unconditional withdrawal (cwd change, nil hover
    /// candidate, modifier released, surface visibility lost). Schedules a
    /// projection of `nil` only if there actually was an owner to clear.
    public func clearOwnerUnconditionally() {
        var hadOwner = false
        let revision: UInt64 = {
            lock.lock()
            defer { lock.unlock() }
            hadOwner = mailbox.clearOwnerUnconditionally() != nil
            return mailbox.ownerRevision
        }()
        if hadOwner {
            enqueueProjection(atRevision: revision)
        }
    }

    /// Surface teardown: tombstones the mailbox (advances `ownerRevision`
    /// unconditionally) so every already-queued projection task, and this
    /// one, resolve as no-ops once run — see `runProjectionIfCurrent`.
    public func teardown() {
        let revision: UInt64 = {
            lock.lock()
            defer { lock.unlock() }
            mailbox.teardown()
            return mailbox.ownerRevision
        }()
        enqueueProjection(atRevision: revision)
    }

    private func enqueueProjection(atRevision revision: UInt64) {
        scheduler { [weak self] in
            self?.runProjectionIfCurrent(revision)
        }
    }

    /// Runs on the main thread (per `scheduler`). Re-checks the mailbox's
    /// *current* `ownerRevision` against the revision captured at mutation
    /// time before applying anything — never re-reads `pending`, never
    /// calls any Ghostty API. A mismatch means a newer owner mutation (or a
    /// teardown) has already superseded this task, so it silently does
    /// nothing: a stale event's task can never resurrect display after a
    /// newer event.
    private func runProjectionIfCurrent(_ revision: UInt64) {
        let outcome: ExternalHoverMailbox.Entry?? = {
            lock.lock()
            defer { lock.unlock() }
            guard mailbox.ownerRevision == revision else { return nil }
            return .some(mailbox.acceptedOwner)
        }()
        guard let owner = outcome else { return }
        project(owner)
    }
}

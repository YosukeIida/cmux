import Testing
@testable import CmuxTerminalCore

/// A deterministic task queue standing in for `DispatchQueue.main.async`:
/// tasks are appended in enqueue order and only run when the test explicitly
/// drains them (in whatever order the test chooses), never via real-time
/// `sleep`. This is the scheduler seam the 6 required (B) ExternalHover
/// coordinator tests use — see final-spec-B-external-hover.md's test
/// requirements (items 1-3 must use a seam like this, never `sleep`).
final class DeterministicMainQueue: @unchecked Sendable {
    private(set) var tasks: [() -> Void] = []

    func schedule(_ task: @escaping () -> Void) {
        tasks.append(task)
    }

    /// Runs and removes exactly the next queued task.
    func runNext() {
        guard !tasks.isEmpty else { return }
        tasks.removeFirst()()
    }

    /// Runs every currently-queued task in FIFO order. Any task enqueued by
    /// a task that runs here is NOT included in this drain (call again to
    /// pick those up), matching one real turn of a run loop.
    func drainOneRound() {
        let batch = tasks
        tasks.removeAll()
        for task in batch { task() }
    }

    var count: Int { tasks.count }

    /// Removes and returns every currently-queued task without running any
    /// of them, so the test can run them itself in an arbitrary order.
    func takeAll() -> [() -> Void] {
        let batch = tasks
        tasks.removeAll()
        return batch
    }
}

@Suite("ExternalHoverOwnerCoordinator")
struct ExternalHoverOwnerCoordinatorTests {
    private static func token(_ seed: UInt64) -> HoverActivationTokenValue {
        HoverActivationTokenValue(bits: (seed, seed &+ 1, seed &+ 2, seed &+ 3))
    }

    private static func entry(_ seed: UInt64, event: UInt64 = 1, path: String = "/tmp/a") -> ExternalHoverMailbox.Entry {
        .init(event: event, token: token(seed), path: path)
    }

    private final class ProjectionRecorder: @unchecked Sendable {
        private(set) var applied: [ExternalHoverMailbox.Entry?] = []
        func record(_ entry: ExternalHoverMailbox.Entry?) {
            applied.append(entry)
        }
    }

    private func makeCoordinator(
        queue: DeterministicMainQueue,
        recorder: ProjectionRecorder
    ) -> ExternalHoverOwnerCoordinator {
        ExternalHoverOwnerCoordinator(
            scheduler: { queue.schedule($0) },
            project: { recorder.record($0) }
        )
    }

    // MARK: 1. setter->queueRender ordering: running the render callback
    // immediately after setPendingThenCallSetter must not observe acceptance
    // before the mailbox unlocks; only a later, separate acceptActive call
    // (mirroring Ghostty's ack arriving after the setter returns) makes a
    // matching `active` become true.

    @Test("The setter call never itself produces acceptance; only a later, separate acceptActive does")
    func setterCallNeverProducesAcceptanceItself() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        var setterRan = false
        coordinator.setPendingThenCallSetter(Self.entry(1)) {
            // The real Ghostty setter call is fire-and-forget from this
            // closure's point of view: it takes ITS OWN renderer mutex
            // internally and returns, without synchronously calling back
            // into the mailbox — so this closure must never itself take
            // the mailbox lock (that would self-deadlock, since
            // `setPendingThenCallSetter` already holds it here). It only
            // observes that it ran.
            setterRan = true
        }

        #expect(setterRan)
        // Immediately after the setter call returns, nothing has been
        // accepted yet — `setPendingThenCallSetter` only ever publishes
        // `pending`, never `acceptedOwner`. Acceptance is exclusively
        // `acceptActive`'s job, called separately once Ghostty's ack
        // actually arrives (mirroring the render loop delivering the
        // transition after the setter returns, not from inside it).
        #expect(coordinator.currentMailbox.acceptedOwner == nil)
        #expect(coordinator.currentMailbox.pending == Self.entry(1))
        #expect(queue.count == 0)

        // Only now does the "ack" arrive (as a separate call, after the
        // setter returned) and acceptance becomes visible.
        coordinator.acceptActive(Self.entry(1))
        #expect(coordinator.currentMailbox.acceptedOwner == Self.entry(1))
    }

    // MARK: 2. A pending-only mutation never invalidates an accepted
    // owner's queued projection task; only a NEW owner mutation does.

    @Test("A pending-only change leaves an accepted owner's queued projection valid")
    func pendingOnlyChangeLeavesOwnerProjectionValid() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1))
        #expect(queue.count == 1)

        coordinator.setPendingThenCallSetter(Self.entry(2), setterCall: {})

        queue.drainOneRound()
        #expect(recorder.applied == [Self.entry(1)])
    }

    @Test("A new event clearing the accepted owner makes the older queued projection a no-op")
    func newOwnerMutationInvalidatesOlderQueuedProjection() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1))
        // Do NOT drain yet: a second, real owner mutation (a new event
        // clearing this owner) arrives before the first projection runs.
        coordinator.inactive(token: Self.token(1))

        queue.drainOneRound()

        // Both queued tasks run; the first (stale) one must be a no-op
        // because its captured revision no longer matches, and only the
        // second (current) projection actually applies.
        #expect(recorder.applied == [nil])
    }

    // MARK: 3. Owner-projection tasks converge to `none` regardless of run
    // order.

    @Test(
        "T->U->none owner-projection tasks converge to none regardless of run order",
        arguments: [[0, 1, 2], [2, 1, 0], [1, 0, 2], [0, 2, 1]]
    )
    func projectionTasksConvergeRegardlessOfOrder(runOrder: [Int]) {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1)) // T
        coordinator.acceptActive(Self.entry(2)) // U
        coordinator.inactive(token: Self.token(2)) // -> none

        #expect(queue.count == 3)
        let tasks = queue.takeAll()
        for index in runOrder {
            tasks[index]()
        }

        // Every task independently re-checks the *current* revision, so no
        // matter which order they run in, only the projection matching the
        // final revision (none) ever actually applies to `recorder`.
        #expect(coordinator.currentMailbox.acceptedOwner == nil)
        #expect(recorder.applied.last == .some(nil))
        #expect(recorder.applied.allSatisfy { $0 == nil })
    }

    // MARK: 4. A delayed inactive(T) after the owner has moved to nil/U
    // must not clear U and must return true.

    @Test("A delayed inactive(T) after owner moved to nil does not resurrect T and returns true")
    func delayedInactiveAfterOwnerClearedDoesNotResurrect() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1))
        coordinator.inactive(token: Self.token(1))
        #expect(coordinator.currentMailbox.acceptedOwner == nil)

        let result = coordinator.inactive(token: Self.token(1))
        #expect(result == true)
        #expect(coordinator.currentMailbox.acceptedOwner == nil)
    }

    @Test("A delayed inactive(T) after owner moved to U does not clear U and returns true")
    func delayedInactiveAfterOwnerMovedToUDoesNotClearU() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1)) // T
        coordinator.acceptActive(Self.entry(2)) // U

        let result = coordinator.inactive(token: Self.token(1)) // stale inactive(T)
        #expect(result == true)
        #expect(coordinator.currentMailbox.acceptedOwner == Self.entry(2))
    }

    // MARK: 5. Accepted T's path still projects correctly after a later
    // pending-U replacement.

    @Test("Accepted owner's path still projects correctly after a later pending replacement")
    func acceptedOwnerPathProjectsAfterLaterPendingReplacement() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1, path: "/tmp/first"))
        coordinator.setPendingThenCallSetter(Self.entry(2, path: "/tmp/second"), setterCall: {})

        queue.drainOneRound()
        #expect(recorder.applied == [Self.entry(1, path: "/tmp/first")])
    }

    // MARK: 6. A queued task after surface teardown is a no-op.

    @Test("A projection task queued before teardown is a no-op once it runs")
    func projectionQueuedBeforeTeardownIsNoOp() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1))
        // teardown immediately after, before the first task drains.
        coordinator.teardown()

        queue.drainOneRound()
        #expect(recorder.applied == [nil])
        #expect(coordinator.currentMailbox.acceptedOwner == nil)
        #expect(coordinator.currentMailbox.pending == nil)
    }

    @Test("A projection task queued and run, THEN teardown, still tombstones correctly")
    func teardownAfterProjectionAlreadyRan() {
        let queue = DeterministicMainQueue()
        let recorder = ProjectionRecorder()
        let coordinator = makeCoordinator(queue: queue, recorder: recorder)

        coordinator.acceptActive(Self.entry(1))
        queue.drainOneRound()
        #expect(recorder.applied == [Self.entry(1)])

        coordinator.teardown()
        queue.drainOneRound()
        #expect(recorder.applied == [Self.entry(1), nil])
    }
}

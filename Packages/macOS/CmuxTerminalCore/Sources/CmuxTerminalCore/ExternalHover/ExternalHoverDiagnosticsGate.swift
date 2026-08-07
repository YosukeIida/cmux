import Foundation

/// (C) ExternalHover diagnostics — the host-side half of design
/// v4 §6.2's "gate is evaluated exactly once" contract. Ghostty (Zig)
/// reads the SAME env var independently, memoized on its own side
/// (`externalHoverDiagnosticsEnabled()` in `renderer/link.zig`) — the two
/// sides never share state, so both must agree only by construction (the
/// same env var, the same `"1"` value), not by any cross-process
/// coordination.
///
/// `isEnabled` is a plain immutable `static let`, not
/// `ProcessInfo.processInfo.environment` re-read on every mouse-moved —
/// this is what "a fixed, cheap branch" (not "zero cost") means per the
/// design doc: one read at process start, then a plain `Bool` compare
/// forever after.
public enum ExternalHoverDiagnosticsGate {
    public static let isEnabled: Bool = {
        ProcessInfo.processInfo.environment["CMUX_EXTERNAL_HOVER_DIAGNOSTICS"] == "1"
    }()
}

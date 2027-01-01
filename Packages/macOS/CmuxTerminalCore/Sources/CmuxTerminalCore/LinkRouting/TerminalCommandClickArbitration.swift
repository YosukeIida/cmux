/// Selects the single owner of a terminal Cmd-click.
public enum TerminalCommandClickOwner: Sendable, Equatable {
    /// cmux resolved a local path and owns both decoration and opening.
    case cmuxLocalPath
    /// Ghostty owns normal URL/link handling.
    case ghostty
}

/// Prevents one physical click from being opened once by Ghostty and again by
/// cmux's local-path fallback.
public struct TerminalCommandClickArbitration: Sendable {
    public init() {}

    public func owner(
        commandHeld: Bool,
        localPathResolutionSuppressed: Bool,
        hasResolvedLocalPath: Bool
    ) -> TerminalCommandClickOwner {
        guard commandHeld,
              !localPathResolutionSuppressed,
              hasResolvedLocalPath else {
            return .ghostty
        }
        return .cmuxLocalPath
    }
}

/// Keeps the visible hover target aligned with the owner selected above.
/// A cmux-resolved local path must take precedence over Ghostty's partial
/// physical-row link, such as `b.com/...`, while a normal URL remains native.
public struct TerminalLinkHoverDisplayPolicy: Sendable {
    public init() {}

    public func displayedValue(
        nativeLink: String?,
        resolvedLocalPath: String?
    ) -> String? {
        if let resolvedLocalPath = nonempty(resolvedLocalPath) {
            return resolvedLocalPath
        }
        return nonempty(nativeLink)
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

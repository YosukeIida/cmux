/// The action performed for a resolved local path in the terminal.
public enum TerminalPathClickAction: Sendable, Equatable {
    /// Open the path in cmux's built-in viewer.
    case openInCmux
    /// Open the path outside cmux using its type-appropriate application.
    case openExternally
    /// Reveal the path in Finder.
    case revealInFinder
}

/// Resolves an exact modifier chord into a terminal path-click action.
public struct TerminalPathClickActionResolver: Sendable {
    public init() {}

    /// Returns the action for a modifier chord, or `nil` when the chord is
    /// unsupported or ambiguous.
    ///
    /// - Parameters:
    ///   - commandHeld: Whether Command is held.
    ///   - shiftHeld: Whether Shift is held.
    ///   - optionHeld: Whether Option is held.
    ///   - controlHeld: Whether Control is held.
    /// - Returns: The exact path action represented by the chord.
    public func action(
        commandHeld: Bool,
        shiftHeld: Bool,
        optionHeld: Bool,
        controlHeld: Bool
    ) -> TerminalPathClickAction? {
        guard commandHeld, !controlHeld else { return nil }

        switch (shiftHeld, optionHeld) {
        case (false, false):
            return .openInCmux
        case (true, false):
            return .openExternally
        case (false, true):
            return .revealInFinder
        case (true, true):
            return nil
        }
    }
}

/// The application class used when opening a terminal path outside cmux.
public enum TerminalExternalFileOpenDestination: Sendable, Equatable {
    /// Use the macOS file association, such as the default browser for HTML.
    case systemDefault
    /// Use cmux's configured `app.preferredEditor` command.
    case preferredEditor
}

/// Chooses the external application class from a resolved path's extension.
public struct TerminalExternalFileOpenPolicy: Sendable {
    public init() {}

    /// Returns the external destination for a path extension.
    ///
    /// - Parameter pathExtension: The extension without a leading period.
    /// - Returns: The system default for HTML, otherwise the preferred editor.
    public func destination(pathExtension: String) -> TerminalExternalFileOpenDestination {
        switch pathExtension.lowercased() {
        case "html", "htm":
            return .systemDefault
        default:
            return .preferredEditor
        }
    }
}

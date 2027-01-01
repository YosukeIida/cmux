public import Foundation

/// Decides whether a terminal open-URL target may be handled by cmux's file UI.
public struct TerminalOpenURLFileRoutingPolicy: Sendable {
    /// Creates the file-routing policy.
    public init() {}

    /// Returns whether cmux may attempt to open the target in its file preview UI.
    ///
    /// The caller still owns settings, file existence, workspace locality, and
    /// split creation checks. This policy only answers whether the raw terminal
    /// open-URL payload represents a local file shape that cmux is allowed to
    /// intercept before the normal URL routing decision.
    ///
    /// - Parameters:
    ///   - rawOpenURLValue: The raw open-URL payload from the terminal runtime.
    ///   - target: The parsed terminal link target.
    public func shouldAttemptCmuxFileRouting(
        rawOpenURLValue: String,
        target: TerminalOpenURLTarget
    ) -> Bool {
        guard !hasExplicitURLScheme(rawOpenURLValue) else { return false }
        guard target.url.isFileURL else { return false }
        return isLocalFileURL(target.url)
    }

    /// Returns whether scheme-less terminal text has the shape of a local
    /// path rather than a web host.
    ///
    /// Ghostty reports configured path-regex matches through its open-URL
    /// callback. If a relative file was renamed after it was printed, treating
    /// `research/docs/report.md` as a bare host would incorrectly navigate to
    /// `https://research`. Domain-like first components and `localhost` remain
    /// eligible for normal browser routing.
    public func isLikelyLocalPathReference(_ rawValue: String) -> Bool {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard URL(string: trimmed)?.scheme == nil else { return false }

        if NSString(string: trimmed).isAbsolutePath ||
            trimmed.hasPrefix("./") ||
            trimmed.hasPrefix("../") ||
            trimmed.hasPrefix("~/") {
            return true
        }

        guard let slash = trimmed.firstIndex(of: "/") else { return false }
        let firstComponent = String(trimmed[..<slash]).lowercased()
        guard !firstComponent.isEmpty else { return false }
        guard firstComponent != "localhost" else { return false }
        guard !firstComponent.contains(".") else { return false }
        guard !firstComponent.contains(":") else { return false }
        guard !firstComponent.contains("@") else { return false }
        return true
    }

    private func hasExplicitURLScheme(_ rawValue: String) -> Bool {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = URL(string: trimmed)?.scheme else { return false }
        return !scheme.isEmpty
    }

    private func isLocalFileURL(_ url: URL) -> Bool {
        url.host?.isEmpty ?? true
    }
}

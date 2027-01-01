import CmuxTerminalCore
import Testing

@Suite struct TerminalCommandClickArbitrationTests {
    @Test(
        arguments: [
            (true, false, true, TerminalCommandClickOwner.cmuxLocalPath),
            (true, false, false, TerminalCommandClickOwner.ghostty),
            (true, true, true, TerminalCommandClickOwner.ghostty),
            (false, false, true, TerminalCommandClickOwner.ghostty),
        ]
    )
    func exactlyOneOwnerIsSelected(
        commandHeld: Bool,
        suppressed: Bool,
        hasResolvedLocalPath: Bool,
        expected: TerminalCommandClickOwner
    ) {
        #expect(
            TerminalCommandClickArbitration().owner(
                commandHeld: commandHeld,
                localPathResolutionSuppressed: suppressed,
                hasResolvedLocalPath: hasResolvedLocalPath
            ) == expected
        )
    }
}

@Suite struct TerminalLinkHoverDisplayPolicyTests {
    @Test func resolvedLocalPathOverridesGhosttyPhysicalRowFragment() {
        let displayed = TerminalLinkHoverDisplayPolicy().displayedValue(
            nativeLink: "b.com/TMLlaboratory/s-code/research",
            resolvedLocalPath: "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code/research/docs/note.md"
        )

        #expect(displayed == "/Users/yosuke/workspace/github.com/TMLlaboratory/s-code/research/docs/note.md")
    }

    @Test func nativeLinkRemainsVisibleWithoutLocalResolution() {
        let displayed = TerminalLinkHoverDisplayPolicy().displayedValue(
            nativeLink: "https://example.com/docs",
            resolvedLocalPath: nil
        )

        #expect(displayed == "https://example.com/docs")
    }
}

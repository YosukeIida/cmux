import CmuxTerminalCore
import Testing

@Suite struct TerminalPathClickActionResolverTests {
    @Test(
        arguments: [
            (true, false, false, false, TerminalPathClickAction?.some(.openInCmux)),
            (true, true, false, false, TerminalPathClickAction?.some(.openExternally)),
            (true, false, true, false, TerminalPathClickAction?.some(.revealInFinder)),
            (false, false, false, false, nil),
            (true, true, true, false, nil),
            (true, false, false, true, nil),
            (true, true, false, true, nil),
        ]
    )
    func exactModifierChordSelectsAction(
        commandHeld: Bool,
        shiftHeld: Bool,
        optionHeld: Bool,
        controlHeld: Bool,
        expected: TerminalPathClickAction?
    ) {
        #expect(
            TerminalPathClickActionResolver().action(
                commandHeld: commandHeld,
                shiftHeld: shiftHeld,
                optionHeld: optionHeld,
                controlHeld: controlHeld
            ) == expected
        )
    }
}

@Suite struct TerminalExternalFileOpenPolicyTests {
    @Test(arguments: ["html", "HTML", "htm", "HtM"])
    func htmlUsesSystemDefault(pathExtension: String) {
        #expect(
            TerminalExternalFileOpenPolicy().destination(pathExtension: pathExtension)
                == .systemDefault
        )
    }

    @Test(arguments: ["md", "markdown", "swift", "txt", ""])
    func nonHTMLUsesPreferredEditor(pathExtension: String) {
        #expect(
            TerminalExternalFileOpenPolicy().destination(pathExtension: pathExtension)
                == .preferredEditor
        )
    }
}

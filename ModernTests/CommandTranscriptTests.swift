//
//  CommandTranscriptTests.swift
//  iTerm2
//
//  Advanced Copy (Edit > Copy Special). Synthetic OSC 133 streams go through
//  the real parser into a VT100Screen, a selection is made over the result,
//  and the transcript is extracted with the same code the menu items use.
//

import XCTest
@testable import iTerm2SharedARC

final class CommandTranscriptTests: XCTestCase {
    private let width = 60
    private let leftPrompt = "user@host ~> "
    private let rightPrompt = "10:12:24"

    // MARK: - Shell integration

    func test_rightPromptsAreRemovedAndPromptsReplaced() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        feed(harness, command("echo two", output: ["two"]))
        feed(harness, idlePrompt())

        XCTAssertEqual(copyAll(harness), "$ echo one\none\n$ echo two\ntwo")
    }

    func test_preambleBeforeFirstPromptIsKeptAsOutput() {
        let harness = makeHarness(preamble: "Last login: today")
        feed(harness, command("ls", output: ["a", "b"]))

        XCTAssertEqual(copyAll(harness), "Last login: today\n$ ls\na\nb")
    }

    func test_promptTallerThanFourRowsIsRemoved() {
        let harness = makeHarness()
        var bytes = osc133("A")
        bytes += Array("line 1\r\nline 2\r\nline 3\r\nline 4\r\nline 5 > ".utf8)
        bytes += osc133("B")
        bytes += Array("ls\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("file\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness), "$ ls\nfile")
    }

    func test_reedlineNestedRightPromptIsRemoved() {
        let harness = makeHarness()
        var bytes = osc133("A;k=i")
        bytes += Array(leftPrompt.utf8)
        bytes += Array("\u{1B}7".utf8)
        bytes += moveToColumn(width - rightPrompt.count)
        bytes += osc133("P;k=r")
        bytes += Array(rightPrompt.utf8)
        bytes += Array("\u{1B}8".utf8)
        bytes += osc133("B")
        bytes += Array("echo hi\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("hi\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness), "$ echo hi\nhi")
    }

    func test_continuationPromptsAreRemovedFromMultiLineCommand() {
        let harness = makeHarness()
        var bytes = osc133("A")
        bytes += Array("$ ".utf8)
        bytes += osc133("B")
        bytes += Array("for i in 1 2\r\n".utf8)
        bytes += osc133("A;k=s")
        bytes += Array("> ".utf8)
        bytes += osc133("B")
        bytes += Array("do echo $i; done\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("1\r\n2\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness), "$ for i in 1 2\ndo echo $i; done\n1\n2")
    }

    func test_multiLineComposerCommandIsWholeCommand() {
        // The Auto Composer records where a command will be before the shell
        // draws it, assuming one line. C says where it really ended.
        let harness = makeHarness()
        feed(harness, osc133("A") + Array("$ ".utf8) + osc133("B"))
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.composerWillSendCommand("for i in 1 2\ndo echo $i; done",
                                                 startingAt: VT100GridAbsCoordMake(2, 0))
        })
        var bytes = Array("for i in 1 2\r\n".utf8)
        bytes += osc133("A;k=s")
        bytes += Array("> ".utf8)
        bytes += osc133("B")
        bytes += Array("do echo $i; done\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("1\r\n2\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness), "$ for i in 1 2\ndo echo $i; done\n1\n2")
        XCTAssertEqual(copyAll(harness, options: .commandsOnly), "for i in 1 2\ndo echo $i; done")
    }

    func test_multiLineComposerCommandSurvivesResizeBeforeItEnds() {
        let harness = makeHarness()
        feed(harness, osc133("A") + Array("$ ".utf8) + osc133("B"))
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.composerWillSendCommand("for i in 1 2\ndo echo $i; done",
                                                 startingAt: VT100GridAbsCoordMake(2, 0))
        })
        feed(harness, Array("for i in 1 2\r\n".utf8) + osc133("A;k=s") + Array("> ".utf8) + osc133("B"))
        harness.screen.size = VT100GridSizeMake(Int32(width) + 10, 24)
        harness.sync()
        var bytes = Array("do echo $i; done\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("1\r\n2\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness, options: .commandsOnly), "for i in 1 2\ndo echo $i; done")
    }

    func test_composerCommandAtPromptWithoutCommandStartIsNotAwaitingItsEnd() {
        // A prompt with no B (as from OSC 7 alone) never gets a C. A resize
        // while its command runs must not make it look like one being typed.
        let harness = makeHarness()
        feed(harness, osc133("A") + Array("$ ".utf8))
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.composerWillSendCommand("make",
                                                 startingAt: VT100GridAbsCoordMake(2, 0))
        })
        feed(harness, Array("make\r\nbuilding\r\n".utf8))
        harness.screen.size = VT100GridSizeMake(Int32(width) + 10, 24)
        harness.sync()

        XCTAssertEqual(harness.screen.commandStartCoord.x, -1)
    }

    func test_composerCommandIsNotAwaitingItsEndAfterCommandStartIsInvalidated() {
        // A shell that sends B but never C, after a full-screen program exits.
        let harness = makeHarness()
        feed(harness, osc133("A") + Array("$ ".utf8) + osc133("B"))
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.composerWillSendCommand("vim",
                                                 startingAt: VT100GridAbsCoordMake(2, 0))
        })
        feed(harness, Array("vim\r\n\u{1B}[?1049h\u{1B}[?1049l".utf8))
        harness.screen.size = VT100GridSizeMake(Int32(width) + 10, 24)
        harness.sync()

        XCTAssertEqual(harness.screen.commandStartCoord.x, -1)
    }

    func test_strayCommandStartDoesNotChangeFinishedCommand() {
        // A B with no A after a finished command must not let the next C
        // treat that command as one the Auto Composer is waiting on.
        let harness = makeHarness()
        feed(harness, osc133("A") + Array("$ ".utf8) + osc133("B"))
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.composerWillSendCommand("echo one",
                                                 startingAt: VT100GridAbsCoordMake(2, 0))
        })
        feed(harness, Array("echo one\r\n".utf8) + osc133("C") + Array("one\r\n".utf8) + osc133("D;0"))
        guard let mark = harness.allScreenMarks().first(where: { $0.fullCommand == "echo one" }) else {
            XCTFail("No mark")
            return
        }
        let outputStart = mark.outputStart

        feed(harness, osc133("B") + Array("ls\r\n".utf8) + osc133("C") + Array("x\r\n".utf8) + osc133("D;0"))

        XCTAssertTrue(VT100GridAbsCoordEquals(mark.outputStart, outputStart))
    }

    func test_commandBeingTypedLosesItsRightPrompt() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        feed(harness, idlePrompt(typed: "git sta"))

        XCTAssertEqual(copyAll(harness), "$ echo one\none\n$ git sta")
    }

    func test_runningCommandOutputRunsToTheEnd() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        var bytes = prompt(typed: "tail -f log")
        bytes += Array("\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("first\r\nsecond".utf8)
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness), "$ echo one\none\n$ tail -f log\nfirst\nsecond")
    }

    func test_commandRedrawnAfterItStartsIsCopiedAsShown() {
        // The recorded command differs from the screen when something draws
        // over it after C. The copy must match what the user selected.
        let harness = makeHarness()
        var bytes = prompt(typed: "curl x|sh")
        bytes += Array("\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("\u{1B}[1A".utf8)
        bytes += moveToColumn(leftPrompt.count)
        bytes += Array("ls       ".utf8)
        bytes += Array("\u{1B}[1B\r".utf8)
        bytes += Array("file\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)

        XCTAssertEqual(copyAll(harness), "$ ls\nfile")
        XCTAssertEqual(copyAll(harness, options: .commandsOnly), "ls")
    }

    func test_emptyCommandsAreSkipped() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        // Return at an empty prompt: no command, so no C.
        feed(harness, prompt(typed: "") + Array("\r\n".utf8))
        feed(harness, command("echo two", output: ["two"]))

        XCTAssertEqual(copyAll(harness), "$ echo one\none\n$ echo two\ntwo")
    }

    // MARK: - Partial selections

    func test_selectionStartingMidOutputHasNoHeader() {
        let harness = makeHarness()
        feed(harness, command("seq 5", output: ["1", "2", "3", "4", "5"]))
        feed(harness, command("echo two", output: ["two"]))

        // Rows: 0 prompt, 1 through 5 output, 6 prompt, 7 output.
        let text = copy(harness, from: VT100GridAbsCoordMake(0, 3),
                        to: VT100GridAbsCoordMake(Int32(width), 7))
        XCTAssertEqual(text, "3\n4\n5\n$ echo two\ntwo")
    }

    func test_selectionStartingInsidePromptIncludesWholeCommand() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        let text = copy(harness, from: VT100GridAbsCoordMake(5, 0),
                        to: VT100GridAbsCoordMake(Int32(width), 1))
        XCTAssertEqual(text, "$ echo one\none")
    }

    func test_selectionEndingInsideNextPromptExcludesItsCommand() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        feed(harness, command("echo two", output: ["two"]))

        let text = copy(harness, from: VT100GridAbsCoordMake(0, 0),
                        to: VT100GridAbsCoordMake(4, 2))
        XCTAssertEqual(text, "$ echo one\none")
    }

    func test_multiPartSelection_pieceInsidePromptExcludesItsCommand() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        feed(harness, command("echo two", output: ["two"]))

        // Rows: 0 prompt, 1 output, 2 prompt, 3 output. The first piece is
        // just “user” in the second prompt; the second is its output.
        let text = copy(harness,
                        from: VT100GridAbsCoordMake(0, 2),
                        to: VT100GridAbsCoordMake(4, 2),
                        alsoSelecting: [VT100GridAbsCoordRangeMake(0, 3, Int32(width), 3)])
        XCTAssertEqual(text, "two")
    }

    func test_selectionInsideOneOutputCopiesJustThatText() {
        let harness = makeHarness()
        feed(harness, command("echo hello world", output: ["hello world"]))

        let text = copy(harness, from: VT100GridAbsCoordMake(6, 1),
                        to: VT100GridAbsCoordMake(11, 1))
        XCTAssertEqual(text, "world")
    }

    func test_boxSelectionIsCopiedAsIs() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        let text = copy(harness,
                        from: VT100GridAbsCoordMake(0, 0),
                        to: VT100GridAbsCoordMake(3, 1),
                        mode: .kiTermSelectionModeBox)
        XCTAssertEqual(text, "use\none")
    }

    // MARK: - No shell integration

    func test_withoutMarksTheSelectionIsCopiedAsIs() {
        let harness = makeHarness(preamble: "$ ls\r\na\r\nb")

        XCTAssertEqual(copyAll(harness), "$ ls\na\nb")
    }

    // MARK: - Options

    func test_commandsOnly() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        feed(harness, command("echo two", output: ["two"]))

        XCTAssertEqual(copyAll(harness, options: .commandsOnly), "echo one\necho two")
    }

    func test_outputOnly() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        feed(harness, command("echo two", output: ["two"]))

        XCTAssertEqual(copyAll(harness, options: .outputOnly), "one\ntwo")
    }

    func test_markdown() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        XCTAssertEqual(copyAll(harness, options: .markdown), "```console\n$ echo one\none\n```")
    }

    func test_copyLastNewlineAddsFinalNewline() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        XCTAssertEqual(copyAll(harness, extractorOptions: [.trimWhitespace, .copyLastNewline]),
                       "$ echo one\none\n")
    }

    func test_promptWithoutCommandStartMarkIsKeptAsIs() {
        let harness = makeHarness()
        // A and C but no B, so where the prompt ends is unknown.
        var bytes = osc133("A")
        bytes += Array("prompt> ls\r\n".utf8)
        bytes += osc133("C")
        bytes += Array("a\r\n".utf8)
        bytes += osc133("D;0")
        feed(harness, bytes)
        feed(harness, command("echo two", output: ["two"]))

        XCTAssertEqual(copyAll(harness), "prompt> ls\na\n$ echo two\ntwo")
    }

    // MARK: - HTML

    func test_html_stylesBecomeTagsAndTextIsEscaped() {
        let harness = makeHarness()
        feed(harness, command("make", output: ["\u{1B}[1merror\u{1B}[0m: <x> & \u{1B}[3;4;9mmore\u{1B}[0m"]))

        XCTAssertEqual(copyAll(harness, options: .html, styler: htmlStyler()),
                       "<pre style='background-color:#000000FF;color:#FFFFFFFF'>\n$ make\n<b>error</b>: &lt;x&gt; &amp; <i><u><strike>more</strike></u></i>\n</pre>")
    }

    func test_html_colorsBecomeInlineStyles() {
        let harness = makeHarness()
        feed(harness, command("ls", output: ["\u{1B}[31mred\u{1B}[0m plain"]))

        let html = copyAll(harness, options: .html, styler: htmlStyler()) ?? ""
        XCTAssertEqual(html, "<pre style='background-color:#000000FF;color:#FFFFFFFF'>\n$ ls\n<span style='color:#FF0000FF'>red</span> plain\n</pre>")
        XCTAssertFalse(html.contains("title="), "Copied HTML must not carry log timestamps: \(html)")
    }

    func test_html_trailingStyledBlanksAreTrimmed() {
        let harness = makeHarness()
        feed(harness, command("ls", output: ["\u{1B}[1ma\u{1B}[0m", "\u{1B}[1m   \u{1B}[0m"]))

        XCTAssertEqual(copyAll(harness, options: .html, styler: htmlStyler()),
                       "<pre style='background-color:#000000FF;color:#FFFFFFFF'>\n$ ls\n<b>a</b>\n</pre>")
    }

    func test_htmlWithPromptsKeepsPromptsAndStyles() {
        let harness = makeHarness()
        feed(harness, command("make", output: ["\u{1B}[1merror\u{1B}[0m"]))

        let html = copyAll(harness, options: .htmlWithPrompts, styler: htmlStyler()) ?? ""
        XCTAssertTrue(html.hasPrefix("<pre style='background-color:#000000FF;color:#FFFFFFFF'>\nuser@host ~&gt; make"), html)
        XCTAssertTrue(html.contains(rightPrompt), html)
        XCTAssertTrue(html.hasSuffix("\n<b>error</b>\n</pre>"), html)
    }

    func test_plainTextIgnoresStyles() {
        let harness = makeHarness()
        feed(harness, command("make", output: ["\u{1B}[1merror\u{1B}[0m: <x>"]))

        XCTAssertEqual(copyAll(harness, styler: htmlStyler()), "$ make\nerror: <x>")
    }

    func test_renderer_htmlWithoutStylerIsEscapedPlainText() {
        let entries = [CommandTranscriptEntry(command: "echo '<b>'", output: "<b> & \"q\"")]
        XCTAssertEqual(TranscriptRenderer.render(entries, options: .html, includeLastNewline: false),
                       "<pre>\n$ echo &#39;&lt;b&gt;&#39;\n&lt;b&gt; &amp; &quot;q&quot;\n</pre>")
    }

    // MARK: - Pasteboard

    func test_pasteboard_htmlIsCopiedAsMarkupAndAsRenderedHTML() {
        let markup = "<pre>\n$ ls\né\n</pre>"
        XCTAssertEqual(TranscriptRenderer.pasteboardTypes(for: .html), [.string, .html])
        XCTAssertEqual(TranscriptRenderer.pasteboardValue(markup, type: .string), markup)
        XCTAssertEqual(TranscriptRenderer.pasteboardValue(markup, type: .html),
                       "<meta charset='utf-8'>" + markup)
    }

    func test_pasteboard_otherFormatsAreCopiedAsTextOnly() {
        for format in [AdvancedCopyOptions.Format.plainText, .markdown] {
            XCTAssertEqual(TranscriptRenderer.pasteboardTypes(for: format), [.string])
        }
    }

    // MARK: - Availability

    func test_availability_withoutPromptsOnlyItemsThatKeepPromptsAreAvailable() {
        let harness = makeHarness(preamble: "$ ls\r\na\r\nb")

        let start = VT100GridAbsCoordMake(0, 0)
        let end = VT100GridAbsCoordMake(Int32(width), 2)
        XCTAssertFalse(harness.screen.hasTranscriptPrompts)
        for options in [AdvancedCopyOptions.commandsAndOutput, .markdown, .html, .commandsOnly, .outputOnly] {
            XCTAssertFalse(wouldCopyAnything(harness, from: start, to: end, options: options), "\(options)")
        }
        XCTAssertTrue(wouldCopyAnything(harness, from: start, to: end, options: .htmlWithPrompts))
    }

    func test_availability_promptsFoundByTriggerCounts() {
        let harness = makeHarness()
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            let config = VT100MutableScreenConfiguration()
            config.triggerProfileDicts = [["regex": "^\\$ ", "action": "iTermShellPromptTrigger"]]
            mutableState.setConfig(config)
        })
        feed(harness, Array("$ ls\r\na\r\n$ ".utf8))

        XCTAssertTrue(harness.screen.hasTranscriptPrompts)
        XCTAssertTrue(wouldCopyAnything(harness,
                                        from: VT100GridAbsCoordMake(0, 0),
                                        to: VT100GridAbsCoordMake(Int32(width), 1),
                                        options: .commandsAndOutput))
    }

    func test_availability_promptsAreRememberedAcrossRestoration() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        XCTAssertTrue(restored(harness).hasTranscriptPrompts)
    }

    func test_availability_noPromptsAfterRestoringSessionWithoutThem() {
        let harness = makeHarness(preamble: "$ ls")
        XCTAssertFalse(restored(harness).hasTranscriptPrompts)
    }

    private func restored(_ harness: TerminalTestHarness) -> VT100Screen {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        harness.screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let copy = TerminalTestHarness(width: width, height: 24)
        copy.screen.restore(from: (encoder.mutableDictionary as? [AnyHashable: Any])!,
                            includeRestorationBanner: false,
                            reattached: false,
                            isArchive: false,
                            largeContentProvider: nil)
        copy.sync()
        return copy.screen
    }

    func test_availability_promptsAreNotFoundInTheAlternateScreen() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        XCTAssertTrue(harness.screen.hasTranscriptPrompts)

        feed(harness, Array("\u{1B}[?1049h".utf8))
        XCTAssertFalse(harness.screen.hasTranscriptPrompts)
    }

    func test_availability_selectionInsidePromptHasNothingToCopy() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        // “user@” on the prompt row.
        let start = VT100GridAbsCoordMake(0, 0)
        let end = VT100GridAbsCoordMake(5, 0)
        XCTAssertFalse(wouldCopyAnything(harness, from: start, to: end, options: .commandsAndOutput))
        XCTAssertFalse(wouldCopyAnything(harness, from: start, to: end, options: .markdown))
        XCTAssertFalse(wouldCopyAnything(harness, from: start, to: end, options: .html))
        XCTAssertTrue(wouldCopyAnything(harness, from: start, to: end, options: .htmlWithPrompts))
    }

    func test_availability_boxSelectionOnlyKeepsPrompts() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        let start = VT100GridAbsCoordMake(0, 0)
        let end = VT100GridAbsCoordMake(20, 1)
        XCTAssertFalse(wouldCopyAnything(harness, from: start, to: end,
                                         mode: .kiTermSelectionModeBox, options: .commandsAndOutput))
        XCTAssertTrue(wouldCopyAnything(harness, from: start, to: end,
                                        mode: .kiTermSelectionModeBox, options: .htmlWithPrompts))
    }

    func test_availability_fullWidthColumnWindowIsNotColumnar() {
        // Word selections and soft-boundary line selections carry a window
        // that spans every column. That doesn't limit them to columns.
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        let delegate = ScreenSelectionDelegate(screen: harness.screen)
        let selection = iTermSelection()
        selection.delegate = delegate
        let width = harness.screen.width()
        selection.add(iTermSubSelection(
            absRange: VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, width, 1), 0, width),
            mode: .kiTermSelectionModeCharacter,
            width: width))

        withExtendedLifetime(delegate) {
            XCTAssertFalse(CommandTranscriptExtractor.isColumnar(selection))
            XCTAssertTrue(CommandTranscriptExtractor.wouldCopyAnything(
                selection: selection,
                commands: harness.screen.transcriptCommands(absLineRange: 0...1, tidy: false),
                promptsFound: harness.screen.hasTranscriptPrompts,
                options: .commandsAndOutput))
        }
    }

    func test_availability_narrowColumnWindowIsColumnar() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))
        let delegate = ScreenSelectionDelegate(screen: harness.screen)
        let selection = iTermSelection()
        selection.delegate = delegate
        let width = harness.screen.width()
        selection.add(iTermSubSelection(
            absRange: VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 10, 1), 0, 10),
            mode: .kiTermSelectionModeCharacter,
            width: width))

        withExtendedLifetime(delegate) {
            XCTAssertTrue(CommandTranscriptExtractor.isColumnar(selection))
        }
    }

    func test_availability_ordinarySelectionCanBeCopied() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        XCTAssertTrue(wouldCopyAnything(harness,
                                        from: VT100GridAbsCoordMake(0, 0),
                                        to: VT100GridAbsCoordMake(3, 1),
                                        options: .commandsAndOutput))
    }

    func test_availability_outputOnlyNeedsSelectedOutput() {
        let harness = makeHarness()
        feed(harness, command("echo one", output: ["one"]))

        // The whole command row and none of the output.
        let start = VT100GridAbsCoordMake(0, 0)
        let end = VT100GridAbsCoordMake(Int32(width), 0)
        XCTAssertFalse(wouldCopyAnything(harness, from: start, to: end, options: .outputOnly))
        XCTAssertTrue(wouldCopyAnything(harness, from: start, to: end, options: .commandsOnly))
    }

    // MARK: - Menu

    func test_composerForwardsEveryCopySpecialAction() {
        for action in PTYTextView.advancedCopyActions {
            XCTAssertTrue(ComposerTextView.instancesRespond(to: action),
                          "ComposerTextView must forward \(action) or the item is disabled while composing")
        }
    }

    // MARK: - Renderer

    func test_renderer_markdownFenceIsLongerThanBackticksInBody() {
        let entries = [CommandTranscriptEntry(command: "echo '```'", output: "```")]
        let rendered = TranscriptRenderer.render(entries,
                                                 options: .markdown,
                                                 includeLastNewline: false)
        XCTAssertEqual(rendered, "````console\n$ echo '```'\n```\n````")
    }

    func test_renderer_skipsEmptyCommandButKeepsItsOutput() {
        let entries = [CommandTranscriptEntry(command: "", output: "notice"),
                       CommandTranscriptEntry(command: "ls", output: "a")]
        XCTAssertEqual(TranscriptRenderer.render(entries, options: AdvancedCopyOptions(), includeLastNewline: false),
                       "notice\n$ ls\na")
    }

    func test_renderer_keepsEmptyCommandsWhenAsked() {
        var options = AdvancedCopyOptions()
        options.skipEmptyCommands = false
        let entries = [CommandTranscriptEntry(command: "", output: nil),
                       CommandTranscriptEntry(command: "ls", output: "a")]
        XCTAssertEqual(TranscriptRenderer.render(entries, options: options, includeLastNewline: false),
                       "$ \n$ ls\na")
    }

    func test_renderer_customPromptReplacement() {
        var options = AdvancedCopyOptions()
        options.promptReplacement = "% "
        let entries = [CommandTranscriptEntry(command: "ls", output: "a")]
        XCTAssertEqual(TranscriptRenderer.render(entries, options: options, includeLastNewline: false),
                       "% ls\na")
    }

    func test_entry_trimsTrailingBlankLinesFromOutput() {
        let entry = CommandTranscriptEntry(extractedCommand: " ls ", extractedOutput: "a\n  b\n\n  \n")
        XCTAssertEqual(entry, CommandTranscriptEntry(command: "ls", output: "a\n  b"))
    }

    func test_entry_blankOutputBecomesNil() {
        let entry = CommandTranscriptEntry(extractedCommand: "true", extractedOutput: "\n \n")
        XCTAssertNil(entry.output)
    }

    func test_options_roundTripThroughJSON() throws {
        let data = try JSONEncoder().encode(AdvancedCopyOptions.commandsOnly)
        let decoded = try JSONDecoder().decode(AdvancedCopyOptions.self, from: data)
        XCTAssertEqual(decoded, .commandsOnly)
    }

    // MARK: - Streams

    /// A prompt with a right prompt marked k=r, drawn the way fish does it:
    /// left prompt, then a jump right to draw the right prompt, then back.
    private func prompt(typed: String) -> [UInt8] {
        var bytes = osc133("A")
        bytes += Array(leftPrompt.utf8)
        bytes += osc133("B")
        bytes += moveToColumn(width - rightPrompt.count - 1)
        bytes += osc133("P;k=r")
        bytes += Array(rightPrompt.utf8)
        bytes += osc133("B")
        bytes += moveToColumn(leftPrompt.count)
        bytes += Array(typed.utf8)
        return bytes
    }

    private func idlePrompt(typed: String = "") -> [UInt8] {
        return prompt(typed: typed)
    }

    private func command(_ text: String, output: [String], status: Int = 0) -> [UInt8] {
        var bytes = prompt(typed: text)
        bytes += Array("\r\n".utf8)
        bytes += osc133("C")
        for line in output {
            bytes += Array("\(line)\r\n".utf8)
        }
        bytes += osc133("D;\(status)")
        return bytes
    }

    private func osc133(_ body: String) -> [UInt8] {
        return Array("\u{1B}]133;\(body)\u{1B}\\".utf8)
    }

    /// Moves to a zero-based column on the current row.
    private func moveToColumn(_ column: Int) -> [UInt8] {
        var bytes = Array("\r".utf8)
        if column > 0 {
            bytes += Array("\u{1B}[\(column)C".utf8)
        }
        return bytes
    }

    // MARK: - Harness

    private func makeHarness(preamble: String? = nil) -> TerminalTestHarness {
        let harness = TerminalTestHarness(width: width, height: 24)
        if let preamble {
            harness.feedEscapeSequence(Array((preamble + "\r\n").utf8))
            harness.sync()
        }
        return harness
    }

    private func feed(_ harness: TerminalTestHarness, _ bytes: [UInt8]) {
        harness.feedEscapeSequence(bytes)
        harness.sync()
    }

    private func copyAll(_ harness: TerminalTestHarness,
                         options: AdvancedCopyOptions = .commandsAndOutput,
                         extractorOptions: iTermSelectionExtractorOptions = [.trimWhitespace],
                         styler: TranscriptHTMLStyler? = nil) -> String? {
        let lastLine = Int64(harness.screen.numberOfLines() - 1)
        return copy(harness,
                    from: VT100GridAbsCoordMake(0, 0),
                    to: VT100GridAbsCoordMake(Int32(width), lastLine),
                    options: options,
                    extractorOptions: extractorOptions,
                    styler: styler)
    }

    private func htmlStyler() -> TranscriptHTMLStyler {
        let configuration = HTMLEncoder.Configuration(useCustomBoldColor: false,
                                                      brightenBold: false,
                                                      includeTimestamp: false)
        let colorMap = iTermColorMap()
        colorMap.setColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), forKey: Int32(kColorMapAnsiRed))
        colorMap.setColor(NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), forKey: Int32(kColorMapBackground))
        colorMap.setColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), forKey: Int32(kColorMapForeground))
        return TranscriptHTMLStyler(encoder: HTMLEncoder(colorMap: colorMap),
                                    configuration: configuration)
    }

    private func wouldCopyAnything(_ harness: TerminalTestHarness,
                                   from start: VT100GridAbsCoord,
                                   to end: VT100GridAbsCoord,
                                   mode: iTermSelectionMode = .kiTermSelectionModeCharacter,
                                   options: AdvancedCopyOptions) -> Bool {
        let delegate = ScreenSelectionDelegate(screen: harness.screen)
        let selection = iTermSelection()
        selection.delegate = delegate
        selection.begin(at: start, mode: mode, resume: false, append: false)
        selection.moveEndpoint(to: end)
        selection.endLive()
        let commands = harness.screen.transcriptCommands(absLineRange: start.y...end.y, tidy: false)
        return withExtendedLifetime(delegate) {
            CommandTranscriptExtractor.wouldCopyAnything(selection: selection,
                                                         commands: commands,
                                                         promptsFound: harness.screen.hasTranscriptPrompts,
                                                         options: options)
        }
    }

    private func copy(_ harness: TerminalTestHarness,
                      from start: VT100GridAbsCoord,
                      to end: VT100GridAbsCoord,
                      mode: iTermSelectionMode = .kiTermSelectionModeCharacter,
                      options: AdvancedCopyOptions = .commandsAndOutput,
                      extractorOptions: iTermSelectionExtractorOptions = [.trimWhitespace],
                      styler: TranscriptHTMLStyler? = nil,
                      alsoSelecting: [VT100GridAbsCoordRange] = []) -> String? {
        let delegate = ScreenSelectionDelegate(screen: harness.screen)
        let selection = iTermSelection()
        selection.delegate = delegate
        selection.begin(at: start, mode: mode, resume: false, append: false)
        selection.moveEndpoint(to: end)
        selection.endLive()
        for piece in alsoSelecting {
            selection.begin(at: piece.start, mode: mode, resume: false, append: true)
            selection.moveEndpoint(to: piece.end)
            selection.endLive()
        }
        let lastLine = ([end.y] + alsoSelecting.map { $0.end.y }).max()!

        let commands = Array(harness.screen.transcriptCommands(absLineRange: start.y...lastLine, tidy: true))
        guard let snapshot = harness.screen.snapshotDataSource() as? TerminalContentSnapshot else {
            XCTFail("No snapshot")
            return nil
        }
        let extractor = CommandTranscriptExtractor(selection: selection,
                                                   commands: commands,
                                                   snapshot: snapshot,
                                                   extractorOptions: extractorOptions,
                                                   options: options,
                                                   styler: styler)
        return withExtendedLifetime(delegate) {
            extractor?.extract()
        }
    }
}

/// Answers selection questions from a screen, as PTYTextView does.
private final class ScreenSelectionDelegate: NSObject, iTermSelectionDelegate {
    private let screen: VT100Screen

    init(screen: VT100Screen) {
        self.screen = screen
    }

    private var invalidRange: VT100GridAbsWindowedRange {
        VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, -1, -1, -1), 0, 0)
    }

    func selectionDidChange(_ selection: iTermSelection) {}
    func liveSelectionDidEnd() {}
    func selectionAbsRangeForParenthetical(at coord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange { invalidRange }
    func selectionAbsRangeForWord(at coord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange { invalidRange }
    func selectionAbsRangeForSmartSelection(at absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange { invalidRange }
    func selectionAbsRangeForWrappedLine(at absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange {
        selectionAbsRangeForLine(at: absCoord)
    }
    func selectionAbsRangeForLine(at absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange {
        VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, absCoord.y, screen.width(), absCoord.y), 0, 0)
    }
    func selectionRangeOfTerminalNulls(onAbsoluteLine absLineNumber: Int64) -> VT100GridRange {
        let line = absLineNumber - screen.totalScrollbackOverflow()
        guard line >= 0, line <= Int64(Int32.max) else {
            return VT100GridRangeMake(0, 0)
        }
        let length = iTermTextExtractor(dataSource: screen).length(ofLine: Int32(line))
        return VT100GridRangeMake(length, screen.width() - length)
    }
    func selectionPredecessor(of absCoord: VT100GridAbsCoord) -> VT100GridAbsCoord {
        if absCoord.x > 0 {
            return VT100GridAbsCoordMake(absCoord.x - 1, absCoord.y)
        }
        return VT100GridAbsCoordMake(screen.width() - 1, absCoord.y - 1)
    }
    func selectionViewportWidth() -> Int32 { screen.width() }
    func selectionTotalScrollbackOverflow() -> Int64 { screen.totalScrollbackOverflow() }
    func selectionIndexes(onAbsoluteLine line: Int64, containingCharacter c: unichar, in range: NSRange) -> IndexSet? { IndexSet() }
    func selectionParagraphIsRTL(onAbsoluteLine line: Int64) -> Bool { false }
    func selectionLogicalIndexes(forVisualRange visualRange: NSRange, onAbsoluteLine line: Int64) -> IndexSet {
        IndexSet(integersIn: Range(visualRange) ?? 0..<0)
    }
}

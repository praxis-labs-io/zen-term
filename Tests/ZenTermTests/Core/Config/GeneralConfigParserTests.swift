import TerminalKit
import XCTest

@testable import ZenTerm

final class GeneralConfigParserTests: XCTestCase {
    private func parse(_ text: String) -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    func test_cursorShader_isSingleSelect_lastNonEmptyWins() {
        let config = parse(
            """
            cursor-shader = cursor_warp
            cursor-shader =
            cursor-shader = cursor_tail
            """)
        XCTAssertEqual(config.cursorShader, "cursor_tail")
    }

    func test_noCursorShader_isNil() {
        XCTAssertNil(parse("font-family = Menlo").cursorShader)
    }

    func test_happyPath_parsesEveryScalar() {
        let config = parse(
            """
            font-family = Menlo
            font-size = 16
            cursor-style = bar
            cursor-style-blink = false
            macos-option-as-alt = false
            font-thicken = true
            scroll-multiplier = 4
            background-alpha = 0.7
            window-chrome = false
            pane-headers = false
            backdrop-alpha = 0.5
            window-gutter = 16
            pane-gap = 12
            bottom-drawer-fraction = 0.4
            right-drawer-fraction = 0.45
            drawer-resize-step = 60
            max-drawer-fraction = 0.8
            reduce-motion = on
            shell = /bin/bash
            shell-args = -l -i
            term = screen-256color
            tab-inherit-cwd = true
            ai = codex
            """)
        XCTAssertEqual(config.fontName, "Menlo")
        XCTAssertEqual(config.fontSize, 16)
        XCTAssertEqual(config.cursorStyle, .bar)
        XCTAssertFalse(config.cursorBlink)
        XCTAssertFalse(config.optionAsAlt)
        XCTAssertTrue(config.fontThicken)
        XCTAssertEqual(config.scrollMultiplier, 4)
        XCTAssertEqual(config.backgroundAlpha, 0.7)
        XCTAssertFalse(config.windowChrome)
        XCTAssertFalse(config.paneHeaders)
        XCTAssertEqual(config.backdropAlpha, 0.5)
        XCTAssertEqual(config.windowGutter, 16)
        XCTAssertEqual(config.panelGap, 12)
        XCTAssertEqual(config.bottomDrawerFraction, 0.4)
        XCTAssertEqual(config.rightDrawerFraction, 0.45)
        XCTAssertEqual(config.drawerResizeStep, 60)
        XCTAssertEqual(config.maxDrawerFraction, 0.8)
        XCTAssertEqual(config.reduceMotion, .on)
        XCTAssertEqual(config.shell, "/bin/bash")
        XCTAssertEqual(config.shellArgs, ["-l", "-i"])
        XCTAssertEqual(config.term, "screen-256color")
        XCTAssertTrue(config.tabInheritCWD)
        XCTAssertEqual(config.ai, "codex")
    }

    func test_ai_absent_fallsBackToNil() {
        let config = parse("font-size = 14\n")
        XCTAssertNil(config.ai)
    }

    func test_anOldEditorLine_isIgnoredSilently() {
        let config = parse("editor = vim\n")
        XCTAssertEqual(config, parse(""))
        XCTAssertTrue(config.configDiagnostics.isEmpty)
    }

    func test_agents_takesProgramNames_lowercasedAndDeduplicated() {
        XCTAssertEqual(parse("agents = Pi, /opt/bin/gemini, , pi,\n").agents, ["pi", "gemini"])
        XCTAssertEqual(parse("agents = pi gemini\n").agents, ["pi", "gemini"])
        XCTAssertEqual(parse("font-size = 14\n").agents, [])
    }

    func test_sshHost_isRepeatable_keepingOrderAndTheFirstLineForAnAlias() {
        let config = parse(
            """
            ssh-host = devbox
            ssh-host = prod: Production
            ssh-host = deploy@10.0.0.5
            ssh-host = devbox: Later
            ssh-host = Prod
            """)
        XCTAssertEqual(
            config.sshHosts,
            [
                SSHHostEntry(alias: "devbox"), SSHHostEntry(alias: "prod", name: "Production"),
                SSHHostEntry(alias: "deploy@10.0.0.5"), SSHHostEntry(alias: "Prod"),
            ])
        XCTAssertTrue(config.configDiagnostics.isEmpty)
        XCTAssertEqual(parse("font-size = 14\n").sshHosts, [])
    }

    func test_sshHost_nameFollowsTheFirstColonBeforeASpace() {
        let cases: [(String, SSHHostEntry)] = [
            ("devbox: Build box", SSHHostEntry(alias: "devbox", name: "Build box")),
            ("devbox :  Build box: east ", SSHHostEntry(alias: "devbox", name: "Build box: east")),
            ("devbox:", SSHHostEntry(alias: "devbox")),
            ("devbox:   ", SSHHostEntry(alias: "devbox")),
            ("devbox: \"Box #2\"", SSHHostEntry(alias: "devbox", name: "Box #2")),
            ("deploy@fe80::1", SSHHostEntry(alias: "deploy@fe80::1")),
            ("deploy@fe80::1: Router", SSHHostEntry(alias: "deploy@fe80::1", name: "Router")),
            ("ssh://deploy@10.0.0.5:2222", SSHHostEntry(alias: "ssh://deploy@10.0.0.5:2222")),
        ]
        for (value, expected) in cases {
            XCTAssertEqual(parse("ssh-host = \(value)\n").sshHosts, [expected], value)
        }
    }

    func test_aLeftoverSSHHostOffLine_isAnOrdinaryUnknownKey() {
        let config = parse("ssh-host-off = devbox: Build box\nssh-host = prod\n")

        XCTAssertEqual(config.sshHosts, [SSHHostEntry(alias: "prod")])
        XCTAssertEqual(config.configDiagnostics, [])
    }

    func test_sshHost_dropsALineThatWouldReadAsAnSSHOptionOrHasNoColon() {
        for value in ["-oProxyCommand=x", "devbox Build box", ": Build box"] {
            let config = parse("ssh-host = \(value)\nssh-host = prod\n")
            XCTAssertEqual(config.sshHosts, [SSHHostEntry(alias: "prod")], value)
            XCTAssertEqual(
                config.configDiagnostics,
                [
                    ConfigDiagnostic(
                        scope: .setting(key: "ssh-host"),
                        problem: .invalidValue(got: value, expected: "host, or host: name"))
                ], value)
        }
    }

    func test_sshHost_displayNameFallsBackToTheAlias() {
        let config = parse("ssh-host = devbox: Build box\nssh-host = prod\n")
        XCTAssertEqual(config.displayName(of: SSHHostID(alias: "devbox")), "Build box")
        XCTAssertEqual(config.displayName(of: SSHHostID(alias: "prod")), "prod")
        XCTAssertEqual(config.displayName(of: SSHHostID(alias: "gone")), "gone")
    }

    func test_listedAgents_readsAnAIValueIn_whicheverLineComesFirst() {
        XCTAssertEqual(parse("ai = pi --model sonnet\n").listedAgents, ["pi"])
        XCTAssertEqual(parse("ai = pi\nagents = gemini\n").listedAgents, ["gemini", "pi"])
        XCTAssertEqual(parse("agents = gemini\nai = gemini\n").listedAgents, ["gemini"])
        XCTAssertEqual(parse("font-size = 14\n").listedAgents, [])
    }

    func test_automaticUpdateChecks_parsesAndDefaultsOn() {
        XCTAssertFalse(parse("automatic-update-checks = false\n").automaticUpdateChecks)
        XCTAssertTrue(parse("automatic-update-checks = true\n").automaticUpdateChecks)
        XCTAssertTrue(parse("automatic-update-checks = maybe\n").automaticUpdateChecks)
        XCTAssertTrue(parse("font-size = 14\n").automaticUpdateChecks)
    }

    func test_fontThicken_parsesAndDefaultsOff() {
        XCTAssertTrue(parse("font-thicken = true\n").fontThicken)
        XCTAssertFalse(parse("font-thicken = false\n").fontThicken)
        XCTAssertFalse(parse("font-thicken = maybe\n").fontThicken)
        XCTAssertFalse(parse("font-size = 14\n").fontThicken)
    }

    func test_sessionPersistence_parsesAndDefaultsOff() {
        XCTAssertTrue(parse("session-persistence = true\n").sessionPersistence)
        XCTAssertFalse(parse("session-persistence = false\n").sessionPersistence)
        XCTAssertFalse(parse("").sessionPersistence)
    }

    func test_term_defaultsToXtermGhostty() {
        XCTAssertEqual(parse("font-size = 14\n").term, "xterm-ghostty")
        XCTAssertEqual(parse("").term, ShellIntegrationLaunch.defaultTerm)
    }

    func test_term_readsACustomValue() {
        XCTAssertEqual(parse("term = xterm-256color\n").term, "xterm-256color")
        XCTAssertEqual(parse("term = xterm-256color\nterm = tmux-256color\n").term, "tmux-256color")
    }

    func test_term_emptyOrInvalid_fallsBackToTheDefault() {
        let empty = parse("term =\n")
        XCTAssertEqual(empty.term, "xterm-ghostty")
        XCTAssertTrue(empty.configDiagnostics.isEmpty)

        let invalid = parse("term = xterm 256color\n")
        XCTAssertEqual(invalid.term, "xterm-ghostty")
        XCTAssertEqual(
            invalid.configDiagnostics,
            [
                ConfigDiagnostic(
                    scope: .setting(key: "term"),
                    problem: .invalidValue(got: "xterm 256color", expected: "a terminal name"))
            ])
        XCTAssertEqual(parse("term = ../xterm\n").term, "xterm-ghostty")
        XCTAssertEqual(parse("term = xterm:256\n").term, "xterm-ghostty")
    }

    func test_tabInheritCWD_parsesAndDefaultsOff() {
        XCTAssertTrue(parse("tab-inherit-cwd = true\n").tabInheritCWD)
        XCTAssertFalse(parse("tab-inherit-cwd = false\n").tabInheritCWD)
        XCTAssertFalse(parse("tab-inherit-cwd = maybe\n").tabInheritCWD)
        XCTAssertFalse(parse("font-size = 14\n").tabInheritCWD)
    }

    func test_debug_parsesAndDefaultsOff() {
        XCTAssertTrue(parse("debug = true\n").debug)
        XCTAssertFalse(parse("debug = false\n").debug)
        XCTAssertFalse(parse("debug = maybe\n").debug)
        XCTAssertFalse(parse("font-size = 14\n").debug)
    }

    func test_themeKey_setsThemeName() {
        XCTAssertEqual(parse("theme = catppuccin-mocha\n").themeName, "catppuccin-mocha")
        XCTAssertNil(parse("font-size = 14\n").themeName)
    }

    func test_partial_fallsBackForUnsetKeys() {
        let config = parse("font-size = 20\n")
        XCTAssertEqual(config.fontSize, 20)
        XCTAssertEqual(config.cursorStyle, GeneralConfig.builtIn.cursorStyle)
        XCTAssertEqual(config.backdropAlpha, GeneralConfig.builtIn.backdropAlpha)
        XCTAssertEqual(config.backgroundAlpha, GeneralConfig.builtIn.backgroundAlpha)
    }

    func test_malformedValues_fallBack() {
        let config = parse(
            """
            font-size = abc
            cursor-style = wiggle
            macos-option-as-alt = maybe
            window-chrome = sometimes
            backdrop-alpha = 0.3
            """)
        XCTAssertEqual(config.fontSize, GeneralConfig.builtIn.fontSize)
        XCTAssertEqual(config.cursorStyle, GeneralConfig.builtIn.cursorStyle)
        XCTAssertEqual(config.optionAsAlt, GeneralConfig.builtIn.optionAsAlt)
        XCTAssertEqual(config.windowChrome, GeneralConfig.builtIn.windowChrome)
        XCTAssertEqual(config.backdropAlpha, 0.3)
    }

    func test_outOfRange_clamps() {
        let config = parse(
            "backdrop-alpha = 2.5\nbackground-alpha = -0.5\nfont-size = 2\nmax-drawer-fraction = 0.99\n")
        XCTAssertEqual(config.backdropAlpha, 1.0)
        XCTAssertEqual(config.backgroundAlpha, 0)
        XCTAssertEqual(config.fontSize, 6)
        XCTAssertEqual(config.maxDrawerFraction, 0.95)
    }

    func test_fontSize_clampsToTheSteppingCeiling() {
        XCTAssertEqual(parse("font-size = 40\n").fontSize, 32)
        XCTAssertEqual(parse("font-size = 32\n").fontSize, 32)
    }

    func test_nonFiniteValues_fallBackWithoutCrashing() {
        let config = parse("cursor-thickness = nan\nscroll-multiplier = inf\nfont-size = 20\n")
        XCTAssertEqual(config.cursorThickness, GeneralConfig.builtIn.cursorThickness)
        XCTAssertEqual(config.scrollMultiplier, GeneralConfig.builtIn.scrollMultiplier)
        XCTAssertEqual(config.fontSize, 20)
    }

    func test_cursorThickness_parsesAndClamps() {
        XCTAssertEqual(parse("cursor-thickness = 4\n").cursorThickness, 4)
        XCTAssertEqual(parse("cursor-thickness = 99\n").cursorThickness, 12)
        XCTAssertEqual(parse("cursor-thickness = 0\n").cursorThickness, 1)
    }

    func test_trailingInlineComments_stripped() {
        let config = parse(
            """
            cursor-style = bar                # block | bar | underline
            font-size = 16                    # points; clamped to 6…72
            """)
        XCTAssertEqual(config.cursorStyle, .bar)
        XCTAssertEqual(config.fontSize, 16)
    }

    func test_hashInsideQuotedCommand_survives() {
        let config = parse("float = title:x command:\"echo # hi\" key:cmd+shift+x\n")
        XCTAssertEqual(config.floats.first?.command, "echo # hi")
    }

    func test_unknownKeysAndComments_ignored() {
        let config = parse("# a comment\nbackground = #000000\n\nfont-size = 18\n")
        XCTAssertEqual(config.fontSize, 18)
        XCTAssertEqual(config.fontName, GeneralConfig.builtIn.fontName)
    }

    func test_floatsAndKeybinds_populateStructuredFields() {
        let config = parse(
            """
            float = title:gitdash command:gd key:cmd+shift+g
            keybind = toggle_command_palette=cmd+f
            """)
        XCTAssertEqual(config.floats.map(\.id), ["gitdash"])
        XCTAssertEqual(config.keymap[Chord(command: true, key: "f")], .toggleCommandPalette)
        XCTAssertEqual(config.keymap[Chord(command: true, shift: true, key: "g")], .toggleToolFloat("gitdash"))
    }

    func test_duplicateFloatID_lastWins() {
        let config = parse(
            """
            float = title:x command:one key:cmd+shift+a
            float = title:x command:two key:cmd+shift+b
            """)
        XCTAssertEqual(config.floats.count, 1)
        XCTAssertEqual(config.floats.first?.command, "two")
    }

    func test_floats_sortByOrderField() {
        let config = parse(
            """
            float = order:3 title:c command:c key:cmd+shift+c
            float = order:1 title:a command:a key:cmd+shift+a
            float = order:2 title:b command:b key:cmd+shift+b
            """)
        XCTAssertEqual(config.floats.map(\.id), ["a", "b", "c"])
    }

    func test_floats_withoutOrder_keepFileOrder() {
        let config = parse(
            """
            float = title:c command:c key:cmd+shift+c
            float = title:a command:a key:cmd+shift+a
            float = title:b command:b key:cmd+shift+b
            """)
        XCTAssertEqual(config.floats.map(\.id), ["c", "a", "b"])
    }

    func test_floats_tiedOrder_brokenByFileOrder_deterministically() {
        let text = """
            float = order:1 title:a command:a key:cmd+shift+a
            float = order:1 title:b command:b key:cmd+shift+b
            float = order:1 title:c command:c key:cmd+shift+c
            """
        for _ in 0..<50 {
            XCTAssertEqual(parse(text).floats.map(\.id), ["a", "b", "c"])
        }
    }

    func test_floats_mixedOrderAndUnordered_sortOnOneScale() {
        let config = parse(
            """
            float = order:5 title:a command:a key:cmd+shift+a
            float = title:b command:b key:cmd+shift+b
            float = title:c command:c key:cmd+shift+c
            """)
        XCTAssertEqual(config.floats.map(\.id), ["b", "c", "a"])
    }

    func test_hideToolbarButtons_absent_hidesNothing() {
        XCTAssertEqual(parse("font-size = 14\n").hiddenToolbarButtons, [])
    }

    func test_hideToolbarButtons_parsesEverySlug() {
        let config = parse(
            "hide-toolbar-buttons = new-tab,bottom-drawer,right-drawer,scratch,command-palette,keep-awake,settings\n")
        XCTAssertEqual(config.hiddenToolbarButtons, Set(ToolbarButton.allCases))
    }

    func test_hideToolbarButtons_toleratesWhitespaceAndStrayCommas() {
        let config = parse("hide-toolbar-buttons = scratch , ,new-tab,\n")
        XCTAssertEqual(config.hiddenToolbarButtons, [.scratch, .newTab])
        XCTAssertTrue(config.configDiagnostics.isEmpty)
    }

    func test_hideToolbarButtons_unknownSlug_diagnosesAndKeepsKnownOnes() {
        let config = parse("hide-toolbar-buttons = scratch,zoom,new-tab\n")
        XCTAssertEqual(config.hiddenToolbarButtons, [.scratch, .newTab])
        XCTAssertEqual(
            config.configDiagnostics,
            [
                ConfigDiagnostic(
                    scope: .setting(key: "hide-toolbar-buttons"),
                    problem: .ignoredListItem(
                        got: "zoom",
                        expected: ToolbarButton.allCases.map(\.rawValue).joined(separator: ", ")))
            ])
    }

    func test_invalidScalars_collectInvalidValueDiagnostics() {
        let diagnostics = parse(
            """
            cursor-style = beam
            macos-option-as-alt = yep
            reduce-motion = maybe
            """
        ).configDiagnostics
        XCTAssertEqual(
            diagnostics,
            [
                ConfigDiagnostic(
                    scope: .setting(key: "cursor-style"),
                    problem: .invalidValue(got: "beam", expected: "block, bar, or underline")),
                ConfigDiagnostic(
                    scope: .setting(key: "macos-option-as-alt"),
                    problem: .invalidValue(got: "yep", expected: "true or false")),
                ConfigDiagnostic(
                    scope: .setting(key: "reduce-motion"),
                    problem: .invalidValue(got: "maybe", expected: "system, on, or off")),
            ])
    }

    func test_toastKeys_parse() {
        let config = parse(
            """
            attention-toast = auto
            completion-toast = auto
            toast-duration = 8
            """)
        XCTAssertEqual(config.attentionToast, .auto)
        XCTAssertEqual(config.completionToast, .auto)
        XCTAssertEqual(config.toastDuration, 8)
    }

    func test_toastKeys_parseOffAndSticky() {
        let config = parse(
            """
            attention-toast = sticky
            completion-toast = off
            """)
        XCTAssertEqual(config.attentionToast, .sticky)
        XCTAssertEqual(config.completionToast, .off)
        XCTAssertEqual(parse("attention-toast = off\n").attentionToast, .off)
    }

    func test_toastKeys_defaultToOff() {
        let config = parse("")
        XCTAssertEqual(config.attentionToast, .off)
        XCTAssertEqual(config.completionToast, .off)
        XCTAssertEqual(config.toastDuration, 4)
    }

    func test_invalidToastDismissal_namesTheKeyThatWasWrong() {
        let diagnostics = parse(
            """
            attention-toast = forever
            completion-toast = whenever
            """
        ).configDiagnostics
        XCTAssertEqual(
            diagnostics,
            [
                ConfigDiagnostic(
                    scope: .setting(key: "attention-toast"),
                    problem: .invalidValue(got: "forever", expected: "off, sticky, or auto")),
                ConfigDiagnostic(
                    scope: .setting(key: "completion-toast"),
                    problem: .invalidValue(got: "whenever", expected: "off, sticky, or auto")),
            ])
    }

    func test_toastDuration_clampsToItsRange() {
        XCTAssertEqual(parse("toast-duration = 99\n").toastDuration, 60)
        XCTAssertEqual(parse("toast-duration = 0\n").toastDuration, 1)
        XCTAssertEqual(
            parse("toast-duration = 99\n").configDiagnostics,
            [
                ConfigDiagnostic(
                    scope: .setting(key: "toast-duration"), problem: .clamped(value: "99", to: "60"))
            ])
    }

    func test_outOfRangeNumber_collectsAClampedDiagnostic() {
        XCTAssertEqual(
            parse("font-size = 200\n").configDiagnostics,
            [ConfigDiagnostic(scope: .setting(key: "font-size"), problem: .clamped(value: "200", to: "32"))])
    }

    func test_nonFiniteNumber_collectsInvalidValueNotClamp() {
        XCTAssertEqual(
            parse("scroll-multiplier = inf\n").configDiagnostics,
            [
                ConfigDiagnostic(
                    scope: .setting(key: "scroll-multiplier"),
                    problem: .invalidValue(got: "inf", expected: "a number"))
            ])
    }

    func test_validConfig_collectsNoDiagnostics() {
        XCTAssertTrue(
            parse("font-size = 16\ncursor-style = bar\nreduce-motion = on\n")
                .configDiagnostics.isEmpty)
    }

    func test_unparseableKeybindLine_collectsADiagnostic() {
        XCTAssertEqual(
            parse("keybind = totally bogus\n").configDiagnostics,
            [ConfigDiagnostic(scope: .keybindLine, problem: .unparseableLine("totally bogus"))])
    }

    func test_retiredKeybindAction_takesNoDiagnostic() {
        XCTAssertEqual(parse("keybind = diff_viewer=cmd+g\n").configDiagnostics, [])
        XCTAssertEqual(parse("keybind = diff_viewer=cmd+shift+g\n").configDiagnostics, [])
    }

    func test_aTypoOnTheRetiredAction_stillReportsUnparseable() {
        XCTAssertEqual(
            parse("keybind = diff_viewer_old=cmd+g\n").configDiagnostics,
            [ConfigDiagnostic(scope: .keybindLine, problem: .unparseableLine("diff_viewer_old=cmd+g"))])
    }

    func test_retiredToolbarSlug_isDroppedWithoutADiagnostic() {
        let config = parse("hide-toolbar-buttons = scratch,diff-viewer,split-h,split-v,focus-mode\n")
        XCTAssertEqual(config.hiddenToolbarButtons, [.scratch])
        XCTAssertEqual(config.configDiagnostics, [])
    }

    func test_sidebarFooterSlugs_parseAsButtons() {
        let config = parse("hide-toolbar-buttons = scratch,command-palette,keep-awake,settings\n")
        XCTAssertEqual(config.hiddenToolbarButtons, [.scratch, .commandPalette, .keepAwake, .settings])
        XCTAssertEqual(config.configDiagnostics, [])
    }

    func test_droppedFloatLine_collectsADiagnostic() {
        XCTAssertEqual(
            parse("float = title:Notes key:cmd+shift+n\n").configDiagnostics,
            [ConfigDiagnostic(scope: .toolFloat(label: "Notes"), problem: .floatMissingField("command:"))])
    }

    func test_keybindConflict_stillCollected_alongsideScalarDiagnostics() {
        let diagnostics = parse(
            """
            font-size = 200
            keybind = toggle_focus_mode=cmd+d
            """
        ).configDiagnostics
        XCTAssertTrue(
            diagnostics.contains(
                ConfigDiagnostic(scope: .setting(key: "font-size"), problem: .clamped(value: "200", to: "32"))))
        XCTAssertTrue(diagnostics.contains { if case .keybind = $0.scope { return true } else { return false } })
    }

    func test_keepAwakeKeys_parse() {
        let config = parse(
            """
            keep-awake-display = true
            keep-awake-battery-stop = 20
            keep-awake-grace = 30
            """)
        XCTAssertTrue(config.keepAwakeDisplay)
        XCTAssertEqual(config.keepAwakeBatteryStop, 20)
        XCTAssertEqual(config.keepAwakeGrace, 30)
        XCTAssertNil(parse("keep-awake-battery-stop = never\n").keepAwakeBatteryStop)
    }

    func test_keepAwakeKeys_default() {
        let config = parse("")
        XCTAssertFalse(config.keepAwakeDisplay)
        XCTAssertEqual(config.keepAwakeBatteryStop, 10)
        XCTAssertEqual(config.keepAwakeGrace, 60)
    }

    func test_keepAwakeBatteryStop_rejectsAStopTheSettingCannotShow() {
        let config = parse("keep-awake-battery-stop = 15\n")
        XCTAssertEqual(config.keepAwakeBatteryStop, 10)
        XCTAssertEqual(config.configDiagnostics.first?.scope, .setting(key: "keep-awake-battery-stop"))
    }

    func test_keepAwakeGrace_clampsToTenMinutes_andRoundsToWholeSeconds() {
        XCTAssertEqual(parse("keep-awake-grace = 9000\n").keepAwakeGrace, 600)
        XCTAssertEqual(parse("keep-awake-grace = 12.6\n").keepAwakeGrace, 13)
    }
}

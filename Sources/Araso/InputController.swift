import ArasoCore
import Carbon
import Cocoa
import InputMethodKit
import os

private let log = Logger(subsystem: "com.nyttastudio.inputmethod.Araso", category: "input")

/// Adapts InputMethodKit to `InputSession`, which holds all the typing logic.
@objc(ArasoInputController)
final class InputController: IMKInputController {
    private var current: (session: InputSession, generation: Int)?
    /// When the pause key (a right modifier, `Settings.pauseKey`) went down, while no other key
    /// has been pressed with it: a tap pauses.
    private var pauseTapDown: Date?
    /// When the fixed mode key, a modifier tap, went down on its own.
    private var fixedTapDown: Date?
    /// When the Korean/English key of the fixed modes (`Settings.languageKey`), a modifier tap, went down on its own.
    private var languageTapDown: Date?
    /// Which switch key (right ⌥ or right ⇧, in `AppPolicy.switchKeys`) went down and when,
    /// while no other key has been pressed with it: a tap switches the word's language.
    private var switchTapDown: (key: UInt16, at: Date)? {
        didSet { if switchTapDown == nil { MainActor.assumeIsolated { LongPressWave.hide() } } }
    }
    /// A terminal was waiting for a password at the last key (`PasswordPrompt`): its keys went to
    /// the app as typed, and what was being typed went in before the first of them.
    private var passingPassword = false
    /// The underlined word's place on screen, as last asked while it was still underlined: where
    /// a learned word's mark goes once the word went in (apps place the caret unreliably then;
    /// TextEdit answered with the same column two lines up).
    private var wordRect: NSRect?
    /// The font the app reported for that word, to measure where a word just committed ends.
    private var wordFont: NSFont?
    /// Whether the app itself said where that word ends, rather than it being estimated.
    private var wordEndReported = false
    /// How many UTF-16 units of that word are on its first line, when it wraps.
    private var wordFirstLine: Int?

    /// This client's fixed-mode session and keys while `Runtime.mode` is a fixed mode: made for
    /// the mode in force, and made again when the mode or a setting changed (the one before
    /// commits what it was composing).
    private var fixed: (coordinator: FixedModeCoordinator, mode: Mode, generation: Int)?
    /// Whether this text field held what a fixed session typed (`FixedSession.held`), for the
    /// next mode's session; before anything showed it here, what its app showed last time.
    private var fixedHeld: Bool?
    /// Per app, whether it held what a fixed session typed, kept across launches: a terminal is
    /// known as one before a word long enough to show it (Orca's gives one letter back).
    private static let heldByApp = "fixedHeldByApp"
    /// Where a fixed mode's readings list went when it opened, asked before the ⌥ wrote anything,
    /// kept while it is open and for the learned mark after it: asked right after a write, Orca
    /// answered its window's top left now and then (the caret not yet where the text went in).
    private var fixedStripPlace: NSRect?

    /// The mode about to show under the caret of a text field just entered (`showModeOnEntering`).
    private var enteredIndicator: DispatchWorkItem?

    /// The mode every controller follows (`Runtime.mode`); its fixed language, if it is a fixed mode.
    @MainActor private var fixedLanguage: FixedLanguage? { Runtime.shared.mode.fixedLanguage }

    /// The coordinator for the fixed mode in force, after settling what the mode before was doing.
    @MainActor private func coordinator(_ language: FixedLanguage, client: IMKTextInput) -> FixedModeCoordinator {
        let runtime = Runtime.shared
        if let fixed, fixed.mode == runtime.mode, fixed.generation == runtime.generation { return fixed.coordinator }
        settleOnModeChange(client: client)
        let made = runtime.makeCoordinator(language, app: client.bundleIdentifier())
        made.session.heldBefore = made.session.isTerminal ? false : fixedHeld
            ?? client.bundleIdentifier().flatMap { (UserDefaults.standard.dictionary(forKey: Self.heldByApp) as? [String: Bool])?[$0] }
        fixed = (made, runtime.mode, runtime.generation)
        return made
    }

    /// What a fixed session showed of its app holding the text, for this text field and the app.
    @MainActor private func noteHeld(_ session: FixedSession, app: String?) {
        guard let held = session.held ?? session.heldBefore else { return }
        fixedHeld = held
        guard let app else { return }
        var known = UserDefaults.standard.dictionary(forKey: Self.heldByApp) as? [String: Bool] ?? [:]
        guard known[app] != held else { return }
        known[app] = held
        UserDefaults.standard.set(known, forKey: Self.heldByApp)
    }

    /// The mode changed under this text field: whatever the old mode was composing goes in, its
    /// readings list closes, and the automatic session forgets its context (the run, the previous
    /// word's language, the flip window), as it does for a new text field.
    @MainActor private func settleOnModeChange(client: IMKTextInput) {
        if let fixed {
            fixed.coordinator.otherKey()
            fixed.coordinator.session.commit(client: textClient(client))
            fixedHeld = fixed.coordinator.session.held ?? fixed.coordinator.session.heldBefore
            self.fixed = nil
        }
        if let current, current.generation == Runtime.shared.generation {
            current.session.commitForNewContext(client: textClient(client))
        }
        StripHUD.hide(force: true)
    }

    /// What this text field types while paused (the pause key), nil when it isn't paused, for the
    /// menu bar item. Doesn't build a session.
    @MainActor var pausedLanguage: FixedLanguage? {
        guard let current, current.generation == Runtime.shared.generation, current.session.paused else { return nil }
        return current.session.pausedLanguage
    }

    /// This client's session, rebuilt (after committing what was being typed) when a setting changed.
    @MainActor private var session: InputSession {
        let runtime = Runtime.shared
        if let current, current.generation == runtime.generation { return current.session }
        let fresh = runtime.makeSession()
        if let old = current?.session {
            old.commit(client: client().map { old.cased(IMKClient($0 as IMKTextInput, marks: self)) })
            old.saveConverter(unless: runtime.converter, discarded: runtime.discardedConverters)
            fresh.activate(app: old.app)
            // Vim is still in the mode it last reported: it says nothing again until the next change.
            if let mode = old.vimSignal { fresh.vimChanged(to: mode, client: nil) }
        }
        current = (fresh, runtime.generation)
        return fresh
    }

    private enum KeyCode {
        static let delete: UInt16 = 51
        static let escape: UInt16 = 53
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
        static let f6: UInt16 = 97
        static let f7: UInt16 = 98
        static let rightOption: UInt16 = 61
        static let leftCommand: UInt16 = 55
        static let rightCommand: UInt16 = 54
        static let rightShift: UInt16 = 60
        static let space: UInt16 = 49
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        let client = sender as? IMKTextInput
        client?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.US")
        let app = client?.bundleIdentifier()
        MainActor.assumeIsolated {
            Runtime.shared.active = self
            session.activate(app: app)
            session.replacements = Runtime.shared.textReplacements
            if let last = Runtime.shared.lastVim { vimChanged(to: last.signal, from: last.app) }
            Runtime.shared.showIndicator() // this text field isn't paused
            let policy = session.policy
            if let client { enterApp(app, mode: policy.mode, client: client) }
            showModeOnEntering(enabled: policy.enabled)
            log.info("activate \(app ?? "?", privacy: .public) enabled=\(policy.enabled) threshold=\(policy.conversionThreshold) switchKeys=\(SwitchKey.allCases.filter(policy.switchKeys.contains).map(\.rawValue).joined(separator: ","), privacy: .public) holdSpace=\(policy.holdSpace) replacements=\(self.session.replacements.count)")
        }
    }

    /// This text field became active: for a moment under its caret, Secure Event Input another app
    /// keeps on (`SecureInputWatch`: Araso gets no keys, so this is where it can say so), else the
    /// mode, with the fixed modes on (off, there is only the automatic mode to tell). Never paused
    /// here: `activate` resumes. A moment later, since the app doesn't place its caret in time (and
    /// for the last of several activations in a row), and only if the caret is known; the mode only
    /// while nothing is typed or masked yet.
    @MainActor private func showModeOnEntering(enabled: Bool) {
        enteredIndicator?.cancel()
        guard enabled else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, Runtime.shared.active === self, let input: IMKTextInput = self.client() else { return }
                let caret = self.caretRect(input)
                guard Self.plausible(caret), !SecureInputWatch.note(caret: caret) else { return }
                guard Runtime.shared.settings.fixedModes, !self.session.paused, !self.maskedField(input),
                      !PasswordPrompt.isWaiting() else { return }
                let marked = input.markedRange()
                guard marked.location == NSNotFound || marked.length == 0 else { return }
                PauseHUD.show(mode: Runtime.shared.mode, caret: caret, seconds: 2.5)
            }
        }
        enteredIndicator = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    /// A text field of another app than the last one came to the front: Araso goes to the mode
    /// the app names (`AppPolicy.mode`), with the fixed modes on. Within one app the mode stays as
    /// the user left it.
    @MainActor private func enterApp(_ app: String?, mode: AppMode?, client: IMKTextInput) {
        let runtime = Runtime.shared
        guard app != runtime.frontApp else { return }
        runtime.frontApp = app
        guard runtime.settings.fixedModes, let mode else { return }
        let target = mode == .auto ? Mode.auto : runtime.fixedMode
        if target != runtime.mode { switchMode(to: target, client: client) }
    }

    /// Vim changed mode (`Araso --vim`). Taken only when vim runs in this controller's app,
    /// so a signal that arrives while focus moves between apps changes nothing elsewhere; a
    /// signal without its app is taken where Esc goes to the app (isn't a switch key).
    @MainActor func vimChanged(to signal: VimSignal, from app: String?) {
        let session = session
        guard app.map({ $0 == session.app }) ?? !session.policy.switchKeys.contains(.escape) else { return }
        session.vimChanged(to: signal, client: client().map { textClient($0 as IMKTextInput) })
        log.debug("vim \(signal.rawValue, privacy: .public)")
    }

    override func deactivateServer(_ sender: Any!) {
        MainActor.assumeIsolated {
            enteredIndicator?.cancel()
            commitFixed(textInput(sender))
            session.commit(client: textInput(sender).map { textClient($0) })
            StripHUD.hide(force: true)
            Runtime.shared.converter?.save()
        }
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) {
        MainActor.assumeIsolated {
            commitFixed(textInput(sender))
            session.commitForNewContext(client: textInput(sender).map { textClient($0) })
            StripHUD.hide(force: true)
        }
    }

    /// A fixed mode's syllable goes in and its readings list closes (a focus change, the app asking).
    @MainActor private func commitFixed(_ client: IMKTextInput?) {
        guard let fixed else { return }
        fixed.coordinator.otherKey()
        if let client { fixed.coordinator.session.commit(client: textClient(client)) }
        fixed.coordinator.session.forgetRun()
    }

    /// The client to insert into: the sender, or this controller's own client when IMK passes
    /// none (so text being composed is never dropped on a focus change).
    private func textInput(_ sender: Any?) -> IMKTextInput? {
        (sender as? IMKTextInput) ?? client()
    }

    /// The session's view of a client; this controller gives it the system's clause underlines.
    /// The field as the session writes to it: through `cased`, so a word typed with Caps Lock
    /// goes in in capitals wherever the session is handed the field.
    /// `outsideKeyEvent`: for a modifier tap, a menu or a click (`TextClient.outsideKeyEvent`).
    @MainActor private func textClient(_ input: IMKTextInput, outsideKeyEvent: Bool = false) -> TextClient {
        session.cased(IMKClient(input, marks: self, outsideKeyEvent: outsideKeyEvent))
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue | NSEvent.EventTypeMask.flagsChanged.rawValue)
    }

    /// Routes key and modifier events to the session and updates the reading strip. Returns true
    /// for a consumed key; modifier events and keys in masked fields remain available to the app.
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        if let event, event.type == .flagsChanged {
            // Which modifier key and which modifiers are down: no typed text.
            log.debug("flagsChanged key=\(event.keyCode) flags=\(event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue, format: .hex) client=\(sender is IMKTextInput)")
        }
        guard let event, let input = sender as? IMKTextInput else { return false }
        if event.type == .flagsChanged {
            MainActor.assumeIsolated {
                // ⌘ going down: the word being typed goes in before the shortcut, since an app may
                // act on the shortcut without showing it to the input method (Ghostty pastes on ⌘V
                // and deletes on ⌘⌫ itself).
                if event.keyCode == KeyCode.leftCommand || event.keyCode == KeyCode.rightCommand,
                   event.modifierFlags.contains(.command) {
                    if fixedLanguage == nil {
                        if session.commandPressed(client: textClient(input), heldWordOnly: false) {
                            syncStrip(input) // a conversion's candidates went in with it: the strip goes too
                        }
                    } else if let fixed {
                        fixed.coordinator.session.commit(client: textClient(input)) // the syllable, before ⌘V pastes over it
                    }
                }
                pauseTapChanged(event, client: input)
                languageTapChanged(event, client: input)
                switchTapChanged(event, client: input)
                fixedModeTapChanged(event, client: input)
            }
            return false
        }
        guard event.type == .keyDown else {
            log.debug("handle: not a key event from a text client")
            return false
        }
        pauseTapDown = nil // a modifier with a key is a shortcut, not a tap
        fixedTapDown = nil
        languageTapDown = nil
        switchTapDown = nil // ⌥ or ⇧ with a key types a character, not a tap
        if maskedField(input) {
            // A masked password field: the keys go to the app as typed, as when paused.
            log.debug("handle masked passed app=\(input.bundleIdentifier() ?? "?", privacy: .public)")
            return false
        }
        if MainActor.assumeIsolated({ passwordPrompt(input) }) {
            log.debug("handle password prompt passed app=\(input.bundleIdentifier() ?? "?", privacy: .public)")
            return false
        }
        return MainActor.assumeIsolated {
            if Runtime.shared.settings.fixedModes, case .shortcut(let shortcut) = Runtime.shared.settings.fixedModeKey,
               shortcut.matches(keyCode: event.keyCode, modifiers: KeyModifiers(event.modifierFlags)) {
                // Held down, the key repeats: one press, one switch.
                if !event.isARepeat { toggleFixedMode(client: input) }
                hideFromPage(input)
                return true
            }
            let settings = Runtime.shared.settings
            // A Korean/English key of its own: only in a fixed mode; elsewhere it is the app's.
            if let language = fixedLanguage, !settings.pauseKeySwitchesLanguage,
               case .shortcut(let shortcut)? = settings.languageKey,
               shortcut.matches(keyCode: event.keyCode, modifiers: KeyModifiers(event.modifierFlags)) {
                // Held down, the key repeats. A key not put off is kept from a Chromium page here.
                if event.isARepeat || !fixedToggle(language, client: input, outsideKeyEvent: false) { hideFromPage(input) }
                return true
            }
            if case .shortcut(let shortcut) = settings.pauseKey,
               shortcut.matches(keyCode: event.keyCode, modifiers: KeyModifiers(event.modifierFlags)) {
                if event.isARepeat || !pauseKeyPressed(client: input, outsideKeyEvent: false) { hideFromPage(input) }
                return true
            }
            let key = key(for: event)
            if let language = fixedLanguage {
                // A fixed mode: no deciding. ⌥Space and ⇧Esc list the readings as the ⌥ tap does;
                // any other key closes the list (recording the reading left) and types.
                // Vim's own keys, and a text field paused in the automatic mode, as there.
                if session.inVimNormalMode || session.paused {
                    fixed?.coordinator.session.forgetRun() // keys the session doesn't see
                    return false
                }
                let coordinator = coordinator(language, client: input)
                if key == .cycle {
                    fixedSwitchKey(language, client: input, outsideKeyEvent: false)
                    return true
                }
                // The word the readings list was for, read before this key moves the caret past it.
                let switched = coordinator.readings == nil ? nil : CaretWord.word(before: textClient(input))
                let learned = coordinator.otherKey()
                let handled = coordinator.session.handle(key, client: textClient(input))
                noteHeld(coordinator.session, app: input.bundleIdentifier())
                syncFixedStrip(coordinator, client: input, learned: learned.flatMap { learning in switched.map { ($0, learning) } })
                log.debug("handle fixed \(String(describing: key).prefix(while: { $0 != "(" }), privacy: .public) handled=\(handled) \(coordinator.session.evidence, privacy: .public) app=\(input.bundleIdentifier() ?? "?", privacy: .public)")
                return handled
            }
            if fixed != nil { settleOnModeChange(client: input) } // back in the automatic mode
            if session.paused, key == .cycle, !session.inVimNormalMode {
                // On the next turn, as the pause key's: the syllable going in during ⇧Esc would be
                // that key's escape sequence in a Ghostty-based terminal.
                hideFromPage(input)
                DispatchQueue.main.async { [weak self] in self?.switchPausedLanguage(client: input) }
                return true
            }
            noteWordRect(input)
            // The raw field: this `handle` notes Caps Lock for the word first, then applies `cased`.
            let handled = session.handle(key, client: IMKClient(input, marks: self), capsLock: event.modifierFlags.contains(.capsLock))
            // Positions only, never text.
            if let note = session.fixingNote {
                session.fixingNote = nil
                log.notice("\(note, privacy: .public) app=\(self.session.app ?? "?", privacy: .public)")
            }
            syncStrip(input)
            if !handled, key != .shiftLeft, key != .shiftRight, [KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down].contains(event.keyCode) {
                // The app moves the caret after this returns: a ← right after a switch key changed
                // the word just committed marks it there (`caretMoved`).
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let noted = self.session.learned
                    self.session.caretMoved(client: self.textClient(input))
                    // A fix it started, or a switch it only learned (the app's → went into the text
                    // after the word): the strip says so. Not a note the key itself already showed.
                    if self.session.fixing != nil || self.session.learned != noted { self.syncStrip(input) }
                }
            }
            // The settings window's typing test shows how each word was decided; only there.
            if session.app == Bundle.main.bundleIdentifier, let trace = session.lastTrace {
                TypingTrace(trace).post()
            }
            // The kind of key only, never which character: typed text stays out of the log.
            log.debug("handle \(String(describing: key).prefix(while: { $0 != "(" }), privacy: .public) handled=\(handled) app=\(self.session.app ?? "?", privacy: .public)")
            return handled
        }
    }

    /// A terminal is waiting for a password (`PasswordPrompt`): its keys go to the app as typed,
    /// and a switch tap does nothing. Asked by a key, or a switch tap, before it is handled.
    @MainActor private func passwordPrompt(_ input: IMKTextInput) -> Bool {
        guard PasswordPrompt.isWaiting() else {
            if passingPassword {
                passingPassword = false
                log.info("password prompt ended app=\(input.bundleIdentifier() ?? "?", privacy: .public)")
            }
            return false
        }
        if !passingPassword {
            passingPassword = true
            log.info("password prompt: keys pass as typed app=\(input.bundleIdentifier() ?? "?", privacy: .public)")
            // The prompt can start while a word is composing (another tab's sudo): it goes in
            // first, as when pausing, or the app's own insert replaces it. The word just committed
            // can't be switched past the keys after it either, and what comes after the prompt
            // starts a new context (the session doesn't see them).
            commitFixed(input) // a fixed mode's syllable, and its run is over
            let client = textClient(input)
            if !session.commandPressed(client: client, heldWordOnly: false) { session.commitForNewContext(client: client) }
            StripHUD.hide(force: true)
        }
        return true
    }

    /// A masked password field has the focus (`MaskedField`). The system is asked only while
    /// Secure Event Input is on.
    private func maskedField(_ client: IMKTextInput) -> Bool {
        guard IsSecureEventInputEnabled() else { return false }
        let owner = (CGSessionCopyCurrentDictionary() as? [String: Any])?["kCGSSessionSecureInputPID"] as? NSNumber
        return MaskedField.passesKeys(secureInput: true, owner: owner?.int32Value,
                                      frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                      caret: client.selectedRange())
    }

    /// The pause key, a right modifier, pressed and released on its own within a moment: pause
    /// or resume Araso in this text field. The app still gets the modifier's events, as a lone
    /// modifier does nothing.
    @MainActor private func pauseTapChanged(_ event: NSEvent, client: IMKTextInput) {
        guard case .tap(let tap) = Runtime.shared.settings.pauseKey, tapped(event, tap, since: &pauseTapDown) else { return }
        pauseKeyPressed(client: client, outsideKeyEvent: true)
    }

    /// The pause key: pause or resume, or in a fixed mode switch Korean/English when there is no
    /// Korean/English key of its own.
    /// True when a fixed mode's switch kept the key from the page itself (`fixedToggle`).
    @discardableResult
    @MainActor private func pauseKeyPressed(client: IMKTextInput, outsideKeyEvent: Bool) -> Bool {
        if let language = fixedLanguage, Runtime.shared.settings.pauseKeySwitchesLanguage {
            return fixedToggle(language, client: client, outsideKeyEvent: outsideKeyEvent)
        }
        guard outsideKeyEvent else {
            // The word being typed goes in on the next turn, as a fixed mode's ⌘ puts its syllable
            // off (`fixedToggle`): a Ghostty-based terminal (cmux) sends what goes in during a key
            // that isn't a letter as that key's escape sequence (abcd + F18 typed ~).
            hideFromPage(client)
            DispatchQueue.main.async { [weak self] in self?.togglePause(client: client) }
            return true
        }
        togglePause(client: client)
        return false
    }

    /// The fixed modes' own Korean/English key (`Settings.languageKey`) as a modifier tapped on its
    /// own; in the automatic mode it does nothing.
    @MainActor private func languageTapChanged(_ event: NSEvent, client: IMKTextInput) {
        let settings = Runtime.shared.settings
        guard !settings.pauseKeySwitchesLanguage, case .tap(let tap)? = settings.languageKey,
              tapped(event, tap, since: &languageTapDown), let language = fixedLanguage else { return }
        fixedToggle(language, client: client, outsideKeyEvent: true)
    }

    /// `tap` pressed and released on its own within a moment, `down` holding when it went down:
    /// true on the release that completes it.
    @MainActor private func tapped(_ event: NSEvent, _ tap: PauseKey.Tap, since down: inout Date?) -> Bool {
        guard event.keyCode == tap.keyCode else {
            down = nil // another modifier joined in
            return false
        }
        let flag = NSEvent.ModifierFlags(tap)
        if event.modifierFlags.contains(flag) {
            // Only on its own, as for a switch key: a Hyper key's tap is bound to something else.
            let others = event.modifierFlags.intersection([.command, .control, .option, .shift]).subtracting(flag)
            down = others.isEmpty ? Date() : nil
            return false
        }
        guard let pressed = down, Date().timeIntervalSince(pressed) < 0.5 else { return false }
        down = nil
        return true
    }

    /// The fixed mode key (`Settings.fixedModeKey`) as a modifier tapped on its own, as the pause
    /// key. The pause key wins when both are the same.
    @MainActor private func fixedModeTapChanged(_ event: NSEvent, client: IMKTextInput) {
        guard Runtime.shared.settings.fixedModes, case .tap(let tap) = Runtime.shared.settings.fixedModeKey,
              Runtime.shared.settings.pauseKey != .tap(tap),
              tapped(event, tap, since: &fixedTapDown) else { return }
        toggleFixedMode(client: client)
    }

    /// A shortcut Araso took, kept from a Chromium app's page: Chromium hands the page a key the
    /// input method took without composing anything (⌘⇧Space typed a space in Orca's terminal).
    /// Invisible marked text for a moment makes it a composing key there; it goes on the next turn
    /// of the run loop, before the next key.
    @MainActor private func hideFromPage(_ client: IMKTextInput) {
        let marked = client.markedRange()
        guard marked.location == NSNotFound || marked.length == 0 else { return }
        let none = NSRange(location: NSNotFound, length: NSNotFound)
        client.setMarkedText("\u{200B}", selectionRange: NSRange(location: 1, length: 0), replacementRange: none)
        DispatchQueue.main.async {
            client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: none)
        }
    }

    /// Between the automatic mode and the fixed mode used last.
    @MainActor private func toggleFixedMode(client: IMKTextInput) {
        switchMode(to: Runtime.shared.mode == .auto ? Runtime.shared.fixedMode : .auto, client: client)
    }

    /// A fixed mode's ⌘: the syllable being composed goes in, then the other fixed mode, shown
    /// under the caret (or after an open readings list). No word changes; ⌥ turns one.
    /// True when the key was put off to the next turn, kept from the page meanwhile.
    @discardableResult
    @MainActor private func fixedToggle(_ language: FixedLanguage, client: IMKTextInput, outsideKeyEvent: Bool) -> Bool {
        let coordinator = coordinator(language, client: client)
        // Vim's normal mode, or a terminal waiting for a password: nothing is typed into it, so
        // only the mode changes.
        guard !session.inVimNormalMode, !passwordPrompt(client) else {
            switchMode(to: Mode(coordinator.other), client: client)
            return false
        }
        if !outsideKeyEvent {
            // Nothing goes in during the key; the syllable goes in on the next turn, and the key
            // stays composing. Chromium drops text put in during a key when marked text follows it
            // in that key (Claude's app: gksrk + F18 came out gksrk가, the 한 gone). A Ghostty-based
            // terminal (cmux) sends what goes in during a key that isn't a letter as that key's
            // escape sequence (F18 + 호 typed ~).
            hideFromPage(client)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.fixedLanguage == language else { return }
                self.fixedToggle(language, client: client, outsideKeyEvent: true)
            }
            return true
        }
        let evidence = coordinator.session.evidence
        let next = coordinator.toggle(client: textClient(client, outsideKeyEvent: true))
        noteHeld(coordinator.session, app: client.bundleIdentifier())
        // What the session knew: no text.
        log.debug("toggle \(evidence, privacy: .public) app=\(client.bundleIdentifier() ?? "?", privacy: .public)")
        // An open readings list stays open in the next mode, its mode shown there.
        let list = coordinator.handOverList()
        switchMode(to: Mode(next), client: client, shown: list == nil)
        let nextCoordinator = self.coordinator(next, client: client)
        nextCoordinator.takeOver(left: coordinator.left)
        if let list {
            nextCoordinator.takeOverList(list)
            syncFixedStrip(nextCoordinator, client: client)
        }
        return false
    }

    /// A fixed mode's ⌥: the word before the caret in the other script, its readings listed. Where
    /// the app holds the text, a syllable being composed goes in first and the word turns on the
    /// next turn of the run loop (`commitBeforeToggle`): read back in the same turn, the
    /// text hadn't taken it yet (TextEdit, Chromium), and the wrong text was turned or none found.
    @MainActor private func fixedSwitchKey(_ language: FixedLanguage, client: IMKTextInput, outsideKeyEvent: Bool) {
        let coordinator = coordinator(language, client: client)
        if coordinator.commitBeforeToggle(client: textClient(client, outsideKeyEvent: outsideKeyEvent)) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.fixedLanguage == language else { return }
                self.fixedSwitchKey(language, client: client, outsideKeyEvent: true)
            }
            return
        }
        let evidence = coordinator.session.evidence
        if coordinator.readings == nil { fixedStripPlace = caretRect(client) }
        let readings = coordinator.switchKey(client: textClient(client, outsideKeyEvent: outsideKeyEvent))
        syncFixedStrip(coordinator, client: client)
        // How many readings and which one is on screen, what the session knew, and where the list
        // went: no text.
        log.debug("switch fixed readings=\(readings?.texts.count ?? 0) selected=\(readings?.selected ?? -1) \(evidence, privacy: .public) at=\(self.fixedStripPlace?.debugDescription ?? "nil", privacy: .public) app=\(client.bundleIdentifier() ?? "?", privacy: .public)")
    }

    /// Changes the mode for every text field, settles this one and says so under its caret
    /// (unless not `shown`: a readings list there shows it).
    @MainActor func switchMode(to mode: Mode, client: IMKTextInput?, shown: Bool = true) {
        if let client { settleOnModeChange(client: client) }
        // A switch either way resumes a paused text field: paused, keys go through as typed
        // whatever mode the menu bar shows.
        if session.paused { session.togglePause(client: client.map { textClient($0) }) }
        Runtime.shared.setMode(mode)
        if shown { PauseHUD.show(mode: mode, caret: client.map(caretRect) ?? .zero) }
        log.info("mode=\(mode.rawValue, privacy: .public)")
    }

    /// The readings a fixed mode's ⌥ went through, or what the dictionary just learned from
    /// them, under the word; put away otherwise.
    @MainActor private func syncFixedStrip(_ coordinator: FixedModeCoordinator, client: IMKTextInput,
                                           learned: (word: WordBeforeCaret, learning: DictionaryEngine.Learning)? = nil) {
        if let readings = coordinator.readings {
            let place = fixedStripPlace.flatMap { Self.plausible($0) ? $0 : nil } ?? caretRect(client)
            fixedStripPlace = place
            StripHUD.show(readings, mode: coordinator.language, word: place) { [weak self] language in
                guard let self, let input: IMKTextInput = self.client() else { return }
                _ = coordinator.chooseReading(language, client: self.textClient(input, outsideKeyEvent: true)) // a click
                self.syncFixedStrip(coordinator, client: input)
            }
        } else if let learned {
            let language: Language = learned.word.script == .hangul ? .korean : .english
            StripHUD.settle(InputSession.Learned(text: learned.word.text, language: language, learning: learned.learning),
                            word: fixedStripPlace ?? caretRect(client))
            fixedStripPlace = nil
        } else {
            fixedStripPlace = nil
            StripHUD.hide()
        }
    }

    /// A switch key (right ⌥ or right ⇧) pressed and released on its own, within a moment:
    /// switch the word being typed, or the one just committed, to its next reading (as Esc
    /// does). The app still gets the modifier's events, and a lone modifier does nothing there,
    /// so nothing leaks the way an Esc can (Chromium apps see an Esc the input method took and
    /// close their window).
    @MainActor private func switchTapChanged(_ event: NSEvent, client: IMKTextInput) {
        let flag: NSEvent.ModifierFlags
        if case .tap(let tap) = Runtime.shared.settings.pauseKey, tap.keyCode == event.keyCode {
            switchTapDown = nil // the pause key wins where an app chose the same key
            return
        }
        if Runtime.shared.settings.fixedModes, case .tap(let tap) = Runtime.shared.settings.fixedModeKey,
           tap.keyCode == event.keyCode {
            switchTapDown = nil // so does the fixed mode key
            return
        }
        if case .tap(let tap)? = Runtime.shared.settings.languageKey, tap.keyCode == event.keyCode, fixedLanguage != nil {
            switchTapDown = nil // and the Korean/English key in a fixed mode
            return
        }
        switch event.keyCode {
        case KeyCode.rightOption where session.policy.switchKeys.contains(.rightOption): flag = .option
        case KeyCode.rightShift where session.policy.switchKeys.contains(.rightShift): flag = .shift
        default:
            switchTapDown = nil // another modifier joined in, or one that isn't a switch key here
            return
        }
        if event.modifierFlags.contains(flag) {
            // Only on its own: a key remapped as a Hyper key (Karabiner) reports ⌃⌥⇧⌘ at once,
            // and its tap belongs to whatever the user bound it to.
            let others = event.modifierFlags.intersection([.command, .control, .option, .shift]).subtracting(flag)
            switchTapDown = others.isEmpty ? (event.keyCode, Date()) : nil
            if switchTapDown != nil, session.canGuess { startLongPressWave(client) }
            return
        }
        guard let down = switchTapDown, down.key == event.keyCode else { return }
        switchTapDown = nil
        // Held half a second or more on its own, it lists what the word could have been meant as.
        let key: InputSession.Key = Date().timeIntervalSince(down.at) < 0.5 ? .cycle : .guess
        guard !session.inVimNormalMode else { return } // vim's own keys
        // While a terminal waits for a password, the keys pass as typed: a tap before the first of
        // them would change the word, or the one just committed, in front of the prompt. It starts
        // the prompt as a key does: the word goes in, the strip goes away.
        guard !passwordPrompt(client) else { return }
        if let language = fixedLanguage {
            fixedSwitchKey(language, client: client, outsideKeyEvent: true) // a modifier tap
            return
        }
        if session.paused {
            switchPausedLanguage(client: client)
            return
        }
        noteWordRect(client)
        let handled = session.handle(key, client: textClient(client))
        syncStrip(client)
        log.debug("handle switchTap held=\(key == .guess) handled=\(handled) app=\(self.session.app ?? "?", privacy: .public)")
    }

    /// The strip under the word: the candidates while a clause is converted, else the readings a
    /// switch key just went through, put away on any other key unless it made a correction stick:
    /// then the strip says so for a moment. One panel shows them all, so this is the one place
    /// that decides which.
    @MainActor private func syncStrip(_ client: IMKTextInput) {
        if let conversion = session.conversion {
            StripHUD.show(conversion, clause: caretRect(client)) { [weak self] index in
                guard let self, let input: IMKTextInput = self.client() else { return }
                self.session.choose(index, client: self.textClient(input))
                self.syncStrip(input)
            }
        } else if let guesses = session.guesses {
            StripHUD.show(guesses, word: wordRect ?? caretRect(client)) { [weak self] index in
                guard let self, let input: IMKTextInput = self.client() else { return }
                self.session.pickGuess(index, client: self.textClient(input))
                self.syncStrip(input)
            }
        } else if session.fixedSlip != nil {
            StripHUD.note("✦ " + L("Typo fixed"), word: wordRect ?? caretRect(client))
        } else if let readings = session.readings {
            let marked = client.markedRange()
            let typing = marked.location != NSNotFound && marked.length > 0
            StripHUD.show(readings, word: typing ? caretRect(client) : wordRect ?? caretRect(client)) { [weak self] language in
                self?.pick(language)
            }
        } else if let learned = session.learned {
            StripHUD.settle(learned, word: learnedRect(learned) ?? caretRect(client))
        } else {
            StripHUD.hide()
        }
    }

    /// A reading clicked in the strip: picked as its digit would (`InputSession.pickReading`).
    @MainActor private func pick(_ language: Language) {
        guard let input: IMKTextInput = client() else { return }
        noteWordRect(input)
        session.pickReading(language, client: textClient(input))
        syncStrip(input)
    }

    /// Asks where the word being typed is while it is underlined; kept from before a key that
    /// commits it, for the mark that may follow.
    /// The start is the marked text's index 0, through `attributes(forCharacterIndex:)`, the call
    /// the readings list is placed by: `firstRect(forCharacterRange:)` came back as garbage
    /// (1.6e-314) through IMK. TextEdit answers a zero rect for the index just past the word, so
    /// the end is its last letter's place plus one letter's average width. A word the line's end
    /// wraps is measured to where its first line ends, by the last letter still on it.
    @MainActor private func noteWordRect(_ client: IMKTextInput) {
        let marked = client.markedRange()
        guard marked.location != NSNotFound, marked.length > 0 else { return }
        var start = NSRect.zero, end = NSRect.zero, last = NSRect.zero
        let attributes = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &start)
        guard Self.plausible(start) else { return }
        wordFont = (attributes?[NSAttributedString.Key.font] ?? attributes?[NSAttributedString.Key.font.rawValue]) as? NSFont
        _ = client.attributes(forCharacterIndex: marked.length, lineHeightRectangle: &end)
        if marked.length > 1 { _ = client.attributes(forCharacterIndex: marked.length - 1, lineHeightRectangle: &last) }
        // Positions only, never text.
        log.debug("word start \(start.debugDescription, privacy: .public) last \(last.debugDescription, privacy: .public) end \(end.debugDescription, privacy: .public)")
        func onLine(_ rect: NSRect) -> Bool { Self.plausible(rect) && rect.minX > start.minX && abs(rect.midY - start.midY) < 1 }
        let endX: CGFloat
        wordEndReported = onLine(end)
        wordFirstLine = nil
        if marked.length > 1, Self.plausible(last), abs(last.midY - start.midY) >= 1 {
            var index = marked.length - 2, letter = NSRect.zero
            while index >= 1 {
                _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &letter)
                if onLine(letter) { break }
                index -= 1
            }
            wordFirstLine = max(index, 0) + 1
            endX = index >= 1 ? letter.minX + (letter.minX - start.minX) / CGFloat(index) : start.minX + start.height * 0.55
        } else if onLine(end) {
            endX = end.minX
        } else if onLine(last) {
            endX = last.minX + (last.minX - start.minX) / CGFloat(marked.length - 1)
        } else {
            endX = start.minX + CGFloat(marked.length) * start.height * 0.55 // about a letter's width
        }
        wordRect = NSRect(x: start.minX, y: start.minY, width: endX - start.minX, height: start.height)
    }

    /// `firstRect(forCharacterRange:)` as a line-height rect, its origin at the line's bottom: through
    /// IMK it comes with the origin at the top (TextEdit and Notes, for the same marked text as
    /// `attributes(forCharacterIndex:)`'s, 2026-10-29), which put the list over the line itself.
    static func firstRect(_ range: NSRange, in client: IMKTextInput) -> NSRect {
        var actual = NSRange(location: NSNotFound, length: 0)
        var rect = client.firstRect(forCharacterRange: range, actualRange: &actual)
        rect.origin.y -= rect.height
        return rect
    }

    /// The committed word's place for the line under it: from where it started to just before the
    /// caret after it, its own width in the app's font. The end the app reports while it was typed
    /// is only an estimate (TextEdit gives none), and ran past the word into the caret. The
    /// estimate stays when the font is unknown or the measure is far off (a zoomed text view).
    @MainActor private func learnedRect(_ learned: InputSession.Learned) -> NSRect? {
        guard var rect = wordRect else { return nil }
        if let font = wordFont {
            let measured = ceil((learned.text as NSString).size(withAttributes: [.font: font]).width)
            if measured > 0, (rect.width * 0.5...rect.width * 1.5).contains(measured) { rect.size.width = measured }
        }
        return rect
    }

    /// A rect a text client gave that can be a place on screen: finite, line-sized, on a screen.
    static func plausible(_ rect: NSRect) -> Bool {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, (4...400).contains(rect.height),
              rect.width >= 0, rect.width < 10_000 else { return false }
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(rect.origin) }
    }

    /// Pauses or resumes this text field, and says so under the caret.
    @MainActor private func togglePause(client: IMKTextInput?) {
        commitFixed(client) // a fixed mode's syllable, before keys go through as typed
        session.togglePause(client: client.map { textClient($0) })
        StripHUD.hide(force: true)
        let caret = client.map(caretRect) ?? .zero
        if !session.paused, Runtime.shared.settings.fixedModes {
            PauseHUD.show(mode: Runtime.shared.mode, caret: caret) // the mode it is back in, as on a switch
        } else {
            PauseHUD.show(paused: session.paused, language: session.pausedLanguage, mode: Runtime.shared.mode, caret: caret)
        }
        Runtime.shared.showIndicator()
        log.info("paused=\(self.session.paused) language=\(self.session.pausedLanguage.rawValue, privacy: .public) app=\(self.session.app ?? "?", privacy: .public)")
    }

    /// Paused: a switch key switches the language typed, no word changed, and says so under the caret.
    @MainActor private func switchPausedLanguage(client: IMKTextInput) {
        guard session.paused else { return }
        session.switchPausedLanguage(client: textClient(client, outsideKeyEvent: true))
        PauseHUD.show(paused: true, language: session.pausedLanguage, mode: Runtime.shared.mode, caret: caretRect(client))
        Runtime.shared.showIndicator()
        log.info("paused language=\(self.session.pausedLanguage.rawValue, privacy: .public) app=\(self.session.app ?? "?", privacy: .public)")
    }

    /// The caret's line in screen coordinates, or `.zero` when the app doesn't say: where the
    /// underlined word starts while one is being typed, else the caret itself. Index 0 is the
    /// marked text's first letter only while there is marked text; after a commit it is the
    /// start of the text (a word's mark landed at the start of the line).
    private func caretRect(_ client: IMKTextInput) -> NSRect {
        var rect = NSRect.zero
        let selected = client.selectedRange(), marked = client.markedRange()
        // No marked text is NSNotFound in some apps and an empty range in others (TextEdit).
        if marked.location == NSNotFound || marked.length == 0, selected.location != NSNotFound {
            rect = Self.firstRect(NSRange(location: selected.location, length: 0), in: client)
            if Self.plausible(rect) { return rect }
        }
        _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        return rect
    }

    /// Draws the wave under the word a long press is about: the one being typed, else the one just
    /// committed, kept from while it was underlined. It should end where the word does, so the width
    /// is the word's own in the app's font, or what the app's positions give if the app said where
    /// the word ends or the font is fixed-pitch and that is longer (a terminal's cells are wider than
    /// the font's Hangul), and only as far as its first line goes when it wraps. Nothing shows without
    /// a place for the word.
    @MainActor private func startLongPressWave(_ client: IMKTextInput) {
        let marked = client.markedRange()
        let typing = marked.location != NSNotFound && marked.length > 0
        if typing { noteWordRect(client) }
        guard var word = wordRect else { return }
        if typing, word.origin != caretRect(client).origin { return } // measured another word
        var text = typing ? client.attributedSubstring(from: marked)?.string : session.committedWord
        if let count = wordFirstLine, let whole = text as NSString?, whole.length > count { text = whole.substring(to: count) }
        if let font = wordFont, let text {
            let measured = (text as NSString).size(withAttributes: [.font: font]).width
            if measured > 0, (word.width * 0.5...word.width * 1.5).contains(measured) {
                word.size.width = wordEndReported || font.isFixedPitch ? max(word.width, measured) : measured
            }
        }
        // `wordRect` is the last word underlined, and the word just committed may not be it (the last
        // of several fixed, a URL's segment): it has to end by the caret, past no more than a boundary.
        if !typing, wordFirstLine == nil {
            let caret = caretRect(client)
            let gap = caret.minX - word.maxX
            guard abs(caret.midY - word.midY) < word.height / 2, (-word.height / 2...word.height * 2).contains(gap) else { return }
        }
        // The line's bottom is the font's descent under the baseline, the app's underline a little
        // under the baseline, up to 2 points thick; the wave goes just under that.
        let underlineY = wordFont.map { word.minY - $0.descender + $0.underlinePosition } ?? word.minY + 1
        LongPressWave.start(word: word, y: underlineY - 3.5)
    }

    /// Maps a key-down event to a session key, preserving shifted arrows and configured switch
    /// keys. Letters use the chosen layout and Shift alone; other shortcuts become `.other`.
    @MainActor private func key(for event: NSEvent) -> InputSession.Key {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers == .option, !event.modifierFlags.contains(.shift), event.keyCode == KeyCode.space,
           session.policy.switchKeys.contains(.optionSpace) {
            return .cycle // ⌥Space chosen as a switch key
        }
        if modifiers == .control {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "k": return .katakana
            case "j": return .hiragana
            default: return .other
            }
        }
        if !modifiers.isEmpty { return .other }
        if event.keyCode == KeyCode.escape, event.modifierFlags.contains(.shift) {
            // Not chosen: the app's ⇧Esc, after the word goes in as shown.
            return session.policy.switchKeys.contains(.shiftEscape) ? .cycle : .other
        }
        switch event.keyCode {
        case KeyCode.f7: return .katakana
        case KeyCode.f6: return .hiragana
        case KeyCode.delete: return .delete
        case KeyCode.escape: return .escape
        case KeyCode.returnKey, KeyCode.keypadEnter: return .enter
        case KeyCode.left: return event.modifierFlags.contains(.shift) ? .shiftLeft : .left
        case KeyCode.right: return event.modifierFlags.contains(.shift) ? .shiftRight : .right
        case KeyCode.down: return .down
        case KeyCode.up: return .up
        default: break
        }
        // On another English layout the letter comes from the key, not from whatever layout macOS
        // hands the input method: the setting decides. Colemak's ; (on the p key, 2-set's ㅔ) is
        // part of a word too, as is any key romaji's layout has a letter on.
        let layout = LatinLayout.current
        // Caps Lock is left out: the session reads letters as Shift alone types them (`capsLock:`).
        if layout != .qwerty || LatinLayout.romaji != .qwerty, let ch = layout.character(keyCode: event.keyCode,
                                                        shift: event.modifierFlags.contains(.shift),
                                                        capsLock: false),
           ch.isLetter || layout.isLetterSeat(ch) {
            return .letter(ch)
        }
        guard let chars = event.characters, chars.unicodeScalars.count == 1,
              let ch = chars.first, let value = chars.unicodeScalars.first?.value else { return .other }
        if ch.isASCII && ch.isLetter {
            // With Caps Lock on, macOS types capitals, Shift or not: the letter Shift alone gives.
            guard event.modifierFlags.contains(.capsLock) else { return .letter(ch) }
            return .letter(Character(event.modifierFlags.contains(.shift) ? ch.uppercased() : ch.lowercased()))
        }
        if ch == " ", event.modifierFlags.contains(.shift) { return .shiftSpace }
        if (0x20..<0x7F).contains(value) { return .printable(ch) }
        return .other
    }

    // MARK: - Input menu

    /// Araso's part of the input menu, built each time it opens.
    override func menu() -> NSMenu! {
        nonisolated(unsafe) var built: NSMenu?
        MainActor.assumeIsolated { built = buildMenu() }
        return built
    }

    @MainActor private func buildMenu() -> NSMenu {
        do {
            let runtime = Runtime.shared
            let menu = NSMenu()
            /// `enabled: false` leaves the action out: the input menu shows a copy of these items and
            /// enables every one with an action, so only an item without one comes out greyed.
            func add(_ title: String, _ action: Selector?, on: Bool = false, enabled: Bool = true,
                     indent: Int = 0, value: Any? = nil) {
                // The input menu ignores indentationLevel, so the levels are em spaces in the title.
                let item = NSMenuItem(title: String(repeating: "\u{2003}", count: indent) + title,
                                      action: enabled ? action : nil, keyEquivalent: "")
                item.target = self
                item.state = on ? .on : .off
                item.isEnabled = enabled && action != nil
                item.representedObject = value
                menu.addItem(item)
            }
            // Secure Event Input keeping keys from Araso first: nothing below works while it lasts.
            if let secure = SecureInputWatch.refresh() {
                for line in SecureInputWatch.menuLines(secure) { add(line, nil, enabled: false) }
                menu.addItem(.separator())
            }
            // A temporary state of this text field first, then what is switched most, then the app's
            // saved settings: word conversion and, under it, what only matters while it is on. The
            // names are the settings window's, so a choice reads the same in both.
            if runtime.mode == .auto {
                add(runtime.settings.pauseKey == .off ? L("Pause in This Text Field")
                        : L("Pause in This Text Field (%@)", runtime.settings.pauseKey.label),
                    // A session from before a settings change is replaced, unpaused, on the next key.
                    #selector(togglePause(_:)), on: current.map { $0.generation == runtime.generation && $0.session.paused } ?? false)
            } else {
                let key = runtime.settings.fixedLanguageKey
                add(key == .off ? L("Switch Korean/English") : L("Switch Korean/English (%@)", key.label), #selector(fixedToggle(_:)))
                if !runtime.settings.pauseKeySwitchesLanguage {
                    add(runtime.settings.pauseKey == .off ? L("Pause in This Text Field")
                            : L("Pause in This Text Field (%@)", runtime.settings.pauseKey.label),
                        #selector(togglePause(_:)), on: current.map { $0.generation == runtime.generation && $0.session.paused } ?? false)
                }
            }
            menu.addItem(.separator())
            // The mode, for every text field: decided per word, or one language without deciding.
            if runtime.settings.fixedModes {
                for mode in Mode.allCases {
                    add(PauseHUD.label(for: mode), #selector(chooseMode(_:)), on: runtime.mode == mode, value: mode.rawValue)
                }
                menu.addItem(.separator())
            }
            add(L("Japanese Input"), #selector(toggleJapanese(_:)), on: runtime.settings.japanese)
            add(L("Live Conversion"), #selector(toggleLiveConversion(_:)), on: runtime.settings.liveConversion,
                enabled: runtime.japaneseLoaded, indent: 1) // also where only an app has Japanese on
            menu.addItem(.separator())
            if let app = current?.session.app ?? client()?.bundleIdentifier() {
                let policies = AppPolicies.load()
                let policy = policies.policy(for: app)
                let listed = policies.overrides[app] != nil || policies.terminalApps.contains(app)
                add(listed ? L("%@ — App Settings", AppName.of(app)) : L("%@ — Default Settings", AppName.of(app)), nil)
                add(L("Convert Words"), #selector(toggleDisabled(_:)), on: policy.enabled, indent: 1, value: app)
                // Greyed while words aren't converted: they only matter while they are.
                add(L("Conversion: Normal"), #selector(setNormal(_:)),
                    on: policy.conversionThreshold < AppPolicy.strictThreshold, enabled: policy.enabled, indent: 2, value: app)
                add(L("Conversion: Strict"), #selector(setStrict(_:)),
                    on: policy.conversionThreshold >= AppPolicy.strictThreshold, enabled: policy.enabled, indent: 2, value: app)
                add(L("Esc Switches Language"), #selector(toggleEscapeSwitches(_:)), on: policy.switchKeys.contains(.escape),
                    enabled: policy.enabled, indent: 2, value: app)
                add(L("Hold the Word After Space or Punctuation"), #selector(toggleHoldSpace(_:)), on: policy.holdSpace,
                    enabled: policy.enabled, indent: 2, value: app)
                // On or off here whatever the Languages tab says; the item under them is that tab's.
                add(L("Japanese Input in This App"), #selector(toggleAppJapanese(_:)),
                    on: policy.japanese(default: runtime.settings.japanese), enabled: policy.enabled, indent: 2, value: app)
                if listed {
                    add(L("Use Default Settings in This App"), #selector(removeAppEntry(_:)), indent: 1, value: app)
                }
                menu.addItem(.separator())
            }

            menu.addItem(.separator())
            if let keys = runtime.engine.lastLearned {
                add(L("Undo Last Learned (%@)", keys), #selector(undoLastLearned(_:)))
            }
            // What the dictionary decided lately, to tell whether a word went in because of it
            // and forget it on the spot.
            let applied = runtime.engine.recentlyApplied
            if !applied.isEmpty {
                add(L("Changed by the Dictionary"), nil)
                for word in applied {
                    add(L("%@ → %@ · Forget", word.text, word.language.displayName), #selector(forgetApplied(_:)),
                        indent: 1, value: word.keys)
                }
            }
            Updater.shared.refresh()
            if let release = Updater.shared.available {
                add(L("Update to Araso %@…", release.version), #selector(openUpdate(_:)))
            }
            add(L("Try Typing…"), #selector(openTyping(_:)))
            add(L("Dictionary…"), #selector(openLearned(_:)))
            add(L("Araso Settings…"), #selector(openSettings(_:)))
            return menu
        }
    }

    /// IMK hands menu actions a dictionary holding the item (or, on some versions, the item).
    private func menuItem(_ sender: Any?) -> NSMenuItem? {
        (sender as? [String: Any])?[kIMKCommandMenuItemName] as? NSMenuItem ?? sender as? NSMenuItem
    }

    private func appOf(_ sender: Any?) -> String? {
        if let app = menuItem(sender)?.representedObject as? String { return app }
        return MainActor.assumeIsolated { current?.session.app }
    }

    @objc func fixedToggle(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let language = fixedLanguage, let input: IMKTextInput = client() else { return }
            fixedToggle(language, client: input, outsideKeyEvent: true) // the menu
        }
    }

    @objc func chooseMode(_ sender: Any?) {
        guard let raw = menuItem(sender)?.representedObject as? String, let mode = Mode(rawValue: raw) else { return }
        MainActor.assumeIsolated { switchMode(to: mode, client: client() as IMKTextInput?) }
    }

    @objc func toggleJapanese(_ sender: Any?) {
        MainActor.assumeIsolated { Runtime.shared.update { $0.japanese.toggle() } }
    }

    @objc func toggleLiveConversion(_ sender: Any?) {
        MainActor.assumeIsolated { Runtime.shared.update { $0.liveConversion.toggle() } }
    }

    @objc func setStrict(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated { Runtime.shared.updatePolicy(for: app) { $0.conversionThreshold = AppPolicy.strictThreshold } }
    }

    @objc func setNormal(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated { Runtime.shared.updatePolicy(for: app) { $0.conversionThreshold = AppPolicy.standard.conversionThreshold } }
    }

    @objc func toggleEscapeSwitches(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated {
            Runtime.shared.updatePolicy(for: app) {
                if $0.switchKeys.remove(.escape) == nil { $0.switchKeys.insert(.escape) }
            }
        }
    }

    @objc func toggleHoldSpace(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated {
            Runtime.shared.updatePolicy(for: app) { $0.holdSpace.toggle() }
        }
    }

    @objc func toggleAppJapanese(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated {
            let japaneseOn = Runtime.shared.settings.japanese
            // Back to what the Languages tab says: the app follows it again.
            Runtime.shared.updatePolicy(for: app) { $0.japanese = $0.japanese(default: japaneseOn) == japaneseOn ? !japaneseOn : nil }
        }
    }

    @objc func togglePause(_ sender: Any?) {
        MainActor.assumeIsolated { togglePause(client: client() as IMKTextInput?) }
    }

    @objc func toggleDisabled(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated { Runtime.shared.updatePolicy(for: app) { $0.enabled.toggle() } }
    }

    @objc func removeAppEntry(_ sender: Any?) {
        guard let app = appOf(sender) else { return }
        MainActor.assumeIsolated { Runtime.shared.removePolicy(for: app) }
    }

    @objc func forgetApplied(_ sender: Any?) {
        guard let keys = menuItem(sender)?.representedObject as? String else { return }
        MainActor.assumeIsolated { Runtime.shared.forget(keys) }
    }

    @objc func undoLastLearned(_ sender: Any?) {
        MainActor.assumeIsolated { Runtime.shared.undoLastLearned() }
    }

    @objc func openLearned(_ sender: Any?) { SettingsLauncher.open(tab: .learning) }
    @objc func openTyping(_ sender: Any?) { SettingsLauncher.open(tab: .typing) }
    @objc func openSettings(_ sender: Any?) { SettingsLauncher.open(tab: .general) }
    @objc func openUpdate(_ sender: Any?) { SettingsLauncher.open(tab: .about) }
}

/// `TextClient` over the IMK client proxy.
private final class IMKClient: TextClient {
    private let input: IMKTextInput
    /// Where the system's marked-text styles come from (`mark(forStyle:at:)`).
    private weak var marks: IMKInputController?
    let outsideKeyEvent: Bool
    private static let noRange = NSRange(location: NSNotFound, length: 0)

    init(_ input: IMKTextInput, marks: IMKInputController, outsideKeyEvent: Bool = false) {
        self.input = input
        self.marks = marks
        self.outsideKeyEvent = outsideKeyEvent
    }

    func setMarkedText(_ text: String) {
        let length = (text as NSString).length
        input.setMarkedText(Self.marked(text), selectionRange: NSRange(location: length, length: 0), replacementRange: Self.noRange)
    }

    /// Marked text goes to IMK as an NSAttributedString, never a String: given a String, Chromium apps
    /// (the Claude app, Slack, Chrome) got the whole of it selected instead of the caret at its end
    /// that `selectionRange` names, and the Claude app's editor brought that selection back after the
    /// word went in with Space: the caret before the space, the word still underlined (real keys,
    /// 2026-11-17). The app still draws its own underline under it (Notes, 2026-11-18).
    private static func marked(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text)
    }

    func setMarkedText(_ text: String, replacing range: NSRange) {
        let length = (text as NSString).length
        input.setMarkedText(Self.marked(text), selectionRange: NSRange(location: length, length: 0), replacementRange: range)
    }

    /// The selected clause gets the system's selected-converted style (a thick underline) and the
    /// rest of the reading its converted style, each its own clause segment, so the app draws the
    /// boundary ←/→ moves as macOS's Japanese input does.
    func setMarkedText(_ text: String, selectedClause: NSRange, replacing range: NSRange?) {
        let marked = NSMutableAttributedString(string: text)
        let whole = NSRange(location: 0, length: marked.length)
        let selected = NSIntersectionRange(selectedClause, whole)
        if let marks {
            func style(_ style: Int, _ range: NSRange, segment: Int) {
                guard range.length > 0 else { return }
                var attributes = (marks.mark(forStyle: style, at: range) as? [NSAttributedString.Key: Any]) ?? [:]
                attributes[.markedClauseSegment] = segment
                marked.addAttributes(attributes, range: range)
            }
            style(kTSMHiliteConvertedText, whole, segment: 1)
            style(kTSMHiliteSelectedConvertedText, selected, segment: 0)
        }
        input.setMarkedText(marked, selectionRange: NSRange(location: whole.length, length: 0),
                            replacementRange: range ?? Self.noRange)
    }

    func insertText(_ text: String, replacing range: NSRange?) {
        input.insertText(text, replacementRange: range ?? Self.noRange)
    }

    func selectedRange() -> NSRange { input.selectedRange() }
    func markedRange() -> NSRange { input.markedRange() }

    func text(in range: NSRange) -> String? {
        if let text = input.attributedSubstring(from: range)?.string { return text }
        // Notes gives nothing for the empty range at the text's end, which is still known: the line
        // ends there (the word Return just confirmed, fixed from there).
        return range.length == 0 && range.location == input.length() ? "" : nil
    }

    /// The settings window's text view marked at the caret, not where the range named started.
    var marksFromCaret: Bool { true }
    var insertsRightAfterAnInsert: Bool { false }
    var dropsEmptyInserts: Bool { true }
    /// Terminal, real keys (2026-11-05). Other terminals haven't been tried.
    var keysOnlyWhileMarked: Bool { input.bundleIdentifier() == "com.apple.Terminal" }
}

extension NSEvent.ModifierFlags {
    init(_ tap: PauseKey.Tap) {
        switch tap {
        case .rightCommand: self = .command
        case .rightOption: self = .option
        case .rightShift: self = .shift
        case .rightControl: self = .control
        }
    }
}

extension KeyModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}

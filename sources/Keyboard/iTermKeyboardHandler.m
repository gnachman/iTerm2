//
//  iTermKeyboardHandler.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/29/18.
//

#import "iTermKeyboardHandler.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermNSKeyBindingEmulator.h"
#import "NSEvent+iTerm.h"
#import "NSStringITerm.h"

// In issue 2743, it is revealed that in OS 10.9 this sometimes calls -insertText on the
// wrong instance of PTYTextView. We work around the issue by using a global variable to
// track the instance of PTYTextView that is currently handling a key event and rerouting
// calls as needed in -insertText and -doCommandBySelector. Post-refactoring, we now keep
// an instance of iTermKeyboardHandler around which is moderately less yucky.
//
// I don't know if or when this bug was ever fixed so the hack lives on out of fear.
static iTermKeyboardHandler *sCurrentKeyboardHandler;

@implementation iTermKeyboardHandler {
    iTermNSKeyBindingEmulator *_keyBindingEmulator;

    NSEvent *_eventBeingHandled;

    // Was the last pressed key a "repeat" where the key is held down?
    BOOL _keyIsARepeat;

    // When an event is passed to -handleEvent, it may get dispatched to -insertText:replacementRange:
    // or -doCommandBySelector:. If one of these methods processes the input by sending it to the
    // delegate then this will be set to YES to prevent it from being handled twice.
    BOOL _keyPressHandled;

    // This is used by the experimental feature guarded by [iTermAdvancedSettingsModel experimentalKeyHandling] or [iTermAdvancedSettingsModel enableCharacterAccentMenu].
    // Indicates if marked text existed before invoking -handleEvent: for a keypress. If the
    // input method handles the keypress and causes the IME to finish then the keypress must not
    // be passed to the delegate. -insertText:replacementRange: and -doCommandBySelector: need to
    // know if marked text existed prior to -handleEvent so they can avoid passing the event to the
    // delegate in this case.
    BOOL _hadMarkedTextBeforeHandlingKeypressEvent;

    // Set once -doCommandBySelector: has sent _eventBeingHandled after an IME commit. A key bound
    // to several selectors (e.g., Option-Up) calls -doCommandBySelector: once per selector, and
    // the key must only be sent once.
    BOOL _sentKeyHandedBackByInputMethod;

    BOOL _performsTextReplacement;

    // Text passed to -insertText:replacementRange: while handling _eventBeingHandled. When a
    // keystroke ends a composition, the event's characters begin with the committed text, so
    // this lets us avoid sending it a second time. Issue 13279.
    NSMutableString *_textCommittedDuringKeypress;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _keyBindingEmulator = [iTermNSKeyBindingEmulator sharedInstance];
    }
    return self;
}

- (NSDictionary *)dictionaryValue {
    // The handler has no key mapper until its session gives it one, which
    // the session does when it creates its text view. The mapper name is
    // then the empty string, because PTYSession compares this dictionary
    // with the one it saved last to decide whether the terminal values
    // changed, and a missing key would count as a change.
    Class const mapperClass = self.keyMapper.class;
    return @{ @"mapper": mapperClass ? NSStringFromClass(mapperClass) : @"",
              @"mapperConfig": self.keyMapper.keyMapperDictionaryValue ?: @{} };
}

- (nullable NSString *)stringForEventWithoutSideEffects:(NSEvent *)event encoding:(NSStringEncoding)encoding {
    // The data is nil when there is no key mapper (while a session is
    // created, for example). -initWithData:encoding: is declared nonnull; it
    // gives the same empty string for nil as for empty data, in every
    // available encoding.
    NSData *data = [_keyMapper keyMapperDataForPostCocoaEvent:event] ?: [NSData data];
    return [[NSString alloc] initWithData:data encoding:encoding];
}

// I haven't figured out how to test this code automatically, but a few things to try:
// * Repeats in US
// * Repeats in AquaSKK's Hiragana
// * Press L in AquaSKK's Hiragana to enter AquaSKK's ASCII
// * "special" keys, like Enter which go through doCommandBySelector
// * Repeated special keys
- (void)keyDown:(NSEvent *)event inputContext:(nonnull NSTextInputContext *)inputContext {
    DLog(@"PTYTextView keyDown BEGIN %@", event);
    _performsTextReplacement = NO;
    if (![self.delegate keyboardHandler:self shouldHandleKeyDown:event]) {
        return;
    }
    unsigned int modflag = [event it_modifierFlags];
    unsigned short keyCode = [event keyCode];
    _hadMarkedTextBeforeHandlingKeypressEvent = [self hasMarkedText];
    BOOL rightAltPressed = (modflag & NSRightAlternateKeyMask) == NSRightAlternateKeyMask;
    BOOL leftAltPressed = (modflag & NSEventModifierFlagOption) == NSEventModifierFlagOption && !rightAltPressed;

    iTermKeyboardHandlerContext context;
    [self.delegate keyboardHandler:self loadContext:&context forEvent:event];
    
    _keyIsARepeat = [event isARepeat];
    DLog(@"PTYTextView keyDown modflag=%d keycode=%d", modflag, (int)keyCode);
    DLog(@"_hadMarkedTextBeforeHandlingKeypressEvent=%d", (int)_hadMarkedTextBeforeHandlingKeypressEvent);
    DLog(@"hasActionableKeyMappingForEvent=%d", (int)context.hasActionableKeyMapping);
    DLog(@"modFlag & (NSEventModifierFlagNumericPad | NSEventModifierFlagFunction)=%lu", (modflag & (NSEventModifierFlagNumericPad | NSEventModifierFlagFunction)));
    DLog(@"charactersIgnoringModifiers length=%d", (int)[[event charactersIgnoringModifiers] length]);
    DLog(@"delegate optionkey=%d, delegate rightOptionKey=%d", context.leftOptionKey, context.rightOptionKey);
    DLog(@"leftAltPressed && optionKey != NORMAL = %d", (int)(leftAltPressed && context.leftOptionKey != OPT_NORMAL));
    DLog(@"rightAltPressed && rightOptionKey != NORMAL = %d", (int)(rightAltPressed && context.rightOptionKey != OPT_NORMAL));
    DLog(@"isControl=%d", (int)(modflag & NSEventModifierFlagControl));
    DLog(@"keycode is slash=%d, is backslash=%d", (keyCode == 0x2c), (keyCode == 0x2a));
    DLog(@"event is repeated=%d", _keyIsARepeat);

    // discard repeated key events if auto repeat mode (DECARM) is disabled
    if (_keyIsARepeat && !context.autorepeatMode) {
        return;
    }

    // Hide the cursor
    [NSCursor setHiddenUntilMouseMoves:YES];

    NSMutableArray *eventsToHandle = [NSMutableArray array];
    BOOL pointlessly;
    if ([_keyBindingEmulator handlesEvent:event pointlessly:&pointlessly extraEvents:eventsToHandle action:nil]) {
        if (!pointlessly) {
            DLog(@"iTermNSKeyBindingEmulator reports that event is handled, sending to interpretKeyEvents.");
            [self.delegate keyboardHandler:self interpretKeyEvents:@[ event ]];
        } else {
            // There is a keybinding action which is not insertText:
            [self handleKeyDownEvent:event eschewCocoaTextHandling:YES context:context inputContext:inputContext];
        }
        return;
    }
    _performsTextReplacement = [self eventPerformsTextReplacement:event];
    [eventsToHandle addObject:event];
    for (NSEvent *event in eventsToHandle) {
        [self handleKeyDownEvent:event eschewCocoaTextHandling:NO context:context inputContext:inputContext];
    }
}

- (BOOL)eventPerformsTextReplacement:(NSEvent *)event {
    const NSEventModifierFlags mask = (NSEventModifierFlagCommand |
                                       NSEventModifierFlagOption |
                                       NSEventModifierFlagShift |
                                       NSEventModifierFlagControl |
                                       NSEventModifierFlagNumericPad |
                                       NSEventModifierFlagFunction);
    if ((event.it_modifierFlags & mask) != 0) {
        return NO;
    }
    switch (event.keyCode) {
        case kVK_Space:
        case kVK_Return:
        case kVK_Tab:
            return YES;
        default:
            return NO;
    }
}

- (BOOL)performKeyEquivalent:(NSEvent *)event inputContext:(NSTextInputContext *)inputContext {
    DLog(@"event=%@", event);
    if ([_keyMapper keyMapperWantsKeyEquivalent:event]) {
        [self keyDown:event inputContext:inputContext];
        return YES;
    }
    DLog(@"return no");
    return NO;
}

- (void)flagsChanged:(NSEvent *)event {
    [self.delegate keyboardHandler:self sendEventToController:event];
}

#pragma mark - NSTextInputClient

static BOOL iTermKeyboardHandlerShouldSendSelectorHandedBackByInputMethod(SEL aSelector) {
    return (aSelector == @selector(deleteBackward:) ||
            aSelector == @selector(deleteBackwardByDecomposingPreviousCharacter:) ||
            aSelector == @selector(insertNewline:) ||
            aSelector == @selector(insertTab:) ||
            aSelector == @selector(insertBacktab:) ||
            aSelector == @selector(moveLeft:) ||
            aSelector == @selector(moveRight:) ||
            aSelector == @selector(moveUp:) ||
            aSelector == @selector(moveDown:));
}

- (void)doCommandBySelector:(SEL)aSelector {
    DLog(@"doCommandBySelector:%@", NSStringFromSelector(aSelector));
    if (sCurrentKeyboardHandler && self != sCurrentKeyboardHandler) {
        // See comment in -keyDown:
        DLog(@"Rerouting doCommandBySelector from %@ to %@", self, sCurrentKeyboardHandler);
        [sCurrentKeyboardHandler doCommandBySelector:aSelector];
        return;
    }

    // An input method can commit its composition with -insertText:replacementRange: and then
    // hand the keystroke back as a command selector. Unless we send it, the Return, arrow key,
    // etc. that ended the composition is lost. Issue 13030. _keyPressHandled is set only when
    // this keypress committed text, which rules out an IME that consumed the key to edit its
    // composition.
    //
    // We send the event, not the selector. The selector is only used to limit this to keys
    // known to need it, so other bindings (e.g., Ctrl-letters) keep their old behavior.
    if (_keyPressHandled &&
        _hadMarkedTextBeforeHandlingKeypressEvent &&
        ![self hasMarkedText] &&
        _eventBeingHandled &&
        !_sentKeyHandedBackByInputMethod &&
        iTermKeyboardHandlerShouldSendSelectorHandedBackByInputMethod(aSelector)) {
        _sentKeyHandedBackByInputMethod = YES;
        DLog(@"IME committed and handed back %@; sending to delegate", NSStringFromSelector(aSelector));
        [self.delegate keyboardHandler:self
                 sendEventToController:[self eventByRemovingCommittedTextFromEvent:_eventBeingHandled]];
        DLog(@"returning from doCommandBySelector:%@", NSStringFromSelector(aSelector));
        return;
    }

    if ([iTermAdvancedSettingsModel experimentalKeyHandling] || [iTermAdvancedSettingsModel enableCharacterAccentMenu]) {
        // Pass the event to the delegate since doCommandBySelector was called instead of
        // insertText:replacementRange:, unless an IME is in use. An example of when this gets called
        // but we should not pass the event to the delegate is when there is marked text and you press
        // Enter.
        if (![self hasMarkedText] && !_hadMarkedTextBeforeHandlingKeypressEvent && _eventBeingHandled) {
            _keyPressHandled = YES;
            [self.delegate keyboardHandler:self sendEventToController:_eventBeingHandled];
        }
    }
    DLog(@"returning from doCommandBySelector:%@", NSStringFromSelector(aSelector));
}

// TODO: Respect replacementRange
- (void)insertText:(id)aString replacementRange:(NSRange)replacementRange {
    DLog(@"insertText:%@ replacementRange:%@", aString ,NSStringFromRange(replacementRange));
    if ([aString isKindOfClass:[NSAttributedString class]]) {
        aString = [aString string];
    }
    if (sCurrentKeyboardHandler && self != sCurrentKeyboardHandler) {
        // See comment in -keyDown:
        DLog(@"Rerouting insertText from %@ to %@", self, sCurrentKeyboardHandler);
        [sCurrentKeyboardHandler insertText:aString
                           replacementRange:replacementRange];
        return;
    }

    if (_eventBeingHandled) {
        // Record the text as the IME produced it, before any substitutions below, so it can be
        // matched against the event's characters.
        [_textCommittedDuringKeypress appendString:aString];
    }

    // Yen-to-backslash substitution. Tortured history, summarized here for
    // anyone who has to touch this next. Relevant issues: 4778, 6699, 12828.
    //
    // Background: JIS (Japanese) keyboards replace the backslash key with ¥.
    // Shells, programming, and file paths all use \, so JIS users have long
    // expected ¥ input to behave like \. iTerm (even pre-iTerm2) obliged.
    //
    // Cases we care about, and the desired behavior:
    // 1. Bare ¥ key on JIS, no IME active
    //    Send \
    //    Issue 4778
    //
    // 2. ⌥+¥ key on JIS, Option=Esc+ or Meta
    //    Send ESC+\ or M-\
    //    Issue 4778
    //
    // 3. A key remapped by the layout to emit ¥ (non-JIS keyCode), no IME
    //    Send \
    //    Original 2.1.4 behavior
    //
    // 4. ⌥+that remapped key, Option=Esc+
    //    Send ESC+\
    //
    // 5. ¥ key routed through an IME that maps it to some other character (Katakana (Google) commits ー)
    //    Send whatever the IME committed, not \
    //    Issue 6699
    //
    // 6. ¥ key routed through an IME in ASCII / pass-through that commits ¥
    //    Send \
    //    Case 1, with an IME in the way
    //
    // 7. ⌥Y on US/British/German layouts (Cocoa's layout maps this combo to ¥ as an accented-char shortcut)
    //    Send ¥
    //    Issue 12828
    //
    // 8. ¥ inserted from Character Viewer/ Show Emoji & Symbols/text replacement/TouchBar button
    //    Send ¥
    //    Issue 12828
    //
    // Event flow (terminal input path):
    //
    //   keystroke
    //      │
    //      ▼
    //   [PTYTextView keyDown:]
    //      │
    //      ▼
    //   [iTermKeyboardHandler keyDown:inputContext:]
    //      │
    //      ├─▶ (A) bypass Cocoa — hasActionableKeyMapping or keyMapperShouldBypassPreCocoaForEvent,
    //      │        e.g. when Option=Esc+/Meta pre-empts text input
    //      │              │
    //      │              ▼
    //      │       [PTYTextView keyboardHandler:sendEventToController:]
    //      │              │
    //      │              ▼
    //      │       [PTYSession keyDown:] → -regularKeyDown:
    //      │              │
    //      │              ▼
    //      │       [iTermStandardKeyMapper keyMapperDataForPostCocoaEvent:]
    //      │              │
    //      │              ▼
    //      │          -postCocoaData
    //      │              │
    //      │              ▼
    //      │          -dataForOptionModifiedKeypress
    //      │              │
    //      │              ▼
    //      │          -dataWhenOptionPressed        Cases 2 and 4 ¥ to \ substitution happens here
    //      │              │
    //      │              ▼
    //      │          [PTYSession writeLatin1EncodedData:...]
    //      │
    //      └─▶ (B) Let Cocoa and/or the IME process
    //              │
    //              ▼
    //          [NSTextInputContext handleEvent:]
    //              │
    //              ▼
    //          IME (or pass-through)                Character Viewer, text replacement,
    //              │                                TouchBar button, etc. _eventBeingHandled = nil
    //              │                                       │
    //              ▼                                       ▼
    //          [iTermKeyboardHandler insertText:replacementRange:] Cases 1, 3, 5, 6, 7, 8
    //              │                                               ¥ to \ substitution happens here
    //              │                                               when _eventBeingHandled is ¥
    //              ▼
    //          [PTYTextView keyboardHandler:insertText:]
    //              │
    //              ▼
    //          [PTYSession insertText:]
    //              │
    //              ▼
    //          [PTYSession writeTask:]
    if ([aString containsString:@"¥"] &&
        _eventBeingHandled.type == NSEventTypeKeyDown &&
        [_eventBeingHandled.charactersIgnoringModifiers isEqualToString:@"¥"]) {
        aString = [aString stringByReplacingOccurrencesOfString:@"¥" withString:@"\\"];
    }

    DLog(@"PTYTextView insertText:%@", aString);
    if ([self isPeriodSubstitution:aString replacementRange:replacementRange]) {
        // macOS’s “Add period with double-space” asks to replace the space before the cursor
        // with “. ” when you press space again. In vim the period repeats the last command. The
        // app sets NSAutomaticPeriodSubstitutionEnabled to NO, but that doesn't always reach
        // NSSpellChecker (for example, with a custom user defaults suite), so type the space the
        // user pressed instead. Issue 13123.
        DLog(@"Ignoring period substitution; inserting a space");
        aString = @" ";
        replacementRange = NSMakeRange(NSNotFound, 0);
    } else if (replacementRange.length > 0 && replacementRange.location != NSNotFound) {
        DLog(@"Replacement range has length %@", @(replacementRange.length));
        const NSInteger count = [self.delegate keyboardHandler:self
                            numberOfCharactersToReplaceInRange:replacementRange];
        DLog(@"Backspace over %@ characters", @(count));
        [self sendBackspaces:count];
    } else if (replacementRange.location == NSNotFound && !_eventBeingHandled) {
        // Text inserted outside of a keypress, such as by Voice Control, may be meant to replace
        // text that an accessibility client selected.
        NSInteger count = 0;
        if (![self.delegate keyboardHandler:self shouldInsertTextReplacingSelectedCharacters:&count]) {
            DLog(@"Delegate says to drop insertion of %@", aString);
            return;
        }
        DLog(@"Backspace over %@ selected characters", @(count));
        [self sendBackspaces:count];
    }
    aString = [_keyMapper transformedTextToInsert:aString];
    [self.delegate keyboardHandler:self insertText:aString];
    if ([aString length] > 0) {
        _keyPressHandled = YES;
    }
}

// When a keystroke ends a composition, the event's characters are the committed text followed by
// the key's own characters. For example, a dead key followed by Return has characters "~\r", and
// the "~" was already sent by -insertText:replacementRange:. Returns an event with the committed
// text removed, or the original event if its characters don't begin with the committed text.
// Issue 13279.
- (NSEvent *)eventByRemovingCommittedTextFromEvent:(NSEvent *)event {
    NSString *const committed = _textCommittedDuringKeypress;
    NSString *const characters = event.characters;
    if (committed.length == 0 ||
        characters.length <= committed.length ||
        ![characters hasPrefix:committed]) {
        DLog(@"Not removing committed text %@ from characters %@", committed, characters);
        return event;
    }
    NSString *const remainder = [characters substringFromIndex:committed.length];
    DLog(@"Removing committed text %@ from characters %@, leaving %@", committed, characters, remainder);
    NSEvent *const modified = [NSEvent keyEventWithType:event.type
                                               location:event.locationInWindow
                                          modifierFlags:event.modifierFlags
                                              timestamp:event.timestamp
                                           windowNumber:event.windowNumber
                                                context:nil
                                             characters:remainder
                            charactersIgnoringModifiers:event.charactersIgnoringModifiers
                                              isARepeat:event.isARepeat
                                                keyCode:event.keyCode];
    if (!modified) {
        return event;
    }
    // iTermApplication attaches these to the original event. Key mappers that report modifiers,
    // such as CSI u and kitty, need them.
    modified.it_functionModifierPressed = event.it_functionModifierPressed;
    modified.it_functionModifierPreviouslyPressed = event.it_functionModifierPreviouslyPressed;
    return modified;
}

- (BOOL)hasMarkedText {
    return [self.delegate keyboardHandlerMarkedTextRange:self].length > 0;
}

// Double-space period substitution replaces the one space before the cursor with “. ” while the
// text input system handles a press of the space bar. Text inserted outside a keypress, such as by
// dictation, and an input method committing marked text are not doing that.
- (BOOL)isPeriodSubstitution:(NSString *)string replacementRange:(NSRange)replacementRange {
    return (_eventBeingHandled.type == NSEventTypeKeyDown &&
            [_eventBeingHandled.characters isEqualToString:@" "] &&
            [string isEqualToString:@". "] &&
            replacementRange.location != NSNotFound &&
            replacementRange.length == 1 &&
            ![self hasMarkedText]);
}

// Deletes text that was already sent so that the text being inserted replaces it. The backspaces
// are sent directly rather than through -doCommandBySelector:, which drops the command unless
// experimental key handling or the accent menu is on. Otherwise the new text, such as a Voice
// Control correction, would be appended after the old text.
- (void)sendBackspaces:(NSInteger)count {
    if (count <= 0) {
        return;
    }
    NSEvent *deleteEvent = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                            location:NSZeroPoint
                                       modifierFlags:0
                                           timestamp:0
                                        windowNumber:[self.delegate keyboardHandlerWindowNumber:self]
                                             context:nil
                                          characters:[NSString stringWithLongCharacter:127]
                         charactersIgnoringModifiers:[NSString stringWithLongCharacter:127]
                                           isARepeat:NO
                                             keyCode:kVK_Delete];
    for (NSInteger i = 0; i < count; i++) {
        [self.delegate keyboardHandler:self sendEventToController:deleteEvent];
    }
}

#pragma mark - Private

- (BOOL)shouldSendEventToController:(NSEvent *)event
                            context:(iTermKeyboardHandlerContext)context {
    if (_hadMarkedTextBeforeHandlingKeypressEvent) {
        DLog(@"_hadMarkedTextBeforeHandlingKeypressEvent=YES");
        return NO;
    }

    if (context.hasActionableKeyMapping) {
        // Delegate will do something useful
        DLog(@"context.hasActionableKeyMapping");
        return YES;
    }

    if (context.hasBypassKeyMapping) {
        // The keystroke is bound to "Bypass Terminal". Never route it to the
        // controller: that path consumes it as a no-op and the event never
        // reaches Cocoa. We want macOS to handle it normally, so return NO even
        // for function/arrow/numeric-keypad keys that keyMapperShouldBypassPreCocoa
        // would otherwise send pre-Cocoa to the delegate. Issue 12884.
        DLog(@"context.hasBypassKeyMapping");
        return NO;
    }

    return [_keyMapper keyMapperShouldBypassPreCocoaForEvent:event];
}

- (NSString *)currentKeyboardSourceID {
    TISInputSourceRef source = NULL;
    source = TISCopyCurrentKeyboardInputSource();
    NSString *keyboardID = [(__bridge NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceID) copy];
    CFRelease(source);
    return keyboardID;
}

- (BOOL)performCheckingIfKeyboardChanges:(void (^)(void))block {
    NSString *keyboardBefore = [self currentKeyboardSourceID];
    block();
    // If our keyboard changed from this we just assume an input method
    // grabbed it and do nothing.
    if (keyboardBefore && ![keyboardBefore isEqualToString:self.currentKeyboardSourceID]) {
        return YES;
    }
    return NO;
}

- (void)sendEventToCocoa:(NSEvent *)event inputContext:(NSTextInputContext *)inputContext {
    _eventBeingHandled = event;
    _sentKeyHandedBackByInputMethod = NO;
    _textCommittedDuringKeypress = [NSMutableString string];
    // TODO: Consider going straight to interpretKeyEvents: for repeats. See issue 6052.
    if ([iTermAdvancedSettingsModel experimentalKeyHandling] || [iTermAdvancedSettingsModel enableCharacterAccentMenu]) {
        // This may cause -insertText:replacementRange: or -doCommandBySelector: to be called.
        // These methods have a side-effect of setting _keyPressHandled if they dispatched the event
        // to the delegate. They might not get called: for example, if you hold down certain keys
        // then repeats might be ignored, or the IME might handle it internally (such as when you press
        // "L" in AquaSKK's Hiragana mode to enter ASCII mode. See pull request 279 for more on this.
        DLog(@"Calling handleEvent:%@", event);
        _keyPressHandled = [inputContext handleEvent:event];
    } else {
        DLog(@"Calling interpretKeyEvents:%@", event);
        [self.delegate keyboardHandler:self interpretKeyEvents:@[ event ]];
    }
    if (_eventBeingHandled == event) {
        _eventBeingHandled = nil;
    }
}

- (BOOL)shouldPassPostCocoaEventToDelegate:(NSEvent *)event inputContext:(NSTextInputContext *)inputContext {
    if (_hadMarkedTextBeforeHandlingKeypressEvent) {
        return NO;
    }
    if (_keyPressHandled) {
        return NO;
    }
    if ([self hasMarkedText]) {
        return NO;
    }
    if ([iTermAdvancedSettingsModel experimentalKeyHandling] || [iTermAdvancedSettingsModel enableCharacterAccentMenu]) {
        if (!event.isARepeat) {
            return NO;
        }
    }
    const NSEventModifierFlags mask = (NSEventModifierFlagOption |
                                       NSEventModifierFlagCommand |
                                       NSEventModifierFlagControl);
    if ([inputContext.selectedKeyboardInputSource isEqual:@"com.apple.keylayout.UnicodeHexInput"] &&
        (event.modifierFlags & mask) == NSEventModifierFlagOption &&
        event.charactersIgnoringModifiers.length == 1 &&
        [@"1234567890abcdefABCDEF" containsString:event.charactersIgnoringModifiers]) {
        DLog(@"Hex input");
        return NO;
    }
    return YES;
}

- (BOOL)shouldAllowPreCocoaKeyMappingForEvent:(NSEvent *)event {
    if (_hadMarkedTextBeforeHandlingKeypressEvent) {
        return NO;
    }

    NSString *charactersIgnoringModifiers = [event charactersIgnoringModifiers];
    if ([charactersIgnoringModifiers length] == 0) {
        // Dead key
        return NO;
    }

    return YES;
}

- (void)handleKeyDownEvent:(NSEvent *)event
   eschewCocoaTextHandling:(BOOL)eschewCocoaTextHandling
                   context:(iTermKeyboardHandlerContext)context
              inputContext:(NSTextInputContext *)inputContext {
    const unsigned int modflag = [event it_modifierFlags];
    [_keyMapper keyMapperSetEvent:event];

    // Should we process the event immediately in the delegate?
    if ([self shouldSendEventToController:event context:context]) {
        DLog(@"PTYTextView keyDown: process in delegate");
        [self.delegate keyboardHandler:self sendEventToController:event];
        return;
    }

    DLog(@"Test for command key");

    if (modflag & NSEventModifierFlagCommand) {
        // You pressed cmd+something but it's not handled by the delegate. Going further would
        // send the unmodified key to the terminal which doesn't make sense.
        DLog(@"PTYTextView keyDown You pressed cmd+something");
        return;
    }

    // Control+Key doesn't work right with custom keyboard layouts. Handle ctrl+key here for the
    // standard combinations.
    //
    // Skip this entirely for "Bypass Terminal" bindings: sending a pre-Cocoa string (a control
    // code or keypad sequence) to the terminal is exactly what bypass is meant to prevent. Let the
    // event fall through to Cocoa so macOS handles it normally. Issue 12884.
    if (!context.hasBypassKeyMapping && [self shouldAllowPreCocoaKeyMappingForEvent:event]) {
        // In a tmux -CC pane, hand the keystroke to tmux by name so it encodes it
        // for the pane's own key mode, rather than injecting our own (possibly
        // wrong-format) byte encoding.
        if ([self.delegate keyboardHandler:self sendTmuxControlModeKeyEvent:event]) {
            return;
        }
        NSString *string = [_keyMapper keyMapperStringForPreCocoaEvent:event];
        if (string) {
            const NSRange markedRange = [self.delegate keyboardHandlerMarkedTextRange:self];
            [self insertText:string replacementRange:markedRange];
            return;
        }
    }

    // Let the IME process key events
    _keyPressHandled = NO;
    DLog(@"PTYTextView keyDown send to IME");

    if (eschewCocoaTextHandling) {
        // Go directly to the controller because cocoa will use a key binding action that isn't
        // insertText:.
        [self.delegate keyboardHandler:self
                 sendEventToController:event];
    } else {
        // Normal code path.
        [self handleEventWithCocoa:event
                      inputContext:inputContext];
    }
    DLog(@"PTYTextView keyDown END");
}

- (void)handleEventWithCocoa:(NSEvent *)event
                    inputContext:(NSTextInputContext *)inputContext {
    sCurrentKeyboardHandler = self;
    const BOOL keyboardChanged = [self performCheckingIfKeyboardChanges:^{
        [self sendEventToCocoa:event inputContext:inputContext];
    }];
    sCurrentKeyboardHandler = nil;

    if (keyboardChanged && [iTermAdvancedSettingsModel aquaSKKBugfixEnabled]) {
        // See https://github.com/ghostty-org/ghostty/commit/7a27af8bfce9007e31be10aeafe7a968a66aa0b5#diff-a2fa888dc78c338c8f0e1d250487f2fae439debb3fcf7ff2d1a3ad70616a9fb1
        DLog(@"This event (%@) caused the keyboard to change, so don't process it any more", event);
        return;
    }
    if (event.isARepeat && [iTermAdvancedSettingsModel enableCharacterAccentMenu]) {
        DLog(@"Squelch repeated keypress event %@", event);
        return;
    }
    if ([self shouldPassPostCocoaEventToDelegate:event inputContext:inputContext]) {
        DLog(@"PTYTextView keyDown unhandled (likely repeated) keypress with no IME, send to delegate");
        [self.delegate keyboardHandler:self sendEventToController:event];
    }
}

@end


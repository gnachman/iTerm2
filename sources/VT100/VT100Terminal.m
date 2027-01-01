#import "VT100Terminal.h"

#include "sixel.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermParser.h"
#import "iTermModifierRemapper.h"
#import "iTermPreferences.h"
#import "iTermPromise.h"
#import "iTermTerminfo.h"
#import "iTermURLStore.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSStringITerm.h"
#import "NSURL+iTerm.h"
#import "VT100DCSParser.h"
#import "VT100Output.h"
#import "VT100Parser.h"

#import <apr-1/apr_base64.h>  // for xterm's base64 decoding (paste64)
#include <curses.h>
#include <term.h>

NSString *const kGraphicRenditionBoldKey = @"Bold";
NSString *const kGraphicRenditionBlinkKey = @"Blink";
NSString *const kGraphicRenditionInvisibleKey = @"Invisible";
NSString *const kGraphicRenditionUnderlineKey = @"Underline";
NSString *const kGraphicRenditionStrikethroughKey = @"Strikethrough";
NSString *const kGraphicRenditionUnderlineStyle = @"Underline Style";
NSString *const kGraphicRenditionReversedKey = @"Reversed";
NSString *const kGraphicRenditionFaintKey = @"Faint";
NSString *const kGraphicRenditionItalicKey = @"Italic";
NSString *const kGraphicRenditionForegroundColorCodeKey = @"FG Color/Red";
NSString *const kGraphicRenditionForegroundGreenKey = @"FG Green";
NSString *const kGraphicRenditionForegroundBlueKey = @"FG Blue";
NSString *const kGraphicRenditionForegroundModeKey = @"FG Mode";
NSString *const kGraphicRenditionBackgroundColorCodeKey = @"BG Color/Red";
NSString *const kGraphicRenditionBackgroundGreenKey = @"BG Green";
NSString *const kGraphicRenditionBackgroundBlueKey = @"BG Blue";
NSString *const kGraphicRenditionBackgroundModeKey = @"BG Mode";

NSString *const kGraphicRenditionHasUnderlineColorKey = @"Has underline color";
NSString *const kGraphicRenditionOverlineKey = @"Overline";
NSString *const kGraphicRenditionUnderlineColorCodeKey = @"Underline Color/Red";
NSString *const kGraphicRenditionUnderlineGreenKey = @"Underline Green";
NSString *const kGraphicRenditionUnderlineBlueKey = @"Underline Blue";
NSString *const kGraphicRenditionUnderlineModeKey = @"Underline Mode";

// Dual-mode (light/dark) fg/bg/underline keys. Append-only — older state
// files lacking these keys decode as single-color (boolValue / intValue on
// nil yields NO / 0).
static NSString *const kGraphicRenditionHasDualModeFgKey = @"Has Dual Mode FG";
static NSString *const kGraphicRenditionFgDarkColorCodeKey = @"FG Dark/Red";
static NSString *const kGraphicRenditionFgDarkGreenKey = @"FG Dark Green";
static NSString *const kGraphicRenditionFgDarkBlueKey = @"FG Dark Blue";
static NSString *const kGraphicRenditionFgDarkModeKey = @"FG Dark Mode";
static NSString *const kGraphicRenditionHasDualModeBgKey = @"Has Dual Mode BG";
static NSString *const kGraphicRenditionBgDarkColorCodeKey = @"BG Dark/Red";
static NSString *const kGraphicRenditionBgDarkGreenKey = @"BG Dark Green";
static NSString *const kGraphicRenditionBgDarkBlueKey = @"BG Dark Blue";
static NSString *const kGraphicRenditionBgDarkModeKey = @"BG Dark Mode";
static NSString *const kGraphicRenditionHasDarkUnderlineKey = @"Has Dark Underline";
static NSString *const kGraphicRenditionUnderlineDarkRedKey = @"Underline Dark/Red";
static NSString *const kGraphicRenditionUnderlineDarkGreenKey = @"Underline Dark Green";
static NSString *const kGraphicRenditionUnderlineDarkBlueKey = @"Underline Dark Blue";

NSString *const kSavedCursorPositionKey = @"Position";
NSString *const kSavedCursorCharsetKey = @"Charset";
NSString *const kSavedCursorLineDrawingArrayKey = @"Line Drawing Flags";
NSString *const kSavedCursorGraphicRenditionKey = @"Graphic Rendition";
NSString *const kSavedCursorOriginKey = @"Origin";
NSString *const kSavedCursorWraparoundKey = @"Wraparound";
NSString *const kSavedCursorUnicodeVersion = @"Unicode Version";
NSString *const kSavedCursorProtectedMode = @"Protected Mode";
NSString *const kSavedCursorInvalid = @"Invalid";

NSString *const kTerminalStateTermTypeKey = @"Term Type";
NSString *const kTerminalStateAnswerBackStringKey = @"Answerback String";
NSString *const kTerminalStateStringEncodingKey = @"String Encoding";
NSString *const kTerminalStateCanonicalEncodingKey = @"Canonical String Encoding";
NSString *const kTerminalStateReportFocusKey = @"Report Focus";
NSString *const kTerminalStateReverseVideoKey = @"Reverse Video";
NSString *const kTerminalStateOriginModeKey = @"Origin Mode";
NSString *const kTerminalStateMoreFixKey = @"More-Fix";
NSString *const kTerminalStateWraparoundModeKey = @"Wraparound Mode";
NSString *const kTerminalStateReverseWraparoundModeKey = @"Reverse Wraparound Mode";
NSString *const kTerminalStateIsAnsiKey = @"Is ANSI";
NSString *const kTerminalStateAutorepeatModeKey = @"Autorepeat Mode";
NSString *const kTerminalStateBidiSupportModeKey = @"Bidi Support Mode";
NSString *const kTerminalStateBidiDirectionHintKey = @"Bidi Direction Hint";
NSString *const kTerminalStateInsertModeKey = @"Insert Mode";
NSString *const kTerminalStateLineFeedModeKey = @"Line Feed Mode";
NSString *const kTerminalStateSendReceiveModeKey = @"Send/Receive Mode";
NSString *const kTerminalStateCharsetKey = @"Charset";
NSString *const kTerminalStateMouseModeKey = @"Mouse Mode";
NSString *const kTerminalStatePreviousMouseModeKey = @"Previous Mouse Mode";
NSString *const kTerminalStateMouseFormatKey = @"Mouse Format";
NSString *const kTerminalStateCursorModeKey = @"Cursor Mode";
NSString *const kTerminalStateKeypadModeKey = @"Keypad Mode";
NSString *const kTerminalStatesixelDisplayModeModeKey = @"Sixel Display Mode";
NSString *const kTerminalStateAllowKeypadModeKey = @"Allow Keypad Mode";
NSString *const kTerminalStateAllowPasteBracketing = @"Allow Paste Bracketing";
NSString *const kTerminalStateBracketedPasteModeKey = @"Bracketed Paste Mode";
NSString *const kTerminalStateAnsiModeKey = @"ANSI Mode";
NSString *const kTerminalStateNumLockKey = @"Numlock";
NSString *const kTerminalStateGraphicRenditionKey = @"Graphic Rendition";
NSString *const kTerminalStateMainSavedCursorKey = @"Main Saved Cursor";
NSString *const kTerminalStateAltSavedCursorKey = @"Alt Saved Cursor";
NSString *const kTerminalStateAllowColumnModeKey = @"Allow Column Mode";
NSString *const kTerminalStateColumnModeKey = @"Column Mode";
NSString *const kTerminalStateDisableSMCUPAndRMCUPKey = @"Disable Alt Screen";
NSString *const kTerminalStateSoftAlternateScreenModeKey = @"Soft Alternate Screen Mode";
NSString *const kTerminalStateInCommandKey = @"In Command";
NSString *const kTerminalStateUnicodeVersionStack = @"Unicode Version Stack";
NSString *const kTerminalStateURL_DEPRECATED = @"URL";  // This was stored as an NSURL (which didn't work at all) and getting an URL code from an URL is hard (because it depends on the order of state restoration) and ultimately it's not that important to preserve this bit of state so it has been abandoned.
NSString *const kTerminalStateURLParams_DEPRECATED = @"URL Params";
NSString *const kTerminalStateReportKeyUp = @"Report Key Up";
NSString *const kTerminalStateMetaSendsEscape = @"Meta Sends Escape";
NSString *const kTerminalStateSendModifiers = @"Send Modifiers";
NSString *const kTerminalStateKeyReportingFlags = @"Key Reporting Flags";  // Main screen
NSString *const kTerminalStateAlternateKeyReportingFlags = @"Alternate Key Reporting Flags";
NSString *const kTerminalStateKeyReportingModeStack_Deprecated = @"Key Reporting Mode Stack";  // deprecated
NSString *const kTerminalStateKeyReportingModeStack_Main = @"Main Key Reporting Mode Stack";
NSString *const kTerminalStateKeyReportingModeStack_Alternate = @"Alternate Key Reporting Mode Stack";
NSString *const kTerminalStateResizeNotifications = @"Resize Notifications";
NSString *const kTerminalStateSendUnsolicitedDarkModeDSRNotifications = @"Send Unsolicated Dark Mode DSR Notifications";
NSString *const kTerminalStateSynchronizedUpdates = @"Synchronized Updates";
NSString *const kTerminalStatePreserveScreenOnDECCOLM = @"Preserve Screen On DECCOLM";
NSString *const kTerminalStateSavedColors = @"Saved Colors";  // For XTPUSHCOLORS/XTPOPCOLORS
NSString *const kTerminalStateAlternateScrollMode = @"Alternate Scroll Mode";
NSString *const kTerminalStateSGRStack = @"SGR Stack";
NSString *const kTerminalStateDECSACE = @"DECSACE";
NSString *const kTerminalStateProtectedMode = @"Protected Mode";
NSString *const kTerminalStateBlockIDList = @"Block ID";
NSString *const kTerminalStateLiteralMode = @"Literal Mode";
NSString *const kTerminalStateVTLevel = @"VT Level";

static const size_t VT100TerminalMaxSGRStackEntries = 10;

typedef NS_ENUM(NSUInteger, VT100TerminalCopyMode) {
    VT100TerminalCopyModeNone,
    VT100TerminalCopyModeMonolithic,
    VT100TerminalCopyModeSegmented,
};

@interface VT100Terminal ()
@property(nonatomic, assign) BOOL reverseVideo;
@property(nonatomic, assign) BOOL originMode;
@property(nonatomic, assign) BOOL moreFix;
@property(nonatomic, assign) BOOL isAnsi;
@property(nonatomic, assign) BOOL autorepeatMode;
@property(nonatomic, assign) BOOL bidiSupportMode;
@property(nonatomic, assign) iTermBidiDirection bidiDirectionHint;
@property(nonatomic, assign) int charset;
@property(nonatomic, assign) BOOL allowColumnMode;
@property(nonatomic, assign) BOOL columnMode;  // YES=132 Column, NO=80 Column
@property(nonatomic, assign) BOOL disableSmcupRmcup;
@property(nonatomic, strong) NSURL *url;
@property(nonatomic, strong) NSString *urlParams;

@property(nonatomic, readonly) VT100TerminalCopyMode copyMode;
@property(nonatomic, copy) NSString *uidForCopyMode;  // Applies in segmented modes.
@end

#define NUM_CHARSETS 4

typedef struct {
    VT100GridCoord position;
    int charset;
    BOOL lineDrawing[NUM_CHARSETS];
    VT100GraphicRendition graphicRendition;
    BOOL origin;
    BOOL wraparound;
    NSInteger unicodeVersion;
    VT100TerminalProtectedMode protectedMode;
    BOOL invalid;
} VT100SavedCursor;

typedef enum {
    VT100SGRStackAttributeBold = 1,
    VT100SGRStackAttributeFaint = 2,
    VT100SGRStackAttributeItalicized = 3,
    VT100SGRStackAttributeUnderlined = 4,
    VT100SGRStackAttributeBlink = 5,
    VT100SGRStackAttributeInverse = 7,
    VT100SGRStackAttributeInvisible = 8,
    VT100SGRStackAttributeStrikethrough = 9,
    VT100SGRStackAttributeDoubleUnderline = 21,
    VT100SGRStackAttributeForegroundColor = 30,
    VT100SGRStackAttributeBackgroundColor = 31,
} VT100SGRStackAttribute;

typedef struct {
    VT100GraphicRendition graphicRendition;
    VT100SGRStackAttribute elements[VT100CSIPARAM_MAX];
    int numElements;
} VT100TerminalSGRStackEntry;

@interface VT100Terminal()
@property (nonatomic, strong, readwrite) NSMutableArray<NSNumber *> *sendModifiers;
@property (nonatomic, readwrite) VT100TerminalKeyReportingFlags keyReportingFlags;
@end

@implementation VT100Terminal {
    // In FinalTerm command mode (user is at the prompt typing a command).
    BOOL inCommand_;

    BOOL numLock_;           // YES=ON, NO=OFF, default=YES;

    VT100SavedCursor mainSavedCursor_;
    VT100SavedCursor altSavedCursor_;

    NSMutableArray *_unicodeVersionStack;

    // URL of the current hypertext link (while between OSC 8 marking the start
    // of a link and empty OSC 8 marking the end of a link), or nil if not in a
    // hypertext link.
    iTermURL *_currentURL;

    BOOL _softAlternateScreenMode;
    NSMutableArray<NSNumber *> *_mainKeyReportingModeStack;
    NSMutableArray<NSNumber *> *_alternateKeyReportingModeStack;
    VT100SavedColors *_savedColors;
    // DEC private mode number -> whether it was set, recorded by XTSAVE for XTRESTORE.
    NSMutableDictionary<NSNumber *, NSNumber *> *_xtsavedModes;
    VT100TerminalSGRStackEntry _sgrStack[VT100TerminalMaxSGRStackEntries];
    int _sgrStackSize;
    BOOL _isScreenLike;
    BOOL _receivingMultipartFile;
    BOOL receivingFile_;
    // While receivingFile_ is set, the file is not wanted (the user declined it or the terminal
    // is not trusted), so its payload is dropped instead of being saved or drawn.
    BOOL _discardingFile;

    NSNumber *_currentLiteral;
    iTermEmulationLevel _vtLevel;
    // The highest level the terminal type allows. DECSCL changes _vtLevel but not this, so a
    // program that lowered the level can raise it again, as in xterm, where DECSCL is checked
    // against the configured terminal id rather than the current level.
    iTermEmulationLevel _maxVTLevel;
    // Each screen's flags when its key reporting mode stack is empty. The kitty keyboard
    // protocol requires the main and alternate screens to have independent state. Issue 13204.
    VT100TerminalKeyReportingFlags _mainKeyReportingFlags;
    VT100TerminalKeyReportingFlags _alternateKeyReportingFlags;

    // Connections whose framer output must not start recovery because they were
    // abandoned (F-354, F-459).
    iTermFramerRecoveryRefusals *_framerRecoveryRefusals;

    iTermSSHHookExpectations *_sshHookExpectations;
}

// A file whose payload is being discarded does not count: there is no download to abort.
- (BOOL)receivingFile {
    return receivingFile_ && !_discardingFile;
}

@synthesize graphicRendition = graphicRendition_;

#define DEL  0x7f

// Prevents runaway memory usage
static const int kMaxScreenColumns = 4096;
static const int kMaxScreenRows = 4096;

#pragma mark - Instance methods

- (instancetype)init {
    self = [super init];
    if (self) {
        _output = [[VT100Output alloc] init];
        _encoding = _canonicalEncoding = NSASCIIStringEncoding;
        _parser = [[VT100Parser alloc] init];
        _parser.encoding = _encoding;

        _wraparoundMode = YES;
        _reverseWraparoundMode = NO;
        _autorepeatMode = YES;
        _bidiSupportMode = YES;
        _bidiDirectionHint = iTermBidiDirectionDefault;
        VT100GraphicRenditionInitialize(&graphicRendition_);
        _mouseMode = MOUSE_REPORTING_NONE;
        _previousMouseMode = MOUSE_REPORTING_NORMAL;
        _mouseFormat = MOUSE_FORMAT_XTERM;

        _allowKeypadMode = YES;
        self.allowPasteBracketing = YES;
        _sendModifiers = [@[ @-1, @-1, @-1, @-1, @-1 ] mutableCopy];
        _mainKeyReportingFlags = 0;
        _alternateKeyReportingFlags = 0;
        _mainKeyReportingModeStack = [[NSMutableArray alloc] init];
        _alternateKeyReportingModeStack = [[NSMutableArray alloc] init];
        numLock_ = YES;
        mainSavedCursor_.invalid = YES;
        altSavedCursor_.invalid = YES;
        _unicodeVersionStack = [[NSMutableArray alloc] init];
        _savedColors = [[VT100SavedColors alloc] init];
        _xtsavedModes = [[NSMutableDictionary alloc] init];
        _vtLevel = iTermEmulationLevel500;
        _maxVTLevel = iTermEmulationLevel500;
        [self updateDefaultChar];
    }
    return self;
}

- (void)stopReceivingFile {
    DLog(@"%@", [NSThread callStackSymbols]);
    receivingFile_ = NO;
    _discardingFile = NO;
}

- (void)setEncoding:(NSStringEncoding)encoding {
    [self setEncoding:encoding canonical:YES];
}

- (void)setEncoding:(NSStringEncoding)encoding canonical:(BOOL)canonical {
    self.dirty = YES;
    if (canonical) {
        _canonicalEncoding = encoding;
    }
    _encoding = encoding;
    _parser.encoding = encoding;
}

- (void)setTermType:(NSString *)termtype {
    self.dirty = YES;
    RLog(@"setTermType:%@", termtype);
    _termType = [termtype copy];
    if ([iTermAdvancedSettingsModel convertItalicsToReverseVideoForTmuxBugwardsCompatible]) {
        _isScreenLike = [termtype containsString:@"screen"] || [termtype containsString:@"tmux"];
    } else {
        _isScreenLike = [termtype containsString:@"screen"];
    }

    self.allowKeypadMode = [_termType rangeOfString:@"xterm"].location != NSNotFound;
    _output.termType = _termType;
    if ([termtype isEqualToString:@"VT100"]) {
        _vtLevel = iTermEmulationLevel100;
    } else if ([termtype hasPrefix:@"VT2"]) {
        _vtLevel = iTermEmulationLevel200;
    } else if ([termtype hasPrefix:@"VT3"]) {
        _vtLevel = iTermEmulationLevel300;
    } else if ([termtype hasPrefix:@"VT4"]) {
        _vtLevel = iTermEmulationLevel400;
    } else {
        _vtLevel = iTermEmulationLevel500;
    }
    _maxVTLevel = _vtLevel;
    _output.emulationLevel = _vtLevel;
    RLog(@"Set emulation level to %@ based on termtype %@", @(_vtLevel), termtype);
    self.isAnsi = [_termType rangeOfString:@"ANSI"
                                   options:NSCaseInsensitiveSearch | NSAnchoredSearch ].location !=  NSNotFound;
    [_delegate terminalTypeDidChange];
}

- (void)setAnswerBackString:(NSString *)s {
    self.dirty = YES;
    s = [s stringByExpandingVimSpecialCharacters];
    _answerBackString = [s copy];
}

- (void)setForeground24BitColor:(NSColor *)color {
    self.dirty = YES;
    graphicRendition_.fgColorCode = color.redComponent * 255.0;
    graphicRendition_.fgGreen = color.greenComponent * 255.0;
    graphicRendition_.fgBlue = color.blueComponent * 255.0;
    graphicRendition_.fgColorMode = ColorMode24bit;
    [self updateDefaultChar];
}

- (void)setForegroundColor:(int)fgColorCode alternateSemantics:(BOOL)altsem {
    self.dirty = YES;
    graphicRendition_.fgColorCode = fgColorCode;
    graphicRendition_.fgColorMode = (altsem ? ColorModeAlternate : ColorModeNormal);
    [self updateDefaultChar];
}

- (void)setBackgroundColor:(int)bgColorCode alternateSemantics:(BOOL)altsem {
    self.dirty = YES;
    graphicRendition_.bgColorCode = bgColorCode;
    graphicRendition_.bgColorMode = (altsem ? ColorModeAlternate : ColorModeNormal);
    [self updateDefaultChar];
}

- (void)setSoftAlternateScreenMode:(BOOL)softAlternateScreenMode {
    if (softAlternateScreenMode == _softAlternateScreenMode) {
        return;
    }
    self.dirty = YES;
    _softAlternateScreenMode = softAlternateScreenMode;
    [self.delegate terminalSoftAlternateScreenModeDidChange];
}

- (void)setReverseVideo:(BOOL)reverseVideo {
    self.dirty = YES;
    _reverseVideo = reverseVideo;
}

- (void)setOriginMode:(BOOL)originMode {
    DLog(@"setOriginMode:%@\n%@", @(originMode), [NSThread callStackSymbols]);
    self.dirty = YES;
    _originMode = originMode;
}

- (void)setMoreFix:(BOOL)moreFix {
    self.dirty = YES;
    _moreFix = moreFix;
}

- (void)resetCharset {
    self.charset = 0;
    for (int i = 0; i < NUM_CHARSETS; i++) {
        [_delegate terminalSetCharset:i toLineDrawingMode:NO];
    }
}

- (void)commonReset {
    RLog(@"TERMINAL RESET");
    self.dirty = YES;
    self.cursorMode = NO;
    _reverseVideo = NO;
    _originMode = NO;
    _moreFix = NO;
    self.wraparoundMode = YES;
    self.reverseWraparoundMode = NO;
    self.autorepeatMode = YES;
    self.bidiSupportMode = YES;
    self.bidiDirectionHint = iTermBidiDirectionDefault;
    self.keypadMode = NO;
    self.sixelDisplayMode = NO;
    self.reportKeyUp = NO;
    self.metaSendsEscape = NO;
    self.alternateScrollMode = NO;
    self.synchronizedUpdates = NO;
    self.sendResizeNotifications = NO;
    self.sendUnsolicitedDarkModeDSR = NO;
    self.preserveScreenOnDECCOLM = NO;
    self.insertMode = NO;
    self.lineFeedMode = NO;
    self.sendReceiveMode = NO;
    self.bracketedPasteMode = NO;
    self.charset = 0;
    [self resetGraphicRendition];
    self.mouseMode = MOUSE_REPORTING_NONE;
    self.mouseFormat = MOUSE_FORMAT_XTERM;
    // The setter notifies the delegate when the mode actually changes.
    [_delegate terminalSetUseColumnScrollRegion:NO];
    self.reportFocus = NO;
    [self resetProtectedMode];
    self.allowColumnMode = NO;
    receivingFile_ = NO;
    _discardingFile = NO;
    _copyMode = VT100TerminalCopyModeNone;
    _encoding = _canonicalEncoding;
    _parser.encoding = _canonicalEncoding;
    _vtLevel = iTermEmulationLevel500;
    _output.emulationLevel = _vtLevel;
    [_mainKeyReportingModeStack removeAllObjects];
    [_alternateKeyReportingModeStack removeAllObjects];
    [self resetSavedCursorPositions];
    [_delegate terminalShowPrimaryBuffer];
    self.softAlternateScreenMode = NO;
    _mainKeyReportingFlags = 0;
    _alternateKeyReportingFlags = 0;
    [self resetSendModifiersAndKeyReportingFlags];
    [self.delegate terminalDidChangeSendModifiers];
    [self.delegate terminalDidReset];
}

- (void)resetKeyReportingModeLocally {
    DLog(@"reset key reporting mode locally");
    [self resetSendModifiersAndKeyReportingFlags];
    [self.delegate terminalDidChangeSendModifiers];
    [self.delegate terminalDidResetKeyReportingLocally];
}

// Clears modifyOtherKeys and friends along with the kitty keyboard protocol state. For
// terminal resets only; the escape sequences use -resetAllSendModifiersFromStream.
- (void)resetSendModifiersAndKeyReportingFlags {
    DLog(@"reset send modifiers and key reporting flags");
    for (int i = 0; i < NUM_MODIFIABLE_RESOURCES; i++) {
        _sendModifiers[i] = @-1;
    }
    _mainKeyReportingFlags = 0;
    _alternateKeyReportingFlags = 0;
    self.dirty = YES;
    [_mainKeyReportingModeStack removeAllObjects];
    [_alternateKeyReportingModeStack removeAllObjects];
}

// CSI > m and CSI > n with no parameters. Unlike a terminal reset, these leave the kitty
// keyboard protocol flags and stacks alone. Issue 13138.
- (void)resetAllSendModifiersFromStream {
    DLog(@"reset all send modifiers from stream");
    for (int i = 0; i < NUM_MODIFIABLE_RESOURCES; i++) {
        _sendModifiers[i] = @-1;
    }
    self.dirty = YES;
    [self.delegate terminalDidChangeSendModifiers];
}

- (void)gentleReset {
    [self commonReset];
    [_delegate terminalSetCursorVisible:YES];
}

- (void)resetForReason:(VT100TerminalResetReason)reason {
    RLog(@"Reset for reason %@", @(reason));
    const BOOL userInitiated = (reason == VT100TerminalResetReasonUserRequest);
    const BOOL controlSequence = (reason == VT100TerminalResetReasonControlSequence);
    [self resetAllowingResize:YES
               preservePrompt:userInitiated
                  resetParser:userInitiated
                  preserveSSH:userInitiated || controlSequence
                modifyContent:YES];
    if (userInitiated || controlSequence) {
        [_delegate terminalRemoveProgramStatusRecords];
    }
}

- (iTermSSHHookExpectations *)sshHookExpectations {
    if (!_sshHookExpectations) {
        _sshHookExpectations = [[iTermSSHHookExpectations alloc] init];
    }
    return _sshHookExpectations;
}

- (void)refuseFramerRecoveryForChildrenOfConductorAtDepth:(int)parentDepth
                              abandonedClientUniqueIDs:(NSArray<NSString *> *)clientUniqueIDs {
    if (!_framerRecoveryRefusals) {
        _framerRecoveryRefusals = [[iTermFramerRecoveryRefusals alloc] init];
    }
    [_framerRecoveryRefusals refuseForChildrenOfConductorAtDepth:parentDepth
                                        abandonedClientUniqueIDs:clientUniqueIDs];
    if (self.framerRecoveryMode != VT100TerminalFramerRecoveryModeNone &&
        [_framerRecoveryRefusals isRefusedForChildrenOfConductorAtDepth:self.framerRecoveryParentDepth]) {
        // A recovery for the abandoned connection began before it was abandoned. If it is
        // still recovering, PTYSession refuses to start it, so stop treating its framer
        // output as recovery lines. If it is syncing, the recovered connection is the one
        // being abandoned: its hook is forced off, so don't wait for its recovery boundary
        // (which a stale token could still deliver).
        RLog(@"Abandon framer recovery for children of depth %d in mode %@",
             self.framerRecoveryParentDepth, @(self.framerRecoveryMode));
        self.framerRecoveryMode = VT100TerminalFramerRecoveryModeNone;
        self.framerBoundaryNumber = -1;
    }
}

- (BOOL)framerRecoveryIsRefusedForChildrenOfConductorAtDepth:(int)parentDepth {
    return [_framerRecoveryRefusals isRefusedForChildrenOfConductorAtDepth:parentDepth];
}

- (void)allowFramerRecoveryForHookAsChildOfConductorAtDepth:(int)parentDepth
                                             clientUniqueID:(NSString *)clientUniqueID {
    const BOOL accepted = [_framerRecoveryRefusals shouldAcceptHookAsChildOfConductorAtDepth:parentDepth
                                                                         clientUniqueID:clientUniqueID];
    DLog(@"Allow framer recovery at depth %d for %@: %@", parentDepth, clientUniqueID, @(accepted));
}

- (void)resetForSSH {
    [self resetAllowingResize:NO 
               preservePrompt:YES
                  resetParser:NO
                  preserveSSH:YES
                modifyContent:NO];
}

- (void)resetForRelaunch {
    [self finishResettingParser:YES
                    preserveSSH:NO
                 preservePrompt:NO
                  modifyContent:NO];
}

- (void)setWidth:(int)width
  preserveScreen:(BOOL)preserveScreen
   updateRegions:(BOOL)updateRegions
    moveCursorTo:(VT100GridCoord)newCursorCoord
      completion:(void (^)(void))completion {
    [_delegate terminalSetWidth:width
                 preserveScreen:preserveScreen
                  updateRegions:updateRegions
                   moveCursorTo:newCursorCoord
                     completion:completion];
}

- (void)resetAllowingResize:(BOOL)canResize
             preservePrompt:(BOOL)preservePrompt
                resetParser:(BOOL)resetParser
                preserveSSH:(BOOL)preserveSSH
              modifyContent:(BOOL)modifyContent {
    if (canResize && _columnMode) {
        __weak __typeof(self) weakSelf = self;
        [self setWidth:80
        preserveScreen:NO
        updateRegions:NO
          moveCursorTo:VT100GridCoordMake(-1, -1)
            completion:^{
            [weakSelf finishResettingParser:resetParser
                                preserveSSH:preserveSSH
                             preservePrompt:preservePrompt
                              modifyContent:modifyContent];
        }];
        return;
    }
    [self finishResettingParser:resetParser
                    preserveSSH:preserveSSH
                 preservePrompt:preservePrompt
                  modifyContent:modifyContent];
}

- (void)finishResettingParser:(BOOL)resetParser
                  preserveSSH:(BOOL)preserveSSH
               preservePrompt:(BOOL)preservePrompt
                modifyContent:(BOOL)modifyContent {
    self.columnMode = NO;
    [self commonReset];
    if (resetParser) {
        if (preserveSSH) {
            [_parser resetExceptSSH];
        } else {
            [_parser reset];
        }
    }
    [_delegate terminalResetPreservingPrompt:preservePrompt modifyContent:modifyContent];
}

- (void)resetForTmuxUnpause {
    [self finishResettingParser:YES
                    preserveSSH:YES
                 preservePrompt:NO
                  modifyContent:YES];
}

- (void)setWraparoundMode:(BOOL)mode {
    if (mode != _wraparoundMode) {
        self.dirty = YES;
        _wraparoundMode = mode;
        [_delegate terminalWraparoundModeDidChangeTo:mode];
    }
}

- (void)setReverseWraparoundMode:(BOOL)reverseWraparoundMode {
    self.dirty = YES;
    _reverseWraparoundMode = reverseWraparoundMode;
}

- (void)setIsAnsi:(BOOL)isAnsi {
    self.dirty = YES;
    _isAnsi = isAnsi;
}

- (void)setAutorepeatMode:(BOOL)autorepeatMode {
    self.dirty = YES;
    _autorepeatMode = autorepeatMode;
}

- (void)setSendReceiveMode:(BOOL)sendReceiveMode {
    self.dirty = YES;
    _sendReceiveMode = sendReceiveMode;
}

- (void)setCharset:(int)charset {
    self.dirty = YES;
    _charset = charset;
}

- (void)setCursorMode:(BOOL)cursorMode {
    self.dirty = YES;
    _cursorMode = cursorMode;
    _output.cursorMode = cursorMode;
}

- (void)setMetaSendsEscape:(BOOL)metaSendsEscape {
    self.dirty = YES;
    _metaSendsEscape = metaSendsEscape;
}

- (void)setAlternateScrollMode:(BOOL)alternateScrollMode {
    self.dirty = YES;
    _alternateScrollMode = alternateScrollMode;
}

- (void)setDecsaceRectangleMode:(BOOL)decsaceRectangleMode {
    self.dirty = YES;
    _decsaceRectangleMode = decsaceRectangleMode;
}

- (void)setAllowPasteBracketing:(BOOL)allowPasteBracketing {
    self.dirty = YES;
    _allowPasteBracketing = allowPasteBracketing;
}

- (void)setAllowColumnMode:(BOOL)allowColumnMode {
    self.dirty = YES;
    _allowColumnMode = allowColumnMode;
}

- (void)setColumnMode:(BOOL)columnMode {
    self.dirty = YES;
    _columnMode = columnMode;
}

- (void)setDisableSmcupRmcup:(BOOL)value {
    self.dirty = YES;
    _disableSmcupRmcup = value;
}

- (void)setPreserveScreenOnDECCOLM:(BOOL)preserveScreenOnDECCOLM {
    self.dirty = YES;
    _preserveScreenOnDECCOLM = preserveScreenOnDECCOLM;
}

- (void)setMouseFormat:(MouseFormat)mouseFormat {
    self.dirty = YES;
    _mouseFormat = mouseFormat;
    _output.mouseFormat = mouseFormat;
}

- (void)setKeypadMode:(BOOL)mode {
    [self forceSetKeypadMode:(mode && self.allowKeypadMode)];
}

- (void)forceSetKeypadMode:(BOOL)mode {
    self.dirty = YES;
    _keypadMode = mode;
    _output.keypadMode = _keypadMode;
    [self.delegate terminalApplicationKeypadModeDidChange:mode];
}

- (void)setAllowKeypadMode:(BOOL)allow {
    self.dirty = YES;
    _allowKeypadMode = allow;
    if (!allow) {
        self.keypadMode = NO;
    }
}

- (void)setReportKeyUp:(BOOL)reportKeyUp {
    if (reportKeyUp == _reportKeyUp) {
        return;
    }
    self.dirty = YES;
    _reportKeyUp = reportKeyUp;
    [self.delegate terminalReportKeyUpDidChange:reportKeyUp];
}

- (void)toggleKeyReportingFlag:(VT100TerminalKeyReportingFlags)flag {
    [self setCurrentScreenKeyReportingFlags:self.currentScreenKeyReportingFlags ^ flag];
    [self.delegate terminalKeyReportingFlagsDidChange:NO];
}

- (void)setTmuxMode:(BOOL)tmuxMode {
    if (tmuxMode == _tmuxMode) {
        return;
    }
    _tmuxMode = tmuxMode;
    // keyReportingFlags depends on tmux mode. This is not a write from the data
    // stream, so it says nothing about whether the shell cleaned up after itself.
    [self.delegate terminalKeyReportingFlagsDidChange:NO];
}

- (VT100TerminalKeyReportingFlags)keyReportingFlags {
    if (_tmuxMode) {
        // We never encode keys with the Kitty keyboard protocol for a tmux pane.
        // Either tmux encodes them itself (see -[TmuxGateway serverEncodesAllKeys])
        // or it does not support the protocol. This also covers flags carried in
        // from a restored arrangement or from output parsed before tmux mode was
        // turned on. Issue 13076.
        return 0;
    }
    return self.currentScreenKeyReportingFlags;
}

// The active screen's flags: the top of its stack, or its base value if the stack is empty.
// Unlike keyReportingFlags, this does not account for tmux mode.
- (VT100TerminalKeyReportingFlags)currentScreenKeyReportingFlags {
    NSMutableArray<NSNumber *> *stack = self.currentKeyReportingModeStack;
    if (stack.count) {
        return stack.lastObject.intValue;
    }
    if ([self.delegate terminalIsInAlternateScreenMode]) {
        return _alternateKeyReportingFlags;
    }
    return _mainKeyReportingFlags;
}

// Replaces the top of the active screen's stack, or its base value if the stack is empty.
- (void)setCurrentScreenKeyReportingFlags:(VT100TerminalKeyReportingFlags)flags {
    NSMutableArray<NSNumber *> *stack = self.currentKeyReportingModeStack;
    if (stack.count) {
        [stack removeLastObject];
        [stack addObject:@(flags)];
    } else if ([self.delegate terminalIsInAlternateScreenMode]) {
        _alternateKeyReportingFlags = flags;
    } else {
        _mainKeyReportingFlags = flags;
    }
}

- (NSMutableArray<NSNumber *> *)currentKeyReportingModeStack {
    // The active screen buffer selects its independent key-reporting mode stack, so changing
    // buffers can change keyReportingFlags without mutating either stack.
    if ([self.delegate terminalIsInAlternateScreenMode]) {
        return _alternateKeyReportingModeStack;
    }
    return _mainKeyReportingModeStack;
}

- (void)updateExternalAttributes {
    if (!graphicRendition_.hasUnderlineColor &&
        !graphicRendition_.overline &&
        !graphicRendition_.hasDualModeFg &&
        !graphicRendition_.hasDualModeBg &&
        _currentURL == nil &&
        _currentLiteral == nil &&
        self.currentBlockIDList == nil) {
        _externalAttributes = nil;
        return;
    }
    _externalAttributes = [iTermExternalAttribute attributeHavingUnderlineColor:graphicRendition_.hasUnderlineColor
                                                                 underlineColor:graphicRendition_.underlineColor
                                                                       overline:graphicRendition_.overline
                                                                            url:_currentURL
                                                                    blockIDList:self.currentBlockIDList
                                                                    controlCode:_currentLiteral
                                                             dualModeForeground:VT100GraphicRenditionDualModeFg(&graphicRendition_)
                                                             dualModeBackground:VT100GraphicRenditionDualModeBg(&graphicRendition_)];
}

- (void)setCurrentBlockIDList:(NSString *)currentBlockIDList {
    _currentBlockIDList = [currentBlockIDList copy];
    [self updateExternalAttributes];
}

- (screen_char_t)foregroundColorCode {
    screen_char_t result = { 0 };
    VT100GraphicRenditionUpdateForeground(&graphicRendition_, YES, _protectedMode != VT100TerminalProtectedModeNone, &result);
    return result;
}

- (screen_char_t)backgroundColorCode {
    screen_char_t result = { 0 };
    VT100GraphicRenditionUpdateBackground(&graphicRendition_, YES, &result);
    return result;
}

- (screen_char_t)foregroundColorCodeReal {
    screen_char_t result = { 0 };
    VT100GraphicRenditionUpdateForeground(&graphicRendition_, NO, _protectedMode != VT100TerminalProtectedModeNone, &result);
    return result;
}

- (screen_char_t)backgroundColorCodeReal {
    screen_char_t result = { 0 };
    VT100GraphicRenditionUpdateBackground(&graphicRendition_, NO, &result);
    return result;
}

- (void)setInsertMode:(BOOL)mode {
    if (_insertMode != mode) {
        self.dirty = YES;
        _insertMode = mode;
        [_delegate terminalInsertModeDidChangeTo:mode];
    }
}

- (void)toggleAlternateScreen {
    // The delegate tracks "hard" alternate screen mode, which is what this affects. We only track
    // soft alternate screen mode. No point tracking it in two places.
    const BOOL useAlternateScreenMode = ![self.delegate terminalIsInAlternateScreenMode];
    if (useAlternateScreenMode) {
        [_delegate terminalShowAltBuffer];
    } else {
        [_delegate terminalShowPrimaryBuffer];
    }
    self.softAlternateScreenMode = useAlternateScreenMode;
}

- (void)executeDecSetReset:(VT100Token *)token {
    assert(token->type == VT100CSI_DECSET ||
           token->type == VT100CSI_DECRST);
    BOOL mode = (token->type == VT100CSI_DECSET);

    for (int i = 0; i < token.csi->count; i++) {
        switch (token.csi->p[i]) {
            case -1:
                // This was removed by translating from screen -> xterm for tmux mode.
                break;
            case 1:
                self.cursorMode = mode;
                break;
            case 2:
                // This was never implemented and we don't generally support switching emulation modes.
                // In practice this doesn't seem to provide any benefit to modern users, and it can
                // cause harm. For example, `CSI 2 l` puts the terminal in vt52 mode which is not
                // useful except for maybe legacy systems. Getting this code on a modern system
                // appears to break everything from the user's POV.
                break;
            case 3:  // DECCOLM
                if (self.allowColumnMode) {
                    const BOOL changed = (self.columnMode != mode);
                    self.columnMode = mode;
                    VT100GridCoord coord = VT100GridCoordMake(self.delegate.terminalCursorX,
                                                              self.delegate.terminalCursorY);
                    [self setWidth:(self.columnMode ? 132 : 80)
                    preserveScreen:!changed || self.preserveScreenOnDECCOLM
                     updateRegions:changed
                      moveCursorTo:VT100GridCoordMake(MIN(coord.x, self.delegate.terminalSizeInCells.width),
                                                      coord.y)
                        completion:nil];
                }
                break;
            case 4:
                // Smooth vs jump scrolling. Not supported.
                break;
            case 5:
                self.reverseVideo = mode;
                [_delegate terminalNeedsRedraw];
                break;
            case 6:
                self.originMode = mode;
                [_delegate terminalMoveCursorToX:1 y:1];
                break;
            case 7:
                self.wraparoundMode = mode;
                break;
            case 8:
                self.autorepeatMode = mode;
                break;
            case 9:
                // TODO: This should send mouse x&y on button press.
                break;
            case 12:
                [_delegate terminalSetCursorBlinking:mode];
                break;
            case 20:
                // This used to be the setter for "line mode", but it wasn't used and it's not
                // supported by xterm. Seemed to have something to do with CR vs LF.
                break;
            case 25:
                [_delegate terminalSetCursorVisible:mode];
                break;
            case 40:
                self.allowColumnMode = mode;
                break;
            case 41:
                self.moreFix = mode;
                break;
            case 45:
                self.reverseWraparoundMode = mode;
                break;
            case 66:
                self.keypadMode = mode;
                break;
            case 69:
                if (_vtLevel >= iTermEmulationLevel400) {
                    [_delegate terminalSetUseColumnScrollRegion:mode];
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

                // TODO: 80 - DECSDM
            case 80:
                self.sixelDisplayMode = mode;
                break;

            case 95:  // DECNCSM
                if (_vtLevel >= iTermEmulationLevel500) {
                    self.preserveScreenOnDECCOLM = mode;
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;
            case 1000:
            // case 1001:
            // TODO: MOUSE_REPORTING_HIGHLIGHT not implemented.
            case 1002:
            case 1003:
                if (mode) {
                    self.mouseMode = token.csi->p[i] - 1000;
                } else {
                    self.mouseMode = MOUSE_REPORTING_NONE;
                }
                // The setter notifies the delegate on an actual change; don't
                // fire a second time.
                break;
            case 1004:
                self.reportFocus = mode && [_delegate terminalFocusReportingAllowed];
                break;

            case 1005:
                if (mode) {
                    self.mouseFormat = MOUSE_FORMAT_XTERM_EXT;
                } else {
                    self.mouseFormat = MOUSE_FORMAT_XTERM;
                }
                break;


            case 1006:
                if (mode) {
                    self.mouseFormat = MOUSE_FORMAT_SGR;
                } else {
                    self.mouseFormat = MOUSE_FORMAT_XTERM;
                }
                break;

            case 1007:
                if (!mode || [self.delegate terminalAllowAlternateMouseScroll]) {
                    self.alternateScrollMode = mode;
                }
                break;

            case 1015:
                if (mode) {
                    self.mouseFormat = MOUSE_FORMAT_URXVT;
                } else {
                    self.mouseFormat = MOUSE_FORMAT_XTERM;
                }
                break;

            case 1016:
                if (mode) {
                    self.mouseFormat = MOUSE_FORMAT_SGR_PIXEL;
                } else {
                    self.mouseFormat = MOUSE_FORMAT_XTERM;
                }
                break;

            case 1036:
                self.metaSendsEscape = mode;
                break;

            case 1337:
                self.reportKeyUp = mode;
                break;

            // Here's how xterm behaves:
            //        main -> alt                 alt -> main                     main -> main     alt -> alt
            //      +----------------------------+-------------------------------+----------------+---------------------------+
            //   47 |              switch        |        switch                 | noop           | noop                      |
            // 1047 |              switch        | clear, switch                 | noop           | noop                      |
            // 1049 | save cursor, switch, clear |        switch, restore cursor | restore cursor | save cursor, clear screen |
            case 47:
                // alternate screen buffer mode
                if (!self.disableSmcupRmcup) {
                    if (mode) {
                        const int x = [_delegate terminalCursorX];
                        const int y = [_delegate terminalCursorY];
                        [_delegate terminalShowAltBuffer];
                        [_delegate terminalSetCursorX:x];
                        [_delegate terminalSetCursorY:y];
                    } else {
                        const int x = [_delegate terminalCursorX];
                        const int y = [_delegate terminalCursorY];
                        [_delegate terminalShowPrimaryBuffer];
                        [_delegate terminalSetCursorX:x];
                        [_delegate terminalSetCursorY:y];
                    }
                }
                self.softAlternateScreenMode = mode;
                break;
            case 1047:
                if (!self.disableSmcupRmcup) {
                    if (mode) {
                        const int x = [_delegate terminalCursorX];
                        const int y = [_delegate terminalCursorY];
                        [_delegate terminalShowAltBuffer];
                        [_delegate terminalSetCursorX:x];
                        [_delegate terminalSetCursorY:y];
                    } else {
                        if ([_delegate terminalIsShowingAltBuffer]) {
                            [_delegate terminalClearScreen];
                        }
                        const int x = [_delegate terminalCursorX];
                        const int y = [_delegate terminalCursorY];
                        [_delegate terminalShowPrimaryBuffer];
                        [_delegate terminalSetCursorX:x];
                        [_delegate terminalSetCursorY:y];
                    }
                }
                self.softAlternateScreenMode = mode;
                break;

            case 1048:
                if (!self.disableSmcupRmcup) {  // by analogy to xterm's titeInhibit resource.
                    if (mode) {
                        [self saveCursor];
                    } else {
                        [self restoreCursor];
                    }
                }
                break;

            case 1049:
                // From the xterm release log:
                // Implement new escape sequence, private mode 1049, which combines
                // the switch to/from alternate screen mode with screen clearing and
                // cursor save/restore.  Unlike the existing escape sequence, this
                // clears the alternate screen when switching to it rather than when
                // switching to the normal screen, thus retaining the alternate screen
                // contents for select/paste operations.
                if (!self.disableSmcupRmcup) {
                    if (mode) {
                        [self saveCursor];
                        [_delegate terminalShowAltBuffer];
                        [_delegate terminalClearScreen];
                        [_delegate terminalMoveCursorToX:1 y:1];
                    } else {
                        [_delegate terminalShowPrimaryBuffer];
                        [self restoreCursor];
                    }
                }
                self.softAlternateScreenMode = mode;
                break;

            case 2004:
                // Set bracketed paste mode
                [self setBracketedPasteMode:mode && self.allowPasteBracketing withSideEffects:YES];
                break;

            case 2026:
                // https://github.com/microsoft/terminal/issues/8331
                self.synchronizedUpdates = mode;
                break;

            case 2031:
                // https://github.com/contour-terminal/contour/blob/master/docs/vt-extensions/color-palette-update-notifications.md
                self.sendUnsolicitedDarkModeDSR = mode;
                break;

            case 2048:
                // https://gist.github.com/rockorager/e695fb2924d36b2bcf1fff4a3704bd83
                self.sendResizeNotifications = mode;
                break;
        }
    }
}

- (void)setSendUnsolicitedDarkModeDSR:(BOOL)newValue {
    self.dirty = YES;
    _sendUnsolicitedDarkModeDSR = newValue;
}

- (void)setSendResizeNotifications:(BOOL)sendResizeNotifications {
    self.dirty = YES;
    _sendResizeNotifications = sendResizeNotifications;
}

- (void)setSynchronizedUpdates:(BOOL)synchronizedUpdates {
    self.dirty = YES;
    _synchronizedUpdates = synchronizedUpdates;
    [self.delegate terminalSynchronizedUpdate:synchronizedUpdates];
}

- (void)setProtectedMode:(VT100TerminalProtectedMode)protectedMode {
    if (protectedMode == _protectedMode) {
        return;
    }
    _protectedMode = protectedMode;
    [self updateDefaultChar];
    [self.delegate terminalProtectedModeDidChangeTo:_protectedMode];
}

// EPA turns off protection for new characters without telling the delegate, which keeps ISO
// mode so that erasing still spares the characters SPA protected, as in xterm. A reset must
// tell the delegate even when this side already reads None, or the screen stays in ISO mode
// and every later erase honors protection and fills with spaces.
- (void)resetProtectedMode {
    _protectedMode = VT100TerminalProtectedModeNone;
    [self updateDefaultChar];
    [self.delegate terminalProtectedModeDidChangeTo:VT100TerminalProtectedModeNone];
}

- (void)setLiteralMode:(BOOL)literalMode {
    if (literalMode == _literalMode) {
        return;
    }
    _literalMode = literalMode;
    _parser.literalMode = literalMode;
}

- (void)resetGraphicRendition {
    self.dirty = YES;
    memset(&graphicRendition_, 0, sizeof(graphicRendition_));
    [self updateExternalAttributes];
    [self updateDefaultChar];
}

static int VT100TerminalSaturatingAdd(int a, int b) {
    return (int)MAX((long long)INT_MIN, MIN((long long)INT_MAX, (long long)a + (long long)b));
}

// TODO: Respect DECSACE
- (void)executeDECCARA:(VT100Token *)token {
    if (token.csi->count < 5) {
        return;
    }
    const VT100GridRect rect = [self rectangleInToken:token startingAtIndex:0 defaultRectangle:[self defaultRectangle]];
    if (rect.origin.x < 0 ||
        rect.origin.y < 0 ||
        rect.size.width <= 0 ||
        rect.size.height <= 0) {
        return;
    }
    for (int i = 4; i < token.csi->count; i++) {
        [_delegate terminalSetAttribute:token.csi->p[i] inRect:rect];
    }
}

- (void)executeDECRARA:(VT100Token *)token {
    if (token.csi->count < 5) {
        return;
    }
    const VT100GridRect rect = [self rectangleInToken:token startingAtIndex:0 defaultRectangle:[self defaultRectangle]];
    if (rect.origin.x < 0 ||
        rect.origin.y < 0 ||
        rect.size.width <= 0 ||
        rect.size.height <= 0) {
        return;
    }
    for (int i = 4; i < token.csi->count; i++) {
        [_delegate terminalToggleAttribute:token.csi->p[i] inRect:rect];
    }
}

- (void)executeDECSACE:(VT100Token *)token {
    switch (token.csi->p[0]) {
        case 0:
        case 1:
            self.decsaceRectangleMode = NO;
            break;
        case 2:
            self.decsaceRectangleMode = YES;
            break;
    }
}

- (void)executeDECCRA:(VT100Token *)token {
    const VT100GridRect rect = [self rectangleInToken:token startingAtIndex:0 defaultRectangle:[self defaultRectangle]];
    if (rect.origin.x < 0 ||
        rect.origin.y < 0 ||
        rect.size.width <= 0 ||
        rect.size.height <= 0) {
        return;
    }
    // CSI Pts ; Pls ; Pbs ; Prs ; Pps ; Ptd ; Pld ; Ppd $ v: the destination's top row (p[5])
    // comes before its left column (p[6]).
    VT100GridCoord dest = VT100GridCoordMake(token.csi->p[6] - 1, token.csi->p[5] - 1);
    if (dest.x < 0 || dest.y < 0) {
        return;
    }
    if (self.originMode) {
        // Like the source rectangle (see rectangleInToken:), the destination counts from the
        // margins' top-left corner in origin mode.
        const VT100GridRect scrollRegion = [_delegate terminalScrollRegion];
        dest.x = VT100TerminalSaturatingAdd(dest.x, scrollRegion.origin.x);
        dest.y = VT100TerminalSaturatingAdd(dest.y, scrollRegion.origin.y);
    }
    [_delegate terminalCopyFrom:rect to:dest];
}

- (void)executeDECFRA:(VT100Token *)token {
    // Check the parameter's range before narrowing it, so 65601 is rejected rather than truncated
    // to 65 ('A'). An omitted or zero character fills with spaces, as in xterm.
    const int param = token.csi->count < 1 ? 0 : token.csi->p[0];
    const int code = param <= 0 ? ' ' : param;
    if (code < 32) {
        return;
    }
    if (code > 126 && code < 160) {
        return;
    }
    if (code > 255) {
        return;
    }
    const unichar ch = code;
    const VT100GridRect rect = [self rectangleInToken:token startingAtIndex:1 defaultRectangle:[self defaultRectangle]];
    if (rect.origin.x < 0 ||
        rect.origin.y < 0 ||
        rect.size.width <= 0 ||
        rect.size.height <= 0) {
        return;
    }
    [self.delegate terminalFillRectangle:rect withCharacter:ch];
}

- (void)executeDECERA:(VT100Token *)token {
    const VT100GridRect rect = [self rectangleInToken:token startingAtIndex:0 defaultRectangle:[self defaultRectangle]];
    if (rect.origin.x < 0 ||
        rect.origin.y < 0 ||
        rect.size.width <= 0 ||
        rect.size.height <= 0) {
        return;
    }
    [self.delegate terminalEraseRectangle:rect];
}

- (VT100GridRect)defaultRectangle {
    const VT100GridSize size = [_delegate terminalSizeInCells];
    return VT100GridRectMake(0, 0, size.width, size.height);
}

- (void)updateDefaultChar {
    screen_char_t c = { 0 };
    screen_char_t fg = [self foregroundColorCodeReal];
    screen_char_t bg = [self backgroundColorCodeReal];

    c.code = 0;
    c.complexChar = NO;
    CopyForegroundColor(&c, fg);
    CopyBackgroundColor(&c, bg);

    c.underline = NO;
    c.strikethrough = NO;
    ScreenCharSetUnderlineStyle(&c, VT100UnderlineStyleSingle);
    c.image = 0;
    c.virtualPlaceholder = NO;
    // Erased cells are never protected, even while DECSCA or SPA is in effect.
    c.guarded = NO;
    _defaultChar = c;
    _defaultExternalAttribute = VT100GraphicRenditionEraseExternalAttribute(&graphicRendition_);

    CopyForegroundColor(&c, self.foregroundColorCode);
    CopyBackgroundColor(&c, self.backgroundColorCode);
    _processedDefaultChar = c;
}

- (void)executeSGR:(VT100Token *)token {
    self.dirty = YES;
    assert(token->type == VT100CSI_SGR);
    if (token.csi->count == 0) {
        [self resetGraphicRendition];
    } else {
        int i;
        for (i = 0; i < token.csi->count; ++i) {
            const VT100GraphicRenditionSideEffect sideEffect = VT100GraphicRenditionExecuteSGR(&graphicRendition_,
                                                                                               token.csi,
                                                                                               i);
            switch (sideEffect) {
                case VT100GraphicRenditionSideEffectReset:
                    [self resetGraphicRendition];
                    break;
                case VT100GraphicRenditionSideEffectUpdateExternalAttributes:
                    [self updateExternalAttributes];
                    break;
                case VT100GraphicRenditionSideEffectNone:
                    break;
                case VT100GraphicRenditionSideEffectSkip2:
                    i += 2;
                    break;
                case VT100GraphicRenditionSideEffectSkip4:
                    i += 4;
                    break;
                case VT100GraphicRenditionSideEffectSkip2AndUpdateExternalAttributes:
                    i += 2;
                    [self updateExternalAttributes];
                    break;
                case VT100GraphicRenditionSideEffectSkip4AndUpdateExternalAttributes:
                    i += 4;
                    [self updateExternalAttributes];
                    break;
            }
        }
    }
    [self updateDefaultChar];
}

// See comment on executeXtermSetPalette for details of the control sequence.
- (NSColor *)colorForXtermCCSetPaletteString:(NSString *)argument colorNumberPtr:(int *)numberPtr {
    if ([argument length] == 7) {
        int n, r, g, b;
        int count = 0;
        count += sscanf([[argument substringWithRange:NSMakeRange(0, 1)] UTF8String], "%x", &n);
        if (count == 0) {
            unichar c = [argument characterAtIndex:0];
            n = c - 'a' + 10;
            if (n >= 16 && n <= 22) {
                ++count;
            }
        }
        count += sscanf([[argument substringWithRange:NSMakeRange(1, 2)] UTF8String], "%x", &r);
        count += sscanf([[argument substringWithRange:NSMakeRange(3, 2)] UTF8String], "%x", &g);
        count += sscanf([[argument substringWithRange:NSMakeRange(5, 2)] UTF8String], "%x", &b);
        if (count == 4 &&
            n >= 0 &&
            n <= 22 &&
            r >= 0 &&
            r <= 255 &&
            g >= 0 &&
            g <= 255 &&
            b >= 0 &&
            b <= 255) {
            NSColor *color = [NSColor it_colorInDefaultColorSpaceWithRed:((double)r)/255.0
                                                                   green:((double)g)/255.0
                                                                    blue:((double)b)/255.0
                                                                   alpha:1];
            *numberPtr = n;
            return color;
        }
    }
    return nil;
}

- (void)setMouseMode:(MouseMode)mode {
    // Re-asserting the current mouse mode (which tmux does on every session
    // switch) is a no-op. Skip it so we don't enqueue a redundant heavyweight
    // "mouse mode did change" side effect, which recomputes terminal button
    // frames and can pile up into a multi-second main-thread hang.
    if (_mouseMode == mode) {
        return;
    }
    self.dirty = YES;
    if (_mouseMode != MOUSE_REPORTING_NONE) {
        _previousMouseMode = self.mouseMode;
    }
    _mouseMode = mode;
    [_delegate terminalMouseModeDidChangeTo:_mouseMode];
}

- (void)handleDeviceStatusReportWithToken:(VT100Token *)token withQuestion:(BOOL)withQuestion {
    // Coalescible: every DSR reply below reads either a constant (status, printer,
    // locator, macro space) or mutation-thread-owned, always-current state (the
    // grid cursor for CSI 6 n active-position). None read the main-thread config
    // snapshot, so a pipelined burst of these can share one pause+sync instead of
    // paying one per query. See issue 13035 and -terminalShouldSendCoalescibleReport:.
    if ([_delegate terminalShouldSendCoalescibleReport:NO]) {
        switch (token.csi->p[0]) {
            case 3: // response from VT100 -- Malfunction -- retry
                break;

            case 5: // Command from host -- Please report status
                [_delegate terminalSendReport:[self.output reportStatus]];
                break;

            case 6: { // Command from host -- Please report active position
                if (self.originMode) {
                    // This is compatible with Terminal but not old xterm :(. it always did what
                    // we do in the else clause. This behavior of xterm is fixed by Patch #297.
                    [_delegate terminalSendReport:[self.output reportActivePositionWithX:[_delegate terminalRelativeCursorX]
                                                                                       Y:[_delegate terminalRelativeCursorY]
                                                                            withQuestion:withQuestion
                                                                            vt330OrLater:_vtLevel >= iTermEmulationLevel300]];
                } else {
                    [_delegate terminalSendReport:[self.output reportActivePositionWithX:[_delegate terminalCursorX]
                                                                                       Y:[_delegate terminalCursorY]
                                                                            withQuestion:withQuestion
                                                                            vt330OrLater:_vtLevel >= iTermEmulationLevel300]];
                }
                break;
            }

            case 15:  // Printer status
                if (withQuestion && _vtLevel >= iTermEmulationLevel200) {
                    [_delegate terminalSendReport:[self.output reportDECDSR:13]];  // "No printer" since printing is unsupported.
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 25:
                if (withQuestion && _vtLevel >= iTermEmulationLevel200) {
                    [_delegate terminalSendReport:[self.output reportDECDSR:20]];  //  Locking is unsupported so report unlocked.
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            // 26 might be nice to support some day.

            case 53:
            case 55:
                if (withQuestion && _vtLevel >= iTermEmulationLevel300) {
                    [_delegate terminalSendReport:[self.output reportDECDSR:50]];  // Locator unavailable becuase DEC locator support unimplemented.
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 56:
                if (withQuestion && _vtLevel >= iTermEmulationLevel300) {
                    [_delegate terminalSendReport:[self.output reportDECDSR:57 :0]];  // No locator support
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 62:  // Request DECMSR
                if (withQuestion && _vtLevel >= iTermEmulationLevel400) {
                    [_delegate terminalSendReport:[self.output reportMacroSpace:0]];  // Macros are unsupported so report 0 space
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 63:  // Request DECCKSR
                if (withQuestion && _vtLevel >= iTermEmulationLevel400) {
                    [_delegate terminalSendReport:[self.output reportMemoryChecksum:0 id:token.csi->p[1]]];  // Memory checksum
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 75: // Data integrity check
                if (withQuestion && _vtLevel >= iTermEmulationLevel400) {
                    [_delegate terminalSendReport:[self.output reportDECDSR:70]];
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 85:  // Multi-session configuration
                if (withQuestion && _vtLevel >= iTermEmulationLevel400) {
                    [_delegate terminalSendReport:[self.output reportDECDSR:83]];
                } else {
                    RLog(@"vtlevel %@ denied", @(_vtLevel));
                }
                break;

            case 996:  // https://github.com/contour-terminal/contour/blob/master/docs/vt-extensions/color-palette-update-notifications.md
                // Send CSI ? 996 n to the terminal to explicitly request the current color preference (dark mode or light mode) by the operating system.
                // The terminal will reply back in either of the two ways:
                // VT sequence      description
                // CSI ? 997 ; 1 n	DSR reply to indicate dark mode
                // CSI ? 997 ; 2 n	DSR reply to indicate light mode
                if (withQuestion) {
                    [self sendDarkModeDSR];
                }
                break;
            case 1337:  // iTerm2 extension
                [_delegate terminalSendReport:[self.output reportiTerm2Version]];
                break;

            case 0: // Response from VT100 -- Ready, No malfunctions detected
            default:
                break;
        }
    }
}

- (NSData *)darkModeDSR {
    const int subcode = [_delegate terminalIsInDarkMode] ? 1 : 2;
    return [self.output reportDECDSR:997 :subcode];
}

- (void)sendDarkModeDSR {
    [_delegate terminalSendReport:[self darkModeDSR]];
}

- (VT100GridRect)rectangleInToken:(VT100Token *)token
                  startingAtIndex:(int)index
                 defaultRectangle:(VT100GridRect)defaultRectangle {
    CSIParam *csi = token.csi;
    VT100GridCoord defaultMax = VT100GridRectMax(defaultRectangle);

    // First, construct a coord range from the passed-in parameters. They may be -1 for default
    // values.
    int top = csi->p[index];
    int left = csi->p[index + 1];
    int bottom = csi->p[index + 2];
    int right = csi->p[index + 3];
    VT100GridCoordRange coordRange = VT100GridCoordRangeMake(left, top, right, bottom);

    // Replace default values with the passed-in defaults.
    if (coordRange.start.x < 0) {
        coordRange.start.x = defaultRectangle.origin.x + 1;
    }
    if (coordRange.start.y < 0) {
        coordRange.start.y = defaultRectangle.origin.y + 1;
    }
    if (coordRange.end.x < 0) {
        coordRange.end.x = defaultMax.x + 1;
    }
    if (coordRange.end.y < 0) {
        coordRange.end.y = defaultMax.y + 1;
    }

    if (self.originMode) {
        // Saturate rather than overflow: a coordinate beyond the screen stays beyond it.
        VT100GridRect scrollRegion = [_delegate terminalScrollRegion];
        coordRange.start.x = VT100TerminalSaturatingAdd(coordRange.start.x, scrollRegion.origin.x);
        coordRange.start.y = VT100TerminalSaturatingAdd(coordRange.start.y, scrollRegion.origin.y);
        coordRange.end.x = VT100TerminalSaturatingAdd(coordRange.end.x, scrollRegion.origin.x);
        coordRange.end.y = VT100TerminalSaturatingAdd(coordRange.end.y, scrollRegion.origin.y);

        // As in xterm, a rectangle in origin mode cannot reach outside the margins: each corner
        // is clamped to them. The bounds are 1-based, like coordRange.
        const int minX = scrollRegion.origin.x + 1;
        const int minY = scrollRegion.origin.y + 1;
        const int maxX = VT100GridRectMax(scrollRegion).x + 1;
        const int maxY = VT100GridRectMax(scrollRegion).y + 1;
        coordRange.start.x = MIN(MAX(coordRange.start.x, minX), maxX);
        coordRange.start.y = MIN(MAX(coordRange.start.y, minY), maxY);
        coordRange.end.x = MIN(MAX(coordRange.end.x, minX), maxX);
        coordRange.end.y = MIN(MAX(coordRange.end.y, minY), maxY);
    }

    // Convert the coordRange to a 0-based rect (all coords are 1-based so far) and return it.
    return VT100GridRectMake(MAX(0, coordRange.start.x - 1),
                             MAX(0, coordRange.start.y - 1),
                             coordRange.end.x - coordRange.start.x + 1,
                             coordRange.end.y - coordRange.start.y + 1);
}

- (BOOL)rectangleIsValid:(VT100GridRect)rect {
    if (self.originMode) {
        VT100GridRect scrollRegion = [_delegate terminalScrollRegion];
        if (rect.origin.y < scrollRegion.origin.y ||
            rect.origin.x < scrollRegion.origin.x ||
            VT100GridRectMax(rect).y > VT100GridRectMax(scrollRegion).y ||
            VT100GridRectMax(rect).x > VT100GridRectMax(scrollRegion).x) {
            return NO;
        }
    }
    return (rect.size.width >= 0 &&
            rect.size.height >= 0);
}

- (void)sendChecksumReportWithId:(int)identifier
                       rectangle:(VT100GridRect)rect {
    if (![_delegate terminalShouldSendReport:NO]) {
        return;
    }
    if (identifier < 0) {
        return;
    }
    if (![self rectangleIsValid:rect]) {
        [_delegate terminalSendReport:[self.output reportChecksum:0 withIdentifier:identifier]];
        return;
    }
    // TODO: Respect origin mode
    int checksum = [_delegate terminalChecksumInRectangle:rect];
    // DCS Pid ! ~ D..D ST
    [_delegate terminalSendReport:[self.output reportChecksum:checksum withIdentifier:identifier]];
}

- (void)sendSGRReportWithRectangle:(VT100GridRect)rect {
    if (![_delegate terminalShouldSendReport:NO]) {
        return;
    }
    if (![self rectangleIsValid:rect]) {
        [_delegate terminalSendReport:[self.output reportSGRCodes:@[]]];
        return;
    }
    // TODO: Respect origin mode
    NSArray<NSString *> *codes = [_delegate terminalSGRCodesInRectangle:rect];
    [_delegate terminalSendReport:[self.output reportSGRCodes:codes]];
}

- (NSString *)decodedBase64PasteCommand:(NSString *)commandString query:(NSString **)query {
    //
    // - write access
    //   ESC ] 5 2 ; Pc ; <base64 encoded string> ST
    //
    // - read access
    //   ESC ] 5 2 ; Pc ; ? ST
    //
    // Pc consists from:
    //   'p', 's', 'c', '0', '1', '2', '3', '4', '5', '6', '7'
    //
    // Note: Pc is ignored now.
    //
    const char *bufferStart = [commandString UTF8String];
    const char *buffer = bufferStart;
    *query = nil;

    // ignore first parameter now
    while (strchr("psc01234567", *buffer)) {
        ++buffer;
    }
    if (*buffer != ';') {
        return nil; // fail to parse
    }
    ++buffer;
    if (*buffer == '?') { // PASTE64(OSC 52) read access
        // Now read access is not implemented due to security issues.
        *query = [commandString substringToIndex:buffer - bufferStart - 1];
        return nil;
    }

    // decode base64 string.
    int destLength = apr_base64_decode_len(buffer);
    if (destLength < 1) {
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:destLength];
    char *decodedBuffer = [data mutableBytes];
    int resultLength = apr_base64_decode(decodedBuffer, buffer);
    if (resultLength < 0) {
        return nil;
    }

    // sanitize buffer
    const char *inputIterator = decodedBuffer;
    char *outputIterator = decodedBuffer;
    int outputLength = 0;
    for (int i = 0; i < resultLength + 1; ++i) {
        char c = *inputIterator;
        if (c == 0x00) {
            *outputIterator = 0; // terminate string with NULL
            break;
        }
        if (c > 0 && c < 0x20) { // if c is control character
            // check if c is TAB/LF/CR
            if (c != 0x9 && c != 0xa && c != 0xd) {
                // skip it
                ++inputIterator;
                continue;
            }
        }
        *outputIterator = c;
        ++inputIterator;
        ++outputIterator;
        ++outputLength;
    }
    [data setLength:outputLength];

    NSString *resultString = [[NSString alloc] initWithData:data
                                                   encoding:[self encoding]];
    return resultString;
}

// The main and alternate screens have different saved cursors. This returns the current one. In
// tmux mode, only one is used to more closely approximate tmux's behavior.
- (VT100SavedCursor *)savedCursor {
    if (_tmuxMode) {
        return &mainSavedCursor_;
    }
    VT100SavedCursor *savedCursor;
    if ([_delegate terminalIsShowingAltBuffer]) {
        savedCursor = &altSavedCursor_;
    } else {
        savedCursor = &mainSavedCursor_;
    }
    return savedCursor;
}

- (void)saveCursor {
    self.dirty = YES;
    VT100SavedCursor *savedCursor = [self savedCursor];

    savedCursor->position = VT100GridCoordMake([_delegate terminalCursorX] - 1,
                                               [_delegate terminalCursorY] - 1);
    savedCursor->charset = _charset;

    for (int i = 0; i < NUM_CHARSETS; i++) {
        savedCursor->lineDrawing[i] = [_delegate terminalLineDrawingFlagForCharset:i];
    }
    savedCursor->graphicRendition = graphicRendition_;
    savedCursor->origin = self.originMode;
    savedCursor->wraparound = self.wraparoundMode;
    savedCursor->unicodeVersion = [_delegate terminalUnicodeVersion];
    savedCursor->protectedMode = _protectedMode;
    savedCursor->invalid = NO;
}

- (void)setReportFocus:(BOOL)reportFocus {
    self.dirty = YES;
    [self.delegate terminalReportFocusWillChangeTo:reportFocus];
    _reportFocus = reportFocus;
}

- (void)setBracketedPasteMode:(BOOL)bracketedPasteMode {
    [self setBracketedPasteMode:bracketedPasteMode withSideEffects:NO];
}

- (void)setBracketedPasteMode:(BOOL)bracketedPasteMode withSideEffects:(BOOL)sideEffects {
    self.dirty = YES;
    if (sideEffects) {
        [_delegate terminalPasteBracketingWillChangeTo:bracketedPasteMode];
    }
    _bracketedPasteMode = bracketedPasteMode;
}

- (void)resetSavedCursorPositions {
    self.dirty = YES;
    memset(&mainSavedCursor_, 0, sizeof(mainSavedCursor_));
    memset(&altSavedCursor_, 0, sizeof(altSavedCursor_));
    mainSavedCursor_.invalid = YES;
    altSavedCursor_.invalid = YES;
}

- (void)clampSavedCursorToScreenSize:(VT100GridSize)newSize {
    self.dirty = YES;
    mainSavedCursor_.position = VT100GridCoordMake(MIN(newSize.width - 1, mainSavedCursor_.position.x),
                                                   MIN(newSize.height - 1, mainSavedCursor_.position.y));
    altSavedCursor_.position = VT100GridCoordMake(MIN(newSize.width - 1, altSavedCursor_.position.x),
                                                  MIN(newSize.height - 1, altSavedCursor_.position.y));
}

- (void)setSavedCursorPosition:(VT100GridCoord)position {
    self.dirty = YES;
    VT100SavedCursor *savedCursor = [self savedCursor];
    savedCursor->position = position;
}

// tmux has one saved cursor, which -savedCursor uses in tmux mode. Restoring a tmux pane's state
// can happen before the terminal is in tmux mode, while the alternate screen shows, so this sets
// that one directly.
- (void)setTmuxSavedCursorPosition:(VT100GridCoord)position {
    self.dirty = YES;
    mainSavedCursor_.position = position;
}

- (void)restoreCursor {
    self.dirty = YES;
    VT100SavedCursor *savedCursor = [self savedCursor];
    [_delegate terminalSetCursorX:savedCursor->position.x + 1];
    [_delegate terminalSetCursorY:savedCursor->position.y + 1];
    self.charset = savedCursor->charset;
    for (int i = 0; i < NUM_CHARSETS; i++) {
        [_delegate terminalSetCharset:i toLineDrawingMode:savedCursor->lineDrawing[i]];
    }

    graphicRendition_ = savedCursor->graphicRendition;
    [self updateDefaultChar];

    self.originMode = savedCursor->origin;
    self.protectedMode = savedCursor->protectedMode;
    if (!savedCursor->invalid) {
        self.wraparoundMode = savedCursor->wraparound;
        [_delegate terminalSetUnicodeVersion:savedCursor->unicodeVersion];
    }
}

// These steps are derived from xterm's source.
- (void)softReset {
    self.dirty = YES;
    // The steps here are derived from xterm's implementation. The order is different but not in
    // a significant way.
    int x = [_delegate terminalCursorX];
    int y = [_delegate terminalCursorY];

    // Show cursor
    [_delegate terminalSetCursorVisible:YES];

    // Reset cursor shape to default
    [_delegate terminalSetCursorType:CURSOR_DEFAULT];

    // Remove tb and lr margins
    const VT100GridSize size = [_delegate terminalSizeInCells];
    [_delegate terminalSetScrollRegionTop:0
                                   bottom:size.height - 1];
    [_delegate terminalSetLeftMargin:0 rightMargin:size.width - 1];


    // Turn off origin mode
    self.originMode = NO;

    // Reset colors
    graphicRendition_.fgColorCode = 0;
    graphicRendition_.fgGreen = 0;
    graphicRendition_.fgBlue = 0;
    graphicRendition_.fgColorMode = 0;

    graphicRendition_.bgColorCode = 0;
    graphicRendition_.bgGreen = 0;
    graphicRendition_.bgBlue = 0;
    graphicRendition_.bgColorMode = 0;

    // Reset character-sets to initial state
    self.charset = 0;
    for (int i = 0; i < NUM_CHARSETS; i++) {
        [_delegate terminalSetCharset:i toLineDrawingMode:NO];
    }

    [self resetProtectedMode];

    // Reset DECCKM
    self.cursorMode = NO;

    // (Not supported: Reset KAM)

    // Reset DECKPAM
    self.keypadMode = NO;
    self.sixelDisplayMode = NO;

    self.reportKeyUp = NO;
    self.metaSendsEscape = NO;
    self.alternateScrollMode = NO;
    self.sendResizeNotifications = NO;
    self.sendUnsolicitedDarkModeDSR = NO;
    self.synchronizedUpdates = NO;
    self.preserveScreenOnDECCOLM = NO;

    // Set WRAPROUND to initial value
    self.wraparoundMode = YES;

    // Set REVERSEWRAP to initial value
    self.reverseWraparoundMode = NO;

    // Reset INSERT
    self.insertMode = NO;

    // Reset LNM, as kitty does.
    self.lineFeedMode = NO;

    // Reset SRM
    self.sendReceiveMode = NO;

    // Reset INVERSE
    graphicRendition_.reversed = NO;

    // Reset BOLD
    graphicRendition_.bold = NO;

    // Reset BLINK
    graphicRendition_.blink = NO;

    // Reset INVISIBLE
    graphicRendition_.invisible = NO;

    // Reset UNDERLINE & STRIKETHROUGH
    graphicRendition_.underline = NO;
    graphicRendition_.strikethrough = NO;
    graphicRendition_.underlineStyle = VT100UnderlineStyleSingle;

    self.url = nil;
    self.urlParams = nil;
    _currentURL = nil;
    self.currentBlockIDList = nil;

    // (Not supported: Reset INVISIBLE)

    // Save screen flags
    // Save fg, bg colors
    // Save charset flags
    // Save current charset
    [self saveCursor];

    [self updateDefaultChar];

    // Reset saved cursor position to 1,1.
    VT100SavedCursor *savedCursor = [self savedCursor];
    savedCursor->position = VT100GridCoordMake(0, 0);

    [_delegate terminalSetCursorX:x];
    [_delegate terminalSetCursorY:y];
}

- (VT100GridCoord)savedCursorPosition {
    VT100SavedCursor *savedCursor = [self savedCursor];
    return savedCursor->position;
}

static BOOL VT100TokenIsTmux(VT100Token *token) {
    return (token->type == TMUX_EXIT ||
            token->type == TMUX_LINE ||
            token->type == DCS_TMUX_HOOK);
}

- (void)executeToken:(VT100Token *)token {
    if (_lastToken != nil &&
        VT100TokenIsTmux(_lastToken) &&
        !VT100TokenIsTmux(token)) {
        // Have the delegate roll back this token and pause execution.
        [_delegate terminalDidTransitionOutOfTmuxMode];
        // Nil out last token so we don't take this code path a second time.
        _lastToken = nil;
        RLog(@"Rollback because transitioning out of tmux");
        return;
    }
    if (token.sshInfo.valid &&
        token.sshInfo.channel >= 0 &&
        token->type != SSH_OUTPUT) {
        DLog(@"Token is from an ssh side-channel");
        // A side-channel produced output. Ignore anything that isn't plaintext to make parsing easy.
        VT100Token *wrapped = [[VT100Token alloc] init];
        wrapped.type = SSH_SIDE_CHANNEL;
        wrapped.sshInfo = token.sshInfo;
        switch (token.type) {
            case VT100_GANG:
                wrapped.string = [token stringForAsciiData];
                break;
            case VT100_ASCIISTRING:
            case VT100_MIXED_ASCII_CR_LF:
                wrapped.string = [[NSString alloc] initWithBytes:token.asciiData->buffer
                                                          length:token.asciiData->length
                                                        encoding:NSASCIIStringEncoding];
                break;
            case VT100_STRING:
                wrapped.string = token.string;
                break;
            case VT100CC_CR:
                wrapped.string = @"\r";
                break;
            case VT100CC_LF:
                wrapped.string = @"\n";
                break;

            default:
                return;
        }
        token = wrapped;
        DLog(@"Unwrapped token into %@", token);
    } else if (token.sshInfo.valid) {
        DLog(@"Not unwrapping. token info=%@", SSHInfoDescription(token.sshInfo));
    }
    _isExecutingToken = YES;
    [self reallyExecuteToken:token];
    _isExecutingToken = NO;
    if (_wantsDidExecuteCallback) {
        _wantsDidExecuteCallback = NO;
        [_delegate terminalDidExecuteToken:token];
    }
    _lastToken = token;
}

- (void)reallyExecuteToken:(VT100Token *)token {
    // Loaded once: delegate is weak, so each use would load it through the runtime's weak
    // reference table, which took about 2% of token execution. It can't change during a token: it
    // changes only in a join, between tokens.
    id<VT100TerminalDelegate> delegate = _delegate;
    [delegate terminal:self willExecuteToken:token defaultChar:&_defaultChar encoding:_encoding];
    // Handle tmux stuff, which completely bypasses all other normal execution steps.
    if (token->type == DCS_TMUX_HOOK) {
        [delegate terminalStartTmuxModeWithDCSIdentifier:token.string];
        DLog(@"starting tmux mode, do not execute token");
        return;
    } else if (token->type == TMUX_EXIT || token->type == TMUX_LINE) {
        [delegate terminalHandleTmuxInput:token];
        DLog(@"exiting tmux mode, do not execute token");
        return;
    }

    if (_isScreenLike && [iTermAdvancedSettingsModel translateScreenToXterm]) {
        [token translateFromScreenTerminal];
    }

    // Handle file downloads, which come as a series of MULTITOKEN_BODY tokens.
    if (receivingFile_) {
        DLog(@"receiving file, might not execute token");
        if (token->type == XTERMCC_MULTITOKEN_BODY) {
            if (!_discardingFile) {
                [delegate terminalDidReceiveBase64FileData:token.string ?: @""];
            }
            return;
        } else if (token->type == VT100_ASCIISTRING ||
                   token->type == VT100_MIXED_ASCII_CR_LF ||
                   token->type == VT100_GANG) {
            if (!_discardingFile) {
                [delegate terminalDidReceiveBase64FileData:[token stringForAsciiData]];
            }
            return;
        } else if (token->type == XTERMCC_MULTITOKEN_END) {
            if (!_discardingFile) {
                [delegate terminalDidFinishReceivingFile];
            }
            receivingFile_ = NO;
            _discardingFile = NO;
            return;
        } else if (_receivingMultipartFile) {
            DLog(@"Receiving multipart file so allow %@ to proceed as usual", token);
        } else if (token->type != SSH_SIDE_CHANNEL &&
                   token->type != SSH_BEGIN &&
                   token->type != SSH_END &&
                   token->type != SSH_LINE &&
                   !VT100TokenTypeIsSSHAsyncStream(token->type)) {
            // The async SSH streams (%output, %it2) ride independent multiplexed channels and
            // can legitimately interleave between a download's body tokens, so they must not
            // abort it. (SSH_IT2 was the token that made a shared predicate worthwhile.)
            RLog(@"Unexpected field receipt end");
            if (!_discardingFile) {
                [delegate terminalFileReceiptEndedUnexpectedly];
            }
            receivingFile_ = NO;
            _discardingFile = NO;
        }
    } else if (_copyMode != VT100TerminalCopyModeNone) {
        DLog(@"Token type=%@ copyMode=%@ receivingFile=%@", @(token->type), @(_copyMode), @(receivingFile_));
        DLog(@"copy mode, might not execute token");
        if (token->type == XTERMCC_MULTITOKEN_BODY) {
            [delegate terminalDidReceiveBase64PasteboardString:token.string ?: @""];
            return;
        } else if (token->type == VT100_ASCIISTRING ||
                   token->type == VT100_MIXED_ASCII_CR_LF ||
                   token->type == VT100_GANG) {
            [delegate terminalDidReceiveBase64PasteboardString:[token stringForAsciiData]];
            return;
        } else if (token->type == XTERMCC_MULTITOKEN_END) {
            if (_copyMode == VT100TerminalCopyModeSegmented) {
                // Ignore this as there can be many of these for a single copy.
                return;
            }
            [delegate terminalDidFinishReceivingPasteboard];
            _copyMode = VT100TerminalCopyModeNone;
            return;
        } else if (_copyMode != VT100TerminalCopyModeSegmented &&
                   !VT100TokenTypeIsSSHAsyncStream(token->type)) {
            // In segmented mode we allow unexpected tokens. This is to work around tmux's
            // redrawing between passthroughs. The async SSH streams (%output wrappers and %it2
            // RPC frames) arrive interleaved on independent channels, so they are allowed too.
            // Otherwise something went wrong (ssh died?) and it's best to exit copy mode.
            [delegate terminalPasteboardReceiptEndedUnexpectedly];
            _copyMode = VT100TerminalCopyModeNone;
        }
    }

    if (token->savingData &&
        token->type != VT100_SKIP) {  // This is the old code that echoes to the screen. Its use is discouraged.
        // We are probably copying text to the clipboard until esc]1337;EndCopy^G is received.
        if (token->type != XTERMCC_SET_KVP ||
            ![token.string hasPrefix:@"CopyToClipboard"]) {
            // Append text to clipboard except for initial command that turns on copying to
            // the clipboard.

            [delegate terminalAppendDataToPasteboard:token.savedData];
        }
    }

    // Disambiguate
    switch (token->type) {
        case VT100CSI_DECSLRM_OR_ANSICSI_SCP:
            if ([delegate terminalUseColumnScrollRegion]) {
                token->type = VT100CSI_DECSLRM;
                iTermParserSetCSIParameterIfDefault(token.csi, 0, 1);
                iTermParserSetCSIParameterIfDefault(token.csi, 1, 1);
            } else {
                token->type = ANSICSI_SCP;
                iTermParserSetCSIParameterIfDefault(token.csi, 0, 0);
            }
            break;

        default:
            break;
    }

    // Farm out work to the delegate.
    switch (token->type) {
        // our special code
        case VT100_STRING:
            [delegate terminalAppendString:token.string
                          preconvertedData:token.preconvertedStringData];
            break;
        case VT100_ASCIISTRING:
            [delegate terminalAppendAsciiData:token.asciiData];
            break;
        case VT100_MIXED_ASCII_CR_LF:
            [delegate terminalAppendMixedAsciiCRLFData:token.asciiData
                                                  crlfs:token.crlfs];
            break;
        case VT100_GANG:
            [delegate terminalAppendMixedAsciiGang:token.subtokens];
            break;
        case VT100_UNKNOWNCHAR:
            break;
        case VT100_NOTSUPPORT:
            break;

        //  VT100 CC
        case VT100CC_ENQ:
            [delegate terminalSendReport:[_answerBackString dataUsingEncoding:self.encoding]];
            break;
        case VT100CC_BEL:
            [delegate terminalRingBell];
            break;
        case VT100CC_BS:
            [delegate terminalBackspace];
            break;
        case VT100CC_HT:
            [delegate terminalAppendTabAtCursor:!_softAlternateScreenMode];
            break;
        case VT100CC_LF:
        case VT100CC_VT:
        case VT100CC_FF:
            if (self.lineFeedMode) {
                // Linefeed mode returns to the start of the line first, so the column follows
                // the margins of the row the cursor starts on.
                [delegate terminalCarriageReturn];
            }
            [delegate terminalLineFeed];
            break;
        case VT100CC_CR:
            [delegate terminalCarriageReturn];
            break;
        case VT100CC_SI:
            self.charset = 0;
            break;
        case VT100CC_SO:
            self.charset = 1;
            break;
        case VT100CC_DC1:
        case VT100CC_DC3:
            // Set XON/XOFF, but why would we want to support that?
            break;
        case VT100CC_CAN:
        case VT100CC_SUB:
        case VT100CC_DEL:
            break;

        // VT100 CSI
        case VT100CSI_CPR:
            break;
        case VT100CSI_CUB:
            [delegate terminalCursorLeft:token.csi->p[0] > 0 ? token.csi->p[0] : 1];
            break;
        case VT100CSI_CUD:
            [delegate terminalCursorDown:token.csi->p[0] > 0 ? token.csi->p[0] : 1
                         andToStartOfLine:NO];
            break;
        case VT100CSI_CUF:
            [delegate terminalCursorRight:token.csi->p[0] > 0 ? token.csi->p[0] : 1];
            break;
        case VT100CSI_CUP:
            [delegate terminalMoveCursorToX:token.csi->p[1] y:token.csi->p[0]];
            break;
        case VT100CSI_CHT: {
            // Without wraparound each tab moves the cursor right or, at the right margin, does
            // nothing, so no more tabs than there are columns can have any effect. With
            // wraparound each tab can wrap and scroll, so cap the count as REP does.
            const int limit = [iTermAdvancedSettingsModel tabsWrapAround] ? 65535 : [delegate terminalSizeInCells].width;
            const int count = MIN(limit, token.csi->p[0]);
            for (int i = 0; i < count; i++) {
                [delegate terminalAppendTabAtCursor:!_softAlternateScreenMode];
            }
            break;
        }
        case VT100CSI_CUU:
            [delegate terminalCursorUp:token.csi->p[0] > 0 ? token.csi->p[0] : 1
                       andToStartOfLine:NO];
            break;
        case VT100CSI_CNL:
            [delegate terminalCursorDown:token.csi->p[0] > 0 ? token.csi->p[0] : 1
                         andToStartOfLine:YES];
            break;
        case VT100CSI_CPL:
            [delegate terminalCursorUp:token.csi->p[0] > 0 ? token.csi->p[0] : 1
                       andToStartOfLine:YES];
            break;
        case VT100CSI_DA:
            if (token.csi->p[0] == 0 && [delegate terminalShouldSendReport:NO]) {
                VT100OutputOptionalDeviceAttributes attrs = [delegate terminalOptionalDeviceAttributes];
                [delegate terminalSendReport:[self.output reportDeviceAttribute:attrs]];
            }
            break;
        case VT100CSI_DA2:
            if ([delegate terminalShouldSendReport:NO]) {
                [delegate terminalSendReport:[self.output reportSecondaryDeviceAttribute]];
            }
            break;
        case VT100CSI_DA3:
            if (_vtLevel < iTermEmulationLevel400) {
                break;
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            if ([delegate terminalShouldSendReport:NO]) {
                [delegate terminalSendReport:[self.output reportTertiaryDeviceAttribute]];
            }
            break;
        case VT100CSI_XDA:
            if ([delegate terminalShouldSendReport:NO]) {
                if (token.csi->p[0] == 0 || token.csi->p[0] == -1) {
                    [delegate terminalSendReport:[self.output reportExtendedDeviceAttribute]];
                }
            }
            break;
        case VT100CSI_DECALN:
            [delegate terminalShowTestPattern];
            break;
        case VT100CSI_DECDHL: {
            iTermLineAttribute attr = (token.csi->p[0] == 3) ? iTermLineAttributeDoubleHeightTop
                                                              : iTermLineAttributeDoubleHeightBottom;
            [delegate terminalSetLineAttribute:attr];
            break;
        }
        case VT100CSI_DECDWL:
            [delegate terminalSetLineAttribute:iTermLineAttributeDoubleWidth];
            break;
        case VT100CSI_DECSWL:
            [delegate terminalSetLineAttribute:iTermLineAttributeSingleWidth];
            break;
        case VT100CSI_DECID:
            break;
        case VT100CSI_DECKPNM:
            self.keypadMode = NO;  // Keypad sequences
            break;
        case VT100CSI_DECKPAM:
            self.keypadMode = YES;  // Application sequences
            break;

        case ANSICSI_RCP:
        case VT100CSI_DECRC:
            [self restoreCursor];
            break;

        case ANSICSI_SCP:
            // ANSI SC is just like DECSC, but it's only available when left-right mode is off.
            // There's code before the big switch statement that changes the token type for this
            // case, so if we get here it's definitely the same as DECSC.
            // Fall through.
        case VT100CSI_DECSC:
            [self saveCursor];
            break;

        case VT100CSI_DECSTBM: {
            int top;
            if (token.csi->count == 0 || token.csi->p[0] < 0) {
                top = 0;
            } else {
                top = MAX(1, token.csi->p[0]) - 1;
            }

            int bottom;
            const VT100GridSize size = [delegate terminalSizeInCells];
            if (token.csi->count < 2 || token.csi->p[1] <= 0) {
                bottom = size.height - 1;
            } else {
                bottom = MIN(size.height, token.csi->p[1]) - 1;
            }

            [delegate terminalSetScrollRegionTop:top
                                           bottom:bottom];
            // http://www.vt100.net/docs/vt510-rm/DECSTBM.html says:
            // “DECSTBM moves the cursor to column 1, line 1 of the page.”
            break;
        }
        case VT100CSI_DSR:
            [self handleDeviceStatusReportWithToken:token withQuestion:NO];
            break;
        case VT100CSI_DECRQCRA: {
            if (_vtLevel >= iTermEmulationLevel400) {
                if ([delegate terminalIsTrusted]) {
                    if (![delegate terminalCanUseDECRQCRA]) {
                        break;
                    }
                    [self sendChecksumReportWithId:token.csi->p[0]
                                         rectangle:[self rectangleInToken:token
                                                          startingAtIndex:2
                                                         defaultRectangle:[self defaultRectangle]]];
                }
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;
        }
        case VT100CSI_DECDSR:
            [self handleDeviceStatusReportWithToken:token withQuestion:YES];
            break;
        case VT100CSI_ED:
            switch (token.csi->p[0]) {
                case 1:
                    [delegate terminalEraseInDisplayBeforeCursor:YES afterCursor:NO];
                    break;

                case 2:
                    [delegate terminalEraseInDisplayBeforeCursor:YES afterCursor:YES];
                    break;

                case 3:
                    [delegate terminalClearScrollbackBuffer];
                    break;

                case 0:
                default:
                    [delegate terminalEraseInDisplayBeforeCursor:NO afterCursor:YES];
                    break;
            }
            break;
        case VT100_LITERAL:
            graphicRendition_.reversed = !graphicRendition_.reversed;
            _currentLiteral = @(token->code);
            [self updateExternalAttributes];
            [delegate terminalAppendString:[[NSString stringWithLongCharacter:token->code] stringByReplacingControlCharactersWithCaretLetter]];
            _currentLiteral = nil;
            [self updateExternalAttributes];
            graphicRendition_.reversed = !graphicRendition_.reversed;
            break;

        case VT100CSI_EL:
            switch (token.csi->p[0]) {
                case 1:
                    [delegate terminalEraseLineBeforeCursor:YES afterCursor:NO];
                    break;
                case 2:
                    [delegate terminalEraseLineBeforeCursor:YES afterCursor:YES];
                    break;
                case 0:
                    [delegate terminalEraseLineBeforeCursor:NO afterCursor:YES];
                    break;
            }
            break;
        case VT100CSI_HTS:
            [delegate terminalSetTabStopAtCursor];
            break;
        case VT100CC_SPA:
            self.protectedMode = VT100TerminalProtectedModeISO;
            break;

        case VT100CC_EPA:
            // Note that xterm doesn't update the screen state for EPA even though it does for SPA.
            // I believe that's because the screen state is about whether there could possibly be
            // protected characters on-screen.
            self.dirty = YES;
            _protectedMode = VT100TerminalProtectedModeNone;
            [self updateDefaultChar];
            break;

        case VT100CSI_DECSERA:
            if (_vtLevel >= iTermEmulationLevel400) {
                [delegate terminalSelectiveEraseRectangle:[self rectangleInToken:token
                                                                  startingAtIndex:0
                                                                 defaultRectangle:[self defaultRectangle]]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECSED:
            [delegate terminalSelectiveEraseInDisplay:token.csi->p[0]];
            break;

        case VT100CSI_DECSEL:
            [delegate terminalSelectiveEraseInLine:token.csi->p[0]];
            break;

        case VT100CSI_DECSCA:
            // The weird logic about lying to the delegate is based on xterm 369. DECSCA puts the
            // screen in DEC mode regardless of the parameter.
            switch (token.csi->p[0]) {
                case 0:
                case 2:
                    self.dirty = YES;
                    _protectedMode = VT100TerminalProtectedModeNone;
                    break;
                case 1:
                    self.dirty = YES;
                    _protectedMode = VT100TerminalProtectedModeDEC;
                    break;
            }
            // Characters appended at the cursor take their attributes, including the protected
            // bit, from the processed default char, so it must follow the protected mode.
            [self updateDefaultChar];
            [delegate terminalProtectedModeDidChangeTo:VT100TerminalProtectedModeDEC];
            break;

        case VT100CSI_DECRQDE:
            if (_vtLevel >= iTermEmulationLevel300) {
                if ([delegate terminalShouldSendReport:NO]) {
                    [delegate terminalSendReport:[_output reportDisplayedExtentOfSize:delegate.terminalSizeInCells]];
                }
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;
        case VT100CSI_DECSCL:
            if (_maxVTLevel >= iTermEmulationLevel200) {
                [self executeSetConformanceLevel:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_HVP:
            [delegate terminalMoveCursorToX:token.csi->p[1] y:token.csi->p[0]];
            break;
        case VT100CSI_NEL:
            // We do the linefeed first because it's a no-op if the cursor is outside the left-
            // right margin. Carriage return will move it to the left margin.
            [delegate terminalLineFeed];
            [delegate terminalCarriageReturn];
            break;
        case VT100CSI_IND:
            [delegate terminalLineFeed];
            break;
        case VT100CSI_RI:
            [delegate terminalReverseIndex];
            break;
        case VT100CSI_RIS:
            // As far as I can tell, this is not part of the standard and should not be
            // supported.  -- georgen 7/31/11
            break;

        case ANSI_RIS:
            [_delegate terminalWillResetForControlSequence];
            [self resetForReason:VT100TerminalResetReasonControlSequence];
            break;
        case VT100CSI_SM:
        case VT100CSI_RM: {
            int mode = (token->type == VT100CSI_SM);

            for (int i = 0; i < token.csi->count; i++) {
                switch (token.csi->p[i]) {
                    case 4:
                        self.insertMode = mode;
                        break;
                    case 8:  // BDSM
                        if ([iTermAdvancedSettingsModel honorBidiSupportModeEscapeSequence]) {
                            DLog(@"BDSM: %@ mode", mode ? @"implicit" : @"explicit");
                            self.bidiSupportMode = mode;
                        } else {
                            DLog(@"Ignoring BDSM because the advanced setting is off");
                        }
                        break;
                    case 12:
                        self.sendReceiveMode = !mode;
                        break;
                    case 20:  // LNM
                        self.lineFeedMode = mode;
                        break;
                }
            }
            break;
        }
        case VT100CSI_XTREPORTSGR: {
            if ([delegate terminalIsTrusted]) {
                [self sendSGRReportWithRectangle:[self rectangleInToken:token
                                                        startingAtIndex:0
                                                       defaultRectangle:[self defaultRectangle]]];
            }
            break;
        }

        case XTERMCC_XTPUSHCOLORS:
            [self executePushColors:token];
            break;

        case XTERMCC_XTPOPCOLORS:
            [self executePopColors:token];
            break;

        case XTERMCC_XTREPORTCOLORS:
            [self executeReportColors:token];
            break;

        case XTERMCC_XTSMGRAPHICS:
            [self executeSetRequestGraphics:token];
            break;

        case XTERMCC_XTSAVE:
            [self executeXTSAVE:token];
            break;

        case XTERMCC_XTRESTORE:
            [self executeXTRESTORE:token];
            break;

        case VT100CSI_DECSTR:
            [self softReset];
            break;

        case VT100CSI_SCP:
            [self executeSelectCharacterPath:token.csi->p[0]];
            break;

        case VT100CSI_DECSCUSR:
            switch (token.csi->p[0]) {
                case 0:
                    [delegate terminalResetCursorTypeAndBlink];
                    break;
                case 1:
                    [delegate terminalSetCursorBlinking:YES];
                    [delegate terminalSetCursorType:CURSOR_BOX];
                    break;
                case 2:
                    [delegate terminalSetCursorBlinking:NO];
                    [delegate terminalSetCursorType:CURSOR_BOX];
                    break;
                case 3:
                    [delegate terminalSetCursorBlinking:YES];
                    [delegate terminalSetCursorType:CURSOR_UNDERLINE];
                    break;
                case 4:
                    [delegate terminalSetCursorBlinking:NO];
                    [delegate terminalSetCursorType:CURSOR_UNDERLINE];
                    break;
                case 5:
                    [delegate terminalSetCursorBlinking:YES];
                    [delegate terminalSetCursorType:CURSOR_VERTICAL];
                    break;
                case 6:
                    [delegate terminalSetCursorBlinking:NO];
                    [delegate terminalSetCursorType:CURSOR_VERTICAL];
                    break;
            }
            break;

        case VT100CSI_DECSLRM: {
            int scrollLeft = token.csi->p[0] - 1;
            int scrollRight = token.csi->p[1] - 1;
            const int width = [delegate terminalSizeInCells].width;
            if (scrollLeft < 0) {
                scrollLeft = 0;
            }
            if (scrollRight == 0) {
                scrollRight = width - 1;
            }
            // check wrong parameter
            if (scrollRight - scrollLeft < 1) {
                scrollLeft = 0;
                scrollRight = width - 1;
            }
            if (scrollRight > width - 1) {
                scrollRight = width - 1;
            }
            [delegate terminalSetLeftMargin:scrollLeft rightMargin:scrollRight];
            break;
        }

            /* My interpretation of this:
             * http://www.cl.cam.ac.uk/~mgk25/unicode.html#term
             * is that UTF-8 terminals should ignore SCS because
             * it's either a no-op (in the case of iso-8859-1) or
             * insane. Also, mosh made fun of Terminal and I don't
             * want to be made fun of:
             * "Only Mosh will never get stuck in hieroglyphs when a nasty
             * program writes to the terminal. (See Markus Kuhn's discussion of
             * the relationship between ISO 2022 and UTF-8.)"
             * http://mosh.mit.edu/#techinfo
             *
             * I'm going to throw this out there (4/15/2012) and see if this breaks
             * anything for anyone.
             *
             * UPDATE: In bug 1997, we see that it breaks line-drawing chars, which
             * are in SCS0. Indeed, mosh fails to draw these as well.
             *
             * UPDATE: In bug 2358, we see that SCS1 is also legitimately used in
             * UTF-8.
             *
             * Here's my take on the way things work. There are four charsets: G0
             * (default), G1, G2, and G3. They are switched between with codes like SI
             * (^O), SO (^N), LS2 (ESC n), and LS3 (ESC o). You can get the current
             * character set from [terminal_ charset], and that gives you a number from
             * 0 to 3 inclusive. It is an index into Screen's charsetUsesLineDrawingMode array.
             * In iTerm2, it is an array of booleans where 0 means normal behavior and 1 means
             * line-drawing. There should be a bunch of other values too (like
             * locale-specific char sets). This is pretty far away from the spec,
             * but it works well enough for common behavior, and it seems the spec
             * doesn't work well with common behavior (esp line drawing).
             */
        case VT100CSI_SCS0:
            [delegate terminalSetCharset:0 toLineDrawingMode:(token->code=='0')];
            break;
        case VT100CSI_SCS1:
            [delegate terminalSetCharset:1 toLineDrawingMode:(token->code=='0')];
            break;
        case VT100CSI_SCS2:
            [delegate terminalSetCharset:2 toLineDrawingMode:(token->code=='0')];
            break;
        case VT100CSI_SCS3:
            [delegate terminalSetCharset:3 toLineDrawingMode:(token->code=='0')];
            break;

        // The parser sets its own encoding property when these codes are parsed because it must
        // change synchronously, since it also does decoding in its own thread (possibly long before
        // this happens in the main thread).
        case ISO2022_SELECT_UTF_8:
            _encoding = NSUTF8StringEncoding;
            break;
        case ISO2022_SELECT_LATIN_1:
            _encoding = NSISOLatin1StringEncoding;
            break;

        case VT100CSI_SGR:
            [self executeSGR:token];
            break;

        case VT100CSI_DECCARA:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECCARA:token];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECRARA:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECRARA:token];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECSACE:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECSACE:token];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECCRA:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECCRA:token];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECFRA:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECFRA:token];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECERA:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECERA:token];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_TBC:
            switch (token.csi->p[0]) {
                case 3:
                    [delegate terminalRemoveTabStops];
                    break;

                case 0:
                    [delegate terminalRemoveTabStopAtCursor];
            }
            break;

        case VT100CSI_DECSET:
        case VT100CSI_DECRST:
            [self executeDecSetReset:token];
            break;

        case VT100CSI_REP:
            [delegate terminalRepeatPreviousCharacter:MIN(65535, token.csi->p[0])];
            break;

        case VT100CSI_DECST8C:
            if (_vtLevel >= iTermEmulationLevel500) {
                if (token.csi->p[0] == 5) {
                    const int width = [delegate terminalScreenWidthInCells];
                    NSMutableArray<NSNumber *> *stops = [NSMutableArray array];
                    for (int i = 8; i < width; i += 8) {
                        [stops addObject:@(i + 1)];
                    }
                    [delegate terminalSetTabStops:stops];
                }
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECRQPSR:
            if (_vtLevel >= iTermEmulationLevel300) {
                [self executeDECRQPSR:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100_DECFI:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self forwardIndex];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100_DECBI:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self backIndex];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_SET_KEY_REPORTING_MODE:
            // In tmux mode the application's terminal is tmux, not us. tmux forwards a
            // pane's raw output to control clients verbatim (window_pane_read_callback
            // writes to both control_write_output and input_parse_pane), so we see the
            // app's kitty keyboard requests even though they were addressed to tmux.
            //
            // Acting on them leaves us holding key reporting state that tmux does not
            // model and cannot report back, which is then silently lost on detach: the
            // pane's terminal is reset on attach, there is no tmux format variable to
            // restore the flags from, and CSI ? u is answered by the terminal rather
            // than the application, so there is nothing to re-derive it from either.
            // The result was a pane that encoded keys one way before a detach and
            // another way after. Issue 13076.
            //
            // So we never encode keys with the Kitty protocol in a tmux pane. A tmux
            // that supports the protocol tracks it per pane (keeping it across a
            // detach), answers CSI ? u, and encodes each key we send it by name for
            // the pane's current mode. An older tmux ignores CSI ? u, so an app that
            // negotiates properly gets no reply and falls back to modifyOtherKeys.
            if (_tmuxMode) {
                DLog(@"Ignore set key reporting mode in tmux mode");
                break;
            }
            self.dirty = YES;
            {
                VT100TerminalKeyReportingFlags effective = self.currentScreenKeyReportingFlags;
                switch (token.csi->p[1]) {
                    case 1:  // all set bits are set and all unset bits are reset
                        effective = token.csi->p[0];
                        break;
                    case 2:  // all set bits are set, unset bits are left unchanged
                        effective |= token.csi->p[0];
                        break;
                    case 3:  // all set bits are reset, unset bits are left unchanged
                        effective &= ~token.csi->p[0];
                        break;
                }
                [self setCurrentScreenKeyReportingFlags:effective];
                // Mode 1 assigns the whole value; 2 and 3 only set or clear the named bits.
                [delegate terminalKeyReportingFlagsDidChange:(token.csi->p[1] == 1)];
            }
            break;

        case VT100CSI_PUSH_KEY_REPORTING_MODE:
            if (_tmuxMode) {
                DLog(@"Ignore push key reporting mode in tmux mode");
                break;
            }
            [self pushKeyReportingFlags:token.csi->p[0]];
            break;

        case VT100CSI_POP_KEY_REPORTING_MODE:
            if (_tmuxMode) {
                DLog(@"Ignore pop key reporting mode in tmux mode");
                break;
            }
            [self popKeyReportingModes:token.csi->p[0]];
            break;

        case VT100CSI_QUERY_KEY_REPORTING_MODE:
            if ([delegate terminalShouldSendReport:NO]) {
                [delegate terminalSendReport:[_output reportKeyReportingMode:self.currentScreenKeyReportingFlags]];
            }
            break;

        case VT100CSI_DECRQM_DEC:  // CSI ? Pd $ p
            if (_vtLevel >= iTermEmulationLevel300) {
                [self executeDECRequestMode:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECRQM_ANSI:  // CSI Pa $ p
            if (_vtLevel >= iTermEmulationLevel300) {
                [self executeANSIRequestMode:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_HPR:
            [self executeCharacterPositionRelative:token.csi->p[0]];
            break;

            // ANSI CSI
        case ANSICSI_CBT:
            [delegate terminalBackTab:token.csi->p[0]];
            break;
        case ANSICSI_CHA:
            [delegate terminalSetCursorX:token.csi->p[0]];
            break;
        case ANSICSI_VPA:
            [delegate terminalSetCursorY:token.csi->p[0]];
            break;
        case ANSICSI_VPR:
            [delegate terminalCursorDown:token.csi->p[0] > 0 ? token.csi->p[0] : 1
                         andToStartOfLine:NO];
            break;
        case ANSICSI_ECH:
            [delegate terminalEraseCharactersAfterCursor:token.csi->p[0]];
            break;

        case STRICT_ANSI_MODE:
            // See note on DECANM
            break;

        case ANSICSI_PRINT:
            switch (token.csi->p[0]) {
                case 4:
                    [delegate terminalPrintBuffer];
                    break;
                case 5:
                    [delegate terminalBeginRedirectingToPrintBuffer];
                    break;
                default:
                    [delegate terminalPrintScreen];
            }
            break;

            // XTERM extensions
        case XTERMCC_WIN_TITLE:
            [delegate terminalSetWindowTitle:[[self sanitizedTitle:[self stringBeforeNewline:token.string]] stringByReplacingControlCharactersWithCaretLetter]];
            break;
        case XTERMCC_WINICON_TITLE: {
            NSString *title = [[self stringBeforeNewline:token.string] stringByReplacingControlCharactersWithCaretLetter];
            NSString *subtitle = [[self subtitleFromIconTitle:token.string] stringByReplacingControlCharactersWithCaretLetter];
            if (!subtitle || title.length > 0) {
                [delegate terminalSetWindowTitle:title];
                [delegate terminalSetIconTitle:title];
            }
            if (subtitle) {
                [delegate terminalSetSubtitle:subtitle];
            }
            break;
        }
        case XTERMCC_PASTE64: {
            if (token.string) {
                NSString *query = nil;
                NSString *decoded = [self decodedBase64PasteCommand:token.string query:&query];
                if (decoded) {
                    [delegate terminalCopyStringToPasteboard:decoded];
                } else if (query && [delegate terminalShouldSendReport:YES]) {
                    [delegate terminalReportPasteboard:query];
                }
            }
            break;
        }
        case XTERMCC_KITTY_DND:
            // OSC 72: one escape sequence of the Kitty drag-and-drop protocol.
            // token.string is the content after "72;" (metadata plus optional
            // base64 payload). Chunk reassembly and interpretation happen in the
            // per-session controller; here we just forward the raw content.
            if (token.string) {
                [delegate terminalDidReceiveKittyDragAndDrop:token.string];
            } else {
                // The accumulated OSC bytes were not decodable in the session
                // encoding (a corrupted or non-ASCII stream; conforming senders use
                // ASCII metadata/base64). Log rather than silently drop, since a
                // dropped chunk can leave the reassembler pending until the next
                // prompt reset. See docs/kitty-dnd-design.md section 8.
                DLog(@"Dropping undecodable OSC 72 (Kitty DnD) sequence");
            }
            break;
        case XTERMCC_RESET_COLOR:
            [self resetColors:token.string];
            break;
        case XTERMCC_RESET_VT100_TEXT_FOREGROUND_COLOR:
            [delegate terminalResetColor:VT100TerminalColorIndexText];
            break;
        case XTERMCC_RESET_VT100_TEXT_BACKGROUND_COLOR:
            [delegate terminalResetColor:VT100TerminalColorIndexBackground];
            break;
        case XTERMCC_RESET_TEXT_CURSOR_COLOR:
            [delegate terminalResetColor:VT100TerminalColorIndexCursor];
            break;
        case XTERMCC_RESET_HIGHLIGHT_COLOR:
            [delegate terminalResetColor:VT100TerminalColorIndexSelectionBackground];
            break;
        case XTERMCC_RESET_HIGHLIGHT_FOREGROUND_COLOR:
            [delegate terminalResetColor:VT100TerminalColorIndexSelectionForeground];
            break;

        case XTERMCC_TEXT_FOREGROUND_COLOR:
            [self executeSetDynamicColor:VT100TerminalColorIndexText
                                     arg:token.string];
            break;

        case XTERMCC_XTPUSHSGR:
            [self executePushSGR:token];
            break;

        case XTERMCC_XTPOPSGR:
            [self executePopSGR];
            break;

        case XTERMCC_TEXT_BACKGROUND_COLOR:
            [self executeSetDynamicColor:VT100TerminalColorIndexBackground
                                     arg:token.string];
            break;
        case XTERMCC_SET_TEXT_CURSOR_COLOR:
            [self executeSetDynamicColor:VT100TerminalColorIndexCursor
                                     arg:token.string];
            break;
        case XTERMCC_SET_HIGHLIGHT_COLOR:
            [self executeSetDynamicColor:VT100TerminalColorIndexSelectionBackground
                                     arg:token.string];
            break;
        case XTERMCC_SET_HIGHLIGHT_FOREGROUND_COLOR:
            [self executeSetDynamicColor:VT100TerminalColorIndexSelectionForeground
                                     arg:token.string];
            break;

        case XTERMCC_SET_POINTER_SHAPE:
            [delegate terminalSetPointerShape:token.string];
            break;

        case XTERMCC_FINAL_TERM:
            [self executeFinalTermToken:token];
            break;

        case SSH_RECOVERY_BOUNDARY:
            if (token.csi->p[0] == self.framerBoundaryNumber) {
                RLog(@"Recovery boundary received. Assuming future tokens were parsed correctly.");
                self.framerRecoveryMode = VT100TerminalFramerRecoveryModeNone;
                [delegate terminalDidResynchronizeSSH];
            } else {
                DLog(@"Out-of-date boundary token ignored");
            }
            break;

        case XTERMCC_FRAMER_WRAPPER:
            switch (self.framerRecoveryMode) {
                case VT100TerminalFramerRecoveryModeNone:
                    if (![delegate terminalIsTrusted]) {
                        // Recovery types a request into the shell.
                        DLog(@"Ignore framer output because the terminal is not trusted");
                    } else if ([self framerRecoveryIsRefusedForChildrenOfConductorAtDepth:token.sshInfo.valid ? token.sshInfo.depth : -1]) {
                        // An abandoned connection's ssh client is still printing its framer's
                        // output. Recovering would type into the shell that owns the tty, so
                        // ignore it like any other unrecognized OSC.
                        DLog(@"Ignore framer output from an abandoned connection");
                    } else if (token.sshInfo.valid) {
                        [delegate terminalBeginFramerRecoveryForChildOfConductorAtDepth:token.sshInfo.depth];
                    } else {
                        // The token description can embed the wrapped conductor payload; log the type only in the ring.
                        RLog(@"Invalid SSH info for framer wrapper. Begin recovery. Token is %@", RLogRedact(token, @(token.type)));
                        [delegate terminalBeginFramerRecoveryForChildOfConductorAtDepth:-1];
                    }
                    break;
                case VT100TerminalFramerRecoveryModeRecovering:
                    DLog(@"Handle token in framer recovery");
                    [delegate terminalHandleFramerRecoveryString:token.string];
                    break;
                case VT100TerminalFramerRecoveryModeSyncing:
                    DLog(@"Drop token during framer recovery syncing %@", token);
                    break;
            }
            break;
        case XTERMCC_ICON_TITLE: {
            NSString *subtitle = [[self subtitleFromIconTitle:token.string] stringByReplacingControlCharactersWithCaretLetter];
            if (!subtitle || token.string.length > 0) {
                [delegate terminalSetIconTitle:[[self stringBeforeNewline:token.string] stringByReplacingControlCharactersWithCaretLetter]];
            }
            if (subtitle) {
                [delegate terminalSetSubtitle:subtitle];
            }
            break;
        }
        case VT100CSI_ICH:
            [delegate terminalInsertEmptyCharsAtCursor:token.csi->p[0]];
            break;
        case VT100CSI_SL:
            [delegate terminalShiftLeft:token.csi->p[0]];
            break;
        case VT100CSI_SR:
            [delegate terminalShiftRight:token.csi->p[0]];
            break;
        case XTERMCC_INSLN:
            [delegate terminalInsertBlankLinesAfterCursor:token.csi->p[0]];
            break;
        case XTERMCC_DELCH:
            [delegate terminalDeleteCharactersAtCursor:token.csi->p[0]];
            break;
        case XTERMCC_DELLN:
            [delegate terminalDeleteLinesAtCursor:token.csi->p[0]];
            break;
        case VT100_DECSLPP:
            [delegate terminalSetRows:MIN(kMaxScreenRows, token.csi->p[0])
                            andColumns:-1];
            break;
        case XTERMCC_WINDOWSIZE:
            [delegate terminalSetRows:MIN(token.csi->p[1], kMaxScreenRows)
                            andColumns:MIN(token.csi->p[2], kMaxScreenColumns)];
            break;
        case XTERMCC_WINDOWSIZE_PIXEL:
            [delegate terminalSetPixelWidth:token.csi->p[2]
                                      height:token.csi->p[1]];

            break;
        case XTERMCC_WINDOWPOS:
            [delegate terminalMoveWindowTopLeftPointTo:NSMakePoint(token.csi->p[1], token.csi->p[2])];
            break;
        case XTERMCC_ICONIFY:
            [delegate terminalMiniaturize:YES];
            break;
        case XTERMCC_DEICONIFY:
            [delegate terminalMiniaturize:NO];
            break;
        case XTERMCC_RAISE:
            [delegate terminalRaise:YES];
            break;
        case XTERMCC_LOWER:
            [delegate terminalRaise:NO];
            break;
        case XTERMCC_SU:
            [delegate terminalScrollUp:token.csi->p[0]];
            break;

        case XTERMCC_SD:
            if (token.csi->count == 1) {
                [delegate terminalScrollDown:token.csi->p[0]];
            }
            break;

        case VT100CSI_SD:
            [delegate terminalScrollDown:token.csi->p[0]];
            break;

        case XTERMCC_REPORT_WIN_STATE: {
            NSString *s = [NSString stringWithFormat:@"\033[%dt",
                           ([delegate terminalWindowIsMiniaturized] ? 2 : 1)];
            [delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
            break;
        }
        case XTERMCC_REPORT_WIN_POS: {
            // With the window's pixel size, this tells what ReportWindowFrame does.
            if (![delegate terminalIsTrusted]) {
                DLog(@"Refuse to report the window position because the terminal is not trusted");
                break;
            }
            NSPoint topLeft = [delegate terminalWindowTopLeftPixelCoordinate];
            NSString *s = [NSString stringWithFormat:@"\033[3;%d;%dt",
                           (int)topLeft.x, (int)topLeft.y];
            [delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
            break;
        }
        case XTERMCC_REPORT_WIN_PIX_SIZE: {
            if (![delegate terminalIsTrusted]) {
                DLog(@"Refuse to report the window size because the terminal is not trusted");
                break;
            }
            // TODO: Some kind of adjustment for panes?
            NSString *s = [NSString stringWithFormat:@"\033[4;%d;%dt",
                           [delegate terminalWindowHeightInPixels],
                           [delegate terminalWindowWidthInPixels]];
            [delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
            break;
        }
        case XTERMCC_REPORT_CELL_SIZE_PIX: {
            // Report the cell size in device pixels, as xterm, Ghostty, and kitty do.
            // This is the unit iTerm2 uses to turn image pixels into cells for kitty
            // graphics, sixel, and (with retinaInlineImages on) OSC 1337 File, and the
            // unit of the sixel geometry report. It used to be points, which were half
            // the right size on a Retina display (issue 13267). CSI 14 t is
            // deliberately left in points because programs have relied on it for years.
            double scale = 0;
            const NSSize cellSize = [delegate terminalCellSizeInPoints:&scale];
            const double pixelsPerPoint = (isfinite(scale) && scale > 1) ? scale : 1;
            NSString *s = [NSString stringWithFormat:@"\033[6;%d;%dt",
                           (int)round(cellSize.height * pixelsPerPoint),
                           (int)round(cellSize.width * pixelsPerPoint)];
            DLog(@"Report cell size %@ scale %@: %@", NSStringFromSize(cellSize), @(scale), s);
            [delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
            break;
        }
        case XTERMCC_REPORT_WIN_SIZE: {
            const VT100GridSize size = [delegate terminalSizeInCells];
            NSString *s = [NSString stringWithFormat:@"\033[8;%d;%dt",
                           size.height,
                           size.width];
            [delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
            break;
        }
        case XTERMCC_REPORT_SCREEN_SIZE: {
            NSString *s = [NSString stringWithFormat:@"\033[9;%d;%dt",
                           [delegate terminalScreenHeightInCells],
                           [delegate terminalScreenWidthInCells]];
            [delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
            break;
        }
        case XTERMCC_REPORT_ICON_TITLE: {
            [delegate terminalReportIconTitle];
            break;
        }
        case XTERMCC_REPORT_WIN_TITLE: {
            // NOTE: In versions prior to 2.9.20150415, we used "L" as the leader here, not "l".
            // That was wrong and may cause bug reports due to breaking bugward compatibility.
            // (see xterm docs)
            [delegate terminalReportWindowTitle];
            break;
        }
        case XTERMCC_PUSH_TITLE: {
            switch (token.csi->p[1]) {
                case 0:
                    [delegate terminalPushCurrentTitleForWindow:YES];
                    [delegate terminalPushCurrentTitleForWindow:NO];
                    break;
                case 1:
                    [delegate terminalPushCurrentTitleForWindow:NO];
                    break;
                case 2:
                    [delegate terminalPushCurrentTitleForWindow:YES];
                    break;
                // TODO: Support 3 (UTF-8)
            }
            break;
        }
        case XTERMCC_POP_TITLE: {
            switch (token.csi->p[1]) {
                case 0:
                    [delegate terminalPopCurrentTitleForWindow:YES];
                    [delegate terminalPopCurrentTitleForWindow:NO];
                    break;
                case 1:
                    [delegate terminalPopCurrentTitleForWindow:NO];
                    break;
                case 2:
                    [delegate terminalPopCurrentTitleForWindow:YES];
                    break;
            }
            break;
        }
        // Our iTerm specific codes
        case ITERM_USER_NOTIFICATION:
            [delegate terminalPostUserNotification:token.string];
            break;

        case XTERMCC_MULTITOKEN_HEADER_SET_KVP:
            DLog(@"Execute MULTITOKEN_HEADER: kvpKey=%@ kvpValue=%@ string=%@", token.kvpKey, token.kvpValue, token.string);
            [self executeXtermSetKvp:token];
            break;

        case XTERMCC_SET_KVP:
            [self executeXtermSetKvp:token];
            break;

        case XTERMCC_MULTITOKEN_BODY:
            // You'd get here if the user stops a file download before it finishes.
            [delegate terminalAppendString:token.string];
            break;

        case XTERMCC_MULTITOKEN_END:
            // Handled prior to switch.
            break;

        case VT100_BINARY_GARBAGE:
        case VT100CC_NULL:
        case VT100CC_SOH:
        case VT100_INVALID_SEQUENCE:
        case VT100_SKIP:
        case VT100_WAIT:
        case VT100CC_ACK:
        case VT100CC_DC2:
        case VT100CC_DC4:
        case VT100CC_DLE:
        case VT100CC_EM:
        case VT100CC_EOT:
        case VT100CC_ESC:
        case VT100CC_ETB:
        case VT100CC_ETX:
        case VT100CC_FS:
        case VT100CC_GS:
        case VT100CC_NAK:
        case VT100CC_RS:
        case VT100CC_STX:
        case VT100CC_SYN:
        case VT100CC_US:
        case VT100CSI_SCS:
            break;

        // XTMODKEYS (CSI > Ps ; Pv m) and its reset (CSI > Ps n) leave the kitty keyboard
        // protocol alone, as they do in kitty, which ignores them, and in Ghostty. While kitty
        // flags are set they take precedence over modifyOtherKeys (see -[PTYSession
        // updateKeyMapper]), and the modifyOtherKeys level recorded here takes effect once the
        // app pops its flags. Issue 13138.
        case VT100CSI_RESET_MODIFIERS: {
            if (token.csi->count == 0) {
                [self resetAllSendModifiersFromStream];
                break;
            }
            const int resource = token.csi->p[0];
            if (resource >= 0 && resource < NUM_MODIFIABLE_RESOURCES) {
                _sendModifiers[resource] = @-1;
                self.dirty = YES;
                [delegate terminalDidChangeSendModifiers];
            }
            break;
        }

        case VT100CSI_SET_MODIFIERS: {
            if (token.csi->count == 0) {
                [self resetAllSendModifiersFromStream];
                break;
            }
            const int resource = token.csi->p[0];
            if (resource < 0 || resource >= NUM_MODIFIABLE_RESOURCES) {
                break;
            }
            int value;
            if (token.csi->count == 1) {
                value = -1;
            } else {
                value = token.csi->p[1];
                if (value < 0) {
                    break;
                }
            }
            self.dirty = YES;
            _sendModifiers[resource] = @(value);
            [delegate terminalDidChangeSendModifiers];
            break;
        }

        case VT100CSI_DECSCPP:
            if (_vtLevel >= iTermEmulationLevel300) {
                [self executeDECSCPP:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECSNLS:
            if (_vtLevel >= iTermEmulationLevel400) {
                [self executeDECSNLS:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECIC:
            if (_vtLevel >= iTermEmulationLevel400) {
                [delegate terminalInsertColumns:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case VT100CSI_DECDC:
            if (_vtLevel >= iTermEmulationLevel400) {
                [delegate terminalDeleteColumns:token.csi->p[0]];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case XTERMCC_PROPRIETARY_ETERM_EXT:
            [self executeXtermProprietaryEtermExtension:token];
            break;

        case XTERMCC_PWD_URL:
            [self executeWorkingDirectoryURL:token];
            break;

        case XTERMCC_LINK:
            [self executeLink:token];
            break;

        case XTERMCC_SET_TAB_STATUS:
            [self executeSetTabStatus:token];
            break;

        case XTERMCC_PROGRAM_STATUS:
            [self executeProgramStatus:token];
            break;

        case XTERMCC_PROGRAM_RESUME:
            // OSC 7577. Verified against the session's token on the main thread. Its command may be
            // typed into the shell after a restart.
            if (token.string && [_delegate terminalIsTrusted]) {
                [_delegate terminalReportProgramResume:token.string];
            }
            break;

        case XTERMCC_SET_PALETTE:
            [self executeXtermSetPalette:token];
            break;

        case XTERMCC_SET_RGB:
            [self executeXtermSetRgb:token];
            break;

        case DCS_TMUX_CODE_WRAP:
            // This is a no-op and it shouldn't happen.
            break;

        case DCS_SSH_HOOK:
            break;

        case VT100_APC:
            [self executeAPC:token];
            break;

        case SSH_INIT: {
            const int parentDepth = token.sshInfo.valid ? token.sshInfo.depth - 1 : -1;
            // A new connection's framer output is its own, so it may recover again. A hook
            // from an abandoned connection's stale output (one parsed inside its framing, or
            // carrying its unique ID) must not start a conductor, which would write to the
            // shell that owns the tty (F-459). An orphaned ssh client that still prints at
            // this depth could start recovery again after a new connection hooks, but that
            // requires it to outlive the new connection's setup.
            // Untrusted output must not start a conductor either: it writes commands to the shell.
            // Nor may a hook that doesn't repeat what this session sent conductor.sh, as printed
            // text can make it too (ANT-2026-8TEA19M4).
            const BOOL untrusted = ![delegate terminalIsTrusted];
            const BOOL unexpected = !untrusted && ![self.sshHookExpectations takeHookWithParameters:token.string ?: @""];
            if (untrusted ||
                unexpected ||
                (_framerRecoveryRefusals &&
                 ![_framerRecoveryRefusals shouldAcceptHookAsChildOfConductorAtDepth:parentDepth
                                                                     clientUniqueID:[iTermFramerRecoveryRefusals clientUniqueIDFromHookParameters:token.string]])) {
                if (untrusted) {
                    RLog(@"Ignore an SSH hook because the terminal is not trusted");
                } else if (unexpected) {
                    RLog(@"Ignore an SSH hook that this session's conductor.sh didn't make, or that changed what it was sent");
                } else {
                    RLog(@"Ignore a hook from an abandoned connection at parent depth %d", parentDepth);
                }
                NSString *dcsID = [iTermFramerRecoveryRefusals dcsIDFromHookParameters:token.string];
                if (dcsID.length) {
                    // If it hooked the parser, the output that follows belongs to the shell.
                    [self.parser forceUnhookDCSReturningSuccess:dcsID];
                }
                break;
            }
            [delegate terminalDidHookSSHConductorWithParams:token.string parentDepth:parentDepth];
            break;
        }

        case SSH_LINE:
            [delegate terminalDidReadSSHConductorLine:token.string
                                                     depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;

        case SSH_UNHOOK:
            [delegate terminalDidUnhookSSHConductorWithDCSID:token.string
                                                            depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;

        case SSH_BEGIN:
            [delegate terminalDidBeginSSHConductorCommandWithIdentifier:token.string
                                                                       depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;
            
        case SSH_END: {
            DLog(@"Executing SSH_END: %@", token);
            NSString *s = token.string;
            NSArray<NSString *> *parts = [s componentsSeparatedByString:@" "];
            if (parts.count < 3) {
                RLog(@"Not enough parts");
                break;
            }
            NSUInteger status = [parts[1] iterm_unsignedIntegerValue];
            if (status > 255) {
                RLog(@"Status too big");
                break;
            }
            NSString *type = parts[2];
            [delegate terminalDidEndSSHConductorCommandWithIdentifier:parts[0]
                                                                      type:type
                                                                    status:status
                                                                     depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;
        }

        case SSH_OUTPUT:
            DLog(@"executing an ssh output token");
            const int depth = token.sshInfo.valid ? token.sshInfo.depth : 0;
            if (token.sshFlowControlled) {
                // A frame's decoded contents run before its SSH_OUTPUT token (see
                // VT100Parser), so they have all executed by now.
                [delegate terminalDidExecuteFlowControlledSSHOutputOfLength:token.savedData.length
                                                                sendMilliseconds:token.sshSendMilliseconds
                                                                           flags:token.sshFlowFlags
                                                                           depth:depth];
            }
            if (depth > 0 && token.csi->p[1] != SSH_OUTPUT_PANE_CHANNEL) {
                // An inner framer's frame, kept only for the count above. Its bytes are part
                // of the frame around it, which reads them as raw output.
                break;
            }
            if (token.csi->p[1] == SSH_OUTPUT_PANE_CHANNEL) {
                [delegate terminalDidReadSSHPaneOutput:token.savedData
                                                        pid:token.csi->p[0]
                                                      depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
                break;
            }
            [delegate terminalDidReadRawSSHData:token.savedData
                                                 pid:token.csi->p[0]
                                             channel:token.csi->p[1]];
            break;

        case SSH_SIDE_CHANNEL:
            [delegate terminalHandleSSHSideChannelOutput:token.string
                                                          pid:token.sshInfo.pid
                                                      channel:token.sshInfo.channel
                                                        depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;

        case SSH_TERMINATE:
            [delegate terminalHandleSSHTerminatePID:token.csi->p[0]
                                                withCode:token.csi->p[1]
                                                   depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;

        case SSH_IT2:
            [delegate terminalHandleIT2:token.string
                                       depth:token.sshInfo.valid ? token.sshInfo.depth : 0];
            break;

        case DCS_BEGIN_SYNCHRONIZED_UPDATE:
            self.synchronizedUpdates = YES;
            break;

        case DCS_END_SYNCHRONIZED_UPDATE:
            self.synchronizedUpdates = NO;
            break;

        case DCS_REQUEST_TERMCAP_TERMINFO:
            [self executeRequestTermcapTerminfo:token];
            break;

        case DCS_XTGETXRES: {
            // A request with no names gets no reply, as in xterm.
            NSString *reply = [iTermXTGETXRESReply replyForNames:token.string ?: @""];
            if (reply && [delegate terminalShouldSendReport:NO]) {
                [delegate terminalSendReport:[reply dataUsingEncoding:NSUTF8StringEncoding]];
            }
            break;
        }

        case DCS_SIXEL:
            if (_vtLevel >= iTermEmulationLevel200) {
                [delegate terminalAppendSixelData:token.savedData];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case DCS_DECRQSS: {
            const NSStringEncoding encoding = _encoding;
            __weak id<VT100TerminalDelegate> weakDelegate = delegate;
            [[self decrqssPromise:token.string] then:^(NSString * _Nonnull value) {
                [weakDelegate terminalSendReport:[value dataUsingEncoding:encoding]];
            }];
            break;
        }

        case DCS_DECRSPS_DECCIR:  // DCS 1 $ t
            if (_vtLevel >= iTermEmulationLevel300) {
                [self executeDECRSPS_DECCIR:token.string];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case DCS_DECRSPS_DECTABSR:  // DCS 2 $ t
            if (_vtLevel >= iTermEmulationLevel300) {
                [self executeDECRSPS_DECTABSR:token.string];
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case DCS_XTSETTCAP:
            [self executeXTSETTCAP:token.string];
            break;

        default:
            NSLog(@"Unexpected token type %d", (int)token->type);
            break;
    }
}

- (void)pruneKeyReportingModeStack:(NSMutableArray *)array {
    self.dirty = YES;
    const NSInteger maxCount = 1024;
    if (array.count < maxCount) {
        return;
    }
    [array removeObjectsInRange:NSMakeRange(array.count - maxCount, maxCount)];
}

- (void)pushKeyReportingFlags:(VT100TerminalKeyReportingFlags)flags {
    self.dirty = YES;
    DLog(@"Push key reporting flags %@", @(flags));
    [self.currentKeyReportingModeStack addObject:@(flags)];
    [self pruneKeyReportingModeStack:self.currentKeyReportingModeStack];
    DLog(@"Stack:\n%@", self.currentKeyReportingModeStack);
    [self.delegate terminalKeyReportingFlagsDidChange:NO];
}

- (void)popKeyReportingModes:(int)count {
    self.dirty = YES;
    DLog(@"pop key reporting modes count=%@", @(count));
    if (count <= 0) {
        [self popKeyReportingModes:1];
        return;
    }
    for (int i = 0; i < count && self.currentKeyReportingModeStack.count > 0; i++) {
        [self.currentKeyReportingModeStack removeLastObject];
    }
    DLog(@"Stack:\n%@", self.currentKeyReportingModeStack);
    [self.delegate terminalKeyReportingFlagsDidChange:NO];
}

- (void)executeRequestTermcapTerminfo:(VT100Token *)token {
    iTermTerminfo *ti = [iTermTerminfo forTerm:_tmuxMode ? @"screen-256color" : @"xterm-256color"];

    iTermPromise<NSString *> *(^keyPromise)(unsigned short, NSEventModifierFlags, NSString *, NSString *) =
    ^iTermPromise<NSString *> *(unsigned short keyCode,
                                NSEventModifierFlags flags,
                                NSString *characters,
                                NSString *charactersIgnoringModifiers) {
        return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
            iTermPromise<NSString *> *unencodedValuePromise =
            [self.delegate terminalStringForKeypressWithCode:keyCode
                                                       flags:flags
                                                  characters:characters
                                 charactersIgnoringModifiers:charactersIgnoringModifiers];
            [[unencodedValuePromise then:^(NSString * _Nonnull value) {
                [seal fulfill:[value hexEncodedString]];
            }] catchError:^(NSError * _Nonnull error) {
                [seal rejectWithDefaultError];
            }];
        }];
    };
    NSString *(^c)(UTF32Char c) = ^NSString *(UTF32Char c) {
        return [NSString stringWithLongCharacter:c];
    };
    static NSString *const kFormat = @"%@=%@";
    NSArray<NSString *> *keys = [[token.string componentsSeparatedByString:@";"] mapWithBlock:^id _Nullable(NSString * _Nonnull hex) {
        NSString *decoded = [NSString stringWithHexEncodedString:hex];
        return decoded ?: @"";
    }];
    NSError * (^error)(NSString *) = ^NSError *(NSString *key) {
        return [NSError errorWithDomain:@"com.googlecode.iterm2.termcap-terminfo"
                                   code:1
                               userInfo:@{ @"code": key }];
    };


    BOOL (^add)(NSString *,
                NSMutableArray<iTermPromise<NSString *> *> *,
                unsigned short,
                NSEventModifierFlags,
                NSString *,
                NSString *) =
    ^BOOL(NSString *hexEncodedKey,
          NSMutableArray<iTermPromise<NSString *> *> *parts,
          unsigned short keyCode,
          NSEventModifierFlags flags,
          NSString *characters,
          NSString *charactersIgnoringModifiers) {
        // First get the value. This is legit async.
        iTermPromise<NSString *> *keyStringPromise = keyPromise(keyCode, flags, characters, charactersIgnoringModifiers);

        // Once the value is computed, format it into key=value.
        iTermPromise<NSString *> *promise =
        [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
            [[keyStringPromise then:^(NSString * _Nonnull value) {
                NSString *kvp = [NSString stringWithFormat:kFormat, hexEncodedKey, value];
                [seal fulfill:kvp];
            }] catchError:^(NSError *_error) {
                [seal reject:error(hexEncodedKey)];
            }];
        }];
        DLog(@"Add %@", promise.maybeValue);
        [parts addObject:promise];
        return YES;
    };
    NSMutableArray<iTermPromise<NSString *> *> *parts = [NSMutableArray array];

    NSDictionary<id, BOOL (^)(NSString *, NSMutableArray<iTermPromise<NSString *> *> *)> *handlers = @{
        @"name": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            [parts addObject:[iTermPromise promiseValue:[NSString stringWithFormat:kFormat,
                                                         hexEncodedKey,
                                                         [self->_termType hexEncodedString]]]];
            return YES;
        },
        @"TN": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            [parts addObject:[iTermPromise promiseValue:[NSString stringWithFormat:kFormat,
                                                         hexEncodedKey,
                                                         [self->_termType hexEncodedString]]]];
            return YES;
        },
        @"iTerm2Profile": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            [parts addObject:[iTermPromise promiseValue:[NSString stringWithFormat:kFormat,
                                                         hexEncodedKey,
                                                         [[self->_delegate terminalProfileName] hexEncodedString]]]];
            return YES;
        },
        [NSNull null]: ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return NO;
        },
        @"Co": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            [parts addObject:[iTermPromise promiseValue:[NSString stringWithFormat:kFormat,
                                                         hexEncodedKey,
                                                         [@"256" hexEncodedString]]]];
            return YES;
        },
        @"colors": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            [parts addObject:[iTermPromise promiseValue:[NSString stringWithFormat:kFormat,
                                                         hexEncodedKey,
                                                         [@"256" hexEncodedString]]]];
            return YES;
        },
        @"RGB": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            [parts addObject:[iTermPromise promiseValue:[NSString stringWithFormat:kFormat,
                                                         hexEncodedKey,
                                                         [@"8" hexEncodedString]]]];
            return YES;
        },
        // key_backspace               kbs       kb     backspace key
        @"kb": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_Delete, 0, @"\x7f", @"\x7f");
        },
        // key_dc                      kdch1     kD     delete-character key
        @"kD": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_ForwardDelete, NSEventModifierFlagFunction, c(NSDeleteFunctionKey), c(NSDeleteFunctionKey));
        },
        // key_down                    kcud1     kd     down-arrow key
        @"kd": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_DownArrow, NSEventModifierFlagFunction, c(NSDownArrowFunctionKey), c(NSDownArrowFunctionKey));
        },
        // key_end                     kend      @7     end key
        @"@7": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_End, NSEventModifierFlagFunction, c(NSEndFunctionKey), c(NSEndFunctionKey));
        },
        // key_enter                   kent      @8     enter/send key
        @"@8": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_Return, NSEventModifierFlagFunction, @"\r", @"\r");
        },
        // key_f1                      kf1       k1     F1 function key
        @"k1": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F1, NSEventModifierFlagFunction, c(NSF1FunctionKey), c(NSF1FunctionKey));
        },
        // key_f2                      kf2       k2     F2 function key
        @"k2": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F2, NSEventModifierFlagFunction, c(NSF2FunctionKey), c(NSF2FunctionKey));
        },
        // key_f3                      kf3       k3     F3 function key
        @"k3": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F3, NSEventModifierFlagFunction, c(NSF3FunctionKey), c(NSF3FunctionKey));
        },
        // key_f4                      kf4       k4     F4 function key
        @"k4": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F4, NSEventModifierFlagFunction, c(NSF4FunctionKey), c(NSF4FunctionKey));
        },
        // key_f5                      kf5       k5     F5 function key
        @"k5": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F5, NSEventModifierFlagFunction, c(NSF5FunctionKey), c(NSF5FunctionKey));
        },
        // key_f6                      kf6       k6     F6 function key
        @"k6": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F6, NSEventModifierFlagFunction, c(NSF6FunctionKey), c(NSF6FunctionKey));
        },
        // key_f7                      kf7       k7     F7 function key
        @"k7": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F7, NSEventModifierFlagFunction, c(NSF7FunctionKey), c(NSF7FunctionKey));
        },
        // key_f8                      kf8       k8     F8 function key
        @"k8": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F8, NSEventModifierFlagFunction, c(NSF8FunctionKey), c(NSF8FunctionKey));
        },
        // key_f9                      kf9       k9     F9 function key
        @"k9": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F9, NSEventModifierFlagFunction, c(NSF9FunctionKey), c(NSF9FunctionKey));
        },
        // key_f10                     kf10      k;     F10 function key
        @"k;": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F10, NSEventModifierFlagFunction, c(NSF10FunctionKey), c(NSF10FunctionKey));
        },
        // key_f11                     kf11      F1     F11 function key
        @"F1": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F11, NSEventModifierFlagFunction, c(NSF11FunctionKey), c(NSF11FunctionKey));
        },
        // key_f12                     kf12      F2     F12 function key
        @"F2": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F12, NSEventModifierFlagFunction, c(NSF12FunctionKey), c(NSF12FunctionKey));
        },
        // key_f13                     kf13      F3     F13 function key
        @"F3": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F13, NSEventModifierFlagFunction, c(NSF13FunctionKey), c(NSF13FunctionKey));
        },
        // key_f14                     kf14      F4     F14 function key
        @"F4": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F14, NSEventModifierFlagFunction, c(NSF14FunctionKey), c(NSF14FunctionKey));
        },
        // key_f15                     kf15      F5     F15 function key
        @"F5": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F15, NSEventModifierFlagFunction, c(NSF15FunctionKey), c(NSF15FunctionKey));
        },
        // key_f16                     kf16      F6     F16 function key
        @"F6": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F16, NSEventModifierFlagFunction, c(NSF16FunctionKey), c(NSF16FunctionKey));
        },
        // key_f17                     kf17      F7     F17 function key
        @"F7": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F17, NSEventModifierFlagFunction, c(NSF17FunctionKey), c(NSF17FunctionKey));
        },
        // key_f18                     kf18      F8     F18 function key
        @"F8": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F18, NSEventModifierFlagFunction, c(NSF18FunctionKey), c(NSF18FunctionKey));
        },
        // key_f19                     kf19      F9     F19 function key
        @"F9": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_F19, NSEventModifierFlagFunction, c(NSF19FunctionKey), c(NSF19FunctionKey));
        },
        // key_home                    khome     kh     home key
        @"kh": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_Home, NSEventModifierFlagFunction, c(NSHomeFunctionKey), c(NSHomeFunctionKey));
        },
        // key_left                    kcub1     kl     left-arrow key
        @"kl": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_LeftArrow, NSEventModifierFlagFunction, c(NSLeftArrowFunctionKey), c(NSLeftArrowFunctionKey));
        },
        // key_npage                   knp       kN     next-page key
        @"kN": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_PageDown, NSEventModifierFlagFunction, c(NSPageDownFunctionKey), c(NSPageDownFunctionKey));
        },
        // key_ppage                   kpp       kP     previous-page key
        @"kP": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_PageUp, NSEventModifierFlagFunction, c(NSPageUpFunctionKey), c(NSPageUpFunctionKey));
        },
        // key_right                   kcuf1     kr     right-arrow key
        @"kr": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_RightArrow, NSEventModifierFlagFunction, c(NSRightArrowFunctionKey), c(NSRightArrowFunctionKey));
        },
        // key_sdc                     kDC       *4     shifted delete-character key
        @"*4": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_ForwardDelete,NSEventModifierFlagFunction |  NSEventModifierFlagShift, c(NSDeleteFunctionKey), c(NSDeleteFunctionKey));
        },
        // key_send                    kEND      *7     shifted end key
        @"*7": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_End, NSEventModifierFlagFunction | NSEventModifierFlagShift, c(NSEndFunctionKey), c(NSEndFunctionKey));
        },
        // key_shome                   kHOM      #2     shifted home key
        @"#2": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_Home, NSEventModifierFlagFunction | NSEventModifierFlagShift, c(NSHomeFunctionKey), c(NSHomeFunctionKey));
        },
        // key_sleft                   kLFT      #4     shifted left-arrow key
        @"#4": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_LeftArrow, NSEventModifierFlagFunction | NSEventModifierFlagNumericPad | NSEventModifierFlagShift, c(NSLeftArrowFunctionKey), c(NSLeftArrowFunctionKey));
        },
        // key_sright                  kRIT      %i     shifted right-arrow key
        @"%i": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_RightArrow, NSEventModifierFlagFunction | NSEventModifierFlagNumericPad | NSEventModifierFlagShift, c(NSRightArrowFunctionKey), c(NSRightArrowFunctionKey));
        },
        // key_up                      kcuu1     ku     up-arrow key
        @"ku": ^BOOL(NSString *hexEncodedKey, NSMutableArray<iTermPromise<NSString *> *> *parts) {
            return add(hexEncodedKey, parts, kVK_UpArrow, NSEventModifierFlagFunction, c(NSUpArrowFunctionKey), c(NSUpArrowFunctionKey));
        },
    };

    for (NSString *key in keys) {
        NSString *hexEncodedKey = [key hexEncodedString];
        NSString *cached = self.terminfoValues[key];
        if (cached) {
            if ([cached isKindOfClass:[NSNull class]]) {
                [parts addObject:[iTermPromise promiseError:error(hexEncodedKey)]];
            } else {
                DLog(@"Use cached value %@ -> %@", key, cached);
                NSString *response = [NSString stringWithFormat:kFormat, hexEncodedKey, cached.hexEncodedString];
                [parts addObject:[iTermPromise promiseValue:response]];
            }
            continue;
        }
        DLog(@"requestTermcapTerminfo key=%@ for %@", key, token);
        BOOL (^handler)(NSString *, NSMutableArray<iTermPromise<NSString *> *> *) = handlers[key];
        if (handler) {
            handler(hexEncodedKey, parts);
        } else {
            NSString *value = [ti stringForStringKey:key];
            NSString *response = [NSString stringWithFormat:kFormat, hexEncodedKey, value.hexEncodedString];
            if (value) {
                [parts addObject:[iTermPromise promiseValue:response]];
            } else {
                [parts addObject:[iTermPromise promiseError:error(hexEncodedKey)]];
            }
        }
    }

    DLog(@"Gather parts...");
    iTermTokenExecutorUnpauser *unpauser = [self.delegate terminalPause];
    [iTermPromise gather:parts queue:[self.delegate terminalQueue] completion:^(NSArray<iTermOr<id, NSError *> *> * _Nonnull values) {
        DLog(@"Have %@ values", @(values.count));
        for (iTermOr<id,NSError *> *option in values) {
            NSString *value = option.maybeFirst;
            if (value) {
                DLog(@"Success: %@", value);
            }
            BOOL ok = YES;
            if (!value) {
                ok = NO;
                NSError *error = option.maybeSecond;
                value = error.userInfo[@"code"];
                RLog(@"Error: %@", value);
            }
            if (!value) {
                // Shouldn't happen
                RLog(@"BUG - neither success nor error in %@", option);
                value = @"";
            }
            [self finishRequestTermcapTerminfoWithValues:@[ value ] ok:ok];
        }
        DLog(@"Unpause");
        [unpauser unpause];
    }];
}

- (void)finishRequestTermcapTerminfoWithValues:(NSArray<NSString *> *)parts
                                            ok:(BOOL)ok {
    if (gDebugLogging) {
        [parts enumerateObjectsUsingBlock:^(NSString *kvp, NSUInteger idx, BOOL * _Nonnull stop) {
            iTermTuple<NSString *, NSString *> *tuple = [kvp keyValuePair];
            NSMutableString *line = [NSMutableString stringWithFormat:@"%@=",
                                     [[NSString alloc] initWithData:[tuple.firstObject dataFromHexValues] encoding:NSUTF8StringEncoding]];
            NSData *value = [tuple.secondObject dataFromHexValues];
            const char *bytes = (const char *)value.bytes;
            for (NSInteger i = 0; i < value.length; i++) {
                char b = bytes[i];
                [line appendFormat:@"%c", b];
            }
            [line appendString:@"  ( "];
            for (NSInteger i = 0; i < value.length; i++) {
                [line appendFormat:@"%02x ", ((int)bytes[i]) & 0xff];
            }
            [line appendString:@"("];
            DLog(@"%@", line);
        }];
    }

    NSString *s = [NSString stringWithFormat:@"\033P%d+r%@\033\\",
                   ok ? 1 : 0,
                   [parts componentsJoinedByString:@";"]];
    [_delegate terminalSendReport:[s dataUsingEncoding:NSUTF8StringEncoding]];
}

- (iTermPromise<NSString *> *)decrqssPromise:(NSString *)pt {
    return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
        [[[self decrqssPayloadPromise:pt] then:^(NSString * _Nonnull payload) {
            [seal fulfill:[NSString stringWithFormat:@"%cP1$r%@%@%c\\", VT100CC_ESC, payload, pt, VT100CC_ESC]];

        }] catchError:^(NSError * _Nonnull error) {
            [seal fulfill:[NSString stringWithFormat:@"%cP0$r%@%c\\", VT100CC_ESC, @"", VT100CC_ESC]];
        }];
    }];
}

- (NSString *)decrqssSGR {
    // graphicRendition_ has its colors as given, even when SGR 7 is on.
    NSArray<NSString *> *codes = [VT100Terminal sgrCodesForGraphicRendition:graphicRendition_
                                                      colorsSwappedForReverse:NO].array;
    // Sort by the code before any subparameters. A dual-mode color (38, 48 or 58 with 12 or 13) is
    // reported as its fallback followed by the dual-mode code, and the last one wins on replay, so
    // it moves with the code before it rather than sorting on its own (91 sorts after 38:13).
    NSMutableArray<NSMutableArray<NSString *> *> *groups = [NSMutableArray array];
    for (NSString *code in codes) {
        NSArray<NSString *> *subparameters = [code componentsSeparatedByString:@":"];
        const BOOL isDualMode = (subparameters.count > 1 &&
                                 ([subparameters[1] isEqualToString:@"12"] ||
                                  [subparameters[1] isEqualToString:@"13"]));
        if (isDualMode && groups.count > 0) {
            [groups.lastObject addObject:code];
        } else {
            [groups addObject:[NSMutableArray arrayWithObject:code]];
        }
    }
    NSArray<NSArray<NSString *> *> *sorted =
        [groups sortedArrayWithOptions:NSSortStable
                       usingComparator:^NSComparisonResult(NSArray<NSString *> *lhs, NSArray<NSString *> *rhs) {
        return [[lhs.firstObject componentsSeparatedByString:@":"].firstObject compare:[rhs.firstObject componentsSeparatedByString:@":"].firstObject];
    }];
    return [[sorted flattenedArray] componentsJoinedByString:@";"];
}

- (NSString *)decrqssDECSCL {
    switch (_vtLevel) {
        case iTermEmulationLevel100:
            return @"61";
        case iTermEmulationLevel200:
            return @"62";
        case iTermEmulationLevel300:
            return @"63";
        case iTermEmulationLevel400:
            return @"64";
        case iTermEmulationLevel500:
            return @"65";
    }
    return @"61";
}

- (iTermPromise<NSString *> *)decrqssDECSCUSRPromise {
    return [iTermPromise promise:^(id<iTermPromiseSeal> _Nonnull seal) {
        [self.delegate terminalGetCursorInfoWithCompletion:^(ITermCursorType type, BOOL blinking) {
            int code = 0;
            switch (type) {
                case CURSOR_DEFAULT:
                case CURSOR_BOX:
                    code = 1;
                    break;
                case CURSOR_UNDERLINE:
                    code = 3;
                    break;
                case CURSOR_VERTICAL:
                    code = 5;
                    break;
            }
            if (!blinking) {
                code++;
            }
            [seal fulfill:[@(code) stringValue]];
        }];
    }];
}

- (NSString *)decrqssDECSCA {
    return (_protectedMode != VT100TerminalProtectedModeNone &&
            [_delegate terminalProtectedMode] == VT100TerminalProtectedModeDEC) ? @"1" : @"0";
}

- (NSString *)decrqssDECSTBM {
    return [self.delegate terminalTopBottomRegionString];
}

- (NSString *)decrqssDECSLRM {
    return [self.delegate terminalLeftRightRegionString];
}

- (NSString *)decrqssDECSLPP {
    const int height = MAX(24, [self.delegate terminalSizeInCells].height);
    return [@(height) stringValue];
 }

- (iTermPromise<NSString *> *)decrqssPayloadPromise:(NSString *)pt {
    if ([pt isEqualToString:@"m"]) {
        return [iTermPromise promiseValue:[self decrqssSGR]];
    }
    if ([pt isEqualToString:@"\"p"]) {
        if (_vtLevel >= iTermEmulationLevel200) {
            return [iTermPromise promiseValue:[self decrqssDECSCL]];
        } else {
            RLog(@"vtlevel %@ denied", @(_vtLevel));
        }
    }
    if ([pt isEqualToString:@" q"]) {
        return [self decrqssDECSCUSRPromise];
    }
    if ([pt isEqualToString:@"\"q"]) {
        return [iTermPromise promiseValue:[self decrqssDECSCA]];
    }
    if ([pt isEqualToString:@"r"]) {
        return [iTermPromise promiseValue:[self decrqssDECSTBM]];
    }
    if ([pt isEqualToString:@"s"]) {
        if (_vtLevel >= iTermEmulationLevel400) {
            return [iTermPromise promiseValue:[self decrqssDECSLRM]]; 
        } else {
            RLog(@"vtlevel %@ denied", @(_vtLevel));
        }
    }
    if ([pt isEqualToString:@"t"]) {
        return [iTermPromise promiseValue:[self decrqssDECSLPP]];
    }
    // DECSCPP and DECNLS not supported for security reasons.

    return [iTermPromise promiseDefaultError];
}

+ (NSOrderedSet<NSString *> *)sgrCodesForCharacter:(screen_char_t)c
                                externalAttributes:(iTermExternalAttribute *)ea {
    VT100GraphicRendition g = VT100GraphicRenditionFromCharacter(&c, ea);
    // A cell's colors were already exchanged when it was written with SGR 7 on.
    return [self sgrCodesForGraphicRendition:g colorsSwappedForReverse:YES];
}

// When `colorsSwappedForReverse` is YES, fg and bg in `original` were exchanged because of SGR 7
// (as in a cell), so they are swapped back to report the colors that were given.
+ (NSOrderedSet<NSString *> *)sgrCodesForGraphicRendition:(VT100GraphicRendition)original
                                   colorsSwappedForReverse:(BOOL)colorsSwappedForReverse {
    NSMutableOrderedSet<NSString *> *result = [NSMutableOrderedSet orderedSet];
    [result addObject:@"0"];  // for xterm compatibility. Also makes esctest happy.

    // This has fg and bg swapped if needed, otherwise it's just a copy.
    VT100GraphicRendition graphicRendition = original;
    if (graphicRendition.reversed && colorsSwappedForReverse) {
        graphicRendition.fgColorCode = original.bgColorCode;
        graphicRendition.fgGreen = original.bgGreen;
        graphicRendition.fgBlue = original.bgBlue;
        graphicRendition.fgColorMode = original.bgColorMode;

        graphicRendition.bgColorCode = original.fgColorCode;
        graphicRendition.bgGreen = original.fgGreen;
        graphicRendition.bgBlue = original.fgBlue;
        graphicRendition.bgColorMode = original.fgColorMode;

        graphicRendition.hasDualModeFg = original.hasDualModeBg;
        graphicRendition.fgDarkColorCode = original.bgDarkColorCode;
        graphicRendition.fgDarkGreen = original.bgDarkGreen;
        graphicRendition.fgDarkBlue = original.bgDarkBlue;
        graphicRendition.fgDarkColorMode = original.bgDarkColorMode;

        graphicRendition.hasDualModeBg = original.hasDualModeFg;
        graphicRendition.bgDarkColorCode = original.fgDarkColorCode;
        graphicRendition.bgDarkGreen = original.fgDarkGreen;
        graphicRendition.bgDarkBlue = original.fgDarkBlue;
        graphicRendition.bgDarkColorMode = original.fgDarkColorMode;
    }
    switch (graphicRendition.fgColorMode) {
        case ColorModeNormal:
            if (graphicRendition.fgColorCode < 8) {
                [result addObject:[NSString stringWithFormat:@"%@", @(graphicRendition.fgColorCode + 30)]];
            } else if (graphicRendition.fgColorCode < 16) {
                [result addObject:[NSString stringWithFormat:@"%@", @(graphicRendition.fgColorCode - 8 + 90)]];
            } else {
                [result addObject:[NSString stringWithFormat:@"38:5:%@", @(graphicRendition.fgColorCode)]];
            }
            if (graphicRendition.hasDualModeFg && graphicRendition.fgDarkColorMode == ColorModeNormal) {
                [result addObject:[NSString stringWithFormat:@"38:13:%@:%@",
                                   @(graphicRendition.fgColorCode),
                                   @(graphicRendition.fgDarkColorCode)]];
            }
            break;

        case ColorModeAlternate:
            switch (graphicRendition.fgColorCode) {
                case ALTSEM_DEFAULT:
                    break;
                case ALTSEM_REVERSED_DEFAULT:  // Not sure quite how to handle this, going with the simplest approach for now.
                    [result addObject:@"39"];
                    break;

                case ALTSEM_SYSTEM_MESSAGE:
                    // There is no SGR code for this case.
                    break;

                case ALTSEM_SELECTED:
                case ALTSEM_CURSOR:
                    // This isn't used as far as I can tell.
                    break;

            }
            break;

        case ColorMode24bit:
            [result addObject:[NSString stringWithFormat:@"38:2::%@:%@:%@",
              @(graphicRendition.fgColorCode), @(graphicRendition.fgGreen), @(graphicRendition.fgBlue)]];
            if (graphicRendition.hasDualModeFg && graphicRendition.fgDarkColorMode == ColorMode24bit) {
                [result addObject:[NSString stringWithFormat:@"38:12:%@:%@:%@:%@:%@:%@",
                                   @(graphicRendition.fgColorCode),
                                   @(graphicRendition.fgGreen),
                                   @(graphicRendition.fgBlue),
                                   @(graphicRendition.fgDarkColorCode),
                                   @(graphicRendition.fgDarkGreen),
                                   @(graphicRendition.fgDarkBlue)]];
            }
            break;

        case ColorModeExternal:
            // Unreachable: VT100GraphicRenditionFromCharacter resolves the EA's
            // dual-mode color into the rendition's light/dark fields before this
            // is called.
            break;
    }

    switch (graphicRendition.bgColorMode) {
        case ColorModeNormal:
            if (graphicRendition.bgColorCode < 8) {
                [result addObject:[NSString stringWithFormat:@"%@", @(graphicRendition.bgColorCode + 40)]];
            } else if (graphicRendition.bgColorCode < 16) {
                [result addObject:[NSString stringWithFormat:@"%@", @(graphicRendition.bgColorCode - 8 + 100)]];
            } else {
                [result addObject:[NSString stringWithFormat:@"48:5:%@", @(graphicRendition.bgColorCode)]];
            }
            if (graphicRendition.hasDualModeBg && graphicRendition.bgDarkColorMode == ColorModeNormal) {
                [result addObject:[NSString stringWithFormat:@"48:13:%@:%@",
                                   @(graphicRendition.bgColorCode),
                                   @(graphicRendition.bgDarkColorCode)]];
            }
            break;

        case ColorModeAlternate:
            switch (graphicRendition.bgColorCode) {
                case ALTSEM_DEFAULT:
                    break;
                case ALTSEM_REVERSED_DEFAULT:  // Not sure quite how to handle this, going with the simplest approach for now.
                    [result addObject:@"49"];
                    break;

                case ALTSEM_SYSTEM_MESSAGE:
                    // There is no SGR code for this case.
                    break;

                case ALTSEM_SELECTED:
                case ALTSEM_CURSOR:
                    // This isn't used as far as I can tell.
                    break;

            }
            break;

        case ColorMode24bit:
            [result addObject:[NSString stringWithFormat:@"48:2::%@:%@:%@",
              @(graphicRendition.bgColorCode), @(graphicRendition.bgGreen), @(graphicRendition.bgBlue)]];
            if (graphicRendition.hasDualModeBg && graphicRendition.bgDarkColorMode == ColorMode24bit) {
                [result addObject:[NSString stringWithFormat:@"48:12:%@:%@:%@:%@:%@:%@",
                                   @(graphicRendition.bgColorCode),
                                   @(graphicRendition.bgGreen),
                                   @(graphicRendition.bgBlue),
                                   @(graphicRendition.bgDarkColorCode),
                                   @(graphicRendition.bgDarkGreen),
                                   @(graphicRendition.bgDarkBlue)]];
            }
            break;

        case ColorModeExternal:
            // Unreachable: VT100GraphicRenditionFromCharacter resolves the EA's
            // dual-mode color into the rendition's light/dark fields before this
            // is called.
            break;
    }

    if (graphicRendition.bold) {
        [result addObject:@"1"];
    }
    if (graphicRendition.faint) {
        [result addObject:@"2"];
    }
    if (graphicRendition.italic) {
        [result addObject:@"3"];
    }
    if (graphicRendition.underline) {
        switch (graphicRendition.underlineStyle) {
            case VT100UnderlineStyleSingle:
                [result addObject:@"4"];
                break;
            case VT100UnderlineStyleCurly:
                [result addObject:@"4:3"];
                break;
            case VT100UnderlineStyleDouble:
                [result addObject:@"21"];
                break;
            case VT100UnderlineStyleDotted:
                [result addObject:@"4:4"];
                break;
            case VT100UnderlineStyleDashed:
                [result addObject:@"4:5"];
                break;
        }
    }
    if (graphicRendition.blink) {
        [result addObject:@"5"];
    }
    if (graphicRendition.invisible) {
        [result addObject:@"8"];
    }
    if (graphicRendition.reversed) {
        [result addObject:@"7"];
    }
    if (graphicRendition.strikethrough) {
        [result addObject:@"9"];
    }
    if (graphicRendition.overline) {
        [result addObject:@"53"];
    }
    if (graphicRendition.hasUnderlineColor) {
        const VT100TerminalColorValue uc = graphicRendition.underlineColor;
        switch (uc.mode) {
            case ColorModeNormal:
                [result addObject:[NSString stringWithFormat:@"58:5:%d", uc.red]];
                if (uc.hasDarkVariant) {
                    // Chained dual-mode override. Last-wins SGR semantics
                    // mean dual-mode-aware terminals pick this up while
                    // older terminals see only the 58:5 fallback.
                    [result addObject:[NSString stringWithFormat:@"58:13:%d:%d",
                                       uc.red, uc.redDark]];
                }
                break;
            case ColorMode24bit:
                [result addObject:[NSString stringWithFormat:@"58:2:%d:%d:%d",
                                   uc.red, uc.green, uc.blue]];
                if (uc.hasDarkVariant) {
                    [result addObject:[NSString stringWithFormat:@"58:12:%d:%d:%d:%d:%d:%d",
                                       uc.red, uc.green, uc.blue,
                                       uc.redDark, uc.greenDark, uc.blueDark]];
                }
                break;
            case ColorModeExternal:
            case ColorModeAlternate:
                break;
        }
    }
    return result;
}

- (NSArray<NSNumber *> *)xtermParseColorArgument:(NSString *)part {
    if ([part hasPrefix:@"rgb:"]) {
        // The format of this command is "<index>;rgb:<redhex>/<greenhex>/<bluehex>", e.g. "105;rgb:00/cc/ff"
        NSString *componentsString = [part substringFromIndex:4];
        NSArray *components = [componentsString componentsSeparatedByString:@"/"];
        if (components.count == 3) {
            CGFloat colors[3];
            BOOL ok = YES;
            for (int j = 0; j < 3; j++) {
                NSScanner *scanner = [NSScanner scannerWithString:components[j]];
                unsigned int intValue;
                if (![scanner scanHexInt:&intValue]) {
                    ok = NO;
                } else {
                    ok = (intValue <= 0xFFFF);
                }
                if (ok) {
                    int limit = (1 << (4 * [components[j] length])) - 1;
                    colors[j] = (CGFloat)intValue / (CGFloat)limit;
                } else {
                    break;
                }
            }
            if (ok) {
                return @[ @(colors[0]), @(colors[1]), @(colors[2]) ];
            }
        }
    }
    if ([part hasPrefix:@"#"]) {
        unsigned int red, green, blue;
        if (![part getHashColorRed:&red green:&green blue:&blue]) {
            return nil;
        }
        return @[ @(red / 65535.0), @(green / 65535.0), @(blue / 65535.0) ];
    }
    return nil;
}

- (void)executeXtermSetRgb:(VT100Token *)token {
    NSArray *parts = [token.string componentsSeparatedByString:@";"];
    int theIndex = 0;
    for (int i = 0; i < parts.count; i++) {
        NSString *part = parts[i];
        if ((i % 2) == 0 ) {
            theIndex = [part intValue];
        } else {
            NSArray<NSNumber *> *components = [self xtermParseColorArgument:part];
            if (components) {
                // This is supposed to work like XParserColor which doesn't seem to be aware of
                // color spaces besides "rgb" and various irrelevant others. I will take this as license
                // to use the preferred color space.
                NSColor *theColor = [NSColor it_colorInDefaultColorSpaceWithRed:components[0].doubleValue
                                                                          green:components[1].doubleValue
                                                                           blue:components[2].doubleValue
                                                                          alpha:1];
                [_delegate terminalSetColorTableEntryAtIndex:theIndex
                                                       color:theColor];
            } else if ([part isEqualToString:@"?"]) {
                NSColor *theColor = [_delegate terminalColorForIndex:theIndex];
                // Use tmux-aware method for OSC 4 queries (tmux 3.6+). Coalescible
                // because the value is read from the mutation-thread colorMap, so a
                // burst of queries can share one sync (issue 13013).
                if ([_delegate terminalShouldSendCoalescibleReport:YES]) {
                      [_delegate terminalSendOSC4Report:[self.output reportColor:theColor atIndex:theIndex prefix:@"4;"]];
                }
            }
        }
    }
}

- (void)executeFileCommandWithValue:(NSString *)value {
    // Takes semicolon-delimited arguments.
    // File=<arg>;<arg>;...;<arg>
    // <arg> is one of:
    //   name=<base64-encoded filename>    Default: Unnamed file
    //   size=<integer file size>          Default: 0
    //   width=auto|<integer>px|<integer>  Default: auto
    //   height=auto|<integer>px|<integer> Default: auto
    //   preserveAspectRatio=<bool>        Default: yes
    //   inline=<bool>                     Default: no
    //   type=<string>                     Default: auto-detect; otherwise gives a mime type ("text/plain"), file extension preceded by dot (".txt"), or language name ("plaintext").
    //   mode=regular|wide                 Default: regular (only relevant for text documents)
    NSArray *parts = [value componentsSeparatedByString:@";"];
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"size"] = @(0);
    dict[@"width"] = @"auto";
    dict[@"height"] = @"auto";
    dict[@"preserveAspectRatio"] = @YES;
    dict[@"inline"] = @NO;
    for (NSString *part in parts) {
        NSRange eq = [part rangeOfString:@"="];
        if (eq.location != NSNotFound && eq.location > 0) {
            NSString *left = [part substringToIndex:eq.location];
            NSString *right = [part substringFromIndex:eq.location + 1];
            dict[left] = right;
        } else {
            dict[part] = @"";
        }
    }

    NSString *type = dict[@"type"];

    NSString *widthString = dict[@"width"];
    VT100TerminalUnits widthUnits = kVT100TerminalUnitsCells;
    NSString *heightString = dict[@"height"];
    VT100TerminalUnits heightUnits = kVT100TerminalUnitsCells;
    int width = [widthString intValue];
    if ([widthString isEqualToString:@"auto"]) {
        widthUnits = kVT100TerminalUnitsAuto;
    } else if ([widthString hasSuffix:@"px"]) {
        widthUnits = kVT100TerminalUnitsPixels;
    } else if ([widthString hasSuffix:@"%"]) {
        widthUnits = kVT100TerminalUnitsPercentage;
    }
    int height = [heightString intValue];
    if ([heightString isEqualToString:@"auto"]) {
        heightUnits = kVT100TerminalUnitsAuto;
    } else if ([heightString hasSuffix:@"px"]) {
        heightUnits = kVT100TerminalUnitsPixels;
    } else if ([heightString hasSuffix:@"%"]) {
        heightUnits = kVT100TerminalUnitsPercentage;
    }

    CGFloat insetTop = [dict[@"insetTop"] doubleValue];
    CGFloat insetLeft = [dict[@"insetLeft"] doubleValue];
    CGFloat insetBottom = [dict[@"insetBottom"] doubleValue];
    CGFloat insetRight = [dict[@"insetRight"] doubleValue];

    NSString *name = [dict[@"name"] stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding];
    if (!name) {
        name = NSLocalizedStringWithDefaultValue(@"VT100Terminal.UnnamedFile", nil, [NSBundle mainBundle], @"Unnamed file", @"Fallback name shown for a file transferred with no name.");
    }

    const BOOL forceWide = [dict[@"mode"] isEqualToString:@"wide"];

    __weak __typeof(self) weakSelf = self;
    if ([dict[@"inline"] boolValue]) {
        NSEdgeInsets inset = {
            .top = insetTop,
            .left = insetLeft,
            .bottom = insetBottom,
            .right = insetRight
        };
        [_delegate terminalWillReceiveInlineFileNamed:name
                                               ofSize:[dict[@"size"] integerValue]
                                                width:width
                                                units:widthUnits
                                               height:height
                                                units:heightUnits
                                  preserveAspectRatio:[dict[@"preserveAspectRatio"] boolValue]
                                                inset:inset
                                                 type:type
                                            forceWide:forceWide
                                           completion:^(BOOL ok) {
            [weakSelf didConfirmFile:ok];
        }];
    } else {
        [_delegate terminalWillReceiveFileNamed:name
                                         ofSize:[dict[@"size"] integerValue]
                                     completion:^(BOOL ok) {
            [weakSelf didConfirmFile:ok];
        }];
    }
}

- (void)didConfirmFile:(BOOL)ok {
    if (ok) {
        [self startReceivingFileDiscarding:NO];
    } else if (!_receivingMultipartFile) {
        // A declined file's payload still follows, so it is consumed and dropped rather than
        // drawn as text (F-720). A multipart file's parts are control sequences of their own,
        // so nothing of them is drawn.
        [self startReceivingFileDiscarding:YES];
    }
}

- (void)startReceivingFileDiscarding:(BOOL)discard {
    RLog(@"Start file receipt discard=%@", @(discard));
    receivingFile_ = YES;
    _discardingFile = discard;
}

- (NSArray *)keyValuePairInToken:(VT100Token *)token {
  // argument is of the form key=value
  // key: Sequence of characters not = or ^G
  // value: Sequence of characters not ^G
  NSString* argument = token.string;
  NSRange eqRange = [argument rangeOfString:@"="];
  NSString* key;
  NSString* value;
  if (eqRange.location != NSNotFound) {
    key = [argument substringToIndex:eqRange.location];
    value = [argument substringFromIndex:eqRange.location+1];
  } else {
    key = argument;
    value = @"";
  }
  return @[ key, value ];
}

- (void)resetColors:(NSString *)arg {
    NSMutableArray<NSNumber *> *indexes = [NSMutableArray array];
    NSArray<NSString *> *parts = arg.length == 0 ? @[] : [arg componentsSeparatedByString:@";"];
    for (NSString *part in parts) {
        NSNumber *param = [part integerNumber];
        if (!param) {
            continue;
        }
        if (param.intValue < 0 || param.intValue > 255) {
            continue;
        }
        [indexes addObject:param];
    }
    if (parts.count > 0 && indexes.count == 0) {
        // All inputs were illegal
        return;
    }
    if (indexes.count == 0) {
        for (int i = 0; i < 256; i++) {
            [indexes addObject:@(i)];
        }
    }
    [indexes enumerateObjectsUsingBlock:^(NSNumber * _Nonnull n, NSUInteger idx, BOOL * _Nonnull stop) {
        [_delegate terminalResetColor:n.intValue];
    }];
}

- (int)xtermIndexForTerminalColorIndex:(VT100TerminalColorIndex)ptyIndex {
    switch (ptyIndex) {
        case VT100TerminalColorIndexText:
            return 10;
        case VT100TerminalColorIndexBackground:
            return 11;
        case VT100TerminalColorIndexCursor:
            return 12;
        case VT100TerminalColorIndexSelectionBackground:
            return 17;
        case VT100TerminalColorIndexSelectionForeground:
            return 19;
        case VT100TerminalColorIndexFirst8BitColorIndex:
        case VT100TerminalColorIndexLast8BitColorIndex:
            break;
    }
    return -1;
}

- (void)executeSetDynamicColor:(VT100TerminalColorIndex)ptyIndex arg:(NSString *)arg {
    // arg is like one of:
    //   rgb:ffff/ffff/ffff
    //   ?
    const int xtermIndex = [self xtermIndexForTerminalColorIndex:ptyIndex];
    if ([arg isEqualToString:@"?"]) {
        NSColor *theColor = [_delegate terminalColorForIndex:ptyIndex];
        if (xtermIndex >= 0) {
            [_delegate terminalSendReport:[self.output reportColor:theColor atIndex:xtermIndex prefix:@""]];
        }
    } else {
        NSArray<NSNumber *> *components = [self xtermParseColorArgument:arg];
        if (components) {
            // See comment in executeXtermSetRgb about color spaces.
            NSColor *theColor = [NSColor it_colorInDefaultColorSpaceWithRed:components[0].doubleValue
                                                                      green:components[1].doubleValue
                                                                       blue:components[2].doubleValue
                                                                      alpha:1];
            [_delegate terminalSetColorTableEntryAtIndex:ptyIndex
                                                   color:theColor];
        }
    }
}

- (void)executeWorkingDirectoryURL:(VT100Token *)token {
    if ([_delegate terminalIsTrusted]) {
        [_delegate terminalSetWorkingDirectoryURL:token.string];
    }
}

static NSString *VT100GetURLParamForKey(NSString *params, NSString *key) {
    NSArray<NSString *> *parts = [params componentsSeparatedByString:@":"];
    for (NSString *part in parts) {
        NSInteger i = [part rangeOfString:@"="].location;
        if (i != NSNotFound) {
            NSString *partKey = [part substringToIndex:i];
            if ([partKey isEqualToString:key]) {
                return [part substringFromIndex:i + 1];
            }
        }
    }
    return nil;
}

- (void)executeLink:(VT100Token *)token {
    NSInteger index = [token.string rangeOfString:@";"].location;
    if (index == NSNotFound) {
        return;
    }
    NSString *params = [token.string substringToIndex:index];
    NSString *urlString = [token.string substringFromIndex:index + 1];
    if (urlString.length > [iTermAdvancedSettingsModel maxURLLength]) {
        return;
    }
    self.url = urlString.length ? [NSURL URLWithUserSuppliedString:urlString] : nil;
    if (self.url == nil) {
        if (_currentURL) {
            [_delegate terminalWillEndLinkWithURL:_currentURL];
        }
        _currentURL = nil;
        self.urlParams = nil;
    } else {
        self.urlParams = params;
        iTermURL *url = [iTermURL urlWithURL:self.url
                                  identifier:VT100GetURLParamForKey(params, @"id")
                                      target:VT100GetURLParamForKey(params, @"target")];
        if (url) {
            if (_currentURL) {
                [_delegate terminalWillEndLinkWithURL:_currentURL];
            } else {
                [_delegate terminalWillStartLinkWithURL:url];
            }
            _currentURL = url;
        }
    }
    [self updateExternalAttributes];
}

static NSString *VT100TerminalCompactFloat(CGFloat value) {
    return [[NSString stringWithFormat:@"%0.2f", value] stringByCompactingFloatingPointString];
}

- (void)executeXtermSetKvp:(VT100Token *)token {
    if (!token.string) {
        return;
    }
    NSArray *kvp = [self keyValuePairInToken:token];
    NSString *key = kvp[0];
    NSString *value = kvp[1];
    if (token.isCloneStateReport) {
        // Only from a shell iTerm2 gave a token: the session's own, or the login shell of an SSH
        // Integration connection (channel -1), not another process the framer runs.
        const SSHInfo info = token.sshInfo;
        if (!info.valid) {
            [_delegate terminalDidReportCloneState:value connectionDepth:-1];
        } else if (info.channel == -1 && info.pid > 0) {
            [_delegate terminalDidReportCloneState:value connectionDepth:info.depth];
        } else {
            DLog(@"Ignore a CloneState report from %@", SSHInfoDescription(info));
        }
    } else if ([key isEqualToString:@"CursorShape"]) {
        // Value must be an integer. Bogusly, non-numbers are treated as 0.
        int shape = [value intValue];
        ITermCursorType shapeMap[] = { CURSOR_BOX, CURSOR_VERTICAL, CURSOR_UNDERLINE };
        if (shape >= 0 && shape < sizeof(shapeMap)/sizeof(*shapeMap)) {
            [_delegate terminalSetCursorType:shapeMap[shape]];
        }
    } else if ([key isEqualToString:@"ShellIntegrationVersion"]) {
        [_delegate terminalSetShellIntegrationVersion:value];
    } else if ([key isEqualToString:@"RemoteHost"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalSetRemoteHost:value];
        }
    } else if ([key isEqualToString:@"SetMark"]) {
        [_delegate terminalSaveScrollPositionWithArgument:value];
    } else if ([key isEqualToString:@"StealFocus"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalStealFocus];
        }
    } else if ([key isEqualToString:@"ClearScrollback"]) {
        [_delegate terminalClearBuffer];
    } else if ([key isEqualToString:@"CurrentDir"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalCurrentDirectoryDidChangeTo:value];
        }
    } else if ([key isEqualToString:@"SetProfile"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalProfileShouldChangeTo:(NSString *)value];
        }
    } else if ([key isEqualToString:@"AddNote"] ||  // Deprecated
               [key isEqualToString:@"AddAnnotation"]) {
        [_delegate terminalAddNote:(NSString *)value show:YES];
    } else if ([key isEqualToString:@"AddHiddenNote"] ||  // Deprecated
               [key isEqualToString:@"AddHiddenAnnotation"]) {
        [_delegate terminalAddNote:(NSString *)value show:NO];
    } else if ([key isEqualToString:@"HighlightCursorLine"]) {
        [_delegate terminalSetHighlightCursorLine:value.length ? [value boolValue] : YES];
    } else if ([key isEqualToString:@"ClearCapturedOutput"]) {
        [_delegate terminalClearCapturedOutput];
    } else if ([key isEqualToString:@"CopyToClipboard"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalSetPasteboard:value];
        }
    } else if ([key isEqualToString:@"File"] || [key isEqualToString:@"MultipartFile"]) {
        _receivingMultipartFile = [key isEqualToString:@"MultipartFile"];
        if ([_delegate terminalIsTrusted]) {
            [self executeFileCommandWithValue:value];
        } else {
            // Enter multitoken mode to avoid showing the base64 gubbins of the image.
            [self startReceivingFileDiscarding:YES];
            [_delegate terminalAppendString:[NSString stringWithLongCharacter:0x1F6AB]];
        }
    } else if ([key isEqualToString:@"Block"]) {
        NSDictionary<NSString *, NSString *> *dict = [value it_keyValuePairsSeparatedBy:@";"];
        NSString *blockID = dict[@"id"];
        if (blockID) {
            if ([dict[@"attr"] isEqualToString:@"start"]) {
                [_delegate terminalBlock:blockID start:YES type:dict[@"type"] render:NO];
            } else if ([dict[@"attr"] isEqualToString:@"end"]) {
                [_delegate terminalBlock:blockID start:NO type:nil render:[dict[@"render"] isEqual:@"1"]];
            }
        }
    } else if ([key isEqualToString:@"UpdateBlock"]) {
        NSDictionary<NSString *, NSString *> *dict = [value it_keyValuePairsSeparatedBy:@";"];
        NSString *blockID = dict[@"id"];
        NSString *action = dict[@"action"];
        if (blockID) {
            if ([action isEqualToString:@"fold"]) {
                [_delegate terminalUpdateBlock:blockID action:iTermUpdateBlockActionFold];
            } else if ([action isEqualToString:@"unfold"]) {
                [_delegate terminalUpdateBlock:blockID action:iTermUpdateBlockActionUnfold];
            }
        }
    } else if ([key isEqualToString:@"Button"]) {
        NSDictionary<NSString *, NSString *> *dict = [value it_keyValuePairsSeparatedBy:@";"];
        NSString *type = dict[@"type"];
        if ([type isEqualToString:@"copy"] && dict[@"block"]) {
            [_delegate terminalInsertCopyButtonForBlock:dict[@"block"]];
        } else if ([type isEqualToString:@"custom"] && [dict[@"code"] intValue] > 0 && dict[@"icon"]) {
            [_delegate terminalInsertCustomButtonWithCode:[dict[@"code"] intValue]
                                                     icon:dict[@"icon"]];
        } else if ([type isEqualToString:@"custom"]) {
            [_delegate terminalInvalidateCustomButtons];
        }
    } else if ([key isEqualToString:@"FilePart"]) {
        if ([_delegate terminalIsTrusted] && !_discardingFile) {
            [_delegate terminalDidReceiveBase64FileData:value];
        }
    } else if ([key isEqualToString:@"FileEnd"]) {
        if (!_discardingFile) {
            [_delegate terminalDidFinishReceivingFile];
        }
        receivingFile_ = NO;
        _discardingFile = NO;
    } else if ([key isEqualToString:@"Copy"]) {
        RLog(@"Handling Copy key with value of length %@", @(value.length));
        if ([_delegate terminalIsTrusted]) {
            NSArray<NSString *> *parts = [value componentsSeparatedByString:@";"];
            int mode;
            if (parts.count == 0 || (parts.count == 1 && [parts[0] length] == 0)) {
                mode = 1;
            } else {
                mode = parts[0].intValue;
            }
            DLog(@"Copy mode=%d parts=%@", mode, parts);
            switch (mode) {
                case 1:
                    // Contains the entirety.
                    DLog(@"Setting _copyMode to Monolithic");
                    [_delegate terminalBeginCopyToPasteboard];
                    _copyMode = VT100TerminalCopyModeMonolithic;
                    self.uidForCopyMode = nil;
                    break;

                case 2:
                    if (parts.count >= 2) {
                        // Will begin segmented.
                        [_delegate terminalBeginCopyToPasteboard];
                        _copyMode = VT100TerminalCopyModeSegmented;
                        self.uidForCopyMode = parts[1];
                    } else {
                        _copyMode = VT100TerminalCopyModeNone;
                    }
                    break;

                case 3:
                    // Segmented update.
                    if (parts.count < 2 || ![self.uidForCopyMode isEqual:parts[1]]) {
                        _copyMode = VT100TerminalCopyModeNone;
                        self.uidForCopyMode = nil;
                    }
                    break;

                case 4:
                    // End segmented.
                    [_delegate terminalDidFinishReceivingPasteboard];
                    _copyMode = VT100TerminalCopyModeNone;
                    self.uidForCopyMode = nil;
                    break;
            }
        }
    } else if ([key isEqualToString:@"RequestUpload"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalRequestUpload:value];
        }
    } else if ([key isEqualToString:@"BeginFile"]) {
        RLog(@"Deprecated and unsupported code BeginFile received. Use File instead.");
    } else if ([key isEqualToString:@"EndFile"]) {
        RLog(@"Deprecated and unsupported code EndFile received. Use File instead.");
    } else if ([key isEqualToString:@"EndCopy"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalCopyBufferToPasteboard];
        }
    } else if ([key isEqualToString:@"RequestAttention"]) {
        if ([value isEqualToString:@"fireworks"]) {
            [_delegate terminalRequestAttention:VT100AttentionRequestTypeFireworks];
        } else if ([value isEqualToString:@"once"]) {
            [_delegate terminalRequestAttention:VT100AttentionRequestTypeBounceOnceDockIcon];
        } else if ([value isEqualToString:@"flash"]) {
            [_delegate terminalRequestAttention:VT100AttentionRequestTypeFlash];
        } else if ([value boolValue]) {
            [_delegate terminalRequestAttention:VT100AttentionRequestTypeStartBouncingDockIcon];
        } else {
            [_delegate terminalRequestAttention:VT100AttentionRequestTypeStopBouncingDockIcon];
        }
    } else if ([key isEqualToString:@"SetBackgroundImageFile"]) {
        DLog(@"Handle SetBackgroundImageFile");
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalSetBackgroundImageFile:value];
        }
    } else if ([key isEqualToString:@"SetProfileProperty"]) {
        DLog(@"Handle SetProfileProperty");
        if ([_delegate terminalIsTrusted]) {
            // OSC 1337 ; SetProfileProperty=key=[base64-encoded JSON object]
            [_delegate terminalSetProfileProperty:value];
        }
    } else if ([key isEqualToString:@"SetBadgeFormat"]) {
        [_delegate terminalSetBadgeFormat:value];
    } else if ([key isEqualToString:@"SetUserVar"]) {
        [_delegate terminalSetUserVar:value];
    } else if ([key isEqualToString:@"ReportCellSize"]) {
        if ([_delegate terminalShouldSendReport:YES]) {
            double floatScale;
            NSSize size = [_delegate terminalCellSizeInPoints:&floatScale];
            NSString *width = [[NSString stringWithFormat:@"%0.2f", size.width] stringByCompactingFloatingPointString];
            NSString *height = [[NSString stringWithFormat:@"%0.2f", size.height] stringByCompactingFloatingPointString];
            NSString *scale = [[NSString stringWithFormat:@"%0.2f", floatScale] stringByCompactingFloatingPointString];
            NSString *s = [NSString stringWithFormat:@"\033]1337;ReportCellSize=%@;%@;%@\033\\",
                           height, width, scale];
            [_delegate terminalSendReportAllowedInTmux:[s dataUsingEncoding:NSUTF8StringEncoding]];
        }
    } else if ([key isEqualToString:@"SetWindowFrame"]) {
        // Malformed or non-finite payloads are ignored rather than collapsing
        // the window to a garbage frame.
        NSValue *frame = [iTermSetWindowFrameRequest parse:value];
        if (frame) {
            [_delegate terminalSetWindowFrame:frame.rectValue];
        }
    } else if ([key isEqualToString:@"ReportWindowFrame"]) {
        if ([_delegate terminalIsTrusted] && [_delegate terminalShouldSendReport:YES]) {
            const NSRect f = [_delegate terminalWindowFrameInPoints];
            NSString *s = [NSString stringWithFormat:@"\033]1337;WindowFrame=%@;%@;%@;%@\033\\",
                           VT100TerminalCompactFloat(NSMinX(f)),
                           VT100TerminalCompactFloat(NSMinY(f)),
                           VT100TerminalCompactFloat(NSWidth(f)),
                           VT100TerminalCompactFloat(NSHeight(f))];
            [_delegate terminalSendReportAllowedInTmux:[s dataUsingEncoding:NSUTF8StringEncoding]];
        }
    } else if ([key isEqualToString:@"ReportScreenFrames"]) {
        if ([_delegate terminalIsTrusted] && [_delegate terminalShouldSendReport:YES]) {
            NSMutableArray<NSString *> *frames = [NSMutableArray array];
            for (NSValue *boxed in [_delegate terminalScreenFramesInPoints]) {
                const NSRect f = boxed.rectValue;
                [frames addObject:[NSString stringWithFormat:@"%@,%@,%@,%@",
                                   VT100TerminalCompactFloat(NSMinX(f)),
                                   VT100TerminalCompactFloat(NSMinY(f)),
                                   VT100TerminalCompactFloat(NSWidth(f)),
                                   VT100TerminalCompactFloat(NSHeight(f))]];
            }
            NSString *s = [NSString stringWithFormat:@"\033]1337;ScreenFrames=%@\033\\",
                           [frames componentsJoinedByString:@";"]];
            [_delegate terminalSendReportAllowedInTmux:[s dataUsingEncoding:NSUTF8StringEncoding]];
        }
    } else if ([key isEqualToString:@"UnicodeVersion"]) {
        if ([value hasPrefix:@"push"]) {
            [self pushUnicodeVersion:value];
        } else if ([value hasPrefix:@"pop"]) {
            [self popUnicodeVersion:value];
        } else if ([value it_isNumeric]) {
            [_delegate terminalSetUnicodeVersion:[value integerValue]];
        }
    } else if ([key isEqualToString:@"SetColors"]) {
        for (NSString *part in [value componentsSeparatedByString:@","]) {
            NSInteger equal = [part rangeOfString:@"="].location;
            if (equal == 0 || equal == NSNotFound || equal + 1 == part.length) {
                continue;
            }
            NSString *name = [part substringToIndex:equal];
            NSString *colorString = [part substringFromIndex:equal + 1];
            [_delegate terminalSetColorNamed:name to:colorString];
        }
    } else if ([key isEqualToString:@"SetKeyLabel"]) {
        NSInteger i = [value rangeOfString:@"="].location;
        if (i != NSNotFound && i > 0 && i + 1 <= value.length) {
            NSString *keyName = [value substringToIndex:i];
            NSString *label = [value substringFromIndex:i + 1];
            [_delegate terminalSetLabel:label forKey:keyName];
        }
    } else if ([key isEqualToString:@"PushKeyLabels"]) {
        [_delegate terminalPushKeyLabels:value];
    } else if ([key isEqualToString:@"PopKeyLabels"]) {
        [_delegate terminalPopKeyLabels:value];
    } else if ([key isEqualToString:@"Disinter"]) {
        [_delegate terminalDisinterSession];
    } else if ([key isEqualToString:@"ReportVariable"]) {
        if ([_delegate terminalIsTrusted] && [_delegate terminalShouldSendReport:YES]) {
            NSData *valueAsData = [value dataUsingEncoding:NSISOLatin1StringEncoding];
            if (!valueAsData) {
                return;
            }
            NSData *decodedData = [[NSData alloc] initWithBase64EncodedData:valueAsData options:0];
            NSString *name = [decodedData stringWithEncoding:self.encoding];
            if (name) {
                [_delegate terminalReportVariableNamed:name];
            }
        }
    } else if ([key isEqualToString:@"Custom"]) {
        if ([_delegate terminalIsTrusted]) {
            // Custom=key1=value1;key2=value2;...;keyN=valueN:payload
            // ex:
            // Custom=id=SenderIdentity:MessageGoesHere
            NSInteger colon = [value rangeOfString:@":"].location;
            if (colon != NSNotFound) {
                NSArray<NSString *> *parts = [[value substringToIndex:colon] componentsSeparatedByString:@";"];
                NSMutableDictionary *parameters = [NSMutableDictionary dictionary];
                [parts enumerateObjectsUsingBlock:^(NSString * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
                    NSInteger equals = [obj rangeOfString:@"="].location;
                    if (equals != NSNotFound) {
                        NSString *key = [obj substringToIndex:equals];
                        NSString *parameterValue = [obj substringFromIndex:equals + 1];
                        parameters[key] = parameterValue;
                    }
                }];
                NSString *payload = [value substringFromIndex:colon + 1];
                [_delegate terminalCustomEscapeSequenceWithParameters:parameters
                                                              payload:payload];
            }
        }
    } else if ([key isEqualToString:@"Notification"]) {
        [_delegate terminalPostUserNotification:(NSString *)value rich:YES];
    } else if ([key isEqualToString:@"Capabilities"]) {
        if ([_delegate terminalIsTrusted] && [_delegate terminalShouldSendReport:YES]) {
            [_delegate terminalSendCapabilitiesReport];
        }
    } else if ([key isEqualToString:@"Env"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalUpdateEnv:value];
        }
    } else if ([key isEqualToString:@"it2ssh"]) {
        // Starting SSH integration holds the user's keystrokes until the conductor runs, and
        // SendConductor types it into the shell.
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalBeginSSHIntegeration:value];
        }
    } else if ([key isEqualToString:@"it2sshBind"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalBindSSHIntegrationSecret:value];
        } else {
            // SSH Integration won't start, so it2ssh would wait forever. Only say why.
            [_delegate terminalRefuseSSHIntegrationBinding:value];
        }
    } else if ([key isEqualToString:@"SendConductor"]) {
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalSendConductor:value];
        }
    } else if ([key isEqualToString:@"EndSSH"]) {
        if ([_delegate terminalIsTrusted] && value.length > 0) {
            [_delegate terminalEndSSH:value];
        }
    } else if ([key isEqualToString:@"OpenURL"]) {
        if ([_delegate terminalIsTrusted]) {
            NSInteger colon = [value rangeOfString:@":"].location;
            if (colon == NSNotFound) {
                return;
            }

            NSString *encoded = [value substringFromIndex:colon + 1];
            NSString *payload = [encoded stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding];
            if (payload) {
                NSURL *url = [NSURL URLWithString:payload];
                if (url) {
                    [_delegate terminalOpenURL:url];
                }
            }
        }
    } else if ([key isEqualToString:@"wrap"]) {
        if ([_delegate terminalIsTrusted]) {
            NSDictionary<NSString *, NSString *> *dict = [value it_keyValuePairsSeparatedBy:@";"];
            NSString *a = dict[@"a"];
            if ([a isEqualToString:@"start"]) {
                // OSC 1337;wrap=a=start;cmd=<base64 encoded command>;uid=<hex digits> ST
                NSString *cmd = [dict[@"cmd"] stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding];
                NSString *uid = dict[@"uid"];
                if ([self wrapChannelIDIsValid:uid] && cmd.length > 0) {
                    [_delegate terminalStartWrappedCommand:cmd channel:uid];
                }
            }
        }
#if DEBUG
    } else if ([key isEqualToString:@"Debug"]) {
        // Preferences and the modifier remapper belong to the main thread, so the work happens
        // there and the reply is sent from this queue.
        dispatch_queue_t queue = [_delegate terminalQueue];
        __weak __typeof(self) weakSelf = self;
        void (^reply)(NSString *) = ^(NSString *report) {
            dispatch_async(queue, ^{
                [weakSelf.delegate terminalSendReport:[report dataUsingEncoding:NSUTF8StringEncoding]];
            });
        };
        if ([value hasPrefix:@"RemapFn="]) {
            int tag = [[value substringFromIndex:@"RemapFn=".length] intValue];
            dispatch_async(dispatch_get_main_queue(), ^{
                [iTermPreferences setInt:tag forKey:kPreferenceKeyFunctionRemapping];
                if ([[iTermModifierRemapper sharedInstance] isAnyModifierRemapped]) {
                    [[iTermModifierRemapper sharedInstance] setRemapModifiers:YES];
                }
                reply([NSString stringWithFormat:@"\033]1337;DebugAck=FnRemap=%d\007", tag]);
            });
        } else if ([value isEqualToString:@"QueryFnState"]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL fnDown = [[iTermModifierRemapper sharedInstance] physicalFnKeyDown];
                int remap = [iTermPreferences intForKey:kPreferenceKeyFunctionRemapping];
                BOOL anyRemapped = [[iTermModifierRemapper sharedInstance] isAnyModifierRemapped];
                BOOL remapping = [[iTermModifierRemapper sharedInstance] isRemappingModifiers];
                reply([NSString stringWithFormat:
                    @"\033]1337;DebugAck=FnState=%d;Remap=%d;Any=%d;ET=%d\007",
                    fnDown, remap, anyRemapped, remapping]);
            });
        }
#endif
    } else if ([key isEqualToString:@"ExecFailed"]) {
        [_delegate terminalExecDidFail];
    }
}

- (BOOL)wrapChannelIDIsValid:(NSString *)uid {
    if (uid.length < 16) {
        return NO;
    }
    NSCharacterSet *illegalCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefABCDEF0123456789"].invertedSet;
    return [uid rangeOfCharacterFromSet:illegalCharacters].location == NSNotFound;
}

// OSC 7501: Program Status Protocol
- (void)executeProgramStatus:(VT100Token *)token {
    NSString *body = token.string;
    if (!body) {
        return;
    }
    if ([iTermProgramStatusReport isFeatureQuery:body]) {
        // The reply is a constant, so it reads no state that could be stale. tmux does not know
        // this query, so a tmux integration pane answers it too.
        if ([_delegate terminalShouldSendCoalescibleReport:YES]) {
            [_delegate terminalSendReportAllowedInTmux:iTermProgramStatusReport.featureQueryReply];
        }
        return;
    }
    iTermProgramStatusReport *report = [iTermProgramStatusReport reportFromBody:body];
    if (report) {
        [_delegate terminalReportProgramStatus:report];
    }
}

// OSC 21337: Tab status
// Payload is semicolon-delimited key=value pairs with \; and \\ escaping.
- (void)executeSetTabStatus:(VT100Token *)token {
    NSString *payload = token.string;
    if (!payload) {
        return;
    }
    [_delegate terminalSetTabStatus:[self tabStatusUpdateForOSC21337Payload:payload]];
}

- (VT100TabStatusUpdate *)tabStatusUpdateForOSC21337Payload:(NSString *)payload {

    // Parse the payload into tokens split on unescaped semicolons.
    VT100TabStatusUpdate *status = [[VT100TabStatusUpdate alloc] init];
    NSMutableString *currentToken = [NSMutableString string];
    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    BOOL escaped = NO;
    for (NSUInteger i = 0; i < payload.length; i++) {
        unichar ch = [payload characterAtIndex:i];
        if (escaped) {
            if (ch == ';' || ch == '\\') {
                [currentToken appendFormat:@"%C", ch];
            } else {
                [currentToken appendFormat:@"\\%C", ch];
            }
            escaped = NO;
        } else if (ch == '\\') {
            escaped = YES;
        } else if (ch == ';') {
            [tokens addObject:[currentToken copy]];
            currentToken = [NSMutableString string];
        } else {
            [currentToken appendFormat:@"%C", ch];
        }
    }
    [tokens addObject:[currentToken copy]];

    static NSString *const thenPrefix = @"then-";
    VT100TabStatusUpdate *fallback = nil;
    for (NSString *kvString in tokens) {
        NSRange eqRange = [kvString rangeOfString:@"=" options:NSLiteralSearch];
        NSString *key;
        NSString *value;
        if (eqRange.location == NSNotFound) {
            key = kvString;
            value = @"";
        } else {
            key = [kvString substringToIndex:eqRange.location];
            value = [kvString substringFromIndex:eqRange.location + 1];
        }

        if ([key isEqualToString:@"expires-on"]) {
            // The status is only true while some operation is; say which one.
            if ([value isEqualToString:@"progress-end"]) {
                status.expiresOn = VT100TabStatusExpirationReasonProgressEnd;
            } else if (value.length == 0) {
                status.expiresOn = VT100TabStatusExpirationReasonNever;
            }
            continue;
        }

        // then-* names the status to leave behind when this one expires. The
        // fields are the same ones, so they parse the same way. An
        // unrecognized then- key is ignored like any other unknown key, and
        // must not conjure an empty fallback: that would turn “expire and
        // clear” into “expire and do nothing,” making a typo worse than
        // leaving the key out.
        if ([key hasPrefix:thenPrefix]) {
            VT100TabStatusUpdate *candidate = fallback ?: [[VT100TabStatusUpdate alloc] init];
            if ([self setTabStatusField:[key substringFromIndex:thenPrefix.length]
                                  value:value
                                     on:candidate]) {
                fallback = candidate;
            }
            continue;
        }

        // Unknown keys are silently ignored
        [self setTabStatusField:key value:value on:status];
    }

    if (status.expiresOn != VT100TabStatusExpirationReasonNever) {
        // No then-* fields means the status just goes away.
        status.expirationFallback = fallback ?: [VT100TabStatusUpdate clear];
    }

    return status;
}

// Applies one key=value pair from an OSC 21337 payload to `update`. An empty
// value clears the field. Returns whether the pair set anything: NO for a key
// that is not a status field, and NO for a value that could not be parsed.
// Recognizing the key is not enough, because the caller decides from this
// whether a then-* fallback exists at all, and a fallback that sets no field
// would turn “expire and clear” into “expire and do nothing.”
- (BOOL)setTabStatusField:(NSString *)key
                    value:(NSString *)value
                       on:(VT100TabStatusUpdate *)update {
    if ([key isEqualToString:@"indicator"]) {
        if (value.length == 0) {
            update.indicatorPresence = VT100TabStatusUpdateFieldCleared;
        } else {
            NSArray<NSNumber *> *components = [self xtermParseColorArgument:value];
            if (!components) {
                return NO;
            }
            update.indicatorPresence = VT100TabStatusUpdateFieldSet;
            iTermSRGBColor c = { components[0].doubleValue, components[1].doubleValue, components[2].doubleValue };
            update.indicator = c;
        }
    } else if ([key isEqualToString:@"status"]) {
        if (value.length > 0) {
            update.statusPresence = VT100TabStatusUpdateFieldSet;
            update.status = value;
        } else {
            update.statusPresence = VT100TabStatusUpdateFieldCleared;
        }
    } else if ([key isEqualToString:@"status-color"]) {
        if (value.length == 0) {
            update.statusColorPresence = VT100TabStatusUpdateFieldCleared;
        } else {
            NSArray<NSNumber *> *components = [self xtermParseColorArgument:value];
            if (!components) {
                return NO;
            }
            update.statusColorPresence = VT100TabStatusUpdateFieldSet;
            iTermSRGBColor c = { components[0].doubleValue, components[1].doubleValue, components[2].doubleValue };
            update.statusColor = c;
        }
    } else if ([key isEqualToString:@"detail"]) {
        if (value.length > 0) {
            update.detailPresence = VT100TabStatusUpdateFieldSet;
            update.detail = value;
        } else {
            update.detailPresence = VT100TabStatusUpdateFieldCleared;
        }
    } else {
        return NO;
    }
    return YES;
}

// This is based on a misbegotten linux console control sequence:
//
// OSC P <color> <red> <green> <blue> ST
//
// The following codes are defined for <color>:
//
// Name          Code   Numeric equivalent (n)
// ANSI colors   0...f  0...15
// fg            g      16
// bg            h      17
// bold          i      18
// selection     j      19
// selected text k      20
// cursor        l      21
// cursor text   m      22
//
// <red>, <green>, and <blue> are 2-digit hex values
- (void)executeXtermSetPalette:(VT100Token *)token {
    int n;
    NSColor *theColor = [self colorForXtermCCSetPaletteString:token.string
                                               colorNumberPtr:&n];
    if (theColor) {
        switch (n) {
            case 16:
                [_delegate terminalSetForegroundColor:theColor];
                break;
            case 17:
                [_delegate terminalSetBackgroundColor:theColor];
                break;
            case 18:
                [_delegate terminalSetBoldColor:theColor];
                break;
            case 19:
                [_delegate terminalSetSelectionColor:theColor];
                break;
            case 20:
                [_delegate terminalSetSelectedTextColor:theColor];
                break;
            case 21:
                [_delegate terminalSetCursorColor:theColor];
                break;
            case 22:
                [_delegate terminalSetCursorTextColor:theColor];
                break;
            default:
                [_delegate terminalSetColorTableEntryAtIndex:n color:theColor];
                break;
        }
    }
}

- (void)executeXtermProprietaryEtermExtension:(VT100Token *)token {
    NSString* argument = token.string;
    if (![argument startsWithDigit]) {  // Support for proxy icon, if argument is empty clears current proxy icon
        if ([_delegate terminalIsTrusted]) {
            [_delegate terminalSetProxyIcon:argument];
        }
        return;
    }
    NSArray* parts = [argument componentsSeparatedByString:@";"];
    NSString* func = nil;
    if ([parts count] >= 1) {
        func = [parts objectAtIndex:0];
    }
    if (func) {
        if ([func isEqualToString:@"1"]) {
            // Adjusts a color modifier. This attempts to roughly follow the pattern that Eterm
            // defines.
            //
            // ESC ] 6 ; 1 ; class ; color ; attribute ; value BEL
            // ESC ] 6 ; 1 ; class ; color ; action BEL
            //
            // The "parts" array starts with "1".
            //
            // Adjusts a color modifier.
            // For the 5-argument version:
            //     class: determines which image class will have its color modifier altered:
            //       legal values: bg (background), * (all, unless a value is given),
            //       or a number 0-15 (color palette entries).
            //     color: The color component to modify.
            //       legal values: red, green, or blue.
            //     attribute: how to modify it.
            //       legal values: brightness
            //     value: the new value for this attribute.
            //       legal values: decimal integers in 0-255.
            // Only one code is accepted in the 4-argument version:
            //     class="bg"
            //     color="*"
            //     action="default"
            //     This resets the color to its default value.
            if ([parts count] == 4) {
                NSString* class = parts[1];
                NSString* color = parts[2];
                NSString* attribute = parts[3];
                if ([class isEqualToString:@"bg"] &&
                    [color isEqualToString:@"*"] &&
                    [attribute isEqualToString:@"default"]) {
                    [_delegate terminalSetCurrentTabColor:nil];
                }
            } else if ([parts count] == 5) {
                NSString* class = parts[1];
                NSString* color = parts[2];
                NSString* attribute = parts[3];
                NSString* value = parts[4];
                if ([class isEqualToString:@"bg"] &&
                    [attribute isEqualToString:@"brightness"]) {
                    double numValue = MIN(1, ([value intValue] / 255.0));
                    if (numValue >= 0 && numValue <= 1) {
                        if ([color isEqualToString:@"red"]) {
                            [_delegate terminalSetTabColorRedComponentTo:numValue];
                        } else if ([color isEqualToString:@"green"]) {
                            [_delegate terminalSetTabColorGreenComponentTo:numValue];
                        } else if ([color isEqualToString:@"blue"]) {
                            [_delegate terminalSetTabColorBlueComponentTo:numValue];
                        }
                    }
                }
            }
        }
    }
}

// Parse the OSC 133 `aid=<id>` Semantic Prompt attribute out of the args
// past the command character. Empty value (`aid=`) and absence both yield
// nil. The value is treated as opaque — we don't validate or normalize it
// beyond returning the substring after the `=`. Compatible with any
// argument order; we sweep all args.
- (NSString * _Nullable)aidFromArgs:(NSArray<NSString *> *)args {
    for (NSUInteger i = 1; i < args.count; i++) {
        iTermTuple<NSString *, NSString *> *pair = [args[i] keyValuePair];
        if (!pair) {
            continue;
        }
        if (![pair.firstObject isEqualToString:@"aid"]) {
            continue;
        }
        NSString *val = pair.secondObject;
        if (val.length == 0) {
            DLog(@"aidFromArgs:%@ -> nil (empty value)", args);
            return nil;
        }
        DLog(@"aidFromArgs:%@ -> %@", args, val);
        return val;
    }
    DLog(@"aidFromArgs:%@ -> nil (no aid= key)", args);
    return nil;
}

// Extract the integer exit code from OSC 133;D args. Today's wire format
// is `D;<code>` (positional, args[1]) or `D` (no code). With aid=<id>
// added, the args can be `D;<code>;aid=<id>` or `D;aid=<id>;<code>` or
// even `D;aid=<id>` (no code). Walk args past the command char: the first
// positional (non-key=value) arg that parses as an integer is the code.
// Returns nil if no such arg is present.
- (NSNumber * _Nullable)exitCodeFromArgs:(NSArray<NSString *> *)args {
    for (NSUInteger i = 1; i < args.count; i++) {
        NSString *arg = args[i];
        if (arg.length == 0) {
            continue;
        }
        if ([arg keyValuePair] != nil) {
            // A key=value attribute (aid=, k=, cl=, ...) — not a positional code.
            continue;
        }
        NSScanner *scanner = [NSScanner scannerWithString:arg];
        int code = 0;
        if ([scanner scanInt:&code] && scanner.isAtEnd) {
            DLog(@"exitCodeFromArgs:%@ -> %d (from arg[%@]=%@)", args, code, @(i), arg);
            return @(code);
        }
    }
    DLog(@"exitCodeFromArgs:%@ -> nil (no positional integer)", args);
    return nil;
}

// Parse the OSC 133 `k=<kind>` Semantic Prompt attribute out of the args
// past the command character. Other attributes (aid=, cl=, redraw=,
// click_events=, future additions) are silently ignored. An empty value or
// no `k=` at all yields .initial; an unrecognized first char yields .unknown.
- (VT100PromptKind)promptKindFromArgs:(NSArray<NSString *> *)args {
    for (NSUInteger i = 1; i < args.count; i++) {
        iTermTuple<NSString *, NSString *> *pair = [args[i] keyValuePair];
        if (!pair) {
            continue;
        }
        if (![pair.firstObject isEqualToString:@"k"]) {
            continue;
        }
        NSString *val = pair.secondObject;
        if (val.length == 0) {
            return VT100PromptKindInitial;
        }
        switch ([val characterAtIndex:0]) {
            case 'i': return VT100PromptKindInitial;
            case 's': return VT100PromptKindSecondary;
            case 'c': return VT100PromptKindContinuation;
            case 'r': return VT100PromptKindRight;
            default:  return VT100PromptKindUnknown;
        }
    }
    return VT100PromptKindInitial;
}

- (void)executeFinalTermToken:(VT100Token *)token {
    NSString *value = token.string;
    NSArray *args = [value componentsSeparatedByString:@";"];
    if (args.count == 0) {
        return;
    }

    NSString *command = args[0];
    if (command.length != 1) {
        return;
    }
    // <A>prompt<B>ls -l
    // <C>output 1
    // output 2<D>
    // <A>prompt<B>
    switch ([command characterAtIndex:0]) {
        case 'A':
        case 'N':
        case 'P': {
            // FTCS_PROMPT_START. Three Semantic-Prompt variants:
            //   'A' — prompt-start with fresh-line behavior (may insert a CR+LF
            //         if the cursor isn't at column 0, gated downstream by the
            //         shouldPlacePromptAtFirstColumn user pref).
            //   'N' — like 'A' but spec-defined to also implicitly terminate
            //         a pending command (matched via `aid=`). The wider
            //         ecosystem (WezTerm, Ghostty, iTerm2 today) treats N
            //         identically to A behaviorally — every emulator parses
            //         the aid but discards it on N. We follow that
            //         convention. The aid pipeline is fully wired for D
            //         (close-by-aid + cascade for the nested-shell case);
            //         re-evaluate N if a shell starts emitting it with
            //         aid expecting receivers to act.
            //   'P' — prompt-start without fresh-line; never forces CR+LF
            //         regardless of pref. Intended to follow an earlier A/N.
            //
            // All three honor the Semantic Prompt `k=<kind>` attribute.
            // Unrecognized kind values fold to .unknown; the receiver treats
            // .unknown like .initial (mark-creating) rather than dropping it,
            // so a single bad byte in a k= value can't hide a prompt from
            // navigation.
            //
            // VT100Terminal doesn't track which kind is currently "open" —
            // that's the delegate's responsibility. We only branch here on
            // the parsed kind to gate the VT100Terminal-local side effects
            // (soft alt-screen, alt-scroll, inCommand_), since those are
            // properties of VT100Terminal, not of the delegate.
            const char cmd = [command characterAtIndex:0];
            const BOOL freshLine = (cmd == 'A' || cmd == 'N');
            VT100PromptKind kind = [self promptKindFromArgs:args];
            NSString *aid = [self aidFromArgs:args];
            BOOL wasInCommand = NO;
            if (kind == VT100PromptKindInitial) {
                self.softAlternateScreenMode = NO;  // We can reasonably assume alternate screen mode has ended if there's a prompt. Could be ssh dying, etc.
                self.dirty = YES;
                wasInCommand = inCommand_;
                inCommand_ = NO;  // Issue 7954
                self.alternateScrollMode = NO;  // Avoid leaving it on when ssh dies.
            }
            // Non-initial: don't disturb inCommand_, soft alt-screen, or alt-scroll.
            // The user is mid-command (PS2 line, right-prompt, etc.).
            [_delegate terminalPromptDidStart:wasInCommand kind:kind freshLine:freshLine aid:aid];
            break;
        }

        case 'B': {
            // Sequence marking the start of the command read from the command prompt
            // (FTCS_COMMAND_START). Whether this B is closing an initial or
            // non-initial A is the delegate's business — we just dispatch.
            // The redundant inCommand_=YES on a non-initial B is harmless
            // because inCommand_ stays YES across a real command's PS2 lines
            // anyway.
            //
            // aid= is parsed and accepted on B by the spec, but the receiver
            // doesn't need it: A already created the mark and stamped its
            // aid + parentAid. Re-stamping at B would just be churn.
            [_delegate terminalCommandDidStart];
            self.dirty = YES;
            inCommand_ = YES;
            break;
        }

        case 'C': {
            // Sequence marking the end of the command read from the command prompt (FTCS_COMMAND_END).
            // aid= is accepted but ignored for the same reason as B above.
            if (inCommand_) {
                [_delegate terminalCommandDidEnd];
                self.dirty = YES;
                inCommand_ = NO;
            }
            break;
        }

        case 'D': {
            // Return code of last command, optionally with aid=. Today's
            // wire format `D;<code>` and the spec extension `D;<code>;aid=X`
            // (or any arg order) both parse correctly via the helpers.
            NSString *aid = [self aidFromArgs:args];
            if (inCommand_) {
                RLog(@"D inCommand_=YES (no C between B and D) -> abort path aid=%@", aid);
                [_delegate terminalAbortCommandWithAid:aid];
                self.dirty = YES;
                inCommand_ = NO;
                break;
            }
            NSNumber *returnCode = [self exitCodeFromArgs:args];
            // No-code synthesis. Three forms benefit:
            //   1. `D;`     — prior code did `[@"" intValue]` = 0 (legacy
            //                 compat for malformed shells).
            //   2. `D;abc`  — prior code did `[@"abc" intValue]` = 0 (same).
            //   3. `D;aid=X` — spec allows omitting the code, but the
            //                  receiver needs one to fire
            //                  screenCommandDidExitWithCode and fulfill
            //                  returnCodePromise. Synthesizing 0 matches
            //                  the bare-`D;` legacy compat for the
            //                  "command done, no code claim" semantic.
            //
            // Bare `D` (args.count == 1) still dispatches nothing — there's
            // no semicolon, the shell didn't intend to close anything.
            if (returnCode == nil && args.count >= 2) {
                DLog(@"D no-code synthesis: returnCode nil but args.count=%@; "
                     @"using @0 (legacy compat for `D;`, `D;abc`, `D;aid=X`)",
                     @(args.count));
                returnCode = @0;
            }
            if (returnCode != nil || aid != nil) {
                RLog(@"D dispatch: returnCode=%@ aid=%@", returnCode, aid);
                [_delegate terminalReturnCodeOfLastCommandWas:returnCode aid:aid];
            } else {
                RLog(@"D drop (no code, no aid, malformed): args=%@", args);
            }
            break;
        }

        case 'E':
            // Semantic text is starting.
            // First argument:
            //    1: file name
            //    2: directory name
            //    3: pid
            if (args.count >= 2) {
                VT100TerminalSemanticTextType type = [args[1] intValue];
                if (type >= 1 && type < kVT100TerminalSemanticTextTypeMax) {
                    [_delegate terminalSemanticTextDidStartOfType:type];
                }
            }
            break;

        case 'F':
            // Semantic text is ending.
            // First argument is same as 'D'.
            if (args.count >= 2) {
                VT100TerminalSemanticTextType type = [args[1] intValue];
                if (type >= 1 && type < kVT100TerminalSemanticTextTypeMax) {
                    [_delegate terminalSemanticTextDidEndOfType:type];
                }
            }
            break;

        case 'G':
            // Update progress bar.
            // First argument: percentage
            // Second argument: title
            if (args.count == 1) {
                [_delegate terminalProgressDidFinish];
            } else {
                int percent = [args[1] intValue];
                double fraction = MAX(MIN(1, 100.0 / (double)percent), 0);
                NSString *label = nil;

                if (args.count >= 3) {
                    label = args[2];
                }

                [_delegate terminalProgressAt:fraction label:label];
            }
            break;

        case 'H':
            // Terminal command.
            [_delegate terminalFinalTermCommand:[args subarrayWithRange:NSMakeRange(1, args.count - 1)]];
            break;
    }
}

typedef NS_ENUM(int, iTermDECRPMSetting)  {
    iTermDECRPMSettingNotRecognized = 0,
    iTermDECRPMSettingSet = 1,
    iTermDECRPMSettingReset = 2,
    iTermDECRPMSettingPermanentlySet = 3,
    iTermDECRPMSettingPermanentlyReset = 4
};

- (NSData *)decrpmForMode:(int)mode
                  setting:(iTermDECRPMSetting)setting
                     ansi:(BOOL)ansi {
    NSString *string;
    if (ansi) {
        string = [NSString stringWithFormat:@"%c[%d;%d$y", VT100CC_ESC, mode, setting];
    } else {
        string = [NSString stringWithFormat:@"%c[?%d;%d$y", VT100CC_ESC, mode, setting];
    }
    return [string dataUsingEncoding:NSUTF8StringEncoding];
}

- (void)forwardIndex {
    [self.delegate terminalForwardIndex];
}

- (void)backIndex {
    [self.delegate terminalBackIndex];
}

// SCP. The second parameter (how to apply the change to existing content) is
// accepted and ignored, as the terminal-wg recommendation allows.
- (void)executeSelectCharacterPath:(int)direction {
    if (![iTermAdvancedSettingsModel honorBidiSupportModeEscapeSequence]) {
        DLog(@"Ignoring SCP because the advanced setting is off");
        return;
    }
    switch (direction) {
        case iTermBidiDirectionDefault:
        case iTermBidiDirectionLeftToRight:
        case iTermBidiDirectionRightToLeft:
            DLog(@"SCP: direction %d", direction);
            self.bidiDirectionHint = (iTermBidiDirection)direction;
            break;
        default:
            DLog(@"Ignoring SCP with unknown direction %d", direction);
            break;
    }
}

- (void)executeANSIRequestMode:(int)mode {
    const iTermDECRPMSetting setting = [self settingForANSIRequestMode:mode];
    [self.delegate terminalSendReport:[self decrpmForMode:mode setting:setting ansi:YES]];
}

- (void)executeCharacterPositionRelative:(int)dx {
    const int width = [_delegate terminalSizeInCells].width;
    // Moving more than the width stops at the edge, as the width does. Clamping keeps the sum
    // from overflowing.
    const int proposed = [_delegate terminalCursorX] + MIN(dx, width);
    const int x = MIN(proposed, width);
    [_delegate terminalSetCursorX:x];
}

- (void)executeDECRequestMode:(int)mode {
    [[self promiseOfSettingForDECRequestMode:mode] then:^(NSNumber * _Nonnull value) {
        const iTermDECRPMSetting setting = [value intValue];
        [self.delegate terminalSendReport:[self decrpmForMode:mode setting:setting ansi:NO]];
    }];
}

- (void)executeDECRQPSR:(int)ps {
    switch (ps) {
        case 1:
            [self sendDECCIR];
            break;
        case 2:
            [self sendDECTABSR];
            break;
    }
}

- (void)executeDECRSPS_DECCIR:(NSString *)string {
    self.dirty = YES;
    BOOL ok = NO;
    const VT100OutputCursorInformation info = VT100OutputCursorInformationFromString(string, _vtLevel >= iTermEmulationLevel500, &ok);
    if (!ok) {
        return;
    }
    [self.delegate terminalSetCursorX:VT100OutputCursorInformationGetCursorX(info)];
    [self.delegate terminalSetCursorY:VT100OutputCursorInformationGetCursorY(info)];
    graphicRendition_.reversed = VT100OutputCursorInformationGetReverseVideo(info);
    graphicRendition_.blink = VT100OutputCursorInformationGetBlink(info);
    graphicRendition_.underline = VT100OutputCursorInformationGetUnderline(info);
    graphicRendition_.bold = VT100OutputCursorInformationGetBold(info);
    [self updateDefaultChar];
    if (self.wraparoundMode && VT100OutputCursorInformationGetAutowrapPending(info)) {
        [self.delegate terminalAdvanceCursorPastLastColumn];
    }
    self.originMode = VT100OutputCursorInformationGetOriginMode(info);
    if (VT100OutputCursorInformationGetLineDrawingMode(info)) {
        [self.delegate terminalSetCharset:self.charset toLineDrawingMode:YES];
    }
}

- (void)executeDECRSPS_DECTABSR:(NSString *)string {
    NSArray<NSNumber *> *stops = [[string componentsSeparatedByString:@"/"] mapWithBlock:^NSNumber *(NSString *ts) {
        if (ts.intValue <= 0) {
            return nil;
        }
        return @(ts.intValue);
    }];
    [self.delegate terminalSetTabStops:stops];
}

- (void)executeXTSETTCAP:(NSString *)term {
    // This rather sketchy algorithm comes from xterm's
    // isLegalTcapName. I'm not sure it does anything useful
    // at all, but perhaps it's there to avoid tickling bad
    // behavior in setupterm() so I'll keep it.
    for (NSUInteger i = 0; i < term.length; i++) {
        unichar c = [term characterAtIndex:i];
        if (c >= 127) {
            return;
        }
        if (!isgraph(c)) {
            return;
        }
        if (c == '\\' || c == '|' || c == '.' || c == ':' || c == '\'' || c == '"') {
            return;
        }
    }
    int ignored;
    char *temp = strdup(term.UTF8String);
    if (setupterm(temp, fileno(stdout), &ignored) == OK) {
        // We recognize this $TERM, ok to proceed.
        self.termType = term;
    }
    free(temp);
}

- (void)executePushColors:(VT100Token *)token {
    if (token.csi && token.csi->count > 0) {
        for (int i = 0; i < token.csi->count; i++) {
            [self xtermPushColors:token.csi->p[i]];
        }
    } else {
        [self xtermPushColors:-1];
    }
}

- (void)executePopColors:(VT100Token *)token {
    self.dirty = YES;
    VT100SavedColorsSlot *newColors = nil;
    if (token.csi->count > 0) {
        // Only the last parameter matters. Previous pops are completely over replaced by subsequent pops.
        newColors = [self xtermPopColors:token.csi->p[token.csi->count - 1]];
    } else {
        newColors = [self xtermPopColors:-1];
    }
    if (newColors) {
        [self.delegate terminalRestoreColorsFromSlot:newColors];
    }
}

- (void)executeReportColors:(VT100Token *)token {
    if (![_delegate terminalShouldSendReport:NO]) {
        return;
    }
    [_delegate terminalSendReport:[_output reportSavedColorsUsed:_savedColors.used largestUsed:_savedColors.last]];
}

// XTSAVE: CSI ? Pm s. Records whether each listed DEC private mode is set. Modes whose value
// can't be read (or that are permanently set or reset) are not recorded, so XTRESTORE leaves
// them alone.
- (void)executeXTSAVE:(VT100Token *)token {
    for (int i = 0; i < token.csi->count; i++) {
        const int mode = token.csi->p[i];
        if (mode <= 0) {
            continue;
        }
        __weak __typeof(self) weakSelf = self;
        [[self promiseOfSettingForDECRequestMode:mode] then:^(NSNumber * _Nonnull value) {
            [weakSelf didReadSetting:value.intValue forXTSAVEOfMode:mode];
        }];
    }
}

- (void)didReadSetting:(iTermDECRPMSetting)setting forXTSAVEOfMode:(int)mode {
    switch (setting) {
        case iTermDECRPMSettingSet:
            _xtsavedModes[@(mode)] = @YES;
            break;
        case iTermDECRPMSettingReset:
            _xtsavedModes[@(mode)] = @NO;
            break;
        default:
            DLog(@"Not saving DEC mode %d with setting %d", mode, (int)setting);
            break;
    }
}

// XTRESTORE: CSI ? Pm r. Puts each listed DEC private mode back the way XTSAVE found it.
- (void)executeXTRESTORE:(VT100Token *)token {
    for (int i = 0; i < token.csi->count; i++) {
        const int mode = token.csi->p[i];
        NSNumber *saved = _xtsavedModes[@(mode)];
        if (!saved) {
            continue;
        }
        VT100Token *setReset = [VT100Token token];
        setReset->type = saved.boolValue ? VT100CSI_DECSET : VT100CSI_DECRST;
        setReset.csi->count = 1;
        setReset.csi->p[0] = mode;
        [self executeDecSetReset:setReset];
    }
}

- (void)executeSetRequestGraphics:(VT100Token *)token {
    if (token.csi->count < 2) {
        return;
    }
    if (token.csi->p[1] == 3) {
        // Need 3 args for "set"
        if (token.csi->count < 3) {
            return;
        }
    }
    switch (token.csi->p[0]) {
        case 1:
            [self executeSetRequestNumberOfColorRegisters:token];
            break;
        case 2:
            [self executeSetRequestSixelGeometry:token];
            break;
        case 3:
            [self executeSetRequestReGISGeometry:token];
            break;
        default:
            [self sendGraphicsAttributeReportForToken:token status:1 value:@""];
            break;
    }
}

- (void)executeSetRequestNumberOfColorRegisters:(VT100Token *)token {
    switch (token.csi->p[1]) {
        case 1:
            [self executeReadNumberOfColorRegisters:token];
            break;
        case 2:
            [self executeResetNumberOfColorRegisters:token];
            break;
        case 3:
            [self executeSetNumberOfColorRegisters:token];
            break;
        case 4:
            [self executeReadMaximumValueOfNumberOfColorRegisters:token];
            break;
        default:
            [self sendGraphicsAttributeReportForToken:token status:2 value:@""];
            break;
    }
}

- (void)executeSetRequestSixelGeometry:(VT100Token *)token {
    switch (token.csi->p[1]) {
        case 1:
            [self executeReadSixelGeometry:token];
            break;
        case 2:
            [self executeResetSixelGeometry:token];
            break;
        case 3:
            [self executeSetSixelGeometry:token];
            break;
        case 4:
            [self executeReadMaximumValueOfSixelGeometry:token];
            break;
        default:
            [self sendGraphicsAttributeReportForToken:token status:2 value:@""];
            break;
    }
}

- (void)executeSetRequestReGISGeometry:(VT100Token *)token {
    [self sendGraphicsAttributeReportForToken:token status:1 value:@""];
}

- (void)executeReadNumberOfColorRegisters:(VT100Token *)token {
    // First arg after # gives the sixel register number. This is how I determined that
    // SIXEL_PALETTE_MAX corresponds to the number of registers.
    [self sendGraphicsAttributeReportForToken:token status:0 value:[@(SIXEL_PALETTE_MAX) stringValue]];
}

- (void)executeResetNumberOfColorRegisters:(VT100Token *)token {
    [self sendGraphicsAttributeReportForToken:token status:3 value:@""];
}

- (void)executeSetNumberOfColorRegisters:(VT100Token *)token {
    [self sendGraphicsAttributeReportForToken:token status:3 value:@""];
}

- (void)executeReadMaximumValueOfNumberOfColorRegisters:(VT100Token *)token {
    [self sendGraphicsAttributeReportForToken:token status:0 value:[@(SIXEL_PALETTE_MAX) stringValue]];
}

- (void)executeReadSixelGeometry:(VT100Token *)token {
    double scale = 0;
    const NSSize cellSize = [_delegate terminalCellSizeInPoints:&scale];
    const VT100GridSize size = [_delegate terminalSizeInCells];
    const int width = MIN(255, size.width);
    const int height = MIN(255, size.height);

    [self sendGraphicsAttributeReportForToken:token
                                       status:0
                                        value:[NSString stringWithFormat:@"%@;%@",
                                               @(width * cellSize.width * scale),
                                               @(height * cellSize.height * scale)]];
}

- (void)executeResetSixelGeometry:(VT100Token *)token {
    [self sendGraphicsAttributeReportForToken:token status:3 value:@""];
}

- (void)executeSetSixelGeometry:(VT100Token *)token {
    [self sendGraphicsAttributeReportForToken:token status:3 value:@""];
}

- (void)executeReadMaximumValueOfSixelGeometry:(VT100Token *)token {
    const int maxDimension = [self.delegate terminalMaximumTheoreticalImageDimension];
    [self sendGraphicsAttributeReportForToken:token status:0 value:[NSString stringWithFormat:@"%d;%d", maxDimension, maxDimension]];
}

- (void)executePushSGR:(VT100Token *)token {
    if (_sgrStackSize == VT100TerminalMaxSGRStackEntries) {
        return;
    }
    self.dirty = YES;
    _sgrStack[_sgrStackSize].graphicRendition = self.graphicRendition;
    int j = 0;
    if (token.csi->count == 0) {
        const int values[] = {
            VT100SGRStackAttributeBold,
            VT100SGRStackAttributeFaint,
            VT100SGRStackAttributeItalicized,
            VT100SGRStackAttributeUnderlined,
            VT100SGRStackAttributeBlink,
            VT100SGRStackAttributeInverse,
            VT100SGRStackAttributeInvisible,
            VT100SGRStackAttributeStrikethrough,
            VT100SGRStackAttributeDoubleUnderline,
            VT100SGRStackAttributeForegroundColor,
            VT100SGRStackAttributeBackgroundColor,
        };
        for (int i = 0; i < sizeof(values) / sizeof(*values); i++) {
            _sgrStack[_sgrStackSize].elements[j++] = values[i];
        }
    } else {
        for (int i = 0; i < token.csi->count; i++) {
            const int attr = token.csi->p[i];
            _sgrStack[_sgrStackSize].elements[j++] = attr;
        }
    }
    _sgrStack[_sgrStackSize].numElements = j;
    _sgrStackSize += 1;
}

- (void)executePopSGR {
    if (_sgrStackSize == 0) {
        return;
    }
    self.dirty = YES;
    _sgrStackSize -= 1;
    VT100TerminalSGRStackEntry entry = _sgrStack[_sgrStackSize];

    VT100Token *token = [VT100Token token];
    token->type = VT100CSI_SGR;
    token.string = nil;

    VT100UnderlineStyle desiredUnderlineStyle = 0;
    int wantUnderline = -1;  // -1: no opinion, 0: no, 1: yes

    for (int i = 0; i < entry.numElements; i++) {
        switch (entry.elements[i]) {
            case VT100SGRStackAttributeBold:
                graphicRendition_.bold = entry.graphicRendition.bold;
                break;

            case VT100SGRStackAttributeFaint:
                graphicRendition_.faint = entry.graphicRendition.faint;
                break;

            case VT100SGRStackAttributeItalicized:
                graphicRendition_.italic = entry.graphicRendition.italic;
                break;

            case VT100SGRStackAttributeUnderlined:
                if (entry.graphicRendition.underline && (entry.graphicRendition.underlineStyle == VT100UnderlineStyleSingle ||
                                                         entry.graphicRendition.underlineStyle == VT100UnderlineStyleCurly ||
                                                         entry.graphicRendition.underlineStyle == VT100UnderlineStyleDouble ||
                                                         entry.graphicRendition.underlineStyle == VT100UnderlineStyleDotted ||
                                                         entry.graphicRendition.underlineStyle == VT100UnderlineStyleDashed)) {
                    wantUnderline = 1;
                    desiredUnderlineStyle = entry.graphicRendition.underlineStyle;
                } else if (!entry.graphicRendition.underline) {
                    wantUnderline = 0;
                }
                break;

            case VT100SGRStackAttributeBlink:
                graphicRendition_.blink = entry.graphicRendition.blink;
                break;

            case VT100SGRStackAttributeInverse:
                graphicRendition_.reversed = entry.graphicRendition.reversed;
                break;

            case VT100SGRStackAttributeInvisible:
                graphicRendition_.invisible = entry.graphicRendition.invisible;
                break;

            case VT100SGRStackAttributeStrikethrough:
                graphicRendition_.strikethrough = entry.graphicRendition.strikethrough;
                break;

            case VT100SGRStackAttributeDoubleUnderline:
                if (entry.graphicRendition.underline && entry.graphicRendition.underlineStyle == VT100UnderlineStyleDouble) {
                    wantUnderline = 1;
                    desiredUnderlineStyle = entry.graphicRendition.underlineStyle;
                } else if (!entry.graphicRendition.underline) {
                    wantUnderline = 0;
                }
                break;

            case VT100SGRStackAttributeForegroundColor:
                graphicRendition_.fgColorMode = entry.graphicRendition.fgColorMode;
                graphicRendition_.fgColorCode = entry.graphicRendition.fgColorCode;
                graphicRendition_.fgGreen = entry.graphicRendition.fgGreen;
                graphicRendition_.fgBlue = entry.graphicRendition.fgBlue;
                break;

            case VT100SGRStackAttributeBackgroundColor:
                graphicRendition_.bgColorMode = entry.graphicRendition.bgColorMode;
                graphicRendition_.bgColorCode = entry.graphicRendition.bgColorCode;
                graphicRendition_.bgGreen = entry.graphicRendition.bgGreen;
                graphicRendition_.bgBlue = entry.graphicRendition.bgBlue;
                break;
        }
        if (wantUnderline != -1) {
            graphicRendition_.underline = !!wantUnderline;
            if (wantUnderline) {
                graphicRendition_.underlineStyle = desiredUnderlineStyle;
            }
        }
    }
    [self updateDefaultChar];
}

- (void)executeDECSCPP:(int)param {
    int cols = 0;
    switch (param) {
        case 0:
        case 80:
            cols = 80;
            break;
        case 132:
            cols = 132;
            break;
    }
    if (cols == 0) {
        return;
    }
    self.columnMode = (cols == 132);
    [self setWidth:cols
    preserveScreen:YES
    updateRegions:NO
      moveCursorTo:VT100GridCoordMake(-1, -1)
        completion:nil];
}

- (void)executeDECSNLS:(int)rows {
    if (rows <= 0 || rows >= 256) {
        return;
    }
    [_delegate terminalSetRows:rows andColumns:-1];
}

- (void)executeSetConformanceLevel:(int)level {
    DLog(@"%d", level);
    if (level < 61 || level > 65) {
        return;
    }
    // See note in xterm's code for CASE_DECSCL. There is conflicting info about whether this should
    // do a soft or hard reset. They do a soft reset.
    [self softReset];
    [self setEmulationLevel:100 * (level - 60)];
}

- (void)executeAPC:(VT100Token *)token {
    if (_tmuxMode) {
        // tmux uses/used to use APC for setting the title.
        [_delegate terminalSetWindowTitle:[[self sanitizedTitle:[self stringBeforeNewline:token.string]] stringByReplacingControlCharactersWithCaretLetter]];
        return;
    }
    if ([token.string hasPrefix:@"G"]) {
        iTermKittyImageCommand *command = [[iTermKittyImageCommand alloc] initWithAPCString:[token.string substringFromIndex:1]];
        if (!command) {
            return;
        }
        [_delegate terminalDidReceiveKittyImageCommand:command];
    }
}

- (iTermEmulationLevel)emulationLevel {
    return _vtLevel;
}

- (void)setEmulationLevel:(iTermEmulationLevel)level {
    _vtLevel = level;
    _output.emulationLevel = _vtLevel;
    RLog(@"Set vt level to %@", @(_vtLevel));
}

- (void)sendGraphicsAttributeReportForToken:(VT100Token *)token
                                     status:(int)status
                                      value:(NSString *)value {
    if (![_delegate terminalShouldSendReport:NO]) {
        return;
    }
    [_delegate terminalSendReport:[_output reportGraphicsAttributeWithItem:token.csi->p[0]
                                                                    status:status
                                                                     value:value]];
}

// Valuie is either -1 to push a color on top of the stack or a 1-based index into an existing stack.
- (void)xtermPushColors:(int)value {
    VT100SavedColorsSlot *slot = [self.delegate terminalSavedColorsSlot];
    if (!slot) {
        return;
    }
    if (value == 0) {
        return;
    }
    self.dirty = YES;
    if (value < 0) {
        [_savedColors push:slot];
    } else {
        [_savedColors setSlot:slot at:value - 1];
    }
}

- (VT100SavedColorsSlot *)xtermPopColors:(int)value {
    return value <= 0 ? [_savedColors pop] : [_savedColors slotAt:value - 1];
}

- (void)sendDECCIR {
    if ([_delegate terminalShouldSendReport:NO]) {
        const int width = [_delegate terminalSizeInCells].width;
        const int x = _delegate.terminalCursorX;
        const BOOL lineDrawingMode = [_delegate terminalLineDrawingFlagForCharset:self.charset];
        VT100OutputCursorInformation info =
        VT100OutputCursorInformationCreate([_delegate terminalCursorY],
                                           MIN(width, x),
                                           self.graphicRendition.reversed,
                                           self.graphicRendition.blink,
                                           self.graphicRendition.underline,
                                           self.graphicRendition.bold,
                                           // As in xterm, a wrap is pending even with autowrap off.
                                           [_delegate terminalWillAutoWrap],
                                           lineDrawingMode,
                                           self.originMode);
        [_delegate terminalSendReport:[self.output reportCursorInformation:info]];
    }
}

- (void)sendDECTABSR {
    if ([_delegate terminalShouldSendReport:NO]) {
        [_delegate terminalSendReport:[self.output reportTabStops:[_delegate terminalTabStops]]];
    }
}

static iTermDECRPMSetting VT100TerminalDECRPMSettingFromBoolean(BOOL flag) {
    return flag ? iTermDECRPMSettingSet : iTermDECRPMSettingReset;
}

// Number is a iTermDECRPMSetting
static iTermPromise<NSNumber *> *VT100TerminalPromiseOfDECRPMSettingFromBoolean(BOOL flag) {
    return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
        [seal fulfill:@(VT100TerminalDECRPMSettingFromBoolean(flag))];
    }];
};

- (iTermDECRPMSetting)settingForANSIRequestMode:(int)mode {
    switch (mode) {
        case 4:
            return VT100TerminalDECRPMSettingFromBoolean(self.insertMode);
        case 8:  // BDSM
            // With right-to-left support off nothing is ever reordered, which
            // is permanently explicit mode.
            if ([iTermPreferences bidiEnabled] &&
                [iTermAdvancedSettingsModel honorBidiSupportModeEscapeSequence]) {
                return VT100TerminalDECRPMSettingFromBoolean(self.bidiSupportMode);
            }
            break;
        case 12:
            return VT100TerminalDECRPMSettingFromBoolean(self.sendReceiveMode);
        case 20:  // LNM
            return VT100TerminalDECRPMSettingFromBoolean(self.lineFeedMode);
    }
    return iTermDECRPMSettingPermanentlyReset;
}

// The number is a iTermDECRPMSetting
- (iTermPromise<NSNumber *> *)promiseOfSettingForDECRequestMode:(int)mode {
    switch (mode) {
        case 1:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.cursorMode);
        case 2:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(YES);
        case 3:
            if (self.allowColumnMode) {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.columnMode);
            } else {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean(NO);
            }
        case 4:
            // Smooth vs jump scrolling. Not supported.
            break;
        case 5:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.reverseVideo);
        case 6:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.originMode);
        case 7:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.wraparoundMode);
        case 8:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.autorepeatMode);
        case 9:
            // TODO: This should send mouse x&y on button press.
            break;
        case 12: {
            iTermPromise<NSNumber *> *blinkPromise = [self.delegate terminalCursorIsBlinkingPromise];
            return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
                [blinkPromise then:^(NSNumber * _Nonnull value) {
                    [seal fulfill:@(VT100TerminalDECRPMSettingFromBoolean(value.boolValue))];
                }];
            }];
        }
        case 20:
            // This used to be the setter for "line mode", but it wasn't used and it's not
            // supported by xterm. Seemed to have something to do with CR vs LF.
            break;
        case 25: {
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean([self.delegate terminalCursorVisible]);
        }
        case 40:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.allowColumnMode);
        case 41:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.moreFix);
        case 45:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.reverseWraparoundMode);
        case 1047:
        case 1049:
        case 47:
            // alternate screen buffer mode
            if (self.disableSmcupRmcup) {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean(NO);
            } else {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.softAlternateScreenMode);
            }
        case 66:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.keypadMode);

        case 69:
            if (_vtLevel >= iTermEmulationLevel400) {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean([_delegate terminalUseColumnScrollRegion]);
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;

        case 80:
            if (_vtLevel >= iTermEmulationLevel300) {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.sixelDisplayMode);
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
        case 95:  // DECNCSM
            if (_vtLevel >= iTermEmulationLevel500) {
                return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.preserveScreenOnDECCOLM);
            } else {
                RLog(@"vtlevel %@ denied", @(_vtLevel));
            }
            break;
        case 1000:
        case 1001:
        case 1002:
        case 1003:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.mouseMode + 1000 == mode);

        case 1004:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.reportFocus && [_delegate terminalFocusReportingAllowed]);

        case 1005:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.mouseFormat == MOUSE_FORMAT_XTERM_EXT);

        case 1006:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.mouseFormat == MOUSE_FORMAT_SGR);

        case 1007:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.alternateScrollMode);

        case 1015:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.mouseFormat == MOUSE_FORMAT_URXVT);

        case 1016:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.mouseFormat == MOUSE_FORMAT_SGR_PIXEL);

        case 1036:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.metaSendsEscape);

        case 1048:
            // lol xterm always returns that this is set, but not with the "permanently set" code.
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(YES);

        case 1337:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.reportKeyUp);

        case 2004:
            // Set bracketed paste mode
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.bracketedPasteMode);

        case 2026:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.synchronizedUpdates);

        case 2031:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.sendUnsolicitedDarkModeDSR);

        case 2048:
            return VT100TerminalPromiseOfDECRPMSettingFromBoolean(self.sendResizeNotifications);
    }
    return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
        [seal fulfill:@(iTermDECRPMSettingPermanentlyReset)];
    }];
}

- (NSString *)substringAfterSpaceInString:(NSString *)string {
    NSInteger i = [string rangeOfString:@" "].location;
    if (i == NSNotFound) {
        return nil;
    } else {
        return [string substringFromIndex:i + 1];
    }
}

- (void)pushUnicodeVersion:(NSString *)label {
    self.dirty = YES;
    label = [self substringAfterSpaceInString:label];
    [_unicodeVersionStack addObject:@[ label ?: @"", @([_delegate terminalUnicodeVersion]) ]];
}

- (void)popUnicodeVersion:(NSString *)label {
    self.dirty = YES;
    label = [self substringAfterSpaceInString:label];
    while (_unicodeVersionStack.count > 0) {
        id entry = [_unicodeVersionStack lastObject];
        [_unicodeVersionStack removeLastObject];

        NSNumber *value = nil;
        NSString *entryLabel = nil;
        if ([entry isKindOfClass:[NSNumber class]]) {
            // A restored value might have just a number. New values are always an array.
            value = entry;
        } else {
            entryLabel = [entry objectAtIndex:0];
            value = [entry objectAtIndex:1];
        }
        if (label.length == 0 || [label isEqualToString:entryLabel]) {
            [_delegate terminalSetUnicodeVersion:value.integerValue];
            return;
        }
    }
}

+ (NSDictionary *)dictionaryForGraphicRendition:(VT100GraphicRendition)graphicRendition {
    NSMutableDictionary *dict = [@{
        kGraphicRenditionBoldKey: @(graphicRendition.bold),
        kGraphicRenditionBlinkKey: @(graphicRendition.blink),
        kGraphicRenditionInvisibleKey: @(graphicRendition.invisible),
        kGraphicRenditionUnderlineKey: @(graphicRendition.underline),
        kGraphicRenditionStrikethroughKey: @(graphicRendition.strikethrough),
        kGraphicRenditionUnderlineStyle: @(graphicRendition.underlineStyle),
        kGraphicRenditionReversedKey: @(graphicRendition.reversed),
        kGraphicRenditionFaintKey: @(graphicRendition.faint),
        kGraphicRenditionItalicKey: @(graphicRendition.italic),
        kGraphicRenditionForegroundColorCodeKey: @(graphicRendition.fgColorCode),
        kGraphicRenditionForegroundGreenKey: @(graphicRendition.fgGreen),
        kGraphicRenditionForegroundBlueKey: @(graphicRendition.fgBlue),
        kGraphicRenditionForegroundModeKey: @(graphicRendition.fgColorMode),
        kGraphicRenditionBackgroundColorCodeKey: @(graphicRendition.bgColorCode),
        kGraphicRenditionBackgroundGreenKey: @(graphicRendition.bgGreen),
        kGraphicRenditionBackgroundBlueKey: @(graphicRendition.bgBlue),
        kGraphicRenditionBackgroundModeKey: @(graphicRendition.bgColorMode),
        kGraphicRenditionHasUnderlineColorKey: @(graphicRendition.hasUnderlineColor),
        kGraphicRenditionUnderlineColorCodeKey: @(graphicRendition.underlineColor.red),
        kGraphicRenditionUnderlineGreenKey: @(graphicRendition.underlineColor.green),
        kGraphicRenditionUnderlineBlueKey: @(graphicRendition.underlineColor.blue),
        kGraphicRenditionUnderlineModeKey: @(graphicRendition.underlineColor.mode),
    } mutableCopy];
    // Dual-mode fields are written only when set. Single-color renditions
    // produce a dict with the same shape older iTerm2 wrote.
    if (graphicRendition.hasDualModeFg) {
        dict[kGraphicRenditionHasDualModeFgKey] = @YES;
        dict[kGraphicRenditionFgDarkColorCodeKey] = @(graphicRendition.fgDarkColorCode);
        dict[kGraphicRenditionFgDarkGreenKey] = @(graphicRendition.fgDarkGreen);
        dict[kGraphicRenditionFgDarkBlueKey] = @(graphicRendition.fgDarkBlue);
        dict[kGraphicRenditionFgDarkModeKey] = @(graphicRendition.fgDarkColorMode);
    }
    if (graphicRendition.hasDualModeBg) {
        dict[kGraphicRenditionHasDualModeBgKey] = @YES;
        dict[kGraphicRenditionBgDarkColorCodeKey] = @(graphicRendition.bgDarkColorCode);
        dict[kGraphicRenditionBgDarkGreenKey] = @(graphicRendition.bgDarkGreen);
        dict[kGraphicRenditionBgDarkBlueKey] = @(graphicRendition.bgDarkBlue);
        dict[kGraphicRenditionBgDarkModeKey] = @(graphicRendition.bgDarkColorMode);
    }
    // Written only when set, so other renditions keep the shape older versions wrote.
    if (graphicRendition.overline) {
        dict[kGraphicRenditionOverlineKey] = @YES;
    }
    if (graphicRendition.hasUnderlineColor && graphicRendition.underlineColor.hasDarkVariant) {
        dict[kGraphicRenditionHasDarkUnderlineKey] = @YES;
        dict[kGraphicRenditionUnderlineDarkRedKey] = @(graphicRendition.underlineColor.redDark);
        dict[kGraphicRenditionUnderlineDarkGreenKey] = @(graphicRendition.underlineColor.greenDark);
        dict[kGraphicRenditionUnderlineDarkBlueKey] = @(graphicRendition.underlineColor.blueDark);
    }
    return dict;
}

+ (VT100GraphicRendition)graphicRenditionFromDictionary:(NSDictionary *)dict {
    VT100GraphicRendition graphicRendition = { 0 };
    graphicRendition.bold = [dict[kGraphicRenditionBoldKey] boolValue];
    graphicRendition.blink = [dict[kGraphicRenditionBlinkKey] boolValue];
    graphicRendition.invisible = [dict[kGraphicRenditionInvisibleKey] boolValue];
    graphicRendition.underline = [dict[kGraphicRenditionUnderlineKey] boolValue];
    graphicRendition.strikethrough = [dict[kGraphicRenditionStrikethroughKey] boolValue];
    graphicRendition.underlineStyle = [dict[kGraphicRenditionUnderlineStyle] unsignedIntegerValue];
    graphicRendition.reversed = [dict[kGraphicRenditionReversedKey] boolValue];
    graphicRendition.faint = [dict[kGraphicRenditionFaintKey] boolValue];
    graphicRendition.italic = [dict[kGraphicRenditionItalicKey] boolValue];

    graphicRendition.fgColorCode = [dict[kGraphicRenditionForegroundColorCodeKey] intValue];
    graphicRendition.fgGreen = [dict[kGraphicRenditionForegroundGreenKey] intValue];
    graphicRendition.fgBlue = [dict[kGraphicRenditionForegroundBlueKey] intValue];
    graphicRendition.fgColorMode = [dict[kGraphicRenditionForegroundModeKey] intValue];

    graphicRendition.bgColorCode = [dict[kGraphicRenditionBackgroundColorCodeKey] intValue];
    graphicRendition.bgGreen = [dict[kGraphicRenditionBackgroundGreenKey] intValue];
    graphicRendition.bgBlue = [dict[kGraphicRenditionBackgroundBlueKey] intValue];
    graphicRendition.bgColorMode = [dict[kGraphicRenditionBackgroundModeKey] intValue];

    graphicRendition.hasUnderlineColor = [dict[kGraphicRenditionHasUnderlineColorKey] boolValue];
    graphicRendition.underlineColor.red = [dict[kGraphicRenditionUnderlineColorCodeKey] intValue];
    graphicRendition.underlineColor.green = [dict[kGraphicRenditionUnderlineGreenKey] intValue];
    graphicRendition.underlineColor.blue = [dict[kGraphicRenditionUnderlineBlueKey] intValue];
    graphicRendition.underlineColor.mode = [dict[kGraphicRenditionUnderlineModeKey] intValue];
    graphicRendition.overline = [dict[kGraphicRenditionOverlineKey] boolValue];

    // Dual-mode fields. Missing keys (older state files) default to NO/0
    // via boolValue/intValue on nil, so a single-color rendition is fully
    // restored without phantom dark variants.
    if ([dict[kGraphicRenditionHasDualModeFgKey] boolValue]) {
        graphicRendition.hasDualModeFg = YES;
        graphicRendition.fgDarkColorCode = [dict[kGraphicRenditionFgDarkColorCodeKey] intValue];
        graphicRendition.fgDarkGreen = [dict[kGraphicRenditionFgDarkGreenKey] intValue];
        graphicRendition.fgDarkBlue = [dict[kGraphicRenditionFgDarkBlueKey] intValue];
        graphicRendition.fgDarkColorMode = [dict[kGraphicRenditionFgDarkModeKey] intValue];
    }
    if ([dict[kGraphicRenditionHasDualModeBgKey] boolValue]) {
        graphicRendition.hasDualModeBg = YES;
        graphicRendition.bgDarkColorCode = [dict[kGraphicRenditionBgDarkColorCodeKey] intValue];
        graphicRendition.bgDarkGreen = [dict[kGraphicRenditionBgDarkGreenKey] intValue];
        graphicRendition.bgDarkBlue = [dict[kGraphicRenditionBgDarkBlueKey] intValue];
        graphicRendition.bgDarkColorMode = [dict[kGraphicRenditionBgDarkModeKey] intValue];
    }
    if (graphicRendition.hasUnderlineColor &&
        [dict[kGraphicRenditionHasDarkUnderlineKey] boolValue]) {
        graphicRendition.underlineColor.hasDarkVariant = YES;
        graphicRendition.underlineColor.redDark = [dict[kGraphicRenditionUnderlineDarkRedKey] intValue];
        graphicRendition.underlineColor.greenDark = [dict[kGraphicRenditionUnderlineDarkGreenKey] intValue];
        graphicRendition.underlineColor.blueDark = [dict[kGraphicRenditionUnderlineDarkBlueKey] intValue];
    }

    return graphicRendition;
}

- (NSDictionary *)dictionaryForSavedCursor:(VT100SavedCursor)savedCursor {
    NSMutableArray *lineDrawingArray = [NSMutableArray array];
    for (int i = 0; i < NUM_CHARSETS; i++) {
        [lineDrawingArray addObject:@(savedCursor.lineDrawing[i])];
    }
    return @{ kSavedCursorPositionKey: [NSDictionary dictionaryWithGridCoord:savedCursor.position],
              kSavedCursorCharsetKey: @(savedCursor.charset),
              kSavedCursorLineDrawingArrayKey: lineDrawingArray,
              kSavedCursorGraphicRenditionKey: [VT100Terminal dictionaryForGraphicRendition:savedCursor.graphicRendition],
              kSavedCursorOriginKey: @(savedCursor.origin),
              kSavedCursorWraparoundKey: @(savedCursor.wraparound),
              kSavedCursorUnicodeVersion: @(savedCursor.unicodeVersion),
              kSavedCursorProtectedMode: @(savedCursor.protectedMode),
              kSavedCursorInvalid: @(savedCursor.invalid)
    };
}

- (VT100SavedCursor)savedCursorFromDictionary:(NSDictionary *)dict {
    VT100SavedCursor savedCursor;
    savedCursor.position = [dict[kSavedCursorPositionKey] gridCoord];
    savedCursor.charset = [dict[kSavedCursorCharsetKey] intValue];
    for (int i = 0; i < NUM_CHARSETS && i < [(NSArray *)dict[kSavedCursorLineDrawingArrayKey] count]; i++) {
        NSNumber *n = [dict[kSavedCursorLineDrawingArrayKey] objectAtIndex:i];
        savedCursor.lineDrawing[i] = [n boolValue];
    }
    savedCursor.graphicRendition = [VT100Terminal graphicRenditionFromDictionary:dict[kSavedCursorGraphicRenditionKey]];
    savedCursor.origin = [dict[kSavedCursorOriginKey] boolValue];
    savedCursor.wraparound = [dict[kSavedCursorWraparoundKey] boolValue];
    savedCursor.unicodeVersion = [dict[kSavedCursorUnicodeVersion] integerValue];
    savedCursor.protectedMode = [dict[kSavedCursorProtectedMode] unsignedIntegerValue];
    savedCursor.invalid = [dict[kSavedCursorInvalid] boolValue];

    return savedCursor;
}

- (NSDictionary *)stateDictionary {
    NSDictionary *dict =
        @{ kTerminalStateTermTypeKey: self.termType ?: [NSNull null],
           kTerminalStateAnswerBackStringKey: self.answerBackString ?: [NSNull null],
           kTerminalStateStringEncodingKey: @(self.encoding),
           kTerminalStateCanonicalEncodingKey: @(self.canonicalEncoding),
           kTerminalStateReportFocusKey: @(self.reportFocus),
           kTerminalStateReverseVideoKey: @(self.reverseVideo),
           kTerminalStateOriginModeKey: @(self.originMode),
           kTerminalStateMoreFixKey: @(self.moreFix),
           kTerminalStateWraparoundModeKey: @(self.wraparoundMode),
           kTerminalStateReverseWraparoundModeKey: @(self.reverseWraparoundMode),
           kTerminalStateIsAnsiKey: @(self.isAnsi),
           kTerminalStateAutorepeatModeKey: @(self.autorepeatMode),
           kTerminalStateBidiSupportModeKey: @(self.bidiSupportMode),
           kTerminalStateBidiDirectionHintKey: @(self.bidiDirectionHint),
           kTerminalStateInsertModeKey: @(self.insertMode),
           kTerminalStateLineFeedModeKey: @(self.lineFeedMode),
           kTerminalStateSendReceiveModeKey: @(self.sendReceiveMode),
           kTerminalStateCharsetKey: @(self.charset),
           kTerminalStateMouseModeKey: @(self.mouseMode),
           kTerminalStatePreviousMouseModeKey: @(_previousMouseMode),
           kTerminalStateMouseFormatKey: @(self.mouseFormat),
           kTerminalStateCursorModeKey: @(self.cursorMode),
           kTerminalStateKeypadModeKey: @(self.keypadMode),
           kTerminalStatesixelDisplayModeModeKey: @(self.sixelDisplayMode),
           kTerminalStateReportKeyUp: @(self.reportKeyUp),
           kTerminalStateMetaSendsEscape: @(self.metaSendsEscape),
           kTerminalStateAlternateScrollMode: @(self.alternateScrollMode),
           kTerminalStateSGRStack: [self sgrStack],
           kTerminalStateDECSACE: @(_decsaceRectangleMode),
           kTerminalStateSendModifiers: _sendModifiers ?: @[],
           kTerminalStateKeyReportingFlags: @(_mainKeyReportingFlags),
           kTerminalStateAlternateKeyReportingFlags: @(_alternateKeyReportingFlags),
           kTerminalStateKeyReportingModeStack_Main: _mainKeyReportingModeStack.copy,
           kTerminalStateKeyReportingModeStack_Alternate: _alternateKeyReportingModeStack.copy,
           kTerminalStateAllowKeypadModeKey: @(self.allowKeypadMode),
           kTerminalStateAllowPasteBracketing: @(self.allowPasteBracketing),
           kTerminalStateBracketedPasteModeKey: @(self.bracketedPasteMode),
           kTerminalStateAnsiModeKey: @YES,  // For compatibility with downgrades; older versions need this for DECRQM.
           kTerminalStateNumLockKey: @(numLock_),
           kTerminalStateGraphicRenditionKey: [VT100Terminal dictionaryForGraphicRendition:graphicRendition_],
           kTerminalStateMainSavedCursorKey: [self dictionaryForSavedCursor:mainSavedCursor_],
           kTerminalStateAltSavedCursorKey: [self dictionaryForSavedCursor:altSavedCursor_],
           kTerminalStateAllowColumnModeKey: @(self.allowColumnMode),
           kTerminalStateColumnModeKey: @(self.columnMode),
           kTerminalStateDisableSMCUPAndRMCUPKey: @(self.disableSmcupRmcup),
           kTerminalStateSoftAlternateScreenModeKey: @(_softAlternateScreenMode),
           kTerminalStateInCommandKey: @(inCommand_),
           kTerminalStateUnicodeVersionStack: _unicodeVersionStack,
           kTerminalStateSynchronizedUpdates: @(self.synchronizedUpdates),
           kTerminalStateResizeNotifications: @(self.sendResizeNotifications),
           kTerminalStateSendUnsolicitedDarkModeDSRNotifications: @(self.sendUnsolicitedDarkModeDSR),
           kTerminalStatePreserveScreenOnDECCOLM: @(self.preserveScreenOnDECCOLM),
           kTerminalStateSavedColors: _savedColors.plist,
           kTerminalStateProtectedMode: @(_protectedMode),
           kTerminalStateBlockIDList: self.currentBlockIDList ?: [NSNull null],
           kTerminalStateLiteralMode: @(self.literalMode),
           kTerminalStateVTLevel: @(_vtLevel),
        };
    return [dict dictionaryByRemovingNullValues];
}

- (void)setStateFromDictionary:(NSDictionary *)dict {
    if (!dict) {
        return;
    }
    self.dirty = YES;
    NSString *savedTermType = [dict[kTerminalStateTermTypeKey] nilIfNull];
    if (savedTermType) {
        self.termType = savedTermType;
    }

    self.answerBackString = dict[kTerminalStateAnswerBackStringKey];
    if ([self.answerBackString isKindOfClass:[NSNull class]]) {
        self.answerBackString = nil;
    }

    self.encoding = [dict[kTerminalStateStringEncodingKey] unsignedIntegerValue];
    self.canonicalEncoding = [dict[kTerminalStateCanonicalEncodingKey] unsignedIntegerValue];
    self.reportFocus = [dict[kTerminalStateReportFocusKey] boolValue];
    self.reverseVideo = [dict[kTerminalStateReverseVideoKey] boolValue];
    self.originMode = [dict[kTerminalStateOriginModeKey] boolValue];
    self.moreFix = [dict[kTerminalStateMoreFixKey] boolValue];
    self.wraparoundMode = [dict[kTerminalStateWraparoundModeKey] boolValue];
    self.reverseWraparoundMode = [dict[kTerminalStateReverseWraparoundModeKey] boolValue];
    self.isAnsi = [dict[kTerminalStateIsAnsiKey] boolValue];
    self.autorepeatMode = [dict[kTerminalStateAutorepeatModeKey] boolValue];
    // Older state dictionaries lack the key; the default is implicit mode.
    NSNumber *bidiSupportMode = dict[kTerminalStateBidiSupportModeKey];
    self.bidiSupportMode = bidiSupportMode ? bidiSupportMode.boolValue : YES;
    self.bidiDirectionHint = (iTermBidiDirection)[dict[kTerminalStateBidiDirectionHintKey] intValue];
    self.insertMode = [dict[kTerminalStateInsertModeKey] boolValue];
    self.lineFeedMode = [dict[kTerminalStateLineFeedModeKey] boolValue];
    self.sendReceiveMode = [dict[kTerminalStateSendReceiveModeKey] boolValue];
    self.charset = [dict[kTerminalStateCharsetKey] intValue];
    self.mouseMode = [dict[kTerminalStateMouseModeKey] intValue];
    _previousMouseMode = [dict[kTerminalStatePreviousMouseModeKey] ?: @(MOUSE_REPORTING_NORMAL) intValue];
    self.mouseFormat = [dict[kTerminalStateMouseFormatKey] intValue];
    self.cursorMode = [dict[kTerminalStateCursorModeKey] boolValue];
    self.keypadMode = [dict[kTerminalStateKeypadModeKey] boolValue];
    self.sixelDisplayMode = [dict[kTerminalStatesixelDisplayModeModeKey] boolValue];
    self.reportKeyUp = [dict[kTerminalStateReportKeyUp] boolValue];
    self.metaSendsEscape = [dict[kTerminalStateMetaSendsEscape] boolValue];
    self.alternateScrollMode = [dict[kTerminalStateAlternateScrollMode] boolValue];
    [self setSGRStack:dict[kTerminalStateSGRStack]];
    _decsaceRectangleMode = [dict[kTerminalStateDECSACE] boolValue];
    self.sendResizeNotifications = [dict[kTerminalStateResizeNotifications] boolValue];
    self.sendUnsolicitedDarkModeDSR = [dict[kTerminalStateSendUnsolicitedDarkModeDSRNotifications] boolValue];
    self.synchronizedUpdates = [dict[kTerminalStateSynchronizedUpdates] boolValue];
    self.preserveScreenOnDECCOLM = [dict[kTerminalStatePreserveScreenOnDECCOLM] boolValue];
    _savedColors = [VT100SavedColors fromData:[NSData castFrom:dict[kTerminalStateSavedColors]]] ?: [[VT100SavedColors alloc] init];
    self.protectedMode = [dict[kTerminalStateProtectedMode] unsignedIntegerValue];
    self.currentBlockIDList = [NSString castFrom:dict[kTerminalStateBlockIDList]];
    self.literalMode = [dict[kTerminalStateLiteralMode] boolValue];
    _vtLevel = [dict[kTerminalStateVTLevel] integerValue] ?: iTermEmulationLevel500;

    // Restore the saved send-modifier state. Slot 4 is the xterm modifyOtherKeys
    // level (CSI > 4 ; m). This must be read back: an app inside a session that
    // survives across a relaunch (e.g. a tmux client under iTermServer with
    // session restoration on) never re-emits the enable, because tmux only sends
    // it on client attach and there is no query sequence to re-derive it. Without
    // this, the mode is silently lost on every restore. The bare assignment is
    // deliberate: keyReportingFlags and the reporting-mode stacks are restored
    // separately below, so we don't want the live parse path's side effect of
    // zeroing them.
    NSArray<NSNumber *> *savedSendModifiers = [NSArray castFrom:dict[kTerminalStateSendModifiers]];
    if (savedSendModifiers) {
        self.sendModifiers = [savedSendModifiers mutableCopy];
    }
    if (!_sendModifiers) {
        self.sendModifiers = [@[ @-1, @-1, @-1, @-1, @-1 ] mutableCopy];
    } else {
        while (_sendModifiers.count < NUM_MODIFIABLE_RESOURCES) {
            [_sendModifiers addObject:@-1];
        }
    }
    NSNumber *krf = dict[kTerminalStateKeyReportingFlags];
    if (!krf) {
        _mainKeyReportingFlags = [self.sendModifiers[4] unsignedIntegerValue];
    } else {
        _mainKeyReportingFlags = krf.unsignedIntegerValue;
    }
    NSNumber *alternateKRF = [NSNumber castFrom:dict[kTerminalStateAlternateKeyReportingFlags]];
    // State saved before the screens had separate base values had one value shared by both.
    _alternateKeyReportingFlags = alternateKRF ? alternateKRF.unsignedIntegerValue : _mainKeyReportingFlags;
    if ([dict[kTerminalStateKeyReportingModeStack_Deprecated] isKindOfClass:[NSArray class]]) {
        // Migration code path for deprecated key.
        _mainKeyReportingModeStack = [dict[kTerminalStateKeyReportingModeStack_Deprecated] mutableCopy];
        _alternateKeyReportingModeStack = [dict[kTerminalStateKeyReportingModeStack_Deprecated] mutableCopy];
    } else {
        //  Modern code path.
        if ([dict[kTerminalStateKeyReportingModeStack_Main] isKindOfClass:[NSArray class]]) {
            _mainKeyReportingModeStack = [dict[kTerminalStateKeyReportingModeStack_Main] mutableCopy];
        }
        if ([dict[kTerminalStateKeyReportingModeStack_Alternate] isKindOfClass:[NSArray class]]) {
            _alternateKeyReportingModeStack = [dict[kTerminalStateKeyReportingModeStack_Alternate] mutableCopy];
        }
    }
    self.allowKeypadMode = [dict[kTerminalStateAllowKeypadModeKey] boolValue];
    self.allowPasteBracketing = [dict[kTerminalStateAllowPasteBracketing] boolValue];

    self.bracketedPasteMode = [dict[kTerminalStateBracketedPasteModeKey] boolValue];
    numLock_ = [dict[kTerminalStateNumLockKey] boolValue];
    graphicRendition_ = [VT100Terminal graphicRenditionFromDictionary:dict[kTerminalStateGraphicRenditionKey]];
    [self updateDefaultChar];
    mainSavedCursor_ = [self savedCursorFromDictionary:dict[kTerminalStateMainSavedCursorKey]];
    altSavedCursor_ = [self savedCursorFromDictionary:dict[kTerminalStateAltSavedCursorKey]];
    self.allowColumnMode = [dict[kTerminalStateAllowColumnModeKey] boolValue];
    self.columnMode = [dict[kTerminalStateColumnModeKey] boolValue];
    self.disableSmcupRmcup = [dict[kTerminalStateDisableSMCUPAndRMCUPKey] boolValue];
    _softAlternateScreenMode = [dict[kTerminalStateSoftAlternateScreenModeKey] boolValue];
    inCommand_ = [dict[kTerminalStateInCommandKey] boolValue];
    [_unicodeVersionStack removeAllObjects];
    if (dict[kTerminalStateUnicodeVersionStack]) {
        [_unicodeVersionStack addObjectsFromArray:dict[kTerminalStateUnicodeVersionStack]];
    }
}

- (NSString *)stringBeforeNewline:(NSString *)title {
    NSCharacterSet *newlinesCharacterSet = [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    NSRange newlineRange = [title rangeOfCharacterFromSet:newlinesCharacterSet];
    if (newlineRange.location == NSNotFound) {
        return title;
    }
    return [title substringToIndex:newlineRange.location];
}

- (NSString *)subtitleFromIconTitle:(NSString *)title {
    NSCharacterSet *newlinesCharacterSet = [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    NSRange newlineRange = [title rangeOfCharacterFromSet:newlinesCharacterSet options:NSBackwardsSearch];
    if (newlineRange.location == NSNotFound) {
        return nil;
    }
    return [title substringFromIndex:NSMaxRange(newlineRange)];
}

// This is used for titles received from the remote host.
- (NSString *)sanitizedTitle:(NSString *)unsafeTitle {
    // Very long titles are slow to draw in the tabs. Limit their length and
    // cut off anything after newline since it wouldn't be visible anyway.
    NSCharacterSet *newlinesCharacterSet = [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    NSRange newlineRange = [unsafeTitle rangeOfCharacterFromSet:newlinesCharacterSet];

    if (newlineRange.location != NSNotFound) {
        return [unsafeTitle substringToIndex:newlineRange.location];
    } else if (unsafeTitle.length > 256) {
        return [unsafeTitle substringToIndex:256];
    } else {
        return unsafeTitle;
    }
}

- (NSArray<NSDictionary *> *)sgrStack {
    NSMutableArray *result = [NSMutableArray array];
    for (int i = 0; i < _sgrStackSize; i++) {
        NSMutableArray<NSNumber *> *elements = [NSMutableArray array];
        for (int j = 0; j < _sgrStack[i].numElements; j++) {
            [elements addObject:@(_sgrStack[i].elements[j])];
        }
        [result addObject:@{ @"state": [VT100Terminal dictionaryForGraphicRendition:_sgrStack[i].graphicRendition],
                             @"elements": elements }];
    }
    return result;
}

- (void)setSGRStack:(id)obj {
    self.dirty = YES;
    NSArray *array = [NSArray castFrom:obj];
    if (!array) {
        _sgrStackSize = 0;
        return;
    }
    [array enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if (idx >= VT100TerminalMaxSGRStackEntries) {
            *stop = YES;
            return;
        }
        NSDictionary *dict = [NSDictionary castFrom:obj];
        if (!dict) {
            *stop = YES;
            return;
        }
        NSDictionary *state = [NSDictionary castFrom:dict[@"state"]];
        if (!state) {
            *stop = YES;
            return;
        }
        self->_sgrStack[idx].graphicRendition = [VT100Terminal graphicRenditionFromDictionary:state];
        NSArray *elements = [NSArray castFrom:dict[@"elements"]];
        if (!elements) {
            *stop = YES;
            return;
        }
        if (elements.count > VT100CSIPARAM_MAX) {
            *stop = YES;
            return;
        }
        if ([elements anyWithBlock:^BOOL(id anObject) {
            return ![anObject isKindOfClass:[NSNumber class]];
        }]) {
            *stop = YES;
            return;
        }
        [elements enumerateObjectsUsingBlock:^(NSNumber *_Nonnull n, NSUInteger j, BOOL * _Nonnull stop) {
            _sgrStack[idx].elements[j] = n.intValue;
        }];
        _sgrStack[idx].numElements = elements.count;
        _sgrStackSize = idx;
    }];
}

@end

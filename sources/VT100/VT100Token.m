//
//  VT100Token.m
//  iTerm
//
//  Created by George Nachman on 3/3/14.
//
//

#import "VT100Token.h"
#import "iTerm2SharedARC-Swift.h"

#import "DebugLogging.h"
#import "NSData+iTerm.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermMalloc.h"
#import "NSArray+iTerm.h"

#include <stdlib.h>
@interface VT100Token ()
@property(nonatomic, readwrite) CSIParam *csi;
@end

@implementation VT100Token {
    AsciiData _asciiData;
    ScreenChars _screenChars;
    CTVector(int) _crlfs;
    PreconvertedStringData _preconvertedStringData;
}

+ (instancetype)token {
    return [[[VT100Token alloc] init] autorelease];
}

+ (instancetype)newTokenForControlCharacter:(unsigned char)controlCharacter {
    VT100Token *token = [[VT100Token alloc] init];
    token->type = controlCharacter;
    return token;
}

void iTermAsciiDataFree(AsciiData *asciiData) {
    if (asciiData->buffer != asciiData->staticBuffer) {
        free(asciiData->buffer);
    }
    if (asciiData->screenChars &&
        asciiData->screenChars->buffer != asciiData->screenChars->staticBuffer) {
        free(asciiData->screenChars->buffer);
    }
}

void iTermPreconvertedStringDataFree(PreconvertedStringData *data) {
    free(data->buffer);
    data->buffer = NULL;
    data->valid = NO;
}

void iTermAsciiDataSet(AsciiData *asciiData, const char *bytes, int length, ScreenChars *screenChars,
                       VT100GraphicRendition rendition, BOOL protectedMode) {
    assert(asciiData->buffer == NULL);

    asciiData->length = length;
    if (length > sizeof(asciiData->staticBuffer)) {
        asciiData->buffer = iTermUninitializedCalloc(length, 1);
    } else {
        asciiData->buffer = asciiData->staticBuffer;
    }
    memcpy(asciiData->buffer, bytes, length);

    if (asciiData->length > kStaticScreenCharsCount) {
        screenChars->buffer = iTermCalloc(asciiData->length, sizeof(screen_char_t));
    } else {
        screenChars->buffer = screenChars->staticBuffer;
        memset(screenChars->buffer, 0, asciiData->length * sizeof(screen_char_t));
    }

    // Compute fg/bg from the shadow rendition and bake them into the buffer.
    screen_char_t fg = { 0 };
    screen_char_t bg = { 0 };
    VT100GraphicRenditionUpdateForeground(&rendition, YES, protectedMode, &fg);
    VT100GraphicRenditionUpdateBackground(&rendition, YES, &bg);

    for (NSInteger i = 0; i < length; i++) {
        screenChars->buffer[i].code = asciiData->buffer[i];
        CopyForegroundColor(&screenChars->buffer[i], fg);
        CopyBackgroundColor(&screenChars->buffer[i], bg);
    }
    screenChars->length = asciiData->length;
    screenChars->rendition = rendition;
    screenChars->protectedMode = protectedMode;
    asciiData->screenChars = screenChars;
}


- (void)dealloc {
    if (_csi) {
        free(_csi);
    }

    [_string release];
    [_kvpKey release];
    [_kvpValue release];
    [_savedData release];
    if (_crlfs.elements != nil) {
        CTVectorDestroy(&_crlfs);
    }
    [_subtokens release];
    [_asyncStringConversion release];

    iTermAsciiDataFree(&_asciiData);
    iTermPreconvertedStringDataFree(&_preconvertedStringData);

    [super dealloc];
}

- (NSString *)codeName {
    static NSDictionary *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{@(VT100CC_NULL):                    @"VT100CC_NULL",
                @(VT100CC_SOH):                     @"VT100CC_SOH",
                @(VT100CC_STX):                     @"VT100CC_STX",
                @(VT100CC_ETX):                     @"VT100CC_ETX",
                @(VT100CC_EOT):                     @"VT100CC_EOT",
                @(VT100CC_ENQ):                     @"VT100CC_ENQ",
                @(VT100CC_ACK):                     @"VT100CC_ACK",
                @(VT100CC_BEL):                     @"VT100CC_BEL",
                @(VT100CC_BS):                      @"VT100CC_BS",
                @(VT100CC_HT):                      @"VT100CC_HT",
                @(VT100CC_LF):                      @"VT100CC_LF",
                @(VT100CC_VT):                      @"VT100CC_VT",
                @(VT100CC_FF):                      @"VT100CC_FF",
                @(VT100CC_CR):                      @"VT100CC_CR",
                @(VT100CC_SO):                      @"VT100CC_SO",
                @(VT100CC_SI):                      @"VT100CC_SI",
                @(VT100CC_DLE):                     @"VT100CC_DLE",
                @(VT100CC_DC1):                     @"VT100CC_DC1",
                @(VT100CC_DC2):                     @"VT100CC_DC2",
                @(VT100CC_DC3):                     @"VT100CC_DC3",
                @(VT100CC_DC4):                     @"VT100CC_DC4",
                @(VT100CC_NAK):                     @"VT100CC_NAK",
                @(VT100CC_SYN):                     @"VT100CC_SYN",
                @(VT100CC_ETB):                     @"VT100CC_ETB",
                @(VT100CC_CAN):                     @"VT100CC_CAN",
                @(VT100CC_EM):                      @"VT100CC_EM",
                @(VT100CC_SUB):                     @"VT100CC_SUB",
                @(VT100CC_ESC):                     @"VT100CC_ESC",
                @(VT100CC_FS):                      @"VT100CC_FS",
                @(VT100CC_GS):                      @"VT100CC_GS",
                @(VT100CC_RS):                      @"VT100CC_RS",
                @(VT100CC_US):                      @"VT100CC_US",
                @(VT100CC_DEL):                     @"VT100CC_DEL",
                @(VT100_WAIT):                      @"VT100_WAIT",
                @(VT100_NOTSUPPORT):                @"VT100_NOTSUPPORT",
                @(VT100_SKIP):                      @"VT100_SKIP",
                @(VT100_STRING):                    @"VT100_STRING",
                @(VT100_ASCIISTRING):               @"VT100_ASCIISTRING",
                @(VT100_MIXED_ASCII_CR_LF):         @"VT100_MIXED_ASCII_CR_LF",
                @(VT100_UNKNOWNCHAR):               @"VT100_UNKNOWNCHAR",
                @(VT100_INVALID_SEQUENCE):          @"VT100_INVALID_SEQUENCE",
                @(VT100_BINARY_GARBAGE):            @"VT100_BINARY_GARBAGE",
                @(VT100CSI_CPR):                    @"VT100CSI_CPR",
                @(VT100CSI_CUB):                    @"VT100CSI_CUB",
                @(VT100CSI_CUD):                    @"VT100CSI_CUD",
                @(VT100CSI_CUF):                    @"VT100CSI_CUF",
                @(VT100CSI_CUP):                    @"VT100CSI_CUP",
                @(VT100CSI_CHT):                    @"VT100CSI_CHT",
                @(VT100CSI_CUU):                    @"VT100CSI_CUU",
                @(VT100CSI_DA):                     @"VT100CSI_DA",
                @(VT100CSI_DA2):                    @"VT100CSI_DA2",
                @(VT100CSI_DA3):                    @"VT100CSI_DA3",
                @(VT100CSI_XDA):                    @"VT100CSI_XDA",
                @(VT100CSI_DECALN):                 @"VT100CSI_DECALN",
                @(VT100CSI_DECDHL):                 @"VT100CSI_DECDHL",
                @(VT100CSI_DECDWL):                 @"VT100CSI_DECDWL",
                @(VT100CSI_DECSWL):                 @"VT100CSI_DECSWL",
                @(VT100CSI_DECID):                  @"VT100CSI_DECID",
                @(VT100CSI_DECKPAM):                @"VT100CSI_DECKPAM",
                @(VT100CSI_DECKPNM):                @"VT100CSI_DECKPNM",
                @(VT100CSI_DECRC):                  @"VT100CSI_DECRC",
                @(VT100CSI_DECRQCRA):               @"VT100CSI_DECRQCRA",
                @(VT100CSI_DECRST):                 @"VT100CSI_DECRST",
                @(VT100CSI_DECSC):                  @"VT100CSI_DECSC",
                @(VT100CSI_DECSET):                 @"VT100CSI_DECSET",
                @(VT100CSI_DECSTBM):                @"VT100CSI_DECSTBM",
                @(VT100CSI_DSR):                    @"VT100CSI_DSR",
                @(VT100CSI_ED):                     @"VT100CSI_ED",
                @(VT100CSI_EL):                     @"VT100CSI_EL",
                @(VT100CSI_HTS):                    @"VT100CSI_HTS",
                @(VT100CC_SPA):                     @"VT100CC_SPA",
                @(VT100CC_EPA):                     @"VT100CC_EPA",
                @(VT100CSI_HVP):                    @"VT100CSI_HVP",
                @(VT100CSI_IND):                    @"VT100CSI_IND",
                @(VT100CSI_NEL):                    @"VT100CSI_NEL",
                @(VT100CSI_RI):                     @"VT100CSI_RI",
                @(VT100CSI_RIS):                    @"VT100CSI_RIS",
                @(VT100CSI_RM):                     @"VT100CSI_RM",
                @(VT100CSI_SCS):                    @"VT100CSI_SCS",
                @(VT100CSI_SCS0):                   @"VT100CSI_SCS0",
                @(VT100CSI_SCS1):                   @"VT100CSI_SCS1",
                @(VT100CSI_SCS2):                   @"VT100CSI_SCS2",
                @(VT100CSI_SCS3):                   @"VT100CSI_SCS3",
                @(VT100CSI_SGR):                    @"VT100CSI_SGR",
                @(VT100CSI_DECCARA):                @"VT100CSI_DECCARA",
                @(VT100CSI_DECRARA):                @"VT100CSI_DECRARA",
                @(VT100CSI_DECSACE):                @"VT100CSI_DECSACE",
                @(VT100CSI_DECCRA):                 @"VT100CSI_DECCRA",
                @(VT100CSI_DECFRA):                 @"VT100CSI_DECFRA",
                @(VT100CSI_DECERA):                 @"VT100CSI_DECERA",
                @(VT100CSI_SM):                     @"VT100CSI_SM",
                @(VT100CSI_TBC):                    @"VT100CSI_TBC",
                @(VT100CSI_DECSCUSR):               @"VT100CSI_DECSCUSR",
                @(VT100CSI_SCP):                    @"VT100CSI_SCP",
                @(VT100CSI_DECSTR):                 @"VT100CSI_DECSTR",
                @(VT100CSI_DECDSR):                 @"VT100CSI_DECDSR",
                @(VT100CSI_SET_MODIFIERS):          @"VT100CSI_SET_MODIFIERS",
                @(VT100CSI_RESET_MODIFIERS):        @"VT100CSI_RESET_MODIFIERS",
                @(VT100CSI_REP):                    @"VT100CSI_REP",
                @(VT100CSI_XTREPORTSGR):            @"VT100CSI_XTREPORTSGR",
                @(XTERMCC_XTPUSHCOLORS):            @"XTERMCC_XTPUSHCOLORS",
                @(XTERMCC_XTPOPCOLORS):             @"XTERMCC_XTPOPCOLORS",
                @(XTERMCC_XTREPORTCOLORS):          @"XTERMCC_XTREPORTCOLORS",
                @(XTERMCC_XTSMGRAPHICS):            @"XTERMCC_XTSMGRAPHICS",
                @(XTERMCC_XTSAVE):                  @"XTERMCC_XTSAVE",
                @(XTERMCC_XTRESTORE):               @"XTERMCC_XTRESTORE",
                @(VT100CSI_DECSLRM):                @"VT100CSI_DECSLRM",
                @(VT100CSI_DECRQM_DEC):             @"VT100CSI_DECRQM_DEC",
                @(VT100CSI_DECRQM_ANSI):            @"VT100CSI_DECRQM_ANSI",
                @(VT100CSI_DECRQPSR):               @"VT100CSI_DECRQPSR",
                @(VT100CSI_SD):                     @"VT100CSI_SD",
                @(VT100CSI_HPR):                    @"VT100CSI_HPR",
                @(VT100CSI_DECSCPP):                @"VT100CSI_DECSCPP",
                @(VT100CSI_DECSNLS):                @"VT100CSI_DECSNLS",
                @(VT100CSI_DECIC):                  @"VT100CSI_DECIC",
                @(VT100CSI_DECDC):                  @"VT100CSI_DECDC",
                @(VT100CSI_DECSERA):                @"VT100CSI_DECSERA",
                @(VT100CSI_DECSED):                 @"VT100CSI_DECSED",
                @(VT100CSI_DECSEL):                 @"VT100CSI_DECSEL",
                @(VT100CSI_DECSCA):                 @"VT100CSI_DECSCA",
                @(VT100CSI_DECRQDE):                @"VT100CSI_DECRQDE",
                @(VT100CSI_DECSCL):                 @"VT100CSI_DECSCL",

                @(VT100_DECFI):                     @"VT100_DECFI",
                @(VT100_DECBI):                     @"VT100_DECBI",

                @(VT100CSI_SET_KEY_REPORTING_MODE): @"VT100CSI_SET_KEY_REPORTING_MODE",
                @(VT100CSI_PUSH_KEY_REPORTING_MODE):@"VT100CSI_PUSH_KEY_REPORTING_MODE",
                @(VT100CSI_POP_KEY_REPORTING_MODE): @"VT100CSI_POP_KEY_REPORTING_MODE",
                @(VT100CSI_QUERY_KEY_REPORTING_MODE):@"VT100CSI_QUERY_KEY_REPORTING_MODE",
                @(VT100CSI_DECST8C):                @"VT100CSI_DECST8C",

                @(XTERMCC_WIN_TITLE):               @"XTERMCC_WIN_TITLE",
                @(XTERMCC_ICON_TITLE):              @"XTERMCC_ICON_TITLE",
                @(XTERMCC_WINICON_TITLE):           @"XTERMCC_WINICON_TITLE",
                @(VT100CSI_ICH):                    @"VT100CSI_ICH",
                @(VT100CSI_SL):                     @"VT100CSI_SL",
                @(VT100CSI_SR):                     @"VT100CSI_SR",
                @(XTERMCC_INSLN):                   @"XTERMCC_INSLN",
                @(XTERMCC_DELCH):                   @"XTERMCC_DELCH",
                @(XTERMCC_DELLN):                   @"XTERMCC_DELLN",
                @(XTERMCC_WINDOWSIZE):              @"XTERMCC_WINDOWSIZE",
                @(XTERMCC_WINDOWSIZE_PIXEL):        @"XTERMCC_WINDOWSIZE_PIXEL",
                @(XTERMCC_WINDOWPOS):               @"XTERMCC_WINDOWPOS",
                @(XTERMCC_ICONIFY):                 @"XTERMCC_ICONIFY",
                @(XTERMCC_DEICONIFY):               @"XTERMCC_DEICONIFY",
                @(XTERMCC_RAISE):                   @"XTERMCC_RAISE",
                @(XTERMCC_LOWER):                   @"XTERMCC_LOWER",
                @(XTERMCC_SU):                      @"XTERMCC_SU",
                @(XTERMCC_SD):                      @"XTERMCC_SD",
                @(XTERMCC_REPORT_WIN_STATE):        @"XTERMCC_REPORT_WIN_STATE",
                @(XTERMCC_REPORT_WIN_POS):          @"XTERMCC_REPORT_WIN_POS",
                @(XTERMCC_REPORT_WIN_PIX_SIZE):     @"XTERMCC_REPORT_WIN_PIX_SIZE",
                @(XTERMCC_REPORT_CELL_SIZE_PIX):    @"XTERMCC_REPORT_CELL_SIZE_PIX",
                @(XTERMCC_REPORT_WIN_SIZE):         @"XTERMCC_REPORT_WIN_SIZE",
                @(XTERMCC_REPORT_SCREEN_SIZE):      @"XTERMCC_REPORT_SCREEN_SIZE",
                @(XTERMCC_REPORT_ICON_TITLE):       @"XTERMCC_REPORT_ICON_TITLE",
                @(XTERMCC_REPORT_WIN_TITLE):        @"XTERMCC_REPORT_WIN_TITLE",
                @(XTERMCC_PUSH_TITLE):              @"XTERMCC_PUSH_TITLE",
                @(XTERMCC_POP_TITLE):               @"XTERMCC_POP_TITLE",
                @(VT100_DECSLPP):                   @"VT100_DECSLPP",
                @(XTERMCC_SET_RGB):                 @"XTERMCC_SET_RGB",
                @(XTERMCC_PROPRIETARY_ETERM_EXT):   @"XTERMCC_PROPRIETARY_ETERM_EXT",
                @(XTERMCC_PWD_URL):                 @"XTERMCC_PWD_URL",
                @(XTERMCC_SET_PALETTE):             @"XTERMCC_SET_PALETTE",
                @(XTERMCC_SET_KVP):                 @"XTERMCC_SET_KVP",
                @(XTERMCC_MULTITOKEN_HEADER_SET_KVP): @"XTERMCC_MULTITOKEN_HEADER_SET_KVP",
                @(XTERMCC_MULTITOKEN_BODY):         @"XTERMCC_MULTITOKEN_BODY",
                @(XTERMCC_MULTITOKEN_END):          @"XTERMCC_MULTITOKEN_END",
                @(XTERMCC_PASTE64):                 @"XTERMCC_PASTE64",
                @(XTERMCC_KITTY_DND):               @"XTERMCC_KITTY_DND",
                @(XTERMCC_RESET_COLOR):             @"XTERMCC_RESET_COLOR",
                
                @(XTERMCC_RESET_VT100_TEXT_FOREGROUND_COLOR): @"XTERMCC_RESET_VT100_TEXT_FOREGROUND_COLOR",
                @(XTERMCC_RESET_VT100_TEXT_BACKGROUND_COLOR): @"XTERMCC_RESET_VT100_TEXT_BACKGROUND_COLOR",
                @(XTERMCC_RESET_TEXT_CURSOR_COLOR):           @"XTERMCC_RESET_TEXT_CURSOR_COLOR",
                @(XTERMCC_RESET_HIGHLIGHT_COLOR):             @"XTERMCC_RESET_HIGHLIGHT_COLOR",
                @(XTERMCC_RESET_HIGHLIGHT_FOREGROUND_COLOR):  @"XTERMCC_RESET_HIGHLIGHT_FOREGROUND_COLOR",
                
                @(XTERMCC_SET_TEXT_CURSOR_COLOR):             @"XTERMCC_SET_TEXT_CURSOR_COLOR",
                @(XTERMCC_SET_HIGHLIGHT_COLOR):               @"XTERMCC_SET_HIGHLIGHT_COLOR",
                @(XTERMCC_SET_HIGHLIGHT_FOREGROUND_COLOR):    @"XTERMCC_SET_HIGHLIGHT_FOREGROUND_COLOR",
                @(XTERMCC_SET_POINTER_SHAPE):       @"XTERMCC_SET_POINTER_SHAPE",
                @(XTERMCC_SET_TAB_STATUS):          @"XTERMCC_SET_TAB_STATUS",
                @(XTERMCC_PROGRAM_STATUS):          @"XTERMCC_PROGRAM_STATUS",
                @(XTERMCC_PROGRAM_RESUME):          @"XTERMCC_PROGRAM_RESUME",

                @(XTERMCC_FINAL_TERM):              @"XTERMCC_FINAL_TERM",
                @(XTERMCC_FRAMER_WRAPPER):          @"XTERMCC_FRAMER_WRAPPER",
                @(XTERMCC_LINK):                    @"XTERMCC_LINK",
                @(XTERMCC_TEXT_BACKGROUND_COLOR):   @"XTERMCC_TEXT_BACKGROUND_COLOR",
                @(XTERMCC_TEXT_FOREGROUND_COLOR):   @"XTERMCC_TEXT_FOREGROUND_COLOR",
                @(XTERMCC_XTPUSHSGR):               @"XTERMCC_XTPUSHSGR",
                @(XTERMCC_XTPOPSGR):                @"XTERMCC_XTPOPSGR",
                
                @(ANSICSI_CHA):                     @"ANSICSI_CHA",
                @(ANSICSI_VPA):                     @"ANSICSI_VPA",
                @(ANSICSI_VPR):                     @"ANSICSI_VPR",
                @(ANSICSI_ECH):                     @"ANSICSI_ECH",
                @(ANSICSI_PRINT):                   @"ANSICSI_PRINT",
                @(ANSICSI_SCP):                     @"ANSICSI_SCP",
                @(ANSICSI_RCP):                     @"ANSICSI_RCP",
                @(ANSICSI_CBT):                     @"ANSICSI_CBT",
                @(ANSI_RIS):                        @"ANSI_RIS",

                @(STRICT_ANSI_MODE):                @"STRICT_ANSI_MODE",
                @(ITERM_USER_NOTIFICATION):                     @"ITERM_USER_NOTIFICATION",
                @(DCS_TMUX_HOOK):                   @"DCS_TMUX_HOOK",
                @(TMUX_LINE):                       @"TMUX_LINE",
                @(TMUX_EXIT):                       @"TMUX_EXIT",
                @(DCS_TMUX_CODE_WRAP):              @"DCS_TMUX_CODE_WRAP",
                @(VT100_APC):                       @"VT100_APC",
                
                @(VT100CSI_DECSLRM_OR_ANSICSI_SCP): @"VT100CSI_DECSLRM_OR_ANSICSI_SCP",
                @(DCS_REQUEST_TERMCAP_TERMINFO):    @"DCS_REQUEST_TERMCAP_TERMINFO",
                @(DCS_SIXEL):                       @"DCS_SIXEL",
                @(DCS_DECRQSS):                     @"DCS_DECRQSS",
                @(DCS_DECRSPS_DECCIR):              @"DCS_DECRSPS_DECCIR",
                @(DCS_DECRSPS_DECTABSR):            @"DCS_DECRSPS_DECTABSR",
                @(DCS_XTSETTCAP):                   @"DCS_XTSETTCAP",
                @(DCS_XTGETXRES):                   @"DCS_XTGETXRES",
                @(DCS_SSH_HOOK):                    @"DCS_SSH_HOOK",
                @(SSH_INIT):                        @"SSH_INIT",
                @(SSH_LINE):                        @"SSH_LINE",
                @(SSH_UNHOOK):                      @"SSH_UNHOOK",
                @(SSH_BEGIN):                       @"SSH_BEGIN",
                @(SSH_END):                         @"SSH_END",
                @(SSH_OUTPUT):                      @"SSH_OUTPUT",
                @(SSH_TERMINATE):                   @"SSH_TERMINATE",
                @(SSH_RECOVERY_BOUNDARY):           @"SSH_RECOVERY_BOUNDARY",
                @(SSH_SIDE_CHANNEL):                @"SSH_SIDE_CHANNEL",
                @(SSH_IT2):                         @"SSH_IT2",
                
                @(VT100_LITERAL):                   @"VT100_LITERAL",
                @(VT100_GANG):                      @"VT100_GANG",
        };
        [map retain];
    });
    NSString *name = map[@(type)];
    if (name) {
        return name;
    } else {
        return [NSString stringWithFormat:@"%d", type];
    }
}

- (NSString *)description {
    NSMutableString *params = [NSMutableString string];
    if (_csi && _csi->count > 0) {
        [params appendString:@" params="];
        for (int i = 0; i < _csi->count; i++) {
            if (_csi->p[i] < 0) {
                [params appendFormat:@"[default];"];
            } else {
                [params appendFormat:@"%d;", _csi->p[i]];
            }
        }
    }
    if (self.isCloneStateReport) {
        [params appendString:@" CloneState report"];
    } else if (_string) {
        [params appendFormat:@" string=“%@”", _string];
    }
    if (_asciiData.length) {
        [params appendFormat:@" asciiData=“%.*s”", _asciiData.length, _asciiData.buffer];
    }
    if (type == SSH_OUTPUT) {
        [params appendFormat:@" ssh-output=“%@” info=%@",
         [[[NSString alloc] initWithData:_savedData encoding:NSUTF8StringEncoding] autorelease],
         SSHInfoDescription(self.sshInfo)];
    }
    if (_savedData.length > 0) {
        [params appendFormat:@" savedData=%@", _savedData.shortDebugString];
    }
    for (VT100Token *sub in _subtokens) {
        [params appendFormat:@" SUBTOKEN=%@", sub.description];
    }
    return [NSString stringWithFormat:@"<%@: %p type=%@%@>", self.class, self, [self codeName], params];
}

- (CSIParam *)csi {
    if (!_csi) {
        _csi = iTermCalloc(sizeof(*_csi), 1);
    }
    return _csi;
}

- (BOOL)isCloneStateReport {
    return type == XTERMCC_SET_KVP && [_kvpKey isEqualToString:@"CloneState"];
}

- (BOOL)isAscii {
    return type == VT100_ASCIISTRING || type == VT100_MIXED_ASCII_CR_LF || type == VT100_GANG;
}

- (BOOL)isStringType {
    return (type == VT100_STRING || type == VT100_ASCIISTRING || type == VT100_MIXED_ASCII_CR_LF || type == VT100_GANG);
}

- (void)setAsciiBytes:(char *)bytes length:(int)length {
    VT100GraphicRendition defaultRendition;
    VT100GraphicRenditionInitialize(&defaultRendition);
    iTermAsciiDataSet(&_asciiData, bytes, length, &_screenChars, defaultRendition, NO);
}

- (void)setAsciiBytes:(char *)bytes
               length:(int)length
            rendition:(VT100GraphicRendition)rendition
        protectedMode:(BOOL)protectedMode {
    iTermAsciiDataSet(&_asciiData, bytes, length, &_screenChars, rendition, protectedMode);
}

- (AsciiData *)asciiData {
    return &_asciiData;
}

- (PreconvertedStringData *)preconvertedStringData {
    if (_asyncStringConversion) {
        return [_asyncStringConversion resolve];
    }
    return &_preconvertedStringData;
}

- (NSString *)stringForAsciiData {
    if (self.type == VT100_GANG) {
        return [[self.subtokens mapWithBlock:^id _Nullable(VT100Token * _Nonnull anObject) {
            return [anObject stringForAsciiData];
        }] componentsJoinedByString:@""];
    }
    return [[[NSString alloc] initWithBytes:_asciiData.buffer
                                     length:_asciiData.length
                                   encoding:NSASCIIStringEncoding] autorelease];
}

- (ScreenChars *)screenChars {
    return &_screenChars;
}

- (BOOL)csiParametersContain:(int)value {
    if (!_csi) {
        return NO;
    }
    for (int i = 0; i < _csi->count; i++) {
        if (_csi->p[i] == value) {
            return YES;
        }
    }
    return NO;
}

- (void)translateFromScreenTerminal {
    switch (type) {
        case VT100CSI_SGR:
            if (self.csi) {
                [self translateSGRFromScreenTerminal];
            }
            break;
        case VT100CSI_DECSET:
        case VT100CSI_DECRST:
            [self translateDECSETFromScreenTerminal];
            break;
        default:
            break;
    }
}

// There is a lot more that can be done to perform this translation but remapping italic->inverse
// is particularly visible.
- (void)translateSGRFromScreenTerminal {
    for (int i = 0; i < self.csi->count; i++) {
        switch (self.csi->p[i]) {
            case 3:
                if ([iTermAdvancedSettingsModel convertItalicsToReverseVideoForTmux]) {
                    self.csi->p[i] = 7;
                }
                break;
            case 23:
                if ([iTermAdvancedSettingsModel convertItalicsToReverseVideoForTmux]) {
                    self.csi->p[i] = 27;
                }
                break;
        }
    }
}

- (void)translateDECSETFromScreenTerminal {
    for (int i = 0; i < self.csi->count; i++) {
        switch (self.csi->p[i]) {
            case 5:
                // screen doesn't support reversing the whole screen.
                self.csi->p[i] = -1;
                break;
        }
    }
}

- (VT100TerminalTokenType)type {
    return self->type;
}

- (void)setType:(VT100TerminalTokenType)newType {
    self->type = newType;
}

- (void)realizeCRLFsWithCapacity:(int)capacity {
    assert(!_crlfs.elements);
    CTVectorCreate(&_crlfs, capacity);
}

- (CTVector(int) *)crlfs {
    return &_crlfs;
}

- (void)appendCRLF:(int)value {
    CTVectorAppend(&_crlfs, value);
}

@end

@implementation iTermStringPreconverter

+ (void)preconvert:(PreconvertedStringData *)pre
            string:(id)stringObj
                fg:(screen_char_t)fg
                bg:(screen_char_t)bg
            config:(VT100StringConversionConfig)config {
    NSString *string = stringObj;
    // Augment with a space so that a combining mark at the start of the string has a base
    // character to attach to. On the mutation thread, the predecessor fixup in
    // appendStringAtCursor:preconvertedData: re-converts just (predecessor + firstChar) to
    // handle the case where the actual predecessor differs from the space.
    //
    // Space augmentation produces identical output to predecessor augmentation for all
    // characters after the augmented prefix, with one exception handled below. Grouping is
    // done by enumerateComposedCharacters:, which calls
    // CFStringGetRangeOfComposedCharactersAtIndex and iTermFindFirstCodePointWithOwnCell.
    // For combining marks and ZWJ sequences neither depends on what the base character is:
    // an exhaustive test over every non-base character in the BMP (U+0300..U+FFFE from
    // CharacterSet.nonBaseCharacters) confirmed the tail of the buffer is byte-identical
    // whether the prefix is a space or a real predecessor.
    //
    // The exceptions are the UAX #29 rules where a real predecessor absorbs MORE of the
    // string than a space does: GB11 (emoji ZWJ sequences), GB6-GB8 (conjoining Hangul
    // jamo) and GB12/GB13 (regional indicators). There the extra content stays in this
    // buffer instead of being merged into the predecessor, and the mutation thread would
    // write it twice. Which of those applies cannot be decided here, because the
    // predecessor is exactly what this thread cannot see, so record how much of the string
    // the space absorbed and let the mutation thread compare it against the real
    // predecessor and fall back when they disagree.
    //
    // Hangul Jamo composition (e.g., L+V → syllable) was also investigated: it only happens
    // during NFC normalization, which is applied to the string BEFORE the prefix is prepended.
    // StringToScreenChars does not re-normalize, so composition across the prefix boundary
    // cannot occur in either the space-augmented or predecessor-augmented path.
    NSString *normalized = [string normalized:config.normalization];
    NSString *augmented = [@" " stringByAppendingString:normalized];
    const int capacity = (int)iTermStringToScreenCharsCapacity(augmented.length);

    pre->buffer = (screen_char_t *)iTermCalloc(capacity, sizeof(screen_char_t));

    int len = capacity;
    BOOL dwc = NO;
    BOOL rtlFound = NO;
    StringToScreenChars(augmented, pre->buffer, fg, bg, &len,
                        config.ambiguousIsDoubleWidth, NULL, &dwc,
                        config.normalization, config.unicodeVersion,
                        config.softAlternateScreenMode, config.joinCrossCellSpacingMarks,
                        &rtlFound);

    pre->length = len;
    pre->foundDwc = dwc;
    pre->rtlFound = rtlFound;
    pre->config = config;
    // The space is at index 0, so everything past it in that cluster came from the string.
    // Segment the way StringToScreenChars does, since that decides which cells get written.
    pre->firstClusterLengthInString =
        (int)[augmented rangeOfFirstComposedCharacterJoiningCrossCellSpacingMarks:config.joinCrossCellSpacingMarks].length - 1;
    pre->valid = YES;
}

+ (void)preconvert:(PreconvertedStringData *)pre
            string:(id)stringObj
         rendition:(VT100GraphicRendition)rendition
     protectedMode:(BOOL)protectedMode
            config:(VT100StringConversionConfig)config {
    screen_char_t fg = { 0 };
    screen_char_t bg = { 0 };
    VT100GraphicRenditionUpdateForeground(&rendition, YES, protectedMode, &fg);
    VT100GraphicRenditionUpdateBackground(&rendition, YES, &bg);

    [self preconvert:pre string:stringObj fg:fg bg:bg config:config];

    pre->rendition = rendition;
    pre->protectedMode = protectedMode;
}

@end

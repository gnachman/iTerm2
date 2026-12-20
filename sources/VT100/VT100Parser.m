//
//  VT100Parser.m
//  iTerm
//
//  Created by George Nachman on 3/2/14.
//
//

#import "VT100Parser.h"

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermHistogram.h"
#import "iTermMalloc.h"
#import "iTerm2SharedARC-Swift.h"
#import "NSStringITerm.h"
#import "VT100ByteStream.h"
#import "VT100ControlParser.h"
#import "VT100StringParser.h"

#include <stdatomic.h>

static const size_t VT100ParserMaxSGRStackEntries = 10;
static const NSInteger kMinPreconvertStringLength = 4;
static _Atomic int64_t sOutstandingPreconvertBytes = 0;

@interface VT100Parser()
// Nested parsers count their depth. This happens with ssh integration.
@property (nonatomic) int depth;
@end

@implementation VT100Parser {
    VT100ByteStream _byteStream;
    BOOL _saveData;
    NSMutableDictionary *_savedStateForPartialParse;
    VT100ControlParser *_controlParser;
    BOOL _dcsHooked;  // @synchronized(self)
    // Key is pid
    NSMutableDictionary<NSNumber *, VT100Parser *> *_sshParsers;
    int _mainSSHParserPID;
    // Not nil while addParsedTokensToVector:consumedBytesForLog: runs. Not retained.
    NSMutableData *_consumedBytesForLog;
    // ParseString replaces undecodable bytes in the stream with a placeholder, and the log wants
    // the bytes that were read: a copy of them from before it ran. Reused.
    NSMutableData *_stringBytesForLog;
    // for ssh conductor recovery. When true this causes the parser to emit a special token
    // that marks the first post-recovery token to be parsed.
    BOOL _emitRecoveryToken;
    NSInteger _nextBoundaryNumber;

    // Shadow graphic rendition for pre-converting non-ASCII strings.
    // Updated on the parser thread as SGR tokens are produced.
    VT100GraphicRendition _shadowRendition;
    BOOL _shadowProtectedMode;
    VT100StringConversionConfig _conversionConfig;  // @synchronized(self)

    // Saved shadow rendition for DECSC/DECRC.
    VT100GraphicRendition _savedShadowRendition;
    BOOL _savedShadowProtectedMode;

    // Shadow SGR stack for XTPUSHSGR/XTPOPSGR.
    VT100GraphicRendition _shadowSGRStack[VT100ParserMaxSGRStackEntries];
    int _shadowSGRStackSize;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        VT100ByteStreamInit(&_byteStream);
        _savedStateForPartialParse = [[NSMutableDictionary alloc] init];
        _controlParser = [[VT100ControlParser alloc] init];
        _sshParsers = [[NSMutableDictionary alloc] init];
        _mainSSHParserPID = -1;
        [self resetShadowState];
    }
    return self;
}

- (void)dealloc {
    VT100ByteStreamFree(&_byteStream);
    [_savedStateForPartialParse release];
    [_controlParser release];
    [_sshParsers release];
    [_stringBytesForLog release];
    [super dealloc];
}

- (void)setCarrierSendMilliseconds:(int64_t)carrierSendMilliseconds {
    _controlParser.carrierSendMilliseconds = carrierSendMilliseconds;
}

- (int64_t)carrierSendMilliseconds {
    return _controlParser.carrierSendMilliseconds;
}

- (void)forceUnhookDCS:(NSString *)uniqueID {
    @synchronized (self) {
        if (uniqueID == nil || [_controlParser shouldUnhook:uniqueID]) {
            _dcsHooked = NO;
            [_controlParser unhookDCS];
        } else {
            // TOOD: Maybe do something with ssh parsers?
        }
    }
}

- (BOOL)forceUnhookDCSReturningSuccess:(NSString *)uniqueID {
    @synchronized (self) {
        if (!uniqueID.length) {
            return NO;
        }
        if (![_controlParser shouldUnhook:uniqueID]) {
            // A nested conductor's hook belongs to the parser for its %output.
            for (VT100Parser *child in _sshParsers.allValues) {
                if ([child forceUnhookDCSReturningSuccess:uniqueID]) {
                    return YES;
                }
            }
            return NO;
        }
        _dcsHooked = NO;
        [_controlParser unhookDCS];
        // Match SSH_UNHOOK so stale per-pid parsers don't capture a later session's output.
        [_sshParsers removeAllObjects];
        _mainSSHParserPID = -1;
        return YES;
    }
}

- (BOOL)addNextParsedTokensToVector:(CVector *)vector
                  nonSignalingCount:(out int *)nonSignalingCountPtr {
    *nonSignalingCountPtr = 0;

    VT100Token *token = [VT100Token token];
    token.string = nil;
    // get our current position in the stream
    VT100ByteStreamCursor cursor;
    VT100ByteStreamCursorInit(&cursor, &_byteStream);

    DLog(@"Have %d bytes to parse", VT100ByteStreamCursorGetSize(&cursor));

    if (_emitRecoveryToken) {
        VT100Token *recoveryToken = [VT100Token token];
        recoveryToken.type = SSH_RECOVERY_BOUNDARY;
        recoveryToken.csi->p[0] = _nextBoundaryNumber - 1;
        recoveryToken.csi->count = 1;
        [recoveryToken retain];
        CVectorAppend(vector, recoveryToken);
        _emitRecoveryToken = NO;
    }

    VT100ByteStreamCursor position = { 0 };
    int length = 0;
    const int initialOffset = _byteStream.offset;
    BOOL isSignaling = NO;
    // While SSH Integration hooks this parser, all it reads is the framer's protocol.
    const BOOL logConsumedBytes = (_consumedBytesForLog != nil &&
                                   !(_dcsHooked && _controlParser.dcsHookIsSSH));
    _stringBytesForLog.length = 0;
    if (VT100ByteStreamCursorGetSize(&cursor) == 0) {
        DLog(@"datalen is 0");
        token->type = VT100CC_NULL;

        VT100ByteStreamReset(&_byteStream);
    } else {
        VT100ByteStreamConsumer consumer;
        VT100ByteStreamConsumerInit(&consumer, cursor);

        const NSStringEncoding encoding = self.encoding;
        const BOOL support8BitControlCharacters = (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding);
        const unsigned char firstChar = VT100ByteStreamCursorPeek(&cursor);
        const unsigned char secondChar = VT100ByteStreamCursorDoublePeek(&cursor);
        if (isMixedAsciiString(firstChar, secondChar) && !_dcsHooked) {
            // ASCII is never rewritten, so there's nothing to copy for the log.
            ParseString(&consumer, token, encoding);
            position = cursor;
        } else if (iscontrol(firstChar) ||
                   _dcsHooked ||
                   (support8BitControlCharacters && isc1(firstChar))) {
            if (self.literalMode) {
                token->type = VT100_LITERAL;
                token->code = firstChar;
                VT100ByteStreamConsumerSetConsumed(&consumer, 1);
            } else {
                [_controlParser parseControlWithConsumer:&consumer
                                           incidentals:vector
                                                 token:token
                                              encoding:encoding
                                            savedState:_savedStateForPartialParse
                                             dcsHooked:&_dcsHooked];
                DLog(@"%@: control parser produced %@", self, token);
                if (token->type != VT100_WAIT) {
                    [_savedStateForPartialParse removeAllObjects];
                }
                // Some tokens have synchronous side-effects.
                switch (token->type) {
                    case XTERMCC_SET_KVP:
                        if ([token.kvpKey isEqualToString:@"CopyToClipboard"]) {
                            _saveData = YES;
                        } else if ([token.kvpKey isEqualToString:@"EndCopy"]) {
                            _saveData = NO;
                        }
                        break;

                    case SSH_TERMINATE: {
                        isSignaling = YES;
                        // TODO: Make sure we don't leak sshparsers when connections end
                        const int pid = token.csi->p[0];
                        DLog(@"Remove ssh parser for pid %@", @(pid));
                        [_sshParsers removeObjectForKey:@(pid)];
                        if (pid == _mainSSHParserPID) {
                            DLog(@"Lost main SSH process %d", pid);
                            _mainSSHParserPID = -1;
                        }
                        break;
                    }

                    case SSH_UNHOOK:
                        isSignaling = YES;
                        [_sshParsers removeAllObjects];
                        break;

                    case SSH_OUTPUT: {
                        isSignaling = YES;
                        if (token.csi->p[1] == SSH_OUTPUT_PANE_CHANNEL) {
                            // Another session's terminal output. The token itself carries it,
                            // at any depth (see below).
                            DLog(@"%@: pane output for pid %d", self, token.csi->p[0]);
                            break;
                        }
                        const int pid = token.csi->p[0];
                        DLog(@"%@: handling SSH_OUTPUT", self);
                        VT100Parser *sshParser = _sshParsers[@(pid)];
                        if (!sshParser) {
                            DLog(@"%@: I lack a parser for pid %@. Existing parsers:\n%@",
                                 self,@(pid), _sshParsers);
                            if (_sshParsers.count == 0 && token.csi->p[1] == -1) {
                                DLog(@"Inferring %d is the main SSH process", pid);
                                _mainSSHParserPID = pid;
                            }
                            sshParser = [[[VT100Parser alloc] init] autorelease];
                            sshParser.encoding = self.encoding;
                            sshParser.depth = self.depth + 1;
                            DLog(@"%@: Allocate ssh parser %@", self, sshParser);
                            _sshParsers[@(pid)] = sshParser;
                        }
                        DLog(@"%@: Using child %@, begin reparsing SSH output in token %@ at depth %@: %@",
                             self, sshParser, token, @(self.depth), token.savedData);
                        NSData *data = token.savedData;
                        [sshParser putStreamData:data.bytes
                                          length:data.length];
                        // The child framer's frames travel in this one. Those that begin in it
                        // left this framer's host when it was sent.
                        sshParser.carrierSendMilliseconds = token.sshFlowControlled ? token.sshSendMilliseconds : 0;
                        const int start = CVectorCount(vector);
                        DLog(@"count before adding parsed tokens is %@", @(start));
                        // The raw log gets what the login shell printed, as if there were no
                        // framer. Its other processes' output is for iTerm2.
                        const BOOL isLoginShell = (token.csi->p[1] == -1 && pid > 0);
                        [sshParser addParsedTokensToVector:vector
                                       consumedBytesForLog:isLoginShell ? _consumedBytesForLog : nil];
                        const int end = CVectorCount(vector);
                        DLog(@"count after adding parsed tokens is %@", @(end));
                        const SSHInfo myInfo = {
                            .pid = pid,
                            .channel = token.csi->p[1],
                            .valid = 1,
                            .depth = self.depth
                        };
                        const SSHInfo childInfo = {
                            .pid = pid,
                            .channel = token.csi->p[1],
                            .valid = 1,
                            .depth = self.depth + 1
                        };
                        DLog(@"%@: reparsing yielded %d tokens", self, end - start);
                        for (int i = start; i < end; i++) {
                            VT100Token *token = CVectorGet(vector, i);
                            SSHInfo sshInfo = token.sshInfo;
                            if (!sshInfo.valid) {
                                DLog(@"%@: Update ssh info in rewritten token %@ to %@", self, token, SSHInfoDescription(myInfo));
                                switch (token.type) {
                                    case SSH_OUTPUT:
                                        // A child parser emits SSH_OUTPUT for a pane, whose output
                                        // it keeps whole, and for its own framer's controlled
                                        // frames, whose contents it already emitted (see below).
                                        // Either came from the child's framer, and travelled in
                                        // this frame.
                                        assert(token.csi->p[1] == SSH_OUTPUT_PANE_CHANNEL ||
                                               token.sshFlowControlled);
                                        token.sshInfo = childInfo;
                                        break;
                                    // Deliberate subset of VT100TokenTypeIsSSHMeta (see
                                    // VT100Token.h): SSH_OUTPUT is handled by the assert above,
                                    // and the synthetic SSH_SIDE_CHANNEL cannot be a %output
                                    // child here. Keep in sync with that canonical list when a
                                    // new meta token is added.
                                    case SSH_INIT:
                                    case SSH_LINE:
                                    case SSH_UNHOOK:
                                    case SSH_BEGIN:
                                    case SSH_END:
                                    case SSH_TERMINATE:
                                    case SSH_IT2:
                                        // Meta-tokens, when emitted as the product of %output, belong
                                        // to the child but will not be properly marked up with ssh info.
                                        token.sshInfo = childInfo;
                                        break;
                                    default:
                                        // Regular tokens (e.g., VT100_STRING) belong to this parser's
                                        // depth. The extra parser just decoded the output that belongs
                                        // to us.
                                        token.sshInfo = myInfo;
                                        if (myInfo.valid && myInfo.channel < 0) {
                                            // Since we found a regular token in here, count the entire buffer
                                            // as non-inband-signaling. This will overestimate the number of
                                            // bytes of non-signaling input. That's ok because currently the
                                            // consumer only cares if it is zero or not.
                                            isSignaling = NO;
                                        }
                                        break;
                                }
                            } else {
                                DLog(@"%@: Rewritten token %@ has valid SSH info %@ so not rewriting it",
                                     self, token, SSHInfoDescription(token.sshInfo));
                            }
                            DLog(@"%@: Emit subtoken %@ with info %@", self, token, SSHInfoDescription(token.sshInfo));
                        }
                        DLog(@"%@: done reparsing SSH output at depth %@", self, @(self.depth));
                        if (pid == SSH_OUTPUT_AUTOPOLL_PID|| pid == SSH_OUTPUT_NOTIF_PID) {
                            // No need to keep this around, especially since it may carry some state we don't want.
                            [_sshParsers removeObjectForKey:@(pid)];
                        }
                        break;
                    }

                    case DCS_TMUX_CODE_WRAP: {
                        isSignaling = YES;
                        VT100Parser *tempParser = [[[VT100Parser alloc] init] autorelease];
                        tempParser.encoding = encoding;
                        tempParser.depth = self.depth;
                        // The wrapped sequence as received. tempParser decodes it with the
                        // session's encoding.
                        NSData *data = token.savedData;
                        [tempParser putStreamData:data.bytes
                                           length:data.length];
                        [tempParser addParsedTokensToVector:vector];
                        break;
                    }

                    case TMUX_EXIT:
                    case TMUX_LINE:
                        isSignaling = YES;
                        break;

                    // "Signaling" is a different question than "is SSH meta"
                    // (VT100TokenTypeIsSSHMeta in VT100Token.h): it also includes DCS_SSH_HOOK
                    // and omits SSH_UNHOOK/SSH_TERMINATE/SSH_OUTPUT, so it keeps its own list.
                    // Add a new SSH meta token here too if it should interrupt a stdin wait.
                    case DCS_SSH_HOOK:
                    case SSH_INIT:
                    case SSH_LINE:
                    case SSH_BEGIN:
                    case SSH_END:
                    case SSH_RECOVERY_BOUNDARY:
                    case SSH_SIDE_CHANNEL:
                    case SSH_IT2:
                        isSignaling = YES;
                        break;

                    case ISO2022_SELECT_LATIN_1:
                        _encoding = NSISOLatin1StringEncoding;
                        break;

                    case ISO2022_SELECT_UTF_8:
                        _encoding = NSUTF8StringEncoding;
                        break;

                    default:
                        break;
                }
                position = cursor;
            }
        } else {
            if (isString(firstChar, encoding)) {
                if (logConsumedBytes) {
                    [self copyStringBytesForLog:&cursor encoding:encoding];
                }
                ParseString(&consumer, token, encoding);
                // If the encoding is UTF-8 then you get here only if *datap >= 0x80.
                if (token->type != VT100_WAIT && VT100ByteStreamConsumerGetConsumed(&consumer) == 0) {
                    token->type = VT100_UNKNOWNCHAR;
                    token->code = VT100ByteStreamCursorPeek(&cursor);
                    VT100ByteStreamConsumerSetConsumed(&consumer, 1);
                }
            } else {
                // If the encoding is UTF-8 you shouldn't get here.
                token->type = VT100_UNKNOWNCHAR;
                token->code = VT100ByteStreamCursorPeek(&cursor);
                VT100ByteStreamConsumerSetConsumed(&consumer, 1);
            }
            position = cursor;
        }
        length = VT100ByteStreamConsumerGetConsumed(&consumer);


        if (VT100ByteStreamConsumerGetConsumed(&consumer) > 0) {
            if (logConsumedBytes && token->type != DCS_SSH_HOOK && !token.isCloneStateReport) {
                // The copy of what a string may have rewritten, then the rest as it is.
                const int count = VT100ByteStreamConsumerGetConsumed(&consumer);
                const int copied = MIN(count, (int)_stringBytesForLog.length);
                if (copied > 0) {
                    [_consumedBytesForLog appendBytes:_stringBytesForLog.bytes length:copied];
                }
                [_consumedBytesForLog appendBytes:VT100ByteStreamCursorGetPointer(&cursor) + copied
                                           length:count - copied];
            }
            ITAssertWithMessage(VT100ByteStreamGetCapacity(&_byteStream) >= VT100ByteStreamGetConsumed(&_byteStream) + VT100ByteStreamConsumerGetConsumed(&consumer),
                                @"Consumed more bytes than are available");
            // mark our current position in the stream
            VT100ByteStreamConsume(&_byteStream, VT100ByteStreamConsumerGetConsumed(&consumer));
        }
    }

    token->savingData = _saveData;
    if (token->type != VT100_WAIT && token->type != VT100CC_NULL) {
        if (_saveData && token.savedData == nil) {
            // Don't clobber savedData that a DCS hook already populated (e.g.
            // DCS_SIXEL). The raw stream slice would be wrong anyway (it can be
            // empty when the hook backtracked, or a partial slice for a multi-read
            // sixel), and overwriting it would drop the image the hook assembled.
            token.savedData = VT100ByteStreamCursorMakeData(&position, length);
        }
        if (token->type == VT100_ASCIISTRING ||
            token->type == VT100_MIXED_ASCII_CR_LF) {
            [token setAsciiBytes:(char *)VT100ByteStreamCursorGetPointer(&position)
                          length:length
                       rendition:_shadowRendition
                   protectedMode:_shadowProtectedMode];
        }

        // Not a Clone Session report's bytes: they hold a token, a key and exported variables.
        if (gDebugLogging && !token.isCloneStateReport) {
            NSString *prefix = _controlParser.hookDescription;
            if (prefix) {
                prefix = [prefix stringByAppendingString:@" "];
            } else {
                prefix = @"";
            }
            NSMutableString *loginfo = [NSMutableString string];
            NSMutableString *ascii = [NSMutableString string];
            int i = 0;
            int start = 0;
            while (i < length) {
                const unsigned char c = VT100ByteStreamCursorPeekOffset(&cursor, i);
                [loginfo appendFormat:@"%02x ", (int)c];
                [ascii appendFormat:@"%c", (c >= 32 && c < 128) ? c : '.'];
                if (i == length - 1) {
                    DLog(@"%@Bytes %d-%d of %d: %@ (%@)", prefix, start, i, (int)length, loginfo, ascii);
                }
                i++;
            }
            DLog(@"%@Parsed as %@", prefix, token);
        }
        // Update shadow rendition for SGR/reset tokens and pre-convert strings.
        [self updateShadowStateForToken:token];
        if (token->type == VT100_STRING && token.string.length > 0) {
            if ([iTermAdvancedSettingsModel logNonASCIIStringLengthHistogram]) {
                [self recordStringLength:token.string.length];
            }
            if ([iTermAdvancedSettingsModel preconvertStringsOnParserThread]) {
                if ([iTermAdvancedSettingsModel asyncPreconvertStrings] &&
                    token.string.length >= [iTermAdvancedSettingsModel asyncPreconvertMinStringLength]) {
                    [self asyncPreconvertStringToken:token];
                } else if (token.string.length >= kMinPreconvertStringLength) {
                    [self preconvertStringToken:token];
                }
            }
        }

        // Don't append the outer wrapper to the output. Earlier, it was unwrapped and the inner
        // tokens were already added. Pane output was not unwrapped, so it goes on at any depth.
        // So does a controlled frame at any depth, after its contents, to count them as consumed
        // for its own framer.
        if (token->type != DCS_TMUX_CODE_WRAP &&
            (token->type != SSH_OUTPUT ||
             self.depth == 0 ||
             token.csi->p[1] == SSH_OUTPUT_PANE_CHANNEL ||
             token.sshFlowControlled)) {
            [token retain];
            CVectorAppend(vector, token);
        }
        if (!isSignaling) {
            *nonSignalingCountPtr += (_byteStream.offset - initialOffset);
        }
        return YES;
    } else {
        DLog(@"unable to parse. Resulting token was %@", token);
    }

    return NO;
}

- (void)putStreamData:(const char *)bytes length:(int)length {
    @synchronized(self) {
        VT100ByteStreamAppend(&_byteStream,
                              (const unsigned char *)bytes,
                              length);
    }
}

- (int)streamLength {
    @synchronized(self) {
        return VT100ByteStreamGetRemainingSize(&_byteStream);
    }
}

- (NSData *)streamData {
    @synchronized(self) {
        return VT100ByteStreamMakeData(&_byteStream);
    }
}

- (void)clearStream {
    @synchronized(self) {
        VT100ByteStreamConsumeAll(&_byteStream);
        [_sshParsers[@(_mainSSHParserPID)] clearStream];
    }
}

// Copies the bytes ParseString may rewrite. Usually that's only the first: the head of an invalid
// UTF-8 sequence, or the placeholder for bytes that don't make a string. The EUC-CN and Big5
// decoders rewrite later lead bytes too, but their characters have no byte below 0x40, so the
// token ends before one.
- (void)copyStringBytesForLog:(VT100ByteStreamCursor *)cursor encoding:(NSStringEncoding)encoding {
    const unsigned char *bytes = VT100ByteStreamCursorGetPointer(cursor);
    const int size = VT100ByteStreamCursorGetSize(cursor);
    int length = MIN(size, 1);
    if (isEUCCNEncoding(encoding) || isBig5Encoding(encoding)) {
        while (length < size && bytes[length] >= 0x40) {
            length++;
        }
    }
    if (!_stringBytesForLog) {
        _stringBytesForLog = [[NSMutableData alloc] init];
    }
    [_stringBytesForLog appendBytes:bytes length:length];
}

- (int)addParsedTokensToVector:(CVector *)vector {
    return [self addParsedTokensToVector:vector consumedBytesForLog:nil];
}

- (int)addParsedTokensToVector:(CVector *)vector consumedBytesForLog:(NSMutableData *)log {
    @synchronized(self) {
        _consumedBytesForLog = log;
        int sum = 0;
        int nsc = 0;
        while ([self addNextParsedTokensToVector:vector nonSignalingCount:&nsc]) {
            sum += nsc;
        }
        _consumedBytesForLog = nil;
        return sum;
    }
}

- (void)startTmuxRecoveryModeWithID:(NSString *)dcsID {
    @synchronized(self) {
        [_controlParser startTmuxRecoveryModeWithID:dcsID];
        _dcsHooked = YES;
    }
}

- (void)cancelTmuxRecoveryMode {
    @synchronized(self) {
        [_controlParser cancelTmuxRecoveryMode];
        _dcsHooked = NO;
    }
}

- (void)setTmuxServerMayOmitEndGuardBeforeExit:(BOOL)mayOmit {
    @synchronized(self) {
        [_controlParser setTmuxServerMayOmitEndGuardBeforeExit:mayOmit];
        // When tmux runs over SSH integration its stream is re-parsed by a child parser (see
        // SSH_OUTPUT), and that child is the one holding the tmux hook. Children can nest. A
        // level whose hook is not tmux ignores this. Same lock order as the parse path: outer
        // parser first, then the child.
        [_sshParsers enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, VT100Parser * _Nonnull child, BOOL * _Nonnull stop) {
            [child setTmuxServerMayOmitEndGuardBeforeExit:mayOmit];
        }];
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p dcsHooked=%@ depth=%@>",
            NSStringFromClass([self class]),
            self,
            @(_dcsHooked),
            @(_depth)];
}

// tree: [child pid: [dcs ID, tree]]
- (NSInteger)startConductorRecoveryModeWithID:(NSString *)dcsID
                                         tree:(NSDictionary *)tree
                               clientUniqueID:(NSString *)clientUniqueID {
    DLog(@"%@: startConductorRecoveryModeWithID:%@ tree:%@ clientUniqueID:%@", self, dcsID, tree, clientUniqueID);
    // The parse path holds the lock while it uses _sshParsers on another thread.
    @synchronized (self) {
        [_sshParsers removeAllObjects];
        const NSInteger boundary = [self reallyStartConductorRecoveryModeWithID:dcsID
                                                                           tree:tree
                                                                 clientUniqueID:clientUniqueID];
        DLog(@"After recovery:");
        [self printParsers:@""];
        return boundary;
    }
}

- (void)printParsers:(NSString *)prefix {
    // Same lock order as the parse path: this parser, then its children.
    @synchronized (self) {
        [_sshParsers enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, VT100Parser * _Nonnull obj, BOOL * _Nonnull stop) {
            DLog(@"%@%@", prefix, obj);
            [obj printParsers:[@"    " stringByAppendingString:prefix]];
        }];
    }
}

- (NSInteger)reallyStartConductorRecoveryModeWithID:(NSString *)dcsID
                                               tree:(NSDictionary *)tree
                                     clientUniqueID:(NSString *)clientUniqueID {
    DLog(@"%@: reallyStartConductorRecoveryModeWithID:%@ tree:%@", self, dcsID, tree);
    @synchronized (self) {
        if (tree.count == 0) {
            return _nextBoundaryNumber++;
        }
        if (tree[@0]) {
            // No special parsing needed by this node.
            NSArray *tuple = tree[@0];
            NSString *childDcsId = tuple[0];
            NSDictionary *childTree = tuple[1];
            // The child's it2ssh hooks this parser, so clientUniqueID, which belongs to this
            // node, doesn't apply. The tree doesn't carry the child's ID.
            [self startConductorRecoveryModeWithID:childDcsId tree:childTree clientUniqueID:nil];
            return _nextBoundaryNumber++;
        }
        [_controlParser startConductorRecoveryModeWithID:dcsID clientUniqueID:clientUniqueID];
        _dcsHooked = YES;
        [self recoverWithConductorTree:tree];
        // Only the outermost parser's boundary ends recovery. A nested parser numbers its own from
        // zero too, so its boundary would match the one the terminal waits for and resynchronize
        // the conductors a second time, clearing their queues again.
        _emitRecoveryToken = (self.depth == 0);
        return _nextBoundaryNumber++;
    }
}

- (void)recoverWithConductorTree:(NSDictionary *)tree {
    for (NSNumber *childPID in tree) {
        NSArray *tuple = tree[childPID];
        NSString *childDcsId = tuple[0];
        NSDictionary *childTree = tuple[1];

        VT100Parser *childParser = [[[VT100Parser alloc] init] autorelease];
        childParser.encoding = self.encoding;
        childParser.depth = self.depth + 1;
        _sshParsers[childPID] = childParser;
        // The tree doesn't carry a nested it2ssh's unique ID, so its parser doesn't know it.
        [childParser reallyStartConductorRecoveryModeWithID:childDcsId tree:childTree clientUniqueID:nil];
        DLog(@"%@: add recovered child parser with pid %@: %@", self, childPID, childParser);
    }
}

- (void)cancelConductorRecoveryMode {
    @synchronized(self) {
        // TODO: This doesn't attempt to handle nested conductors.
        [_controlParser cancelConductorRecoveryMode];
        _dcsHooked = NO;
    }
}

- (void)reset {
    @synchronized(self) {
        [_savedStateForPartialParse removeAllObjects];
        [self forceUnhookDCS:nil];
        [self clearStream];
        [_sshParsers[@(_mainSSHParserPID)] reset];
        [self resetShadowState];
    }
}

- (void)resetExceptSSH {
    @synchronized(self) {
        [_savedStateForPartialParse removeAllObjects];
        if (!_controlParser.dcsHookIsSSH) {
            [self forceUnhookDCS:nil];
            [self clearStream];
            [_sshParsers[@(_mainSSHParserPID)] reset];
        }
        [self resetShadowState];
    }
}

- (void)updateStringConversionConfig:(VT100StringConversionConfig)config {
    @synchronized(self) {
        _conversionConfig = config;
    }
}

- (void)resetShadowState {
    VT100GraphicRenditionInitialize(&_shadowRendition);
    VT100GraphicRenditionInitialize(&_savedShadowRendition);
    _shadowProtectedMode = NO;
    _savedShadowProtectedMode = NO;
    _shadowSGRStackSize = 0;
}

#pragma mark - Shadow SGR Tracking

- (void)applySGRToShadowRendition:(CSIParam *)csi {
    if (csi->count == 0) {
        VT100GraphicRenditionInitialize(&_shadowRendition);
        return;
    }
    for (int i = 0; i < csi->count; ++i) {
        const VT100GraphicRenditionSideEffect sideEffect =
            VT100GraphicRenditionExecuteSGR(&_shadowRendition, csi, i);
        switch (sideEffect) {
            case VT100GraphicRenditionSideEffectReset:
                VT100GraphicRenditionInitialize(&_shadowRendition);
                break;
            case VT100GraphicRenditionSideEffectSkip2:
            case VT100GraphicRenditionSideEffectSkip2AndUpdateExternalAttributes:
                i += 2;
                break;
            case VT100GraphicRenditionSideEffectSkip4:
            case VT100GraphicRenditionSideEffectSkip4AndUpdateExternalAttributes:
                i += 4;
                break;
            case VT100GraphicRenditionSideEffectNone:
            case VT100GraphicRenditionSideEffectUpdateExternalAttributes:
                break;
        }
    }
}

- (void)applyShadowPushSGR {
    if (_shadowSGRStackSize >= VT100ParserMaxSGRStackEntries) {
        return;
    }
    _shadowSGRStack[_shadowSGRStackSize] = _shadowRendition;
    _shadowSGRStackSize += 1;
}

- (void)applyShadowPopSGR {
    if (_shadowSGRStackSize == 0) {
        return;
    }
    _shadowSGRStackSize -= 1;
    _shadowRendition = _shadowSGRStack[_shadowSGRStackSize];
}

- (void)updateShadowStateForToken:(VT100Token *)token {
    switch (token->type) {
        case VT100CSI_SGR:
            if (token.csi) {
                [self applySGRToShadowRendition:token.csi];
            }
            break;
        case VT100CSI_RIS:
        case ANSI_RIS:
        case VT100CSI_DECSTR:
            [self resetShadowState];
            break;
        case XTERMCC_XTPUSHSGR:
            [self applyShadowPushSGR];
            break;
        case XTERMCC_XTPOPSGR:
            [self applyShadowPopSGR];
            break;
        case VT100CSI_DECSC:
            _savedShadowRendition = _shadowRendition;
            _savedShadowProtectedMode = _shadowProtectedMode;
            break;
        case VT100CSI_DECRC:
        case ANSICSI_RCP:
            _shadowRendition = _savedShadowRendition;
            _shadowProtectedMode = _savedShadowProtectedMode;
            break;
        case VT100CSI_DECSCA:
            if (token.csi && token.csi->count > 0) {
                _shadowProtectedMode = (token.csi->p[0] == 1);
            }
            break;
        default:
            break;
    }
}

#pragma mark - String Pre-conversion

- (void)recordStringLength:(NSInteger)length {
    static iTermHistogram *sHistogram;
    static CFAbsoluteTime sLastHistogramLog;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sHistogram = [[iTermHistogram alloc] init];
    });
    // Parsers for different sessions may run on different threads.
    @synchronized (sHistogram) {
        [sHistogram addValue:(double)length];
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - sLastHistogramLog > 5.0) {
            sLastHistogramLog = now;
            NSLog(@"Non-ASCII string length histogram: %@", sHistogram.stringValue);
        }
    }
}

- (void)asyncPreconvertStringToken:(VT100Token *)token {
    NSString *string = token.string;
    const int64_t stringBytes = (int64_t)string.length * sizeof(unichar);
    const int64_t maxBytes = [iTermAdvancedSettingsModel asyncPreconvertMaxOutstandingBytes];
    // Reserve first, then check, so concurrent parsers can't all pass the check and overshoot.
    const int64_t previous = atomic_fetch_add(&sOutstandingPreconvertBytes, stringBytes);
    if (previous + stringBytes > maxBytes) {
        atomic_fetch_sub(&sOutstandingPreconvertBytes, stringBytes);
        return;
    }

    VT100StringConversionConfig config;
    @synchronized (self) {
        config = _conversionConfig;
    }
    iTermAsyncStringConversion *conv =
        [[iTermAsyncStringConversion alloc] initWithString:string
                                              stringLength:string.length
                                                 rendition:_shadowRendition
                                             protectedMode:_shadowProtectedMode
                                                    config:config];
    conv.completionHandler = ^{
        atomic_fetch_sub(&sOutstandingPreconvertBytes, stringBytes);
    };
    token.asyncStringConversion = conv;
    [conv release];
}

- (void)preconvertStringToken:(VT100Token *)token {
    PreconvertedStringData *pre = token.preconvertedStringData;
    iTermPreconvertedStringDataFree(pre);
    VT100StringConversionConfig config;
    @synchronized (self) {
        config = _conversionConfig;
    }
    [iTermStringPreconverter preconvert:pre
                                 string:token.string
                              rendition:_shadowRendition
                          protectedMode:_shadowProtectedMode
                                 config:config];
}

@end

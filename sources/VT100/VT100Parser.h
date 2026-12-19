//
//  VT100Parser.h
//  iTerm
//
//  Created by George Nachman on 3/2/14.
//
//

#import <Foundation/Foundation.h>
#import "CVector.h"
#import "VT100Token.h"

@class VT100TmuxParser;

@interface VT100Parser : NSObject

@property(nonatomic, readonly) NSData *streamData;
@property(atomic, assign) NSStringEncoding encoding;
@property(nonatomic, readonly) int streamLength;
@property(atomic) BOOL literalMode;
// When the frame of the outer framer whose contents this parses was sent, under nested SSH
// Integration, if it was flow controlled; otherwise 0.
@property(nonatomic) int64_t carrierSendMilliseconds;

- (void)putStreamData:(const char *)bytes length:(int)length;
- (void)clearStream;
- (void)forceUnhookDCS:(NSString *)uniqueID;
// Unhooks the DCS hook whose unique ID matches, whether it is this parser's or a nested
// SSH conductor's. Returns whether a hook was removed.
- (BOOL)forceUnhookDCSReturningSuccess:(NSString *)uniqueID;
- (void)startTmuxRecoveryModeWithID:(NSString *)dcsID;
- (void)cancelTmuxRecoveryMode;

// Whether a %exit line inside a %begin/%end block ends tmux mode. Pass NO once the tmux server
// is known to be 1.9 or later; see VT100TmuxParser. Thread-safe.
- (void)setTmuxServerMayOmitEndGuardBeforeExit:(BOOL)mayOmit;

// clientUniqueID is the unique ID of the it2ssh that hooked this parser, or nil if unknown.
- (NSInteger)startConductorRecoveryModeWithID:(NSString *)dcsID tree:(NSDictionary *)tree clientUniqueID:(NSString *)clientUniqueID;
- (void)cancelConductorRecoveryMode;

// CVector was created for this method. Because so many VT100Token*s are created and destroyed,
// too much time is spent adjusting their retain counts. Since an iTermObjectPool is used to avoid
// alloc/dealloc calls, the retain counts aren't useful. Finally, NSMutableArray in OS 10.9 doesn't
// respect initWithCapacity: for capacities over 16.
//
// Returns the number of bytes of input that were executed excluding inband sigaling (ssh, tmux).
- (int)addParsedTokensToVector:(CVector *)vector;

// As above, and appends to log the bytes it consumed, for a raw log. It leaves out SSH
// Integration's protocol and puts in what the remote login shell printed, decoded from it.
- (int)addParsedTokensToVector:(CVector *)vector consumedBytesForLog:(NSMutableData *)log;

// Reset all state.
- (void)reset;

// Reset but preserve SSH state.
- (void)resetExceptSSH;

// Push config from mutation thread for pre-converting non-ASCII strings.
// Thread-safe: called from mutation thread, read from parser thread.
- (void)updateStringConversionConfig:(VT100StringConversionConfig)config;

@end

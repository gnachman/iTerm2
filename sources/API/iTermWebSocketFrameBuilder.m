//
//  iTermWebSocketFrameBuilder.m
//  iTerm2
//
//  Created by George Nachman on 11/4/16.
//
//

#import "iTermWebSocketFrameBuilder.h"
#import "iTermWebSocketFrame.h"

@implementation iTermWebSocketFrameBuilder {
    NSMutableData *_data;
    iTermWebSocketFrame *_fragment;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _data = [[NSMutableData alloc] init];
    }
    return self;
}

- (void)addData:(NSData *)data frame:(void (^)(iTermWebSocketFrame *, BOOL *))frameBlock {
    [_data appendData:data];

    __block int64_t offset = 0;
    __block BOOL eof = NO;
    while (!eof) {
        iTermWebSocketFrame *frame = [iTermWebSocketFrame frameWithDataSource:^unsigned char *(int64_t bytesWanted) {
            if (self->_data.length < offset + bytesWanted) {
                eof = YES;
                return NULL;
            } else {
                unsigned char *result = self->_data.mutableBytes + offset;
                offset += bytesWanted;
                return result;
            }
        }];
        if (!eof) {
            [_data replaceBytesInRange:NSMakeRange(0, offset) withBytes:"" length:0];
            offset = 0;
        }
        if (frame) {
            if (_fragment && (frame.opcode & 0x08)) {
                // Opcodes with the 0x08 bit set are control frames (close,
                // ping, pong). RFC 6455 section 5.4 lets them arrive between
                // the fragments of a message and requires handling them when
                // they arrive, so each is reported at once and the message
                // stays in progress.
                BOOL stop = NO;
                frameBlock(frame, &stop);
                if (stop) {
                    return;
                }
            } else if (_fragment) {
                if (![_fragment appendFragment:frame]) {
                    BOOL stop = NO;
                    frameBlock(NULL, &stop);
                    return;
                }
                if (_fragment.fin) {
                    BOOL stop = NO;
                    frameBlock(_fragment, &stop);
                    _fragment = nil;
                    if (stop) {
                        return;
                    }
                }
            } else {
                if (frame.fin) {
                    BOOL stop = NO;
                    frameBlock(frame, &stop);
                    if (stop) {
                        return;
                    }
                } else {
                    _fragment = frame;
                }
            }
        } else if (!eof) {
            // +frameWithDataSource: returned nil although data remained, so
            // the frame was malformed. Report a protocol error and stop.
            BOOL stop = NO;
            frameBlock(NULL, &stop);
            return;
        }
    }
}

@end

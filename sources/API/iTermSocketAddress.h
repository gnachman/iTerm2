//
//  iTermSocketAddress.h
//  iTerm2
//
//  Created by George Nachman on 11/4/16.
//
//

#import <Foundation/Foundation.h>
#include <sys/socket.h>

NS_ASSUME_NONNULL_BEGIN

// Encapsulates struct sockaddr, which is generally a network endpoint such as an IP address and
// port. This is the base class of a class cluster. Subclasses implement NSCopying.
@interface iTermSocketAddress : NSObject<NSCopying>

@property (nonatomic, readonly) const struct sockaddr *sockaddr;
@property (nonatomic, readonly) socklen_t sockaddrSize;
@property (nonatomic, readonly) int addressFamily;

// Makes an address from one the kernel filled in, such as the peer address from accept(). Only the
// first `length` bytes at `sockaddr` are read. Returns nil if the address is too short to hold a
// family or is not a Unix-domain address.
+ (instancetype _Nullable)socketAddressWithSockaddr:(const struct sockaddr *)sockaddr
                                             length:(socklen_t)length;
+ (instancetype _Nullable)socketAddressWithPath:(NSString *)path;

- (BOOL)isEqualToSockAddr:(struct sockaddr *)other;

@end

NS_ASSUME_NONNULL_END

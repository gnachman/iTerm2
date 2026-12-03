//
//  iTermSocketAddress.m
//  iTerm2
//
//  Created by George Nachman on 11/4/16.
//
//

#import "iTermSocketAddress.h"
#import "DebugLogging.h"
#import "iTermSocketUnixDomainAddress.h"
#import <sys/un.h>

@interface iTermSocketUnixDomainAddress()
- (instancetype)initWithPath:(NSString *)path;
- (instancetype)initWithSockaddr:(const struct sockaddr_un *)sockaddr length:(socklen_t)length;
@end

@implementation iTermSocketAddress

+ (instancetype)socketAddressWithPath:(NSString *)path {
    return [[iTermSocketUnixDomainAddress alloc] initWithPath:path];
}

+ (instancetype)socketAddressWithSockaddr:(const struct sockaddr *)sockaddr
                                  length:(socklen_t)length {
    if (length < offsetof(struct sockaddr, sa_family) + sizeof(sockaddr->sa_family)) {
        RLog(@"Address of length %@ is too short to hold an address family", @(length));
        return nil;
    }
    switch (sockaddr->sa_family) {
        case AF_UNIX:
            return [[iTermSocketUnixDomainAddress alloc] initWithSockaddr:(const struct sockaddr_un *)sockaddr
                                                                   length:length];

        default:
            RLog(@"Unrecognized address family %@", @(sockaddr->sa_family));
            return nil;
    }
}

- (id)copyWithZone:(NSZone *)zone {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}

- (BOOL)isEqualToSockAddr:(struct sockaddr *)other {
    const struct sockaddr *mine = self.sockaddr;
    if (mine->sa_len != other->sa_len) {
        return NO;
    }
    return memcmp(mine, other, mine->sa_len) == 0;
}

@end

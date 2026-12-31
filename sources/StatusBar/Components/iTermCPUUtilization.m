//
//  iTermCPUUtilization.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/19/18.
//

#import "iTermCPUUtilization.h"
#import "iTermPublisher.h"

#include <mach/mach.h>
#include <mach/mach_init.h>
#include <mach/mach_error.h>
#include <mach/mach_host.h>
#include <mach/mach_time.h>
#include <mach/vm_map.h>

typedef struct {
    double idle;
    double total;
} iTermCPUTicks;


@implementation iTermLocalCPUUtilizationPublisher {
    NSTimer *_timer;
    iTermCPUTicks _last;
}

+ (instancetype)sharedInstance {
    static iTermLocalCPUUtilizationPublisher *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[iTermLocalCPUUtilizationPublisher alloc] initWithCapacity:120];
    });
    return instance;
}

- (void)addSubscriber:(id)subscriber block:(void (^)(id _Nonnull))block {
    [super addSubscriber:subscriber block:block];
    [self updateTimer];
}

- (void)removeSubscriber:(id)subscriber {
    [super removeSubscriber:subscriber];
    [self updateTimer];
}

- (void)updateTimer {
    if (!self.hasAnySubscribers) {
        [_timer invalidate];
        _timer = nil;
        return;
    }
    if (_timer) {
        return;
    }

    _timer = [NSTimer scheduledTimerWithTimeInterval:1
                                              target:self
                                            selector:@selector(timerDidFire:)
                                            userInfo:nil
                                             repeats:YES];
    _timer.tolerance = 0.2;
}

- (void)timerDidFire:(NSTimer *)timer {
    iTermCPUTicks current = [self sample];
    iTermCPUTicks delta = current;
    delta.idle -= _last.idle;
    delta.total -= _last.total;
    _last = current;

    double value = [self utilizationInDelta:delta];
    if (value != value) {
        return;
    }
    [self publish:@(value)];
}

- (double)utilizationInDelta:(iTermCPUTicks)delta {
    if (_last.total == 0) {
        return 0;
    } else {
        return 1.0 - delta.idle / delta.total;
    }
}

- (iTermCPUTicks)sample {
    host_cpu_load_info_data_t cpuinfo;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    mach_port_t host_port = mach_host_self();
    kern_return_t rc = host_statistics(host_port,
                                       HOST_CPU_LOAD_INFO,
                                       (host_info_t)&cpuinfo,
                                       &count);
    mach_port_deallocate(mach_task_self(), host_port);
    iTermCPUTicks result = { 0, 0 };
    if (rc != KERN_SUCCESS) {
        return result;
    }

    for (int i = 0; i < CPU_STATE_MAX; i++) {
        result.total += cpuinfo.cpu_ticks[i];
    }
    result.idle = cpuinfo.cpu_ticks[CPU_STATE_IDLE];
    return result;
}

@end

//
//  iTermProcessCacheSharedProvider.h
//  iTerm2SharedARC
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol ProcessInfoProvider;

// Returns +[iTermProcessCache sharedInstance], typed as the process info
// provider protocol it conforms to. iTermProcessCache.h imports the header
// generated from the Swift code, so the Swift bridging header cannot import
// it; Swift code gets the shared cache from this function instead. The
// function goes away when iTermProcessCache moves to Swift.
id<ProcessInfoProvider> iTermProcessCacheSharedProvider(void);

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>

@class iTermAppHotKey;

NS_ASSUME_NONNULL_BEGIN

@interface iTermAppHotKeyProvider : NSObject

@property(nonatomic, readonly, null_unspecified) iTermAppHotKey *appHotKey;

+ (null_unspecified instancetype)sharedInstance;

- (null_unspecified instancetype)init NS_UNAVAILABLE;

- (void)invalidate;

@end

NS_ASSUME_NONNULL_END

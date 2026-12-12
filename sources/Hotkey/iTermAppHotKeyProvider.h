#import <Foundation/Foundation.h>

@class iTermAppHotKey;

NS_ASSUME_NONNULL_BEGIN

@interface iTermAppHotKeyProvider : NSObject

@property(nonatomic, readonly, nullable) iTermAppHotKey *appHotKey;

+ (instancetype)sharedInstance;

- (null_unspecified instancetype)init NS_UNAVAILABLE;

- (void)invalidate;

@end

NS_ASSUME_NONNULL_END

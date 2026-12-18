//
//  PTYSession+ARC.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/19.
//

#import "PTYSession.h"
#import "iTermMetadata.h"

@class AITermControllerObjC;
@protocol iTermPopupWindowHosting;

NS_ASSUME_NONNULL_BEGIN

@interface PTYSession (ARC)<iTermPopupWindowPresenter>

+ (void)openPartialAttachmentsForArrangement:(NSDictionary *)arrangement
                                  completion:(void (^)(NSDictionary *))completion;

// The completion gets nil when the profile does not log automatically.
- (void)fetchAutoLogFilenameWithCompletion:(void (^)(NSString * _Nullable filename))completion;
- (void)setTermIDIfPossible;

#pragma mark - Expect

- (void)watchForPasteBracketingOopsieWithPrefix:(NSString *)prefix
                                       andWrite:(NSString *)string;
- (iTermExpectation *)addExpectation:(NSString *)regex
                               after:(nullable iTermExpectation *)predecessor
                            deadline:(nullable NSDate *)deadline
                          willExpect:(void (^ _Nullable)(void))willExpect
                          completion:(void (^ _Nullable)(NSArray<NSString *> * _Nonnull))completion;

#pragma mark - Private

- (iTermJobManagerAttachResults)tryToFinishAttachingToMultiserverWithPartialAttachment:(id<iTermPartialAttachment>)partialAttachment;

- (void)publishNewlineWithLineBufferGeneration:(long long)lineBufferGeneration;
- (void)publishScreenCharArray:(ScreenCharArray *)array
                      metadata:(iTermImmutableMetadata)metadata
          lineBufferGeneration:(long long)lineBufferGeneration;
- (void)maybeTurnOffPasteBracketing;
- (void)maybeOfferToRestoreIconName:(NSString *)iconName windowName:(NSString *)windowName;
- (id<iTermPopupWindowHosting> _Nullable)popupHost;

#pragma mark - AITerm

- (void)removeAITerm;
- (void)setAITerm:(AITermControllerObjC *)aiterm;

@end

@interface PTYSessionPublishRequest: NSObject
@property (readonly, nonatomic, strong) ScreenCharArray *array;
@property (readonly, nonatomic) iTermImmutableMetadata metadata;
@property (readonly, nonatomic) long long lineBufferGeneration;

+ (instancetype)requestWithArray:(ScreenCharArray *)sca
                        metadata:(iTermImmutableMetadata)metadata
            lineBufferGeneration:(long long)lineBufferGeneration;

@end

NS_ASSUME_NONNULL_END

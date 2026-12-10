//
//  iTermNaggingController.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/11/19.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class NSWindow;
@class iTermAnnouncementSuppression;

extern NSString *const kTurnOffBracketedPasteOnHostChangeUserDefaultsKey;
extern NSString *const kRestoreIconAndWindowNameOnHostChangeUserDefaultsKey;
extern NSString *const kTurnOffBracketedPasteOnHostChangeAnnouncementIdentifier;
// The Session Ended announcement.
extern NSString *const iTermNaggingControllerReopenSessionAfterBrokenPipeIdentifier;
// Post this to dismiss the offer to try the Claude Code integration in every session.
extern NSString *const iTermNaggingControllerClaudeCodeStatusToolDismissedNotification;

@protocol iTermNaggingControllerDelegate<NSObject>
- (BOOL)naggingControllerCanShowMessageWithIdentifier:(NSString *)identifier;
- (void)naggingControllerShowMessage:(NSString *)message
                          isQuestion:(BOOL)isQuestion
                           important:(BOOL)important
                          identifier:(NSString *)identifier
                             options:(NSArray<NSString *> *)options
                          completion:(void (^)(int))completion;
- (void)naggingControllerShowMarkdownMessage:(NSString *)message
                                  isQuestion:(BOOL)isQuestion
                                   important:(BOOL)important
                                  identifier:(NSString *)identifier
                                     options:(NSArray<NSString *> *)options
                                  completion:(void (^)(int))completion;

- (void)naggingControllerRepairSavedArrangement:(NSString *)savedArrangementName
                            missingProfileNamed:(NSString *)profileName
                                           guid:(NSString *)guid;

- (void)naggingControllerRemoveMessageWithIdentifier:(NSString *)identifier;

- (void)naggingControllerRestart;
- (void)naggingControllerAbortDownload;
- (void)naggingControllerAbortUpload;
- (void)naggingControllerSetBackgroundImageToFileWithName:(nullable NSString *)filename;
- (void)naggingControllerDisableMouseReportingPermanently:(BOOL)permanently;
- (void)naggingControllerDisableBracketedPasteMode;
- (void)naggingControllerResetKeyReportingMode;
- (void)naggingControllerRestoreIconNameTo:(NSString *)iconName windowName:(NSString *)windowName;
- (void)naggingControllerCloseSession;
- (void)naggingControllerRepairInitialWorkingDirectoryOfSessionWithGUID:(NSString *)guid
                                                  inArrangementWithName:(NSString *)arrangementName;
- (void)naggingControllerDisableTriggersInInteractiveApps;
- (void)naggingControllerAssignProfileToSession:(NSString *)arrangementName
                                           guid:(NSString *)guid;
- (void)naggingControllerPrettyPrintJSON;
- (NSWindow * _Nullable)naggingControllerWindow;
- (void)naggingControllerSetProfileProperties:(NSDictionary *)dict;
- (BOOL)naggingControllerAnnouncementWouldObscureCursorForText:(NSString *)text;

@end

@interface iTermNaggingController : NSObject
@property (nonatomic, weak) id<iTermNaggingControllerDelegate> delegate;

// If we have complained that the saved arrangement is missing a profile, this is the GUID of the
// missing profile.
@property (nonatomic, copy, readonly) NSString *missingSavedArrangementProfileGUID;


- (BOOL)permissionToReportVariableNamed:(NSString *)name;

- (void)arrangementWithName:(NSString *)savedArrangementName
        missingProfileNamed:(NSString *)profileName
                       guid:(NSString *)guid;
- (void)didRepairSavedArrangement;

// Returns whether the announcement was shown (it is not if the user suppressed it).
- (BOOL)sessionEndedWithExecFailure:(BOOL)execDidFail;

- (void)didRestoreOrphan;
- (void)willRecycleSession;

- (void)askAboutAbortingDownload;
- (void)askAboutAbortingUpload;
- (void)didFinishDownload;

- (void)tmuxSupplementaryPlaneErrorForCharacter:(NSString *)string;
- (void)tryingToSendArrowKeysWithScrollWheel:(BOOL)isTrying;

- (void)setBackgroundImageToFileWithName:(NSString *)filename;
- (void)didDetectMouseReportingFrustration;

- (void)offerToTurnOffBracketedPasteOnHostChange;
// The saved Always/Never choices for these offers. Use savedAlwaysOrNeverChoice to decide whether
// to show them.
- (iTermAnnouncementSuppression *)bracketedPasteOfferSuppression;
- (iTermAnnouncementSuppression *)restoreIconNameOfferSuppression;
// Returns YES if caller should reset key reporting mode immediately.
// Returns NO if user chose "Never" or if a nag is being shown.
- (BOOL)shouldResetKeyReportingMode;
// Dismiss the key reporting mode nag if it's visible (e.g., because the shell re-enabled it).
- (void)dismissKeyReportingModeOffer;
- (void)offerToRestoreIconName:(NSString *)iconName windowName:(NSString *)windowName;

- (BOOL)shouldAskAboutClearingScrollbackHistory;
// Call after a control sequence’s request to clear scrollback is allowed or denied. Asks whether
// to allow it in the future unless a saved choice decided the request, in which case it is listed
// in the Suppressed Alerts panel instead (but still asked if remembered alerts are being shown).
// Rate limited, since some apps clear scrollback on every redraw.
- (void)didHandleRequestToClearScrollbackHistoryAllowed:(BOOL)allowed;
- (BOOL)terminalCanChangeProfile;
- (BOOL)tmuxWindowsShouldCloseAfterDetach;
- (void)arrangementWithName:(NSString *)arrangementName
              hasInvalidPWD:(NSString *)badPWD
         forSessionWithGuid:(NSString *)sessionGUID;
- (void)offerToDisableTriggersInInteractiveAppsWithStats:(NSString *)stats;
- (void)tmuxDidUpdatePasteBuffer;
- (void)openURL:(NSURL *)url;
- (void)openCommandDidFailWithSecureInputEnabled;
- (void)offerToFixSessionWithBrokenArrangementProfileIn:(NSString *)arrangementName
                                                   guid:(NSString *)guid;
- (void)showJSONPromotion;
- (void)offerTextReplacement:(void (^NS_NOESCAPE)(void))perform;
- (void)cancelTextReplacementOffer;
- (void)offerToSetProfileProperties:(NSDictionary *)dict;
- (void)offerToEnableTouchIDForSudo;
- (void)removeTouchIDForSudoOffer;

typedef NS_ENUM(NSUInteger, iTermClaudeCodeUpsellStatus) {
    iTermClaudeCodeUpsellStatusNever,
    iTermClaudeCodeUpsellStatusAccept,
    iTermClaudeCodeUpsellStatusAskLater
};

- (void)offerClaudeCodeStatusTool:(void(^)(iTermClaudeCodeUpsellStatus))completion;

@end

NS_ASSUME_NONNULL_END

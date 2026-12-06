//
//  iTermManualAIModelsPanelController.h
//  iTerm2
//
//  The sheet listing manually configured AI models and the editor for one, shared by the classic
//  and new Settings windows. Private to Settings: import it only from .m files.
//

#import <Cocoa/Cocoa.h>
#import "iTermPreferences.h"
#import "iTerm2SharedARC-Swift.h"

// Keys in a manual model configuration dictionary.
extern NSString *const kAIManualModelIDKey;
extern NSString *const kAIManualModelNameKey;
extern NSString *const kAIManualModelURLKey;
extern NSString *const kAIManualModelAPIKey;
extern NSString *const kAIManualModelContextWindowTokensKey;
extern NSString *const kAIManualModelMaxResponseTokensKey;
extern NSString *const kAIManualModelHostedCodeInterpreterKey;
extern NSString *const kAIManualModelHostedFileSearchKey;
extern NSString *const kAIManualModelHostedWebSearchKey;
extern NSString *const kAIManualModelFunctionCallingKey;
extern NSString *const kAIManualModelStreamingKey;
extern NSString *const kAIManualModelVisionKey;
extern NSString *const kAIManualModelVectorStoreKey;
extern NSString *const kAIManualModelSupportsTemperatureKey;
extern NSString *const kAIManualModelConfigurableThinkingKey;
extern NSString *const kAIManualModelDynamicModelsKey;
extern NSString *const kAIManualModelDynamicSelectedModelKey;
extern NSString *const kAIManualModelCustomHeadersKey;
extern NSString *const kAIManualModelCredentialKey;
extern NSString *const kAIManualModelKeySourceIDKey;

NSString *iTermAIKeyHint(iTermAICredentialKind kind,
                         iTermAIVendor vendor,
                         BOOL withheldForLocalEndpoint,
                         BOOL withheldForUnrecognizedHost,
                         BOOL reportMissingKey,
                         BOOL keyIsSet);

NSString *iTermAIVendorProviderName(iTermAIVendor vendor);

void iTermGeneralPreferencesShowSheet(NSString *heading, NSString *body, NSWindow *window);

NSString *iTermTitleForAIAPI(iTermAIAPI api);

@class iTermManualAIModelsPanelController;

@protocol iTermManualAIModelsPanelDelegate <NSObject>
- (void)manualModelsPanelAdd:(iTermManualAIModelsPanelController *)panel;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel editRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel duplicateRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel deleteRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setDefaultRow:(NSInteger)row;
- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setEconomyRow:(NSInteger)row;
- (void)manualModelsPanelDone:(iTermManualAIModelsPanelController *)panel;
@end

// Sheet listing the manually-configured AI models with add/edit/duplicate/
// delete/set-default/done controls. Owns its window; button clicks route to
// the delegate, which owns persistence and presents the editor sheet.
@interface iTermManualAIModelsPanelController : NSObject<NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, readonly) NSWindow *window;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *configurations;
@property(nonatomic, copy) NSString *defaultModelName;
@property(nonatomic, copy) NSString *economyModelName;
@property(nonatomic) NSInteger selectedIndex;
@property(nonatomic, weak) id<iTermManualAIModelsPanelDelegate> delegate;
- (instancetype)initWithConfigurations:(NSArray<NSDictionary *> *)configurations
                      defaultModelName:(NSString *)defaultModelName
                      economyModelName:(NSString *)economyModelName
                         selectedIndex:(NSInteger)selectedIndex;
- (void)reloadSelectingIndex:(NSInteger)index;
@end

// Sheet form for adding or editing one manual model. Owns its window; presented
// as a child sheet of the manager panel. Completion is called with the built
// configuration dictionary, or nil if the user cancels.
@interface iTermManualAIModelEditorController : NSObject <NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, readonly) NSWindow *window;
- (instancetype)initWithConfiguration:(NSDictionary *)configuration
                            isEditing:(BOOL)isEditing;
- (void)beginSheetModalForWindow:(NSWindow *)parent
                     nameIsTaken:(BOOL (^)(NSString *name))nameIsTaken
                      completion:(void (^)(NSDictionary *result))completion;
@end

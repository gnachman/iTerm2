//
//  iTermManualAIModelsPanelController.m
//  iTerm2
//
//  Moved from GeneralPreferencesViewController.m.
//

#import "iTermManualAIModelsPanelController.h"
#import "iTermAIKeyHint.h"

#import "GeneralPreferencesViewController.h"

#import "iTermMigrationHelper.h"
#import "SFSymbolEnum/SFSymbolEnum.h"
#import "NSBundle+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSTextField+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PasteboardHistory.h"
#import "RegexKitLite.h"
#import "WindowArrangements.h"
#import "iTerm2SharedARC-Swift.h"
#import "TaskNotifier.h"
#import "iTermSlider.h"
#import "NSObject+iTerm.h"
#import "iTermAPIHelper.h"
#import "iTermAdvancedGPUSettingsViewController.h"
#import "iTermApplicationDelegate.h"
#import "iTermBuriedSessions.h"
#import "iTermHotKeyController.h"
#import "iTermNotificationCenter.h"
#import "iTermPreferenceDidChangeNotification.h"
#import "iTermRemotePreferences.h"
#import "iTermScriptsMenuController.h"
#import "iTermShellHistoryController.h"
#import "iTermUserDefaults.h"
#import "iTermUserDefaultsObserver.h"
#import "iTermWarning.h"
#import <SSKeychain/SSKeychain.h>

NSString *const kAIManualModelIDKey = @"id";
NSString *const kAIManualModelNameKey = @"name";
NSString *const kAIManualModelURLKey = @"url";
NSString *const kAIManualModelAPIKey = @"api";
NSString *const kAIManualModelContextWindowTokensKey = @"contextWindowTokens";
NSString *const kAIManualModelMaxResponseTokensKey = @"maxResponseTokens";
NSString *const kAIManualModelHostedCodeInterpreterKey = @"hostedCodeInterpreter";
NSString *const kAIManualModelHostedFileSearchKey = @"hostedFileSearch";
NSString *const kAIManualModelHostedWebSearchKey = @"hostedWebSearch";
NSString *const kAIManualModelFunctionCallingKey = @"functionCalling";
NSString *const kAIManualModelStreamingKey = @"streaming";
NSString *const kAIManualModelVisionKey = @"vision";
NSString *const kAIManualModelVectorStoreKey = @"vectorStore";
NSString *const kAIManualModelSupportsTemperatureKey = @"supportsTemperature";
NSString *const kAIManualModelConfigurableThinkingKey = @"configurableThinking";
NSString *const kAIManualModelDynamicModelsKey = @"dynamicModels";
// For a dynamic entry, the single discovered model the user chose from the popup.
// Empty/absent = expose every discovered model. Must match
// LLMMetadata.ManualModelKey.dynamicSelectedModel.
NSString *const kAIManualModelDynamicSelectedModelKey = @"dynamicSelectedModel";
// Array of {"name","value"} dictionaries. Must match LLMMetadata.ManualModelKey.customHeaders.
NSString *const kAIManualModelCustomHeadersKey = @"customHeaders";
// Which key authorizes the model: an AIModelCredential.storedValue. Absent only
// in configurations saved before Automatic became host-bound, which
// LLMMetadata.credential(configuration:...) reads specially. Must match
// LLMMetadata.ManualModelKey.credential.
NSString *const kAIManualModelCredentialKey = @"credential";
// Never persisted. A duplicated configuration gets a new ID, so this carries the
// original's ID into the editor so it can offer the original's own key.
NSString *const kAIManualModelKeySourceIDKey = @"keySourceID";

// Tags for the editor's API key popup. A vendor's stored key uses the vendor's
// raw value, which is never negative.
static const NSInteger kAICredentialTagAutomatic = -1;
static const NSInteger kAICredentialTagModelKey = -2;
static const NSInteger kAICredentialTagNone = -3;
// The API key popup's width when its title is short, which leaves room for the
// key field beside it.
static const CGFloat kAICredentialPopupMinimumWidth = 210;

// Shows a non-blocking sheet on `window` with just an OK button.
void iTermGeneralPreferencesShowSheet(NSString *heading, NSString *body, NSWindow *window) {
    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.heading = heading;
    warning.title = body;
    warning.actionLabels = @[ iTermLocalizedOK() ];
    warning.warningType = kiTermWarningTypePersistent;
    warning.window = window;
    [warning runModalAsync:^(iTermWarningSelection selection, iTermWarning *shownWarning) {}];
}

// The two hints that explain a withheld API key. Shared by the main AI panel
// (under the default-model popup) and the manual model editor's own hint, so
// the same model can never be described two different ways in two places
// (issue 13021). Worded without "below", since only the editor has the Custom
// headers table beneath it.
static NSString *iTermAIKeyHintSelfHosted(void) {
    // The second clause is conditional, matching AIWithheldKeyAdvice: plain
    // Ollama or LM Studio on localhost needs no credential at all, and a bare
    // imperative would send those users to the Custom headers table for
    // nothing.
    return NSLocalizedStringWithDefaultValue(@"AIKeyHint.SelfHosted", nil, [NSBundle mainBundle], @"No API key is sent to a local endpoint. If it requires authentication, use a custom header.", @"Hint shown when the model URL is on the local network, where iTerm2 withholds the API key");
}

static NSString *const kAIManualModelsDefaultColumn = @"default";
static NSString *const kAIManualModelsModelColumn = @"model";
static NSString *const kAIManualModelsAPIColumn = @"api";
static NSString *const kAIManualModelsEndpointColumn = @"endpoint";

// Preset-popup tag scheme for the manual model editor: Custom is -1, catalog
// model presets use their index (0..n-1), and provider presets (OpenAI-compatible
// gateways) use their index plus this base so the two lists never collide.
static const NSInteger kAIProviderPresetTagBase = 100000;

typedef NS_ENUM(NSInteger, iTermManualAIModelManagerResponse) {
    iTermManualAIModelManagerResponseAdd = 1001,
    iTermManualAIModelManagerResponseEdit,
    iTermManualAIModelManagerResponseDuplicate,
    iTermManualAIModelManagerResponseDelete,
    iTermManualAIModelManagerResponseDefault
};

static NSInteger iTermManualAIModelIntegerValue(NSDictionary *configuration,
                                                NSString *key,
                                                NSInteger fallback) {
    id value = configuration[key];
    if ([value respondsToSelector:@selector(integerValue)]) {
        return [value integerValue];
    }
    return fallback;
}

static BOOL iTermManualAIModelBoolValue(NSDictionary *configuration, NSString *key) {
    id value = configuration[key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO;
}

NSString *iTermTitleForAIAPI(iTermAIAPI api) {
    switch (api) {
        case iTermAIAPIResponses:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.Responses", nil, [NSBundle mainBundle], @"Responses", @"Name of the Responses AI API");
        case iTermAIAPIChatCompletions:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.ChatCompletions", nil, [NSBundle mainBundle], @"Chat Completions", @"Name of the Chat Completions AI API");
        case iTermAIAPICompletions:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.Completions", nil, [NSBundle mainBundle], @"Completions", @"Name of the Completions AI API");
        case iTermAIAPIGemini:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.GoogleGemini", nil, [NSBundle mainBundle], @"Google Gemini", @"Name of the Google Gemini AI API");
        case iTermAIAPIEarlyO1:
            return NSLocalizedStringWithDefaultValue(@"AIAPI.ChatCompletionsEarlyO1", nil, [NSBundle mainBundle], @"Chat Completions (Early O1)", @"Name of the early-O1 Chat Completions AI API");
        case iTermAIAPILlama:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Ollama", nil, [NSBundle mainBundle], @"Ollama", @"Ollama provider name");
        case iTermAIAPIDeepSeek:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.DeepSeek", nil, [NSBundle mainBundle], @"DeepSeek", @"DeepSeek provider name");
        case iTermAIAPIAnthropic:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Anthropic", nil, [NSBundle mainBundle], @"Anthropic", @"Anthropic provider name");
        case iTermAIAPIAppleIntelligence:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.AppleIntelligence", nil, [NSBundle mainBundle], @"Apple Intelligence", @"Apple Intelligence provider name");
    }
    // An out-of-range api (e.g. api: 999 from hand-edited or synced prefs) would
    // otherwise fall off the end of this non-void function (UB). No default: in
    // the switch so -Wswitch still flags a genuinely new enum value. Mirror
    // LLMMetadata's tolerance of a bad api (iTermAIAPI(rawValue:) ?? .chatCompletions).
    return NSLocalizedStringWithDefaultValue(@"AIAPI.ChatCompletions", nil, [NSBundle mainBundle], @"Chat Completions", @"Name of the Chat Completions AI API");
}

// Human-readable provider name for the vendor whose stored key authorizes a
// model. Used both by the API Keys section and by the manual AI settings key
// hint so the two never disagree.
NSString *iTermAIVendorProviderName(iTermAIVendor vendor) {
    switch (vendor) {
        case iTermAIVendorOpenAI:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.OpenAI", nil, [NSBundle mainBundle], @"OpenAI", @"OpenAI provider name");
        case iTermAIVendorAnthropic:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Anthropic", nil, [NSBundle mainBundle], @"Anthropic", @"Anthropic provider name");
        case iTermAIVendorGemini:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Gemini", nil, [NSBundle mainBundle], @"Gemini", @"Gemini provider name");
        case iTermAIVendorDeepSeek:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.DeepSeek", nil, [NSBundle mainBundle], @"DeepSeek", @"DeepSeek provider name");
        case iTermAIVendorLlama:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Ollama", nil, [NSBundle mainBundle], @"Ollama", @"Ollama provider name");
        case iTermAIVendorApple:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.AppleIntelligence", nil, [NSBundle mainBundle], @"Apple Intelligence", @"Apple Intelligence provider name");
        case iTermAIVendorXAI:
            return NSLocalizedStringWithDefaultValue(@"AIProvider.Grok", nil, [NSBundle mainBundle], @"Grok", @"Grok (xAI) provider name");
    }
    return NSLocalizedStringWithDefaultValue(@"AIProvider.OpenAI", nil, [NSBundle mainBundle], @"OpenAI", @"OpenAI provider name");
}

// Whether the user can actually configure a key for this vendor. Only the
// vendors in the "Set API Key" sheet (see aiAPIKeyProviderVendors) have one.
// Llama endpoints are self-hosted and Apple runs on-device, so neither has an
// enterable key; the hint must not claim one exists.
static BOOL iTermAIVendorHasEnterableKey(iTermAIVendor vendor) {
    switch (vendor) {
        case iTermAIVendorOpenAI:
        case iTermAIVendorAnthropic:
        case iTermAIVendorGemini:
        case iTermAIVendorDeepSeek:
        case iTermAIVendorXAI:
            return YES;
        case iTermAIVendorLlama:
        case iTermAIVendorApple:
            return NO;
    }
    return YES;
}

// The hint that says which key authorizes a model. Shared by the main AI panel
// and the manual model editor so the two never describe the same model
// differently. `vendor` is the vendor whose stored key would be used (the chosen
// one for iTermAICredentialKindVendorKey, else the inferred one).
// `withheldForLocalEndpoint` and `withheldForUnrecognizedHost` apply only to
// automatic, which is the only kind that withholds a key from a local endpoint
// or from a host that is not the vendor's own. When `reportMissingKey` is set, a
// key that has not been entered is called out using `keyIsSet`.
NSString *iTermAIKeyHint(iTermAICredentialKind kind,
                         iTermAIVendor vendor,
                         BOOL withheldForLocalEndpoint,
                         BOOL withheldForUnrecognizedHost,
                         BOOL reportMissingKey,
                         BOOL keyIsSet) {
    switch (kind) {
        case iTermAICredentialKindNone:
            return NSLocalizedStringWithDefaultValue(@"AIKeyHint.NoneSelected", nil, [NSBundle mainBundle], @"No API key is sent. If the endpoint requires authentication, use a custom header.", @"Hint shown when the user chose to send no API key for a manual AI model");
        case iTermAICredentialKindModelKey:
            if (reportMissingKey && !keyIsSet) {
                return NSLocalizedStringWithDefaultValue(@"AIKeyHint.ModelKeyMissing", nil, [NSBundle mainBundle], @"No API key has been entered for this model yet.", @"Hint shown when a manual AI model is set to use its own API key but none is stored");
            }
            return NSLocalizedStringWithDefaultValue(@"AIKeyHint.ModelKey", nil, [NSBundle mainBundle], @"Authorizes with the API key entered for this model.", @"Hint shown when a manual AI model uses its own API key");
        case iTermAICredentialKindAutomatic:
            if (withheldForLocalEndpoint) {
                return iTermAIKeyHintSelfHosted();
            }
            if (withheldForUnrecognizedHost) {
                return NSLocalizedStringWithDefaultValue(@"AIKeyHint.UnrecognizedHost", nil, [NSBundle mainBundle], @"No API key is sent automatically, since this endpoint is not run by the model’s provider. Choose the key it needs, or use a custom header.", @"Hint shown when a manual AI model’s endpoint is not its provider’s own server (for example a third-party gateway), where the automatic API key choice sends no key");
            }
            break;
        case iTermAICredentialKindVendorKey:
            break;
    }
    if (!iTermAIVendorHasEnterableKey(vendor)) {
        // No key can be configured: self-hosted (Llama) or Apple Intelligence
        // (which runs on-device or via Private Cloud Compute).
        return NSLocalizedStringWithDefaultValue(@"AIKeyHint.NoKeyUsed", nil, [NSBundle mainBundle], @"No API key is used.", @"Hint shown when the selected model needs no API key");
    }
    if (reportMissingKey && !keyIsSet) {
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIKeyHint.NoKeySet", nil, [NSBundle mainBundle], @"No %@ API key is set yet.", @"Hint telling the user no API key is set yet for a provider; %@ is the provider name"),
                iTermAIVendorProviderName(vendor)];
    }
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIKeyHint.Authorizes", nil, [NSBundle mainBundle], @"Authorizes with your %@ API key.", @"Hint telling the user which provider's API key authorizes the model; %@ is the provider name"),
            iTermAIVendorProviderName(vendor)];
}

// Every hint the manual model editor can show (it never reports a missing key),
// in the running language, so it can reserve room for the longest.
static NSArray<NSString *> *iTermAIKeyHintEditorVariants(void) {
    NSMutableOrderedSet<NSString *> *result = [NSMutableOrderedSet orderedSet];
    const iTermAICredentialKind kinds[] = {
        iTermAICredentialKindAutomatic,
        iTermAICredentialKindVendorKey,
        iTermAICredentialKindModelKey,
        iTermAICredentialKindNone
    };
    const iTermAIVendor vendors[] = {
        iTermAIVendorDeepSeek,
        iTermAIVendorGemini,
        iTermAIVendorOpenAI,
        iTermAIVendorLlama,
        iTermAIVendorAnthropic,
        iTermAIVendorApple,
        iTermAIVendorXAI
    };
    for (size_t k = 0; k < sizeof(kinds) / sizeof(*kinds); k++) {
        for (size_t v = 0; v < sizeof(vendors) / sizeof(*vendors); v++) {
            for (int withheld = 0; withheld < 2; withheld++) {
                for (int withheldFromHost = 0; withheldFromHost < 2; withheldFromHost++) {
                    [result addObject:iTermAIKeyHint(kinds[k], vendors[v], withheld, withheldFromHost, NO, YES)];
                }
            }
        }
    }
    return result.array;
}

static NSString *iTermManualAIModelHost(NSDictionary *configuration) {
    NSString *url = configuration[kAIManualModelURLKey] ?: @"";
    if (url.length == 0) {
        return @"";
    }
    NSURL *parsedURL = [NSURL URLWithString:url];
    return parsedURL.host ?: url;
}

// A read-only text cell that vertically centers its text within the row.
@interface iTermVerticallyCenteredTextFieldCell : NSTextFieldCell
@end

@implementation iTermVerticallyCenteredTextFieldCell
- (NSRect)titleRectForBounds:(NSRect)bounds {
    NSRect rect = [super titleRectForBounds:bounds];
    const CGFloat textHeight = self.attributedStringValue.size.height;
    const CGFloat delta = (rect.size.height - textHeight) / 2.0;
    if (delta > 0) {
        rect.origin.y += delta;
        rect.size.height -= delta;
    }
    return rect;
}

- (void)drawInteriorWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    [super drawInteriorWithFrame:[self titleRectForBounds:cellFrame] inView:controlView];
}
@end

@implementation iTermManualAIModelsPanelController {
    NSWindow *_window;
    NSTableView *_tableView;
    NSSegmentedControl *_addDeleteControl;
    NSSegmentedControl *_editControl;
}

- (instancetype)initWithConfigurations:(NSArray<NSDictionary *> *)configurations
                      defaultModelName:(NSString *)defaultModelName
                      economyModelName:(NSString *)economyModelName
                         selectedIndex:(NSInteger)selectedIndex {
    self = [super init];
    if (self) {
        _configurations = [NSMutableArray array];
        for (NSDictionary *configuration in configurations) {
            [_configurations addObject:[configuration mutableCopy]];
        }
        _defaultModelName = [defaultModelName copy];
        _economyModelName = [economyModelName copy];
        _selectedIndex = selectedIndex;
        [self buildWindow];
        [self reloadSelectingIndex:selectedIndex];
    }
    return self;
}

- (NSWindow *)window {
    return _window;
}

- (void)buildWindow {
    const CGFloat width = 600;
    const CGFloat height = 300;
    const CGFloat margin = 20;
    const CGFloat tableWidth = width - 2 * margin;   // right edge at width - margin
    const CGFloat bottomRowY = 20;
    const CGFloat okWidth = 90;
    const CGFloat okHeight = 30;
    const CGFloat tableBottom = bottomRowY + okHeight + 14;
    const CGFloat tableTop = height - margin;

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                          styleMask:NSWindowStyleMaskTitled
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = NSLocalizedStringWithDefaultValue(@"AIManualModels.WindowTitle", nil, [NSBundle mainBundle], @"Manual AI Models", @"Title of the manual AI models panel window");
    NSView *content = _window.contentView;

    NSScrollView *scrollView =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(margin, tableBottom, tableWidth, tableTop - tableBottom)];
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.borderType = NSBezelBorder;

    _tableView = [[NSTableView alloc] initWithFrame:scrollView.bounds];
    _tableView.delegate = self;
    _tableView.dataSource = self;
    _tableView.headerView = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, tableWidth, 22)];
    _tableView.usesAlternatingRowBackgroundColors = YES;
    _tableView.allowsMultipleSelection = NO;
    _tableView.rowHeight = 28;
    _tableView.target = self;
    _tableView.doubleAction = @selector(tableDoubleClicked:);

    NSArray<NSDictionary *> *columns = @[
        @{ @"identifier": kAIManualModelsModelColumn, @"title": NSLocalizedStringWithDefaultValue(@"AIManualModels.ModelColumn", nil, [NSBundle mainBundle], @"Model", @"Column title for the model name"), @"width": @260 },
        @{ @"identifier": kAIManualModelsAPIColumn, @"title": NSLocalizedStringWithDefaultValue(@"AIManualModels.APIColumn", nil, [NSBundle mainBundle], @"API", @"Column title for the API"), @"width": @130 },
        @{ @"identifier": kAIManualModelsEndpointColumn, @"title": NSLocalizedStringWithDefaultValue(@"AIManualModels.EndpointColumn", nil, [NSBundle mainBundle], @"Endpoint", @"Column title for the endpoint"), @"width": @150 }
    ];
    for (NSDictionary *spec in columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:spec[@"identifier"]];
        column.title = spec[@"title"];
        column.width = [spec[@"width"] doubleValue];
        column.resizingMask = NSTableColumnUserResizingMask;
        iTermVerticallyCenteredTextFieldCell *cell = [[iTermVerticallyCenteredTextFieldCell alloc] init];
        cell.editable = NO;
        cell.selectable = NO;
        column.dataCell = cell;
        [_tableView addTableColumn:column];
    }
    scrollView.documentView = _tableView;
    [content addSubview:scrollView];

    // Add / remove on the left, then edit / duplicate / default.
    _addDeleteControl = [self makeSegmentedControlWithSegments:@[
        @{ @"symbol": SFSymbolGetString(SFSymbolPlus), @"tip": iTermLocalizedAdd() },
        @{ @"symbol": SFSymbolGetString(SFSymbolMinus), @"tip": NSLocalizedStringWithDefaultValue(@"General.Delete", nil, [NSBundle mainBundle], @"Delete", @"Delete: used on buttons, menu items and other controls") }
    ] action:@selector(addDeleteClicked:)];
    _editControl = [self makeSegmentedControlWithSegments:@[
        @{ @"symbol": SFSymbolGetString(SFSymbolPencil), @"tip": iTermLocalizedEdit() },
        @{ @"symbol": SFSymbolGetString(SFSymbolPlusSquareOnSquare), @"tip": NSLocalizedStringWithDefaultValue(@"AIManualModels.Duplicate", nil, [NSBundle mainBundle], @"Duplicate", @"Tooltip for the duplicate model button") },
        @{ @"symbol": SFSymbolGetString(SFSymbolStar), @"tip": NSLocalizedStringWithDefaultValue(@"AIManualModels.ToggleDefault", nil, [NSBundle mainBundle], @"Toggle Default", @"Tooltip for the toggle default model button") },
        @{ @"symbol": SFSymbolGetString(SFSymbolLeaf),
           @"tip": NSLocalizedStringWithDefaultValue(@"AIManualModels.ToggleEconomyModel", nil, [NSBundle mainBundle], @"Toggle Economy Model. A cheaper model used for frequent background jobs "
                   @"like command-safety checks and screen-idle detection.", @"Tooltip for the toggle economy model button") }
    ] action:@selector(editControlClicked:)];

    const CGFloat controlY = bottomRowY + (okHeight - _addDeleteControl.frame.size.height) / 2.0;
    NSRect addFrame = _addDeleteControl.frame;
    addFrame.origin = NSMakePoint(margin, controlY);
    _addDeleteControl.frame = addFrame;
    [content addSubview:_addDeleteControl];

    NSRect editFrame = _editControl.frame;
    editFrame.origin = NSMakePoint(NSMaxX(addFrame) + 12, controlY);
    _editControl.frame = editFrame;
    [content addSubview:_editControl];

    // OK: its right edge aligns with the table's right edge.
    NSButton *ok = [NSButton buttonWithTitle:iTermLocalizedOK() target:self action:@selector(okClicked:)];
    ok.bezelStyle = NSBezelStyleRounded;
    ok.keyEquivalent = @"\r";
    ok.frame = NSMakeRect(margin + tableWidth - okWidth, bottomRowY, okWidth, okHeight);
    [content addSubview:ok];

    _window.initialFirstResponder = _tableView;
    _window.defaultButtonCell = ok.cell;
}

- (void)reloadSelectingIndex:(NSInteger)index {
    [_tableView reloadData];
    if (self.configurations.count > 0) {
        const NSInteger clamped = MAX(0, MIN(index, (NSInteger)self.configurations.count - 1));
        self.selectedIndex = clamped;
        [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)clamped]
                byExtendingSelection:NO];
    } else {
        self.selectedIndex = -1;
    }
    [self updateSegmentEnabled];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)self.configurations.count;
}

- (id)tableView:(NSTableView *)tableView
objectValueForTableColumn:(NSTableColumn *)tableColumn
            row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.configurations.count) {
        return @"";
    }
    NSDictionary *configuration = self.configurations[(NSUInteger)row];
    NSString *identifier = tableColumn.identifier;
    if ([identifier isEqualToString:kAIManualModelsModelColumn]) {
        NSString *name = [configuration[kAIManualModelNameKey] isKindOfClass:NSString.class]
            ? configuration[kAIManualModelNameKey]
            : NSLocalizedStringWithDefaultValue(@"AIManualModels.UntitledModel", nil, [NSBundle mainBundle], @"Untitled model", @"Placeholder name for a manual AI model with no name");
        // A leading black star marks the default model, matching the profile list.
        // A leaf SF Symbol marks the economy model. The two are mutually
        // exclusive per row.
        if ([name isEqualToString:self.defaultModelName]) {
            // Localization unneeded
            return [@"★ " stringByAppendingString:name];
        }
        if (self.economyModelName.length > 0 && [name isEqualToString:self.economyModelName]) {
            return [self economyMarkedNameForColumn:tableColumn name:name];
        }
        return name;
    }
    if ([identifier isEqualToString:kAIManualModelsAPIColumn]) {
        iTermAIAPI api = (iTermAIAPI)iTermManualAIModelIntegerValue(configuration,
                                                                   kAIManualModelAPIKey,
                                                                   iTermAIAPIChatCompletions);
        return iTermTitleForAIAPI(api);
    }
    if ([identifier isEqualToString:kAIManualModelsEndpointColumn]) {
        return iTermManualAIModelHost(configuration);
    }
    return @"";
}

// The model-name cell for the economy model: a leaf SF Symbol (tinted to the
// text color so it stays monochrome, like the default row's star) followed by
// the model name.
- (NSAttributedString *)economyMarkedNameForColumn:(NSTableColumn *)column name:(NSString *)name {
    NSFont *font = [column.dataCell isKindOfClass:NSCell.class] ? [column.dataCell font] : nil;
    if (!font) {
        font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }
    NSDictionary *attributes = @{ NSFontAttributeName: font,
                                  NSForegroundColorAttributeName: NSColor.labelColor };

    NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.labelColor];
    NSImage *image = [[NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolLeaf)
                               accessibilityDescription:NSLocalizedStringWithDefaultValue(@"AIManualModels.EconomyModelAccessibility", nil, [NSBundle mainBundle], @"Economy model", @"Accessibility description for the economy model marker symbol")]
                      imageWithSymbolConfiguration:config];
    const CGFloat side = font.pointSize + 1;
    image.size = NSMakeSize(side, side);
    attachment.image = image;

    NSMutableAttributedString *result =
        [[NSMutableAttributedString alloc] initWithAttributedString:
            [NSAttributedString attributedStringWithAttachment:attachment]];
    [result appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:name]
                                                                   attributes:attributes]];
    return result;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    self.selectedIndex = _tableView.selectedRow;
    [self updateSegmentEnabled];
}

- (NSSegmentedControl *)makeSegmentedControlWithSegments:(NSArray<NSDictionary *> *)segments
                                                  action:(SEL)action {
    NSSegmentedControl *control = [[NSSegmentedControl alloc] init];
    control.segmentCount = (NSInteger)segments.count;
    control.trackingMode = NSSegmentSwitchTrackingMomentary;
    control.target = self;
    control.action = action;
    for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
        NSDictionary *segment = segments[(NSUInteger)i];
        NSImage *image = [NSImage imageWithSystemSymbolName:segment[@"symbol"]
                                  accessibilityDescription:segment[@"tip"]];
        [control setImage:image forSegment:i];
        [control setWidth:34 forSegment:i];
        [control setToolTip:segment[@"tip"] forSegment:i];
    }
    [control sizeToFit];
    return control;
}

- (BOOL)ensureSelectionForSegmentAction {
    self.selectedIndex = _tableView.selectedRow;
    if (self.selectedIndex < 0 || self.selectedIndex >= (NSInteger)self.configurations.count) {
        NSBeep();
        return NO;
    }
    return YES;
}

- (void)updateSegmentEnabled {
    const BOOL hasSelection = self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.configurations.count;
    [_addDeleteControl setEnabled:YES forSegment:0];        // Add is always available.
    [_addDeleteControl setEnabled:hasSelection forSegment:1]; // Delete needs a selection.

    // The economy toggle is the last (leaf) segment. It is unavailable for the
    // default model because a model can't be both the default and the economy
    // model. Disabling the control (rather than beeping on click) shows the
    // reason: the selected row already carries the default star.
    NSString *selectedName = nil;
    if (hasSelection) {
        id value = self.configurations[(NSUInteger)self.selectedIndex][kAIManualModelNameKey];
        selectedName = [value isKindOfClass:NSString.class] ? value : nil;
    }
    const BOOL selectedIsDefault = selectedName != nil &&
        [selectedName isEqualToString:self.defaultModelName];
    // A dynamic (auto-discovering) entry is a whole server, not a single model, so
    // it cannot be the default or economy model: those store a model NAME that
    // would be the server label, which never matches a discovered tag. Disable
    // both actions for such a row (the user picks a concrete tag in the chat
    // model picker instead).
    const BOOL selectedIsDynamic = hasSelection &&
        [self.configurations[(NSUInteger)self.selectedIndex][kAIManualModelDynamicModelsKey] boolValue];
    const NSInteger defaultSegment = 2;
    const NSInteger economySegment = _editControl.segmentCount - 1;
    for (NSInteger i = 0; i < _editControl.segmentCount; i++) {
        BOOL enabled = hasSelection && !(i == economySegment && selectedIsDefault);
        if (selectedIsDynamic && (i == defaultSegment || i == economySegment)) {
            enabled = NO;
        }
        [_editControl setEnabled:enabled forSegment:i];
    }
}

- (void)tableDoubleClicked:(id)sender {
    if (_tableView.clickedRow >= 0) {
        [self.delegate manualModelsPanel:self editRow:_tableView.clickedRow];
    }
}

- (void)addDeleteClicked:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) {
        [self.delegate manualModelsPanelAdd:self];
        return;
    }
    if ([self ensureSelectionForSegmentAction]) {
        [self.delegate manualModelsPanel:self deleteRow:self.selectedIndex];
    }
}

- (void)editControlClicked:(NSSegmentedControl *)sender {
    if (![self ensureSelectionForSegmentAction]) {
        return;
    }
    switch (sender.selectedSegment) {
        case 0:
            [self.delegate manualModelsPanel:self editRow:self.selectedIndex];
            break;
        case 1:
            [self.delegate manualModelsPanel:self duplicateRow:self.selectedIndex];
            break;
        case 2:
            [self.delegate manualModelsPanel:self setDefaultRow:self.selectedIndex];
            break;
        case 3:
            [self.delegate manualModelsPanel:self setEconomyRow:self.selectedIndex];
            break;
        default:
            break;
    }
}

- (void)okClicked:(id)sender {
    [self.delegate manualModelsPanelDone:self];
}

@end

// The three titles the editor's Fetch Models button switches among.
static NSString *iTermManualAIModelEditorFetchModelsTitle(void) {
    return NSLocalizedStringWithDefaultValue(@"AIModelEditor.FetchModels", nil, [NSBundle mainBundle], @"Fetch Models", @"Button that lists models installed on the server");
}

static NSString *iTermManualAIModelEditorRefreshModelsTitle(void) {
    return NSLocalizedStringWithDefaultValue(@"AIModelEditor.RefreshModels", nil, [NSBundle mainBundle], @"Refresh Models", @"Button that re-lists models installed on the Ollama server");
}

static NSString *iTermManualAIModelEditorFetchingTitle(void) {
    return NSLocalizedStringWithDefaultValue(@"AIModelEditor.FetchingProgress", nil, [NSBundle mainBundle], @"Fetching…", @"Transient button title while the app lists models from the server");
}

@implementation iTermManualAIModelEditorController {
    NSWindow *_window;
    NSDictionary *_base;
    BOOL _isEditing;
    NSPopUpButton *_presetPopup;
    NSArray<iTermAIModel *> *_presets;
    NSArray<iTermAIProviderPreset *> *_providerPresets;
    NSTextField *_nameField;
    NSTextField *_urlField;
    NSPopUpButton *_apiPopup;
    // Which key authorizes the model (issue 13105), and the field for the
    // model's own key, shown only when that is the choice.
    NSPopUpButton *_credentialPopup;
    NSSecureTextField *_modelAPIKeyField;
    NSTextField *_apiKeyHintLabel;
    NSTextField *_contextField;
    NSTextField *_responseField;
    NSPopUpButton *_vectorStorePopup;
    NSButton *_supportsTemperatureButton;
    NSButton *_configurableThinkingButton;
    NSButton *_dynamicModelsButton;
    // Shown in place of the Model text field while auto-discovery is on: the user
    // picks one discovered model (or "All installed models") from it.
    NSPopUpButton *_modelPopup;
    NSTableView *_headersTable;
    NSMutableArray<NSMutableDictionary *> *_headers;
    NSMutableDictionary<NSString *, NSButton *> *_featureButtons;
    NSButton *_testButton;
    NSButton *_fetchModelsButton;
    // Every title the Fetch Models button can show. -layoutForTranslations
    // widens the button to fit the widest.
    NSArray<NSString *> *_fetchModelsButtonTitles;
    // A Fetch Models request is in flight. The button stays disabled and reads
    // “Fetching…” until it finishes, whatever else changes in the editor.
    BOOL _fetchingModels;
    NSProgressIndicator *_testSpinner;
    // For -layoutForTranslations: the right-aligned labels in the left column,
    // the checkboxes in the right column, the buttons pinned to the right
    // edge, and where the right column starts.
    NSArray<NSTextField *> *_columnLabels;
    NSArray<NSButton *> *_columnCheckboxes;
    NSArray<NSButton *> *_rightAnchoredButtons;
    CGFloat _fieldX;
    // The running connection test, if any. While set, the test button stops it.
    iTermAIConnectionTest *_connectionTest;
    NSString *_testButtonIdleTitle;
    NSDictionary *_result;
    BOOL (^_nameIsTaken)(NSString *name);
    // The Model name typed before auto-discovery was toggled on. Stashed so
    // toggling discovery back off restores it instead of leaving the field blank
    // (Save requires a model name for a non-dynamic entry).
    NSString *_stashedModelName;
    // The API popup selection before auto-discovery was toggled on. Auto-discovery
    // pins the API to Ollama; stash the prior tag so toggling back off restores the
    // user's choice instead of silently persisting Ollama on Save. nil = not stashed.
    NSNumber *_stashedAPITag;
    // The URL the dynamic-model popup was last rebuilt for. When the URL changes, the
    // previously-chosen model belongs to the OLD server and must not be carried into
    // the new server's popup (it would save a tag the new server lacks). nil until
    // the first rebuild so the initial load still restores the saved selection.
    NSString *_lastDynamicPopupURL;
}

- (instancetype)initWithConfiguration:(NSDictionary *)configuration
                            isEditing:(BOOL)isEditing {
    return [self initWithConfiguration:configuration
                             isEditing:isEditing
                     apiKeyHintStrings:iTermAIKeyHintEditorVariants()];
}

// apiKeyHintStrings are the hints the API key hint must have room for. Tests
// pass a translation's hints to check the layout in that language.
- (instancetype)initWithConfiguration:(NSDictionary *)configuration
                            isEditing:(BOOL)isEditing
                    apiKeyHintStrings:(NSArray<NSString *> *)apiKeyHintStrings {
    self = [super init];
    if (self) {
        _base = [configuration copy] ?: @{};
        _isEditing = isEditing;
        _featureButtons = [NSMutableDictionary dictionary];
        [self buildWindowWithAPIKeyHintStrings:apiKeyHintStrings];
    }
    return self;
}

- (NSWindow *)window {
    return _window;
}

// A checkbox for a per-model quirk the config could not previously express. Its
// initial state matches the runtime fallback in LLMMetadata.manualModel: a
// stored value wins; when absent it uses catalogValue (the same-named built-in's
// value). Advances *y down one row so callers can stack more controls.
- (NSButton *)addQuirkCheckboxWithTitle:(NSString *)title
                                    key:(NSString *)key
                           catalogValue:(BOOL)catalogValue
                                tooltip:(NSString *)tooltip
                                    toY:(CGFloat *)y
                                 fieldX:(CGFloat)fieldX
                                  width:(CGFloat)fieldWidth
                                content:(NSView *)content {
    NSButton *button = [NSButton checkboxWithTitle:title target:nil action:nil];
    button.frame = NSMakeRect(fieldX, *y, fieldWidth, 22);
    const BOOL value = (_base[key] != nil) ? iTermManualAIModelBoolValue(_base, key) : catalogValue;
    button.state = value ? NSControlStateValueOn : NSControlStateValueOff;
    button.toolTip = tooltip;
    [content addSubview:button];
    *y -= 26;
    return button;
}

// The API key hint label, before it is given a frame.
+ (NSTextField *)makeAPIKeyHintLabel {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    label.textColor = [NSColor secondaryLabelColor];
    // Wrapped, with as many lines as the text needs. The self-hosted variant
    // is an instruction, not a label, and does not fit the 388pt column on one
    // line in English, and the gateway variant takes four lines in German;
    // truncating either would hide the actionable half.
    label.usesSingleLineMode = NO;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 0;
    return label;
}

// The height of the API key hint label: enough for the longest of `strings` at
// `width`, and never less than the two lines it was designed with.
+ (CGFloat)apiKeyHintHeightForStrings:(NSArray<NSString *> *)strings width:(CGFloat)width {
    const CGFloat minimumHeight = 30;
    NSTextField *label = [self makeAPIKeyHintLabel];
    const NSRect bounds = NSMakeRect(0, 0, width, CGFLOAT_MAX);
    CGFloat height = minimumHeight;
    for (NSString *string in strings) {
        label.stringValue = string;
        // The 2 points over the text are the slack the two-line height had.
        height = MAX(height, ceil([label.cell cellSizeForBounds:bounds].height) + 2);
    }
    return height;
}

// The form is laid out for English: a 150-point label column and a right
// column sized to the window. Translations can be longer, so widen the label
// column to fit the longest label, and the right column to fit the longest
// checkbox, growing the window to match. The Test Connection button grows to
// fit its title too. English is unchanged. Safe to call again after a title
// changes.
- (void)layoutForTranslations {
    NSView *content = _window.contentView;
    CGFloat labelExtra = 0;
    for (NSTextField *label in _columnLabels) {
        labelExtra = MAX(labelExtra, ceil(label.cell.cellSize.width) - NSWidth(label.frame));
    }
    CGFloat fieldExtra = 0;
    for (NSButton *checkbox in _columnCheckboxes) {
        fieldExtra = MAX(fieldExtra, ceil(checkbox.cell.cellSize.width) - NSWidth(checkbox.frame));
    }
    labelExtra = MAX(0, labelExtra);
    fieldExtra = MAX(0, fieldExtra);
    const CGFloat extra = labelExtra + fieldExtra;
    const CGFloat oldWidth = NSWidth(content.bounds);
    // Everything that ends at the right margin, like the text fields, widens.
    const CGFloat rightEdge = NSMaxX(_columnCheckboxes.firstObject.frame);
    const CGFloat fieldX = _fieldX;

    if (extra > 0) {
        // Move the subviews by hand rather than letting autoresizing do it.
        const BOOL autoresizes = content.autoresizesSubviews;
        content.autoresizesSubviews = NO;
        [_window setContentSize:NSMakeSize(oldWidth + extra, NSHeight(content.bounds))];
        content.autoresizesSubviews = autoresizes;

        for (NSView *view in content.subviews) {
            NSRect frame = view.frame;
            if ([_columnLabels containsObject:(NSTextField *)view]) {
                frame.size.width += labelExtra;
            } else if ([_rightAnchoredButtons containsObject:(NSButton *)view]) {
                frame.origin.x += extra;
            } else if (NSMinX(frame) >= fieldX - 0.5) {
                frame.origin.x += labelExtra;
                if (NSMaxX(view.frame) >= rightEdge - 0.5 || view == _nameField || view == _modelPopup) {
                    frame.size.width += fieldExtra;
                }
            } else if (NSMaxX(frame) >= rightEdge - 0.5) {
                // The title spans the window.
                frame.size.width += extra;
            }
            view.frame = frame;
        }
    }

    [self fitFetchModelsButton];

    NSRect testFrame = _testButton.frame;
    testFrame.size.width = MAX(NSWidth(testFrame), ceil(_testButton.cell.cellSize.width));
    _testButton.frame = testFrame;
    NSRect spinnerFrame = _testSpinner.frame;
    spinnerFrame.origin.x = NSMaxX(testFrame) + 8;
    _testSpinner.frame = spinnerFrame;
}

// Widen the Fetch Models button leftward to fit the widest title it can show,
// keeping its right edge flush with the fields below. The Model field (and the
// popup that takes its place) gives up the room.
- (void)fitFetchModelsButton {
    NSString *currentTitle = _fetchModelsButton.title;
    CGFloat needed = NSWidth(_fetchModelsButton.frame);
    for (NSString *title in _fetchModelsButtonTitles) {
        _fetchModelsButton.title = title;
        needed = MAX(needed, ceil(_fetchModelsButton.cell.cellSize.width));
    }
    _fetchModelsButton.title = currentTitle;
    const CGFloat growth = needed - NSWidth(_fetchModelsButton.frame);
    if (growth <= 0) {
        return;
    }
    NSRect buttonFrame = _fetchModelsButton.frame;
    buttonFrame.origin.x -= growth;
    buttonFrame.size.width += growth;
    _fetchModelsButton.frame = buttonFrame;

    NSRect nameFrame = _nameField.frame;
    nameFrame.size.width -= growth;
    _nameField.frame = nameFrame;
    _modelPopup.frame = nameFrame;
}

- (void)buildWindowWithAPIKeyHintStrings:(NSArray<NSString *> *)apiKeyHintStrings {
    // Wide enough for the API-key hint line under the API popup to fit longer
    // localizations (e.g. Russian) without truncating.
    const CGFloat width = 590;
    const CGFloat margin = 20;
    const CGFloat labelWidth = 150;
    const CGFloat fieldX = margin + labelWidth + 12;
    const CGFloat fieldWidth = width - margin - fieldX;
    const CGFloat rowHeight = 30;
    // The hint under the API key row is as tall as the longest hint it can show
    // in this language needs (QA finding F-140).
    const CGFloat hintHeight = [iTermManualAIModelEditorController apiKeyHintHeightForStrings:apiKeyHintStrings
                                                                                        width:fieldWidth];
    // Height must clear the fixed button row (Save/Cancel/Test) at y=16..46: the
    // content flows downward from height-66 and the custom-headers add/remove
    // control lands at height-708 (with a two-line hint), so the window has to
    // be tall enough to keep that (and the headers table above it) above the
    // buttons with a small gap. The 14 over the old 756 is the second line the
    // API-key hint uses, the 30 after that is the API key row, and a hint
    // taller than two lines grows the window by the difference.
    const CGFloat height = 800 + (hintHeight - 30);

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                          styleMask:NSWindowStyleMaskTitled
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = _isEditing ? NSLocalizedStringWithDefaultValue(@"AIModelEditor.EditTitle", nil, [NSBundle mainBundle], @"Edit Manual AI Model", @"Window title when editing a manual AI model") : NSLocalizedStringWithDefaultValue(@"AIModelEditor.AddTitle", nil, [NSBundle mainBundle], @"Add Manual AI Model", @"Window title when adding a manual AI model");
    NSView *content = _window.contentView;

    NSTextField *title = [NSTextField labelWithString:_window.title];
    title.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    title.frame = NSMakeRect(margin, height - 34, width - 2 * margin, 20);
    [content addSubview:title];

    __block CGFloat y = height - 66;
    NSMutableArray<NSTextField *> *columnLabels = [NSMutableArray array];
    void (^addLabel)(NSString *) = ^(NSString *labelTitle) {
        NSTextField *label = [NSTextField labelWithString:labelTitle];
        label.alignment = NSTextAlignmentRight;
        label.frame = NSMakeRect(margin, y + 3, labelWidth, 20);
        [content addSubview:label];
        [columnLabels addObject:label];
    };
    NSTextField *(^addTextField)(NSString *, NSString *) = ^NSTextField *(NSString *labelTitle, NSString *value) {
        addLabel(labelTitle);
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
        field.stringValue = [value isKindOfClass:NSString.class] ? value : @"";
        [content addSubview:field];
        y -= rowHeight;
        return field;
    };

    // Presets copy a built-in model's settings into the form so a user can start
    // from something close to what they want and tweak it.
    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.PresetLabel", nil, [NSBundle mainBundle], @"Preset:", @"Label for the preset popup"));
    _presetPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
    [_presetPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.PresetCustom", nil, [NSBundle mainBundle], @"Custom", @"Preset popup option for a custom (non-preset) model")];
    _presetPopup.lastItem.tag = -1;
    [_presetPopup.menu addItem:[NSMenuItem separatorItem]];
    _presets = [[AIMetadata instance] presetModels];
    for (NSInteger i = 0; i < (NSInteger)_presets.count; i++) {
        [_presetPopup addItemWithTitle:_presets[(NSUInteger)i].name];
        _presetPopup.lastItem.tag = i;
    }
    // Third-party OpenAI-compatible gateways. Unlike the catalog presets above,
    // these fill in the endpoint and API but leave the model name for the user.
    _providerPresets = [[AIMetadata instance] providerPresets];
    if (_providerPresets.count > 0) {
        [_presetPopup.menu addItem:[NSMenuItem separatorItem]];
        for (NSInteger i = 0; i < (NSInteger)_providerPresets.count; i++) {
            [_presetPopup addItemWithTitle:_providerPresets[(NSUInteger)i].name];
            _presetPopup.lastItem.tag = kAIProviderPresetTagBase + i;
        }
    }
    [_presetPopup selectItemWithTag:-1];
    _presetPopup.target = self;
    _presetPopup.action = @selector(presetSelected:);
    [content addSubview:_presetPopup];
    y -= rowHeight + 8;

    _nameField = addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelLabel", nil, [NSBundle mainBundle], @"Model:", @"Label for the model name field"), _base[kAIManualModelNameKey]);
    // Shrink the Model field and add a button that lists the models on the server
    // (Ollama /api/tags, or GET /models for OpenAI- and Anthropic-style APIs), so
    // the user can pick instead of typing an exact name.
    {
        const CGFloat fetchWidth = 130;
        NSRect nameFrame = _nameField.frame;
        nameFrame.size.width -= (fetchWidth + 6);
        _nameField.frame = nameFrame;
        _fetchModelsButtonTitles = @[ iTermManualAIModelEditorFetchModelsTitle(),
                                      iTermManualAIModelEditorRefreshModelsTitle(),
                                      iTermManualAIModelEditorFetchingTitle() ];
        _fetchModelsButton = [NSButton buttonWithTitle:iTermManualAIModelEditorFetchModelsTitle()
                                                target:self
                                                action:@selector(fetchModels:)];
        _fetchModelsButton.bezelStyle = NSBezelStyleRounded;
        _fetchModelsButton.frame = NSMakeRect(NSMaxX(nameFrame) + 6, nameFrame.origin.y - 1,
                                              fetchWidth, 24);
        [content addSubview:_fetchModelsButton];

        // In auto-discovery mode this popup replaces the Model text field: the user
        // picks one discovered model (or "All installed models") instead of typing a
        // tag. Same slot as the (shrunk) Model field; shown/hidden by
        // updateDynamicModelsEditorState. Populated by reloadDynamicModelPopup.
        _modelPopup = [[NSPopUpButton alloc] initWithFrame:_nameField.frame pullsDown:NO];
        _modelPopup.target = self;
        _modelPopup.action = @selector(dynamicModelPopupChanged:);
        _modelPopup.hidden = YES;
        [content addSubview:_modelPopup];
    }
    _urlField = addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLLabel", nil, [NSBundle mainBundle], @"URL:", @"Label for the URL field"), _base[kAIManualModelURLKey]);

    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.APILabel", nil, [NSBundle mainBundle], @"API:", @"Label for the API popup"));
    _apiPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
    NSArray<NSNumber *> *apis = @[
        @(iTermAIAPIResponses),
        @(iTermAIAPIChatCompletions),
        @(iTermAIAPIAnthropic),
        @(iTermAIAPIGemini),
        @(iTermAIAPIDeepSeek),
        @(iTermAIAPILlama),
        @(iTermAIAPICompletions),
        @(iTermAIAPIEarlyO1)
    ];
    for (NSNumber *number in apis) {
        iTermAIAPI api = (iTermAIAPI)number.unsignedIntegerValue;
        [_apiPopup addItemWithTitle:iTermTitleForAIAPI(api)];
        _apiPopup.lastItem.tag = (NSInteger)api;
    }
    [_apiPopup selectItemWithTag:iTermManualAIModelIntegerValue(_base,
                                                                kAIManualModelAPIKey,
                                                                iTermAIAPIChatCompletions)];
    _apiPopup.target = self;
    _apiPopup.action = @selector(apiKeyHintInputDidChange:);
    [content addSubview:_apiPopup];
    y -= rowHeight;

    // Which key to send. Automatic keeps the inference from the API, URL, and
    // model name, which guesses wrong for a gateway whose model names mention
    // another vendor (issue 13105), so the user can pick one explicitly.
    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.APIKeyLabel", nil, [NSBundle mainBundle], @"API key:", @"Label for the popup that chooses which API key a manual AI model sends"));
    const CGFloat credentialPopupWidth = kAICredentialPopupMinimumWidth;
    _credentialPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, credentialPopupWidth, 24)];
    [_credentialPopup addItemWithTitle:@""];  // Titled by updateAutomaticCredentialTitle.
    _credentialPopup.lastItem.tag = kAICredentialTagAutomatic;
    [_credentialPopup.menu addItem:[NSMenuItem separatorItem]];
    for (NSNumber *vendorNumber in [iTermAIModelCredential selectableVendors]) {
        const iTermAIVendor vendor = (iTermAIVendor)vendorNumber.unsignedIntegerValue;
        [_credentialPopup addItemWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIModelEditor.VendorAPIKey", nil, [NSBundle mainBundle], @"%@ API key", @"API key popup option for a provider's stored key; %@ is the provider name"),
                                            iTermAIVendorProviderName(vendor)]];
        _credentialPopup.lastItem.tag = (NSInteger)vendor;
    }
    [_credentialPopup.menu addItem:[NSMenuItem separatorItem]];
    [_credentialPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelOwnAPIKey", nil, [NSBundle mainBundle], @"This model’s own key", @"API key popup option for a key entered for one manual AI model")];
    _credentialPopup.lastItem.tag = kAICredentialTagModelKey;
    [_credentialPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.NoAPIKey", nil, [NSBundle mainBundle], @"None", @"API key popup option meaning no API key is sent")];
    _credentialPopup.lastItem.tag = kAICredentialTagNone;
    // A configuration saved by an older build has no stored choice; show the
    // key it actually sends so that saving it keeps sending that key.
    id storedCredential = [iTermLLMMetadata effectiveCredentialStoredValueForConfiguration:_base];
    switch ([iTermAIModelCredential kindForStoredValue:storedCredential]) {
        case iTermAICredentialKindAutomatic:
            [_credentialPopup selectItemWithTag:kAICredentialTagAutomatic];
            break;
        case iTermAICredentialKindVendorKey:
            [_credentialPopup selectItemWithTag:(NSInteger)[iTermAIModelCredential vendorForStoredValue:storedCredential]];
            break;
        case iTermAICredentialKindModelKey:
            [_credentialPopup selectItemWithTag:kAICredentialTagModelKey];
            break;
        case iTermAICredentialKindNone:
            [_credentialPopup selectItemWithTag:kAICredentialTagNone];
            break;
    }
    _credentialPopup.target = self;
    _credentialPopup.action = @selector(credentialPopupDidChange:);
    [content addSubview:_credentialPopup];

    _modelAPIKeyField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(fieldX + credentialPopupWidth + 6,
                                                                            y,
                                                                            fieldWidth - credentialPopupWidth - 6,
                                                                            24)];
    _modelAPIKeyField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelAPIKeyPlaceholder", nil, [NSBundle mainBundle], @"Key for this model", @"Placeholder in the field for a manual AI model's own API key");
    // A duplicate has a new ID; keySourceID names the original whose key it copies.
    NSString *keySourceID = _base[kAIManualModelKeySourceIDKey] ?: _base[kAIManualModelIDKey];
    if ([keySourceID isKindOfClass:NSString.class] && keySourceID.length > 0) {
        _modelAPIKeyField.stringValue = [AITermControllerObjC modelAPIKeyForConfigurationID:keySourceID] ?: @"";
    }
    [content addSubview:_modelAPIKeyField];
    y -= 24;

    // Ollama can report its installed models and each model's capabilities from
    // /api/tags, so this entry can discover them instead of naming one model and
    // toggling capabilities by hand. When on, the Model field and capability
    // checkboxes are unused (the server is the source of truth).
    _dynamicModelsButton =
        [NSButton checkboxWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.DiscoverModelsAutomatically", nil, [NSBundle mainBundle], @"Discover installed models automatically (Ollama)", @"Checkbox that makes the model editor discover installed Ollama models instead of naming one by hand")
                             target:self
                             action:@selector(dynamicModelsToggled:)];
    _dynamicModelsButton.state = iTermManualAIModelBoolValue(_base, kAIManualModelDynamicModelsKey)
        ? NSControlStateValueOn : NSControlStateValueOff;
    _dynamicModelsButton.frame = NSMakeRect(fieldX, y, fieldWidth, 22);
    [content addSubview:_dynamicModelsButton];
    y -= 26;

    // The API key sent is the stored key for the vendor inferred from the API,
    // URL, and model name, which is not obvious to users (see issue 12975). Spell
    // it out here, updated live as those fields change.
    _apiKeyHintLabel = [iTermManualAIModelEditorController makeAPIKeyHintLabel];
    // A wrapping field draws from the top of its frame, so keeping the top
    // edge where the one-line version sat leaves short hints in place.
    _apiKeyHintLabel.frame = NSMakeRect(fieldX, y + 20 - hintHeight, fieldWidth, hintHeight);
    [content addSubview:_apiKeyHintLabel];
    y -= 22 + (hintHeight - 16);

    // The name and URL fields feed the vendor resolver, so track their edits.
    _nameField.delegate = self;
    _urlField.delegate = self;

    _contextField =
        addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.ContextTokensLabel", nil, [NSBundle mainBundle], @"Context tokens:", @"Label for the context window tokens field"),
                     [NSString stringWithFormat:@"%ld",
                      (long)iTermManualAIModelIntegerValue(_base, kAIManualModelContextWindowTokensKey, 8192)]);
    _responseField =
        addTextField(NSLocalizedStringWithDefaultValue(@"AIModelEditor.MaxResponseTokensLabel", nil, [NSBundle mainBundle], @"Max response tokens:", @"Label for the max response tokens field"),
                     [NSString stringWithFormat:@"%ld",
                      (long)iTermManualAIModelIntegerValue(_base, kAIManualModelMaxResponseTokensKey, 8192)]);

    addLabel(NSLocalizedStringWithDefaultValue(@"AIModelEditor.VectorStoreLabel", nil, [NSBundle mainBundle], @"Vector store:", @"Label for the vector store popup"));
    _vectorStorePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldWidth, 24)];
    [_vectorStorePopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.VectorStoreDisabled", nil, [NSBundle mainBundle], @"Disabled", @"Vector store popup option meaning no vector store")];
    _vectorStorePopup.lastItem.tag = 0;
    [_vectorStorePopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIProvider.OpenAI", nil, [NSBundle mainBundle], @"OpenAI", @"OpenAI provider name")];
    _vectorStorePopup.lastItem.tag = 1;
    [_vectorStorePopup selectItemWithTag:iTermManualAIModelIntegerValue(_base, kAIManualModelVectorStoreKey, 0)];
    [content addSubview:_vectorStorePopup];
    y -= rowHeight + 8;

    NSArray<NSDictionary *> *features = @[
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureFunctionCalling", nil, [NSBundle mainBundle], @"Function calling", @"Checkbox label for the function-calling model feature"), @"key": kAIManualModelFunctionCallingKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureStreamingResponses", nil, [NSBundle mainBundle], @"Streaming responses", @"Checkbox label for the streaming-responses model feature"), @"key": kAIManualModelStreamingKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureVision", nil, [NSBundle mainBundle], @"Vision (image input)", @"Checkbox label for the vision (image input) model feature"), @"key": kAIManualModelVisionKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureHostedWebSearch", nil, [NSBundle mainBundle], @"Hosted web search", @"Checkbox label for the hosted web search model feature"), @"key": kAIManualModelHostedWebSearchKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureHostedFileSearch", nil, [NSBundle mainBundle], @"Hosted file search", @"Checkbox label for the hosted file search model feature"), @"key": kAIManualModelHostedFileSearchKey },
        @{ @"title": NSLocalizedStringWithDefaultValue(@"AIModelEditor.FeatureHostedCodeInterpreter", nil, [NSBundle mainBundle], @"Hosted code interpreter", @"Checkbox label for the hosted code interpreter model feature"), @"key": kAIManualModelHostedCodeInterpreterKey }
    ];
    for (NSDictionary *feature in features) {
        NSString *key = feature[@"key"];
        NSButton *button = [NSButton checkboxWithTitle:feature[@"title"] target:nil action:nil];
        button.frame = NSMakeRect(fieldX, y, fieldWidth, 22);
        button.state = iTermManualAIModelBoolValue(_base, key) ? NSControlStateValueOn : NSControlStateValueOff;
        [content addSubview:button];
        _featureButtons[key] = button;
        y -= 26;
    }

    // Configurable thinking and temperature-support are per-model quirks that
    // the request builder reads but the manual config could not previously
    // express. Both use the same rule: a stored value wins; when absent, inherit
    // from a built-in with the same name so cloning a preset (or an older config
    // predating the field) matches the built-in. A blank default that a Save
    // then persisted would silently disable thinking or send a rejected
    // temperature.
    NSString *baseName = [_base[kAIManualModelNameKey] isKindOfClass:NSString.class]
        ? _base[kAIManualModelNameKey] : @"";
    _configurableThinkingButton =
        [self addQuirkCheckboxWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConfigurableThinking", nil, [NSBundle mainBundle], @"Configurable thinking", @"Checkbox label for whether a model supports configurable thinking")
                                    key:kAIManualModelConfigurableThinkingKey
                           catalogValue:[[AIMetadata instance] modelSupportsConfigurableThinking:baseName]
                                tooltip:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConfigurableThinkingTooltip", nil, [NSBundle mainBundle], @"Enable for reasoning models with a thinking mode, such as GPT-5, "
                                        @"o-series, or DeepSeek models, so the chat’s Think toggle appears.", @"Tooltip for the configurable thinking checkbox")
                                    toY:&y
                                 fieldX:fieldX
                                  width:fieldWidth
                                content:content];
    _supportsTemperatureButton =
        [self addQuirkCheckboxWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.SupportsTemperature", nil, [NSBundle mainBundle], @"Supports temperature", @"Checkbox label for whether a model supports a temperature parameter")
                                    key:kAIManualModelSupportsTemperatureKey
                           catalogValue:[[AIMetadata instance] modelSupportsTemperature:baseName]
                                tooltip:NSLocalizedStringWithDefaultValue(@"AIModelEditor.SupportsTemperatureTooltip", nil, [NSBundle mainBundle], @"Uncheck for models that reject a temperature parameter, such as "
                                        @"Anthropic Opus 4.7 and later.", @"Tooltip for the supports temperature checkbox")
                                    toY:&y
                                 fieldX:fieldX
                                  width:fieldWidth
                                content:content];

    // Per-model custom HTTP headers, merged into every request to this model's
    // endpoint. Lets an authenticated self-hosted endpoint carry the auth header
    // it needs (issue 12975). Editable Header/Value table with add/remove.
    _headers = [NSMutableArray array];
    id savedHeaders = _base[kAIManualModelCustomHeadersKey];
    if ([savedHeaders isKindOfClass:NSArray.class]) {
        for (id entry in (NSArray *)savedHeaders) {
            if ([entry isKindOfClass:NSDictionary.class]) {
                [_headers addObject:[entry mutableCopy]];
            }
        }
    }

    y -= 6;
    NSTextField *headersLabel = [NSTextField labelWithString:NSLocalizedStringWithDefaultValue(@"AIModelEditor.CustomHeadersLabel", nil, [NSBundle mainBundle], @"Custom headers:", @"Label for the custom HTTP headers table")];
    headersLabel.alignment = NSTextAlignmentRight;
    headersLabel.frame = NSMakeRect(margin, y - 17, labelWidth, 20);
    [content addSubview:headersLabel];
    [columnLabels addObject:headersLabel];

    const CGFloat headersTableHeight = 120;
    NSScrollView *headersScroll =
        [[NSScrollView alloc] initWithFrame:NSMakeRect(fieldX, y - headersTableHeight, fieldWidth, headersTableHeight)];
    headersScroll.hasVerticalScroller = YES;
    headersScroll.borderType = NSBezelBorder;
    _headersTable = [[NSTableView alloc] initWithFrame:headersScroll.bounds];
    _headersTable.usesAlternatingRowBackgroundColors = YES;
    _headersTable.allowsMultipleSelection = NO;
    _headersTable.rowHeight = 22;
    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    nameColumn.title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.HeaderColumn", nil, [NSBundle mainBundle], @"Header", @"Column title for the custom header name");
    nameColumn.width = 170;
    nameColumn.editable = YES;
    NSTableColumn *valueColumn = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    valueColumn.title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ValueColumn", nil, [NSBundle mainBundle], @"Value", @"Column title for the custom header value");
    valueColumn.width = fieldWidth - nameColumn.width - 24;
    valueColumn.editable = YES;
    [_headersTable addTableColumn:nameColumn];
    [_headersTable addTableColumn:valueColumn];
    _headersTable.dataSource = self;
    _headersTable.delegate = self;
    headersScroll.documentView = _headersTable;
    [content addSubview:headersScroll];
    y -= headersTableHeight + 4;

    NSSegmentedControl *headersAddRemove =
        // Localization unneeded
        [NSSegmentedControl segmentedControlWithLabels:@[ @"+", @"−" ]
                                          trackingMode:NSSegmentSwitchTrackingMomentary
                                                target:self
                                                action:@selector(headersAddRemoveClicked:)];
    headersAddRemove.frame = NSMakeRect(fieldX, y - 22, 72, 22);
    [content addSubview:headersAddRemove];
    y -= 22 + 10;

    NSButton *save = [NSButton buttonWithTitle:(_isEditing ? NSLocalizedStringWithDefaultValue(@"General.Save", nil, [NSBundle mainBundle], @"Save", @"Save: used on buttons and menu items") : iTermLocalizedAdd())
                                        target:self
                                        action:@selector(saveClicked:)];
    save.bezelStyle = NSBezelStyleRounded;
    save.keyEquivalent = @"\r";
    save.frame = NSMakeRect(width - margin - 100, 16, 100, 30);
    [content addSubview:save];

    NSButton *cancel = [NSButton buttonWithTitle:iTermLocalizedCancel()
                                          target:self
                                          action:@selector(cancelClicked:)];
    cancel.bezelStyle = NSBezelStyleRounded;
    cancel.keyEquivalent = @"\033";
    cancel.frame = NSMakeRect(width - margin - 100 - 8 - 100, 16, 100, 30);
    [content addSubview:cancel];

    // Sends a live probe with the current form values so the user can confirm the
    // endpoint and API key work before saving. Sits on the far left of the button
    // row, away from Save/Cancel.
    _testButton = [NSButton buttonWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.TestConnection", nil, [NSBundle mainBundle], @"Test Connection", @"Title of the button that tests the AI endpoint connection")
                                     target:self
                                     action:@selector(testClicked:)];
    _testButton.bezelStyle = NSBezelStyleRounded;
    _testButton.frame = NSMakeRect(margin, 16, 150, 30);
    [content addSubview:_testButton];

    // Spinner just to the right of the Test button so a slow endpoint (a cold
    // local Ollama can take tens of seconds) visibly reads as in-progress rather
    // than hung. Hidden while stopped. Let it take its natural size, then center
    // it vertically against the button so it doesn't look squashed.
    _testSpinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    _testSpinner.style = NSProgressIndicatorStyleSpinning;
    _testSpinner.controlSize = NSControlSizeSmall;
    _testSpinner.displayedWhenStopped = NO;
    [_testSpinner sizeToFit];
    const CGFloat testButtonMidY = 16 + 30.0 / 2.0;
    NSRect spinnerFrame = _testSpinner.frame;
    spinnerFrame.origin.x = margin + 150 + 8;
    spinnerFrame.origin.y = testButtonMidY - spinnerFrame.size.height / 2.0;
    _testSpinner.frame = spinnerFrame;
    [content addSubview:_testSpinner];

    _window.initialFirstResponder = _nameField;
    _window.defaultButtonCell = save.cell;

    _columnLabels = columnLabels;
    NSMutableArray<NSButton *> *checkboxes = [_featureButtons.allValues mutableCopy];
    for (NSButton *checkbox in @[ _dynamicModelsButton ?: [NSNull null],
                                  _configurableThinkingButton ?: [NSNull null],
                                  _supportsTemperatureButton ?: [NSNull null] ]) {
        if ([checkbox isKindOfClass:NSButton.class]) {
            [checkboxes addObject:checkbox];
        }
    }
    _columnCheckboxes = checkboxes;
    _rightAnchoredButtons = @[ save, cancel, _fetchModelsButton ];
    _fieldX = fieldX;
    [self layoutForTranslations];

    [self updateEditorAPIKeyHint];
    [self updateDynamicModelsEditorState];
}

// Resolves the vendor from the current form values exactly as at request time so
// the hint agrees with the key that will actually be sent.
- (void)updateEditorAPIKeyHint {
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedTag;
    NSString *modelName = _nameField.stringValue ?: @"";
    // Trim like testClicked and saveClicked do. A leading space makes
    // NSURL(string:) return nil, which would read as a public host here while
    // the probe and the saved model correctly see a self-hosted one.
    NSString *url =
        [(_urlField.stringValue ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const iTermAIVendor inferredVendor = [iTermLLMMetadata vendorForManualModelWithAPI:api
                                                                                   url:url
                                                                             modelName:modelName];
    // A local/private endpoint never receives the inferred vendor key, whatever
    // the vendor classification says, so automatic must not promise one (issue
    // 13021).
    const BOOL withheld = [AITermControllerObjC modelWithholdsAPIKeyForLocalEndpointURL:url api:api];
    // Nor does a host that isn't the inferred vendor's own, like a gateway.
    const BOOL withheldFromHost =
        [AITermControllerObjC automaticWithholdsAPIKeyFromUnrecognizedHostURL:url api:api keyVendor:inferredVendor];
    [self updateAutomaticCredentialTitleWithVendor:inferredVendor withheld:withheld withheldFromHost:withheldFromHost];
    const iTermAICredentialKind kind = [self selectedCredentialKind];
    const iTermAIVendor vendor = (kind == iTermAICredentialKindVendorKey)
        ? (iTermAIVendor)_credentialPopup.selectedTag
        : inferredVendor;
    _modelAPIKeyField.hidden = (kind != iTermAICredentialKindModelKey);
    [self sizeCredentialPopupToFit];
    _apiKeyHintLabel.stringValue = iTermAIKeyHint(kind, vendor, withheld, withheldFromHost, NO, YES);
    // The field is sized for the longest hint, but keep the whole sentence
    // reachable on hover anyway.
    _apiKeyHintLabel.toolTip = _apiKeyHintLabel.stringValue;
}

// The selected API key choice can be longer than the popup's usual width
// (“Automatic (none for a local endpoint)”, and more so translated), so widen
// the popup to show it, up to the end of its row. The key field beside it,
// hidden unless “This model’s own key” is chosen, follows the popup.
- (void)sizeCredentialPopupToFit {
    const CGFloat rowEnd = NSMaxX(_modelAPIKeyField.frame);
    NSPopUpButton *measure = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    measure.font = _credentialPopup.font;
    [measure addItemWithTitle:_credentialPopup.titleOfSelectedItem ?: @""];
    NSRect frame = _credentialPopup.frame;
    frame.size.width = MIN(rowEnd - NSMinX(frame),
                           MAX(kAICredentialPopupMinimumWidth, ceil(measure.cell.cellSize.width)));
    _credentialPopup.frame = frame;
    NSRect keyFrame = _modelAPIKeyField.frame;
    keyFrame.origin.x = NSMaxX(frame) + 6;
    keyFrame.size.width = MAX(0, rowEnd - keyFrame.origin.x);
    _modelAPIKeyField.frame = keyFrame;
}

// Automatic shows what it currently resolves to, so a wrong guess is visible
// before the first request.
- (void)updateAutomaticCredentialTitleWithVendor:(iTermAIVendor)vendor
                                        withheld:(BOOL)withheld
                                withheldFromHost:(BOOL)withheldFromHost {
    NSString *title;
    if (withheld) {
        title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticNoKeyLocal", nil, [NSBundle mainBundle], @"Automatic (none for a local endpoint)", @"API key popup option that infers the key; shown when the endpoint is local, so no key is sent");
    } else if (withheldFromHost) {
        title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticNoKeyUnrecognizedHost", nil, [NSBundle mainBundle], @"Automatic (none for this endpoint)", @"API key popup option that infers the key; shown when the endpoint is not the model’s provider’s own server (for example a third-party gateway), so no key is sent");
    } else if (!iTermAIVendorHasEnterableKey(vendor)) {
        title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticNoKey", nil, [NSBundle mainBundle], @"Automatic (none)", @"API key popup option that infers the key; shown when the inferred provider uses no key");
    } else {
        title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutomaticVendorKey", nil, [NSBundle mainBundle], @"Automatic (%@ API key)", @"API key popup option that infers which provider's key to send; %@ is the provider it currently resolves to"),
                 iTermAIVendorProviderName(vendor)];
    }
    [_credentialPopup.menu itemWithTag:kAICredentialTagAutomatic].title = title;
    // A popup keeps showing the old title of its selected item until told.
    [_credentialPopup synchronizeTitleAndSelectedItem];
}

- (iTermAICredentialKind)selectedCredentialKind {
    // Disabled while auto-discovery is on, where the key is always inferred.
    if (!_credentialPopup.enabled) {
        return iTermAICredentialKindAutomatic;
    }
    switch (_credentialPopup.selectedTag) {
        case kAICredentialTagAutomatic:
            return iTermAICredentialKindAutomatic;
        case kAICredentialTagModelKey:
            return iTermAICredentialKindModelKey;
        case kAICredentialTagNone:
            return iTermAICredentialKindNone;
        default:
            return iTermAICredentialKindVendorKey;
    }
}

// The value persisted under kAIManualModelCredentialKey.
- (NSString *)selectedCredentialStoredValue {
    const iTermAICredentialKind kind = [self selectedCredentialKind];
    const iTermAIVendor vendor = (kind == iTermAICredentialKindVendorKey)
        ? (iTermAIVendor)_credentialPopup.selectedTag
        : iTermAIVendorOpenAI;
    return [iTermAIModelCredential storedValueForKind:kind vendor:vendor];
}

- (NSString *)trimmedModelAPIKey {
    return [(_modelAPIKeyField.stringValue ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)credentialPopupDidChange:(id)sender {
    [self updateEditorAPIKeyHint];
    if ([self selectedCredentialKind] == iTermAICredentialKindModelKey) {
        [_window makeFirstResponder:_modelAPIKeyField];
    }
}

- (void)apiKeyHintInputDidChange:(id)sender {
    [self updateEditorAPIKeyHint];
    [self updateAPIDependentControls];
}

// Everything besides the key hint that depends on the selected API.
- (void)updateAPIDependentControls {
    [self updateFetchModelsButton];
    [self updateURLPlaceholder];
}

// LLMProvider.endpoint(forBaseURL:...) appends the API's endpoint to a base URL
// at request time, so the placeholder shows the base form that works for the
// selected API. Ollama's native API is completed only from a bare server URL
// (its /v1 is the OpenAI-compatible shim), and Gemini's URL is never completed.
- (void)updateURLPlaceholder {
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    switch (api) {
        case iTermAIAPILlama:
            _urlField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLPlaceholder.Ollama", nil, [NSBundle mainBundle], @"Endpoint or server URL, like http://localhost:11434", @"Placeholder in the AI model editor’s URL field when the Ollama API is selected. The URL is an example and should not be translated.");
            break;
        case iTermAIAPIGemini:
        case iTermAIAPIAppleIntelligence:
            _urlField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLPlaceholder.EndpointOnly", nil, [NSBundle mainBundle], @"Endpoint URL", @"Placeholder in the AI model editor’s URL field for an API whose full endpoint URL must be entered");
            break;
        default:
            _urlField.placeholderString = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLPlaceholder", nil, [NSBundle mainBundle], @"Endpoint or base URL, like http://localhost:8000/v1", @"Placeholder in the AI model editor’s URL field. The URL is an example and should not be translated.");
            break;
    }
}

// The one place the Fetch Models button's title and enabled state are set, so a
// change to the API or discovery mode can't clobber an in-flight fetch. It needs
// a lister for the selected API: Ollama's native one or the OpenAI-style
// GET /models. Gemini has neither.
- (void)updateFetchModelsButton {
    if (_fetchingModels) {
        _fetchModelsButton.enabled = NO;
        _fetchModelsButton.title = iTermManualAIModelEditorFetchingTitle();
        return;
    }
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    _fetchModelsButton.enabled = (api == iTermAIAPILlama || [iTermAIModelListDiscovery supportsAPI:api]);
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    _fetchModelsButton.title = dynamic ? iTermManualAIModelEditorRefreshModelsTitle() : iTermManualAIModelEditorFetchModelsTitle();
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self updateEditorAPIKeyHint];
    // The discovered-models popup is scoped to the URL, so refresh its contents
    // when the URL changes while auto-discovery is on.
    if (notification.object == _urlField && !_modelPopup.hidden) {
        [self reloadDynamicModelPopup];
    }
}

// Rebuild the auto-discovery model popup from the cache for the current URL, with
// an "All installed models" choice first (the whole-server behavior) followed by
// each discovered tag. Restores the previously-chosen selection.
- (void)reloadDynamicModelPopup {
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // When the endpoint URL changes, the previously-chosen model was for the OLD
    // server; don't carry it into the new server's popup (Save would persist a tag
    // the new server doesn't have, expanding to zero models). Reset to "All
    // installed models". On the first rebuild (nil), keep the saved selection.
    const BOOL urlChanged = _lastDynamicPopupURL != nil && ![_lastDynamicPopupURL isEqualToString:url];
    _lastDynamicPopupURL = url;
    NSString *previous = urlChanged ? @"" : (_modelPopup.selectedItem.representedObject ?: (_base[kAIManualModelDynamicSelectedModelKey] ?: @""));
    [_modelPopup removeAllItems];

    [_modelPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.AllInstalledModels", nil, [NSBundle mainBundle], @"All installed models", @"Model popup choice meaning use every model discovered on the Ollama server")];
    _modelPopup.lastItem.representedObject = @"";

    NSMutableArray<NSString *> *names =
        [(url.length ? [iTermOllamaModelCache.shared cachedModelNamesForEndpoint:url
                                                                          headers:[self nonEmptyHeaders]] : @[]) mutableCopy];
    // Keep a previously-chosen model selectable even when discovery hasn't run yet
    // (editing a saved entry with a cold cache), so opening + saving doesn't
    // silently reset the choice to "All".
    if ([previous isKindOfClass:NSString.class] && previous.length > 0 && ![names containsObject:previous]) {
        [names insertObject:previous atIndex:0];
    }
    if (names.count > 0) {
        [_modelPopup.menu addItem:[NSMenuItem separatorItem]];
        for (NSString *name in names) {
            [_modelPopup addItemWithTitle:name];
            _modelPopup.lastItem.representedObject = name;
        }
    } else {
        [_modelPopup.menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *hint = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"AIModelEditor.NoModelsDiscovered", nil, [NSBundle mainBundle], @"No models discovered (click Refresh Models)", @"Disabled model popup item shown when no Ollama models have been discovered yet")
                                                      action:NULL
                                               keyEquivalent:@""];
        hint.enabled = NO;
        [_modelPopup.menu addItem:hint];
    }

    const NSInteger previousIndex =
        ([previous isKindOfClass:NSString.class] && previous.length > 0)
            ? [_modelPopup indexOfItemWithRepresentedObject:previous]
            : -1;
    [_modelPopup selectItemAtIndex:(previousIndex >= 0 ? previousIndex : 0)];  // else All installed models
}

- (void)dynamicModelPopupChanged:(id)sender {
    [self updateEditorAPIKeyHint];
}

#pragma mark - Custom headers table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    if (tableView != _headersTable) {
        return 0;
    }
    return (NSInteger)_headers.count;
}

// View-based cell: a borderless editable NSTextField inside an NSTableCellView.
// NSTextField vertically centers single-line text and uses the correct control
// text color, unlike a bare NSTextFieldCell (which top-aligns). Edits commit
// through -controlTextDidEndEditing:.
- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    if (tableView != _headersTable || row < 0 || row >= (NSInteger)_headers.count) {
        return nil;
    }
    NSString *identifier = tableColumn.identifier;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        const CGFloat cellHeight = _headersTable.rowHeight;
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, cellHeight)];
        cell.identifier = identifier;
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
        field.bordered = NO;
        field.drawsBackground = NO;
        field.editable = YES;
        field.selectable = YES;
        field.usesSingleLineMode = YES;
        field.lineBreakMode = NSLineBreakByTruncatingTail;
        field.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
        [field sizeToFit];  // natural single-line height for the font
        // NSTextFieldCell top-aligns single-line text, so a field that fills a
        // taller row draws its text near the top (the off-center look). Give the
        // field its natural height and center it in the row with flexible
        // top/bottom margins, so the text stays centered for both display and
        // editing (the field editor inherits this frame).
        const CGFloat fieldHeight = NSHeight(field.frame) > 0 ? NSHeight(field.frame) : 17;
        field.frame = NSMakeRect(0,
                                 floor((cellHeight - fieldHeight) / 2.0),
                                 tableColumn.width,
                                 fieldHeight);
        field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
        field.delegate = self;
        cell.textField = field;
        [cell addSubview:field];
    }
    cell.textField.stringValue = _headers[(NSUInteger)row][identifier] ?: @"";
    return cell;
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *field = notification.object;
    if (![field isKindOfClass:NSTextField.class]) {
        return;
    }
    const NSInteger row = [_headersTable rowForView:field];
    const NSInteger column = [_headersTable columnForView:field];
    if (row < 0 || column < 0 || row >= (NSInteger)_headers.count ||
        column >= (NSInteger)_headersTable.tableColumns.count) {
        return;  // not one of our header cells (e.g. the model/URL fields)
    }
    NSString *identifier = _headersTable.tableColumns[(NSUInteger)column].identifier;
    NSString *value = field.stringValue ?: @"";
    if ([identifier isEqualToString:@"name"]) {
        value = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    // Commit the raw value into the model. Validation happens once in
    // -saveClicked:, not here: presenting an alert from this delegate (which
    // fires while first responder resigns as the Save button is clicked) would
    // race the sheet teardown, orphaning the alert and dropping the edit.
    _headers[(NSUInteger)row][identifier] = value;
}

- (void)headersAddRemoveClicked:(NSSegmentedControl *)sender {
    // Commit any in-progress cell edit before mutating _headers, so the pending
    // value lands in the right row (rowForView: would otherwise resolve against
    // the already-mutated table) and is not dropped.
    [_window makeFirstResponder:nil];
    if (sender.selectedSegment == 0) {
        [_headers addObject:[@{ @"name": @"", @"value": @"" } mutableCopy]];
        [_headersTable reloadData];
        const NSInteger row = (NSInteger)_headers.count - 1;
        [_headersTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
                   byExtendingSelection:NO];
        [_headersTable editColumn:0 row:row withEvent:nil select:YES];
        return;
    }
    const NSInteger row = _headersTable.selectedRow;
    if (row >= 0 && row < (NSInteger)_headers.count) {
        [_headers removeObjectAtIndex:(NSUInteger)row];
        [_headersTable reloadData];
    }
}

// The persisted list, dropping rows the user added but never named.
- (NSArray<NSDictionary *> *)nonEmptyHeaders {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    for (NSDictionary *entry in _headers) {
        // Persist exactly what -saveClicked: validated: the trimmed name and a
        // string value. Otherwise a name like "Foo " validates (trimmed) but is
        // stored untrimmed and later dropped by AICustomHeaders.merged.
        NSString *name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"";
        name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length == 0) {
            continue;
        }
        NSString *value = [entry[@"value"] isKindOfClass:NSString.class] ? entry[@"value"] : @"";
        [result addObject:@{ @"name": name, @"value": value }];
    }
    return result;
}

- (void)beginSheetModalForWindow:(NSWindow *)parent
                     nameIsTaken:(BOOL (^)(NSString *name))nameIsTaken
                      completion:(void (^)(NSDictionary *result))completion {
    _nameIsTaken = [nameIsTaken copy];
    void (^copiedCompletion)(NSDictionary *) = [completion copy];
    __weak __typeof(self) weakSelf = self;
    [parent beginSheet:_window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        NSDictionary *result = nil;
        if (strongSelf && returnCode == NSModalResponseOK) {
            result = strongSelf->_result;
        }
        if (copiedCompletion) {
            copiedCompletion(result);
        }
    }];
}

- (void)presetSelected:(NSPopUpButton *)sender {
    const NSInteger index = sender.selectedItem.tag;
    if (index >= kAIProviderPresetTagBase) {
        [self providerPresetSelected:index - kAIProviderPresetTagBase];
        return;
    }
    if (index < 0 || index >= (NSInteger)_presets.count) {
        return;
    }
    iTermAIModel *preset = _presets[(NSUInteger)index];
    // Fill every field, including the model name, from the preset so choosing a
    // preset actually configures the model the user picked. The provider needs
    // the real model name in the request; a user who is proxying can rename it
    // afterward if they want a name distinct from the built-in catalog entry.
    _nameField.stringValue = preset.name ?: @"";
    _urlField.stringValue = preset.url ?: @"";
    [_apiPopup selectItemWithTag:(NSInteger)preset.api];
    _contextField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.contextWindowTokens];
    _responseField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.maxResponseTokens];
    [_vectorStorePopup selectItemWithTag:(NSInteger)preset.vectorStoreConfig];
    _featureButtons[kAIManualModelFunctionCallingKey].state =
        preset.functionCallingFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelStreamingKey].state =
        preset.streamingFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelVisionKey].state =
        preset.visionFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedWebSearchKey].state =
        preset.hostedWebSearchFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedFileSearchKey].state =
        preset.hostedFileSearchFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedCodeInterpreterKey].state =
        preset.hostedCodeInterpreterFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _configurableThinkingButton.state =
        preset.configurableThinkingFeatureEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _supportsTemperatureButton.state =
        preset.supportsTemperature ? NSControlStateValueOn : NSControlStateValueOff;
    // A catalog model names a specific model, so it is never auto-discovering.
    _dynamicModelsButton.state = NSControlStateValueOff;
    // A catalog preset lives on its vendor's own host, where Automatic sends
    // that vendor's key.
    [self resetAuthorizationForPresetWithCredentialTag:kAICredentialTagAutomatic];
    [self updateEditorAPIKeyHint];
    [self updateDynamicModelsEditorState];
}

// A preset points the model at a new endpoint, so the custom headers and API key
// choice made for the old one must not follow it there: a local gateway's bearer
// token or another vendor's key would otherwise be sent to the preset's host.
// Reset them to no headers and the given key choice.
- (void)resetAuthorizationForPresetWithCredentialTag:(NSInteger)credentialTag {
    // End any in-progress header cell edit first, so it can't commit into a row
    // that no longer exists once the headers are cleared.
    [_window makeFirstResponder:nil];
    [_headers removeAllObjects];
    [_headersTable reloadData];
    [_credentialPopup selectItemWithTag:credentialTag];
    // Don't let the old endpoint's own key reappear if the user picks it again.
    _modelAPIKeyField.stringValue = @"";
}

// A provider preset configures an OpenAI-compatible gateway: it fills in the
// endpoint, API, token limits, and capability checkboxes, but deliberately
// clears the model name (offering the host's example as placeholder text) so the
// user picks the specific model the gateway should serve.
- (void)providerPresetSelected:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_providerPresets.count) {
        return;
    }
    iTermAIProviderPreset *preset = _providerPresets[(NSUInteger)index];
    _nameField.stringValue = @"";
    _nameField.placeholderString = preset.placeholderModelName ?: @"";
    _urlField.stringValue = preset.url ?: @"";
    [_apiPopup selectItemWithTag:(NSInteger)preset.api];
    _contextField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.contextWindowTokens];
    _responseField.stringValue = [NSString stringWithFormat:@"%ld", (long)preset.maxResponseTokens];
    [_vectorStorePopup selectItemWithTag:0];
    _featureButtons[kAIManualModelFunctionCallingKey].state =
        preset.functionCalling ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelStreamingKey].state =
        preset.streaming ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelVisionKey].state =
        preset.vision ? NSControlStateValueOn : NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedWebSearchKey].state = NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedFileSearchKey].state = NSControlStateValueOff;
    _featureButtons[kAIManualModelHostedCodeInterpreterKey].state = NSControlStateValueOff;
    _configurableThinkingButton.state =
        preset.configurableThinking ? NSControlStateValueOn : NSControlStateValueOff;
    _dynamicModelsButton.state =
        preset.dynamicModels ? NSControlStateValueOn : NSControlStateValueOff;
    _supportsTemperatureButton.state = NSControlStateValueOn;
    // A provider preset is a third-party gateway or a local server, which no
    // vendor's stored key belongs to. Select None so the user explicitly picks
    // the key it takes. (Auto-discovery, which disables the popup, still
    // authorizes the automatic way.)
    [self resetAuthorizationForPresetWithCredentialTag:kAICredentialTagNone];
    [self updateEditorAPIKeyHint];
    [self updateDynamicModelsEditorState];
    // The model name is required to save; nudge the user straight to it (unless
    // auto-discovery is on, in which case the field is disabled).
    [_window makeFirstResponder:(preset.dynamicModels ? _urlField : _nameField)];
}

- (void)dynamicModelsToggled:(id)sender {
    // Stash/restore the user-typed Model name around the USER's toggle only. This
    // deliberately lives here, not in updateDynamicModelsEditorState, which also runs
    // at load and after a preset rewrites the field programmatically: stashing there
    // would capture the internal auto-label (at load) or a stale prior value and then
    // clobber a preset's real model name when it flips discovery back off.
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    if (dynamic) {
        // Stash BEFORE updateDynamicModelsEditorState pins the API popup to Ollama.
        _stashedModelName = _nameField.stringValue ?: @"";
        _stashedAPITag = @(_apiPopup.selectedItem.tag);
    } else {
        if (_stashedModelName) {
            _nameField.stringValue = _stashedModelName;
            _stashedModelName = nil;
        }
        if (_stashedAPITag) {
            [_apiPopup selectItemWithTag:_stashedAPITag.integerValue];
            _stashedAPITag = nil;
        }
    }
    [self updateDynamicModelsEditorState];
}

// When auto-discovery is on, the Model field and the capability/limit controls
// are unused (the server provides names, capabilities, and context windows), so
// disable them to make that clear, and relabel Fetch as Refresh.
- (void)updateDynamicModelsEditorState {
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    // In auto-discovery mode the Model text field is replaced by a popup of the
    // discovered models, so hide the field (and clear it so a stale value can't
    // leak as a bogus name) and show the popup instead.
    _nameField.hidden = dynamic;
    _modelPopup.hidden = !dynamic;
    if (dynamic) {
        // Clear the hidden field so a stale value (or the internal auto-label a saved
        // entry loads with) can't leak as a bogus model tag. The user's typed name is
        // preserved/restored by dynamicModelsToggled:, not here.
        _nameField.stringValue = @"";
        [self reloadDynamicModelPopup];
    }
    _contextField.enabled = !dynamic;
    _responseField.enabled = !dynamic;
    _configurableThinkingButton.enabled = !dynamic;
    for (NSButton *button in _featureButtons.allValues) {
        button.enabled = !dynamic;
    }
    // Discovery is Ollama-native by construction (discovered models are always
    // api:.llama), so pin and disable the API popup: a still-live control would
    // imply a choice that has no effect, and could put a /v1 URL into an
    // inconsistent URL+API state (native builder POSTing to an OpenAI-compat path).
    if (dynamic) {
        [_apiPopup selectItemWithTag:iTermAIAPILlama];
    }
    _apiPopup.enabled = !dynamic;
    // Discovered models always authorize the automatic way (OllamaModelDiscovery
    // builds them without a credential), so don't offer a choice that would be
    // ignored. Custom headers still carry any auth the server needs.
    if (dynamic) {
        [_credentialPopup selectItemWithTag:kAICredentialTagAutomatic];
    }
    _credentialPopup.enabled = !dynamic;
    [self updateEditorAPIKeyHint];
    [self updateAPIDependentControls];
}

- (void)fetchModels:(id)sender {
    [_window makeFirstResponder:nil];
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (url.length == 0) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingURLTitle", nil, [NSBundle mainBundle], @"Missing URL", @"Alert title shown when the user fetches models without entering a server URL"),
                                         NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingURLBody", nil, [NSBundle mainBundle], @"Enter the server URL before fetching models.", @"Alert body shown when the user fetches models without entering a server URL"),
                                         _window);
        return;
    }
    if (_fetchingModels) {
        return;
    }
    NSButton *button = _fetchModelsButton;
    _fetchingModels = YES;
    [self updateFetchModelsButton];
    NSArray<NSDictionary<NSString *, NSString *> *> *headers = [self nonEmptyHeaders];
    __weak __typeof(self) weakSelf = self;

    // Auto-discovery mode: seed the cache the model pickers read from (forced, so a
    // slow background refresh already in flight can't swallow this user action) and
    // report the count. An empty-but-reachable server is a SUCCESS (0 models), not
    // an error, matching the cache's failure-vs-empty distinction.
    if (_dynamicModelsButton.state == NSControlStateValueOn) {
        [iTermOllamaModelCache.shared refreshEndpoint:url
                                              headers:headers
                                                force:YES
                                           completion:^(NSInteger count, BOOL failed) {
            __strong __typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf->_fetchingModels = NO;
            [strongSelf updateFetchModelsButton];
            // The cache is now seeded for this URL: repopulate the model popup so
            // the discovered tags are selectable without reopening the editor.
            [strongSelf reloadDynamicModelPopup];
            NSString *heading;
            NSString *body;
            if (failed) {
                heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.CouldNotReachServerTitle", nil, [NSBundle mainBundle], @"Could Not Reach Server", @"Alert title shown when refreshing the Ollama model list fails");
                body = NSLocalizedStringWithDefaultValue(@"AIModelEditor.CouldNotReachServerBody", nil, [NSBundle mainBundle], @"Could not reach the Ollama server to list its models. Check that it is running and the URL is correct.", @"Alert body shown when refreshing the Ollama model list fails");
            } else {
                heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelsRefreshedTitle", nil, [NSBundle mainBundle], @"Models Refreshed", @"Alert title shown after successfully refreshing the Ollama model list");
                body = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelsRefreshedBody", nil, [NSBundle mainBundle], @"Found %ld installed models. Choose one from the Model popup, or “All installed models” to expose every one.", @"Alert body after refreshing the Ollama model list; %ld is the number of models found"), (long)count];
            }
            iTermGeneralPreferencesShowSheet(heading, body, strongSelf->_window);
        }];
        return;
    }

    // Single-model mode: list the names and offer one to paste into the Model
    // field. Here an empty server IS a dead end (nothing to pick), so the names
    // path's "no models" error is appropriate.
    void (^completion)(NSArray<NSString *> *, NSString *) = ^(NSArray<NSString *> *names, NSString *errorMessage) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf->_fetchingModels = NO;
        [strongSelf updateFetchModelsButton];
        if (errorMessage) {
            iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.CouldNotFetchModelsTitle", nil, [NSBundle mainBundle], @"Could Not Fetch Models", @"Alert title shown when listing the server's models fails"),
                                             errorMessage,
                                             strongSelf->_window);
            return;
        }
        // Discovery mode turned on while the fetch ran: its popup replaces the
        // Model field, so a menu filling that hidden field would do nothing.
        if (strongSelf->_dynamicModelsButton.state == NSControlStateValueOn) {
            return;
        }
        [strongSelf presentModelMenu:names fromButton:button];
    };
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    if (api == iTermAIAPILlama) {
        [iTermOllamaModelDiscovery fetchModelNamesFromEndpoint:url
                                                       headers:headers
                                                       timeout:10
                                                    completion:completion];
        return;
    }
    NSString *name =
        [_nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *apiKey = [iTermAIModelListDiscovery apiKeyForURL:url
                                                           api:api
                                                     modelName:name
                                                    credential:[self selectedCredentialStoredValue]
                                                   modelAPIKey:[self trimmedModelAPIKey]];
    [iTermAIModelListDiscovery fetchModelNamesFromEndpoint:url
                                                       api:api
                                                    apiKey:apiKey
                                                   headers:headers
                                                   timeout:10
                                                completion:completion];
}

- (void)presentModelMenu:(NSArray<NSString *> *)names fromButton:(NSButton *)button {
    NSMenu *menu = [[NSMenu alloc] init];
    for (NSString *name in names) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name
                                                      action:@selector(modelMenuItemSelected:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = name;
        [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(button.bounds))
                            inView:button];
}

- (void)modelMenuItemSelected:(NSMenuItem *)item {
    NSString *name = item.representedObject;
    if ([name isKindOfClass:NSString.class]) {
        _nameField.stringValue = name;
        [self updateEditorAPIKeyHint];
    }
}

// The management-list label for a dynamic (auto-discovering) entry. It has no
// single model name, so derive a stable, URL-scoped label (distinct per server)
// rather than reusing whatever was left in the disabled Model field. Two dynamic
// entries for the same server therefore collide on the uniqueness check.
- (NSString *)ollamaAutoLabelForURL:(NSString *)url {
    // Reuse the discovery layer's server label, which normalizes a missing scheme
    // (so scheme-less "host:port" endpoints don't all collapse to one label) and
    // includes the scheme (so http/https to the same host are distinct). This is
    // what the per-server uniqueness check keys on.
    // Localization unneeded: this is a stored model-name identity that the
    // per-server uniqueness check keys on and that is persisted, so it must stay
    // stable across locales (see docs/localization.md, "stable identifiers").
    return [NSString stringWithFormat:@"Ollama (auto): %@",
            [iTermOllamaModelDiscovery serverLabelForEndpoint:url]];
}

- (void)testClicked:(id)sender {
    if (_connectionTest) {
        // The button reads “Stop Test” while a test runs.
        [_connectionTest cancel];
        return;
    }
    // Commit any in-progress header cell edit so the probe uses what's on screen.
    [_window makeFirstResponder:nil];
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // In auto-discovery mode the Model field is hidden and cleared, and the
    // model lives in the popup instead, so reading the field would always find
    // it empty and refuse to test a perfectly complete configuration. Resolve
    // it the same way saveClicked does.
    NSString *name;
    NSString *missing = nil;
    if (_dynamicModelsButton.state == NSControlStateValueOn) {
        id popupSelection = _modelPopup.selectedItem.representedObject;
        name = [popupSelection isKindOfClass:NSString.class] ? popupSelection : @"";
        if (name.length == 0) {
            // "All installed models" names no single model, but the probe has to
            // ask for one. Use a discovered model, which is what this entry
            // expands to at runtime.
            name = [iTermOllamaModelCache.shared cachedModelNamesForEndpoint:url
                                                                      headers:[self nonEmptyHeaders]].firstObject ?: @"";
            if (name.length == 0) {
                missing = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingDiscoveredModel", nil, [NSBundle mainBundle], @"Choose a model, or click Refresh Models first, so there is something to test with.", @"Body of alert shown when an auto-discovery entry has no model to test against");
            }
        }
    } else {
        name = [_nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length == 0) {
            missing = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingInfoText", nil, [NSBundle mainBundle], @"Enter a model name and URL before testing the connection.", @"Body of alert shown when required fields are empty before testing");
        }
    }
    if (url.length == 0) {
        missing = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingInfoText", nil, [NSBundle mainBundle], @"Enter a model name and URL before testing the connection.", @"Body of alert shown when required fields are empty before testing");
    }
    if (missing) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.MissingInfoTitle", nil, [NSBundle mainBundle], @"Missing Information", @"Title of alert shown when required fields are empty before testing"),
                                         missing,
                                         _window);
        return;
    }
    // The request leaves out headers that aren't valid, so a test that
    // succeeded without them would mislead. Refuse them as Save does.
    NSString *headerFailure = [AICustomHeaders validationFailureForHeaders:_headers];
    if (headerFailure) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.InvalidModelTitle", nil, [NSBundle mainBundle], @"Invalid Manual AI Model", @"Title of alert shown when a manual AI model fails validation"),
                                         headerFailure,
                                         _window);
        return;
    }
    const iTermAIAPI api = (iTermAIAPI)_apiPopup.selectedItem.tag;
    const BOOL functionCalling =
        _featureButtons[kAIManualModelFunctionCallingKey].state == NSControlStateValueOn;
    const BOOL supportsTemperature =
        _supportsTemperatureButton.state == NSControlStateValueOn;

    _testButtonIdleTitle = _testButton.title;
    // A test against an unresponsive server lasts as long as the AI timeout,
    // so let the user stop it rather than disabling the button.
    _testButton.title = NSLocalizedStringWithDefaultValue(@"AIModelEditor.StopTest", nil, [NSBundle mainBundle], @"Stop Test", @"Title of the test button while an AI connection test is running; clicking it stops the test");
    [_testSpinner startAnimation:nil];
    __weak __typeof(self) weakSelf = self;
    __block BOOL finished = NO;
    iTermAIConnectionTest *test =
    [iTermAIConnectionTester testModelName:name
                                       url:url
                                       api:api
                                credential:[self selectedCredentialStoredValue]
                               modelAPIKey:[self trimmedModelAPIKey]
                           functionCalling:functionCalling
                       supportsTemperature:supportsTemperature
                             customHeaders:[self nonEmptyHeaders]
                                  inWindow:_window
                                completion:^(iTermAIConnectionTestOutcome outcome, NSString *message) {
        finished = YES;
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf->_testSpinner stopAnimation:nil];
        strongSelf->_testButton.title = strongSelf->_testButtonIdleTitle;
        strongSelf->_connectionTest = nil;
        if (outcome == iTermAIConnectionTestOutcomeCancelled) {
            return;
        }
        NSString *heading;
        if (outcome == iTermAIConnectionTestOutcomeSuccess) {
            heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConnectionSucceeded", nil, [NSBundle mainBundle], @"Connection Succeeded", @"Title of alert when the AI connection test succeeds");
        } else {
            heading = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ConnectionFailed", nil, [NSBundle mainBundle], @"Connection Failed", @"Title of alert when the AI connection test fails");
        }
        iTermGeneralPreferencesShowSheet(heading, message ?: @"", strongSelf->_window);
    }];
    // The completion may already have run (for example, a URL that isn't valid).
    if (!finished) {
        _connectionTest = test;
    }
}

- (void)cancelClicked:(id)sender {
    [_connectionTest cancel];
    [_window.sheetParent endSheet:_window returnCode:NSModalResponseCancel];
}

- (void)saveClicked:(id)sender {
    // The Save button is momentary and refuses first responder, so a mouse click
    // does not end an in-progress header cell edit. Force it to commit into
    // _headers before we read them, or the last-typed header is lost.
    [_window makeFirstResponder:nil];
    NSString *name =
        [_nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *url =
        [_urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const BOOL dynamic = _dynamicModelsButton.state == NSControlStateValueOn;
    // The discovered model chosen in the popup ("" = every model). Read here so it
    // can also seed the management-list label.
    id popupSelection = _modelPopup.selectedItem.representedObject;
    NSString *selectedModel = (dynamic && [popupSelection isKindOfClass:NSString.class]) ? popupSelection : @"";
    // The management-list label: for a whole-server dynamic entry, a URL-scoped
    // label (one per server). For a single chosen model, "model (server)" so the
    // user can add several models from the same server as distinct entries. The
    // uniqueness check runs on this label.
    NSString *storedName;
    if (dynamic) {
        storedName = selectedModel.length
            ? [NSString stringWithFormat:@"%@ (%@)", selectedModel,
               [iTermOllamaModelDiscovery serverLabelForEndpoint:url]]
            : [self ollamaAutoLabelForURL:url];
    } else {
        storedName = name;
    }
    NSString *failure = nil;
    // In auto-discovery mode the model name, context window, and response limit
    // come from the server per model, so only the URL is required.
    if (url.length == 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.URLRequired", nil, [NSBundle mainBundle], @"URL is required.", @"Validation error when the URL is empty");
    } else if (!dynamic && name.length == 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelRequired", nil, [NSBundle mainBundle], @"Model is required.", @"Validation error when the model name is empty");
    } else if (!dynamic && _contextField.integerValue <= 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ContextTokensPositive", nil, [NSBundle mainBundle], @"Context tokens must be greater than zero.", @"Validation error when context tokens is not positive");
    } else if (!dynamic && _responseField.integerValue <= 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.MaxResponseTokensPositive", nil, [NSBundle mainBundle], @"Max response tokens must be greater than zero.", @"Validation error when max response tokens is not positive");
    } else if ([self selectedCredentialKind] == iTermAICredentialKindModelKey &&
               [self trimmedModelAPIKey].length == 0) {
        failure = NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelAPIKeyRequired", nil, [NSBundle mainBundle], @"Enter this model’s API key, or choose a different API key option.", @"Validation error when a manual AI model is set to use its own API key but none was entered");
    } else if (_nameIsTaken && _nameIsTaken(storedName)) {
        failure = dynamic ? (selectedModel.length
                                ? NSLocalizedStringWithDefaultValue(@"AIModelEditor.ModelEntryExists", nil, [NSBundle mainBundle], @"There is already an entry for this model on this server.", @"Validation error when an entry for this model already exists on a server")
                                : NSLocalizedStringWithDefaultValue(@"AIModelEditor.AutoDiscoverEntryExists", nil, [NSBundle mainBundle], @"There is already an auto-discover entry for this server.", @"Validation error when an auto-discover entry already exists for a server"))
                          : NSLocalizedStringWithDefaultValue(@"AIModelEditor.NamesUnique", nil, [NSBundle mainBundle], @"Manual model names must be unique.", @"Validation error when a manual model name is already taken");
    }
    // Validate custom headers here rather than in the per-cell delegate: the Save
    // button click ends the active cell edit, so a per-cell alert would race the
    // sheet teardown. Blank-name rows are dropped on save, so skip them.
    if (!failure) {
        failure = [AICustomHeaders validationFailureForHeaders:_headers];
    }
    if (failure) {
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AIModelEditor.InvalidModelTitle", nil, [NSBundle mainBundle], @"Invalid Manual AI Model", @"Title of alert shown when a manual AI model fails validation"),
                                         failure,
                                         _window);
        return;
    }

    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSString *configurationID = _base[kAIManualModelIDKey] ?: NSUUID.UUID.UUIDString;
    result[kAIManualModelIDKey] = configurationID;
    // Always stored, Automatic included: an absent value marks a configuration
    // saved before Automatic became host-bound (LLMMetadata.credential).
    result[kAIManualModelCredentialKey] = [self selectedCredentialStoredValue];
    // The model's own key lives in the keychain under its configuration ID, never
    // in user defaults. Don't leave a key behind when the model stops using it.
    if ([self selectedCredentialKind] == iTermAICredentialKindModelKey) {
        [AITermControllerObjC setModelAPIKey:[self trimmedModelAPIKey] forConfigurationID:configurationID];
    } else if ([iTermAIModelCredential kindForStoredValue:_base[kAIManualModelCredentialKey]] == iTermAICredentialKindModelKey) {
        [AITermControllerObjC setModelAPIKey:nil forConfigurationID:configurationID];
    }
    // The management-list row name: the URL-scoped label for a dynamic entry (the
    // picker shows the discovered tags, not this label), else the typed name.
    result[kAIManualModelNameKey] = storedName;
    result[kAIManualModelURLKey] = url;
    result[kAIManualModelAPIKey] = @(_apiPopup.selectedItem.tag);
    result[kAIManualModelContextWindowTokensKey] = @(_contextField.integerValue);
    result[kAIManualModelMaxResponseTokensKey] = @(_responseField.integerValue);
    result[kAIManualModelVectorStoreKey] = @(_vectorStorePopup.selectedItem.tag);
    result[kAIManualModelSupportsTemperatureKey] =
        @(_supportsTemperatureButton.state == NSControlStateValueOn);
    result[kAIManualModelConfigurableThinkingKey] =
        @(_configurableThinkingButton.state == NSControlStateValueOn);
    result[kAIManualModelDynamicModelsKey] = @(dynamic);
    // The chosen discovered model for a dynamic entry ("" = every model).
    if (dynamic) {
        result[kAIManualModelDynamicSelectedModelKey] = selectedModel;
    }
    for (NSString *key in _featureButtons) {
        result[key] = @(_featureButtons[key].state == NSControlStateValueOn);
    }
    result[kAIManualModelCustomHeadersKey] = [self nonEmptyHeaders];
    _result = result;
    [_connectionTest cancel];
    [_window.sheetParent endSheet:_window returnCode:NSModalResponseOK];
}

@end

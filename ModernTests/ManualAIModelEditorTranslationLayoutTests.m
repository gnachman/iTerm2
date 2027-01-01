//
//  ManualAIModelEditorTranslationLayoutTests.m
//  ModernTests
//
//  QA finding F-276: the manual AI model editor's 150-point label column, its
//  checkboxes and its Test Connection button clipped translations with no
//  ellipsis (de “Benutzerdefinierte Head”, pt-BR “Máximo de tokens de res”,
//  ru “Пользовательские заго” and “Проверить соедине…”). These give the real
//  editor every shipped translation of those titles and check that the form
//  makes room for them without controls overlapping.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>

@protocol ManualAIModelEditorTranslationLayoutForTesting <NSObject>
- (instancetype)initWithConfiguration:(NSDictionary *)configuration isEditing:(BOOL)isEditing;
- (void)layoutForTranslations;
@property(nonatomic, readonly) NSWindow *window;
@end

@interface ManualAIModelEditorTranslationLayoutTests : XCTestCase
@end

@implementation ManualAIModelEditorTranslationLayoutTests

// English title -> catalog key, for every label, checkbox and the Test button.
+ (NSDictionary<NSString *, NSString *> *)keysByEnglishTitle {
    return @{
        @"Preset:": @"AIModelEditor.PresetLabel",
        @"Model:": @"AIModelEditor.ModelLabel",
        @"URL:": @"AIModelEditor.URLLabel",
        @"API:": @"AIModelEditor.APILabel",
        @"API key:": @"AIModelEditor.APIKeyLabel",
        @"Context tokens:": @"AIModelEditor.ContextTokensLabel",
        @"Max response tokens:": @"AIModelEditor.MaxResponseTokensLabel",
        @"Vector store:": @"AIModelEditor.VectorStoreLabel",
        @"Custom headers:": @"AIModelEditor.CustomHeadersLabel",
        @"Discover installed models automatically (Ollama)": @"AIModelEditor.DiscoverModelsAutomatically",
        @"Function calling": @"AIModelEditor.FeatureFunctionCalling",
        @"Streaming responses": @"AIModelEditor.FeatureStreamingResponses",
        @"Vision (image input)": @"AIModelEditor.FeatureVision",
        @"Hosted web search": @"AIModelEditor.FeatureHostedWebSearch",
        @"Hosted file search": @"AIModelEditor.FeatureHostedFileSearch",
        @"Hosted code interpreter": @"AIModelEditor.FeatureHostedCodeInterpreter",
        @"Configurable thinking": @"AIModelEditor.ConfigurableThinking",
        @"Supports temperature": @"AIModelEditor.SupportsTemperature",
        @"Test Connection": @"AIModelEditor.TestConnection",
    };
}

// Each language's whole Localizable.strings, parsed once per process and kept
// for the run, since two tests read all of them. A table that is missing or
// fails to parse is not kept, so every test that asks for it still fails.
- (NSDictionary<NSString *, NSString *> *)stringsForLanguage:(NSString *)language {
    static NSMutableDictionary<NSString *, NSDictionary *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    NSDictionary *strings = cache[language];
    if (!strings) {
        NSString *path = [[NSBundle mainBundle] pathForResource:@"Localizable"
                                                         ofType:@"strings"
                                                    inDirectory:nil
                                                forLocalization:language];
        strings = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
        if (strings) {
            cache[language] = strings;
        }
    }
    XCTAssertNotNil(strings, @"%@", language);
    return strings;
}

- (id<ManualAIModelEditorTranslationLayoutForTesting>)newEditor {
    Class editorClass = NSClassFromString(@"iTermManualAIModelEditorController");
    XCTAssertNotNil(editorClass);
    NSDictionary *configuration = @{
        @"id": NSUUID.UUID.UUIDString,
        @"name": @"some-model",
        @"url": @"http://127.0.0.1:11434/v1/chat/completions",
        @"api": @1,
        @"contextWindowTokens": @8192,
        @"maxResponseTokens": @1024,
    };
    return [[editorClass alloc] initWithConfiguration:configuration isEditing:YES];
}

// The controls in the window's content view (the button row) and in the
// scrolling form above it. Both share x coordinates: the form starts at the
// window's left edge.
- (NSArray<NSView *> *)controlsOf:(id<ManualAIModelEditorTranslationLayoutForTesting>)editor {
    NSView *form = [(NSObject *)editor valueForKey:@"formView"];
    XCTAssertNotNil(form);
    return [editor.window.contentView.subviews arrayByAddingObjectsFromArray:form.subviews ?: @[]];
}

// The labels, checkboxes and buttons whose titles the test knows, keyed by
// the view.
- (NSMapTable<NSControl *, NSString *> *)titledControlsOf:(NSArray<NSView *> *)views {
    NSMapTable *result = [NSMapTable strongToStrongObjectsMapTable];
    NSDictionary *keys = [ManualAIModelEditorTranslationLayoutTests keysByEnglishTitle];
    for (NSView *view in views) {
        NSString *title = nil;
        if ([view isKindOfClass:NSTextField.class]) {
            title = [(NSTextField *)view stringValue];
        } else if ([view isKindOfClass:NSButton.class]) {
            title = [(NSButton *)view title];
        }
        if (title && keys[title]) {
            [result setObject:keys[title] forKey:view];
        }
    }
    XCTAssertEqual(result.count, keys.count, @"Didn't find every titled control");
    return result;
}

- (void)setTitle:(NSString *)title of:(NSControl *)control {
    if ([control isKindOfClass:NSButton.class]) {
        [(NSButton *)control setTitle:title];
    } else {
        control.stringValue = title;
    }
}

- (void)testTranslatedTitlesFit {
    for (NSString *language in @[ @"ca", @"cs", @"da", @"de", @"el", @"en-AU", @"en-CA", @"en-GB", @"en-IN", @"es", @"es-419", @"en-PH", @"es-US", @"fi", @"fr", @"fr-CA", @"hi", @"hr", @"hu", @"id", @"it", @"ja", @"ms", @"nb", @"nl", @"pl", @"pt-BR", @"pt-PT", @"ro", @"ru", @"sk", @"sl", @"sv", @"th", @"tr", @"uk", @"vi", @"yue-Hans", @"zh-HK", @"zh-Hans", @"zh-Hant" ]) @autoreleasepool {
        // The pool frees each editor before the next is made, so the
        // runtime's weak reference and notification tables don't grow with
        // every editor and slow the next one down.
        NSDictionary<NSString *, NSString *> *strings = [self stringsForLanguage:language];
        id<ManualAIModelEditorTranslationLayoutForTesting> editor = [self newEditor];
        // With scroll bars always showing, the form has the least room. The
        // other tests cover overlay scrollers.
        NSScrollView *legacyScrollView = [(NSObject *)editor valueForKey:@"formScrollView"];
        legacyScrollView.scrollerStyle = NSScrollerStyleLegacy;
        NSView *content = editor.window.contentView;
        NSMapTable<NSControl *, NSString *> *controls = [self titledControlsOf:[self controlsOf:editor]];
        for (NSControl *control in controls) {
            NSString *translation = strings[[controls objectForKey:control]];
            XCTAssertNotNil(translation, @"%@ %@", language, [controls objectForKey:control]);
            [self setTitle:translation ?: @"" of:control];
        }
        XCTAssertTrue([(NSObject *)editor respondsToSelector:@selector(layoutForTranslations)]);
        if (![(NSObject *)editor respondsToSelector:@selector(layoutForTranslations)]) {
            return;
        }
        [editor layoutForTranslations];

        // Every title fits.
        for (NSControl *control in controls) {
            XCTAssertGreaterThanOrEqual(NSWidth(control.frame), ceil(control.cell.cellSize.width),
                                        @"%@ clipped: %@", language, control.stringValue);
        }
        // The right column starts after the widest label, nothing runs out of
        // the window, and the Test button stays clear of Cancel.
        NSTextField *contextField = [(NSObject *)editor valueForKey:@"contextField"];
        NSButton *testButton = [(NSObject *)editor valueForKey:@"testButton"];
        NSProgressIndicator *spinner = [(NSObject *)editor valueForKey:@"testSpinner"];
        for (NSControl *control in controls) {
            if ([control isKindOfClass:NSTextField.class]) {
                XCTAssertLessThanOrEqual(NSMaxX(control.frame), NSMinX(contextField.frame),
                                         @"%@: %@ runs into the fields", language, control.stringValue);
            }
        }
        NSView *form = [(NSObject *)editor valueForKey:@"formView"];
        NSScrollView *formScrollView = [(NSObject *)editor valueForKey:@"formScrollView"];
        XCTAssertEqual(NSWidth(form.frame), NSWidth(formScrollView.contentView.bounds),
                       @"%@: the form doesn't fill its scroll view", language);
        for (NSView *view in content.subviews) {
            XCTAssertLessThanOrEqual(NSMaxX(view.frame), NSWidth(content.bounds),
                                     @"%@: %@ runs off the window", language, view);
        }
        // Not under the scroller, either, when scroll bars always show.
        for (NSView *view in form.subviews) {
            XCTAssertLessThanOrEqual(NSMaxX(view.frame), NSWidth(formScrollView.contentView.bounds),
                                     @"%@: %@ runs off the form", language, view);
        }
        XCTAssertGreaterThanOrEqual(NSMinX(spinner.frame), NSMaxX(testButton.frame), @"%@", language);
        for (NSView *view in content.subviews) {
            if ([view isKindOfClass:NSButton.class] && view != testButton && NSMinY(view.frame) < 50) {
                XCTAssertLessThanOrEqual(NSMaxX(spinner.frame), NSMinX(view.frame),
                                         @"%@: the Test button runs into %@", language, [(NSButton *)view title]);
            }
        }
    }
}

// The Fetch Models button clipped fr “Récupérer les mo…” at its fixed 130
// points. It switches among three titles (Fetch Models, Refresh Models, and
// Fetching…), so it has to fit the widest of them. The Model field beside it
// gives up the room, and the button stays flush with the fields below.
- (void)testFetchModelsButtonFitsEveryTitle {
    for (NSString *language in @[ @"ca", @"cs", @"da", @"de", @"el", @"en-AU", @"en-CA", @"en-GB", @"en-IN", @"es", @"es-419", @"en-PH", @"es-US", @"fi", @"fr", @"fr-CA", @"hi", @"hr", @"hu", @"id", @"it", @"ja", @"ms", @"nb", @"nl", @"pl", @"pt-BR", @"pt-PT", @"ro", @"ru", @"sk", @"sl", @"sv", @"th", @"tr", @"uk", @"vi", @"yue-Hans", @"zh-HK", @"zh-Hans", @"zh-Hant" ]) @autoreleasepool {
        // The pool frees each editor before the next is made, so the
        // runtime's weak reference and notification tables don't grow with
        // every editor and slow the next one down.
        NSDictionary<NSString *, NSString *> *strings = [self stringsForLanguage:language];
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (NSString *key in @[ @"AIModelEditor.FetchModels", @"AIModelEditor.RefreshModels", @"AIModelEditor.FetchingProgress" ]) {
            XCTAssertNotNil(strings[key], @"%@ %@", language, key);
            if (strings[key]) {
                [titles addObject:strings[key]];
            }
        }
        id<ManualAIModelEditorTranslationLayoutForTesting> editor = [self newEditor];
        NSObject *object = (NSObject *)editor;
        [object setValue:titles forKey:@"fetchModelsButtonTitles"];
        [editor layoutForTranslations];

        NSButton *fetchButton = [object valueForKey:@"fetchModelsButton"];
        NSTextField *nameField = [object valueForKey:@"nameField"];
        NSView *modelPopup = [object valueForKey:@"modelPopup"];
        NSTextField *urlField = [object valueForKey:@"urlField"];
        for (NSString *title in titles) {
            fetchButton.title = title;
            XCTAssertGreaterThanOrEqual(NSWidth(fetchButton.frame), ceil(fetchButton.cell.cellSize.width),
                                        @"%@ clipped: %@", language, title);
        }
        XCTAssertLessThanOrEqual(NSMaxX(nameField.frame) + 6, NSMinX(fetchButton.frame) + 0.5,
                                 @"%@: the Model field runs into the Fetch Models button", language);
        XCTAssertTrue(NSEqualRects(modelPopup.frame, nameField.frame), @"%@", language);
        XCTAssertEqualWithAccuracy(NSMaxX(fetchButton.frame), NSMaxX(urlField.frame), 0.5, @"%@", language);
    }
}

- (void)testEnglishLayoutIsUnchanged {
    id<ManualAIModelEditorTranslationLayoutForTesting> editor = [self newEditor];
    NSView *content = editor.window.contentView;
    XCTAssertEqual(NSWidth(content.bounds), 590);
    NSTextField *contextField = [(NSObject *)editor valueForKey:@"contextField"];
    XCTAssertEqual(NSMinX(contextField.frame), 182);
    NSButton *testButton = [(NSObject *)editor valueForKey:@"testButton"];
    XCTAssertEqual(NSWidth(testButton.frame), 150);
}

@end

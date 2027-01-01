//
//  iTermActionsMenuControllerTests.m
//  ModernTests
//
//  Characterization tests for iTermActionsMenuController, the object in
//  MainMenu.xib that fills the Edit > Actions submenu with one item per
//  action of iTermActionsModel and keeps it in step with the model's change
//  notifications. An item built by a reload has the action -applyAction:
//  (sent up the responder chain), no target, no key equivalent, the
//  action's title, and the iTermAction as its represented object.
//
//  Items made by an insertion or a move are built the same way, so an
//  action that is added or dragged to a new position can be chosen from
//  the menu at once.
//
//  The class is found by its runtime name and driven through -awakeFromNib,
//  key-value coding and the model's notifications, so the tests run
//  unchanged against a Swift class with the same runtime name. They are
//  written in Objective-C because iTermActionsModel.h is not visible to
//  Swift. Each test saves the stored actions first and puts them back.
//
//  The last sections cover how a saved action is read back. Saved actions
//  can come from outside the app (a settings file edited by hand,
//  `defaults write`, which stores every number as a string, or an imported
//  JSON file), so a dictionary whose values have the wrong types must be
//  rejected rather than raise an exception. The model reads its actions
//  while MainMenu.xib loads, where an exception would end the app.
//

#import <XCTest/XCTest.h>
#import <objc/runtime.h>

#import "iTermActionsModel.h"
#import "iTermPreferences.h"
#import "iTermStatusBarComponent.h"
#import "iTermStatusBarTextComponent.h"
#import "iTermUserDefaults.h"

// iTermStatusBarActionComponent is a Swift class
// (sources/StatusBar/Components/iTermStatusBarActionComponent.swift).
// ModernTests cannot import iTerm2SharedARC-Swift.h, so declare the class;
// everything these tests send to it is declared by its superclass.
@interface iTermStatusBarActionComponent : iTermStatusBarTextComponent
@end

@interface iTermActionsMenuControllerTests : XCTestCase
@end

// An object that handles -applyAction:, standing in for the terminal view
// that handles it in the app.
@interface iTermActionsMenuControllerTestsResponder : NSObject
- (void)applyAction:(id)sender;
@end

@implementation iTermActionsMenuControllerTestsResponder
- (void)applyAction:(id)sender {
}
@end

// Stands in for the status bar that owns a status bar component. It records
// the actions the component asks it to perform and answers the other
// questions a text component asks its delegate while it updates its text.
@interface iTermActionsMenuControllerTestsStatusBarDelegate : NSObject
@property (nonatomic, readonly) NSMutableArray *performedActions;
@end

@implementation iTermActionsMenuControllerTestsStatusBarDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _performedActions = [NSMutableArray array];
    }
    return self;
}

- (void)statusBarComponentPerformAction:(iTermAction *)action {
    [_performedActions addObject:action ?: [NSNull null]];
}

- (NSColor *)statusBarComponentDefaultTextColor {
    return nil;
}

- (void)statusBarComponentPreferredSizeDidChange:(id)component {
}

- (BOOL)statusBarComponentIsInSetupUI:(id)component {
    return NO;
}

- (BOOL)statusBarComponentIsVisible:(id)component {
    return YES;
}

- (void)statusBarComponentKnobsDidChange:(id)component updatedKeys:(NSSet<NSString *> *)updatedKeys {
}

- (NSFont *)statusBarComponentTerminalFont:(id)component {
    return [NSFont systemFontOfSize:12];
}

- (BOOL)statusBarComponentTerminalBackgroundColorIsDark:(id)component {
    return NO;
}

- (NSColor *)statusBarComponentEffectiveBackgroundColor:(id)component {
    return nil;
}

@end

@implementation iTermActionsMenuControllerTests {
    id _savedStoredActions;
    NSArray<iTermAction *> *_savedActions;
    NSMutableArray<NSObject *> *_controllers;
}

- (void)setUp {
    [super setUp];
    _savedStoredActions = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyActions];
    // The model returns its own mutable array, so keep a copy that later
    // mutations cannot change.
    _savedActions = [[[iTermActionsModel sharedInstance] actions] copy];
    _controllers = [NSMutableArray array];
}

- (void)tearDown {
    [[iTermActionsModel sharedInstance] setActions:_savedActions];
    if (_savedStoredActions) {
        [[iTermUserDefaults userDefaults] setObject:_savedStoredActions forKey:kPreferenceKeyActions];
    } else {
        [[iTermUserDefaults userDefaults] removeObjectForKey:kPreferenceKeyActions];
    }
    _controllers = nil;
    [super tearDown];
}

#pragma mark - Helpers

- (iTermActionsModel *)model {
    return [iTermActionsModel sharedInstance];
}

- (Class)unitClass {
    Class cls = NSClassFromString(@"iTermActionsMenuController");
    XCTAssertNotNil(cls);
    return cls;
}

- (SEL)applyActionSelector {
    return NSSelectorFromString(@"applyAction:");
}

- (iTermAction *)actionWithTitle:(NSString *)title {
    return [[iTermAction alloc] initWithTitle:title
                                       action:KEY_ACTION_TEXT
                                    parameter:title.lowercaseString
                                     escaping:iTermSendTextEscapingNone
                                    applyMode:iTermActionApplyModeCurrentSession
                                      version:[iTermAction currentVersion]];
}

- (NSArray<iTermAction *> *)actionsWithTitles:(NSArray<NSString *> *)titles {
    NSMutableArray<iTermAction *> *actions = [NSMutableArray array];
    for (NSString *title in titles) {
        [actions addObject:[self actionWithTitle:title]];
    }
    return actions;
}

- (NSArray<NSString *> *)titlesInMenu:(NSMenu *)menu {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) {
        [titles addObject:item.title];
    }
    return titles;
}

// A controller connected to its own menu item, set up as nib loading does:
// the outlet first, then -awakeFromNib. The controller is kept until
// tearDown so that it stays subscribed to the model's notifications.
- (NSMenu *)makeControllerWithSubmenu {
    NSObject *controller = [[[self unitClass] alloc] init];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Actions" action:nil keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"Actions"];
    item.submenu = submenu;
    [controller setValue:item forKey:@"_menu"];
    [controller awakeFromNib];
    [_controllers addObject:controller];
    return submenu;
}

// The submenu shows exactly the model's actions, in order, and every item
// is built the same way: the action -applyAction:, no target, no key
// equivalent and no submenu.
- (void)assertMenuMirrorsModel:(NSMenu *)submenu {
    NSArray<iTermAction *> *actions = self.model.actions;
    XCTAssertEqual(submenu.numberOfItems, (NSInteger)actions.count);
    const NSInteger count = MIN(submenu.numberOfItems, (NSInteger)actions.count);
    for (NSInteger i = 0; i < count; i++) {
        NSMenuItem *item = submenu.itemArray[i];
        iTermAction *action = actions[i];
        XCTAssertEqualObjects(item.title, action.title, @"title at %@", @(i));
        XCTAssertTrue(item.representedObject == action, @"represented object at %@", @(i));
        XCTAssertTrue(item.action == [self applyActionSelector], @"action at %@", @(i));
        XCTAssertNil(item.target, @"target at %@", @(i));
        XCTAssertEqualObjects(item.keyEquivalent, @"", @"key equivalent at %@", @(i));
        XCTAssertNil(item.submenu, @"submenu at %@", @(i));
    }
}

- (NSMenuItem *)itemWithIdentifier:(NSString *)identifier inMenu:(NSMenu *)menu {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.identifier isEqualToString:identifier]) {
            return item;
        }
        if (item.submenu) {
            NSMenuItem *found = [self itemWithIdentifier:identifier inMenu:item.submenu];
            if (found) {
                return found;
            }
        }
    }
    return nil;
}

// Replaces the model's list without posting a notification, through its
// instance variable `_actions` (key-value coding falls back to it because
// the key "_actions" has no accessor). The test then posts the notification
// that matches the change, so that every subscriber, including any left
// alive by other tests, sees a model consistent with what it is told.
- (void)replaceModelActionsWithoutNotifying:(NSArray<iTermAction *> *)actions {
    [self.model setValue:[actions mutableCopy] forKey:@"_actions"];
    XCTAssertEqualObjects(self.model.actions, actions);
}

#pragma mark - The runtime interface

- (void)testClassIsFoundByItsRuntimeNameWithItsSuperclass {
    Class cls = [self unitClass];
    XCTAssertEqual(class_getSuperclass(cls), [NSObject class]);
}

// Nib loading calls -awakeFromNib, so the class implements it itself
// rather than inheriting NSObject's, with the usual encoding.
- (void)testAwakeFromNibIsImplementedWithItsEncoding {
    Class cls = [self unitClass];
    Method awake = class_getInstanceMethod(cls, @selector(awakeFromNib));
    XCTAssertTrue(awake != NULL);
    Method inherited = class_getInstanceMethod([NSObject class], @selector(awakeFromNib));
    XCTAssertTrue(method_getImplementation(awake) != method_getImplementation(inherited));
    XCTAssertEqualObjects(@(method_getTypeEncoding(awake)), @"v16@0:8");
}

// After -awakeFromNib the controller follows changes the model posts,
// however it subscribes to them.
- (void)testAwakeFromNibSubscribesToTheModelsChanges {
    [self.model setActions:[self actionsWithTitles:@[ @"Before" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    [self.model setActions:[self actionsWithTitles:@[ @"After", @"Second" ]]];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"After", @"Second" ]));
    [self assertMenuMirrorsModel:submenu];
}

// The outlet is connected by the name "_menu", and the controller holds the
// menu item strongly.
- (void)testMenuOutletIsSetAndReadByItsNibNameAndHeldStrongly {
    NSObject *controller = [[[self unitClass] alloc] init];
    __weak NSMenuItem *weakItem = nil;
    @autoreleasepool {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Actions" action:nil keyEquivalent:@""];
        weakItem = item;
        [controller setValue:item forKey:@"_menu"];
    }
    XCTAssertNotNil(weakItem);
    XCTAssertTrue([controller valueForKey:@"_menu"] == weakItem);
}

#pragma mark - MainMenu.xib

// The app's main menu was loaded from MainMenu.xib when the test host
// started, and the controller in it fills and updates Edit > Actions.
- (void)testMainMenuActionsSubmenuMirrorsTheModel {
    NSMenu *mainMenu = [NSApp mainMenu];
    XCTAssertNotNil(mainMenu);
    NSMenuItem *item = [self itemWithIdentifier:@"Edit.Actions" inMenu:mainMenu];
    XCTAssertNotNil(item);
    NSMenu *submenu = item.submenu;
    XCTAssertNotNil(submenu);

    [self.model setActions:[self actionsWithTitles:@[ @"MainMenuOne", @"MainMenuTwo" ]]];
    [self assertMenuMirrorsModel:submenu];

    [self.model addAction:[self actionWithTitle:@"MainMenuThree"]];
    [self assertMenuMirrorsModel:submenu];
}

#pragma mark - Following the model

- (void)testAwakeFromNibFillsTheSubmenu {
    [self.model setActions:[self actionsWithTitles:@[ @"One", @"Two" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"One", @"Two" ]));
    [self assertMenuMirrorsModel:submenu];
}

- (void)testAwakeFromNibWithNoActionsLeavesTheSubmenuEmpty {
    [self.model setActions:@[]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    XCTAssertEqual(submenu.numberOfItems, 0);
}

// Reloading replaces whatever the submenu held.
- (void)testAwakeFromNibRemovesExistingItems {
    [self.model setActions:[self actionsWithTitles:@[ @"Only" ]]];
    NSObject *controller = [[[self unitClass] alloc] init];
    [_controllers addObject:controller];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Actions" action:nil keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"Actions"];
    [submenu addItemWithTitle:@"Stale" action:nil keyEquivalent:@""];
    item.submenu = submenu;
    [controller setValue:item forKey:@"_menu"];
    [controller awakeFromNib];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"Only" ]));
    [self assertMenuMirrorsModel:submenu];
}

// The new item has the title, the represented object and the action.
- (void)testInsertionAddsAnItemWithAnAction {
    [self.model setActions:[self actionsWithTitles:@[ @"A" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    [self.model addAction:[self actionWithTitle:@"B"]];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"A", @"B" ]));
    [self assertMenuMirrorsModel:submenu];
}

// The model can only append, so an insertion in the middle is made by
// changing the model's list and posting the notification the model would
// post. Every other subscriber then sees a model that matches it.
- (void)testInsertionNotificationInTheMiddle {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"C" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    NSArray<iTermAction *> *before = self.model.actions;
    iTermAction *inserted = [self actionWithTitle:@"B"];
    [self replaceModelActionsWithoutNotifying:@[ before[0], inserted, before[1] ]];
    [[iTermActionsDidChangeNotification notificationWithMutationType:iTermActionsDidChangeMutationTypeInsertion
                                                                index:1] post];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"A", @"B", @"C" ]));
    XCTAssertTrue(submenu.itemArray[1].representedObject == inserted);
    XCTAssertTrue(submenu.itemArray[1].action == [self applyActionSelector]);
    XCTAssertTrue(submenu.itemArray[2].representedObject == before[1]);
    XCTAssertTrue(submenu.itemArray[2].action == [self applyActionSelector]);
}

// An edit changes the title and represented object of the existing item,
// which keeps its action.
- (void)testEditUpdatesTheItemInPlace {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B", @"C" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    NSMenuItem *itemBefore = submenu.itemArray[1];
    [self.model replaceAction:self.model.actions[1] withAction:[self actionWithTitle:@"B2"]];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"A", @"B2", @"C" ]));
    XCTAssertTrue(submenu.itemArray[1] == itemBefore);
    [self assertMenuMirrorsModel:submenu];
}

// Deletion removes the items at the notification's indexes. Removing the
// lower index first would remove the wrong item for the higher one.
- (void)testDeletionRemovesItems {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B", @"C", @"D" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    [self.model removeActions:@[ self.model.actions[0], self.model.actions[2] ]];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"B", @"D" ]));
    [self assertMenuMirrorsModel:submenu];
}

// A move removes the moved items and inserts new ones, each with its
// action, at the destination.
- (void)testMoveTowardTheEnd {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B", @"C", @"D" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    NSArray<NSNumber *> *identifiers = @[ @(self.model.actions[0].identifier),
                                          @(self.model.actions[1].identifier) ];
    [self.model moveActionsWithIdentifiers:identifiers toIndex:4];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"C", @"D", @"A", @"B" ]));
    [self assertMenuMirrorsModel:submenu];
}

- (void)testMoveTowardTheStart {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B", @"C", @"D" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    NSArray<NSNumber *> *identifiers = @[ @(self.model.actions[2].identifier),
                                          @(self.model.actions[3].identifier) ];
    [self.model moveActionsWithIdentifiers:identifiers toIndex:1];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"A", @"C", @"D", @"B" ]));
    [self assertMenuMirrorsModel:submenu];
}

// AppKit enables an item of a menu that enables its items automatically
// only when the item has an action that its target handles. The items
// have no target and are sent up the responder chain in the app, which a
// test cannot set up, so each item is given a target that handles
// -applyAction: before the menu is validated. Items made by an insertion
// and by a move are then enabled like the others.
- (void)testInsertedAndMovedItemsAreEnabledWhenSomethingHandlesTheirAction {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B", @"C" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    XCTAssertTrue(submenu.autoenablesItems);
    [self.model addAction:[self actionWithTitle:@"D"]];
    [self.model moveActionsWithIdentifiers:@[ @(self.model.actions[0].identifier) ] toIndex:2];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"B", @"A", @"C", @"D" ]));

    iTermActionsMenuControllerTestsResponder *responder = [[iTermActionsMenuControllerTestsResponder alloc] init];
    for (NSMenuItem *item in submenu.itemArray) {
        item.target = responder;
    }
    [submenu update];
    for (NSMenuItem *item in submenu.itemArray) {
        XCTAssertTrue(item.isEnabled, @"%@ is enabled", item.title);
    }
}

// A full replacement rebuilds every item, with its action.
- (void)testFullReplacementReloads {
    [self.model setActions:[self actionsWithTitles:@[ @"A" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    [self.model addAction:[self actionWithTitle:@"B"]];
    [self.model setActions:[self actionsWithTitles:@[ @"X", @"Y" ]]];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"X", @"Y" ]));
    [self assertMenuMirrorsModel:submenu];
}

// Notifications posted directly, each after the model's list was changed
// to match it, as the model does before it posts.
- (void)testPostedNotificationsDriveTheSubmenu {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B", @"C" ]]];
    NSMenu *submenu = [self makeControllerWithSubmenu];
    NSArray<iTermAction *> *abc = self.model.actions;

    [self replaceModelActionsWithoutNotifying:@[ abc[1] ]];
    NSMutableIndexSet *removals = [NSMutableIndexSet indexSetWithIndex:0];
    [removals addIndex:2];
    [[iTermActionsDidChangeNotification removalNotificationWithIndexes:removals] post];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"B" ]));
    [self assertMenuMirrorsModel:submenu];

    [self replaceModelActionsWithoutNotifying:abc];
    [[iTermActionsDidChangeNotification fullReplacementNotification] post];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"A", @"B", @"C" ]));
    [self assertMenuMirrorsModel:submenu];

    // A moved to index 1: the menu removes item 0 and inserts a new item
    // at index 1, read from the model there.
    [self replaceModelActionsWithoutNotifying:@[ abc[1], abc[0], abc[2] ]];
    [[iTermActionsDidChangeNotification moveNotificationWithRemovals:[NSIndexSet indexSetWithIndex:0]
                                                    destinationIndex:1] post];
    XCTAssertEqualObjects([self titlesInMenu:submenu], (@[ @"B", @"A", @"C" ]));
    [self assertMenuMirrorsModel:submenu];
}

#pragma mark - No menu

// With no outlet connected, or an item with no submenu, every change is
// ignored without an error.
- (void)testNoMenuIgnoresEveryChange {
    [self.model setActions:[self actionsWithTitles:@[ @"A", @"B" ]]];
    NSObject *unconnected = [[[self unitClass] alloc] init];
    [unconnected awakeFromNib];
    [_controllers addObject:unconnected];

    NSMenuItem *itemWithoutSubmenu = [[NSMenuItem alloc] initWithTitle:@"Actions" action:nil keyEquivalent:@""];
    NSObject *withoutSubmenu = [[[self unitClass] alloc] init];
    [withoutSubmenu setValue:itemWithoutSubmenu forKey:@"_menu"];
    [withoutSubmenu awakeFromNib];
    [_controllers addObject:withoutSubmenu];

    [self.model addAction:[self actionWithTitle:@"C"]];
    [self.model replaceAction:self.model.actions[0] withAction:[self actionWithTitle:@"A2"]];
    [self.model removeActions:@[ self.model.actions[1] ]];
    [self.model moveActionsWithIdentifiers:@[ @(self.model.actions[0].identifier) ] toIndex:2];
    [self.model setActions:[self actionsWithTitles:@[ @"X" ]]];
    XCTAssertNil(itemWithoutSubmenu.submenu);
    XCTAssertNil([unconnected valueForKey:@"_menu"]);
    XCTAssertEqualObjects([self titlesInMenu:[self makeControllerWithSubmenu]], (@[ @"X" ]));
}

#pragma mark - Reading a saved action

// A saved action with the values the app itself writes.
- (NSMutableDictionary *)savedActionDictionaryWithTitle:(NSString *)title {
    return [@{ @"title": title,
               @"action": @(KEY_ACTION_TEXT),
               @"parameter": @"text",
               @"version": @2,
               @"escaping": @(iTermSendTextEscapingNone),
               @"applyMode": @(iTermActionApplyModeCurrentSession) } mutableCopy];
}

// Calls -initWithDictionary:. An exception it raises is reported as a test
// failure and the result is then nil.
- (iTermAction *)actionFromDictionary:(NSDictionary *)dictionary {
    iTermAction *action = nil;
    XCTAssertNoThrow(action = [[iTermAction alloc] initWithDictionary:dictionary]);
    return action;
}

- (void)testSavedActionWhoseApplyModeIsAStringIsRejected {
    NSMutableDictionary *dictionary = [self savedActionDictionaryWithTitle:@"T"];
    dictionary[@"version"] = @1;
    dictionary[@"applyMode"] = @"0";
    XCTAssertNil([self actionFromDictionary:dictionary]);
}

- (void)testSavedActionWhoseEscapingIsAStringAtVersionTwoIsRejected {
    NSMutableDictionary *dictionary = [self savedActionDictionaryWithTitle:@"T"];
    dictionary[@"escaping"] = @"1";
    XCTAssertNil([self actionFromDictionary:dictionary]);
}

- (void)testSavedActionWhoseActionIsAnArrayIsRejected {
    NSMutableDictionary *dictionary = [self savedActionDictionaryWithTitle:@"T"];
    dictionary[@"action"] = @[ @12 ];
    XCTAssertNil([self actionFromDictionary:dictionary]);
}

// A title that is not a string would be given to a menu item as its title.
- (void)testSavedActionWhoseTitleIsNotAStringIsRejected {
    NSMutableDictionary *dictionary = [self savedActionDictionaryWithTitle:@"T"];
    dictionary[@"title"] = @12;
    XCTAssertNil([self actionFromDictionary:dictionary]);
}

// The action and the version have always been read as numbers from
// strings too, so an action saved that way keeps loading. Before version 2
// the escaping is implied by the version and the saved value is not read.
- (void)testSavedActionWithNumbersWrittenAsStringsWhereTheyWereAlwaysReadStillLoads {
    NSMutableDictionary *dictionary = [self savedActionDictionaryWithTitle:@"T"];
    dictionary[@"action"] = [@(KEY_ACTION_TEXT) stringValue];
    dictionary[@"version"] = @"1";
    dictionary[@"escaping"] = @"x";
    [dictionary removeObjectForKey:@"applyMode"];
    iTermAction *action = [self actionFromDictionary:dictionary];
    XCTAssertNotNil(action);
    XCTAssertEqual(action.action, KEY_ACTION_TEXT);
    XCTAssertEqual(action.version, 1);
    XCTAssertEqual(action.escaping, iTermSendTextEscapingCommon);
    XCTAssertEqual(action.applyMode, iTermActionApplyModeCurrentSession);
    XCTAssertEqualObjects(action.title, @"T");
    XCTAssertEqualObjects(action.parameter, @"text");
}

// The model reads the saved actions when it is made, which in the app is
// while MainMenu.xib loads. A saved action with values of the wrong type
// is left out and the others are loaded. The test host has its own
// settings suite, so this does not touch the user's settings.
- (void)testModelLeavesOutASavedActionWithValuesOfTheWrongType {
    NSMutableDictionary *bad = [self savedActionDictionaryWithTitle:@"Bad"];
    bad[@"applyMode"] = @"0";
    NSDictionary *good = [self savedActionDictionaryWithTitle:@"Good"];
    [[iTermUserDefaults userDefaults] setObject:@[ bad, good ] forKey:kPreferenceKeyActions];

    iTermActionsModel *model = nil;
    XCTAssertNoThrow(model = [[iTermActionsModel alloc] init]);
    XCTAssertEqual(model.actions.count, 1);
    XCTAssertEqualObjects(model.actions.firstObject.title, @"Good");
    XCTAssertEqualObjects(model.actions.firstObject.dictionaryValue, good);
}

#pragma mark - A status bar action component with a malformed action

// The custom action status bar component reads its action from its
// configuration, which comes from the profile and can be imported. With a
// malformed action it shows its generic name and does nothing when
// clicked.
- (void)testStatusBarActionComponentWithAMalformedActionDoesNothing {
    NSMutableDictionary *bad = [self savedActionDictionaryWithTitle:@"Bad"];
    bad[@"applyMode"] = @"0";
    NSDictionary *configuration = @{ iTermStatusBarComponentConfigurationKeyKnobValues: @{ @"action": bad } };
    iTermStatusBarActionComponent *component =
        [[iTermStatusBarActionComponent alloc] initWithConfiguration:configuration scope:nil];
    iTermActionsMenuControllerTestsStatusBarDelegate *delegate =
        [[iTermActionsMenuControllerTestsStatusBarDelegate alloc] init];

    XCTAssertNoThrow(component.delegate = (id<iTermStatusBarComponentDelegate>)delegate);
    id exemplar = nil;
    XCTAssertNoThrow(exemplar = [component statusBarComponentExemplarWithBackgroundColor:[NSColor blackColor]
                                                                               textColor:[NSColor whiteColor]]);
    XCTAssertEqualObjects(exemplar, [component statusBarComponentShortDescription]);
    XCTAssertNoThrow([component statusBarComponentDidClickWithView:[[NSView alloc] init]]);
    XCTAssertEqualObjects(delegate.performedActions, @[]);
    component.delegate = nil;
}

@end

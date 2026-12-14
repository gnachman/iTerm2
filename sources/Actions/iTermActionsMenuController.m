//
//  iTermActionsMenuController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/8/20.
//

#import "iTermActionsMenuController.h"

@implementation iTermActionsMenuController {
    IBOutlet NSMenuItem *_menu;
}

- (void)awakeFromNib {
    [iTermActionsDidChangeNotification subscribe:self selector:@selector(actionsDidChange:)];
    [self reload];
}

- (void)actionsDidChange:(iTermActionsDidChangeNotification *)notification {
    switch (notification.mutationType) {
        case iTermActionsDidChangeMutationTypeEdit:
            [self reloadIndex:notification.index];
            break;
        case iTermActionsDidChangeMutationTypeDeletion:
            [self deleteIndexes:notification.indexSet];
            break;
        case iTermActionsDidChangeMutationTypeInsertion:
            [self insertAtIndex:notification.index];
            break;
        case iTermActionsDidChangeMutationTypeMove:
            [self moveIndexes:notification.indexSet to:notification.index];
            break;
        case iTermActionsDidChangeMutationTypeFullReplacement:
            [self reload];
            break;
    }
}

- (void)reload {
    [_menu.submenu removeAllItems];
    [[[iTermActionsModel sharedInstance] actions] enumerateObjectsUsingBlock:
     ^(iTermAction * _Nonnull action, NSUInteger idx, BOOL * _Nonnull stop) {
        [self add:action];
    }];
}

// Every item in the submenu is made here, so that an item for an action
// added or moved later works like one made by a full reload. The item's
// action, applyAction:, has no target and goes up the responder chain,
// and AppKit disables a menu item that has no action.
- (NSMenuItem *)itemForAction:(iTermAction *)action {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:action.title
                                                  action:@selector(applyAction:)
                                           keyEquivalent:@""];
    item.representedObject = action;
    return item;
}

- (void)add:(iTermAction *)action {
    [_menu.submenu addItem:[self itemForAction:action]];
}

- (void)reloadIndex:(NSInteger)index {
    iTermAction *action = [[[iTermActionsModel sharedInstance] actions] objectAtIndex:(NSUInteger)index];
    NSMenuItem *item = [_menu.submenu itemAtIndex:index];
    item.title = action.title;
    item.representedObject = action;
}

- (void)deleteIndexes:(NSIndexSet *)indexes {
    [indexes enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger idx, BOOL * _Nonnull stop) {
        [_menu.submenu removeItemAtIndex:(NSInteger)idx];
    }];
}

- (void)insertAtIndex:(NSInteger)index {
    iTermAction *action = [[[iTermActionsModel sharedInstance] actions] objectAtIndex:(NSUInteger)index];
    [_menu.submenu insertItem:[self itemForAction:action] atIndex:index];
}

- (void)moveIndexes:(NSIndexSet *)sourceIndexes to:(NSInteger)destinationIndex {
    [self deleteIndexes:sourceIndexes];
    for (NSInteger i = 0; (NSUInteger)i < sourceIndexes.count; i++) {
        [self insertAtIndex:destinationIndex + i];
    }
}

@end

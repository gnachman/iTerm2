//
//  PasswordTrigger.m
//  iTerm
//
//  Created by George Nachman on 5/15/14.
//
//

#import "PasswordTrigger.h"
#import "iTermPasswordManagerWindowController.h"
#import "iTerm2SharedARC-Swift.h"
#import "NSArray+iTerm.h"

static NSString *PasswordTriggerPlaceholderString = @"Open Password Manager to Unlock";

@interface PasswordTrigger ()
@property(nonatomic, copy) NSArray *accountNames;
@end

@implementation PasswordTrigger

+ (NSString *)title {
    return NSLocalizedStringWithDefaultValue(@"Trigger.Password.Title", nil, [NSBundle mainBundle], @"Open Password Manager…", @"Trigger action name: open the password manager");
}

- (NSString *)description {
    if ([NSString castFrom:self.param].length > 0) {
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.Password.DescriptionWithAccount", nil, [NSBundle mainBundle], @"Open Password Manager to “%@”", @"Description of an Open Password Manager trigger. The placeholder is the account name to select."), self.param];
    } else {
        return NSLocalizedStringWithDefaultValue(@"Trigger.Password.Description", nil, [NSBundle mainBundle], @"Open Password Manager", @"Description of an Open Password Manager trigger with no account selected");
    }
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self reloadData];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(passwordManagerDidLoadAccounts:)
                                                     name:iTermPasswordManagerDidLoadAccounts
                                                   object:nil];
    }
    return self;
}

- (void)passwordManagerDidLoadAccounts:(NSNotification *)notification {
    [self reloadData];
    [self.delegate triggerDidChangeParameterOptions:self];
}

- (id)param {
    NSString *value = [super param];
    if ([value isEqual:PasswordTriggerPlaceholderString]) {
        return @"";
    }
    return value;
}

- (void)reloadData {
    _accountNames = [iTermPasswordManagerWindowController cachedCombinedAccountNames];
    [self addUnlockToAccountNamesIfNeeded];
}

- (void)addUnlockToAccountNamesIfNeeded {
    if (![_accountNames filteredArrayUsingBlock:^BOOL(id anObject) {
        return ![anObject isEqual:PasswordTriggerPlaceholderString];
    }].count) {
        NSString *param = [NSString castFrom:[self param]];
        if (param.length > 0) {
            _accountNames = @[ param, PasswordTriggerPlaceholderString ];
        } else {
            _accountNames = @[ PasswordTriggerPlaceholderString ];
        }
    }
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return @"";
}

- (BOOL)takesParameter {
    return YES;
}

- (BOOL)paramIsPopupButton {
    return YES;
}

- (NSSet<NSNumber *> *)allowedMatchTypes {
    NSMutableSet *set = [NSMutableSet setWithObject:@(iTermTriggerMatchTypeRegex)];
    [set unionSet:[iTermEventTriggerMatchTypeHelper allEventTypesSet]];
    return set;
}

- (NSArray *)sortedAccountNames {
    return [_accountNames sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

- (NSInteger)indexForObject:(id)object {
    NSUInteger index = [[self sortedAccountNames] indexOfObject:object];
    if (index == NSNotFound) {
        return -1;
    } else {
        return index;
    }
}

- (id)objectAtIndex:(NSInteger)index {
    if (index < 0 || index >= _accountNames.count) {
        return nil;
    }
    return [self sortedAccountNames][index];
}

- (NSDictionary *)menuItemsForPoupupButton {
    [self addUnlockToAccountNamesIfNeeded];
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *name in _accountNames) {
        result[name] = name;
    }
    return result;
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    // Need to stop the world to get scope, provided it is needed. Password manager opens are so slow & rare that this is ok.
    id<iTermTriggerScopeProvider> scopeProvider = [aSession triggerSessionVariableScopeProvider:self];
    id<iTermTriggerCallbackScheduler> scheduler = [scopeProvider triggerCallbackScheduler];
    [[self paramWithBackreferencesReplacedWithValues:stringArray
                                             absLine:lineNumber
                                               scope:scopeProvider
                                    useInterpolation:useInterpolation] then:^(NSString * _Nonnull accountName) {
        [scheduler scheduleTriggerCallback:^{
            [aSession triggerSession:self openPasswordManagerToAccountName:accountName];
        }];
    }];
    return YES;
}

- (int)defaultIndex {
    return 0;
}

- (id)defaultPopupParameterObject {
    return @"";
}

@end

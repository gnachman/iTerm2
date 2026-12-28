//
//  PTYTab+Scripting.m
//  iTerm2
//
//  Created by George Nachman on 8/26/14.
//
//

#import "PTYTab+Scripting.h"

#import "iTermScriptingWindow.h"
#import "PseudoTerminal.h"
#import "PTYWindow.h"

@implementation PTYTab (Scripting)

- (NSScriptObjectSpecifier *)scriptingObjectSpecifier {
  id classDescription = [NSClassDescription classDescriptionForClass:[iTermScriptingWindow class]];
  // A script can hold on to a reference to a tab while tabs are closed or reordered, so refer to
  // the tab by its ID and not by its position.
  return [[[NSUniqueIDSpecifier alloc] initWithContainerClassDescription:classDescription
                                                      containerSpecifier:[self.realParentWindow.window objectSpecifier]
                                                                     key:@"tabs"
                                                                uniqueID:@(self.uniqueId)] autorelease];
}

- (id)valueInSessionsAtIndex:(unsigned)anIndex {
  return [self sessions][anIndex];
}

- (id)valueForKey:(NSString *)key {
  if ([key isEqualToString:@"currentSession"]) {
    return [self activeSession];
  } else if ([key isEqualToString:@"isProcessing"]) {
    return @([self isProcessing]);
  } else if ([key isEqualToString:@"icon"]) {
    return [self icon];
  } else if ([key isEqualToString:@"objectCount"]) {
    return @([self objectCount]);
  } else if ([key isEqualToString:@"sessions"]) {
    return [self sessions];
  } else if ([key isEqualToString:@"indexOfTab"]) {
    return [self indexOfTab];
  } else if ([key isEqualToString:@"title"]) {
    return [self title];
  } else if ([key isEqualToString:@"uniqueId"]) {
    return @([self uniqueId]);
  } else {
    return nil;
  }
}

- (id)valueWithUniqueID:(id)uniqueID inPropertyWithKey:(NSString *)key {
    if ([key isEqualToString:@"sessions"]) {
        return [self valueInSessionsWithWithUniqueID:uniqueID];
    }
    return nil;
}

- (id)valueInSessionsWithWithUniqueID:(NSString *)guid {
    for (PTYSession *session in self.sessions) {
        if ([session.guid isEqual:guid]) {
            return session;
        }
    }
    return nil;
}

- (NSUInteger)countOfSessions {
  return [[self sessions] count];
}

- (NSNumber *)indexOfTab {
  return @([self number]);
}

- (void)handleCloseCommand:(NSScriptCommand *)scriptCommand {
    [[self parentWindow] closeTab:self];
}

- (void)handleSelectCommand:(NSScriptCommand *)scriptCommand {
    [[[self parentWindow] tabView] selectTabViewItemWithIdentifier:self];
}

@end

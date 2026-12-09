//
//  Header.h
//  iTerm2
//
//  Created by George Nachman on 5/17/19.
//

#import "iTermScriptFunctionCall.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermBuiltInFunctions;
@class iTermScriptCallCancellation;
@class iTermScriptFunctionCall;
@class iTermVariableScope;

@protocol iTermObject<NSObject>

@property (readonly, copy) NSString *description;

- (iTermBuiltInFunctions * _Nullable)objectMethodRegistry;
- (iTermVariableScope * _Nullable)objectScope;

@end

void iTermCallMethodByIdentifier(NSString *identifier,
                                 NSString *name,
                                 NSDictionary *args,
                                 void (^completion)(id _Nullable, NSError * _Nullable));

void iTermCallMethodByIdentifierWithConnectionKey(NSString *identifier,
                                                  NSString *name,
                                                  NSDictionary *args,
                                                  id _Nullable connectionKey,
                                                  void (^completion)(id _Nullable, NSError * _Nullable));

// A method that takes a cancellation: argument receives `cancellation`.
void iTermCallMethodByIdentifierWithConnectionKeyAndCancellation(NSString *identifier,
                                                                 NSString *name,
                                                                 NSDictionary *args,
                                                                 id _Nullable connectionKey,
                                                                 iTermScriptCallCancellation * _Nullable cancellation,
                                                                 void (^completion)(id _Nullable, NSError * _Nullable));

void iTermCallMethodOnObject(id<iTermObject> object,
                             NSString *name,
                             NSDictionary *args,
                             void (^completion)(id _Nullable, NSError * _Nullable));

void iTermCallMethodOnObjectWithConnectionKey(id<iTermObject> object,
                                              NSString *name,
                                              NSDictionary *args,
                                              id _Nullable connectionKey,
                                              void (^completion)(id _Nullable, NSError * _Nullable));

void iTermCallMethodOnObjectWithConnectionKeyAndCancellation(id<iTermObject> object,
                                                             NSString *name,
                                                             NSDictionary *args,
                                                             id _Nullable connectionKey,
                                                             iTermScriptCallCancellation * _Nullable cancellation,
                                                             void (^completion)(id _Nullable, NSError * _Nullable));


NS_ASSUME_NONNULL_END

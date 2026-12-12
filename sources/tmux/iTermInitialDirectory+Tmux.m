//
//  iTermInitialDirectory+Tmux.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/14/19.
//

#import "iTermInitialDirectory+Tmux.h"

#import "NSStringITerm.h"
#import "iTermExpressionParser.h"

@implementation iTermInitialDirectory(Tmux)

- (void)tmuxNewWindowCommandInSessionNumber:(nullable NSNumber *)sessionNumber
                         recyclingSupported:(BOOL)recyclingSupported
                                      scope:(iTermVariableScope *)scope
                                 completion:(void (^)(NSString *))completion {
    NSArray *args = @[ @"new-window", @"-PF '#{window_id}'" ];

    if (sessionNumber) {
        NSString *targetSessionArg = [NSString stringWithFormat:@"\"$%d:+\"", sessionNumber.intValue];
        NSArray *insertionArguments = @[ @"-a",
                                         @"-t",
                                         targetSessionArg ];
        args = [args arrayByAddingObjectsFromArray:insertionArguments];
    }
    [self tmuxCommandByAddingCustomDirectoryWithArgs:args
                                  recyclingSupported:recyclingSupported
                                               scope:scope
                                          completion:completion];
}

- (void)tmuxNewWindowCommandRecyclingSupported:(BOOL)recyclingSupported
                                         scope:(iTermVariableScope *)scope
                                    completion:(void (^)(NSString *))completion {
    [self tmuxNewWindowCommandInSessionNumber:nil
                           recyclingSupported:recyclingSupported
                                        scope:scope
                                   completion:completion];
}

- (void)tmuxSplitWindowCommand:(int)wp
                    vertically:(BOOL)splitVertically
            recyclingSupported:(BOOL)recyclingSupported
                         scope:(iTermVariableScope *)scope
                    completion:(void (^)(NSString *))completion {
    NSArray *args = @[ @"split-window",
                       splitVertically ? @"-h": @"-v",
                       @"-t",
                       [NSString stringWithFormat:@"\"%%%d\"", wp] ];
    [self tmuxCommandByAddingCustomDirectoryWithArgs:args
                                  recyclingSupported:recyclingSupported
                                               scope:scope
                                          completion:completion];
}

// An unpaired # just before an expression would join its value to make a tmux format, so pair it. This
// does not apply to strings within an expression because the expression's whole value gets escaped.
- (NSString *)directoryFormatByPairingHashesBeforeExpressions:(NSString *)format {
    if (!format) {
        return nil;
    }
    NSMutableString *result = [NSMutableString string];
    __block NSUInteger end = 0;
    __block NSString *precedingLiteral = @"";
    [format enumerateSwiftySubstrings:^(NSUInteger index, NSString *substring, BOOL isLiteral, BOOL *stop) {
        if (isLiteral) {
            // A # can be encoded, as in \u0023.
            precedingLiteral = [substring it_stringByExpandingBackslashEscapedCharacters];
            return;
        }
        // The index is that of the first character after the \(.
        const NSUInteger start = index - 2;
        NSUInteger hashes = 0;
        while (hashes < precedingLiteral.length &&
               [precedingLiteral characterAtIndex:precedingLiteral.length - hashes - 1] == '#') {
            hashes++;
        }
        precedingLiteral = @"";
        [result appendString:[format substringWithRange:NSMakeRange(end, start - end)]];
        if (hashes % 2 == 1) {
            [result appendString:@"#"];
        }
        end = start;
    }];
    [result appendString:[format substringFromIndex:end]];
    return result;
}

- (void)tmuxCustomDirectoryParameterRecyclingSupported:(BOOL)recyclingSupported
                                                 scope:(iTermVariableScope *)scope
                                            completion:(void (^)(NSString *))completion {
    switch (self.mode) {
        case iTermInitialDirectoryModeHome:
            completion(nil);
            return;
        case iTermInitialDirectoryModeCustom:
            break;
        case iTermInitialDirectoryModeRecycle:
            if (recyclingSupported) {
                completion(@"#{pane_current_path}");
                return;
            } else {
                completion(nil);
                return;
            }
    }
    // Custom
    //
    // tmux expands formats in the directory. Those in the setting are there on purpose, but the
    // value of an expression in it could come from anywhere, so it must be taken literally.
    NSString *format = self.customDirectoryFormat;
    NSString *(^escape)(NSString *) = ^NSString *(NSString *string) {
        return [string stringByEscapingTmuxFormats];
    };
    if ([iTermExpressionParser functionCallsAreDisabledInInterpolatedString:format]) {
        // The setting itself is not trusted.
        [iTermInitialDirectory evaluateCustomDirectoryFormat:format
                                                       scope:scope
                                            escapingFunction:nil
                                                  completion:^(NSString *result) {
            completion(result ? escape(result) : nil);
        }];
        return;
    }
    NSString *safeFormat = [self directoryFormatByPairingHashesBeforeExpressions:format];
    [iTermInitialDirectory evaluateCustomDirectoryFormat:safeFormat
                                                   scope:scope
                                        escapingFunction:escape
                                              completion:completion];
}

- (void)tmuxCommandByAddingCustomDirectoryWithArgs:(NSArray *)defaultArgs
                                recyclingSupported:(BOOL)recyclingSupported
                                             scope:(iTermVariableScope *)scope
                                        completion:(void (^)(NSString *))completion {
    [self tmuxCustomDirectoryParameterRecyclingSupported:recyclingSupported
                                                   scope:scope
                                              completion:
     ^(NSString *result) {
         NSArray *args = defaultArgs;
         NSString *customDirectory = result;
         if (customDirectory) {
             NSString *escapedCustomDirectory= [customDirectory stringByEscapingForTmuxSingleQuotes];
             NSString *customDirectoryArgument = [NSString stringWithFormat:@"-c '%@'", escapedCustomDirectory];
             args = [args arrayByAddingObject:customDirectoryArgument];
         }
         completion([args componentsJoinedByString:@" "]);
     }];
}

@end


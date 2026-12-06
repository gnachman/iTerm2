//
//  iTermAIKeyHint.h
//  iTerm2
//
//  The hint explaining which API key authorizes an AI model. Separate from
//  iTermManualAIModelsPanelController.h, which Swift imports, because it uses a Swift type.
//

#import <Cocoa/Cocoa.h>
#import "iTermPreferences.h"
#import "iTerm2SharedARC-Swift.h"

NSString *iTermAIKeyHint(iTermAICredentialKind kind,
                         iTermAIVendor vendor,
                         BOOL withheldForLocalEndpoint,
                         BOOL withheldForUnrecognizedHost,
                         BOOL reportMissingKey,
                         BOOL keyIsSet);

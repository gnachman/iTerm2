//
//  iTermTip.m
//  iTerm2
//
//  Created by George Nachman on 6/18/15.
//
//

#import "iTermTip.h"

#import "iTerm2SharedARC-Swift.h"

NSString *const kTipTitleKey = @"title";
NSString *const kTipIdentifierKey = @"key";
NSString *const kTipBodyKey = @"body";
NSString *const kTipUrlKey = @"url";
NSString *const kTipSettingsPathReferenceKey = @"settingsPathReference";

@interface iTermTip()

@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *url;

@end

@implementation iTermTip {
    NSString *_bodyFormat;
    NSNumber *_settingsPathReference;
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary
                        identifier:(NSString *)identifier {
  self = [super init];
  if (self) {
    self.identifier = identifier;
    self.title = dictionary[kTipTitleKey];
    _bodyFormat = [dictionary[kTipBodyKey] copy];
    _settingsPathReference = dictionary[kTipSettingsPathReferenceKey];
    self.url = dictionary[kTipUrlKey];
  }
  return self;
}

// The path is found when the tip is shown, not when tips are loaded, because finding it can load
// the Settings window and because which Settings window is in use can change.
- (NSString *)body {
    if (!_settingsPathReference) {
        return _bodyFormat;
    }
    const iTermSettingsPathReference reference = (iTermSettingsPathReference)_settingsPathReference.integerValue;
    return [NSString stringWithFormat:_bodyFormat, [iTermSettingsPath pathToReference:reference]];
}

- (NSAttributedString *)attributedString {
    NSString *(^escape)(NSString *) = ^NSString *(NSString *xml) {
        // Escape & first, so that the & in the &lt; added for each < is not escaped again.
        return [[xml stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"]
                stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    };
    NSString *link = self.url ? [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Tip.LearnMoreLink", nil, [NSBundle mainBundle], @"<p><a href=\"%@\">Learn More</a></p>", @"HTML link to learn more about a tip; %@ is the URL"), self.url] : @"";
    NSString *htmlString = [NSString stringWithFormat:@"<h1>%@</h1><p>%@</p>%@",
                            escape(self.title),
                            escape(self.body),
                            link];
    return [[NSAttributedString alloc] initWithData:[htmlString dataUsingEncoding:NSUTF8StringEncoding]
                                            options:@{ NSDocumentTypeDocumentAttribute: NSHTMLTextDocumentType,
                                                       NSCharacterEncodingDocumentAttribute: @(NSUTF8StringEncoding) }
                                 documentAttributes:nil
                                              error:NULL];
}

@end

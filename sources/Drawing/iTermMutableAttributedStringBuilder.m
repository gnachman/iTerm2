//
//  iTermMutableAttributedStringBuilder.m
//  iTerm2
//
//  Created by George Nachman on 7/13/16.
//
//

#import "iTermMutableAttributedStringBuilder.h"
#import "CVector.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSObject+iTerm.h"

NSString *const iTermSourceColumnsAttribute = @"iTermSourceColumnsAttribute";
NSString *const iTermSourceCellIndexAttribute = @"iTermSourceCellIndexAttribute";
NSString *const iTermDrawInCellIndexAttribute = @"iTermDrawInCellIndexAttribute";

@interface iTermCheapAttributedString()
@property (nonatomic, strong) NSMutableData *characterData;
@property (nonatomic, strong) NSDictionary *attributes;
@end

@implementation iTermCheapAttributedString

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p %@>",
	   NSStringFromClass([self class]),
	   self,
	   [[NSString alloc] initWithCharacters:[self characters] length:[self length]]];
}

- (unichar *)characters {
    return _characterData.mutableBytes;
}

- (NSUInteger)length {
    return _characterData.length / sizeof(unichar);
}

- (void)addAttribute:(NSString *)name value:(id)value {
    self.attributes = [self.attributes dictionaryBySettingObject:value forKey:name];
}

- (void)beginEditing {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)endEditing {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)appendAttributedString:(NSAttributedString *)attrString {
    [self doesNotRecognizeSelector:_cmd];
}

- (iTermCheapAttributedString *)copyWithAttributes:(NSDictionary *)attributes {
    iTermCheapAttributedString *other = [[iTermCheapAttributedString alloc] init];
    other.characterData = [_characterData mutableCopy];
    other.attributes = attributes;
    return other;
}

- (NSRange)sourceColumnRange {
    return [[NSValue castFrom:_attributes[iTermSourceColumnsAttribute]] rangeValue];
}

@end

@implementation iTermMutableAttributedStringBuilder {
    id<iTermAttributedString> _attributedString;
    NSMutableString *_string;
    NSMutableData *_characterData;
    BOOL _canUseFastPath;
    // _canUseFastPath's value in a new or reset builder.
    BOOL _initialCanUseFastPath;
    BOOL _lowFiCombiningMarks;
    BOOL _explicitDirectionControls;
    NSMutableIndexSet *_rtlIndexes;
    CTVector(int) _characterIndexToSourceCell;
    CTVector(int) _characterIndexToDrawCell;
    int _count;  // number of cells
}

- (instancetype)initWithPreferSpeedToFullLigatureSupport:(BOOL)preferSpeedToFullLigatureSupport
                                     lowFiCombiningMarks:(BOOL)lowFiCombiningMarks {
    self = [super init];
    if (self) {
#if ENABLE_TEXT_DRAWING_FAST_PATH
        _initialCanUseFastPath = preferSpeedToFullLigatureSupport;
#endif
        _canUseFastPath = _initialCanUseFastPath;
        _lowFiCombiningMarks = lowFiCombiningMarks;
        _startColumn = _endColumn = NSNotFound;
        CTVectorCreate(&_characterIndexToSourceCell, 100);
        CTVectorCreate(&_characterIndexToDrawCell, 100);
    }
    return self;
}

- (void)reset {
    // A string returned by -attributedString belongs to the caller now. A cheap one holds
    // _characterData itself, so that buffer is dropped rather than emptied.
    _attributedString = nil;
    _characterData = nil;
    // Real strings copy their text, so _string can be emptied and reused.
    [_string setString:@""];
    _attributes = nil;
    _canUseFastPath = _initialCanUseFastPath;
    _explicitDirectionControls = NO;
    _rtlIndexes = nil;
    _characterIndexToSourceCell.count = 0;
    _characterIndexToDrawCell.count = 0;
    _count = 0;
    _startColumn = _endColumn = NSNotFound;
    _asciiLigaturesAvailable = NO;
    _zippy = NO;
    _hasBidi = NO;
}

- (void)dealloc {
    CTVectorDestroy(&_characterIndexToSourceCell);
    CTVectorDestroy(&_characterIndexToDrawCell);
}

- (void)setAttributes:(NSDictionary *)attributes {
    // _attributes is nil until the first attributes are set.
    // -isEqualToDictionary: is declared nonnull and returns NO for nil.
    if (_attributes && [attributes isEqualToDictionary:_attributes]) {
        return;
    }
    if (self.length > 0) {
        // Attributes are changing on a non-empty builder (a color-only merge on a
        // bidi line, or adjacent image cells), so the string will carry more than
        // one attribute run. A cheap string holds a single attributes dictionary,
        // and -build's cheap snapshot shares _characterData, so characters
        // appended after this change would take the earlier run's attributes
        // (e.g., a mid-word SGR color change drew the whole word in the first
        // color). Build a real attributed string instead.
        _canUseFastPath = NO;
    }
    [self build];
    _attributes = [attributes copy];
}

- (void)setEndColumn:(NSInteger)endColumn {
    // The source-columns range is added to the attributes once, in -attributedString
    // (from _startColumn/_endColumn), rather than rebuilding the whole dictionary
    // here per run. -attributedString is always called right after -setEndColumn:.
    _endColumn = endColumn;
}

- (BOOL)willCreateCheap {
    return (_canUseFastPath && !_attributedString && _characterData.length / sizeof(unichar) && !_string.length);
}

- (BOOL)didCreateCheap {
    return ([_attributedString isKindOfClass:[iTermCheapAttributedString class]]);
}

- (void)build {
    if (self.willCreateCheap) {
        // Create a cheap attributed string from character array
        iTermCheapAttributedString *cheap = [[iTermCheapAttributedString alloc] init];
        cheap.characterData = _characterData;
        cheap.attributes = _attributes;
        _attributedString = cheap;
        return;
    } else if (self.didCreateCheap) {
        // Convert a cheap attributed string to a real attributed string
        iTermCheapAttributedString *cheap = (id)_attributedString;
        _attributedString = nil;
        [self appendRealAttributedStringWithText:[NSString stringWithCharacters:cheap.characters length:cheap.length]
                                      attributes:cheap.attributes];
        [_string setString:@""];
        [_characterData setLength:0];
    }
    if (_characterData.length > 0) {
        [self flushCharacters];
    }
    if (_string.length) {
        [self appendRealAttributedStringWithText:_string attributes:_attributes];
        [_string setString:@""];
    }
    if (_explicitDirectionControls && _attributedString != nil) {
        NSMutableAttributedString *attributedString = [NSMutableAttributedString castFrom:_attributedString];
        assert(attributedString != nil);
        NSMutableIndexSet *ltrIndexes = [NSMutableIndexSet indexSet];
        [ltrIndexes addIndexesInRange:NSMakeRange(0, attributedString.length)];
        [_rtlIndexes enumerateRangesUsingBlock:^(NSRange range, BOOL * _Nonnull stop) {
            [attributedString addAttribute:NSWritingDirectionAttributeName value:@[@(NSWritingDirectionRightToLeft | (NSWritingDirection)NSWritingDirectionOverride)] range:range];
            [ltrIndexes removeIndexesInRange:range];
        }];
        [ltrIndexes enumerateRangesUsingBlock:^(NSRange range, BOOL * _Nonnull stop) {
            [attributedString addAttribute:NSWritingDirectionAttributeName value:@[@(NSWritingDirectionLeftToRight | (NSWritingDirection)NSWritingDirectionOverride)] range:range];
        }];
    }
}

- (void)appendRealAttributedStringWithText:(NSString *)string attributes:(NSDictionary *)attributes {
    _canUseFastPath = NO;
    if (!_attributedString) {
        // The first run: create the string with its attributes directly rather than appending a
        // temporary attributed string to an empty one, which converts the attributes twice.
        _attributedString = [[NSMutableAttributedString alloc] initWithString:string attributes:attributes];
        [_attributedString beginEditing];
        return;
    }
    [_attributedString appendAttributedString:[NSAttributedString attributedStringWithString:string
                                                                                  attributes:attributes]];
}

- (id<iTermAttributedString>)attributedString {
    // Add the source-columns range and the two per-run cell-index blobs in a single
    // dictionary construction rather than a separate rebuild in -setEndColumn: plus
    // this one, so each run copies the base attributes only once.
    NSMutableDictionary *temp = [_attributes mutableCopy];
    // Only set the source-columns range once the end column has been assigned, so
    // the key stays absent otherwise (as it was when setEndColumn: added it). The
    // two callers always assign it before calling this, so this is defensive.
    if (_endColumn != NSNotFound) {
        temp[iTermSourceColumnsAttribute] = [NSValue valueWithRange:NSMakeRange(_startColumn, _endColumn - _startColumn)];
    }
    temp[iTermSourceCellIndexAttribute] = CTVectorGetData(&_characterIndexToSourceCell);
    temp[iTermDrawInCellIndexAttribute] = CTVectorGetData(&_characterIndexToDrawCell);

    _attributes = temp;

    // If nothing was built yet, -build makes the whole string now from temp, as one run that
    // already has these attributes.
    const BOOL singleRun = (_attributedString == nil);
    [self build];
    if ([_attributedString isKindOfClass:[NSAttributedString class]]) {
        // A color-only attribute change appends a new run to the same string
        // instead of starting a new one (so Arabic shaping survives a selection
        // boundary). -build folds the per-character cell-index blobs and the
        // source-columns range into the FINAL run's attributes only, but
        // consumers read them at index 0, so spread them across the whole
        // string. The blobs cover every character appended over the builder's
        // lifetime, so full-range application is correct for merged runs too.
        NSMutableAttributedString *mas = [NSMutableAttributedString castFrom:_attributedString];
        if (!singleRun && mas.length > 0) {
            const NSRange fullRange = NSMakeRange(0, mas.length);
            if (temp[iTermSourceColumnsAttribute]) {
                [mas addAttribute:iTermSourceColumnsAttribute value:temp[iTermSourceColumnsAttribute] range:fullRange];
            }
            [mas addAttribute:iTermSourceCellIndexAttribute value:temp[iTermSourceCellIndexAttribute] range:fullRange];
            [mas addAttribute:iTermDrawInCellIndexAttribute value:temp[iTermDrawInCellIndexAttribute] range:fullRange];
        }
        [_attributedString endEditing];
    }
    return _attributedString;
}

- (void)appendString:(NSString *)string rtl:(BOOL)rtl sourceCell:(int)sourceCell drawInCell:(int)drawInCell {
    // Require a string length of 1 to avoid using zippy for combining marks, which core graphics
    // renders poorly. Zippy still has value for using core graphics for nonascii uncombined characters.
    BOOL tryZippy = _zippy;
    if (tryZippy && !_lowFiCombiningMarks && string.length > 1) {
        tryZippy = NO;
    }
    if (tryZippy) {
        NSInteger i;
        for (i = 0; i < string.length; i++) {
            unichar c = [string characterAtIndex:i];
            if (CFStringIsSurrogateHighCharacter(c)) {
                string = [string substringFromIndex:i];
                break;
            }
            [self appendCharacter:c rtl:rtl sourceCell:sourceCell drawInCell:drawInCell];
        }
        if (i == string.length) {
            return;
        }
    }
    _canUseFastPath = NO;
    if (_characterData.length > 0) {
        [self flushCharacters];
    }
    if (!_string) {
        _string = [[NSMutableString alloc] init];
    }
    if (rtl) {
        [_rtlIndexes addIndexesInRange:NSMakeRange(_string.length, string.length)];
    }
    [_string appendString:string];
    for (NSUInteger i = 0; i < string.length; i++) {
        CTVectorAppend(&_characterIndexToSourceCell, sourceCell);
        CTVectorAppend(&_characterIndexToDrawCell, drawInCell);
    }
    _count += 1;
}

// Moves characters from characterData to string.
- (void)flushCharacters {
    if (!_string) {
        _string = [[NSMutableString alloc] init];
    }
    [_string appendString:[NSString stringWithCharacters:_characterData.mutableBytes length:_characterData.length / sizeof(unichar)]];
    _canUseFastPath = NO;
    _characterData = nil;
}

- (void)appendCharacter:(unichar)code rtl:(BOOL)rtl sourceCell:(int)sourceCell drawInCell:(int)drawInCell {
    if (!_zippy) {
        _canUseFastPath &= iTermCharacterSupportsFastPath(code, _asciiLigaturesAvailable);
    }
    if (code >= 0xe000 && code <= 0xf8ff) {
        _canUseFastPath = NO;
    }
    if (!_characterData) {
        _characterData = [[NSMutableData alloc] initWithCapacity:20];
    }
    if (rtl) {
        // Direct glyph lookup skips contextual shaping.
        _canUseFastPath = NO;
        [_rtlIndexes addIndex:_string.length + _characterData.length / sizeof(unichar)];
    }
    [_characterData appendBytes:&code length:sizeof(unichar)];
    CTVectorAppend(&_characterIndexToSourceCell, sourceCell);
    CTVectorAppend(&_characterIndexToDrawCell, drawInCell);
    _count += 1;
}

- (NSInteger)length {
    return _string.length + _attributedString.length + _characterData.length / sizeof(unichar);
}

- (void)disableFastPath {
    _canUseFastPath = NO;
}

- (void)enableExplicitDirectionControls {
    if (_explicitDirectionControls) {
        return;
    }
    [self disableFastPath];
    _explicitDirectionControls = YES;
    _rtlIndexes = [NSMutableIndexSet indexSet];
}

@end

@implementation NSMutableAttributedString(iTermMutableAttributedStringBuilder)

- (void)addAttribute:(NSString *)name value:(id)value {
    [self addAttribute:name value:value range:NSMakeRange(0, self.length)];
}

- (NSRange)sourceColumnRange {
    id value = [self attribute:iTermSourceColumnsAttribute atIndex:0 effectiveRange:nil];
    return [[NSValue castFrom:value] rangeValue];
}

@end

NSAttributedString *iTermAttributedStringAsNSAttributedString(id<iTermAttributedString> string) {
    iTermCheapAttributedString *cheapString = [iTermCheapAttributedString castFrom:string];
    if (cheapString) {
        NSString *characters = [NSString stringWithCharacters:cheapString.characters
                                                       length:cheapString.length];
        return [NSAttributedString attributedStringWithString:characters
                                                   attributes:cheapString.attributes];
    }
    return [NSAttributedString castFrom:string];
}

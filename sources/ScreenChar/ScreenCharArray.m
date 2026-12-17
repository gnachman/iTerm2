//
//  ScreenCharArray.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/18/21.
//

#import "ScreenCharArray.h"
#import "DebugLogging.h"
#import "NSDictionary+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSMutableData+iTerm.h"
#import "iTerm2SharedARC-Swift.h"

static NSString *const ScreenCharArrayKeyData = @"data";
static NSString *const ScreenCharArrayKeyEOL = @"eol";
static NSString *const ScreenCharArrayKeyMetadata = @"metadata";
static NSString *const ScreenCharArrayKeyContinuation = @"continuation";
static NSString *const ScreenCharArrayKeyBidiInfo = @"bidi";

@implementation ScreenCharArray {
@protected
    BOOL _shouldFreeOnRelease;
    screen_char_t _placeholder;
    size_t _offset;

    // If initialized with data, hold a reference to it to preserve ownership.
    NSData *_data;
    const screen_char_t *_line;
    int _length;
    iTermImmutableMetadata _metadata;
    int _eol;
    screen_char_t _continuation;
    iTermBidiDisplayInfo *_bidiInfo;
}

@synthesize line = _line;
@synthesize length = _length;
@synthesize eol = _eol;
@synthesize bidiInfo = _bidiInfo;

+ (instancetype)emptyLineOfLength:(int)length {
    NSMutableData *data = [NSMutableData data];
    data.length = length * sizeof(screen_char_t);
    return [[self alloc] initWithData:data
                             metadata:iTermImmutableMetadataDefault()
                         continuation:(screen_char_t){.code = EOL_HARD}];
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (self) {
        NSArray *metadataArray = dictionary[ScreenCharArrayKeyMetadata];
        NSData *screenCharData = dictionary[ScreenCharArrayKeyContinuation];
        if (screenCharData.length == sizeof(_continuation)) {
            memmove(&_continuation, screenCharData.bytes, sizeof(_continuation));
        } else {
            memset(&_continuation, 0, sizeof(_continuation));
        }
        iTermMetadata metadata;
        iTermMetadataInitFromArray(&metadata, metadataArray);
        screen_char_t placeholder = { 0 };
        self = [self initWithData:dictionary[ScreenCharArrayKeyData] ?: [NSData dataWithBytes:&placeholder length:sizeof(placeholder)]
                         metadata:iTermMetadataMakeImmutable(metadata)
                     continuation:_continuation];
        iTermMetadataRelease(metadata);
        _eol = [dictionary[ScreenCharArrayKeyEOL] intValue];
        _bidiInfo = [[iTermBidiDisplayInfo alloc] initWithDictionary:[NSDictionary castFrom:dictionary[ScreenCharArrayKeyBidiInfo]]];
    }
    return self;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _line = &_placeholder;
        _eol = EOL_HARD;
    }
    return self;
}

- (instancetype)initWithData:(NSData *)data
       includingContinuation:(BOOL)includingContinuation
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation
                    bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    self = [self initWithData:data includingContinuation:includingContinuation metadata:metadata continuation:continuation];
    if (self) {
        _bidiInfo = bidiInfo;
    }
    return self;
}

// This keeps a raw pointer to data.bytes so don't modify data's length after this.
- (instancetype)initWithData:(NSData *)data
       includingContinuation:(BOOL)includingContinuation
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation {
    assert(data != nil);
    assert(data.bytes != nil);
    self = [super init];
    if (self) {
        _line = data.bytes;
        _length = data.length / sizeof(screen_char_t);
        if (includingContinuation) {
            _length -= 1;
        }
        assert((includingContinuation ? (_length + 1) : _length) * sizeof(screen_char_t) == data.length);
        _data = data;
        _metadata = metadata;
        iTermImmutableMetadataRetain(metadata);
        _continuation = continuation;
        _eol = continuation.code;
    }
    return self;
}

- (instancetype)initWithData:(NSData *)data
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation {
    return [self initWithData:data includingContinuation:NO metadata:metadata continuation:continuation];
}

- (instancetype)initWithCopyOfLine:(const screen_char_t *)line
                            length:(int)length
                      continuation:(screen_char_t)continuation
                          bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    screen_char_t *copy = malloc(sizeof(*line) * length);
    memmove(copy, line, sizeof(*line) * length);
    self = [self initWithLine:copy length:length continuation:continuation];
    if (self) {
        _shouldFreeOnRelease = YES;
        _bidiInfo = bidiInfo;
    }
    return self;
}

- (instancetype)initWithCopyOfLine:(const screen_char_t *)line
                            length:(int)length
                          metadata:(iTermImmutableMetadata)metadata
                      continuation:(screen_char_t)continuation
                          bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    screen_char_t *copy = malloc(sizeof(*line) * length);
    memmove(copy, line, sizeof(*line) * length);
    self = [self initWithLine:copy length:length continuation:continuation];
    if (self) {
        _shouldFreeOnRelease = YES;
        _bidiInfo = bidiInfo;
        _metadata = metadata;
        iTermImmutableMetadataRetain(metadata);
    }
    return self;
}

- (instancetype)initWithCopyOfLine:(const screen_char_t *)line
                            length:(int)length
                      continuation:(screen_char_t)continuation {
    return [self initWithCopyOfLine:line length:length continuation:continuation bidiInfo:nil];
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      length:(int)length
                continuation:(screen_char_t)continuation {
    return [self initWithLine:line
                       length:length
                     metadata:iTermImmutableMetadataDefault()
                 continuation:continuation];
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      length:(int)length
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation {
    assert(line != nil);
    self = [super init];
    if (self) {
        _line = line;
        _length = MAX(0, length);
        _continuation = continuation;
        _metadata = metadata;
        iTermImmutableMetadataRetain(_metadata);
        _eol = continuation.code;
    }
    return self;
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      length:(int)length
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation
                    bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    self = [self initWithLine:line length:length metadata:metadata continuation:continuation];
    if (self) {
        _bidiInfo = bidiInfo;
    }
    return self;
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      length:(int)length
                continuation:(screen_char_t)continuation
                        date:(NSDate *)date
          externalAttributes:(iTermExternalAttributeIndex *)eaIndex
                    rtlFound:(BOOL)rtlFound
                    bidiInfo:(iTermBidiDisplayInfo * _Nullable)bidiInfo {
    iTermMetadata metadata = {
        .timestamp = [date timeIntervalSinceReferenceDate],
        .externalAttributes = nil,
        .rtlFound = rtlFound,
        .lineAttribute = iTermLineAttributeSingleWidth
    };
    iTermMetadataSetExternalAttributes(&metadata, eaIndex);
    return [self initWithLine:line
                       length:length
                     metadata:iTermMetadataMakeImmutable(metadata)
                 continuation:continuation
                     bidiInfo:bidiInfo];
}

- (instancetype)initWithData:(NSData *)data
       includingContinuation:(BOOL)includingContinuation
                continuation:(screen_char_t)continuation
                        date:(NSDate *)date
          externalAttributes:(id<iTermExternalAttributeIndexReading> _Nullable)eaIndex
                    rtlFound:(BOOL)rtlFound
                    bidiInfo:(iTermBidiDisplayInfo * _Nullable)bidiInfo {
    iTermMetadata metadata = {
        .timestamp = [date timeIntervalSinceReferenceDate],
        .externalAttributes = nil,
        .rtlFound = rtlFound,
        .lineAttribute = iTermLineAttributeSingleWidth
    };
    iTermMetadataSetExternalAttributes(&metadata, (iTermExternalAttributeIndex *)eaIndex);
    return [self initWithData:data
        includingContinuation:includingContinuation
                     metadata:iTermMetadataMakeImmutable(metadata)
                 continuation:continuation
                     bidiInfo:bidiInfo];
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      length:(int)length
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation
               freeOnRelease:(BOOL)freeOnRelease {
    self = [self initWithLine:line length:length metadata:metadata continuation:continuation];
    if (self) {
        _shouldFreeOnRelease = freeOnRelease;
    }
    return self;
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      offset:(size_t)offset
                      length:(int)length
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation
               freeOnRelease:(BOOL)freeOnRelease {
    self = [self initWithLine:line + offset
                       length:length
                     metadata:metadata
                 continuation:continuation
                freeOnRelease:freeOnRelease];
    if (self) {
        _offset = offset;
    }
    return self;
}

- (instancetype)initWithLine:(const screen_char_t *)line
                      offset:(size_t)offset
                      length:(int)length
                    metadata:(iTermImmutableMetadata)metadata
                continuation:(screen_char_t)continuation
                    bidiInfo:(iTermBidiDisplayInfo * _Nullable)bidiInfo
               freeOnRelease:(BOOL)freeOnRelease {
    self = [self initWithLine:line + offset
                       length:length
                     metadata:metadata
                 continuation:continuation
                freeOnRelease:freeOnRelease];
    if (self) {
        _offset = offset;
        _bidiInfo = bidiInfo;
    }
    return self;
}

- (void)dealloc {
    if (_shouldFreeOnRelease) {
        free((void *)(_line - _offset));
        memset(&_line, 0, sizeof(_line));
    }
    iTermImmutableMetadataRelease(_metadata);
}

- (NSString *)description {
    if (_metadata.externalAttributes) {
        return [NSString stringWithFormat:@"<%@: %p value=\"%@\" eol=%@ ea=%@>",
                NSStringFromClass([self class]), self, ScreenCharArrayToStringDebug(_line, _length), @(self.eol), iTermImmutableMetadataGetExternalAttributesIndex(_metadata)];
    } else {
        return [NSString stringWithFormat:@"<%@: %p value=\"%@\" eol=%@>",
                NSStringFromClass([self class]), self, ScreenCharArrayToStringDebug(_line, _length), @(self.eol)];
    }
}

- (iTermExternalAttributeIndex *)eaIndex {
    return iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
}

- (NSData *)data {
    [self makeSafe];
    return _data;
}

- (NSString *)stringValue {
    NSMutableString *result = [NSMutableString string];
    const screen_char_t *line = self.line;
    for (int i = 0; i < self.length; i++) {
        const screen_char_t c = line[i];
        if (c.image) {
            continue;
        }
        if (!c.complexChar) {
            if (c.code >= ITERM2_PRIVATE_BEGIN && c.code <= ITERM2_PRIVATE_END) {
                continue;
            }
            if (!c.code) {
                // Stop on the first null.
                break;
            }
            [result appendCharacter:c.code];
            continue;
        }
        [result appendString:ScreenCharToStr(&c) ?: @""];
    }
    return result;
}

- (NSString *)stringValueIncludingEmbeddedNulls {
    NSMutableString *result = [NSMutableString string];
    const screen_char_t *line = self.line;
    const int usedLength = [self lengthExcludingTrailingNulls];
    for (int i = 0; i < usedLength; i++) {
        const screen_char_t c = line[i];
        if (c.image) {
            continue;
        }
        if (!c.complexChar) {
            if (c.code >= ITERM2_PRIVATE_BEGIN && c.code <= ITERM2_PRIVATE_END) {
                continue;
            }
            [result appendCharacter:c.code];
            continue;
        }
        [result appendString:ScreenCharToStr(&c) ?: @""];
    }
    return result;
}

- (NSString *)debugStringValue {
    NSString *eol;
    switch (self.eol) {
        case EOL_HARD:
            eol = @"[hard eol]";
            break;
        case EOL_DWC:
            eol = @"[dwc eol]";
            break;
        case EOL_SOFT:
            eol = @"[soft eol]";
            break;
        default:
            eol = @"[unknown eol]";
            break;
    }
    return [self.stringValue stringByAppendingString:eol];
}

- (NSString *)stringValueIncludingNewline {
    NSString *base = self.stringValue;
    if (self.eol == EOL_HARD) {
        return [base stringByAppendingString:@"\n"];
    }
    return base;
}

- (NSAttributedString *)attributedStringValueWithAttributeProvider:(NSDictionary *(^)(screen_char_t, iTermExternalAttribute *, const iTermImmutableMetadata *))attributeProvider {
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    const screen_char_t *line = self.line;
    id<iTermExternalAttributeIndexReading> eaindex = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    for (int i = 0; i < self.length; i++) {
        const screen_char_t c = line[i];
        if (c.image) {
            continue;
        }
        NSString *string = nil;
        if (!c.complexChar) {
            if (c.code >= ITERM2_PRIVATE_BEGIN && c.code <= ITERM2_PRIVATE_END) {
                continue;
            }
            if (!c.code) {
                // Stop on the first null.
                break;
            }
            string = [NSString stringWithLongCharacter:c.code];
        } else {
            string = ScreenCharToStr(&c);
        }
        [result iterm_appendString:string
                    withAttributes:attributeProvider(c, eaindex[i], &_metadata)];
    }
    return result;
}

- (BOOL)isEqual:(id)object {
    ScreenCharArray *other = [ScreenCharArray castFrom:object];
    return [self isEqualToScreenCharArray:other];
}

- (BOOL)hasEqualCharacterContents:(ScreenCharArray *)other {
    if (!other) {
        return NO;
    }
    if (_length != other->_length) {
        return NO;
    }
    for (int i = 0; i < _length; i++) {
        if (_line[i].image || other->_line[i].image) {
            return NO;
        }
        if (_line[i].code != other->_line[i].code ||
            _line[i].complexChar != other->_line[i].complexChar) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)isDECDHLDuplicateOf:(ScreenCharArray *)previous {
    return (previous != nil &&
            _metadata.lineAttribute == iTermLineAttributeDoubleHeightBottom &&
            previous->_metadata.lineAttribute == iTermLineAttributeDoubleHeightTop &&
            [self hasEqualCharacterContents:previous]);
}

- (BOOL)isEqualToScreenCharArray:(ScreenCharArray *)other {
    if (!other) {
        return NO;
    }
    if (_length != other->_length) {
        return NO;
    }
    if (_eol != other->_eol) {
        return NO;
    }
    if (memcmp(&_continuation, &other->_continuation, sizeof(_continuation))) {
        return NO;
    }
    if ((_line != other->_line && memcmp(_line, other->_line, _length * sizeof(screen_char_t)))) {
        return NO;
    }
    if (![NSObject object:_bidiInfo isEqualToObject:other->_bidiInfo]) {
        return NO;
    }
    return YES;
}

- (NSString *)debugDescription {
    NSString *content = ScreenCharArrayToStringDebug(_line, _length);
    switch (_eol) {
        case EOL_HARD:
            return [content stringByAppendingString:@" [hard eol]"];
        case EOL_SOFT:
            return [content stringByAppendingString:@" [soft eol]"];
        case EOL_DWC:
            return [content stringByAppendingString:@" [dwc eol]"];
    }
    return content;
}

- (instancetype)clone {
    return [self copy];
}

- (int)numberOfTrailingEmptyCells {
    return [self numberOfTrailingEmptyCellsWhereSpaceIsEmpty:NO];
}

- (int)numberOfTrailingEmptyCellsWhereSpaceIsEmpty:(BOOL)spaceIsEmpty {
    int count = 0;
    for (int j = _length - 1; j >= 0; j--) {
        if (_line[j].code == 0 && !_line[j].complexChar && !_line[j].image) {
            count += 1;
        } else if (spaceIsEmpty && _line[j].code == ' ' && !_line[j].complexChar && !_line[j].image) {
            count += 1;
        } else {
            break;
        }
    }
    return count;
}

- (int)numberOfLeadingEmptyCellsWhereSpaceIsEmpty:(BOOL)spaceIsEmpty {
    int count = 0;
    for (int j = 0; j < _length; j++) {
        if (_line[j].code == 0 && !_line[j].complexChar && !_line[j].image) {
            count += 1;
        } else if (spaceIsEmpty && _line[j].code == ' ' && !_line[j].complexChar && !_line[j].image) {
            count += 1;
        } else {
            break;
        }
    }
    return count;
}

- (BOOL)dataSizeMatchesLength {
    if (!_data) {
        return NO;
    }
    return _data.length == _length * sizeof(screen_char_t);
}

- (BOOL)hasValidAppendedContinuationMark {
    if ([self dataSizeMatchesLength]) {
        return NO;
    }
    if (_data.length < (_length + 1) * sizeof(screen_char_t)) {
        return NO;
    }
    if (memcmp(&_line[_length], &_continuation, sizeof(screen_char_t))) {
        return NO;
    }
    return YES;
}

- (nonnull id)mutableCopyWithZone:(nullable NSZone *)zone {
    return [[MutableScreenCharArray alloc] initWithCopyOfLine:self.line
                                                       length:self.length
                                                     metadata:self.metadata
                                                 continuation:self.continuation
                                                     bidiInfo:self.bidiInfo];
}

- (id)mutableCopy {
    return [self mutableCopyWithZone:nil];
}

- (MutableScreenCharArray *)mutableReplacement {
    MutableScreenCharArray *msca;
    if (self.data) {
        msca = [[MutableScreenCharArray alloc] initWithData:self.data
                                      includingContinuation:self.hasValidAppendedContinuationMark
                                                   metadata:self.metadata
                                               continuation:self.continuation
                                                   bidiInfo:self.bidiInfo];
        _data = nil;
    } else {
        msca = [[MutableScreenCharArray alloc] initWithLine:self.line
                                                     offset:0
                                                     length:self.length
                                                   metadata:self.metadata
                                               continuation:self.continuation
                                              freeOnRelease:_shouldFreeOnRelease];
        msca.bidiInfo = self.bidiInfo;
    }
    _line = NULL;
    _shouldFreeOnRelease = NO;
    return msca;
}

- (id)copyWithZone:(NSZone *)zone {
    ScreenCharArray *theCopy = [[ScreenCharArray alloc] initWithCopyOfLine:_line
                                                                    length:_length
                                                              continuation:_continuation
                                                                  bidiInfo:_bidiInfo];
    theCopy->_metadata = iTermImmutableMetadataCopy(_metadata);
    return theCopy;
}

- (NSDictionary *)dictionaryValue {
    return [@{
        ScreenCharArrayKeyData: [NSData dataWithBytes:self.line length:self.length * sizeof(screen_char_t)],
        ScreenCharArrayKeyEOL: @(_eol),
        ScreenCharArrayKeyMetadata: iTermImmutableMetadataEncodeToArray(_metadata),
        ScreenCharArrayKeyContinuation: [NSData dataWithBytes:&_continuation length:sizeof(_continuation)],
        ScreenCharArrayKeyBidiInfo: [_bidiInfo dictionaryValue] ?: [NSNull null]
    } dictionaryByRemovingNullValues];
}

- (ScreenCharArray *)subArrayToIndex:(int)i {
    if (i <= 0) {
        return [ScreenCharArray emptyLineOfLength:0];
    }
    if (self.length <= i) {
        return self;
    }
    // Back up over any DWC_RIGHT or DWL_SPACER at the split boundary.
    // On a double-width line, a DWC spans 4 cells: [char][DWL_SPACER][DWC_RIGHT][DWL_SPACER].
    // We must not split in the middle of that sequence.
    int adjusted = i;
    while (adjusted > 0 &&
           (ScreenCharIsDWC_RIGHT(self.line[adjusted]) || ScreenCharIsDWL_SPACER(self.line[adjusted]))) {
        adjusted--;
    }
    BOOL split = (adjusted < i);
    int numberToRemove = self.length - adjusted;
    MutableScreenCharArray *result = [[self screenCharArrayByRemovingLast:numberToRemove] mutableCopy];
    if (split) {
        result.eol = EOL_DWC;
    } else {
        result.eol = EOL_SOFT;
    }
    return result;
}

- (ScreenCharArray *)subArrayFromIndex:(int)i {
    return [self screenCharArrayByRemovingFirst:i];
}

- (MutableScreenCharArray *)mutableSubArrayWithRange:(NSRange)range {
    screen_char_t continuation = self.line[NSMaxRange(range) - 1];
    continuation.code = EOL_SOFT;
    continuation.complexChar = NO;
    continuation.image = NO;
    continuation.virtualPlaceholder = 0;
    return [[MutableScreenCharArray alloc] initWithCopyOfLine:self.line + range.location
                                                length:range.length
                                              metadata:[self subMetadataInRange:range]
                                          continuation:continuation
                                              bidiInfo:[_bidiInfo subInfoInRange:range]];
}

- (ScreenCharArray *)subArrayWithRange:(NSRange)range {
    if (range.location == 0 && range.length == self.length) {
        return self;
    }
    if (range.location == 0) {
        return [self subArrayToIndex:range.length];
    }
    if (NSMaxRange(range) == self.length) {
        return [self subArrayFromIndex:range.location];
    }
    if (self.length <= range.location || range.length == 0) {
        return [ScreenCharArray emptyLineOfLength:0];
    }
    return [[self mutableSubArrayWithRange:range] immutableReplacement];
}

- (ScreenCharArray *)screenCharArrayByRemovingFirst:(int)n {
    if (n >= self.length) {
        return [ScreenCharArray emptyLineOfLength:0];
    }
    return [[ScreenCharArray alloc] initWithCopyOfLine:self.line + n
                                                length:self.length - n
                                              metadata:[self subMetadataInRange:NSMakeRange(n, self.length - n)]
                                          continuation:self.continuation
                                              bidiInfo:[_bidiInfo subInfoInRange:NSMakeRange(n, self.length - n)]];
}

- (ScreenCharArray *)screenCharArrayByRemovingLast:(int)n {
    if (n <= 0) {
        return self;
    }
    if (n >= self.length) {
        return [ScreenCharArray emptyLineOfLength:0];
    }
    const NSRange range = NSMakeRange(0, self.length - n);
    return [[ScreenCharArray alloc] initWithCopyOfLine:self.line
                                                length:self.length - n
                                              metadata:[self subMetadataInRange:range]
                                          continuation:self.continuation
                                              bidiInfo:[_bidiInfo subInfoInRange:range]];
}

- (iTermImmutableMetadata)subMetadataInRange:(NSRange)range {
    id<iTermExternalAttributeIndexReading> original = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    if (!original) {
        return _metadata;
    }
    iTermMetadata result = {
        .timestamp = _metadata.timestamp,
        .externalAttributes = nil,
        .rtlFound = _metadata.rtlFound,
        .lineAttribute = _metadata.lineAttribute,
        .bidiDirection = _metadata.bidiDirection,
        .imageFound = _metadata.imageFound,
    };
    iTermExternalAttributeIndex *modified = [original subAttributesInRange:range];
    iTermMetadataSetExternalAttributes(&result, modified);
    return iTermMetadataMakeImmutable(result);
}

- (ScreenCharArray *)screenCharArrayByAppendingScreenCharArray:(ScreenCharArray *)other {
    const size_t combinedLength = (_length + other.length);
    screen_char_t *copy = malloc(sizeof(screen_char_t) * combinedLength);
    memmove(copy, _line, sizeof(*_line) * _length);
    memmove(copy + _length, other.line, sizeof(*_line) * other.length);
    id<iTermExternalAttributeIndexReading> originalIndex = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    id<iTermExternalAttributeIndexReading> appendage = iTermImmutableMetadataGetExternalAttributesIndex(other->_metadata);
    iTermExternalAttributeIndex *eaIndex =
    [iTermExternalAttributeIndex concatenationOf:originalIndex
                                          length:_length
                                            with:appendage
                                          length:other->_length];
    iTermMetadata combined;
    iTermMetadataInit(&combined,
                      _metadata.timestamp,
                      other->_metadata.rtlFound,
                      eaIndex,
                      _metadata.lineAttribute);
    combined.bidiDirection = (_metadata.bidiDirection != iTermBidiDirectionDefault) ? _metadata.bidiDirection : other->_metadata.bidiDirection;
    combined.imageFound = _metadata.imageFound || other->_metadata.imageFound;
    ScreenCharArray *result = [[ScreenCharArray alloc] initWithLine:copy
                                                             length:combinedLength
                                                           metadata:iTermMetadataMakeImmutable(combined)
                                                       continuation:other.continuation
                                                           bidiInfo:nil];
    iTermMetadataRelease(combined);
    if (result) {
        result->_shouldFreeOnRelease = YES;
    }
    return result;
}

- (ScreenCharArray *)screenCharArrayByRemovingTrailingNullsAndHardNewline {
    ScreenCharArray *result = [self copy];
    [result makeEndingSoft];
    return result;
}

// Internal-only API for mutation. The public API is immutable.
- (void)makeEndingSoft {
    while (_length > 0 && ScreenCharIsNull(_line[_length - 1])) {
        _length -= 1;
    }
    memset(&_continuation, 0, sizeof(_continuation));
    _continuation.code = EOL_SOFT;
    _eol = EOL_SOFT;
    _bidiInfo = nil;
}

- (ScreenCharArray *)inWindow:(VT100GridRange)window {
    const screen_char_t *theLine = self.line;
    int offset = 0;
    int maxLength = self.length;
    if (window.length > 0) {
        offset = window.location;
        maxLength = window.length;
    }
    if (offset == 0 && maxLength >= self.length) {
        return self;
    }
    const int newLength = MIN(maxLength, self.length);
    return [[ScreenCharArray alloc] initWithLine:theLine + offset
                                          length:newLength
                                        metadata:self.metadata
                                    continuation:self.continuation
                                        bidiInfo:[_bidiInfo subInfoInRange:NSMakeRange(offset, newLength)
                                                             paddedToWidth:maxLength]];
}

- (ScreenCharArray *)paddedToLength:(int)length eligibleForDWC:(BOOL)eligibleForDWC {
    if (self.length == length || length < 0) {
        return self;
    }
    NSMutableData *data = [NSMutableData dataWithLength:sizeof(screen_char_t) * (length + 1)];
    screen_char_t *buffer = (screen_char_t *)data.mutableBytes;
    memmove(buffer, self.line, MIN(length, self.length) * sizeof(screen_char_t));

    // Copy continuation to added section if needed so the padding carries its colors and
    // attributes. The continuation's code is the EOL type rather than a character (and
    // EOL_SOFT happens to equal DWC_SKIP), so the padding cells get a null code: otherwise
    // they would read as private-use characters and the DWC_SKIP check below never fires.
    screen_char_t continuation = self.continuation;
    screen_char_t zero = { 0 };
    if (memcmp(&continuation, &zero, sizeof(continuation))) {
        screen_char_t padding = continuation;
        padding.code = 0;
        for (int i = self.length; i < length; i++) {
            buffer[i] = padding;
        }
    }
    unichar eol = self.eol;
    if (eol == EOL_SOFT &&
        buffer[length - 1].code == 0 &&
        eligibleForDWC) {
        // The last line in the scrollback buffer is actually a split DWC
        // if the first char on the screen is double-width and the buffer is soft-wrapped without
        // a last char.
        // Normally LineBuffer does this for you, but it can't if you're asking for the last line
        // in the line buffer since it won't know about the DWC that got wrapped into VT100Grid.
        eol = EOL_DWC;
    }
    if (eol == EOL_DWC) {
        ScreenCharSetDWC_SKIP(&buffer[length - 1]);
    }
    continuation.code = eol;
    memmove(&buffer[length], &continuation, sizeof(screen_char_t));
    return [[ScreenCharArray alloc] initWithData:data
                           includingContinuation:YES
                                        metadata:self.metadata
                                    continuation:continuation
                                        bidiInfo:_bidiInfo];
}

// Cells outside the line are ignored. Writing them would corrupt the heap.
- (ScreenCharArray *)copyByZeroingRange:(NSRange)range {
    ScreenCharArray *theCopy = [self copy];
    screen_char_t *line = (screen_char_t *)theCopy->_line;
    const NSUInteger length = MAX(0, theCopy->_length);
    if (NSMaxRange(range) > length) {
        RLog(@"copyByZeroingRange: range %@ extends past line of length %@", NSStringFromRange(range), @(length));
    }
    const NSUInteger start = MIN(range.location, length);
    const NSUInteger end = MIN(NSMaxRange(range), length);
    for (NSUInteger i = start; i < end; i++) {
        line[i] = (screen_char_t){ 0 };
    }
    theCopy->_bidiInfo = nil;
    return theCopy;
}

// Cells outside the line are ignored. Writing them would corrupt the heap.
- (ScreenCharArray *)copyByZeroingVisibleRange:(NSRange)range {
    if (!_bidiInfo) {
        return [self copyByZeroingRange:range];
    }

    ScreenCharArray *theCopy = [self copy];
    screen_char_t *line = (screen_char_t *)theCopy->_line;
    const int length = theCopy->_length;
    if (NSMaxRange(range) > (NSUInteger)MAX(0, length)) {
        RLog(@"copyByZeroingVisibleRange: range %@ extends past line of length %@", NSStringFromRange(range), @(length));
    }
    for (NSInteger visualIndex = 0; visualIndex < range.length; visualIndex++) {
        const int logicalIndex = [_bidiInfo logicalForVisual:range.location + visualIndex];
        if (logicalIndex < 0 || logicalIndex >= length) {
            continue;
        }
        line[logicalIndex] = (screen_char_t){ 0 };
    }
    theCopy->_bidiInfo = _bidiInfo;
    return theCopy;
}

- (ScreenCharArray *)paddedOrTruncatedToLength:(NSUInteger)newLength {
    if (newLength == self.length) {
        return self;
    }
    if (newLength < self.length) {
        return [[ScreenCharArray alloc] initWithCopyOfLine:self.line
                                                    length:newLength
                                              continuation:self.continuation
                                                  bidiInfo:[_bidiInfo subInfoInRange:NSMakeRange(0, newLength)
                                                                       paddedToWidth:newLength]];
    }
    return [self paddedToLength:newLength eligibleForDWC:NO];
}

- (ScreenCharArray *)paddedToAtLeastLength:(NSUInteger)newLength {
    if (newLength <= self.length) {
        return self;
    }
    return [self paddedToLength:newLength eligibleForDWC:NO];
}

- (NSMutableData *)mutableLineData {
    return [[NSMutableData alloc] initWithBytes:self.line length:sizeof(screen_char_t) * self.length];
}

- (ScreenCharArray *)screenCharArrayBySettingCharacterAtIndex:(int)i
                                                           to:(screen_char_t)c {
    assert(i >= 0);
    assert(i < self.length);

    NSMutableData *temp = [self mutableLineData];
    screen_char_t *line = (screen_char_t *)temp.mutableBytes;
    line[i] = c;
    return [[ScreenCharArray alloc] initWithData:temp metadata:self.metadata continuation:self.continuation];
}

- (void)makeSafe {
    if (_data != nil) {
        assert(_line != nil);
        return;
    }
    NSMutableData *mutableData = [[NSMutableData alloc] initWithLength:(_length + 1) * sizeof(screen_char_t)];
    screen_char_t *screenChars = (screen_char_t *)mutableData.mutableBytes;
    memmove((void *)screenChars, _line, _length * sizeof(screen_char_t));
    _data = mutableData;
    const screen_char_t eol = self.continuation;
    memmove(&screenChars[_length], &eol, sizeof(eol));
    _line = _data.bytes;
    _shouldFreeOnRelease = NO;
    assert(_line != nil);
}

const BOOL ScreenCharIsNullOrWhitespace(const screen_char_t c) {
    if (ScreenCharIsNull(c)) {
        return YES;
    }
    if (c.image) {
        return NO;
    }
    if (!c.complexChar && c.code == TAB_FILLER) {
        return YES;
    }
    NSString *s = ScreenCharToStr(&c);;
    return [s rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
}

- (NSInteger)lengthExcludingTrailingWhitespaceAndNulls {
    NSInteger length = self.length;
    const screen_char_t *line = self.line;
    while (length > 0 && ScreenCharIsNullOrWhitespace(line[length - 1])) {
        length -= 1;
    }
    return length;
}

- (NSInteger)lengthExcludingTrailingNulls {
    NSInteger length = self.length;
    const screen_char_t *line = self.line;
    while (length > 0 && ScreenCharIsNull(line[length - 1])) {
        length -= 1;
    }
    return length;
}

@end

@implementation MutableScreenCharArray

@dynamic continuation;
@dynamic eol;
@dynamic bidiInfo;

- (ScreenCharArray *)immutableReplacement {
    ScreenCharArray *sca;
    if (self.data) {
        sca = [[ScreenCharArray alloc] initWithData:self.data
                              includingContinuation:self.hasValidAppendedContinuationMark
                                           metadata:self.metadata
                                       continuation:self.continuation
                                           bidiInfo:self.bidiInfo];
        _data = nil;
    } else {
        sca = [[ScreenCharArray alloc] initWithLine:self.line
                                             offset:0
                                             length:self.length
                                           metadata:self.metadata
                                       continuation:self.continuation
                                           bidiInfo:self.bidiInfo
                                      freeOnRelease:_shouldFreeOnRelease];
    }
    _line = NULL;
    _shouldFreeOnRelease = NO;
    return sca;
}

- (void)setLine:(const screen_char_t *)newLine shouldFreeOnRelease:(BOOL)shouldFreeOnRelease {
    if (_shouldFreeOnRelease) {
        free((void *)_line);
    }
    _line = newLine;
    _shouldFreeOnRelease = shouldFreeOnRelease;
}

- (void)setContinuation:(screen_char_t)continuation {
    _continuation = continuation;
    _eol = continuation.code;
}

- (screen_char_t *)mutableLine {
    return (screen_char_t *)_line;
}

- (void)setExternalAttributesIndex:(iTermExternalAttributeIndex *)eaIndex {
    iTermMetadata temp = iTermImmutableMetadataMutableCopy(_metadata);
    iTermMetadataSetExternalAttributes(&temp, eaIndex);
    iTermImmutableMetadataRelease(_metadata);
    _metadata = iTermMetadataMakeImmutable(temp);
}

- (void)appendScreenCharArray:(ScreenCharArray *)sca {
    iTermMetadata metadata = iTermImmutableMetadataMutableCopy(_metadata);
    iTermImmutableMetadataRelease(_metadata);
    iTermMetadataAppend(&metadata, self.length, &sca->_metadata, sca.length);
    _metadata = iTermMetadataMakeImmutable(metadata);

    NSMutableData *data = [NSMutableData dataWithLength:(self.length + sca.length + 1) * sizeof(screen_char_t)];
    memmove(data.mutableBytes, _line, self.length * sizeof(screen_char_t));
    memmove(((screen_char_t *)data.mutableBytes) + self.length, sca.line, sca.length * sizeof(screen_char_t));
    _data = data;
    [self setLine:(const screen_char_t *)data.bytes shouldFreeOnRelease:NO];
    _length += sca.length;
    _continuation = sca.continuation;
    _eol = sca.continuation.code;
}

- (void)ensureContinuationMarkAppended {
    if (_data.length >= (_length + 1) * sizeof(screen_char_t)) {
        screen_char_t *line = [self mutableLine];
        line[_length] = _continuation;
    } else {
        NSData *temp = [NSData dataWithBytesNoCopy:(void *)_line
                                            length:_length * sizeof(screen_char_t) freeWhenDone:NO];
        _data = [temp dataByAppending:[NSData dataWithBytesNoCopy:&_continuation
                                                            length:sizeof(_continuation)
                                                      freeWhenDone:NO]];
        [self setLine:(const screen_char_t *)_line shouldFreeOnRelease:NO];
    }
}

- (void)ensureContinuationMarkNotAppended {
    if ([self dataSizeMatchesLength]) {
        return;
    }
    _data = [_data subdataWithRange:NSMakeRange(0, _length * sizeof(screen_char_t))];
    [self setLine:(const screen_char_t *)_line shouldFreeOnRelease:NO];
}

- (void)appendString:(NSString *)string style:(screen_char_t)c continuation:(screen_char_t)continuation {
    // Allocate double the space because they could all be double-width characters.
    NSMutableData *storage = [NSMutableData dataWithLength:string.length * 2 * sizeof(screen_char_t)];
    int length = string.length;
    StringToScreenChars(string,
                        (screen_char_t *)storage.mutableBytes,
                        c,
                        c,
                        &length,
                        NO,
                        NULL,
                        NULL,
                        iTermUnicodeNormalizationNone,
                        9,
                        NO,
                        iTermDefaultJoinCrossCellSpacingMarks(),
                        NULL);
    ScreenCharArray *temp = [[ScreenCharArray alloc] initWithLine:(screen_char_t *)storage.mutableBytes
                                                          length:length
                                                    continuation:continuation];
    [self appendScreenCharArray:temp];
}

- (void)setBackground:(screen_char_t)bg inRange:(NSRange)range {
    screen_char_t *line = self.mutableLine;
    for (NSInteger i = range.location; i < range.location + range.length; i++) {
        CopyBackgroundColor(line + i, bg);
    }
}

- (void)setForeground:(screen_char_t)bg inRange:(NSRange)range {
    screen_char_t *line = self.mutableLine;
    for (NSInteger i = range.location; i < range.location + range.length; i++) {
        CopyForegroundColor(line + i, bg);
    }
}

- (void)appendString:(NSString *)string fg:(screen_char_t)fg bg:(screen_char_t)bg {
    NSMutableData *storage = [NSMutableData dataWithLength:sizeof(screen_char_t) * string.length * 3];
    int len = 0;
    StringToScreenChars(string, (screen_char_t *)storage.mutableBytes, fg, bg, &len, NO, NULL, NULL, iTermUnicodeNormalizationNone, 9, NO, iTermDefaultJoinCrossCellSpacingMarks(), NULL);
    ScreenCharArray *array = [[ScreenCharArray alloc] initWithLine:(screen_char_t *)storage.mutableBytes
    length:len continuation:_continuation];
    [self appendScreenCharArray:array];
}

- (void)setEol:(int)eol {
    _continuation.code = eol;
    _eol = eol;
}

- (void)setMutableLine:(screen_char_t * _Nonnull)mutableLine {
    _line = mutableLine;
}

- (void)setBidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    _bidiInfo = bidiInfo;
}

- (void)deleteRange:(NSRange)range {
    if (range.length == 0) {
        return;
    }
    screen_char_t *line = self.mutableLine;
    memmove(line + range.location,
            line + NSMaxRange(range),
            (self.length - NSMaxRange(range)) * sizeof(screen_char_t));
    _length -= range.length;

    iTermExternalAttributeIndex *eaIndex = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    if (!eaIndex) {
        return;
    }
    [eaIndex deleteRange:range];
    _bidiInfo = nil;
}

- (void)setCharacter:(screen_char_t)c inRange:(NSRange)range {
    screen_char_t *line = [self mutableLine];
    for (int i = 0; i < range.length; i++) {
        line[i + range.location] = c;
    }
}

- (void)insert:(ScreenCharArray *)sca atIndex:(int)index {
    NSMutableData *data = [NSMutableData uninitializedDataWithLength:sizeof(screen_char_t) * (_length + sca.length)];
    int offset = 0;
    int count = index * sizeof(screen_char_t);
    const int finalOffset = index;
    memmove(data.mutableBytes, _line, count);
    offset += count;
    count = sca.length * sizeof(screen_char_t);
    memmove(data.mutableBytes + offset, sca.line, count);
    offset += count;
    count = (_length - index) * sizeof(screen_char_t);
    memmove(data.mutableBytes + offset, _line + finalOffset, count);
    ITAssertWithMessage(data.length >= finalOffset * sizeof(screen_char_t) + count, @"Data too small");

    _data = data;
    [self setLine:(const screen_char_t *)_data.bytes shouldFreeOnRelease:NO];
    _length += sca.length;
    _shouldFreeOnRelease = NO;

    iTermExternalAttributeIndex *eaIndex = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    if (!eaIndex) {
        if (!sca.eaIndex) {
            return;
        }
        eaIndex = [self eaIndexCreatingIfNeeded];
    }
    [eaIndex insertFrom:sca.eaIndex
            sourceRange:NSMakeRange(0, sca.length)
                atIndex:index];
}

- (void)setMetadata:(iTermMetadata)metadata {
    iTermImmutableMetadataRelease(_metadata);
    iTermMetadataRetain(metadata);
    _metadata = iTermMetadataMakeImmutable(metadata);
}

- (iTermExternalAttributeIndex *)eaIndexCreatingIfNeeded {
    iTermExternalAttributeIndex *eaIndex = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    if (eaIndex) {
        return eaIndex;
    }
    eaIndex = [[iTermExternalAttributeIndex alloc] init];
    [self setExternalAttributesIndex:eaIndex];
    return eaIndex;
}

- (void)copyRange:(NSRange)sourceRange
              from:(ScreenCharArray *)source
 destinationIndex:(int)destinationIndex {
    if (sourceRange.length == 0) {
        return;
    }
    ITAssertWithMessage(destinationIndex >= 0 && destinationIndex + sourceRange.length <= _length,
                        @"copyRange:destinationIndex out of bounds");

    // Copy raw screen_char_t data
    screen_char_t *line = [self mutableLine];
    memmove(line + destinationIndex,
            source.line + sourceRange.location,
            sourceRange.length * sizeof(screen_char_t));

    // Copy or clear external-attribute entries
    iTermExternalAttributeIndex *srcEA  = [source eaIndex];
    iTermExternalAttributeIndex *destEA = iTermImmutableMetadataGetExternalAttributesIndex(_metadata);
    if (srcEA) {
        if (!destEA) {
            destEA = [self eaIndexCreatingIfNeeded];
        }
        [destEA copyFrom:srcEA
                 source:sourceRange.location
             destination:destinationIndex
                    count:sourceRange.length];
    } else if (destEA) {
        [destEA eraseInRange:VT100GridRangeMake(destinationIndex, sourceRange.length)];
    }
    _bidiInfo = nil;
    if (destinationIndex + sourceRange.length == self.length) {
        _continuation = source.continuation;
        self.eol = source.eol;
    }
}

@end

@implementation ScreenCharRope

- (instancetype)initWithScreenCharArrays:(NSArray<ScreenCharArray *> *)scas {
    self = [super init];
    if (self) {
        _scas = [scas copy];
    }
    return self;
}

- (MutableScreenCharArray *)joined {
    MutableScreenCharArray *result = [[MutableScreenCharArray alloc] init];
    for (ScreenCharArray *sca in self.scas) {
        [result appendScreenCharArray:sca];
    }
    return result;
}

@end

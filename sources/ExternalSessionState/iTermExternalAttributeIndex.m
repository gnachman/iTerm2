//
//  iTermExternalAttributeIndex.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/17/21.
//

#import "iTermExternalAttributeIndex.h"

#import <os/lock.h>
#import "iTerm2SharedARC-Swift.h"
#import "iTermURLStore.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSMutableData+iTerm.h"
#import "NSStringITerm.h"
#import "ScreenChar.h"

NSString *const iTermExternalAttributeBlockIDDelimiter = @"\uf8ff";

@implementation iTermExternalAttributeIndex {
    NSMutableDictionary<NSNumber *, iTermExternalAttribute *> *_attributes;
    NSInteger _offset;  // Add this to externally visible indexes to get keys into _attributes.
}

+ (instancetype)withDictionary:(NSDictionary *)dictionary {
    return [[self alloc] initWithDictionary:dictionary];
}

- (instancetype)initWithAttributeDictionary:(NSDictionary<NSNumber *, iTermExternalAttribute *> *)attributes {
    self = [super init];
    if (self) {
        _attributes = [attributes copy];
    }
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    if (!dictionary.count) {
        return nil;
    }
    iTermUniformExternalAttributes *uniform = [[iTermUniformExternalAttributes alloc] initWithDictionary:dictionary];
    if (uniform) {
        return uniform;
    }
    self = [self init];
    if (self) {
        [dictionary enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
            // Keys are strings, but saves from older versions have NSNumber keys.
            NSInteger column;
            if ([key isKindOfClass:[NSNumber class]]) {
                column = [key integerValue];
            } else if ([key isKindOfClass:[NSString class]] && [key it_isNumeric]) {
                column = [key integerValue];
            } else {
                return;
            }
            NSDictionary *dict = [[NSDictionary castFrom:obj] dictionaryByRemovingNullValues];
            if (!dict) {
                return;
            }
            iTermExternalAttribute *attr = [[iTermExternalAttribute alloc] initWithDictionary:dict];
            [self setAttributes:attr at:(int)column count:1];
        }];
    }
    return self;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _attributes = [NSMutableDictionary dictionary];
    }
    return self;
}

+ (instancetype)fromData:(NSData *)data {
    iTermExternalAttributeIndex *eaIndex = [[iTermExternalAttributeIndex alloc] init];
    iTermTLVDecoder *decoder = [[iTermTLVDecoder alloc] initWithData:data];
    while (!decoder.finished) {
        NSRange range;
        if (![decoder decodeRange:&range]) {
            return nil;
        }
        NSData *data = [decoder decodeData];
        if (!data) {
            return nil;
        }
        iTermExternalAttribute *attr = [iTermExternalAttribute fromData:data];
        [eaIndex setAttributes:attr at:range.location count:range.length];
    }
    return eaIndex;
}

- (NSData *)encodedRange:(NSRange)range {
    return [NSData dataWithBytes:&range length:sizeof(range)];
}

- (NSData *)data {
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    [self enumerateValuesInRange:NSMakeRange(0, NSUIntegerMax) block:^(NSRange range, iTermExternalAttribute *attr) {
        [encoder encodeRange:range];
        [encoder encodeData:[attr data]];
    }];
    return encoder.data;
}

- (NSDictionary *)attributes {
    return _attributes;
}

- (NSInteger)offset {
    return _offset;
}

- (NSDictionary *)dictionaryValue {
    // TODO: Consider runlength encoding this to save space, e.g. for long hyperlinks
    // Use string keys because property lists, as used by window arrangements saved to a file,
    // forbid NSNumber keys.
    NSMutableDictionary<NSString *, NSDictionary *> *result = [NSMutableDictionary dictionary];
    [_attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, iTermExternalAttribute *attribute, BOOL *stop) {
        result[key.stringValue] = attribute.dictionaryValue;
    }];
    return result;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p %@>", NSStringFromClass([self class]), self, [self shortDescriptionWithLength:[self largestKey] + 1]];
}

- (NSUInteger)largestKey {
    NSNumber *key = [_attributes.allKeys maxWithComparator:^(NSNumber *lhs, NSNumber *rhs) {
        return [lhs compare:rhs];
    }];
    return [key unsignedIntegerValue];
}

- (NSString *)shortDescriptionWithLength:(int)length {
    NSMutableArray<NSString *> *array = [NSMutableArray array];
    [self enumerateValuesInRange:NSMakeRange(0, length) block:^(NSRange range, iTermExternalAttribute *attr) {
        [array addObject:[NSString stringWithFormat:@"%@=%@", NSStringFromRange(range), [attr description]]];
    }];
    return [array componentsJoinedByString:@","];
}

- (void)enumerateValuesInRange:(NSRange)range block:(void (^NS_NOESCAPE)(NSRange, iTermExternalAttribute * _Nonnull))block {
    __block NSNumber *startOfRunKey = nil;
    __block NSNumber *endOfRunKey = nil;
    void (^emit)(void) = ^{
        assert(startOfRunKey);
        assert(endOfRunKey);
        assert(self[startOfRunKey.unsignedIntegerValue]);
        assert(endOfRunKey.unsignedIntegerValue >= startOfRunKey.unsignedIntegerValue);
        block(NSMakeRange(startOfRunKey.unsignedIntegerValue,
                          endOfRunKey.unsignedIntegerValue - startOfRunKey.unsignedIntegerValue + 1),
              self[startOfRunKey.unsignedIntegerValue]);
    };
    void (^accumulate)(NSNumber *) = ^(NSNumber *key) {
        assert(key);
        if (!startOfRunKey) {
            // Start of first run.
            startOfRunKey = key;
            endOfRunKey = key;
            return;
        }
        if (key.unsignedIntegerValue == endOfRunKey.unsignedIntegerValue + 1 &&
            [self[startOfRunKey.unsignedIntegerValue] isEqualToExternalAttribute:self[key.unsignedIntegerValue]]) {
            // Continue current run.
            endOfRunKey = key;
            return;
        }

        // Run ended. Begin a new run.
        emit();
        startOfRunKey = key;
        endOfRunKey = key;
    };
    [self enumerateSortedKeysInRange:range block:^(NSNumber *key) {
        accumulate(key);
    }];
    if (startOfRunKey) {
        emit();
    }
}

// Subclasses override this.
- (void)enumerateSortedKeysInRange:(NSRange)range block:(void (^)(NSNumber *key))block {
    NSArray<NSNumber *> *sortedKeys = [[_attributes allKeys] sortedArrayUsingSelector:@selector(compare:)];
    [sortedKeys enumerateObjectsUsingBlock:^(NSNumber * _Nonnull key, NSUInteger idx, BOOL * _Nonnull stop) {
        if (!NSLocationInRange(key.unsignedIntegerValue - _offset, range)) {
            return;
        }
        block(key);
    }];
}

- (void)copyFrom:(id<iTermExternalAttributeIndexReading>)source
          source:(int)loadBase
     destination:(int)storeBase
           count:(int)count {
    int start;
    int end;
    int stride;
    if (source == self && storeBase > loadBase) {
        // Copying to the right within self.
        start = count - 1;
        end = -1;
        stride = -1;
    } else {
        // Copying to other object or to the left.
        start = 0;
        end = count;
        stride = 1;
    }
    for (int i = start; i != end; i += stride) {
        _attributes[@(storeBase + i)] = source[loadBase + i];
    }
}

- (BOOL)isEmpty {
    return _attributes.count == 0;
}

- (iTermLineAttribute)uniformLineAttribute {
    // The answer is single width unless every attribute has the same other line attribute, so stop
    // at the first attribute that rules that out. Attributes that aren't about the line, such as
    // hyperlinks and underline colors, are single width, so a line full of them is settled by the
    // first one looked at. The order doesn't matter, so there's no need to sort the keys.
    __block iTermLineAttribute result = iTermLineAttributeSingleWidth;
    __block BOOL first = YES;
    [_attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, iTermExternalAttribute *attr, BOOL *stop) {
        const iTermLineAttribute lineAttribute = attr.lineAttribute;
        if (lineAttribute == iTermLineAttributeSingleWidth || (!first && lineAttribute != result)) {
            result = iTermLineAttributeSingleWidth;
            *stop = YES;
            return;
        }
        result = lineAttribute;
        first = NO;
    }];
    return result;
}

- (void)mutateAttributesFrom:(int)start
                          to:(int)end
                       block:(iTermExternalAttribute * _Nullable(^)(iTermExternalAttribute * _Nullable))block {
    for (int x = start; x <= end; x++) {
        _attributes[@(x)] = block(_attributes[@(x)]);
    }
}

- (id)objectForKeyedSubscript:(id)key {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}

- (iTermExternalAttribute *)objectAtIndexedSubscript:(NSInteger)idx {
    return _attributes[@(idx + _offset)];
}

- (iTermExternalAttribute *)attributeAtIndex:(int)i {
    return _attributes[@(i + _offset)];
}

- (void)setObject:(iTermExternalAttribute * _Nullable)ea atIndexedSubscript:(NSUInteger)i {
    _attributes[@(i + _offset)] = ea;
}

- (iTermExternalAttributeIndex *)indexByDeletingFirst:(int)n {
    NSMutableDictionary<NSNumber *, iTermExternalAttribute *> *temp = [NSMutableDictionary dictionary];
    [_attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, iTermExternalAttribute * _Nonnull obj, BOOL * _Nonnull stop) {
        const int i = key.intValue;
        if (i < n) {
            return;
        }
        temp[@(i - n)] = obj;
    }];
    return [[iTermExternalAttributeIndex alloc] initWithAttributeDictionary:temp];
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index {
    return [self subAttributesFromIndex:index maximumLength:INT_MAX];
}

- (iTermExternalAttributeIndex *)subAttributesToIndex:(int)index {
    return [self subAttributesFromIndex:0 maximumLength:index];
}

- (iTermExternalAttributeIndex *)subAttributesInRange:(NSRange)range {
    return [self subAttributesFromIndex:range.location maximumLength:range.length];
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index maximumLength:(int)maxLength {
    iTermExternalAttributeIndex *sub = [[iTermExternalAttributeIndex alloc] init];
    sub->_offset = 0;
    [_attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber *_Nonnull key, iTermExternalAttribute *_Nonnull obj, BOOL * _Nonnull stop) {
        const int intKey = key.intValue + _offset;
        if (intKey < index) {
            return;
        }
        if (intKey >= (NSInteger)index + (NSInteger)maxLength) {
            return;
        }
        sub->_attributes[@(intKey - index)] = obj;
    }];
    return sub;
}

- (id)copyWithZone:(NSZone *)zone {
    iTermExternalAttributeIndex *copy = [[iTermExternalAttributeIndex alloc] init];
    copy->_attributes = [_attributes mutableCopy];
    return copy;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

- (iTermExternalAttributeIndex *)mutableCopyWithLength:(int)length {
    return [self mutableCopy];
}

- (void)eraseAt:(int)x {
    [_attributes removeObjectForKey:@(x + _offset)];
}

- (void)eraseInRange:(VT100GridRange)range {
    for (int i = 0; i < range.length; i++) {
        [self eraseAt:i + range.location];
    }
}

- (void)deleteRange:(NSRange)range {
    NSMutableDictionary *updated = [NSMutableDictionary dictionary];
    [_attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, iTermExternalAttribute *obj, BOOL *stop) {
        const int i = key.intValue;
        if (NSLocationInRange(i, range)) {
            return;
        }
        if (i >= NSMaxRange(range)) {
            updated[@(i - range.length)] = obj;
        } else {
            updated[key] = obj;
        }
    }];
    _attributes = updated;
}

- (void)insertFrom:(iTermExternalAttributeIndex *)eaIndex
       sourceRange:(NSRange)sourceRange
           atIndex:(int)destinationIndex {
    NSMutableDictionary *updated = [NSMutableDictionary dictionary];
    // Shift items right beginning at range.location
    [_attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, iTermExternalAttribute *obj, BOOL *stop) {
        const int i = key.intValue;
        if (i >= destinationIndex) {
            updated[@(i + sourceRange.length)] = obj;
        } else {
            updated[@(i)]= obj;
        }
    }];
    // Copy source range over
    for (int i = 0; i < sourceRange.length; i++) {
        updated[@(i + destinationIndex)] = eaIndex[sourceRange.location + i];
    }
    _attributes = updated;
}

- (void)copyInto:(iTermExternalAttributeIndex *)destination {
    destination->_attributes = [_attributes mutableCopy];
}

- (void)copyFrom:(id<iTermExternalAttributeIndexReading>)source startOffset:(int)startOffset {
    [source.attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, iTermExternalAttribute * _Nonnull obj, BOOL * _Nonnull stop) {
        const int i = key.intValue;
        if (i >= startOffset) {
            _attributes[@(i - startOffset)] = obj;
        }
    }];
}

- (BOOL)isEqualToExternalAttributeIndex:(id<iTermExternalAttributeIndexReading>)other {
    if ([(id)other isKindOfClass:[iTermUniformExternalAttributes class]]) {
        return [other isEqualToExternalAttributeIndex:self];
    }
    NSMutableSet<NSNumber *> *keys = [NSMutableSet setWithArray:self.attributes.allKeys];
    // nil when other is nil. -addObjectsFromArray: is declared nonnull and does nothing
    // with nil.
    NSArray<NSNumber *> *otherKeys = other.attributes.allKeys;
    if (otherKeys) {
        [keys addObjectsFromArray:otherKeys];
    }
    for (NSNumber *key in keys) {
        // Either side may be missing this key, so use the nil-safe comparison.
        if (![iTermExternalAttribute externalAttribute:self.attributes[key]
                            isEqualToExternalAttribute:other.attributes[key]]) {
            return NO;
        }
    }
    return YES;
}

+ (BOOL)externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)lhs
                isEqualToIndex:(id<iTermExternalAttributeIndexReading>)rhs {
    if (lhs == nil && rhs == nil) {
        return YES;
    }
    if (lhs) {
        return [lhs isEqualToExternalAttributeIndex:rhs];
    } else {
        return [rhs isEqualToExternalAttributeIndex:lhs];
    }
}

- (void)setAttributes:(iTermExternalAttribute *)attributes at:(int)start count:(int)count {
    for (int i = 0; i < count; i++) {
        _attributes[@(i + start + _offset)] = attributes;
    }
}

+ (iTermExternalAttributeIndex *)concatenationOf:(id<iTermExternalAttributeIndexReading>)lhs
                                          length:(int)lhsLength
                                            with:(id<iTermExternalAttributeIndexReading>)rhs
                                          length:(int)rhsLength {
    iTermExternalAttributeIndex *result = [[iTermExternalAttributeIndex alloc] init];
    [result appendValuesFrom:lhs range:NSMakeRange(0, lhsLength) at:0];
    [result appendValuesFrom:rhs range:NSMakeRange(0, rhsLength) at:lhsLength];
    return result;
}

- (void)appendValuesFrom:(id<iTermExternalAttributeIndexReading>)source
                   range:(NSRange)range
                      at:(int)base {
    [source.attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, iTermExternalAttribute * _Nonnull obj, BOOL * _Nonnull stop) {
        const int intKey = key.intValue;
        if (intKey < range.location) {
            return;
        }
        if (intKey >= NSMaxRange(range)) {
            return;
        }
        _attributes[@(intKey + base + _offset)] = obj;
    }];
}

@end

static NSString *const iTermExternalAttributeKeyUnderlineColor = @"uc";
static NSString *const iTermExternalAttributeKeyURLCode_Deprecated = @"url";
static NSString *const iTermExternalAttributeKeyBlockIDList = @"b";
static NSString *const iTermExternalAttributeKeyControlCode = @"cc";
static NSString *const iTermExternalAttributeKeyURL = @"u";
static NSString *const iTermExternalAttributeKeyLineAttribute = @"la";
static NSString *const iTermExternalAttributeKeyDualModeForeground = @"dmf";
static NSString *const iTermExternalAttributeKeyDualModeBackground = @"dmb";
static NSString *const iTermExternalAttributeKeyOverline = @"ol";

// Field-by-field comparison; avoids depending on the padding bytes inside
// VT100TerminalColorValue (BOOL hasDarkVariant followed by int redDark)
// being zero, which would be required for a memcmp to be reliable.
static BOOL iTermTerminalColorValueEquals(const VT100TerminalColorValue *a,
                                          const VT100TerminalColorValue *b) {
    return a->red == b->red &&
           a->green == b->green &&
           a->blue == b->blue &&
           a->mode == b->mode &&
           a->hasDarkVariant == b->hasDarkVariant &&
           a->redDark == b->redDark &&
           a->greenDark == b->greenDark &&
           a->blueDark == b->blueDark;
}

static BOOL iTermDualModeColorEquals(const iTermDualModeColor *a,
                                     const iTermDualModeColor *b) {
    if (a->valid != b->valid) {
        return NO;
    }
    if (!a->valid) {
        return YES;
    }
    return iTermTerminalColorValueEquals(&a->light, &b->light) &&
           iTermTerminalColorValueEquals(&a->dark, &b->dark);
}

@interface iTermExternalAttribute()
@property (atomic, readwrite) BOOL hasUnderlineColor;
@property (atomic, readwrite) VT100TerminalColorValue underlineColor;
@property (atomic, readwrite) BOOL overline;
@property (atomic, copy, readwrite) NSString *blockIDList;
@property (atomic, readwrite) iTermControlCodeAttribute controlCode;
@property (atomic, readwrite) iTermDualModeColor dualModeForeground;
@property (atomic, readwrite) iTermDualModeColor dualModeBackground;
@end

@implementation iTermExternalAttribute

static BOOL iTermControlCodeAttributeEqualsNumber(const iTermControlCodeAttribute *attr,
                                                  NSNumber *number) {
    if (!number && !attr->valid) {
        return YES;
    }
    if (number && attr->valid && number.intValue == attr->code) {
        return YES;
    }
    return NO;
}

+ (iTermExternalAttribute *)attributeHavingUnderlineColor:(BOOL)hasUnderlineColor
                                           underlineColor:(VT100TerminalColorValue)underlineColor
                                                      url:(iTermURL * _Nullable)url
                                              blockIDList:(NSString *)blockIDList
                                              controlCode:(NSNumber *)code
                                       dualModeForeground:(iTermDualModeColor)dualFg
                                       dualModeBackground:(iTermDualModeColor)dualBg {
    return [self attributeHavingUnderlineColor:hasUnderlineColor
                                underlineColor:underlineColor
                                      overline:NO
                                           url:url
                                   blockIDList:blockIDList
                                   controlCode:code
                            dualModeForeground:dualFg
                            dualModeBackground:dualBg];
}

+ (iTermExternalAttribute *)attributeHavingUnderlineColor:(BOOL)hasUnderlineColor
                                           underlineColor:(VT100TerminalColorValue)underlineColor
                                                 overline:(BOOL)overline
                                                      url:(iTermURL * _Nullable)url
                                              blockIDList:(NSString *)blockIDList
                                              controlCode:(NSNumber *)code
                                       dualModeForeground:(iTermDualModeColor)dualFg
                                       dualModeBackground:(iTermDualModeColor)dualBg {
    if (!hasUnderlineColor && !overline && !url && blockIDList == nil && !code &&
        !dualFg.valid && !dualBg.valid) {
        return nil;
    }
    // Each session's mutation queue may call this concurrently, so the cache is locked.
    static iTermExternalAttribute *last;
    static os_unfair_lock lastLock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&lastLock);
    iTermExternalAttribute *cached = last;
    os_unfair_lock_unlock(&lastLock);
    if (cached &&
        cached.hasUnderlineColor == hasUnderlineColor &&
        iTermTerminalColorValueEquals(&cached->_underlineColor, &underlineColor) &&
        cached.overline == overline &&
        [NSObject object:cached.url isEqualToObject:url] &&
        [NSObject object:cached.blockIDList isEqualToObject:blockIDList] &&
        iTermControlCodeAttributeEqualsNumber(&cached->_controlCode, code) &&
        iTermDualModeColorEquals(&cached->_dualModeForeground, &dualFg) &&
        iTermDualModeColorEquals(&cached->_dualModeBackground, &dualBg)) {
        // Since this class is immutable, there's a nice optimization in reusing the last one created.
        return cached;
    }
    iTermExternalAttribute *result;
    if (hasUnderlineColor) {
        result = [[self alloc] initWithUnderlineColor:underlineColor
                                                  url:url
                                          blockIDList:blockIDList
                                          controlCode:code];
    } else {
        result = [[self alloc] initWithURL:url blockIDList:blockIDList controlCode:code];
    }
    result.dualModeForeground = dualFg;
    result.dualModeBackground = dualBg;
    result.overline = overline;
    // `replaced` keeps the old object until it goes out of scope after unlocking, so its dealloc
    // never runs under the lock.
    os_unfair_lock_lock(&lastLock);
    __unused iTermExternalAttribute *replaced = last;
    last = result;
    os_unfair_lock_unlock(&lastLock);
    return result;
}

// Reads four ints in order red, green, blue, mode from `decoder` into `value`.
// Returns YES on success, NO on EOF. Always clears the dark variant fields
// so callers using stack-allocated scratch values don't end up with phantom
// dual-mode state when decoding a single-color blob.
static BOOL iTermDecodeColorValue(iTermTLVDecoder *decoder, VT100TerminalColorValue *value) {
    if (![decoder decodeInt:&value->red]) {
        return NO;
    }
    if (![decoder decodeInt:&value->green]) {
        return NO;
    }
    if (![decoder decodeInt:&value->blue]) {
        return NO;
    }
    int mode = 0;
    if (![decoder decodeInt:&mode]) {
        return NO;
    }
    value->mode = mode;
    value->hasDarkVariant = NO;
    value->redDark = 0;
    value->greenDark = 0;
    value->blueDark = 0;
    return YES;
}

// Reads three ints in order redDark, greenDark, blueDark and applies them to
// `value` if the trailer is present. Both light and dark share the same mode.
static BOOL iTermDecodeDarkVariantTrailer(iTermTLVDecoder *decoder, VT100TerminalColorValue *value) {
    int rd = 0, gd = 0, bd = 0;
    if (![decoder decodeInt:&rd]) {
        return NO;
    }
    if (![decoder decodeInt:&gd]) {
        return NO;
    }
    if (![decoder decodeInt:&bd]) {
        return NO;
    }
    value->hasDarkVariant = YES;
    value->redDark = rd;
    value->greenDark = gd;
    value->blueDark = bd;
    return YES;
}

+ (instancetype)fromData:(NSData *)data {
    iTermTLVDecoder *decoder = [[iTermTLVDecoder alloc] initWithData:data];

    // v1
    BOOL hasUnderlineColor;
    if (![decoder decodeBool:&hasUnderlineColor]) {
        return nil;
    }
    VT100TerminalColorValue underlineColor = { 0 };
    if (hasUnderlineColor) {
        if (!iTermDecodeColorValue(decoder, &underlineColor)) {
            return nil;
        }
    }

    // v2
    unsigned int urlCode = 0;
    [decoder decodeUnsignedInt:&urlCode];

    // V3
    NSData *blockData = [decoder decodeData];
    NSString *blockIDList = nil;
    if (blockData) {
        blockIDList = [[NSString alloc] initWithData:blockData encoding:NSUTF8StringEncoding];
        if (!blockIDList.length) {
            blockIDList = nil;
        }
    }

    int cc = -1;
    [decoder decodeInt:&cc];

    NSData *urlData = [decoder decodeData];
    iTermURL *url = nil;
    if (urlData.length || urlCode) {
        url = [iTermURL urlWithData:urlData code:urlCode];
    }

    iTermLineAttribute lineAttr = 0;
    [decoder decodeInt:&lineAttr];

    // V4 (optional, append-at-end for forward compat). Old data that lacks
    // these trailing bytes simply yields no dual-mode color.
    iTermDualModeColor dualFg = { 0 };
    iTermDualModeColor dualBg = { 0 };
    BOOL hasDualFg = NO;
    if ([decoder decodeBool:&hasDualFg] && hasDualFg) {
        if (!iTermDecodeColorValue(decoder, &dualFg.light)) {
            return nil;
        }
        if (!iTermDecodeColorValue(decoder, &dualFg.dark)) {
            return nil;
        }
        dualFg.valid = YES;
    }
    BOOL hasDualBg = NO;
    if ([decoder decodeBool:&hasDualBg] && hasDualBg) {
        if (!iTermDecodeColorValue(decoder, &dualBg.light)) {
            return nil;
        }
        if (!iTermDecodeColorValue(decoder, &dualBg.dark)) {
            return nil;
        }
        dualBg.valid = YES;
    }

    // V5 (optional, append-at-end): dark variant of underline color. Only
    // present when an EA already crossed into the v4+ section, so old data
    // (no v4) won't even attempt to read this.
    BOOL hasDualUnderline = NO;
    if ([decoder decodeBool:&hasDualUnderline] && hasDualUnderline) {
        if (hasUnderlineColor) {
            if (!iTermDecodeDarkVariantTrailer(decoder, &underlineColor)) {
                return nil;
            }
        } else {
            // Pathological: dark variant flagged without a base underline color.
            // Drain the three ints to keep the decoder stream aligned, then
            // ignore them.
            VT100TerminalColorValue scratch = { 0 };
            if (!iTermDecodeDarkVariantTrailer(decoder, &scratch)) {
                return nil;
            }
        }
    }

    // V6 (optional, append-at-end): overline.
    BOOL overline = NO;
    [decoder decodeBool:&overline];

    if (!hasUnderlineColor && !blockIDList && !url && lineAttr == 0 &&
        !dualFg.valid && !dualBg.valid && !overline) {
        return nil;
    }

    NSNumber *codeBox = cc >= 0 && cc < 256 ? @(cc) : nil;
    iTermExternalAttribute *result;
    if (hasUnderlineColor) {
        result = [[self alloc] initWithUnderlineColor:underlineColor
                                                  url:url
                                          blockIDList:blockIDList
                                          controlCode:codeBox];
    } else {
        result = [[self alloc] initWithURL:url
                               blockIDList:blockIDList
                               controlCode:codeBox];
    }
    result->_lineAttribute = lineAttr;
    result->_dualModeForeground = dualFg;
    result->_dualModeBackground = dualBg;
    result->_overline = overline;
    return result;
}

+ (BOOL)externalAttribute:(iTermExternalAttribute *)lhs isEqualToExternalAttribute:(iTermExternalAttribute *)rhs {
    if (lhs == rhs) {
        return YES;
    }
    if (lhs && rhs) {
        return [lhs isEqualToExternalAttribute:rhs];
    }
    if (lhs && lhs.isDefault) {
        return YES;
    }
    return rhs.isDefault;
}

- (instancetype)init {
    return [super init];
}

- (instancetype)initWithUnderlineColor:(VT100TerminalColorValue)color
                                   url:(iTermURL * _Nullable)url
                           blockIDList:(NSString *)blockIDList
                           controlCode:(NSNumber *)code {
    self = [self init];
    if (self) {
        self.hasUnderlineColor = YES;
        self.underlineColor = color;
        _url = url;
        self.blockIDList = blockIDList;
        if (code) {
            self.controlCode = (iTermControlCodeAttribute){ .valid = YES, .code = code.intValue };
        } else {
            self.controlCode = (iTermControlCodeAttribute){ .valid = NO };
        }
    }
    return self;
}

- (instancetype)initWithURL:(iTermURL *)url
                blockIDList:(NSString *)blockIDList
                    controlCode:(nullable NSNumber *)code {
    self = [self init];
    if (self) {
        _url = url;
        self.blockIDList = blockIDList;
        if (code) {
            self.controlCode = (iTermControlCodeAttribute){ .valid = YES, .code = code.intValue };
        } else {
            self.controlCode = (iTermControlCodeAttribute){ .valid = NO };
        }
    }
    return self;
}

- (NSNumber *)controlCodeNumber {
    if (_controlCode.valid) {
        return @(_controlCode.code);
    }
    return nil;
}

// This is intended for users, so don't make it too wonky.
- (NSString *)humanReadableDescription {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (_hasUnderlineColor) {
        [parts addObject:[NSString stringWithFormat:@"underline=%@",
                          VT100TerminalColorValueDescription(_underlineColor, YES)]];
    }
    if (_overline) {
        [parts addObject:@"overline"];
    }
    if (_url) {
        [parts addObject:@"URL"];
    }
    if (_blockIDList) {
        [parts addObject:@"block"];
    }
    if (_dualModeForeground.valid) {
        [parts addObject:@"dualFg"];
    }
    if (_dualModeBackground.valid) {
        [parts addObject:@"dualBg"];
    }
    if (parts.count == 0) {
        return @"none";
    }
    if (_controlCode.valid) {
        [parts addObject:@"Control Code"];
    }
    return [parts componentsJoinedByString:@","];
}

- (NSString *)description {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (_hasUnderlineColor) {
        [parts addObject:[NSString stringWithFormat:@"ulc=%@",
                          VT100TerminalColorValueDescription(_underlineColor, YES)]];
    }
    if (_overline) {
        [parts addObject:@"overline"];
    }
    if (_url) {
        [parts addObject:[NSString stringWithFormat:@"url=%@", _url]];
    }
    if (_blockIDList) {
        [parts addObject:[NSString stringWithFormat:@"block=%@", _blockIDList]];
    }
    if (_controlCode.valid) {
        [parts addObject:[NSString stringWithFormat:@"cc=%d", _controlCode.code]];
    }
    if (_dualModeForeground.valid) {
        [parts addObject:[NSString stringWithFormat:@"dualFg=light(%@),dark(%@)",
                          VT100TerminalColorValueDescription(_dualModeForeground.light, YES),
                          VT100TerminalColorValueDescription(_dualModeForeground.dark, YES)]];
    }
    if (_dualModeBackground.valid) {
        [parts addObject:[NSString stringWithFormat:@"dualBg=light(%@),dark(%@)",
                          VT100TerminalColorValueDescription(_dualModeBackground.light, NO),
                          VT100TerminalColorValueDescription(_dualModeBackground.dark, NO)]];
    }
    if (parts.count == 0) {
        return @"none";
    }
    return [parts componentsJoinedByString:@","];
}

- (NSData *)data {
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    [encoder encodeBool:_hasUnderlineColor];
    if (_hasUnderlineColor) {
        [encoder encodeInt:_underlineColor.red];
        [encoder encodeInt:_underlineColor.green];
        [encoder encodeInt:_underlineColor.blue];
        [encoder encodeInt:_underlineColor.mode];
    }
    [encoder encodeUnsignedInt:-1];  // urlCode, which is now deprecated and replaced with the URL itself.
    [encoder encodeData:[_blockIDList dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]];
    if (_controlCode.valid) {
        [encoder encodeInt:_controlCode.code];
    } else {
        [encoder encodeInt:-1];
    }
    const BOOL hasDualUnderline = _hasUnderlineColor && _underlineColor.hasDarkVariant;
    // Each optional section is written only if it or a later one has something to say, so data
    // without the newer fields is byte-identical to what older versions wrote.
    const BOOL needsV6 = _overline;
    const BOOL needsV5 = hasDualUnderline || needsV6;
    const BOOL needsV4 = _dualModeForeground.valid || _dualModeBackground.valid || needsV5;
    const BOOL hasFurtherTrailing = _lineAttribute != iTermLineAttributeSingleWidth || needsV4;
    const BOOL hasTrailingFields = _url || hasFurtherTrailing;
    if (!hasTrailingFields) {
        return encoder.data;
    }
    [encoder encodeData:_url.data ?: [NSData data]];
    if (!hasFurtherTrailing) {
        return encoder.data;
    }
    [encoder encodeInt:_lineAttribute];
    if (!needsV4) {
        return encoder.data;
    }
    [encoder encodeBool:_dualModeForeground.valid];
    if (_dualModeForeground.valid) {
        [encoder encodeInt:_dualModeForeground.light.red];
        [encoder encodeInt:_dualModeForeground.light.green];
        [encoder encodeInt:_dualModeForeground.light.blue];
        [encoder encodeInt:_dualModeForeground.light.mode];
        [encoder encodeInt:_dualModeForeground.dark.red];
        [encoder encodeInt:_dualModeForeground.dark.green];
        [encoder encodeInt:_dualModeForeground.dark.blue];
        [encoder encodeInt:_dualModeForeground.dark.mode];
    }
    [encoder encodeBool:_dualModeBackground.valid];
    if (_dualModeBackground.valid) {
        [encoder encodeInt:_dualModeBackground.light.red];
        [encoder encodeInt:_dualModeBackground.light.green];
        [encoder encodeInt:_dualModeBackground.light.blue];
        [encoder encodeInt:_dualModeBackground.light.mode];
        [encoder encodeInt:_dualModeBackground.dark.red];
        [encoder encodeInt:_dualModeBackground.dark.green];
        [encoder encodeInt:_dualModeBackground.dark.blue];
        [encoder encodeInt:_dualModeBackground.dark.mode];
    }
    if (!needsV5) {
        return encoder.data;
    }
    // V5: dual-mode underline dark variant. Three ints; light variant and
    // mode are already in the v1 underline block.
    [encoder encodeBool:hasDualUnderline];
    if (hasDualUnderline) {
        [encoder encodeInt:_underlineColor.redDark];
        [encoder encodeInt:_underlineColor.greenDark];
        [encoder encodeInt:_underlineColor.blueDark];
    }
    if (!needsV6) {
        return encoder.data;
    }
    // V6: overline.
    [encoder encodeBool:_overline];
    return encoder.data;
}

// Decodes a stored array shape @[mode, R, G, B] (legacy single-color) or
// @[mode, R, G, B, RDark, GDark, BDark] (dual-mode) into `out`. Length-
// discriminated for forward compatibility — old data ships only 4 elements
// and decodes with hasDarkVariant=NO.
// Returns YES if values were valid, NO otherwise (in which case `out` is unchanged).
// Always writes the dark variant fields (clearing them on the legacy path)
// so callers using stack scratch values don't get phantom dual-mode state.
static BOOL iTermDecodeColorValueArray(NSArray<NSNumber *> *values,
                                       VT100TerminalColorValue *out) {
    if (!values || values.count < 4) {
        return NO;
    }
    out->mode = [values[0] intValue];
    out->red = [values[1] intValue];
    out->green = [values[2] intValue];
    out->blue = [values[3] intValue];
    if (values.count >= 7) {
        out->hasDarkVariant = YES;
        out->redDark = [values[4] intValue];
        out->greenDark = [values[5] intValue];
        out->blueDark = [values[6] intValue];
    } else {
        out->hasDarkVariant = NO;
        out->redDark = 0;
        out->greenDark = 0;
        out->blueDark = 0;
    }
    return YES;
}

// Decodes a stored array shape @[lightMode, lightR, lightG, lightB,
// darkMode, darkR, darkG, darkB] into `out`.
static BOOL iTermDecodeDualModeColorArray(NSArray<NSNumber *> *values,
                                          iTermDualModeColor *out) {
    if (!values || values.count < 8) {
        return NO;
    }
    out->light.mode = [values[0] intValue];
    out->light.red = [values[1] intValue];
    out->light.green = [values[2] intValue];
    out->light.blue = [values[3] intValue];
    out->dark.mode = [values[4] intValue];
    out->dark.red = [values[5] intValue];
    out->dark.green = [values[6] intValue];
    out->dark.blue = [values[7] intValue];
    out->valid = YES;
    return YES;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    self = [super init];
    if (self) {
        self.blockIDList = [NSString castFrom:dict[iTermExternalAttributeKeyBlockIDList]];
        id obj = dict[iTermExternalAttributeKeyUnderlineColor];
        if (obj != nil && ![obj isKindOfClass:[NSNull class]]) {
            NSArray<NSNumber *> *values = [NSArray castFrom:obj];
            if (!iTermDecodeColorValueArray(values, &_underlineColor)) {
                return nil;
            }
            _hasUnderlineColor = YES;
        }
        const int urlCode = [dict[iTermExternalAttributeKeyURLCode_Deprecated] unsignedIntValue];
        if (urlCode) {
            _url = [iTermURL urlWithData:nil code:urlCode];
        } else {
            _url = [iTermURL urlWithData:dict[iTermExternalAttributeKeyURL] code:0];
        }
        NSNumber *cc = [NSNumber castFrom:dict[iTermExternalAttributeKeyControlCode]];
        if (cc && cc.intValue >= 0 && cc.intValue < 256) {
            _controlCode = (iTermControlCodeAttribute){ .valid = YES, .code = cc.intValue };
        } else {
            _controlCode = (iTermControlCodeAttribute){ .valid = NO };
        }
        NSNumber *la = [NSNumber castFrom:dict[iTermExternalAttributeKeyLineAttribute]];
        if (la) {
            _lineAttribute = (iTermLineAttribute)la.intValue;
        }
        id dualFgObj = dict[iTermExternalAttributeKeyDualModeForeground];
        if (dualFgObj != nil && ![dualFgObj isKindOfClass:[NSNull class]]) {
            NSArray<NSNumber *> *values = [NSArray castFrom:dualFgObj];
            iTermDualModeColor dualFg = { 0 };
            if (iTermDecodeDualModeColorArray(values, &dualFg)) {
                _dualModeForeground = dualFg;
            }
        }
        id dualBgObj = dict[iTermExternalAttributeKeyDualModeBackground];
        if (dualBgObj != nil && ![dualBgObj isKindOfClass:[NSNull class]]) {
            NSArray<NSNumber *> *values = [NSArray castFrom:dualBgObj];
            iTermDualModeColor dualBg = { 0 };
            if (iTermDecodeDualModeColorArray(values, &dualBg)) {
                _dualModeBackground = dualBg;
            }
        }
        _overline = [[NSNumber castFrom:dict[iTermExternalAttributeKeyOverline]] boolValue];
        if (!_hasUnderlineColor && !_url && !self.blockIDList && !_controlCode.valid &&
            _lineAttribute == iTermLineAttributeSingleWidth &&
            !_dualModeForeground.valid && !_dualModeBackground.valid && !_overline) {
            return nil;
        }
    }
    return self;
}

static NSArray<NSNumber *> *iTermDualModeColorAsArray(const iTermDualModeColor *c) {
    return @[ @(c->light.mode), @(c->light.red), @(c->light.green), @(c->light.blue),
              @(c->dark.mode), @(c->dark.red), @(c->dark.green), @(c->dark.blue) ];
}

// Encode the underline color as a length-discriminated array. The 4-element
// shape matches what pre-dual-underline iTerm2 wrote, so saved scrollback
// without a dark variant is byte-identical to the old form.
static NSArray<NSNumber *> *iTermUnderlineColorAsArray(const VT100TerminalColorValue *uc) {
    if (uc->hasDarkVariant) {
        return @[ @(uc->mode), @(uc->red), @(uc->green), @(uc->blue),
                  @(uc->redDark), @(uc->greenDark), @(uc->blueDark) ];
    }
    return @[ @(uc->mode), @(uc->red), @(uc->green), @(uc->blue) ];
}

- (NSDictionary *)dictionaryValue {
    return [@{
        iTermExternalAttributeKeyURL: _url.data ?: [NSNull null],
        iTermExternalAttributeKeyBlockIDList: self.blockIDList ?: [NSNull null],
        iTermExternalAttributeKeyUnderlineColor: _hasUnderlineColor ? iTermUnderlineColorAsArray(&_underlineColor) : [NSNull null] ,
        iTermExternalAttributeKeyControlCode: _controlCode.valid ? @(_controlCode.code) : [NSNull null],
        iTermExternalAttributeKeyLineAttribute: _lineAttribute != iTermLineAttributeSingleWidth ? @(_lineAttribute) : [NSNull null],
        iTermExternalAttributeKeyDualModeForeground: _dualModeForeground.valid ? iTermDualModeColorAsArray(&_dualModeForeground) : [NSNull null],
        iTermExternalAttributeKeyDualModeBackground: _dualModeBackground.valid ? iTermDualModeColorAsArray(&_dualModeBackground) : [NSNull null],
        iTermExternalAttributeKeyOverline: _overline ? @YES : [NSNull null]
    } dictionaryByRemovingNullValues];
}

- (id)copyWithZone:(NSZone *)zone {
    return self;
}

// Unlike -copy, returns a new instance, which the caller may modify before sharing it. Instances
// are shared between cells (and the factory hands out its cached last result), so never modify
// one you did not just create.
- (id)mutableCopyWithZone:(NSZone *)zone {
    iTermExternalAttribute *result = [[iTermExternalAttribute alloc] init];
    result->_hasUnderlineColor = _hasUnderlineColor;
    result->_underlineColor = _underlineColor;
    result->_overline = _overline;
    result->_url = _url;
    result->_blockIDList = [_blockIDList copy];
    result->_controlCode = _controlCode;
    result->_dualModeForeground = _dualModeForeground;
    result->_dualModeBackground = _dualModeBackground;
    result->_lineAttribute = _lineAttribute;
    return result;
}

- (BOOL)isEqualToExternalAttribute:(iTermExternalAttribute *)rhs {
    if (!rhs) {
        return NO;
    }
    if (![NSObject object:_url isEqualToObject:rhs.url]) {
        return NO;
    }
    if (_lineAttribute != rhs.lineAttribute) {
        return NO;
    }
    if (_hasUnderlineColor != rhs.hasUnderlineColor) {
        return NO;
    }
    if (_hasUnderlineColor && !iTermTerminalColorValueEquals(&_underlineColor, &rhs->_underlineColor)) {
        return NO;
    }
    if (_overline != rhs.overline) {
        return NO;
    }
    if (_controlCode.valid != rhs.controlCode.valid) {
        return NO;
    }
    if (_controlCode.valid && _controlCode.code != rhs.controlCode.code) {
        return NO;
    }
    if (![NSObject object:_blockIDList isEqualToObject:rhs.blockIDList]) {
        return NO;
    }
    if (!iTermDualModeColorEquals(&_dualModeForeground, &rhs->_dualModeForeground)) {
        return NO;
    }
    if (!iTermDualModeColorEquals(&_dualModeBackground, &rhs->_dualModeBackground)) {
        return NO;
    }
    return YES;
}

- (BOOL)isDefault {
    return !self.hasUnderlineColor && !_overline && self.blockIDList == nil && self.controlCodeNumber == nil && self.url == nil && _lineAttribute == iTermLineAttributeSingleWidth && !_dualModeForeground.valid && !_dualModeBackground.valid;
}

+ (iTermExternalAttribute *)attributeWithLineAttribute:(iTermLineAttribute)attr {
    if (attr == iTermLineAttributeSingleWidth) {
        return nil;
    }
    iTermExternalAttribute *result = [[self alloc] init];
    result->_lineAttribute = attr;
    return result;
}

- (iTermExternalAttribute * _Nullable)copyWithLineAttribute:(iTermLineAttribute)attr {
    iTermExternalAttribute *result = [self mutableCopy];
    result->_lineAttribute = attr;
    if (result.isDefault) {
        return nil;
    }
    return result;
}

- (BOOL)isEqual:(id)object {
    if (self == object) {
        return YES;
    }
    iTermExternalAttribute *other = [iTermExternalAttribute castFrom:object];
    if (!other) {
        return NO;
    }
    return [self isEqualToExternalAttribute:other];
}

@end

@implementation iTermUniformExternalAttributes  {
    iTermExternalAttribute *_attr;
}

+ (instancetype)withAttribute:(iTermExternalAttribute *)attr {
    return [[self alloc] initWithAttribute:attr];
}

- (instancetype)initWithAttribute:(iTermExternalAttribute *)attr {
    if (!attr) {
        return nil;
    }
    self = [super init];
    if (self) {
        _attr = attr;
    }
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    NSDictionary *value = dictionary[@"all"];
    if (!value) {
        return nil;
    }
    self = [super init];
    if (self) {
        _attr = [[iTermExternalAttribute alloc] initWithDictionary:value];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p %@>", NSStringFromClass([self class]), self, _attr];
}

- (NSString *)shortDescriptionWithLength:(int)length {
    return [self description];
}

- (BOOL)isEmpty {
    return _attr == nil || _attr.isDefault;
}

- (BOOL)isEqualToExternalAttributeIndex:(id<iTermExternalAttributeIndexReading>)other {
    if ([(id)other isKindOfClass:[iTermUniformExternalAttributes class]]) {
        return [iTermExternalAttribute externalAttribute:_attr isEqualToExternalAttribute:other[0]];
    }
    // A uniform index covers every column but a sparse one covers finitely
    // many, so they can only be equal if both are effectively empty.
    if (!self.isEmpty) {
        return NO;
    }
    for (iTermExternalAttribute *attr in other.attributes.allValues) {
        if (!attr.isDefault) {
            return NO;
        }
    }
    return YES;
}

- (iTermLineAttribute)uniformLineAttribute {
    return _attr ? _attr.lineAttribute : iTermLineAttributeSingleWidth;
}

- (NSDictionary *)dictionaryValue {
    return @{ @"all": _attr.dictionaryValue };
}

- (void)copyFrom:(id<iTermExternalAttributeIndexReading>)source
          source:(int)loadBase
     destination:(int)storeBase
           count:(int)count {
    [self doesNotRecognizeSelector:_cmd];
}

- (iTermExternalAttribute *)objectAtIndexedSubscript:(NSInteger)idx {
    return _attr;
}

- (iTermExternalAttribute *)attributeAtIndex:(int)i {
    return _attr;
}

- (iTermExternalAttributeIndex *)indexByDeletingFirst:(int)n {
    return self;
}

- (iTermExternalAttributeIndex *)subAttributesToIndex:(int)index {
    return self;
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index {
    return self;
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index maximumLength:(int)maxLength {
    return self;
}

// This can't be changed, but -mutableCopyWithLength: gives one that can.
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

- (iTermExternalAttributeIndex *)mutableCopyWithLength:(int)length {
    iTermExternalAttributeIndex *copy = [[iTermExternalAttributeIndex alloc] init];
    [copy setAttributes:_attr at:0 count:length];
    return copy;
}

- (id)copyWithZone:(NSZone *)zone {
    return self;
}

- (void)eraseAt:(int)x {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)eraseInRange:(VT100GridRange)range {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)deleteRange:(NSRange)range {
}

- (void)setAttributes:(iTermExternalAttribute *)attributes at:(int)start count:(int)count {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)setObject:(iTermExternalAttribute * _Nullable)ea atIndexedSubscript:(NSUInteger)i {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)mutateAttributesFrom:(int)start
                          to:(int)end
                       block:(iTermExternalAttribute * _Nullable (^)(iTermExternalAttribute * _Nullable))block {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)enumerateSortedKeysInRange:(NSRange)range block:(void (^)(NSNumber *key))block {
    for (NSUInteger i = 0; i < range.length; i++) {
        block(@(range.location + i));
    }
}

@end

@interface NSMutableData(ScreenCharMigration)
- (void)migrateV2ToV3InPlace;
@end

@implementation NSMutableData(ScreenCharMigration)
- (void)migrateV2ToV3InPlace {
    screen_char_t *chars = (screen_char_t *)self.mutableBytes;
    for (NSUInteger i = 0; i < self.length / sizeof(screen_char_t); i++) {
        if (!chars[i].complexChar &&
            !chars[i].image &&
            chars[i].code >= ITERM2_LEGACY_PRIVATE_BEGIN &&
            chars[i].code <= ITERM2_LEGACY_PRIVATE_END) {
            chars[i].code = ITERM2_PRIVATE_BEGIN + (chars[i].code - ITERM2_LEGACY_PRIVATE_BEGIN);
        }
    }
}
@end

@implementation NSData(iTermExternalAttributes)

- (void)migrateV2ToV1:(NSMutableData *)modern {
    screen_char_t *chars = (screen_char_t *)modern.mutableBytes;
    for (NSUInteger i = 0; i < self.length / sizeof(screen_char_t); i++) {
        if (!chars[i].complexChar &&
            !chars[i].image &&
            chars[i].code >= ITERM2_PRIVATE_BEGIN &&
            chars[i].code <= ITERM2_PRIVATE_END) {
            chars[i].code = ITERM2_LEGACY_PRIVATE_BEGIN + (chars[i].code - ITERM2_PRIVATE_BEGIN);
        }
    }
}

- (NSData *)migrateV1ToV3:(iTermExternalAttributeIndex **)indexOut {
    const legacy_screen_char_t *source = (legacy_screen_char_t *)self.bytes;
    const NSUInteger length = self.length;
    assert(length < NSUIntegerMax);
    assert(length % sizeof(screen_char_t) == 0);
    assert(sizeof(legacy_screen_char_t) == sizeof(screen_char_t));
    const NSUInteger count = length / sizeof(legacy_screen_char_t);
    NSUInteger firstURLIndex = 0;
    for (firstURLIndex = 0; firstURLIndex < count; firstURLIndex++) {
        if (source[firstURLIndex].urlCode) {
            break;
        }
    }
    if (firstURLIndex == count) {
        // Fast path - no URLs present.
        if (indexOut) {
            *indexOut = nil;
        }
        return self;
    }
    
    // Slow path - convert URLs to external attributes.
    NSMutableData *modern = [NSMutableData dataWithLength:length];
    legacy_screen_char_t *dest = (legacy_screen_char_t *)modern.mutableBytes;
    memmove(dest, self.bytes, length);
    iTermExternalAttributeIndex *eaIndex = nil;
    for (NSUInteger i = firstURLIndex; i < count; i++) {
        if (dest[i].urlCode) {
            if (!eaIndex) {
                eaIndex = [[iTermExternalAttributeIndex alloc] init];
            }

            iTermURL *url = [iTermURL urlWithData:nil code:dest[i].urlCode];
            iTermExternalAttribute *ea = [iTermExternalAttribute attributeHavingUnderlineColor:NO
                                                                                underlineColor:(VT100TerminalColorValue){}
                                                                                      overline:NO
                                                                                           url:url
                                                                                   blockIDList:nil
                                                                                   controlCode:nil
                                                                            dualModeForeground:(iTermDualModeColor){ 0 }
                                                                            dualModeBackground:(iTermDualModeColor){ 0 }];
            eaIndex[i] = ea;
            // This is a little hinky. dest goes from being a pointer to legacy_screen_char_t to screen_char_t at this point.
            // There's a rule that you can safely initialize a screen_char_t with 0s, so regardless of what future changes
            // screen_char_t undergoes, it will always migrate to 0s in the fields formerly occupied by urlCode.
            dest[i].urlCode = 0;
        }
    }
    [modern migrateV2ToV3InPlace];
    if (indexOut) {
        *indexOut = eaIndex;
    }
    return modern;
}

- (NSMutableData *)migrateV2ToV3 {
    NSMutableData *temp = [self mutableCopy];
    [temp migrateV2ToV3InPlace];
    return temp;
}

- (NSData *)legacyScreenCharArrayWithExternalAttributes:(iTermExternalAttributeIndex * _Nullable)eaIndex {
    const NSUInteger length = self.length;
    assert(length < NSUIntegerMax);
    assert(length % sizeof(screen_char_t) == 0);
    assert(sizeof(legacy_screen_char_t) == sizeof(screen_char_t));

    NSMutableData *legacyData = [self mutableCopy];
    [self migrateV2ToV1:legacyData];
    // The deprecation of URL codes means that they won't survive downgrading.

    return legacyData;
}

@end

@implementation iTermURL

+ (instancetype _Nullable)urlWithData:(NSData * _Nullable)data code:(int)code {
    return [[self alloc] initWithData:data code:code];
}

- (instancetype)initWithData:(NSData *)data code:(int)code {
    if (!data.length && code == 0) {
        return nil;
    }

    // Each session's mutation queue may call this concurrently, so the cache is locked and read
    // as a unit.
    static NSData *lastData;
    static int lastCode;
    static iTermURL *lastURL;
    static os_unfair_lock lastLock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&lastLock);
    NSData *cachedData = lastData;
    const int cachedCode = lastCode;
    iTermURL *cachedURL = lastURL;
    os_unfair_lock_unlock(&lastLock);

    self = [super init];
    if (self) {
        if (data) {
            if (cachedURL != nil && [NSObject object:data isEqualToObject:cachedData]) {
                return cachedURL;
            }
            iTermTLVDecoder *decoder = [[iTermTLVDecoder alloc] initWithData:data];
            NSData *urlData = [decoder decodeData];
            if (!urlData) {
                return nil;
            }
            NSString *urlString = [[NSString alloc] initWithData:urlData encoding:NSUTF8StringEncoding];
            if (!urlString) {
                return nil;
            }
            _url = [NSURL URLWithString:urlString];
            if (!_url) {
                return nil;
            }

            NSData *idData = [decoder decodeData];
            if (idData.length > 0) {
                _identifier = [[NSString alloc] initWithData:idData encoding:NSUTF8StringEncoding];
            }

            NSData *targetData = [decoder decodeData];
            if (targetData.length > 0) {
                _target = [[NSString alloc] initWithData:targetData encoding:NSUTF8StringEncoding];
            }
        } else {
            if (code == cachedCode && cachedURL != nil) {
                return cachedURL;
            }
            _url = [[iTermURLStore sharedInstance] urlForCode:code];
            if (!_url) {
                return nil;
            }
            _identifier = [[iTermURLStore sharedInstance] paramWithKey:@"id" forCode:code];
            _target = [[iTermURLStore sharedInstance] paramWithKey:@"target" forCode:code];
        }
    }

    NSData *dataCopy = [data copy];
    os_unfair_lock_lock(&lastLock);
    __unused NSData *replacedData = lastData;
    __unused iTermURL *replacedURL = lastURL;
    lastData = dataCopy;
    // Only a URL looked up by code may be reused for that code. One decoded from data may differ.
    lastCode = data ? 0 : code;
    lastURL = self;
    os_unfair_lock_unlock(&lastLock);

    return self;
}

+ (instancetype)urlWithURL:(NSURL *)url
                identifier:(NSString * _Nullable)identifier
                    target:(NSString * _Nullable)target {
    return [[iTermURL alloc] initWithURL:url identifier:identifier target:target];
}

- (instancetype)initWithURL:(NSURL *)url
                 identifier:(NSString *)identifier
                     target:(NSString * _Nullable)target {
    // Each session's mutation queue may call this concurrently, so the cache is locked.
    static iTermURL *lastObject;
    static os_unfair_lock lastObjectLock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&lastObjectLock);
    iTermURL *cached = lastObject;
    os_unfair_lock_unlock(&lastObjectLock);

    if (cached != nil &&
        [cached.url isEqual:url] &&
        [NSObject object:identifier isEqualToObject:cached.identifier] &&
        [NSObject object:target isEqualToObject:cached.target]) {
        return cached;
    }

    self = [super init];
    if (self) {
        _url = url;
        _identifier = [identifier copy];
        _target = [target copy];
    }

    os_unfair_lock_lock(&lastObjectLock);
    __unused iTermURL *replaced = lastObject;
    lastObject = self;
    os_unfair_lock_unlock(&lastObjectLock);

    return self;
}

- (NSData *)data {
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    [encoder encodeData:[_url.absoluteString dataUsingEncoding:NSUTF8StringEncoding]];
    [encoder encodeData:[_identifier dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]];
    [encoder encodeData:[_target dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]];
    return [encoder data];
}

@end

screen_char_t iTermMetalCellWithResolvedBackground(screen_char_t c,
                                                   iTermExternalAttribute *_Nullable ea,
                                                   BOOL darkMode) {
    if (c.backgroundColorMode != ColorModeExternal || !ea.dualModeBackground.valid) {
        return c;
    }
    // The cell holds the light variant as a fallback; the pair in the external attribute is
    // resolved for the current appearance, as the rows' backgrounds are.
    const VT100TerminalColorValue v = darkMode ? ea.dualModeBackground.dark : ea.dualModeBackground.light;
    screen_char_t result = c;
    result.backgroundColor = v.red;
    result.bgGreen = v.green;
    result.bgBlue = v.blue;
    result.backgroundColorMode = v.mode;
    return result;
}

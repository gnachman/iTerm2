//
//  iTermSnippetsModel.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/14/20.
//

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#import "iTermKeyBindingAction.h"
#import "iTermNotificationCenter.h"

NS_ASSUME_NONNULL_BEGIN

NSString *iTermSnippetHelpMarkdown(void);

@interface iTermSnippet : NSObject
@property (nonatomic, readonly) NSDictionary *dictionaryValue;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *value;
@property (nonatomic, readonly) NSString *guid;
@property (nonatomic, readonly) id actionKey;
@property (nonatomic, readonly) iTermSendTextEscaping escaping;
@property (nonatomic, readonly) int version;
@property (nonatomic, readonly) NSArray<NSString *> *tags;
@property (nonatomic, readonly) NSDictionary<NSString *, NSIndexSet *> *searchMatches;

// Title suitable for display. Works nicely if the title is empty by using a prefix of the value.
@property (nonatomic, readonly) NSString *displayTitle;

+ (int)currentVersion;

- (instancetype)initWithTitle:(NSString *)title
                        value:(NSString *)value
                         guid:(NSString *)guid
                         tags:(NSArray<NSString *> *)tags
                     escaping:(iTermSendTextEscaping)escaping
                      version:(int)version NS_DESIGNATED_INITIALIZER;

// Returns nil when a value in the dictionary has the wrong type.
- (nullable instancetype)initWithDictionary:(NSDictionary *)dictionary
                                      index:(NSInteger)index;

// Use when you know there is a guid. Returns nil otherwise, or when a value in the dictionary has
// the wrong type.
- (nullable instancetype)initWithDictionary:(NSDictionary *)dictionary;

- (instancetype)init NS_UNAVAILABLE;

- (NSString *)trimmedValue:(NSInteger)maxLength;
- (NSString *)trimmedValue:(NSInteger)maxLength includingRange:(NSRange)range;
- (NSString *)trimmedTitle:(NSInteger)maxLength;
- (BOOL)titleEqualsValueUpToLength:(NSInteger)maxLength;
- (BOOL)matchesActionKey:(id)actionKey;
- (BOOL)hasTags:(NSArray<NSString *> *)tags;
- (NSComparisonResult)compareTitle:(iTermSnippet *)other;

// NOTE: The clone will have a different GUID.
- (iTermSnippet *)clone;

// The copy will have the same GUID.
- (iTermSnippet *)copyWithSearchMatches:(NSDictionary<NSString *, NSIndexSet *> *)searchMatches;

@end

@interface iTermSnippetsModel : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, readonly) NSArray<iTermSnippet *> *snippets;

+ (BOOL)snippet:(iTermSnippet *)snippet
   matchesQuery:(NSString *)queryString
 additionalTags:(NSArray<NSString *> *)additionalTags;

- (void)addSnippet:(iTermSnippet *)snippet;
- (void)removeSnippets:(NSArray<iTermSnippet *> *)snippets;
- (void)replaceSnippet:(iTermSnippet *)snippetToReplace
           withSnippet:(iTermSnippet *)replacement;
- (void)moveSnippetsWithGUIDs:(NSArray<NSString *> *)guids
                      toIndex:(NSInteger)row;
- (void)setSnippets:(NSArray<iTermSnippet *> *)snippets;

// Re-read snippets.plist from disk, replacing the in-memory snippets, and post a full-replacement
// notification. Does not write back to disk. Used when the synced copy of snippets.plist changes
// under us (see iTermRemoteDataFileSync).
- (void)reloadFromDisk;

// If snippets live only in the user-defaults fallback (after a prior plist-write failure), retry
// writing snippets.plist so the on-disk state reflects them before the settings-sync layer (which
// only sees on-disk files) reads it. Call before a data-file reconcile.
- (void)ensurePersistedToDisk;

// For a "Lose Changes" data-file discard: back up and clear any un-flushed user-defaults fallback so
// it isn't resurrected by the next ensurePersistedToDisk flush, then reload from the (now
// discarded/replaced) on-disk state.
- (void)discardUnflushedFallbackBackingUp;

- (nullable iTermSnippet *)snippetWithGUID:(NSString *)guid;
- (nullable iTermSnippet *)snippetWithActionKey:(id)actionKey;

- (NSArray<iTermSnippet *> *)snippetsMatchingSearchQuery:(NSString *)query
                                          additionalTags:(NSArray<NSString *> *)additionalTags
                                               tagsFound:(out BOOL * _Nullable)tagsFoundPtr;
+ (BOOL)snippet:(iTermSnippet *)snippet matchesQuery:(NSString *)queryString;

@end

@interface iTermSnippetsModel (Testing)
// Pure classifier behind -init's corrupt-file guard: decides whether the on-disk snippets file is
// present-but-unparseable given whether a user-defaults fallback shadows it, whether the file exists,
// and its raw bytes. Exposed for unit tests; see the implementation for the semantics.
+ (BOOL)fileIsPresentButUnparseableWithFallbackPresent:(BOOL)fallbackPresent
                                            fileExists:(BOOL)fileExists
                                              fileData:(nullable NSData *)fileData;
@end

@interface iTermSnippetsDidChangeNotification : iTermBaseNotification

typedef NS_ENUM(NSUInteger, iTermSnippetsDidChangeMutationType) {
    iTermSnippetsDidChangeMutationTypeInsertion,
    iTermSnippetsDidChangeMutationTypeDeletion,
    iTermSnippetsDidChangeMutationTypeEdit,
    iTermSnippetsDidChangeMutationTypeMove,
    iTermSnippetsDidChangeMutationTypeFullReplacement
};

@property (nonatomic, readonly) iTermSnippetsDidChangeMutationType mutationType;
@property (nonatomic, readonly) NSInteger index;
@property (nonatomic, readonly) NSIndexSet *indexSet;  // for move only

+ (instancetype)notificationWithMutationType:(iTermSnippetsDidChangeMutationType)mutationType
                                       index:(NSInteger)index;
+ (instancetype)moveNotificationWithRemovals:(NSIndexSet *)removals
                            destinationIndex:(NSInteger)destinationIndex;
+ (instancetype)fullReplacementNotification;
+ (instancetype)removalNotificationWithIndexes:(NSIndexSet *)indexes;

+ (void)subscribe:(NSObject *)owner
            block:(void (^)(iTermSnippetsDidChangeNotification * _Nonnull notification))block;
@end

@interface NSResponder (Snippets)
// -representedObject of sender is an iTermSnippet.
- (void)sendSnippet:(id)sender;
@end

NS_ASSUME_NONNULL_END

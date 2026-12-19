//
//  iTermPreferencesSearch.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/28/19.
//

import Foundation

/// A searchable item in Settings: a control, or an advanced setting, with the words that find it.
@objc(iTermPreferencesSearchDocument)
class iTermPreferencesSearchDocument: NSObject, NSCopying {
    /// The value the next document takes as its docid. Every document in the process takes the
    /// next value, so no two documents share one.
    private static var nextDocId: UInt = 0

    @objc let keywordPhrases: [String]
    @objc let displayName: String
    @objc let identifier: String
    @objc let docid: NSNumber
    @objc var ownerIdentifier: String?
    @objc var queryIndependentScore: Double = 0
    @objc let profileTypes: ProfileType

    @objc(documentWithDisplayName:identifier:keywordPhrases:profileTypes:)
    class func document(withDisplayName displayName: String?,
                        identifier: String,
                        keywordPhrases: [String],
                        profileTypes: ProfileType) -> iTermPreferencesSearchDocument {
        return iTermPreferencesSearchDocument(displayName: displayName,
                                              identifier: identifier,
                                              keywordPhrases: keywordPhrases,
                                              profileTypes: profileTypes)
    }

    /// The display name is optional only so that Objective-C callers that pass nil stop here.
    /// Every indexing path, `allKeywords` and `description` need a display name.
    @objc(initWithDisplayName:identifier:keywordPhrases:profileTypes:)
    init(displayName: String?,
         identifier: String,
         keywordPhrases: [String],
         profileTypes: ProfileType) {
        guard let displayName else {
            it_fatalError("A settings search document needs a display name (identifier \(identifier))")
        }
        // The docid counter is shared by every document and is read and incremented without a
        // lock, so documents must be made on one thread. Every caller makes them on the main
        // thread.
        it_betaAssert(Thread.isMainThread, "Settings search documents are made on the main thread only")
        docid = NSNumber(value: iTermPreferencesSearchDocument.nextDocId)
        iTermPreferencesSearchDocument.nextDocId += 1
        self.displayName = displayName
        self.identifier = identifier
        self.keywordPhrases = keywordPhrases
        self.profileTypes = profileTypes
        super.init()
    }

    override var description: String {
        let address = String(UInt(bitPattern: ObjectIdentifier(self)), radix: 16)
        return "<\(NSStringFromClass(type(of: self))): 0x\(address) docid=\(docid) identifier=\(identifier) displayName=\(displayName)>"
    }

    /// The keyword phrases followed by the display name.
    @objc(indexablePhrases)
    fileprivate func indexablePhrases() -> [String] {
        keywordPhrases + [displayName]
    }

    /// The words of every indexable phrase as written, in order, with repeats kept.
    func indexableWords() -> [String] {
        indexablePhrases().flatMap { PreferencesSearchNormalization.words(in: $0) }
    }

    /// The normalized words of every indexable phrase, in order, with repeats kept.
    @objc var allKeywords: [String] {
        indexableWords().map { PreferencesSearchNormalization.normalized($0) }
    }

    /// Documents are equal only when they have the same docid, whatever their text.
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? iTermPreferencesSearchDocument else {
            return false
        }
        return other.docid == docid
    }

    override var hash: Int {
        docid.hash
    }

    /// Orders documents by docid. Only a sort by selector reaches this method.
    @objc(compare:)
    private func compare(_ object: Any?) -> ComparisonResult {
        guard let other = object as? iTermPreferencesSearchDocument else {
            it_fatalError("A settings search document can only be compared with another one, not \(String(describing: object))")
        }
        return docid.compare(other.docid)
    }

    /// Documents are immutable apart from their owner and score, so a copy is the same object.
    func copy(with zone: NSZone? = nil) -> Any {
        return self
    }

    /// Each phrase is an array of normalized tokens. True when every phrase appears in the
    /// document.
    @objc(containsPhrases:)
    fileprivate func containsPhrases(_ phrases: [[String]]) -> Bool {
        phrases.allSatisfy { containsPhrase($0) }
    }

    /// True when the phrase's tokens appear next to each other, in order, within one indexable
    /// phrase.
    @objc(containsPhrase:)
    private func containsPhrase(_ phrase: [String]) -> Bool {
        indexablePhrases().contains { haystack in
            // The tokens are compared with -isEqual:, which compares NSStrings literally. Swift's
            // == would also match canonically equivalent forms, such as a precomposed and a
            // decomposed accented letter.
            (((haystack as NSString).it_normalizedTokens()) as NSArray).it_containsSubarray(phrase)
        }
    }
}

/// A word in a search index, or a word from a query being looked up in one.
@objc(iTermPreferencesSearchKeyword)
private class iTermPreferencesSearchKeyword: NSObject {
    @objc var keyword: String

    @objc(initWithKeyword:)
    init(keyword: String) {
        self.keyword = keyword
        super.init()
    }

    /// Orders keywords as -[NSString compare:] does. Swift's < and String.compare(_:) order
    /// accented and other non-ASCII text differently, and the index is kept in this order.
    @objc(compare:)
    func compare(_ other: iTermPreferencesSearchKeyword) -> ComparisonResult {
        (keyword as NSString).compare(other.keyword)
    }
}

/// One word of a search index and the documents that contain it, in the order they were indexed.
@objc(iTermPreferencesSearchIndexEntry)
private class iTermPreferencesSearchIndexEntry: iTermPreferencesSearchKeyword {
    @objc var documents: [iTermPreferencesSearchDocument]

    /// The docids of `documents`. Queries combine these sets with NSMutableSet operations, whose
    /// result order is the order of the results the user sees.
    private let docidSet: NSMutableSet

    @objc var docids: NSSet {
        docidSet
    }

    @objc(initWithKeyword:document:)
    init(keyword: String, document: iTermPreferencesSearchDocument) {
        documents = [document]
        docidSet = NSMutableSet(object: document.docid)
        super.init(keyword: keyword)
    }

    @objc(addDocument:)
    func addDocument(_ document: iTermPreferencesSearchDocument) {
        documents.append(document)
        docidSet.add(document.docid)
    }
}

/// A position in a search index while the entries a query word matches are collected, and the
/// docids collected so far.
@objc(iTermPreferencesSearchCursor)
private class iTermPreferencesSearchCursor: NSObject {
    @objc let keyword: iTermPreferencesSearchKeyword

    /// NSNotFound when the query word is empty. Such a cursor collects no docids.
    @objc var index: Int

    private let docIDSet = NSMutableSet()

    @objc var docIDs: NSSet {
        docIDSet
    }

    /// A cursor whose docids are the union of the given cursors' docids. It takes the first
    /// cursor's word and stands at index 0.
    @objc(initWithCursors:)
    convenience init(cursors: [iTermPreferencesSearchCursor]) {
        self.init(token: cursors[0].keyword.keyword, index: 0)
        for cursor in cursors {
            unionDocIDs(cursor.docIDs)
        }
    }

    @objc(initWithToken:index:)
    init(token: String, index: Int) {
        keyword = iTermPreferencesSearchKeyword(keyword: token)
        self.index = index
        super.init()
    }

    @objc(advance)
    func advance() {
        index += 1
    }

    @objc(unionDocIDs:)
    func unionDocIDs(_ docIDs: NSSet) {
        docIDSet.it_addMembers(of: docIDs)
    }
}

private extension NSMutableSet {
    /// Adds the members of `other` in its enumeration order, which gives the same set, in the same
    /// order, as -unionSet:. NSMutableSet.union(_:) cannot be used here: it takes a Swift Set, and
    /// converting the argument to one changes the order in which its members are added, which
    /// changes the order in which the receiver lists them.
    func it_addMembers(of other: NSSet) {
        for member in other {
            add(member)
        }
    }

    /// Removes, in the receiver's enumeration order, each member that `other` lacks. This gives
    /// the same set, in the same order, as -intersectSet:, which NSMutableSet.intersect(_:) sends
    /// only after converting its argument to a Swift Set.
    func it_removeMembers(notIn other: NSSet) {
        for member in allObjects where !other.contains(member) {
            remove(member)
        }
    }
}

/// An index of settings search documents, queried as the user types in a Settings search field.
@objc(iTermPreferencesSearchEngine)
class iTermPreferencesSearchEngine: NSObject {
    // The indexes are kept sorted with -[NSString compare:] and searched with NSArray's binary
    // search, whose choice among equal entries the lookups depend on.
    private let keywordIndex = NSMutableArray()
    private let stemIndex = NSMutableArray()

    // Maps each docid to its document. -documentWithKey: returns the first match in this
    // dictionary's order, which NSMutableDictionary keeps the same in every launch.
    private let docs = NSMutableDictionary()

    // Maps each docid to its document's runs of unspaced text (see PreferencesSearchUnspacedText),
    // joined by newlines. Only documents that have some are present. An NSMutableDictionary, not
    // a Swift Dictionary, so its order, which becomes the order of result sets, is the same in
    // every launch.
    private let unspacedRuns = NSMutableDictionary()

    /// Stems the index and queries. Nil when the language has no stemmer.
    private let stemmer: PreferencesSearchStemmer?

    /// Stems words in the language the app's strings are shown in.
    @objc override convenience init() {
        self.init(stemmer: PreferencesSearchStemmer.forCurrentLocalization())
    }

    /// Without a stemmer, query words match only the prefixes of indexed words.
    @objc(initWithStemmer:)
    init(stemmer: PreferencesSearchStemmer?) {
        self.stemmer = stemmer
        super.init()
    }

    @objc(dump)
    private func dump() {
        NSLog("KEYWORDS:")
        dumpIndex(keywordIndex)
        NSLog("STEMS:")
        dumpIndex(stemIndex)
    }

    private func dumpIndex(_ index: NSArray) {
        for i in 0..<index.count {
            let entry = Self.entry(at: i, in: index)
            // Each line shows the entry's position, its word, and the docid and identifier of
            // each document that contains the word.
            let documents = entry.documents.map { "[\($0.docid): \($0.identifier)]" }.joined(separator: ", ")
            NSLog("%@", "\(i): \(entry.keyword) -> \(documents)")
        }
    }

    @objc(addDocumentToIndex:)
    func addDocument(toIndex document: iTermPreferencesSearchDocument?) {
        guard let document else {
            it_fatalError("A nil document cannot be added to the settings search index")
        }
        if document.profileTypes == .browser && !iTermBrowserGateway.browserAllowed(checkIfNo: false) {
            return
        }
        // Splitting text into words is the slow part, so it's done once for keywords and stems.
        let words = document.indexableWords()
        // Each distinct word is indexed once per document. The NSSet compares words literally,
        // so two words that are canonically equivalent but not identical are both indexed.
        let keywords = words.map { PreferencesSearchNormalization.normalized($0) }
        for case let keyword as String in NSSet(array: keywords) {
            addToken(keyword, inDocument: document, toIndex: keywordIndex)
        }
        if let stemmer {
            let stems: [String] = words.flatMap { stemmer.stems(ofWord: $0) }
            for case let stem as String in NSSet(array: stems) {
                addToken(stem, inDocument: document, toIndex: stemIndex)
            }
        }
        let runs = document.indexablePhrases().flatMap { PreferencesSearchUnspacedText.runs(in: $0) }
        if !runs.isEmpty {
            unspacedRuns[document.docid] = runs.joined(separator: "\n")
        }
        docs[document.docid] = document
    }

    @objc(addToken:inDocument:toIndex:)
    private func addToken(_ token: String,
                          inDocument document: iTermPreferencesSearchDocument,
                          toIndex index: NSMutableArray) {
        let entry = iTermPreferencesSearchIndexEntry(keyword: token, document: document)
        let i = index.index(of: entry,
                            inSortedRange: NSRange(location: 0, length: index.count),
                            options: [.insertionIndex, .lastEqual],
                            usingComparator: Self.compareKeywords)
        // The entry just before the insertion point may hold the same word. Entries are merged
        // only when the words are identical: -compare: also calls canonically equivalent forms
        // equal, and those stay separate entries.
        if i > 0 {
            let previous = Self.entry(at: i - 1, in: index)
            if (previous.keyword as NSString).isEqual(to: token) {
                previous.addDocument(document)
                return
            }
        }
        index.insert(entry, at: i)
    }

    @objc(documentWithKey:)
    func document(withKey key: String) -> iTermPreferencesSearchDocument? {
        for (_, value) in docs {
            guard let doc = value as? iTermPreferencesSearchDocument else {
                continue
            }
            // Identifiers are compared literally, as -isEqual: compares NSStrings.
            if (doc.identifier as NSString).isEqual(to: key) {
                return doc
            }
        }
        return nil
    }

    @objc(documentsMatchingQuery:allowedProfileTypes:)
    func documents(matchingQuery query: String,
                   allowedProfileTypes: ProfileType) -> [iTermPreferencesSearchDocument] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tuple = (trimmedQuery as NSString).queryBySplittingLiteralPhrases()
        // Unspaced text is matched run by run (see PreferencesSearchUnspacedText), the rest word
        // by word.
        let runs = PreferencesSearchUnspacedText.runs(in: trimmedQuery)
        let words = PreferencesSearchUnspacedText.textBetweenRuns(in: trimmedQuery)
            .flatMap { PreferencesSearchNormalization.words(in: $0) }

        // The documents each word or run of the query finds. A document must be found by all.
        let matchesPerTerm = cursors(forWords: words).map(\.docIDs) + runs.map { docIDs(matchingRun: $0) }
        // A query with no words has no terms, and so no results.
        guard let first = matchesPerTerm.first,
              let common = first.mutableCopy() as? NSMutableSet else {
            return []
        }
        for matches in matchesPerTerm.dropFirst() {
            common.it_removeMembers(notIn: matches)
        }

        var docIDs: NSSet = common
        if let literalPhrases = tuple.firstObject as? [String], !literalPhrases.isEmpty {
            docIDs = documents(withLiteralPhrases: literalPhrases, fromDocIDs: docIDs)
        }
        if allowedProfileTypes != .all {
            docIDs = Self.filtered(docIDs) { docID in
                guard let doc = indexedDocument(docID) else {
                    return false
                }
                return !doc.profileTypes.intersection(allowedProfileTypes).isEmpty
            }
        }
        // After the filters, so the document kept for an identifier is one that passed them.
        return documentsSortedByDisplayName(withDocIDs: oneDocIDPerIdentifier(docIDs))
    }

    /// One cursor per word, holding the documents with a word that starts with it, or a stem
    /// that starts with one of its stems. The words are as the user wrote them, so they can be
    /// stemmed before they're normalized.
    private func cursors(forWords words: [String]) -> [iTermPreferencesSearchCursor] {
        let keywords = words.map { PreferencesSearchNormalization.normalized($0) }
        let keywordCursors = cursors(forQueryTokens: keywords, searchIndex: keywordIndex, prefixMatch: true)
        return zip(words, keywordCursors).map { word, keywordCursor in
            let stemCursors = stemmer.map {
                cursors(forQueryTokens: $0.stems(ofWord: word), searchIndex: stemIndex, prefixMatch: true)
            } ?? []
            return iTermPreferencesSearchCursor(cursors: [keywordCursor] + stemCursors)
        }
    }

    /// Documents whose runs contain `run` unbroken, plus those that have each of its words, as
    /// when the user leaves out a particle (“カーソル色” for “カーソルの色”).
    private func docIDs(matchingRun run: String) -> NSSet {
        let wordCursors = cursors(forWords: PreferencesSearchNormalization.words(in: run))
        let result = commonDocIDs(amongCursors: wordCursors)?.mutableCopy() as? NSMutableSet ?? NSMutableSet()
        for (docID, documentRuns) in unspacedRuns where Self.runs(documentRuns, contain: run) {
            result.add(docID)
        }
        return result
    }

    /// Both sides are normalized, so a literal search suffices.
    private static func runs(_ documentRuns: Any?, contain run: String) -> Bool {
        guard let documentRuns = documentRuns as? NSString else {
            return false
        }
        return documentRuns.range(of: run, options: .literal).location != NSNotFound
    }

    /// A quoted phrase's runs of unspaced text must appear unbroken, and each stretch of its
    /// other text as consecutive whole words within one phrase of the document.
    @objc(documentsWithLiteralPhrases:fromDocIDs:)
    private func documents(withLiteralPhrases phrases: [String], fromDocIDs docIDs: NSSet) -> NSSet {
        let runs = phrases.flatMap { PreferencesSearchUnspacedText.runs(in: $0) }
        let wordSequences = phrases
            .flatMap { PreferencesSearchUnspacedText.textBetweenRuns(in: $0) }
            .map { ($0 as NSString).it_normalizedTokens() }
            .filter { !$0.isEmpty }
        return Self.filtered(docIDs) { docID in
            runs.allSatisfy { Self.runs(unspacedRuns[docID], contain: $0) } &&
                (indexedDocument(docID)?.containsPhrases(wordSequences) ?? false)
        }
    }

    @objc(cursorsForQueryTokens:searchIndex:prefixMatch:)
    private func cursors(forQueryTokens tokens: [String],
                         searchIndex: NSArray,
                         prefixMatch: Bool) -> [iTermPreferencesSearchCursor] {
        let cursors = tokens.map { token in
            let cursor = iTermPreferencesSearchCursor(token: token, index: NSNotFound)
            if !token.isEmpty {
                cursor.index = firstIndex(forKeyword: cursor.keyword, inSearchIndex: searchIndex)
            }
            return cursor
        }

        for cursor in cursors {
            while cursorIsLive(cursor, inSearchIndex: searchIndex, prefixMatch: prefixMatch) {
                cursor.unionDocIDs(Self.entry(at: cursor.index, in: searchIndex).docids)
                cursor.advance()
            }
        }
        return cursors
    }

    /// The docids, keeping one document per identifier: of the documents that share an
    /// identifier, the first in the set's order.
    private func oneDocIDPerIdentifier(_ docids: NSSet) -> NSSet {
        let identifierToDocids = NSMutableDictionary()
        for docid in docids.allObjects {
            guard let identifier = indexedDocument(docid)?.identifier else {
                continue
            }
            if let group = identifierToDocids[identifier] as? NSMutableArray {
                group.add(docid)
            } else {
                let group = NSMutableArray()
                identifierToDocids[identifier] = group
                group.add(docid)
            }
        }
        let firstOfEachIdentifier = identifierToDocids.allValues.compactMap { ($0 as? NSArray)?.firstObject }
        return NSSet(array: firstOfEachIdentifier)
    }

    /// The documents ordered by score, highest first, then by display name.
    @objc(documentsSortedByDisplayNameWithDocIDs:)
    private func documentsSortedByDisplayName(withDocIDs docids: NSSet) -> [iTermPreferencesSearchDocument] {
        let unsorted = docids.allObjects.compactMap { indexedDocument($0) }
        // NSArray's sort is kept, as the Objective-C used it, so documents that compare equal
        // keep the relative order it gives them, which comes from the set's order.
        let sorted = (unsorted as NSArray).sortedArray(comparator: { first, second in
            guard let doc1 = first as? iTermPreferencesSearchDocument,
                  let doc2 = second as? iTermPreferencesSearchDocument else {
                it_fatalError("Only settings search documents are sorted here")
            }
            if doc1.queryIndependentScore != doc2.queryIndependentScore {
                return doc1.queryIndependentScore > doc2.queryIndependentScore ? .orderedAscending : .orderedDescending
            }
            return doc1.displayName.localizedCaseInsensitiveCompare(doc2.displayName)
        })
        return sorted.compactMap { $0 as? iTermPreferencesSearchDocument }
    }

    /// The docids that every cursor has, or nil when there are no cursors.
    @objc(commonDocIDsAmongCursors:)
    private func commonDocIDs(amongCursors cursors: [iTermPreferencesSearchCursor]) -> NSSet? {
        guard let first = cursors.first,
              let docids = first.docIDs.mutableCopy() as? NSMutableSet else {
            return nil
        }
        for cursor in cursors.dropFirst() {
            docids.it_removeMembers(notIn: cursor.docIDs)
        }
        return docids
    }

    /// True when the cursor is at an entry of the index whose word has the cursor's word as a
    /// prefix (or equals it, without prefix matching).
    @objc(cursorIsLive:inSearchIndex:prefixMatch:)
    private func cursorIsLive(_ cursor: iTermPreferencesSearchCursor,
                              inSearchIndex searchIndex: NSArray,
                              prefixMatch: Bool) -> Bool {
        if cursor.index == NSNotFound {
            return false
        }
        if cursor.index == searchIndex.count {
            return false
        }
        let indexWord = Self.entry(at: cursor.index, in: searchIndex).keyword
        let queryWord = cursor.keyword.keyword
        // Words match literally, by UTF-16 code unit, so that canonically equivalent forms (a
        // precomposed letter and its decomposed form, a Hangul syllable and its jamo) do not
        // match each other. Swift's String.hasPrefix and == treat them as equal, and so does
        // -[NSString hasPrefix:] when the receiver is a Swift string, which these words are once
        // Swift has bridged them. An empty prefix matches nothing, as with -hasPrefix:.
        if prefixMatch {
            return !queryWord.isEmpty && indexWord.utf16.starts(with: queryWord.utf16)
        } else {
            return (indexWord as NSString).isEqual(to: queryWord)
        }
    }

    /// The index of the first entry whose word is not ordered before the keyword. When the entry
    /// just before the binary search's insertion point holds the identical word, that entry's
    /// index.
    @objc(firstIndexForKeyword:inSearchIndex:)
    private func firstIndex(forKeyword keyword: iTermPreferencesSearchKeyword,
                            inSearchIndex searchIndex: NSArray) -> Int {
        let index = searchIndex.index(of: keyword,
                                      inSortedRange: NSRange(location: 0, length: searchIndex.count),
                                      options: .insertionIndex,
                                      usingComparator: Self.compareKeywords)
        if index > 0 {
            if (keyword.keyword as NSString).isEqual(to: Self.entry(at: index - 1, in: searchIndex).keyword) {
                return index - 1
            }
        }
        return index
    }

    // MARK: - Helpers

    /// The document indexed under a docid taken from an index entry. Every such docid has a
    /// document, because both are recorded when a document is indexed.
    private func indexedDocument(_ docid: Any) -> iTermPreferencesSearchDocument? {
        let doc = docs[docid] as? iTermPreferencesSearchDocument
        it_betaAssert(doc != nil, "Docid \(docid) is in the settings search index but has no document")
        return doc
    }

    /// The members of `set` that pass `predicate`, added to a new set in the order `set` lists
    /// them.
    private static func filtered(_ set: NSSet, _ predicate: (Any) -> Bool) -> NSSet {
        let result = NSMutableSet()
        for member in set where predicate(member) {
            result.add(member)
        }
        return result
    }

    private static func entry(at i: Int, in index: NSArray) -> iTermPreferencesSearchIndexEntry {
        guard let entry = index[i] as? iTermPreferencesSearchIndexEntry else {
            it_fatalError("A settings search index holds only index entries")
        }
        return entry
    }

    private static func compareKeywords(_ lhs: Any, _ rhs: Any) -> ComparisonResult {
        guard let lhs = lhs as? iTermPreferencesSearchKeyword,
              let rhs = rhs as? iTermPreferencesSearchKeyword else {
            it_fatalError("A settings search index compares only keywords")
        }
        return lhs.compare(rhs)
    }
}

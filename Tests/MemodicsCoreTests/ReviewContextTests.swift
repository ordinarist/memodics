import XCTest
@testable import MemodicsCore

final class ReviewContextTests: XCTestCase {

    func testContextCarriesSurfaceTextSourceAndSentenceMeaning() throws {
        let f = try ReviewFixture.make()
        let bank = try f.addWord("bank", meaning: "ngân hàng", sentence: "She sat on the river bank.",
                                 source: "Safari", contextualMeaning: "bờ sông")
        let ctx = try f.review.contexts(for: bank)
        XCTAssertEqual(ctx, [ReviewContext(surfaceForm: "bank", text: "She sat on the river bank.",
                                           sourceApplication: "Safari", contextualMeaning: "bờ sông")])
    }

    func testContextsAreOrderedByOccurrenceTimeWithPerSentenceMeaning() throws {
        let f = try ReviewFixture.make()
        _ = try f.addWord("bank", meaning: "ngân hàng", sentence: "She sat on the river bank.",
                          contextualMeaning: "bờ sông")
        f.clock.advance(60)
        let bank = try f.addWord("bank", meaning: "ngân hàng", sentence: "He deposited cash at the bank.",
                                 source: "Notes", contextualMeaning: "ngân hàng")
        let ctx = try f.review.contexts(for: bank)
        XCTAssertEqual(ctx.map(\.text), ["She sat on the river bank.", "He deposited cash at the bank."])
        XCTAssertEqual(ctx.map(\.contextualMeaning), ["bờ sông", "ngân hàng"])
        XCTAssertEqual(ctx.map(\.sourceApplication), ["Safari", "Notes"])
    }

    func testContextualMeaningMatchesLemmaCaseInsensitivelyAndByType() throws {
        let f = try ReviewFixture.make()
        let bank = try f.addWord("bank", meaning: "ngân hàng")
        let sentence = "She sat on the river bank."
        let lookup = try f.history.record(selectedText: sentence,
                                          normalizedText: TextNormalizer.normalize(sentence),
                                          sourceApplication: "Safari", context: sentence, translation: "t")
        try f.history.addOccurrence(vocabularyId: bank.id, lookupId: lookup.id,
                                    surfaceForm: "bank", context: sentence)
        let analysis = AnalysisCodec.encode([
            AnalyzedVocabulary(surfaceForm: "bank", lemma: "bank", meaning: "x", type: .phrase),
            AnalyzedVocabulary(surfaceForm: "bank", lemma: "Bank", meaning: "bờ sông", type: .word),
        ])
        try f.cache.store(rawText: sentence, translation: "t", analysisJSON: analysis)

        XCTAssertEqual(try f.review.contexts(for: bank).first?.contextualMeaning, "bờ sông")
    }

    func testContextualMeaningNilWhenCacheEntryMissing() throws {
        let f = try ReviewFixture.make()
        let bank = try f.addWord("bank", meaning: "ngân hàng")
        let sentence = "She sat on the river bank."
        let lookup = try f.history.record(selectedText: sentence,
                                          normalizedText: TextNormalizer.normalize(sentence),
                                          sourceApplication: "Safari", context: sentence, translation: "t")
        try f.history.addOccurrence(vocabularyId: bank.id, lookupId: lookup.id,
                                    surfaceForm: "bank", context: sentence)

        let ctx = try f.review.contexts(for: bank)
        XCTAssertEqual(ctx, [ReviewContext(surfaceForm: "bank", text: sentence,
                                           sourceApplication: "Safari", contextualMeaning: nil)])
    }

    func testContextsDoNotTouchCacheLastUsedAt() throws {
        let f = try ReviewFixture.make()
        let bank = try f.addWord("bank", meaning: "ngân hàng", sentence: "She sat on the river bank.")
        func lastUsed() throws -> Double {
            try f.db.query("SELECT last_used_at FROM sentence_cache") { $0.double(0) }.first ?? -1
        }
        let before = try lastUsed()
        f.clock.advance(3600)
        _ = try f.review.contexts(for: bank)
        XCTAssertEqual(try lastUsed(), before)
    }

    func testDistractorPoolExcludesOnlyTheItem() throws {
        let f = try ReviewFixture.make()
        let a = try f.addWord("alpha", meaning: "a")
        let b = try f.addWord("beta", meaning: "b")
        let c = try f.addWord("gamma", meaning: "c")
        try f.vocabulary.markUnderstood(id: c.id)

        let pool = try f.review.distractorPool(excluding: a.id)
        XCTAssertEqual(Set(pool.map(\.lemma)), ["beta", "gamma"])
        XCTAssertFalse(pool.contains { $0.id == a.id })
        XCTAssertTrue(pool.contains { $0.id == b.id })
    }
}

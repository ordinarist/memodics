import XCTest
@testable import MemodicsCore

final class LookupPipelineTests: XCTestCase {

    private func makeHarness(result: TranslationResult) throws
        -> (LookupPipeline, MockTranslationProvider, VocabularyService, TestClock) {
        let clock = TestClock()
        let db = try Database.inMemory()
        let provider = MockTranslationProvider(result: result)
        let pipeline = LookupPipeline(
            provider: provider,
            cache: CacheService(database: db, now: clock.now),
            vocabulary: VocabularyService(database: db, now: clock.now),
            history: LookupHistoryService(database: db, now: clock.now))
        let vocab = VocabularyService(database: db, now: clock.now)
        return (pipeline, provider, vocab, clock)
    }

    private let sample = TranslationResult(
        translation: "Công ty đã rút lại đề nghị sau khi cuộc đàm phán thất bại.",
        vocabulary: [
            AnalyzedVocabulary(surfaceForm: "withdrew", lemma: "withdraw", meaning: "rút lại", type: .word),
            AnalyzedVocabulary(surfaceForm: "negotiations", lemma: "negotiation", meaning: "đàm phán", type: .word),
        ])

    func testFirstLookupCallsProviderAndPersists() async throws {
        let (pipeline, provider, vocab, _) = try makeHarness(result: sample)
        let outcome = try await pipeline.lookup(rawText: "The company withdrew its offer after negotiations failed.",
                                                sourceApplication: "Safari")
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(outcome.translation, sample.translation)
        XCTAssertFalse(outcome.servedFromCache)
        XCTAssertEqual(outcome.vocabulary.count, 2)
        XCTAssertEqual(try vocab.all().count, 2)
        XCTAssertEqual(try vocab.find(lemma: "withdraw", type: .word)?.lookupCount, 1)
    }

    func testRepeatLookupUsesCacheWithoutCallingProvider() async throws {
        let (pipeline, provider, _, _) = try makeHarness(result: sample)
        let text = "The company withdrew its offer after negotiations failed."
        _ = try await pipeline.lookup(rawText: text, sourceApplication: "Safari")
        let second = try await pipeline.lookup(rawText: text + "   ", sourceApplication: "Safari")

        XCTAssertEqual(provider.callCount, 1, "cache hit must not call the API (SPEC §21)")
        XCTAssertTrue(second.servedFromCache)
        XCTAssertEqual(second.translation, sample.translation)
    }

    func testRepeatLookupFromCacheRetainsCEFR() async throws {
        // CEFR must survive the cache JSON round-trip so a cache hit still shows
        // the level — and without a second API call (SPEC §21).
        let result = TranslationResult(translation: "t", vocabulary: [
            AnalyzedVocabulary(surfaceForm: "cats", lemma: "cat", meaning: "m", type: .word, cefr: .a1),
        ])
        let (pipeline, provider, _, _) = try makeHarness(result: result)
        _ = try await pipeline.lookup(rawText: "Cats.", sourceApplication: nil)
        let second = try await pipeline.lookup(rawText: "Cats.", sourceApplication: nil)

        XCTAssertTrue(second.servedFromCache)
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(second.vocabulary.first?.item.cefr, .a1)
    }

    func testLookupCountIncrementsEvenOnCacheHit() async throws {
        let (pipeline, _, vocab, _) = try makeHarness(result: sample)
        let text = "The company withdrew its offer after negotiations failed."
        _ = try await pipeline.lookup(rawText: text, sourceApplication: nil)
        _ = try await pipeline.lookup(rawText: text, sourceApplication: nil)
        XCTAssertEqual(try vocab.find(lemma: "withdraw", type: .word)?.lookupCount, 2)
    }

    func testUnderstoodVocabularyIsNotHighlightedButStillCounts() async throws {
        let (pipeline, _, vocab, _) = try makeHarness(result: sample)
        let text = "The company withdrew its offer after negotiations failed."
        _ = try await pipeline.lookup(rawText: text, sourceApplication: nil)

        let withdraw = try vocab.find(lemma: "withdraw", type: .word)!
        try vocab.markUnderstood(id: withdraw.id)

        let outcome = try await pipeline.lookup(rawText: text, sourceApplication: nil)
        let entry = outcome.vocabulary.first { $0.item.lemma == "withdraw" }!
        XCTAssertEqual(entry.highlightLevel, 0, "understood vocab must not highlight")
        XCTAssertEqual(entry.item.lookupCount, 2, "count still increments")
    }

    func testOccurrencesRecordedWithContext() async throws {
        let clock = TestClock()
        let db = try Database.inMemory()
        let provider = MockTranslationProvider(result: sample)
        let history = LookupHistoryService(database: db, now: clock.now)
        let vocab = VocabularyService(database: db, now: clock.now)
        let pipeline = LookupPipeline(
            provider: provider,
            cache: CacheService(database: db, now: clock.now),
            vocabulary: vocab, history: history)

        let text = "The company withdrew its offer after negotiations failed."
        _ = try await pipeline.lookup(rawText: text, sourceApplication: "Safari")

        let item = try vocab.find(lemma: "withdraw", type: .word)!
        let occ = try history.occurrences(forVocabularyId: item.id)
        XCTAssertEqual(occ.count, 1)
        XCTAssertEqual(occ.first?.surfaceForm, "withdrew")
        XCTAssertEqual(occ.first?.context, text)
    }

    func testOutcomeRanksHeadwordsFirstAndStoresCEFR() async throws {
        let result = TranslationResult(translation: "t", vocabulary: [
            AnalyzedVocabulary(surfaceForm: "however", lemma: "however", meaning: "m", type: .conjunction, cefr: .b1),
            AnalyzedVocabulary(surfaceForm: "cats", lemma: "cat", meaning: "m", type: .word, cefr: .a1),
        ])
        let (pipeline, _, _, _) = try makeHarness(result: result)
        let outcome = try await pipeline.lookup(rawText: "However, cats.", sourceApplication: nil)

        // Ranked: word ("cat") before conjunction ("however").
        XCTAssertEqual(outcome.vocabulary.map(\.item.lemma), ["cat", "however"])
        // CEFR persisted on the canonical item.
        XCTAssertEqual(outcome.vocabulary.first?.item.cefr, .a1)
    }

    // MARK: - English-only vocabulary

    private func makeParts(result: TranslationResult) throws
        -> (pipeline: LookupPipeline, provider: MockTranslationProvider, vocab: VocabularyService,
            history: LookupHistoryService, cache: CacheService) {
        let clock = TestClock()
        let db = try Database.inMemory()
        let provider = MockTranslationProvider(result: result)
        let cache = CacheService(database: db, now: clock.now)
        let vocab = VocabularyService(database: db, now: clock.now)
        let history = LookupHistoryService(database: db, now: clock.now)
        let pipeline = LookupPipeline(provider: provider, cache: cache, vocabulary: vocab, history: history)
        return (pipeline, provider, vocab, history, cache)
    }

    func testNonEnglishSelectionIsTranslatedButCreatesNoVocabulary() async throws {
        let result = TranslationResult(translation: "Vui lòng gửi.", vocabulary: [
            AnalyzedVocabulary(surfaceForm: "送信", lemma: "送信", meaning: "gửi"),
        ])
        let (pipeline, _, vocab, history, _) = try makeParts(result: result)
        let outcome = try await pipeline.lookup(rawText: "送信してください。", sourceApplication: "Slack")

        XCTAssertEqual(outcome.translation, "Vui lòng gửi.")
        XCTAssertTrue(outcome.vocabulary.isEmpty)
        XCTAssertTrue(try vocab.all().isEmpty)
        XCTAssertEqual(try history.all().count, 1)   // the lookup itself is still recorded
    }

    func testMixedSelectionKeepsOnlyEnglishVocabulary() async throws {
        let result = TranslationResult(translation: "Câu trả lời là ẩn danh (「匿名」).", vocabulary: [
            AnalyzedVocabulary(surfaceForm: "anonymous", lemma: "anonymous", meaning: "ẩn danh"),
            AnalyzedVocabulary(surfaceForm: "匿名", lemma: "匿名", meaning: "ẩn danh"),
        ])
        let (pipeline, _, vocab, _, _) = try makeParts(result: result)
        let outcome = try await pipeline.lookup(rawText: "Responses are anonymous (「匿名」).",
                                                sourceApplication: "Safari")

        XCTAssertEqual(outcome.vocabulary.map(\.item.lemma), ["anonymous"])
        XCTAssertEqual(try vocab.all().map(\.lemma), ["anonymous"])
    }

    func testCachedNonEnglishAnalysisCreatesNoVocabularyOnCacheHit() async throws {
        let unused = TranslationResult(translation: "unused", vocabulary: [])
        let (pipeline, provider, vocab, _, cache) = try makeParts(result: unused)
        try cache.store(rawText: "条件を外す", translation: "Bỏ điều kiện",
                        analysisJSON: AnalysisCodec.encode([
                            AnalyzedVocabulary(surfaceForm: "外す", lemma: "外す", meaning: "bỏ"),
                        ]))
        let outcome = try await pipeline.lookup(rawText: "条件を外す", sourceApplication: nil)

        XCTAssertTrue(outcome.servedFromCache)
        XCTAssertEqual(provider.callCount, 0)
        XCTAssertEqual(outcome.translation, "Bỏ điều kiện")
        XCTAssertTrue(outcome.vocabulary.isEmpty)
        XCTAssertTrue(try vocab.all().isEmpty)
    }
}

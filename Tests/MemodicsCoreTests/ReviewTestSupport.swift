import Foundation
@testable import MemodicsCore

let utcCalendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0, in calendar: Calendar = utcCalendar) -> Date {
    calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

struct ReviewFixture {
    let db: Database
    let clock: TestClock
    let vocabulary: VocabularyService
    let history: LookupHistoryService
    let cache: CacheService
    let review: ReviewService

    static func make(at start: Date = date(2026, 12, 15, 10)) throws -> ReviewFixture {
        let db = try Database.inMemory()
        let clock = TestClock(start)
        return ReviewFixture(
            db: db, clock: clock,
            vocabulary: VocabularyService(database: db, now: clock.now),
            history: LookupHistoryService(database: db, now: clock.now),
            cache: CacheService(database: db, now: clock.now),
            review: ReviewService(database: db, now: clock.now, calendar: utcCalendar))
    }

    /// Upserts the word, bumps lookup_count `lookups` times; when `sentence` is non-nil also records a
    /// lookup (sourceApplication `source`), an occurrence (surface `surface ?? lemma`) and a sentence-cache
    /// entry whose analysis lists this word with meaning `contextualMeaning ?? meaning`.
    @discardableResult
    func addWord(_ lemma: String, meaning: String, type: VocabularyType = .word, cefr: CEFRLevel? = nil,
                 sentence: String? = nil, surface: String? = nil, source: String? = "Safari",
                 contextualMeaning: String? = nil, lookups: Int = 1) throws -> VocabularyItem {
        let item = try vocabulary.upsert(lemma: lemma, type: type, meaning: meaning,
                                         translation: meaning, cefr: cefr)
        for _ in 0..<lookups { try vocabulary.incrementLookupCount(id: item.id) }
        if let sentence {
            let surfaceForm = surface ?? lemma
            let lookup = try history.record(selectedText: sentence,
                                            normalizedText: TextNormalizer.normalize(sentence),
                                            sourceApplication: source, context: sentence,
                                            translation: "translation of \(lemma)")
            try history.addOccurrence(vocabularyId: item.id, lookupId: lookup.id,
                                      surfaceForm: surfaceForm, context: sentence)
            let analysis = AnalysisCodec.encode([
                AnalyzedVocabulary(surfaceForm: surfaceForm, lemma: lemma,
                                   meaning: contextualMeaning ?? meaning, type: type, cefr: cefr)
            ])
            try cache.store(rawText: sentence, translation: "translation of \(lemma)", analysisJSON: analysis)
        }
        return try vocabulary.get(id: item.id)!
    }
}

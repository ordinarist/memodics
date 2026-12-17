import Foundation

/// Persistence for Leitner review cards and the review log.
///
/// Review never writes `vocabulary.lookup_count`, `last_seen_at` or `status`, and
/// never deletes anything. Local-only: no network.
public final class ReviewService {

    private let db: Database
    private let now: () -> Date
    private let calendar: Calendar

    public init(database: Database, now: @escaping () -> Date = { Date() },
                calendar: Calendar = .current) {
        self.db = database
        self.now = now
        self.calendar = calendar
    }

    // MARK: - Queries

    public func card(vocabularyId: Int64) throws -> ReviewCard? {
        try db.query("SELECT \(Self.cardColumns) FROM review_card WHERE vocabulary_id = ?",
                     [.int(vocabularyId)], map: Self.mapCard).first
    }

    /// Cards of still-learning words that are due now, most overdue first.
    public func dueCards() throws -> [ReviewCard] {
        try db.query("""
            SELECT \(Self.qualifiedCardColumns) FROM review_card c
            JOIN vocabulary v ON v.id = c.vocabulary_id
            WHERE v.status = 'learning' AND c.due_at <= ?
            ORDER BY c.due_at ASC, c.box ASC, c.vocabulary_id ASC
            """, [.double(now().timeIntervalSince1970)], map: Self.mapCard)
    }

    /// Learning words that have no card yet, most-looked-up first.
    public func newCandidates(limit: Int, excluding: Set<Int64> = []) throws -> [VocabularyItem] {
        var sql = """
            SELECT \(VocabularyService.columns) FROM vocabulary
            WHERE status = 'learning'
              AND id NOT IN (SELECT vocabulary_id FROM review_card)
            """
        var params: [SQLValue] = []
        if !excluding.isEmpty {
            sql += " AND id NOT IN (\(Array(repeating: "?", count: excluding.count).joined(separator: ", ")))"
            params += excluding.sorted().map { SQLValue.int($0) }
        }
        sql += " ORDER BY lookup_count DESC, last_seen_at DESC LIMIT ?"
        params.append(.int(Int64(limit)))
        return try db.query(sql, params, map: VocabularyService.mapRow)
    }

    /// Cards introduced since the current review day began.
    public func introducedToday() throws -> Int {
        let start = LeitnerSchedule.reviewDayStart(for: now(), calendar: calendar)
        return try db.query("SELECT COUNT(*) FROM review_card WHERE introduced_at >= ?",
                            [.double(start.timeIntervalSince1970)]) { $0.intValue(0) }.first ?? 0
    }

    public func counts(newPerDay: Int) throws -> ReviewCounts {
        let due = try dueCards().count
        let eligibleNew = try db.queryScalarInt("""
            SELECT COUNT(*) FROM vocabulary
            WHERE status = 'learning' AND id NOT IN (SELECT vocabulary_id FROM review_card)
            """)
        let allowance = max(0, newPerDay - (try introducedToday()))
        return ReviewCounts(due: due, newAvailable: min(allowance, eligibleNew))
    }

    /// Earliest upcoming due time among learning cards, and how many cards share it.
    public func nextDue() throws -> (dueAt: Date, count: Int)? {
        try db.query("""
            SELECT c.due_at, COUNT(*) FROM review_card c
            JOIN vocabulary v ON v.id = c.vocabulary_id
            WHERE v.status = 'learning' AND c.due_at > ?
            GROUP BY c.due_at ORDER BY c.due_at ASC LIMIT 1
            """, [.double(now().timeIntervalSince1970)]) {
            (dueAt: $0.date(0), count: $0.intValue(1))
        }.first
    }

    // MARK: - Contexts

    /// One context per occurrence, oldest first. Reads `sentence_cache` directly (not through
    /// `CacheService.get`, which would bump `last_used_at`), so building cards has no side effects.
    public func contexts(for item: VocabularyItem) throws -> [ReviewContext] {
        let rows = try db.query("""
            SELECT o.surface_form, o.context, l.source_application, l.normalized_text
            FROM vocabulary_occurrence o
            JOIN lookup l ON l.id = o.lookup_id
            WHERE o.vocabulary_id = ?
            ORDER BY o.created_at ASC, o.id ASC
            """, [.int(item.id)]) {
            (surface: $0.string(0), text: $0.stringOptional(1),
             source: $0.stringOptional(2), normalized: $0.string(3))
        }
        return try rows.map { row in
            ReviewContext(surfaceForm: row.surface, text: row.text, sourceApplication: row.source,
                          contextualMeaning: try contextualMeaning(of: item, inNormalizedText: row.normalized))
        }
    }

    /// Every other vocabulary row, any status — raw material for choice-mode distractors.
    public func distractorPool(excluding vocabularyId: Int64) throws -> [VocabularyItem] {
        try db.query("SELECT \(VocabularyService.columns) FROM vocabulary WHERE id != ? ORDER BY id ASC",
                     [.int(vocabularyId)], map: VocabularyService.mapRow)
    }

    private func contextualMeaning(of item: VocabularyItem, inNormalizedText normalized: String) throws -> String? {
        let hash = CacheKey.hash(ofNormalizedText: normalized)
        guard let json = try db.query("SELECT analysis_json FROM sentence_cache WHERE text_hash = ?",
                                      [.text(hash)], map: { $0.string(0) }).first else { return nil }
        return AnalysisCodec.decode(json).first {
            VocabularyService.canonicalLemma($0.lemma) == item.lemma && $0.type == item.type
        }?.meaning
    }

    // MARK: - Answers

    /// Records one answer atomically: the card upsert and its log row commit together, and the
    /// connection is held for the whole unit so concurrent lookup writes are never rolled back with it.
    @discardableResult
    public func record(_ answer: ReviewAnswer) throws -> ReviewOutcome {
        try db.transaction { try unsafeRecord(answer) }
    }

    /// Runs inside `record`'s transaction.
    private func unsafeRecord(_ answer: ReviewAnswer) throws -> ReviewOutcome {
        let timestamp = now()
        let existing = try card(vocabularyId: answer.vocabularyId)
        let boxBefore = existing?.box ?? 1

        if answer.isRelearn {
            try insertLog(answer, at: timestamp, boxBefore: boxBefore, boxAfter: boxBefore)
            let unchanged = existing ?? ReviewCard(
                vocabularyId: answer.vocabularyId, box: 1, dueAt: timestamp, introducedAt: timestamp,
                lastReviewedAt: nil, reviewCount: 0, lapseCount: 0)
            return ReviewOutcome(card: unchanged, graduated: false)
        }

        let step = LeitnerSchedule.next(box: boxBefore, result: answer.result)
        let updated = ReviewCard(
            vocabularyId: answer.vocabularyId,
            box: step.box,
            dueAt: LeitnerSchedule.dueDate(afterDays: LeitnerSchedule.intervalDays(forBox: step.box),
                                           from: timestamp, calendar: calendar),
            introducedAt: existing?.introducedAt ?? timestamp,
            lastReviewedAt: timestamp,
            reviewCount: (existing?.reviewCount ?? 0) + 1,
            lapseCount: (existing?.lapseCount ?? 0) + (answer.result == .forgot ? 1 : 0))

        try db.run("""
            INSERT INTO review_card (vocabulary_id, box, due_at, introduced_at, last_reviewed_at, review_count, lapse_count)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(vocabulary_id) DO UPDATE SET
                box = excluded.box,
                due_at = excluded.due_at,
                last_reviewed_at = excluded.last_reviewed_at,
                review_count = excluded.review_count,
                lapse_count = excluded.lapse_count
            """,
            [.int(updated.vocabularyId), .int(Int64(updated.box)),
             .double(updated.dueAt.timeIntervalSince1970),
             .double(updated.introducedAt.timeIntervalSince1970),
             .double(timestamp.timeIntervalSince1970),
             .int(Int64(updated.reviewCount)), .int(Int64(updated.lapseCount))])
        try insertLog(answer, at: timestamp, boxBefore: boxBefore, boxAfter: step.box)
        return ReviewOutcome(card: updated, graduated: step.graduated)
    }

    private func insertLog(_ answer: ReviewAnswer, at timestamp: Date, boxBefore: Int, boxAfter: Int) throws {
        try db.run("""
            INSERT INTO review_log (vocabulary_id, reviewed_at, mode, result, auto_graded, box_before, box_after, is_relearn, response_ms)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [.int(answer.vocabularyId), .double(timestamp.timeIntervalSince1970),
             .text(answer.mode.rawValue), .text(answer.result.rawValue),
             .int(answer.autoGraded ? 1 : 0), .int(Int64(boxBefore)), .int(Int64(boxAfter)),
             .int(answer.isRelearn ? 1 : 0),
             answer.responseMs.map { SQLValue.int(Int64($0)) } ?? .null])
    }

    // MARK: - Row mapping

    private static let cardColumns =
        "vocabulary_id, box, due_at, introduced_at, last_reviewed_at, review_count, lapse_count"
    private static let qualifiedCardColumns =
        "c.vocabulary_id, c.box, c.due_at, c.introduced_at, c.last_reviewed_at, c.review_count, c.lapse_count"

    /// Clamps out-of-range values (only reachable by editing the database by hand) so nothing
    /// downstream can trap on them: box 1…5, counts ≥ 0 (SPEC §24).
    private static func mapCard(_ r: Row) -> ReviewCard {
        ReviewCard(vocabularyId: r.int(0), box: min(max(r.intValue(1), 1), LeitnerSchedule.maxBox), dueAt: r.date(2),
                   introducedAt: r.date(3), lastReviewedAt: r.dateOptional(4),
                   reviewCount: max(0, r.intValue(5)), lapseCount: max(0, r.intValue(6)))
    }
}

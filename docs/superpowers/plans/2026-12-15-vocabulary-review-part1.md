# Vocabulary Review — Part 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user review their recorded vocabulary with a Leitner flashcard system built from their own reading sentences, reminded by native notifications and reachable without the menu-bar icon.

**Architecture:** All scheduling, card building, answer checking, session queueing and reminder decisions live in a new AppKit-free `MemodicsCore/Review/` module, written test-first against an in-memory SQLite (schema v3 adds `review_card` + `review_log`, additive only). A Core `ReviewEngine` orchestrates them so the macOS layer stays thin: a SwiftUI review window, a reworked `UserNotifier` (delegate + actions), a `ReminderController` timer, a menu item, and Settings fields. `ReviewSnapshot` (spec §7) is deferred to the Part 2 (widget) plan; Part 1 surfaces counts through `ReviewCounts`.

**Tech Stack:** Swift 5 language mode, SwiftPM, system SQLite, SwiftUI/AppKit, UserNotifications, XCTest. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-15-vocabulary-review-design.md` (Part 1 only; Part 2 widget is a separate later plan; **no review hotkey**).

## Global Constraints

- Swift 5 language mode; no external dependencies; macOS 14 minimum (`Package.swift` unchanged).
- `MemodicsCore` stays AppKit-free; every Core behavior gets its failing test first (CLAUDE.md TDD rule).
- Review code **never writes** `vocabulary.lookup_count`, `vocabulary.last_seen_at` or `vocabulary.status` (only the explicit "Mark as understood" button calls the existing `VocabularyService.markUnderstood`). Nothing is ever deleted.
- **No network call** anywhere in review or reminders.
- Leitner: 5 boxes, intervals **1 / 3 / 7 / 16 / 35 days**; remembered → box+1 (box 5 stays 5 = graduation); forgot → box 1.
- Review day rolls over at **04:00 local time**; a card "due on day D" has `due_at` = 04:00 of D.
- Box 1–2 → choice mode; box 3–5 → typing mode; fallback → self-grade.
- New-card limit default **10**/day (Settings 0–50); "Learn more" adds **10**. A new word becomes a card on its **first answer**.
- Reminders: enabled by default; active hours default **09:00–22:00**; max **3**/day; ≥ **3 h** apart; "Later" snoozes **1 h**; none within **1 h** after a session ended or while the review window is open; evaluated every **15 min** and on wake.
- Time estimate **20 s per card**. Reminder body copy: `"12 cards to review · about 4 min"` / `"1 card to review · about 1 min"`; title `"Memodics"`.
- UI copy in **English**; meanings stay in the target language.
- No streaks, points, badges or celebration copy (SPEC §25 gamification exclusion stays).
- Errors in review/reminders are caught and logged; they never crash the app (SPEC §24).
- Never stage `.env.local` / `.envrc`; always `git add` explicit paths.

## Review Focus

1. **Words with no usable context** (legacy rows with no occurrence, or `context` NULL/empty) → the card still builds: choice/self-grade show meaning-only, typing shows hint + input with no sentence. Test: Task 5 `testWordWithoutContextStillBuildsTypingCard`.
2. **Surface forms containing regex metacharacters** ("C++", "e.g.", "U.S.") → cloze and highlight find them without crashing. Test: Task 5 `testExcerptHandlesRegexMetacharacters`.
3. **A long selection with no sentence punctuation** (a 900-char paragraph/code comment) → excerpt is ≤ 300 chars + ellipses and still contains the word. Test: Task 5 `testExcerptWindowsLongTextWithoutSentenceBreaks`.
4. **DST transition day** → the 04:00 rollover and due dates stay at 04:00 local on the right day. Test: Task 2 `testRolloverOnDSTSpringForwardDay`.
5. **Decomposed Unicode / smart punctuation in typed answers** (macOS input producing "cafe\u{301}", curly apostrophes "don’t") → normalized before comparison. Test: Task 6 `testNormalizesUnicodeCompositionAndSmartQuotes`.

---

## File Structure

**Create (Core):**
- `Sources/MemodicsCore/Review/LeitnerSchedule.swift` — `ReviewResult`, intervals, next box, 04:00 rollover math.
- `Sources/MemodicsCore/Review/ReviewModels.swift` — `ReviewCard`, `ReviewMode`, `ReviewAnswer`, `ReviewOutcome`, `ReviewCounts`, `ReviewContext`.
- `Sources/MemodicsCore/Review/ReviewService.swift` — all review SQL.
- `Sources/MemodicsCore/Review/ReviewCardBuilder.swift` — `ReviewSentence`, `ReviewCardContent`, `SeededGenerator`, builder.
- `Sources/MemodicsCore/Review/AnswerChecker.swift`
- `Sources/MemodicsCore/Review/ReviewSession.swift`
- `Sources/MemodicsCore/Review/ReviewEngine.swift`
- `Sources/MemodicsCore/Review/ReminderPolicy.swift`

**Create (tests):** `Tests/MemodicsCoreTests/ReviewTestSupport.swift`, `LeitnerScheduleTests.swift`, `ReviewServiceTests.swift`, `ReviewContextTests.swift`, `ReviewCardBuilderTests.swift`, `AnswerCheckerTests.swift`, `ReviewSessionTests.swift`, `ReviewEngineTests.swift`, `ReminderPolicyTests.swift`.

**Create (app):** `Sources/Memodics/UI/ReviewView.swift` (view model + view), `Sources/Memodics/App/ReminderController.swift`.

**Modify:** `Database/Schema.swift`, `Database/Database.swift`, `Services/VocabularyService.swift`, `Tests/.../DatabaseTests.swift`, `App/UserNotifier.swift`, `App/HUDNotifier.swift` (comment), `App/AppEnvironment.swift`, `App/AppDelegate.swift`, `App/MenuBarController.swift`, `App/SettingsStore.swift`, `UI/SettingsView.swift`, `UI/WindowControllers.swift`, `SPEC.md`, `ACCEPTANCE.md`, `README.md`, `CLAUDE.md`.

---

### Task 1: Branch + schema v3

**Files:**
- Modify: `Sources/MemodicsCore/Database/Schema.swift`, `Sources/MemodicsCore/Database/Database.swift:57,107-115`
- Test: `Tests/MemodicsCoreTests/DatabaseTests.swift`

**Interfaces:**
- Produces: tables `review_card`, `review_log` exactly as in the spec §6 SQL; `Database.currentSchemaVersion == 3`.

- [ ] **Step 1: Create the branch and commit the design + plan**

```bash
git checkout -b feat/vocabulary-review
git add docs/superpowers/specs/2026-12-15-vocabulary-review-design.md docs/superpowers/plans/2026-12-15-vocabulary-review-part1.md
git commit -m "docs: add vocabulary review design and part 1 plan"
```

- [ ] **Step 2: Write the failing tests** (append to `DatabaseTests`; update `testSchemaV2AddsCefrColumn`'s `XCTAssertEqual(db.schemaVersion, 2)` to `3`)

```swift
func testSchemaV3CreatesReviewTables() throws {
    let db = try Database.inMemory()
    XCTAssertEqual(db.schemaVersion, 3)
    let tables = try db.tableNames()
    XCTAssertTrue(tables.contains("review_card"))
    XCTAssertTrue(tables.contains("review_log"))
}

func testV2DatabaseMigratesToV3KeepingRows() throws {
    let path = NSTemporaryDirectory() + "memodics-v2-\(UUID().uuidString).sqlite"
    defer { try? FileManager.default.removeItem(atPath: path) }
    let first = try Database(path: path)
    // Simulate a v2 database: drop the v3 tables and rewind the version.
    try first.execute("DROP TABLE review_log; DROP TABLE review_card; PRAGMA user_version = 2;")
    try first.run("""
        INSERT INTO vocabulary (lemma, type, meaning, translation, lookup_count, status, first_seen_at, last_seen_at)
        VALUES ('keep', 'word', 'm', 't', 7, 'understood', 1, 2)
        """)
    let reopened = try Database(path: path)
    XCTAssertEqual(reopened.schemaVersion, 3)
    XCTAssertTrue(try reopened.tableNames().contains("review_card"))
    let row = try reopened.query("SELECT lookup_count, status FROM vocabulary WHERE lemma = 'keep'") {
        ($0.intValue(0), $0.string(1)) }.first
    XCTAssertEqual(row?.0, 7)
    XCTAssertEqual(row?.1, "understood")
}
```

- [ ] **Step 3: Run to verify failure**

Run: `swift test --filter DatabaseTests`
Expected: FAIL — schemaVersion is 2, tables missing.

- [ ] **Step 4: Implement** — add `static let v3` to `Schema` with the spec §6 SQL verbatim (both tables + both indexes); set `currentSchemaVersion = 3`; add `case 3: try unsafeExecute(Schema.v3)` in `applyMigration`.

- [ ] **Step 5: Run to verify pass**

Run: `swift test --filter DatabaseTests`
Expected: PASS (all DatabaseTests).

- [ ] **Step 6: Commit**

```bash
git add Sources/MemodicsCore/Database/Schema.swift Sources/MemodicsCore/Database/Database.swift Tests/MemodicsCoreTests/DatabaseTests.swift
git commit -m "feat(core): schema v3 adds review_card and review_log"
```

---

### Task 2: LeitnerSchedule

**Files:**
- Create: `Sources/MemodicsCore/Review/LeitnerSchedule.swift`
- Test: `Tests/MemodicsCoreTests/LeitnerScheduleTests.swift`, `Tests/MemodicsCoreTests/ReviewTestSupport.swift`

**Interfaces:**
- Produces:
  - `public enum ReviewResult: String, Codable, Sendable { case remembered, forgot }`
  - `public enum LeitnerSchedule` with `static let intervalsInDays = [1, 3, 7, 16, 35]`, `static let maxBox = 5`, `static let rolloverHour = 4`,
    `static func intervalDays(forBox box: Int) -> Int` (box clamped to 1…5),
    `static func next(box: Int, result: ReviewResult) -> (box: Int, graduated: Bool)`,
    `static func reviewDayStart(for date: Date, calendar: Calendar) -> Date`,
    `static func dueDate(afterDays days: Int, from now: Date, calendar: Calendar) -> Date`.
  - Test helpers (in `ReviewTestSupport.swift`): `let utcCalendar: Calendar` (gregorian, UTC) and `func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0, in calendar: Calendar = utcCalendar) -> Date`.

- [ ] **Step 1: Write the failing tests**

```swift
final class LeitnerScheduleTests: XCTestCase {
    func testIntervals() {
        XCTAssertEqual((1...5).map(LeitnerSchedule.intervalDays(forBox:)), [1, 3, 7, 16, 35])
    }
    func testRememberedPromotesAndBox5Graduates() {
        XCTAssertTrue(LeitnerSchedule.next(box: 1, result: .remembered) == (2, false))
        XCTAssertTrue(LeitnerSchedule.next(box: 4, result: .remembered) == (5, false))
        XCTAssertTrue(LeitnerSchedule.next(box: 5, result: .remembered) == (5, true))
    }
    func testForgotResetsToBox1() {
        XCTAssertTrue(LeitnerSchedule.next(box: 4, result: .forgot) == (1, false))
        XCTAssertTrue(LeitnerSchedule.next(box: 5, result: .forgot) == (1, false))
    }
    func testRolloverAt0400() {
        let c = utcCalendar
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 12, 15, 3, 59), calendar: c), date(2026, 12, 14, 4))
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 12, 15, 4, 0), calendar: c), date(2026, 12, 15, 4))
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 12, 15, 23, 59), calendar: c), date(2026, 12, 15, 4))
    }
    func testDueDateIs0400OfTargetDay() {
        let c = utcCalendar
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 1, from: date(2026, 12, 15, 23, 30), calendar: c), date(2026, 12, 16, 4))
        // 03:30 still belongs to the previous review day.
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 1, from: date(2026, 12, 16, 3, 30), calendar: c), date(2026, 12, 16, 4))
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 35, from: date(2026, 12, 15, 10), calendar: c), date(2027, 1, 19, 4))
    }
    func testRolloverOnDSTSpringForwardDay() {
        var ny = Calendar(identifier: .gregorian); ny.timeZone = TimeZone(identifier: "America/New_York")!
        // 2026-03-08: clocks jump 02:00 → 03:00 local.
        XCTAssertEqual(LeitnerSchedule.reviewDayStart(for: date(2026, 3, 8, 12, in: ny), calendar: ny), date(2026, 3, 8, 4, in: ny))
        XCTAssertEqual(LeitnerSchedule.dueDate(afterDays: 1, from: date(2026, 3, 7, 22, in: ny), calendar: ny), date(2026, 3, 8, 4, in: ny))
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter LeitnerScheduleTests`
Expected: FAIL — `LeitnerSchedule` not found.

- [ ] **Step 3: Implement** in `LeitnerSchedule.swift`. `reviewDayStart`: subtract `rolloverHour` hours, take `calendar.startOfDay`, then `calendar.date(bySettingHour: 4, minute: 0, second: 0, of:)` (not "+4 hours", which breaks on DST days). `dueDate`: `calendar.date(byAdding: .day, value: days, to: reviewDayStart(for: now))`, then re-pin to 04:00 with `date(bySettingHour:)`.

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter LeitnerScheduleTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/LeitnerSchedule.swift Tests/MemodicsCoreTests/LeitnerScheduleTests.swift Tests/MemodicsCoreTests/ReviewTestSupport.swift
git commit -m "feat(core): Leitner schedule with 04:00 day rollover"
```

---

### Task 3: ReviewService — cards, answers, counts, re-learn reset

**Files:**
- Create: `Sources/MemodicsCore/Review/ReviewModels.swift`, `Sources/MemodicsCore/Review/ReviewService.swift`
- Modify: `Sources/MemodicsCore/Database/Database.swift` (add `Row.dateOptional`), `Sources/MemodicsCore/Services/VocabularyService.swift` (make `columns`/`mapRow` internal; `markLearning` reset)
- Test: `Tests/MemodicsCoreTests/ReviewServiceTests.swift`, `Tests/MemodicsCoreTests/ReviewTestSupport.swift`

**Interfaces:**
- Consumes: `LeitnerSchedule`, `ReviewResult` (Task 2).
- Produces:
  - `public enum ReviewMode: String, Sendable { case choice, typing, selfGrade = "self" }`
  - `public struct ReviewCard: Equatable, Sendable { vocabularyId: Int64; box: Int; dueAt: Date; introducedAt: Date; lastReviewedAt: Date?; reviewCount: Int; lapseCount: Int }` (public memberwise init)
  - `public struct ReviewAnswer: Sendable { vocabularyId: Int64; mode: ReviewMode; result: ReviewResult; autoGraded: Bool; isRelearn: Bool; responseMs: Int? }` (public init, `isRelearn` default `false`, `responseMs` default `nil`)
  - `public struct ReviewOutcome: Equatable, Sendable { card: ReviewCard; graduated: Bool }`
  - `public struct ReviewCounts: Equatable, Sendable { due: Int; newAvailable: Int; var total: Int; static let secondsPerCard = 20; var estimatedMinutes: Int; var reminderBody: String }` with `public init(due: Int, newAvailable: Int)`
  - `Row.dateOptional(_ index: Int32) -> Date?`
  - `public final class ReviewService`:
    - `init(database: Database, now: @escaping () -> Date = { Date() }, calendar: Calendar = .current)`
    - `func card(vocabularyId: Int64) throws -> ReviewCard?`
    - `func dueCards() throws -> [ReviewCard]` — learning only, `due_at <= now`, ordered `due_at ASC, box ASC, vocabulary_id ASC`
    - `func newCandidates(limit: Int, excluding: Set<Int64> = []) throws -> [VocabularyItem]` — learning, no card, `lookup_count DESC, last_seen_at DESC`
    - `func introducedToday() throws -> Int` — cards with `introduced_at >= reviewDayStart(now)`
    - `func counts(newPerDay: Int) throws -> ReviewCounts` — `newAvailable = min(max(0, newPerDay - introducedToday), eligible new count)`
    - `func nextDue() throws -> (dueAt: Date, count: Int)?` — earliest future `due_at` among learning cards and how many share it
    - `@discardableResult func record(_ answer: ReviewAnswer) throws -> ReviewOutcome`

- [ ] **Step 1: Add test support** to `ReviewTestSupport.swift`:

```swift
struct ReviewFixture {
    let db: Database
    let clock: TestClock
    let vocabulary: VocabularyService
    let history: LookupHistoryService
    let cache: CacheService
    let review: ReviewService

    static func make(at start: Date = date(2026, 12, 15, 10)) throws -> ReviewFixture
    /// Upserts the word, bumps lookup_count `lookups` times; when `sentence` is non-nil also records a
    /// lookup (sourceApplication `source`), an occurrence (surface `surface ?? lemma`) and a sentence-cache
    /// entry whose analysis lists this word with meaning `contextualMeaning ?? meaning`.
    @discardableResult
    func addWord(_ lemma: String, meaning: String, type: VocabularyType = .word, cefr: CEFRLevel? = nil,
                 sentence: String? = nil, surface: String? = nil, source: String? = "Safari",
                 contextualMeaning: String? = nil, lookups: Int = 1) throws -> VocabularyItem
}
```

All services share `db`, `clock.now`, and `review` uses `utcCalendar`.

- [ ] **Step 2: Write the failing tests** in `ReviewServiceTests`:

```swift
func testFirstAnswerCreatesCardRememberedGoesToBox2() throws {
    let f = try ReviewFixture.make()
    let w = try f.addWord("phase out", meaning: "loại bỏ dần")
    let out = try f.review.record(ReviewAnswer(vocabularyId: w.id, mode: .choice, result: .remembered, autoGraded: true))
    XCTAssertEqual(out.card.box, 2)
    XCTAssertEqual(out.card.dueAt, date(2026, 12, 18, 4))
    XCTAssertEqual(out.card.introducedAt, f.clock.current)
    XCTAssertEqual(out.card.reviewCount, 1)
    XCTAssertFalse(out.graduated)
}
func testFirstAnswerForgotStaysBox1DueTomorrow() throws { /* box 1, dueAt 2026-12-16 04:00, lapseCount 1 */ }
func testBox5RememberedGraduatesAndStaysBox5() throws {
    // raw INSERT into review_card: box 5, due_at 0, introduced_at 0, review_count 4
    // record(.remembered) at 2026-12-15 10:00 → box 5, graduated true, dueAt 2027-01-19 04:00, reviewCount 5
}
func testRelearnAnswerIsLoggedButDoesNotChangeCard() throws {
    // forgot → card A; then record(isRelearn: true, .remembered) → card unchanged (box, dueAt, reviewCount);
    // review_log has 2 rows, the second with is_relearn = 1 and box_before == box_after
}
func testLogRowCapturesModeResultAutoGradedBoxesAndResponseTime() throws { /* SELECT * FROM review_log */ }
func testRecordNeverTouchesVocabularyColumns() throws {
    // capture lookup_count, last_seen_at, status before; record remembered + forgot; assert identical after
}
func testDueCardsExcludeFutureAndUnderstoodAndAreOrdered() throws {
    // three cards: overdue (box 2), due today (box 1), future; plus one due but understood.
    // dueCards() == [overdue, dueToday] by vocabularyId
}
func testNewCandidatesOrderedByLookupsExcludingCardsUnderstoodAndExcluded() throws {
    // words with lookups 1, 5, 3; one already a card; one understood; excluding: [id of lookups=5]
    // newCandidates(limit: 10, excluding:) returns [lookups 3, lookups 1]
}
func testCountsCapNewByDailyLimitMinusIntroducedToday() throws {
    // 12 eligible new words, newPerDay 10, 3 answered today → newAvailable 7; due counted separately
    XCTAssertEqual(try f.review.counts(newPerDay: 10), ReviewCounts(due: 0, newAvailable: 7))
}
func testIntroducedTodayUsesRollover() throws {
    // fixture at 2026-12-16 02:00; answer one new word → introducedToday() == 1
    // advance clock to 2026-12-16 04:00 → introducedToday() == 0
}
func testNextDueReturnsEarliestFutureDayAndCount() throws { /* two cards due 12-18 04:00, one 12-22 → (12-18 04:00, 2) */ }
func testReminderBodyAndEstimate() {
    XCTAssertEqual(ReviewCounts(due: 9, newAvailable: 3).reminderBody, "12 cards to review · about 4 min")
    XCTAssertEqual(ReviewCounts(due: 1, newAvailable: 0).reminderBody, "1 card to review · about 1 min")
    XCTAssertEqual(ReviewCounts(due: 0, newAvailable: 0).estimatedMinutes, 0)
}
func testMarkLearningAfterUnderstoodResetsCardToBox1DueNow() throws {
    // card at box 4; vocabulary.markUnderstood; vocabulary.markLearning → card.box == 1, card.dueAt == clock.current
}
func testMarkLearningOnLearningItemLeavesCardAlone() throws { /* card at box 3 stays box 3 */ }
```

(Fill the commented tests with the stated setup and assertions; each comment lists the exact expected values.)

- [ ] **Step 3: Run to verify failure**

Run: `swift test --filter ReviewServiceTests`
Expected: FAIL — `ReviewService` / `ReviewFixture` not found.

- [ ] **Step 4: Implement** `ReviewModels.swift` and `ReviewService.swift`.
  - `ReviewCounts.estimatedMinutes`: `0` when `total == 0`, else `max(1, ceil(total * 20 / 60))`. `reminderBody`: `"\(total) card\(total == 1 ? "" : "s") to review · about \(estimatedMinutes) min"`.
  - `record`: existing card → `boxBefore = card.box`; none → new card, `boxBefore = 1`, `introducedAt = now`. If `isRelearn`, only insert the log row (`box_after = box_before`) and return the unchanged card with `graduated: false`. Otherwise apply `LeitnerSchedule.next`, `dueAt = dueDate(afterDays: intervalDays(forBox: newBox), from: now)`, `reviewCount += 1`, `lapseCount += 1` on forgot, `lastReviewedAt = now`; upsert `review_card` (`INSERT … ON CONFLICT(vocabulary_id) DO UPDATE`), insert `review_log`. Do both writes inside `BEGIN;` … `COMMIT;` via `db.execute`/`db.run`, issuing `ROLLBACK;` in a `catch` before rethrowing, so a failed log insert can't leave a half-updated card.
  - `newCandidates`: reuse `VocabularyService.columns`/`mapRow` (drop their `private`); build `NOT IN (?, ?, …)` only when `excluding` is non-empty.
  - `VocabularyService.markLearning(id:)`: read current status; run the existing update; if the previous status was `understood`, `UPDATE review_card SET box = 1, due_at = ? WHERE vocabulary_id = ?` with `now()`.

- [ ] **Step 5: Run to verify pass**

Run: `swift test --filter ReviewServiceTests && swift test`
Expected: PASS, and all pre-existing tests still pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/MemodicsCore/Review/ReviewModels.swift Sources/MemodicsCore/Review/ReviewService.swift Sources/MemodicsCore/Database/Database.swift Sources/MemodicsCore/Services/VocabularyService.swift Tests/MemodicsCoreTests/ReviewServiceTests.swift Tests/MemodicsCoreTests/ReviewTestSupport.swift
git commit -m "feat(core): ReviewService records answers, schedules cards, counts work"
```

---

### Task 4: Review contexts with per-sentence meaning

**Files:**
- Modify: `Sources/MemodicsCore/Review/ReviewModels.swift`, `Sources/MemodicsCore/Review/ReviewService.swift`
- Test: `Tests/MemodicsCoreTests/ReviewContextTests.swift`

**Interfaces:**
- Produces:
  - `public struct ReviewContext: Equatable, Sendable { surfaceForm: String; text: String?; sourceApplication: String?; contextualMeaning: String? }`
  - `ReviewService.contexts(for item: VocabularyItem) throws -> [ReviewContext]` — one per occurrence, ordered `occurrence.created_at ASC, occurrence.id ASC`.
  - `ReviewService.distractorPool(excluding vocabularyId: Int64) throws -> [VocabularyItem]` — every other vocabulary row (any status).

- [ ] **Step 1: Write the failing tests**

```swift
func testContextCarriesSurfaceTextSourceAndSentenceMeaning() throws {
    let f = try ReviewFixture.make()
    let bank = try f.addWord("bank", meaning: "ngân hàng", sentence: "She sat on the river bank.",
                             source: "Safari", contextualMeaning: "bờ sông")
    let ctx = try f.review.contexts(for: bank)
    XCTAssertEqual(ctx, [ReviewContext(surfaceForm: "bank", text: "She sat on the river bank.",
                                       sourceApplication: "Safari", contextualMeaning: "bờ sông")])
}
func testContextualMeaningMatchesLemmaCaseInsensitivelyAndByType() throws {
    // cache analysis lists ("Bank", .word, "bờ sông") and ("bank", .phrase, "x") → contextualMeaning "bờ sông"
}
func testContextualMeaningNilWhenCacheEntryMissing() throws {
    // record lookup + occurrence without a sentence_cache row → contextualMeaning nil
}
func testContextsDoNotTouchCacheLastUsedAt() throws {
    // read sentence_cache.last_used_at before/after contexts(for:) after advancing the clock → unchanged
}
func testDistractorPoolExcludesOnlyTheItem() throws { /* 3 words incl. one understood → pool of the other 2 */ }
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter ReviewContextTests`
Expected: FAIL — `contexts(for:)` not found.

- [ ] **Step 3: Implement.** Query occurrences joined to `lookup` (for `source_application`, `normalized_text`). For each, read `analysis_json` directly with `SELECT analysis_json FROM sentence_cache WHERE text_hash = ?` using `CacheKey.hash(ofNormalizedText:)` (do **not** call `CacheService.get`, which writes `last_used_at`), decode with `AnalysisCodec.decode`, and take the first entry whose `VocabularyService.canonicalLemma(lemma) == item.lemma && type == item.type`.

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter ReviewContextTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/ReviewModels.swift Sources/MemodicsCore/Review/ReviewService.swift Tests/MemodicsCoreTests/ReviewContextTests.swift
git commit -m "feat(core): review contexts resolve the meaning used in each sentence"
```

---

### Task 5: ReviewCardBuilder

**Files:**
- Create: `Sources/MemodicsCore/Review/ReviewCardBuilder.swift`
- Test: `Tests/MemodicsCoreTests/ReviewCardBuilderTests.swift`

**Interfaces:**
- Consumes: `VocabularyItem`, `ReviewContext`, `ReviewMode`.
- Produces:
  - `public struct ReviewSentence: Equatable, Sendable { before: String; focus: String; after: String }` — for typing, `focus == ReviewCardBuilder.blank`.
  - `public struct ReviewCardContent: Equatable, Sendable { vocabularyId: Int64; lemma: String; type: VocabularyType; meaning: String; mode: ReviewMode; sentence: ReviewSentence?; sourceApplication: String?; choices: [String]; correctChoiceIndex: Int?; hint: String?; acceptedAnswers: [String] }`
  - `public struct SeededGenerator: RandomNumberGenerator { init(seed: UInt64) }` (SplitMix64)
  - `public enum ReviewCardBuilder` with `static let blank = "______"`, `static let maxExcerptLength = 300`,
    `static func build(item: VocabularyItem, box: Int, reviewCount: Int, contexts: [ReviewContext], distractorPool: [VocabularyItem], seed: UInt64) -> ReviewCardContent`,
    `static func excerpt(of text: String, around term: String, maxLength: Int = maxExcerptLength) -> ReviewSentence?`,
    `static func hint(meaning: String, answer: String) -> String`,
    `static func distractors(for item: VocabularyItem, excludingMeanings: [String], pool: [VocabularyItem], count: Int, seed: UInt64) -> [String]`.

Rules (from spec §3): mode = box ≤ 2 → `.choice`, else `.typing`; `.choice` with < 3 distractors → `.selfGrade`. Context = usable contexts (non-empty `text`) at index `reviewCount % usable.count`. `meaning = context?.contextualMeaning ?? item.meaning`. Accepted answers = [context surface, lemma, other surfaces], de-duplicated case-insensitively, order kept. Typing sentence = excerpt with focus replaced by `blank`; `nil` if the term can't be located (try surface, then lemma). Hint uses the located text (or the lemma when no sentence). Choice/self sentence = excerpt with the found text as focus; if not found, `ReviewSentence(before: <first 300 chars of text, "…" if cut>, focus: "", after: "")`; no context → `nil`.

- [ ] **Step 1: Write the failing tests**

```swift
func testBox1And2AreChoiceWithFourShuffledOptionsIncludingCorrectOnce() {
    let c = ReviewCardBuilder.build(item: phaseOut, box: 2, reviewCount: 0, contexts: [euContext],
                                    distractorPool: pool, seed: 42)
    XCTAssertEqual(c.mode, .choice)
    XCTAssertEqual(c.choices.count, 4)
    XCTAssertEqual(c.choices.filter { $0 == "loại bỏ dần" }.count, 1)
    XCTAssertEqual(c.choices[c.correctChoiceIndex!], "loại bỏ dần")
    XCTAssertEqual(c.sentence, ReviewSentence(before: "The EU plans to ", focus: "phase out", after: " coal power plants by 2030."))
}
func testSameSeedSameOrderDifferentSeedCanDiffer() { /* build twice seed 42 → equal; some seed in 1...20 gives a different order */ }
func testFewerThanThreeDistractorsFallsBackToSelfGrade() { /* pool of 2 → mode .selfGrade, choices empty */ }
func testDistractorsPreferSameTypeThenNearestCEFRAndSkipDuplicateMeanings() {
    // item: phrasal verb B2. pool: phrasal B2 "a", phrasal C2 "b", word B2 "c", phrasal B1 "loại bỏ dần" (dup), phrasal B2 "a" (dup text)
    XCTAssertEqual(Set(ReviewCardBuilder.distractors(for: item, excludingMeanings: ["loại bỏ dần"], pool: pool, count: 3, seed: 1)),
                   ["a", "b", "c"])  // dup meanings excluded; "c" (other type) only fills the 3rd slot
}
func testBox3IsTypingWithBlankAndHint() {
    let c = ReviewCardBuilder.build(item: phaseOut, box: 3, reviewCount: 0, contexts: [euContext], distractorPool: pool, seed: 1)
    XCTAssertEqual(c.mode, .typing)
    XCTAssertEqual(c.sentence, ReviewSentence(before: "The EU plans to ", focus: "______", after: " coal power plants by 2030."))
    XCTAssertEqual(c.hint, "loại bỏ dần · p… o…")
    XCTAssertEqual(c.acceptedAnswers, ["phase out"])
}
func testTypingWithoutLocatableTermShowsNoSentence() {
    // context "Take it into account." for lemma "take into account" → sentence nil, hint "… · t… i… a…"
}
func testUsesContextualMeaningAndRotatesContexts() {
    // two contexts with contextual meanings "bờ sông" / "ngân hàng"; reviewCount 0 → first, 1 → second
}
func testAcceptedAnswersIncludeSurfaceLemmaAndOtherSurfaces() { /* surfaces "withdrew","withdrawn", lemma "withdraw" → ["withdrew","withdraw","withdrawn"] */ }
func testExcerptPicksTheSentenceContainingTheTerm() {
    XCTAssertEqual(ReviewCardBuilder.excerpt(of: "First one. The EU will phase out coal. Last.", around: "phase out"),
                   ReviewSentence(before: "The EU will ", focus: "phase out", after: " coal."))
}
func testExcerptMatchesWholeWordsCaseInsensitively() { /* term "out" in "About it. Out we go." → focus "Out" in sentence 2 */ }
// Review Focus
func testWordWithoutContextStillBuildsTypingCard() { /* contexts [] or text nil → typing, sentence nil, hint present */ }
func testExcerptHandlesRegexMetacharacters() {
    XCTAssertEqual(ReviewCardBuilder.excerpt(of: "I write C++ daily.", around: "C++")?.focus, "C++")
    XCTAssertEqual(ReviewCardBuilder.excerpt(of: "Use it, e.g. here.", around: "e.g.")?.focus, "e.g.")
}
func testExcerptWindowsLongTextWithoutSentenceBreaks() {
    let text = String(repeating: "word ", count: 90) + "ubiquitous " + String(repeating: "word ", count: 90)
    let e = ReviewCardBuilder.excerpt(of: text, around: "ubiquitous")!
    XCTAssertEqual(e.focus, "ubiquitous")
    XCTAssertLessThanOrEqual((e.before + e.focus + e.after).count, 302) // 300 + two ellipses
    XCTAssertTrue(e.before.hasPrefix("…")); XCTAssertTrue(e.after.hasSuffix("…"))
}
```

(`phaseOut` = phrasal verb B2 "phase out" / "loại bỏ dần"; `euContext` = `ReviewContext(surfaceForm: "phase out", text: "The EU plans to phase out coal power plants by 2030.", sourceApplication: "Safari", contextualMeaning: "loại bỏ dần")`; `pool` = 4 other phrasal verbs with distinct meanings. Define them as fixtures in the test file.)

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter ReviewCardBuilderTests`
Expected: FAIL — `ReviewCardBuilder` not found.

- [ ] **Step 3: Implement.**
  - Term match: `NSRegularExpression` pattern `(?<![\p{L}\p{N}])` + `NSRegularExpression.escapedPattern(for: term)` + `(?![\p{L}\p{N}])`, options `.caseInsensitive` (lookarounds instead of `\b`, so "C++" matches).
  - Sentence: `enumerateSubstrings(in:options: .bySentences)`; take the sentence(s) covering the match range; trim whitespace.
  - Over-long sentence: a `maxLength` window centred on the match, prefix/suffix `"…"` where cut.
  - Meaning comparisons for duplicates: lowercase, trim, collapse whitespace.
  - Distractor ranking key: `(type == item.type ? 0 : 1, cefrDistance, seededTieBreak)`; `cefrDistance = |ordinal(a) − ordinal(b)|`, or `3` when either level is nil.
  - SplitMix64 `next()`:

```swift
state &+= 0x9E3779B97F4A7C15
var z = state
z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
return z ^ (z >> 31)
```

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter ReviewCardBuilderTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/ReviewCardBuilder.swift Tests/MemodicsCoreTests/ReviewCardBuilderTests.swift
git commit -m "feat(core): build choice/typing/self-grade cards from reading contexts"
```

---

### Task 6: AnswerChecker

**Files:**
- Create: `Sources/MemodicsCore/Review/AnswerChecker.swift`
- Test: `Tests/MemodicsCoreTests/AnswerCheckerTests.swift`

**Interfaces:**
- Produces:
  - `public enum AnswerVerdict: Equatable, Sendable { case correct; case almost(expected: String); case wrong(expected: String) }`
  - `public enum AnswerChecker` with `static func normalize(_ s: String) -> String`, `static func check(_ input: String, accepted: [String]) -> AnswerVerdict`, `static func editDistance(_ a: String, _ b: String) -> Int`.
  - `AnswerVerdict.suggestedResult: ReviewResult` — `.correct`/`.almost` → `.remembered`, `.wrong` → `.forgot`.

Rules: normalize = NFC (`precomposedStringWithCanonicalMapping`), trim, lowercase, collapse whitespace, `’ ‘` → `'`, `“ ”` → `"`, strip trailing `. , ! ? ; :`. Empty → `.wrong(expected: accepted[0])`. Exact match with any accepted → `.correct`. Else first accepted whose normalized length ≥ 5 and distance ≤ 1 → `.almost(expected: thatAccepted)`. Else `.wrong(expected: accepted[0])`. `expected` keeps the accepted string's original form.

- [ ] **Step 1: Write the failing tests**

```swift
func testExactAfterNormalizationIsCorrect() {
    XCTAssertEqual(AnswerChecker.check("  Phase   OUT. ", accepted: ["phase out"]), .correct)
    XCTAssertEqual(AnswerChecker.check("withdrawn", accepted: ["withdrew", "withdraw", "withdrawn"]), .correct)
}
func testOneTypoOnLongAnswerIsAlmost() {
    XCTAssertEqual(AnswerChecker.check("ubiquitus", accepted: ["ubiquitous"]), .almost(expected: "ubiquitous"))
}
func testTypoOnShortAnswerIsWrong() { XCTAssertEqual(AnswerChecker.check("rin", accepted: ["run"]), .wrong(expected: "run")) }
func testSynonymIsWrong() { XCTAssertEqual(AnswerChecker.check("eliminate", accepted: ["phase out"]), .wrong(expected: "phase out")) }
func testEmptyIsWrong() { XCTAssertEqual(AnswerChecker.check("   ", accepted: ["phase out"]), .wrong(expected: "phase out")) }
func testSuggestedResult() {
    XCTAssertEqual(AnswerVerdict.correct.suggestedResult, .remembered)
    XCTAssertEqual(AnswerVerdict.almost(expected: "x").suggestedResult, .remembered)
    XCTAssertEqual(AnswerVerdict.wrong(expected: "x").suggestedResult, .forgot)
}
// Review Focus
func testNormalizesUnicodeCompositionAndSmartQuotes() {
    XCTAssertEqual(AnswerChecker.check("cafe\u{301}", accepted: ["café"]), .correct)
    XCTAssertEqual(AnswerChecker.check("don’t", accepted: ["don't"]), .correct)
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter AnswerCheckerTests`
Expected: FAIL — `AnswerChecker` not found.

- [ ] **Step 3: Implement** (Levenshtein over `Array(Character)`).

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter AnswerCheckerTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/AnswerChecker.swift Tests/MemodicsCoreTests/AnswerCheckerTests.swift
git commit -m "feat(core): typed-answer checker with typo tolerance"
```

---

### Task 7: ReviewSession queue

**Files:**
- Create: `Sources/MemodicsCore/Review/ReviewSession.swift`
- Test: `Tests/MemodicsCoreTests/ReviewSessionTests.swift`

**Interfaces:**
- Produces:
  - `public struct ReviewQueueItem: Equatable, Sendable { vocabularyId: Int64; isNew: Bool; isRelearn: Bool }`
  - `public struct ReviewSession: Equatable, Sendable` with `init(dueIds: [Int64], newIds: [Int64])`, `var current: ReviewQueueItem? { get }`, `private(set) var answeredCount: Int`, `var isFinished: Bool`, `private(set) var queuedNewIds: Set<Int64>`, `mutating func advance(after result: ReviewResult)`, `mutating func appendNew(_ ids: [Int64])`.

- [ ] **Step 1: Write the failing tests**

```swift
func testDueThenNew() {
    var s = ReviewSession(dueIds: [1, 2], newIds: [9])
    XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 1, isNew: false, isRelearn: false))
    s.advance(after: .remembered); s.advance(after: .remembered)
    XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 9, isNew: true, isRelearn: false))
}
func testForgotAppendsOneRelearnAtEnd() {
    var s = ReviewSession(dueIds: [1, 2], newIds: [])
    s.advance(after: .forgot)                      // 1 forgot
    s.advance(after: .remembered)                  // 2
    XCTAssertEqual(s.current, ReviewQueueItem(vocabularyId: 1, isNew: false, isRelearn: true))
    s.advance(after: .forgot)                      // relearn forgot → no further repeat
    XCTAssertTrue(s.isFinished)
    XCTAssertEqual(s.answeredCount, 3)
}
func testForgotNewCardRelearnIsNotNew() { /* new 9 forgot → relearn item isNew false, isRelearn true */ }
func testAppendNewAfterFinishAndTracksQueuedNewIds() {
    var s = ReviewSession(dueIds: [], newIds: [9]); s.advance(after: .remembered)
    XCTAssertTrue(s.isFinished)
    s.appendNew([10, 11])
    XCTAssertEqual(s.current?.vocabularyId, 10)
    XCTAssertEqual(s.queuedNewIds, [9, 10, 11])
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter ReviewSessionTests` → FAIL (type missing).
- [ ] **Step 3: Implement** (array queue + index).
- [ ] **Step 4: Run to verify pass** — `swift test --filter ReviewSessionTests` → PASS.
- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/ReviewSession.swift Tests/MemodicsCoreTests/ReviewSessionTests.swift
git commit -m "feat(core): review session queue with one relearn pass"
```

---

### Task 8: ReviewEngine (Core orchestration)

**Files:**
- Create: `Sources/MemodicsCore/Review/ReviewEngine.swift`
- Test: `Tests/MemodicsCoreTests/ReviewEngineTests.swift`

**Interfaces:**
- Consumes: `ReviewService` (Tasks 3–4), `ReviewCardBuilder` (5), `ReviewSession` (7).
- Produces: `public final class ReviewEngine` with
  - `init(review: ReviewService, vocabulary: VocabularyService, newPerDay: Int)`
  - `static let learnMoreCount = 10`
  - `func start() throws` — session = `dueCards()` ids + `newCandidates(limit: max(0, newPerDay − introducedToday()))` ids
  - `var session: ReviewSession { get }`
  - `func currentCard() throws -> ReviewCardContent?` — box = `card?.box ?? 1`, reviewCount = `card?.reviewCount ?? 0`, seed = `UInt64(bitPattern: id) &* 0x9E3779B97F4A7C15 &+ UInt64(reviewCount)`
  - `@discardableResult func submit(result: ReviewResult, mode: ReviewMode, autoGraded: Bool, responseMs: Int?) throws -> ReviewOutcome` — records with `isRelearn` from `session.current`, then advances
  - `func canLearnMore() throws -> Bool` and `@discardableResult func learnMore() throws -> Int` (appends up to 10 `newCandidates(excluding: session.queuedNewIds)`)
  - `func nextDue() throws -> (dueAt: Date, count: Int)?` (forwards to service)

- [ ] **Step 1: Write the failing tests** (use `ReviewFixture`)

```swift
func testStartQueuesDueThenNewWithinDailyLimit() throws { /* 1 due card + 3 new words, newPerDay 2 → [due, top-2 new by lookups] */ }
func testNewWordShowsChoiceCardAndFirstAnswerCreatesBox2Card() throws {
    // currentCard().mode == .choice; submit(.remembered, .choice, true, 1200) → review.card(id)?.box == 2
}
func testBox3CardIsTyping() throws { /* card advanced to box 3 by two remembered answers on earlier days → .typing */ }
func testForgottenCardComesBackOnceAsRelearnWithoutRescheduling() throws {
    // submit forgot → later current isRelearn; submit remembered → card box still 1, dueAt unchanged
}
func testDailyLimitCountsCardsIntroducedEarlierToday() throws {
    // newPerDay 1: answer one new word, start() a second engine → no new items queued
}
func testLearnMoreAppendsUnqueuedNewWords() throws {
    // 12 new words, newPerDay 10 → start; learnMore() returns 2; canLearnMore() == false afterwards
}
```

- [ ] **Step 2: Run to verify failure** — `swift test --filter ReviewEngineTests` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run to verify pass** — `swift test --filter ReviewEngineTests` → PASS; then `swift test` → all PASS.
- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/ReviewEngine.swift Tests/MemodicsCoreTests/ReviewEngineTests.swift
git commit -m "feat(core): ReviewEngine orchestrates sessions, cards and answers"
```

---

### Task 9: ReminderPolicy

**Files:**
- Create: `Sources/MemodicsCore/Review/ReminderPolicy.swift`
- Test: `Tests/MemodicsCoreTests/ReminderPolicyTests.swift`

**Interfaces:**
- Produces:
  - `public struct ReminderSettings: Equatable, Sendable { enabled: Bool; activeStartHour: Int; activeEndHour: Int }` with public init defaults `true, 9, 22`; statics `maxPerDay = 3`, `minimumGap: TimeInterval = 3 * 3600`, `snoozeInterval: TimeInterval = 3600`, `quietAfterSession: TimeInterval = 3600`, `evaluationInterval: TimeInterval = 15 * 60`.
  - `public struct ReminderState: Equatable, Codable, Sendable { var sentAt: [Date]; var snoozedUntil: Date?; var lastSessionEndedAt: Date? }` with `init()` and `mutating func recordSent(at: Date)` (keeps the last 10).
  - `public enum ReminderPolicy { static func shouldRemind(now: Date, cardsToReview: Int, reviewWindowOpen: Bool, settings: ReminderSettings, state: ReminderState, calendar: Calendar) -> Bool }`

- [ ] **Step 1: Write the failing tests** — one per condition, base case true:

```swift
private let base = date(2026, 12, 15, 10)          // within 09–22
func testFiresWhenAllConditionsHold() { XCTAssertTrue(remind()) }
func testNotWhenDisabled() { XCTAssertFalse(remind(settings: ReminderSettings(enabled: false))) }
func testNotWhenNothingToReview() { XCTAssertFalse(remind(cards: 0)) }
func testRespectsActiveHours() {
    XCTAssertFalse(remind(now: date(2026, 12, 15, 8, 59)))
    XCTAssertTrue(remind(now: date(2026, 12, 15, 9, 0)))
    XCTAssertFalse(remind(now: date(2026, 12, 15, 22, 0)))
}
func testMaxThreePerCalendarDay() {
    // sentAt today 09:00, 12:30, 16:00 → at 21:00 false
    // sentAt yesterday 09:00, 12:30, 16:00 only → at 21:00 true
}
func testMinimumGapThreeHours() { /* last sent 07:30 → at 10:00 false (2.5 h), at 10:31 true */ }
func testSnooze() { /* snoozedUntil 10:30 → false at 10:00, true at 10:30 */ }
func testQuietAfterSessionAndWhileWindowOpen() { /* lastSessionEndedAt 9:30 → false at 10:00; reviewWindowOpen → false */ }
func testRecordSentKeepsLastTen() { /* 12 recordSent → sentAt.count == 10, oldest dropped */ }
```

(`remind(now:cards:settings:state:open:)` is a test helper defaulting to `base`, 5 cards, default settings, empty state, window closed, `utcCalendar`.)

- [ ] **Step 2: Run to verify failure** — `swift test --filter ReminderPolicyTests` → FAIL.
- [ ] **Step 3: Implement.** "Today" = same calendar day as `now` (not the 04:00 review day). Active window is `[startHour, endHour)`.
- [ ] **Step 4: Run to verify pass** — `swift test --filter ReminderPolicyTests` → PASS.
- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Review/ReminderPolicy.swift Tests/MemodicsCoreTests/ReminderPolicyTests.swift
git commit -m "feat(core): reminder policy for capped, quiet review reminders"
```

---

### Task 10: Fix and extend UserNotifier (time-boxed diagnosis first)

**Files:**
- Modify: `Sources/Memodics/App/UserNotifier.swift`, `Sources/Memodics/App/HUDNotifier.swift` (doc comment only), `Sources/Memodics/App/AppDelegate.swift:18`

**Interfaces:**
- Produces (app target):
  - `UserNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate`, `init(fallback: Notifying, logger: Logging)`
  - `var onReviewNow: (() -> Void)?`, `var onLater: (() -> Void)?`
  - `private(set) var notificationsAllowed: Bool?` (`nil` = unknown yet) and `func refreshAuthorizationStatus()`
  - `@discardableResult func notifyReviewDue(body: String) -> Bool` — posts title `"Memodics"`, category `"REVIEW_DUE"`; returns `false` (and does **not** use the HUD) when not authorized.
  - Identifiers: category `"REVIEW_DUE"`, actions `"REVIEW_NOW"` (title `"Review now"`, `.foreground`) and `"LATER"` (title `"Later"`). Banner click (`UNNotificationDefaultActionIdentifier`) → `onReviewNow`.

- [ ] **Step 1: Diagnose (time box ≈ 1 h).** Add `logger.info` lines for the `requestAuthorization` result (`granted`, `error`) and for `getNotificationSettings().authorizationStatus`. Build and install the real app:

```bash
./scripts/build-app.sh release
osascript -e 'quit app "Memodics"'; rm -rf /Applications/Memodics.app && cp -R build/Memodics.app /Applications/
open /Applications/Memodics.app
tail -n 20 ~/Library/Logs/Memodics/memodics.log
/usr/bin/log show --last 2m --style compact --predicate 'process == "usernoted" AND eventMessage CONTAINS "com.memodics.app"'
```

Expected: a "granted=true" line, or an error / usernoted message that names the cause. (The ad-hoc rebuild may require re-granting Accessibility — the user does that by hand.) Record the finding in the commit message.

- [ ] **Step 2: Implement the rework.** Set `UNUserNotificationCenter.current().delegate = self` and register the category in `init` (bundled app only); `willPresent` → `[.banner, .sound]`; `didReceive` routes `REVIEW_NOW`/default → `onReviewNow`, `LATER` → `onLater` (dispatch to main actor). Keep `notify(title:body:)` behavior (HUD fallback for status messages). In `AppDelegate`, store it as the concrete type: `private lazy var notifier = UserNotifier(fallback: HUDNotifier(), logger: logger)`. Replace the incorrect "ad-hoc builds are forbidden" comments in both files with the spike finding: native notifications need the app installed in an Applications folder and registered with LaunchServices; the HUD is the fallback when authorization is missing.

- [ ] **Step 3: Contingency (only if Step 1 shows native delivery still fails for a non-permission reason).** Add optional signing to `scripts/build-app.sh`: when `MEMODICS_SIGN_IDENTITY` is set, `codesign --force --sign "$MEMODICS_SIGN_IDENTITY" "$APP"` instead of the ad-hoc line; re-test with `MEMODICS_SIGN_IDENTITY=CF1A40D72B5D6E4E7EE794EDF9EE7529C38BDD0A ./scripts/build-app.sh release`. If it **still** fails: stop and report to the user (spec §8) — do not build a custom reminder panel.

- [ ] **Step 4: Verify.** `swift build` → zero errors. Temporarily add a call to `notifyReviewDue(body: "1 card to review · about 1 min")` 5 s after launch with `onReviewNow`/`onLater` set to log lines; reinstall as in Step 1 and confirm: the banner appears; "Review now" and a banner click log `onReviewNow`; "Later" logs `onLater`. Remove the temporary call before committing.

- [ ] **Step 5: Commit**

```bash
git add Sources/Memodics/App/UserNotifier.swift Sources/Memodics/App/HUDNotifier.swift Sources/Memodics/App/AppDelegate.swift
git commit -m "fix(app): UserNotifier delegate, review actions, correct ad-hoc note"
```

---

### Task 11: Review window, menu entry, notifications-off status

**Files:**
- Create: `Sources/Memodics/UI/ReviewView.swift`
- Modify: `Sources/Memodics/UI/WindowControllers.swift`, `Sources/Memodics/App/AppEnvironment.swift`, `Sources/Memodics/App/MenuBarController.swift`, `Sources/Memodics/App/AppDelegate.swift`, `Sources/Memodics/App/SettingsStore.swift`

**Interfaces:**
- Consumes: `ReviewEngine`, `ReviewService`, `AnswerChecker`, `VocabularyService.markUnderstood`, `UserNotifier.notificationsAllowed`.
- Produces:
  - `AppEnvironment.review: ReviewService` and `func makeReviewEngine(newPerDay: Int) -> ReviewEngine`
  - `SettingsStore.reviewNewPerDay: Int` (key `"reviewNewPerDay"`, default 10) — Settings UI comes in Task 12
  - `@MainActor final class ReviewWindowController` with `init(environment: AppEnvironment, settings: SettingsStore, notificationsAllowed: @escaping () -> Bool?, onOpenNotificationSettings: @escaping () -> Void, onSessionEnded: @escaping () -> Void)`, `func show()`, `var isOpen: Bool`
  - `MenuBarController`: `var reviewCount: (() -> Int?)?`, `var onOpenReview: (() -> Void)?`, `var notificationsAllowed: (() -> Bool?)?`, `var onOpenNotificationSettings: (() -> Void)?`
  - `AppDelegate.openReview()` (used by Task 12's notifier callbacks)

UI behavior (spec §3–§5; copy is fixed):
- Window title `"Memodics — Review"`, ~560×440, activates the app, `isReleasedWhenClosed = false`. `show()` creates a fresh engine + `start()` each time the window is (re)opened.
- **Choice:** sentence with focus in bold, source app caption (`"— Safari"`), question `What does “<lemma>” mean?`, four buttons with keys `1`–`4`, plus `"Don't know"`. Pick → submit `(correct ? .remembered : .forgot, .choice, autoGraded: true)` immediately; show correct option in green, wrong pick in red; `Return` = `"Next"`.
- **Typing:** sentence with blank, `Hint: <hint>`, text field, `"Don't know"` and `"Check"` (`Return`). `.correct` → submit remembered (`autoGraded: true`), show answer. `.almost`/`.wrong` → show `Almost: <expected>` or `Answer: <expected>` beside the typed text, buttons `"Forgot"`/`"Remembered"` with `verdict.suggestedResult` as the default (`Return`); submit with `autoGraded = (picked == suggested)`. `"Don't know"` → submit forgot, `autoGraded: true`.
- **Self-grade:** sentence (if any) + `"Show answer"` → meaning + `"Forgot"`/`"Remembered"`; `autoGraded: false`.
- `responseMs` = time from card shown to first answer action.
- **Graduation** (`outcome.graduated`): `You've remembered “<lemma>” through all 5 boxes. Mark as understood?` with `"Mark as understood"` (calls `environment.vocabulary.markUnderstood`) and `"Keep reviewing"`.
- **Finished / empty:** `"Done for now"` (or `"Nothing to review right now"` when nothing was queued), next due line `Next: <n> card(s) <tomorrow | on <Dec 18>>` from `engine.nextDue()` (omit if nil), and `"Learn 10 more new words"` when `engine.canLearnMore()`.
- **Notifications off** (`notificationsAllowed() == false`): banner at the top `Review reminders are off — notifications are disabled for Memodics.` + `"Open Settings…"`.
- `Esc` closes. On close with `engine.session.answeredCount > 0` → `onSessionEnded()`.
- Every engine call is wrapped in `do/catch`; errors log via the app logger and show `"Something went wrong — this card was skipped."` then advance (SPEC §24).
- Menu (in `menuNeedsUpdate`, right after "Translate Selection" + separator): `"Review (<n>)…"` when `reviewCount() ?? 0 > 0`, else `"Review…"`; when `notificationsAllowed() == false` add disabled `"Review Reminders: Notifications Off"` and `"Open Notification Settings…"`. Open settings via `NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)`. Count = `environment.review.counts(newPerDay: settings.reviewNewPerDay).total`.

- [ ] **Step 1: Implement** the view model + view in `ReviewView.swift`, the controller in `WindowControllers.swift`, environment/menu/delegate wiring, and the `reviewNewPerDay` setting.
- [ ] **Step 2: Build** — `swift build` → zero errors, zero new warnings.
- [ ] **Step 3: Manual verification** (reinstall as in Task 10 Step 1; uses real data):
  - Menu shows `Review (N)…`; re-opening the app from Spotlight pops the menu with the same item.
  - A choice card: keys 1–4 work; correct/wrong colouring; Return advances.
  - Force a typing card (`sqlite3 ~/Library/Application\ Support/Memodics/memodics.sqlite "UPDATE review_card SET box=3, due_at=0 WHERE vocabulary_id=<id>"`): exact answer auto-advances; a synonym shows Answer + Forgot preselected; picking Remembered works.
  - A forgotten card reappears once at the end; end screen shows next-due line and "Learn 10 more new words".
  - Box-5 card (`box=5, due_at=0`) answered correctly shows the graduation prompt; "Mark as understood" removes it from the dashboard's Learning filter.
  - Verify `lookup_count` unchanged for reviewed words: `sqlite3 … "SELECT lemma, lookup_count FROM vocabulary WHERE id IN (…)"` before/after.
- [ ] **Step 4: Commit**

```bash
git add Sources/Memodics/UI/ReviewView.swift Sources/Memodics/UI/WindowControllers.swift Sources/Memodics/App/AppEnvironment.swift Sources/Memodics/App/MenuBarController.swift Sources/Memodics/App/AppDelegate.swift Sources/Memodics/App/SettingsStore.swift
git commit -m "feat(app): review window with choice/typing cards and menu entry"
```

---

### Task 12: Reminders + review settings

**Files:**
- Create: `Sources/Memodics/App/ReminderController.swift`
- Modify: `Sources/Memodics/App/SettingsStore.swift`, `Sources/Memodics/UI/SettingsView.swift`, `Sources/Memodics/App/AppDelegate.swift`

**Interfaces:**
- Consumes: `ReminderPolicy`, `ReminderSettings`, `ReminderState` (Task 9); `ReviewService.counts` (3); `UserNotifier.notifyReviewDue/onReviewNow/onLater` (10); `ReviewWindowController.isOpen`, `AppDelegate.openReview()` (11).
- Produces:
  - `SettingsStore`: `reviewRemindersEnabled: Bool` (key `"reviewRemindersEnabled"`, default `true`), `reviewReminderStartHour: Int` (`"reviewReminderStartHour"`, 9), `reviewReminderEndHour: Int` (`"reviewReminderEndHour"`, 22), `func reminderSettings() -> ReminderSettings`.
  - `@MainActor final class ReminderController` with `init(settings: SettingsStore, counts: @escaping () -> ReviewCounts?, notifier: UserNotifier, isReviewWindowOpen: @escaping () -> Bool, logger: Logging, defaults: UserDefaults = .standard)`, `func start()`, `func evaluate()`, `func snooze()`, `func sessionEnded()`.

Behavior: `start()` schedules a repeating `Timer` every `ReminderSettings.evaluationInterval`, observes `NSWorkspace.didWakeNotification`, and evaluates once 60 s after launch. `evaluate()` → `ReminderPolicy.shouldRemind(...)` with `Calendar.current`; if true and `notifier.notifyReviewDue(body: counts.reminderBody)` returns `true`, `state.recordSent(at: now)`. State persists as JSON under UserDefaults key `"reviewReminderState"`. `snooze()` sets `snoozedUntil = now + snoozeInterval`; `sessionEnded()` sets `lastSessionEndedAt = now`. Wiring in `AppDelegate`: `notifier.onReviewNow = openReview`, `notifier.onLater = reminder.snooze`, review window `onSessionEnded = reminder.sessionEnded`.

Settings UI: new `Section("Review")` in `SettingsView`: `Stepper` "New words per day: N" (0...50); `Toggle` "Remind me to review"; two `Stepper`s "Reminders from HH:00" (0...22) and "until HH:00" (start+1...23), disabled when reminders are off. Increase the form frame height so nothing clips.

- [ ] **Step 1: Implement** the settings, the controller and the wiring.
- [ ] **Step 2: Build** — `swift build` → zero errors.
- [ ] **Step 3: Manual verification** (reinstall):
  - Temporarily set the active window to include now and clear state (`defaults delete com.memodics.app reviewReminderState`), relaunch → within ~60 s a banner `"N cards to review · about M min"` appears.
  - "Later" → no reminder for 1 h (state shows `snoozedUntil`); "Review now" and banner click open the review window.
  - With the review window open, `evaluate()` does not post.
  - Toggling "Remind me to review" off stops reminders.
- [ ] **Step 4: Commit**

```bash
git add Sources/Memodics/App/ReminderController.swift Sources/Memodics/App/SettingsStore.swift Sources/Memodics/UI/SettingsView.swift Sources/Memodics/App/AppDelegate.swift
git commit -m "feat(app): capped review reminders with Review now / Later actions"
```

---

### Task 13: Documentation + final verification

**Files:**
- Modify: `SPEC.md`, `ACCEPTANCE.md`, `README.md`, `CLAUDE.md`

- [ ] **Step 1: SPEC.md.** In §25 change `- spaced repetition;` to `- spaced repetition (added post-MVP as Vocabulary Review — see §30);`. Append `# 30. Vocabulary Review (post-MVP)` summarising: Leitner 5 boxes and intervals; 04:00 rollover; modes per box and self-grade fallback; per-sentence meaning; answer rules; new-card limit and first-answer introduction; relearn pass; graduation suggests "understood" (never automatic); review never changes lookup count/highlighting/status; no network; reminder rules and copy; entry points (notification, menu, re-open menu); no gamification.
- [ ] **Step 2: ACCEPTANCE.md.** Add `## Vocabulary Review (SPEC §30)` with rows: schedule & rollover (PASS, `LeitnerScheduleTests`), answers never touch lookup count (PASS, `ReviewServiceTests`), per-sentence meaning (PASS, `ReviewContextTests`), card modes & fallbacks (PASS, `ReviewCardBuilderTests`), typed answers (PASS, `AnswerCheckerTests`), relearn & learn-more (PASS, `ReviewSessionTests`/`ReviewEngineTests`), reminder rules (PASS, `ReminderPolicyTests`), notification banner + actions (READY/PASS per Task 12 Step 3), review window flows (READY/PASS per Task 11 Step 3). Update the automated test count line.
- [ ] **Step 3: README.md.** Features bullet `🃏 **Review** — spaced flashcards from the sentences you actually read; reminders when cards are waiting.` Usage subsection "Reviewing vocabulary" (open via notification or menu → *Review…*; box 1–2 choose the meaning, 3–5 type the word; new words per day and reminder hours in Settings). Note that notifications require the app in `/Applications`.
- [ ] **Step 4: CLAUDE.md.** Update the test count in Commands; add `Review/` (Leitner schedule, review service, card builder, answer checker, session, engine, reminder policy) to the Core layout line; add: "Native notifications need the app installed in an Applications folder (registered with LaunchServices); `/tmp` or build-folder launches are rejected by usernoted."
- [ ] **Step 5: Final verification**

```bash
swift build 2>&1 | tail -3        # expect: Build complete, no warnings introduced
swift test 2>&1 | tail -3         # expect: Executed N tests, with 0 failures
./scripts/build-app.sh release    # expect: bundle assembled and signed
```

- [ ] **Step 6: Commit**

```bash
git add SPEC.md ACCEPTANCE.md README.md CLAUDE.md
git commit -m "docs: SPEC §30 vocabulary review, acceptance, README, CLAUDE.md"
```

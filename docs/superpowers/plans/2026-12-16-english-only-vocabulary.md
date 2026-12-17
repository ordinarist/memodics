# English-Only Vocabulary Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Translate any language, but only ever store, highlight, list or review English vocabulary — and delete the 137 non-English words already stored, after an automatic backup.

**Architecture:** A pure Core guard (`EnglishVocabulary`) accepts an analyzed item only when its lemma and surface form contain letters and every letter is Latin script. `LookupPipeline` applies it to both cached and fresh analyses before any vocabulary write; the provider prompt asks for English-only vocabulary. Schema v4 is a data-only migration that purges stored rows failing the guard (cascades remove occurrences and review rows), preceded by a `VACUUM INTO` backup of any existing on-disk database.

**Tech Stack:** Swift 5 mode SwiftPM package, system SQLite3, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-16-english-only-vocabulary-design.md`

## Global Constraints

- Work on branch `feat/vocabulary-review`. Never stage `.env.local` / `.envrc`; always `git add` explicit paths.
- `MemodicsCore` stays AppKit-free; every Core behaviour is test-first (CLAUDE.md).
- Latin-script letter ranges, exactly: U+0041–U+005A, U+0061–U+007A, U+00C0–U+024F, U+1E00–U+1EFF, U+FB00–U+FB06.
- A "letter" is a Unicode scalar whose general category is uppercaseLetter, lowercaseLetter, titlecaseLetter or otherLetter. Modifier letters (e.g. U+02BC ʼ), marks, digits, spaces, punctuation and symbols (e.g. "→") are ignored.
- No statistical language detection; no language setting; translation, cache key and target language unchanged.
- Lookup history and sentence cache are never deleted by this change.
- Backup file: `<database path without extension>-pre-v<target version>-backup.sqlite` (live: `~/Library/Application Support/Memodics/memodics-pre-v4-backup.sqlite`), written only for an existing on-disk database (version ≥ 1, path not `:memory:`/empty) that is about to migrate, and never overwritten if present.
- Commits end with your harness's `Co-Authored-By` line.

## Review Focus

1. A single English word or an English sentence from a PDF ("signiﬁcant" with the U+FB01 ligature, "donʼt" with U+02BC) must still become vocabulary — pinned by `EnglishVocabularyTests.testAcceptsLatinScriptEnglish`.
2. Japanese text whose analysis is already in the sentence cache (all 141 cached Japanese lookups) must not recreate vocabulary on a cache hit — pinned by `LookupPipelineTests.testCachedNonEnglishAnalysisCreatesNoVocabularyOnCacheHit`.
3. English with a quoted Japanese phrase keeps only the English items — pinned by `LookupPipelineTests.testMixedSelectionKeepsOnlyEnglishVocabulary`.
4. The upgrade must back up first and never clobber an existing backup — pinned by `DatabaseTests.testMigratingAnExistingDatabaseWritesABackupFirst` and `testExistingBackupIsNotOverwritten`.
5. English rows with non-letter symbols ("value→meaning mapping", accented "café") must survive the purge — pinned by `DatabaseTests.testV3DatabaseMigratesToV4PurgingNonEnglishVocabulary`.

---

### Task 1: English-only guard in the lookup pipeline and prompt

**Files:**
- Create: `Sources/MemodicsCore/Text/EnglishVocabulary.swift`
- Modify: `Sources/MemodicsCore/Services/LookupPipeline.swift` (the `for v in analyzed.rankedForDisplay()` loop)
- Modify: `Sources/MemodicsCore/Translation/LLMTranslationProvider.swift` (`makeSystemPrompt`, first two lines of the prompt)
- Test: create `Tests/MemodicsCoreTests/EnglishVocabularyTests.swift`; modify `Tests/MemodicsCoreTests/LookupPipelineTests.swift`, `Tests/MemodicsCoreTests/LLMTranslationProviderTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public enum EnglishVocabulary {
      /// ≥1 letter, and every letter in the Latin ranges (Global Constraints).
      public static func isLatinScript(_ text: String) -> Bool
      /// isLatinScript(item.lemma) && isLatinScript(item.surfaceForm)
      public static func accepts(_ item: AnalyzedVocabulary) -> Bool
  }
  ```

- [ ] **Step 1: Write the failing tests**

`EnglishVocabularyTests.swift`:
```swift
func testAcceptsLatinScriptEnglish() {
    for s in ["withdraw", "take into account", "naïve", "café", "cafe\u{301}", "co-operate",
              "value→meaning mapping", "don't", "don\u{2BC}t", "signi\u{FB01}cant", "x2"] {
        XCTAssertTrue(EnglishVocabulary.isLatinScript(s), s)
    }
}
func testRejectsOtherScriptsAndLetterlessText() {
    for s in ["送信", "ステータス", "外す", "공부", "привет", "テストtest",
              "\u{FF21}\u{FF30}\u{FF29}", "123", "→", "", "   "] {
        XCTAssertFalse(EnglishVocabulary.isLatinScript(s), s)
    }
}
func testItemNeedsBothLemmaAndSurfaceFormInLatinScript() {
    XCTAssertTrue(EnglishVocabulary.accepts(AnalyzedVocabulary(surfaceForm: "withdrew", lemma: "withdraw", meaning: "rút lại")))
    XCTAssertFalse(EnglishVocabulary.accepts(AnalyzedVocabulary(surfaceForm: "送信", lemma: "send", meaning: "gửi")))
    XCTAssertFalse(EnglishVocabulary.accepts(AnalyzedVocabulary(surfaceForm: "送信", lemma: "送信", meaning: "gửi")))
}
```

`LookupPipelineTests.swift` (build the pipeline inline where the test needs the db, history or cache):
```swift
func testNonEnglishSelectionIsTranslatedButCreatesNoVocabulary() async throws {
    // provider returns translation "Vui lòng gửi." + [送信/送信/"gửi"]
    // lookup(rawText: "送信してください。", sourceApplication: "Slack")
    XCTAssertEqual(outcome.translation, "Vui lòng gửi.")
    XCTAssertTrue(outcome.vocabulary.isEmpty)
    XCTAssertTrue(try vocab.all().isEmpty)
    XCTAssertEqual(try history.all().count, 1)   // the lookup itself is still recorded
}
func testMixedSelectionKeepsOnlyEnglishVocabulary() async throws {
    // provider returns [anonymous/anonymous/"ẩn danh", 匿名/匿名/"ẩn danh"]
    // lookup(rawText: "Responses are anonymous (「匿名」).", …)
    XCTAssertEqual(outcome.vocabulary.map(\.item.lemma), ["anonymous"])
    XCTAssertEqual(try vocab.all().map(\.lemma), ["anonymous"])
}
func testCachedNonEnglishAnalysisCreatesNoVocabularyOnCacheHit() async throws {
    // before the lookup: cache.store(rawText: "条件を外す", translation: "Bỏ điều kiện",
    //   analysisJSON: AnalysisCodec.encode([外す/外す/"bỏ"]))
    // provider result is unused
    XCTAssertTrue(outcome.servedFromCache)
    XCTAssertEqual(provider.callCount, 0)
    XCTAssertEqual(outcome.translation, "Bỏ điều kiện")
    XCTAssertTrue(outcome.vocabulary.isEmpty)
    XCTAssertTrue(try vocab.all().isEmpty)
}
```

`LLMTranslationProviderTests.swift`:
```swift
func testSystemPromptTranslatesAnyLanguageButExtractsOnlyEnglish() {
    let prompt = LLMTranslationProvider.makeSystemPrompt(targetLanguage: "Vietnamese", knownLemmas: [])
    XCTAssertTrue(prompt.contains("The user's text may be in any language. Translate it into Vietnamese."))
    XCTAssertTrue(prompt.contains("ONLY English words and expressions"))
    XCTAssertTrue(prompt.contains(#"If the text is not English, return "vocabulary": []."#))
    XCTAssertFalse(prompt.contains("Translate the user's English text"))
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter 'EnglishVocabularyTests|LookupPipelineTests|LLMTranslationProviderTests'`
Expected: build failure (`EnglishVocabulary` not defined); after a stub, the pipeline and prompt tests fail on their assertions.

- [ ] **Step 3: Implement**

- `EnglishVocabulary` per the Interfaces block and the letter/range rules in Global Constraints (iterate `unicodeScalars`, check `properties.generalCategory`).
- `LookupPipeline.lookup`: after `analyzed` is known (both branches), iterate `analyzed.filter(EnglishVocabulary.accepts).rankedForDisplay()`. The cache still stores the provider's raw analysis; the lookup is still recorded.
- `makeSystemPrompt`: replace the line `Translate the user's English text into \(targetLanguage), then identify vocabulary worth learning.` with exactly:
  ```
  The user's text may be in any language. Translate it into \(targetLanguage).
  Then identify vocabulary worth learning — ONLY English words and expressions; never include items \
  from any other language (Japanese, Chinese, Korean, French, …). If the text is not English, return "vocabulary": [].
  ```
  Everything else in the prompt stays.

- [ ] **Step 4: Run the full suite**

Run: `swift test`
Expected: all tests pass (203 before this task + 7 new).

- [ ] **Step 5: Commit**

```bash
git add Sources/MemodicsCore/Text/EnglishVocabulary.swift Sources/MemodicsCore/Services/LookupPipeline.swift \
  Sources/MemodicsCore/Translation/LLMTranslationProvider.swift Tests/MemodicsCoreTests/EnglishVocabularyTests.swift \
  Tests/MemodicsCoreTests/LookupPipelineTests.swift Tests/MemodicsCoreTests/LLMTranslationProviderTests.swift
git commit -m "feat(core): only English becomes vocabulary; any language is still translated"
```

---

### Task 2: v4 purge migration with automatic backup, and docs

**Files:**
- Modify: `Sources/MemodicsCore/Database/Database.swift` (`currentSchemaVersion`, `init`, `migrate`, `applyMigration`)
- Modify: `Sources/MemodicsCore/Database/Schema.swift` (doc comment: v4 is data-only, see `Database`)
- Test: `Tests/MemodicsCoreTests/DatabaseTests.swift`
- Docs: `SPEC.md`, `ACCEPTANCE.md`, `README.md`, `CLAUDE.md`

**Interfaces:**
- Consumes: `EnglishVocabulary.isLatinScript(_:)` (Task 1).
- Produces: `Database.currentSchemaVersion == 4`;
  `public static func backupPath(forDatabaseAt path: String, targetVersion: Int32) -> String`.

- [ ] **Step 1: Write the failing tests**

In `DatabaseTests.swift` (add `import SQLite3` for reading the backup without migrating it):

```swift
func testBackupPathSitsNextToTheDatabase() {
    XCTAssertEqual(Database.backupPath(forDatabaseAt: "/x/Memodics/memodics.sqlite", targetVersion: 4),
                   "/x/Memodics/memodics-pre-v4-backup.sqlite")
}

func testV3DatabaseMigratesToV4PurgingNonEnglishVocabulary() throws {
    // temp path; defer removes path and its v4 backup.
    // Open, then `PRAGMA user_version = 3;` and insert vocabulary rows
    // "withdraw", "value→meaning mapping", "café", "送信", "공부";
    // one lookup row; occurrences for "withdraw" and "送信" on that lookup;
    // a review_card and a review_log row for "送信". Reopen.
    XCTAssertEqual(reopened.schemaVersion, 4)
    XCTAssertEqual(Set(try reopened.query("SELECT lemma FROM vocabulary") { $0.string(0) }),
                   ["withdraw", "value→meaning mapping", "café"])
    XCTAssertEqual(try reopened.query("SELECT vocabulary_id FROM vocabulary_occurrence") { $0.intValue(0) },
                   [Int(withdrawId)])
    XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM lookup"), 1)
    XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM review_card"), 0)
    XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM review_log"), 0)
}

func testMigratingAnExistingDatabaseWritesABackupFirst() throws {
    // Fresh temp database → no backup file at backupPath(path, 4).
    // Rewind to v3, insert vocabulary "送信", reopen → backup file exists.
    // Open the backup with sqlite3_open_v2(…, SQLITE_OPEN_READONLY, nil):
    //   PRAGMA user_version == 3; COUNT(*) of vocabulary WHERE lemma = '送信' == 1.
}

func testExistingBackupIsNotOverwritten() throws {
    // Rewind to v3, write Data("keep".utf8) to the backup path, reopen.
    XCTAssertEqual(reopened.schemaVersion, 4)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: backup)), Data("keep".utf8))
}
```

Also update existing tests: the hard-coded `3` in `testSchemaV2AddsCefrColumn`, `testSchemaV3CreatesReviewTables` and `testV2DatabaseMigratesToV3KeepingRows` becomes `Database.currentSchemaVersion`; the last one also removes its backup file in `defer`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter DatabaseTests`
Expected: build failure (`backupPath` not defined); after a stub, the v4 assertions fail.

- [ ] **Step 3: Implement**

- `currentSchemaVersion = 4`; `init` hands `path` to `migrate`.
- `migrate`: when version ≥ 1, version < current, and path is neither `":memory:"` nor empty, and no file exists at `backupPath(path, current)`, run `VACUUM INTO ?` with that path **before** any migration. A failed backup throws and no migration runs.
- `applyMigration(4)`: select `id, lemma` from `vocabulary`; for rows where `!EnglishVocabulary.isLatinScript(lemma)`, delete them one `DELETE FROM vocabulary WHERE id = ?` at a time inside a single `transaction` (avoids the bound-parameter limit). Foreign-key cascades remove their occurrences, review cards and review logs. Lookups and sentence cache are untouched. Rerunning it is harmless.

- [ ] **Step 4: Run the full suite**

Run: `swift test`
Expected: all tests pass (Task 1 total + 4 new).

- [ ] **Step 5: Document**

- `SPEC.md`: append `# 31. English-Only Vocabulary`. Any selected language is translated (popup, history, cache, offline). Only English becomes vocabulary (stored, counted, highlighted, listed, estimated, reviewed). The guard rule and ranges. The prompt rule. Mixed text keeps only English items. Schema v4 purges existing non-English vocabulary once, after the automatic backup (file name rule). There is no language setting.
- `ACCEPTANCE.md`:
  - Add section `## English-Only Vocabulary (SPEC §31)` before *Interactive verification steps*, with these rows:
    - non-English selection translated, no vocabulary — PASS, `LookupPipelineTests`
    - mixed text keeps English only — PASS, `LookupPipelineTests`, `EnglishVocabularyTests`
    - cached non-English analysis ignored — PASS, `LookupPipelineTests`
    - prompt asks for English-only vocabulary — PASS, `LLMTranslationProviderTests`
    - existing non-English words purged once, backup first — PASS, `DatabaseTests`
    - Japanese selection in a real app shows translation only — READY, manual step 19
  - Add manual step 19: select Japanese text in Slack/Chrome and press ⌥⌘L. Expect a Vietnamese translation, no vocabulary list, and no new word on the Dashboard.
  - Update the test-count line to the number `swift test` reports.
- `README.md`: one line saying any language is translated but only English words are kept for learning.
- `CLAUDE.md`:
  - Update the test count.
  - Add `English-only guard` to the `Text/` layout entry.
  - Add a conventions bullet: "Only English becomes vocabulary (SPEC §31): any language is translated, but `EnglishVocabulary` drops non-Latin-script items in `LookupPipeline` and the prompt asks for English-only vocabulary. No language setting."

- [ ] **Step 6: Commit**

```bash
git add Sources/MemodicsCore/Database/Database.swift Sources/MemodicsCore/Database/Schema.swift \
  Tests/MemodicsCoreTests/DatabaseTests.swift SPEC.md ACCEPTANCE.md README.md CLAUDE.md
git commit -m "feat(core): schema v4 purges non-English vocabulary after an automatic backup"
```

---

### After both tasks (controller)

- Run `swift build`, `swift test` and `./scripts/build-app.sh release`.
- Quit the running Memodics and replace `/Applications/Memodics.app`.
- Unregister the build copy with `lsregister -u build/Memodics.app`, then launch.
- Verify on the live database:
  - `PRAGMA user_version` = 4.
  - `memodics-pre-v4-backup.sqlite` exists, is v3 and holds the 137 Japanese rows.
  - No vocabulary lemma matches `GLOB '*[ぁ-んァ-ン一-龥]*'`.
  - The `lookup` row count matches the count recorded just before quitting the app.
- The user re-grants Accessibility, then runs manual step 19.

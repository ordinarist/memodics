# Acceptance Verification — Memodics

Status legend:

- **PASS** — verified here (automated test, or build/launch observation). Evidence cited.
- **READY** — fully implemented; final confirmation requires an interactive session
  (grant Accessibility permission, supply a real API key, select text in a real app).
  These cannot be driven from a headless/CI shell; exact manual steps are given.
- **BLOCKED** — constrained by a genuine macOS limitation; the supported fallback used
  is documented.

Automated suite: **216 tests, 0 failures** (`swift test`). Build: clean, zero warnings
(`swift build`). App launches as an accessory process and as a signed `.app` bundle
without crashing.

---

## Selection (SPEC §27)

macOS provides no reliable, cross-application "selection changed" event without
per-app Accessibility observers, and the spec forbids inventing capabilities
(SPEC §5, §17). The supported mechanism is **on-demand**: select text in any app,
then press the global hotkey **⌥⌘L** (or menu-bar → *Translate Selection*). The
popup then appears. This preserves the product behavior via a genuinely supported path.

| Criterion | Status | Notes |
|---|---|---|
| Select an English word in Safari → popup appears | READY | Select word, press ⌥⌘L. Uses AX `kAXSelectedText`, clipboard fallback otherwise. |
| Select an English sentence in Safari → popup appears | READY | Same path; sentence normalized + cached. |
| Select text in VS Code → popup appears | READY | VS Code exposes AX selected text; falls back to clipboard if not. |
| Select text in another supported app → popup appears | READY | Any app supporting AX or ⌘C copy. |
| Accessibility permission state correctly handled | PASS (logic) / READY (live) | `AccessibilityManager.isTrusted()` gates AX use; menu shows Granted/Not-Granted; "Grant…" opens System Settings. Never pretends (SPEC §5). |

**Auto-detection without a trigger: BLOCKED** by macOS — mitigated by the on-demand
hotkey/menu trigger above.

## Clipboard fallback (SPEC §27)

| Criterion | Status | Evidence |
|---|---|---|
| Fallback works when AX selection unavailable | PASS | `ClipboardExtractorTests.testExtractsCopiedText`; `SelectionManager` routes AX→clipboard. |
| Existing clipboard preserved | PASS | `testRestoresOriginalClipboardAfterSuccess`. |
| Existing clipboard restored after extraction | PASS | Same; `defer`-based restore in `ClipboardExtractor`. |
| Clipboard restored even when translation fails | PASS | `testRestoresClipboardEvenWhenCopyThrows`, `testRestoresClipboardWhenNothingWasCopied`. Restore is in `defer`, independent of downstream translation. |

Real-clipboard round-trip of all item types is implemented in `NSPasteboardAdapter`
(capture/restore of every `NSPasteboardItem` type) — READY for interactive confirmation.

## Translation (SPEC §27)

| Criterion | Status | Evidence |
|---|---|---|
| New text invokes the provider | PASS | `LookupPipelineTests.testFirstLookupCallsProviderAndPersists` (callCount == 1). |
| Translation displayed | READY | `PopupView` renders `outcome.translation`; needs real API key to see live text. |
| Vocabulary identified | PASS | Pipeline persists analyzed vocab; parser test covers structured extraction. |
| Contextual meaning preserved | READY | Provider prompt instructs contextual meaning + multi-word units; live confirmation needs API. |

## Cache (SPEC §27)

| Criterion | Status | Evidence |
|---|---|---|
| First lookup creates a cache entry | PASS | `CacheServiceTests.testStoreThenGetHits`. |
| Repeating exact normalized text does not invoke API | PASS | `LookupPipelineTests.testRepeatLookupUsesCacheWithoutCallingProvider` (callCount stays 1, incl. trailing-whitespace variant). |
| Cached translation displayed | PASS | `testRepeatLookupUsesCacheWithoutCallingProvider` returns cached translation; `servedFromCache == true`. |
| Cached vocabulary analysis displayed | PASS | `AnalysisCodec` round-trips vocab; pipeline reconstructs from cache. |

## Vocabulary (SPEC §27)

| Criterion | Status | Evidence |
|---|---|---|
| New vocabulary stored | PASS | `VocabularyServiceTests.testUpsertNewItemStartsLearningWithZeroCount`. |
| Lookup count increments | PASS | `testIncrementLookupCount`; pipeline `testLookupCountIncrementsEvenOnCacheHit`. |
| Morphological forms map to canonical lemma | PASS | `testUpsertExistingReturnsSameCanonicalRow` (case-insensitive canonicalization; provider supplies lemma). |
| Frequent vocabulary highlighted more strongly | PASS | `HighlightLevelTests` (bucketed 1→…→6, non-linear per SPEC §13). |
| Understood vocabulary no longer highlighted | PASS | `HighlightLevelTests.testUnderstoodItemNeverHighlighted`; pipeline `testUnderstoodVocabularyIsNotHighlightedButStillCounts`. |

## History (SPEC §27)

| Criterion | Status | Evidence |
|---|---|---|
| Every lookup persisted | PASS | `LookupHistoryServiceTests.testRecordPreservesContextAndText`; pipeline records each lookup. |
| Original selected text preserved | PASS | Same test (`selectedText`). |
| Context preserved | PASS | Same test (`context`); pipeline stores full selection as context. |
| Historical contexts viewable from dashboard | PASS (data) / READY (UI) | `occurrences(forVocabularyId:)` tested; `DashboardView` detail renders them. |

## Dashboard (SPEC §27)

| Criterion | Status | Notes |
|---|---|---|
| Vocabulary list works | READY | `DashboardView` list bound to `VocabularyService.all()`. |
| Lookup count visible | READY | Shown per row and in detail. |
| Vocabulary detail works | READY | Detail pane: meaning, type, counts, dates. |
| Historical contexts visible | READY | Contexts section (data path PASS). |
| "Mark as understood" works | PASS (logic) / READY (UI) | `VocabularyServiceTests.testMarkUnderstoodPersists`; dashboard + popup buttons call it. |
| Understood state persists after restart | PASS | `testMarkUnderstoodPersists` + `DatabaseTests.testMigrationIsIdempotentAcrossReopen` (SQLite file persistence). |

## Persistence (SPEC §27)

| Criterion | Status | Evidence |
|---|---|---|
| Close & reopen app | PASS | Reopen test uses on-disk SQLite; app uses `~/Library/Application Support/Memodics/memodics.sqlite`. |
| Vocabulary remains | PASS | On-disk rows; `all()` after reopen. |
| Lookup counts remain | PASS | Column persisted. |
| Cache remains | PASS | `sentence_cache` on disk. |
| History remains | PASS | `lookup` / `vocabulary_occurrence` on disk. |

---

## Vocabulary Review (SPEC §30)

Core rules are covered by automated tests. The two app-level rows (native
notification, review window) are implemented but not yet click-tested; the manual
steps are listed under *Interactive verification steps → Vocabulary Review* below.

| Criterion | Status | Evidence |
|---|---|---|
| Schedule intervals (1/3/7/16/35) and 04:00 rollover | PASS | `LeitnerScheduleTests`. |
| Answers never touch lookup count / last seen / status | PASS | `ReviewServiceTests`. |
| Meaning is the one from the shown sentence | PASS | `ReviewContextTests`. |
| Card modes per box and self-grade fallback | PASS | `ReviewCardBuilderTests`. |
| Typed answers (exact, almost, wrong) | PASS | `AnswerCheckerTests`. |
| Relearn once, learn-more, new-card limit | PASS | `ReviewSessionTests`, `ReviewEngineTests`. |
| Progress line: position, growing total, first-answer score | PASS | `ReviewSessionTests` (`testProgress…`). |
| Reminder rules (cap, gap, hours, snooze, quiet after session) | PASS | `ReminderPolicyTests`. |
| Notification banner + Review now / Later actions; lookup status stays in the HUD | READY | Manual check pending (steps 10–12 and 17 below). Needs the app installed in an Applications folder. |
| Review window flows (choice, typing, graduation, end screen, fresh session) | READY | Manual check pending (steps 13–16 and 18 below). |

---

## English-Only Vocabulary (SPEC §31)

| Criterion | Status | Evidence |
|---|---|---|
| Non-English selection is translated, no vocabulary stored | PASS | `LookupPipelineTests`. |
| Mixed text keeps English items only | PASS | `LookupPipelineTests`, `EnglishVocabularyTests`. |
| Cached non-English analysis is ignored | PASS | `LookupPipelineTests`. |
| Prompt asks for English-only vocabulary | PASS | `LLMTranslationProviderTests`. |
| Existing non-English words, their non-English occurrences, and words that only came from them purged once, backup first | PASS | `DatabaseTests`. |
| Japanese selection in a real app shows translation only | READY | Manual check pending (step 19 below). |

---

## Interactive verification steps (to move READY → confirmed)

1. `./scripts/build-app.sh release` then `open build/Memodics.app`.
2. Menu bar → *Settings…* → paste an API key (OpenAI-compatible), set target language.
3. Grant Accessibility when prompted (menu → *Grant Accessibility Permission…*).
4. In Safari, select a sentence → press **⌥⌘L** → popup shows translation + highlighted vocab.
5. Re-select the same sentence → popup shows **cached** badge, no network call, counts still rise.
6. Click *Mark understood* → that word stops highlighting on next lookup.
7. Menu → *Vocabulary Dashboard…* → verify list, detail, contexts, mark-understood.
8. Quit and relaunch → verify vocabulary, counts, cache, history all remain.
9. Test clipboard fallback in an app without AX text (copy a value, confirm your
   clipboard is unchanged after a lookup).

### Vocabulary Review (SPEC §30)

Prerequisites: install the app in `/Applications` (a launch from `/tmp` or `build/`
cannot post notifications), allow notifications for Memodics, and have at least one
due card or unreviewed learning word. Log: `~/Library/Logs/Memodics/memodics.log`.
In the Terminal used for these steps define
`DB="$HOME/Library/Application Support/Memodics/memodics.sqlite"` (the path has a
space, so always write `"$DB"` in quotes).

10. Reminder banner: `defaults write com.memodics.app reviewReminderStartHour -int 0`,
    same for `reviewReminderEndHour -int 23`, `defaults delete com.memodics.app reviewReminderState`,
    then relaunch. Within ~60 s the log shows `Reminders: sent "N cards to review · about M min"`
    and a banner "Memodics — N cards to review · about M min" appears with **Review now** / **Later**.
11. Review now: click **Review now** (and, on a fresh banner, the banner body). The log shows
    `action REVIEW_NOW` (or the default action) and the review window opens. Clicking the
    banner does not additionally pop the menu-bar menu.
12. Later: on a fresh banner click **Later**. The log shows `action LATER` then
    `Reminders: snoozed until …`; evaluations in the next hour log `Reminders: not due`.
    About an hour later (at the first 15-minute evaluation after the snooze ends) a new
    reminder is sent even though fewer than 3 h passed since the previous one, unless 3 were
    already sent today. Notification Center then holds a single Memodics reminder (each new
    one replaces the previous). (The reminder state is a binary blob in UserDefaults — verify
    via the log, not `defaults read`.)
13. Menu entry and choice cards: save `sqlite3 "$DB" "SELECT id, lemma, lookup_count, last_seen_at, status FROM vocabulary" > /tmp/vocab-before.txt`.
    The menu-bar menu shows **Review (N)…** (**Review…** at 0), and re-opening the app
    (`open -a Memodics` / Spotlight) shows the same item. Open Review and answer at least one
    card: the four options form a 2×2 grid; press **1–4** (or click a tile), the right
    tile turns green with a check (a wrong pick turns red with a cross), Return
    advances, **Don't know** reveals the answer, Esc closes. The reviewed word is
    highlighted in the sentence (accent colour, underlined). Above the card,
    "position / total" and the ✓ / ✗ count update after each answer; a forgotten card
    adds one to the total and comes back tagged *Relearn*, without changing the count.
    Cards exist only for answered words, so list them now: `sqlite3 "$DB" "SELECT vocabulary_id FROM review_card"`; use one of
    these ids as `<id>` in steps 14 and 16.
14. Typing cards: `sqlite3 "$DB" "UPDATE review_card SET box=3, due_at=0 WHERE vocabulary_id=<id>"`,
    reopen Review. The exact word is accepted; a synonym shows the answer with **Forgot**
    preselected; a one-letter typo on a word of 5+ letters shows "Almost" with **Remembered**
    preselected.
15. Relearn and end screen: a forgotten card reappears once at the end. The last screen reads
    "Done for now" with the next due count (or "Nothing to review right now"), plus
    **Learn 10 more new words** while eligible words remain.
16. Graduation and invariants: `sqlite3 "$DB" "UPDATE review_card SET box=5, due_at=0 WHERE vocabulary_id=<id>"`,
    answer correctly. The prompt "Mark as understood?" appears; Return = **Keep reviewing**
    (card stays in box 5); **Mark as understood** sets the word's status to `understood`.
    Re-run the first query into `/tmp/vocab-after.txt` and `diff` against the before file: only
    words you explicitly marked understood differ (lookup counts and last-seen are untouched).
17. Lookup status in the HUD: with nothing selected press **⌥⌘L**. "No text selected" appears
    in the on-screen HUD panel near the menu bar, not as a notification banner, and nothing is
    added to Notification Center (also with a Focus mode on).
18. Finished window left open: reach "Done for now", then switch to another app without
    closing the window. The log shows `Review session ended` once (closing the window
    afterwards does not log it again). Choosing **Review (N)…** brings the window back with a
    fresh session, not the old end screen. With cards waiting, reminders resume after the
    1-hour quiet period even though the finished window is still open (the log shows
    `windowOpen=false`).

Clean up afterwards (`defaults delete` takes one key per call) with
`for k in reviewReminderStartHour reviewReminderEndHour reviewReminderState; do defaults delete com.memodics.app $k; done`.

### English-Only Vocabulary (SPEC §31)

19. Select Japanese text in Slack or Chrome and press **⌥⌘L**. The popup shows a Vietnamese
    translation with no vocabulary list, and the Dashboard gains no new word.

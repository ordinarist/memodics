# macOS English Reading Assistant — Product Specification

## 1. Product Definition

A native macOS background application that helps users learn English naturally while reading.

The application detects English text selected in other macOS applications, translates it, identifies vocabulary worth learning, remembers every lookup, and progressively stops highlighting vocabulary the user has marked as understood.

The application is a personal reading-memory system, not merely a translation utility.

---

# 2. Non-Negotiable Product Principles

1. The application runs as a background/menu-bar application.
2. It does not require a server or user account.
3. User data is stored locally.
4. SQLite is the local database.
5. Accessibility API is the primary mechanism for detecting selected text.
6. Clipboard-based extraction is the fallback mechanism.
7. The application must never permanently modify the user's clipboard.
8. Translation API calls must be minimized through local caching.
9. Previously translated content must be available without another API call.
10. Vocabulary history must persist across application restarts.
11. A vocabulary item marked as "understood" must no longer be highlighted.
12. Lookup count must be tracked.
13. Higher lookup frequency produces stronger visual highlighting.
14. The application must preserve the original selected text and its context.
15. The MVP is single-user and local-only.
16. Do not add authentication, cloud synchronization, social features, or a backend to the MVP.
17. Do not simulate or invent functionality that macOS does not actually support.
18. Never silently alter the user's original text or clipboard contents.

---

# 3. Target Platform

- macOS only.
- Native application.
- Swift + SwiftUI preferred.
- AppKit may be used wherever required for:
  - Accessibility API
  - menu bar integration
  - floating windows/panels
  - clipboard handling
  - application activation/focus
  - global event handling

Do not use Electron for the MVP.

---

# 4. Application Lifecycle

The application should behave like a background utility.

After launch:

- The application remains available from the menu bar.
- It does not need a normal persistent main window.
- It should optionally support "Launch at Login" if this can be implemented cleanly.
- The application must continue functioning while the user works in other applications.

The user should be able to:

- enable/disable translation detection;
- open the vocabulary dashboard;
- open settings;
- quit the application.

---

# 5. Detecting Selected Text

## Primary mechanism

Use macOS Accessibility APIs.

When the user selects text in another application, attempt to obtain the selected text from the focused UI element.

The implementation must correctly handle Accessibility permission.

If permission is unavailable:

- detect this state;
- show an understandable status in the menu-bar application;
- provide a way to open the relevant macOS Accessibility settings.

Do not pretend that Accessibility API works when permission has not been granted.

---

# 6. Clipboard Fallback

Accessibility API is not guaranteed to work with every application.

When selected text cannot be obtained through Accessibility API, support clipboard extraction.

Fallback flow:

1. Preserve the current clipboard contents.
2. Trigger copy of the user's current selection.
3. Read the clipboard.
4. Determine whether the clipboard contains usable text.
5. Restore the original clipboard contents exactly.
6. Continue processing the extracted text.

The user's clipboard must be restored even if:

- extraction fails;
- translation fails;
- parsing fails;
- an exception/error occurs.

Clipboard restoration must use appropriate error-safe cleanup.

The application must not leave translated text or selected text in the clipboard unintentionally.

---

# 7. Text Qualification

The application should primarily process English text.

Ignore selections that are clearly:

- empty;
- whitespace-only;
- extremely short punctuation-only selections;
- binary/non-text clipboard contents.

The MVP should support:

- a single word;
- multiple words;
- phrases;
- complete sentences;
- multiple sentences;
- paragraphs.

Do not impose an unnecessarily small character limit.

A reasonable maximum may be introduced to protect API cost, but it must be explicit and configurable in code.

---

# 8. Translation Pipeline

Every lookup follows this conceptual pipeline:

Selected Text
→ Normalize
→ Check Sentence Cache
→ Check Vocabulary Database
→ Determine whether external translation/analysis is necessary
→ Call translation/analysis API only when necessary
→ Store result
→ Update vocabulary history
→ Render popup

The exact API provider must be isolated behind a protocol/interface.

Do not hard-code the application architecture around a single provider.

Example abstraction:

```swift
protocol TranslationProvider {
    func analyze(
        text: String,
        knownVocabulary: [VocabularyItem]
    ) async throws -> TranslationResult
}
```

The implementation may initially use one provider.

---

# 9. Translation Result

The translation provider should return structured data rather than an unstructured text blob.

Conceptually:

```json
{
  "translation": "The translated text",
  "vocabulary": [
    {
      "surfaceForm": "withdrew",
      "lemma": "withdraw",
      "meaning": "rút lại",
      "partOfSpeech": "verb"
    }
  ]
}
```

The exact schema may be improved during implementation, but the semantic information must exist.

The system should distinguish:

- original selected text;
- translation;
- vocabulary items;
- vocabulary meanings;
- vocabulary surface forms.

---

# 10. Vocabulary Identification

Vocabulary analysis should identify words and phrases that are potentially useful to an English learner.

It should support:

- individual words;
- phrasal verbs;
- idioms;
- meaningful multi-word expressions;
- collocations when clearly useful.

Examples:

```text
phase out
take into account
be subject to
carry out
```

must be treated as possible vocabulary units rather than blindly splitting every expression into individual words.

Context matters.

Example:

```text
issue
```

may mean different things depending on context.

The translation/analysis layer should determine the contextual meaning.

---

# 11. Vocabulary States

MVP vocabulary state:

```text
learning
understood
```

New vocabulary is initially:

```text
learning
```

When the user marks a vocabulary item as understood:

```text
understood
```

Once understood:

- it remains in the database;
- its history remains available;
- its lookup count remains available;
- it must no longer be highlighted in future popups.

Do not delete understood vocabulary.

---

# 12. Lookup Count

Every time a vocabulary item is encountered through the application's lookup mechanism:

```text
lookupCount += 1
```

The count should be associated with the canonical vocabulary item/lemma where possible.

Surface forms should map to the same vocabulary item.

Example:

```text
withdraw
withdrew
withdrawn
```

should normally map to:

```text
withdraw
```

The implementation should not attempt perfect linguistic morphology in the MVP. Use a sensible canonicalization strategy and allow the model/provider to supply the lemma.

---

# 13. Highlighting

Vocabulary that is still in `learning` state should be highlighted.

The visual intensity should increase with lookup count.

Do NOT use a linear relationship where:

```text
20 lookups = 20× stronger than 1 lookup
```

Use a bounded/logarithmic or bucketed scale.

Suggested levels:

```text
1 lookup       → level 1
2–3            → level 2
4–7            → level 3
8–15           → level 4
16–31          → level 5
32+            → level 6
```

The exact visual colors are implementation details.

Requirements:

- newly encountered vocabulary should be visually distinct;
- frequently encountered vocabulary should become progressively stronger;
- understood vocabulary should have no vocabulary highlight.

---

# 14. Translation Popup

After successful text extraction and translation/cache retrieval, display a small floating popup near the selected text when practical.

The popup should contain:

1. Original selected text.
2. Translation.
3. Vocabulary analysis.
4. Highlighted vocabulary.
5. Lookup counts for relevant vocabulary.
6. Ability to mark vocabulary as understood.

Example:

```text
The company withdrew its offer after negotiations failed.

The company rút lại đề nghị sau khi cuộc đàm phán thất bại.

withdraw × 7
negotiation × 2
```

Vocabulary should be highlighted inside the original English text where practical.

The popup should be lightweight and should not steal keyboard focus unnecessarily.

The user must be able to continue reading after dismissing it.

---

# 15. Sentence Cache

The application must cache translation results locally.

A normalized selected text should produce a deterministic cache key, such as a SHA-256 hash.

Normalization should at minimum:

- trim leading/trailing whitespace;
- normalize repeated whitespace;
- normalize Unicode where appropriate.

Example:

```text
"The company withdrew its offer."
```

and:

```text
"The company withdrew its offer.   "
```

should resolve to the same cache entry.

Cache schema conceptually:

```text
SentenceCache
--------------
id
textHash
normalizedText
translation
analysisJSON
createdAt
lastUsedAt
```

When an identical sentence is selected again:

```text
DB lookup
→ cache hit
→ no translation API call
```

The cached translation and vocabulary analysis should be reused.

---

# 16. Vocabulary Database

Conceptual schema:

```text
Vocabulary
----------
id
lemma
type
meaning
translation
lookupCount
status
firstSeenAt
lastSeenAt
```

Possible `type` values:

```text
word
phrase
phrasal_verb
idiom
collocation
```

The schema may be improved if implementation requires it.

---

# 17. Lookup History

Every lookup must be persisted.

Conceptual schema:

```text
Lookup
------
id
selectedText
normalizedText
sourceApplication
context
translation
createdAt
```

A lookup should preserve enough information to reconstruct what the user actually encountered.

Do not store only the vocabulary word.

The sentence/context is essential.

---

# 18. Vocabulary Occurrences

A vocabulary item can occur in many lookups.

Conceptual schema:

```text
VocabularyOccurrence
--------------------
id
vocabularyId
lookupId
surfaceForm
context
createdAt
```

This allows the dashboard to display real historical examples.

---

# 19. Dashboard

The dashboard must provide at least:

## Vocabulary list

Display:

- vocabulary item;
- meaning;
- lookup count;
- current status;
- first/last seen information where useful.

Example:

```text
ubiquitous       17    learning
nevertheless     11    learning
phase out         8    learning
facilitate        5    understood
```

## Vocabulary detail

When selecting a vocabulary item:

Display:

- canonical word/phrase;
- meaning;
- lookup count;
- status;
- historical contexts/sentences;
- date/time of occurrences;
- button to mark as understood.

Example:

```text
ubiquitous

Meaning:
existing everywhere

Lookups:
17

Contexts:

"Smartphones have become ubiquitous..."

"The technology is now ubiquitous..."

"Ubiquitous computing..."

[Mark as understood]
```

---

# 20. Cached History Must Work Offline

If a sentence has already been translated:

- selecting it again must not require an API connection;
- the cached translation should be displayed;
- cached vocabulary analysis should be displayed;
- lookup counts should still update locally.

The application should therefore remain useful for previously encountered material even when the translation provider is unavailable.

---

# 21. Cost Control

Minimize external API usage.

Required strategy:

```text
Exact sentence cache
        ↓
Vocabulary cache
        ↓
Only then external API
```

Never call the translation API merely because the same sentence has already been translated.

The API provider should receive known vocabulary information where useful so that already-understood vocabulary does not need to be repeatedly analyzed.

---

# 22. Privacy

All lookup history is local by default.

The application must not upload the user's entire reading history.

Only the currently processed text/context necessary for translation/analysis may be sent to the configured translation provider.

Do not add telemetry in the MVP.

---

# 23. Settings

MVP settings should be minimal.

At minimum:

- Enable/disable translation detection.
- Translation provider/API configuration.
- Maximum selected-text size if implemented.
- Launch at login if practical.

Do not build a large settings system.

---

# 24. Error Handling

The application must gracefully handle:

- Accessibility permission denied;
- Accessibility API unavailable;
- clipboard extraction failure;
- clipboard restoration failure;
- translation API failure;
- malformed API response;
- database failure;
- popup rendering failure;
- unsupported application.

Errors should not crash the background application.

The application should continue running after an individual lookup fails.

---

# 25. MVP Exclusions

Do NOT implement:

- user accounts;
- cloud sync;
- mobile application;
- browser extension;
- social features;
- shared vocabulary;
- multiplayer;
- spaced repetition (added post-MVP as Vocabulary Review — see §30);
- gamification;
- payment/subscription;
- web dashboard;
- remote database;
- complicated AI agents.

These may be future products but are outside the MVP.

---

# 26. Technical Quality Requirements

The code should be modular.

Recommended components:

```text
AccessibilityManager
ClipboardFallback
SelectionManager
TranslationProvider
TranslationService
CacheService
VocabularyService
LookupHistoryService
Database
PopupController
DashboardView
MenuBarController
SettingsView
```

Do not put all logic into one SwiftUI view.

Use protocols for external dependencies where practical.

The database layer must be independently testable.

The translation provider must be mockable.

---

# 27. Acceptance Criteria

The MVP is considered functional only when all of the following work:

### Selection

- [ ] Select an English word in Safari.
- [ ] Popup appears.
- [ ] Select an English sentence in Safari.
- [ ] Popup appears.
- [ ] Select text in VS Code.
- [ ] Popup appears.
- [ ] Select text in another supported application.
- [ ] Popup appears.
- [ ] Accessibility permission state is correctly handled.

### Clipboard fallback

- [ ] Fallback works when Accessibility selection is unavailable.
- [ ] Existing clipboard contents are preserved.
- [ ] Existing clipboard contents are restored after extraction.
- [ ] Clipboard is restored even when translation fails.

### Translation

- [ ] New text invokes the translation provider.
- [ ] Translation is displayed.
- [ ] Vocabulary is identified.
- [ ] Contextual meaning is preserved.

### Cache

- [ ] First lookup creates a cache entry.
- [ ] Repeating the exact same normalized text does not invoke the API.
- [ ] Cached translation is displayed.
- [ ] Cached vocabulary analysis is displayed.

### Vocabulary

- [ ] New vocabulary is stored.
- [ ] Lookup count increments.
- [ ] Morphological forms can map to a canonical lemma where supplied.
- [ ] Frequently encountered vocabulary receives stronger highlighting.
- [ ] Understood vocabulary is no longer highlighted.

### History

- [ ] Every lookup is persisted.
- [ ] Original selected text is preserved.
- [ ] Context is preserved.
- [ ] Historical contexts can be viewed from the dashboard.

### Dashboard

- [ ] Vocabulary list works.
- [ ] Lookup count is visible.
- [ ] Vocabulary detail works.
- [ ] Historical contexts are visible.
- [ ] "Mark as understood" works.
- [ ] Understood state persists after restarting the application.

### Persistence

- [ ] Close and reopen the application.
- [ ] Vocabulary remains.
- [ ] Lookup counts remain.
- [ ] Cache remains.
- [ ] History remains.

---

# 28. Implementation Priority

Implement in this order:

1. Native macOS application shell.
2. Menu-bar application.
3. Accessibility permission detection.
4. Accessibility selected-text extraction.
5. Clipboard fallback.
6. SQLite persistence.
7. Translation provider abstraction.
8. Translation API integration.
9. Sentence cache.
10. Vocabulary extraction/storage.
11. Lookup count.
12. Popup.
13. Highlighting.
14. Dashboard.
15. Mark-as-understood.
16. Error handling.
17. Automated tests.
18. Real macOS integration testing.
19. Polish only after all acceptance criteria pass.

Do not build the dashboard before the core lookup pipeline works.

---

# 29. Definition of Done

The application is not considered done merely because it compiles.

Done means:

```text
Build
→ Launch
→ Grant Accessibility permission
→ Select text in real applications
→ Extract text
→ Translate
→ Cache
→ Persist vocabulary
→ Display popup
→ Highlight vocabulary
→ Repeat lookup
→ Verify cache hit
→ Verify lookup count
→ Mark vocabulary understood
→ Restart app
→ Verify persistence
→ Test clipboard fallback
```

The implementation must be tested against actual macOS behavior, not only mocked APIs.

---

# 30. Vocabulary Review (post-MVP)

Spaced review of the user's own `learning` vocabulary, built from the real
sentences they were reading when they looked each word up. This amends the §25
exclusion of spaced repetition; **gamification stays excluded** (no streaks,
points, badges, level-ups or celebration/guilt messaging).

## Schedule (Leitner)

- Five boxes with intervals 1 / 3 / 7 / 16 / 35 days (box 1 → 1 day … box 5 → 35 days).
- *Remembered* moves a card up one box (due = review day + the new box's interval).
  *Forgot* returns it to box 1, due the next day, and counts a lapse.
- Review days roll over at **04:00 local time**: a card due on day D is available
  from 04:00 on D, so a 23:30 session still counts as the same day.
- Only cards that are due can be reviewed; there is no reviewing ahead.
- Only `learning` vocabulary is reviewed. `understood` items are excluded from the
  queue but their card is kept. Re-marking an understood word as learning resets
  its card to box 1, due now.
- A *remembered* answer while already in box 5 is a **graduation**: the card stays
  in box 5 (due +35 days) and the app **suggests** "Mark as understood". It is never
  automatic; "Keep reviewing" leaves the card in box 5.

## Cards

- A card shows a real context sentence and its source application whenever the
  word can be located in it. Contexts rotate across the word's recorded
  occurrences; a long context is trimmed to the sentence containing the word (about
  300 characters). If the word has no recorded context, or cannot be located in the
  one chosen, **no sentence is shown** in any mode (never unrelated text). The
  reviewed term (or its blank) stands out in the sentence: accent colour, bold, and
  — when not blanked — underlined on a light accent background.
- The meaning used is the one from **that sentence's own cached analysis**, falling
  back to the vocabulary meaning when that is missing or blank. No network call is made.
- **Boxes 1–2: choice** — pick the meaning among the correct one and three
  distractors taken from other vocabulary. Picking an option grades automatically;
  a wrong pick or "Don't know" is *forgot*. Distractors prefer the same vocabulary
  type, then the nearest CEFR level; all four meanings are distinct. The options are
  a 2×2 grid of tall numbered tiles (keys 1–4 in reading order); once answered, the
  correct tile turns green and a wrong pick red.
- **Boxes 3–5: typing** — a cloze sentence with the word blanked (every occurrence
  in the excerpt, so the sentence never shows the answer), plus a hint (the meaning
  and the first letter of each word).
- **Self-grade fallback** ("Show answer" → Forgot / Remembered) when fewer than
  three usable distractors exist.
- **Typed answers** are normalized (case, whitespace, curly quotes, trailing
  punctuation) and compared with the lemma and every recorded surface form:
  exact match is *correct*; edit distance 1 for answers of 5+ characters is
  *almost* (Remembered preselected); anything else is *wrong* (Forgot preselected).
  The user can override a non-exact grade.

## Sessions and limits

- Queue: due cards (most overdue first), then new words.
- A word becomes a card when it is **first answered**; quitting before answering
  costs nothing. A new word's first answer is treated as box 1.
- New words per day: default 10, configurable 0–50 in Settings, counted per review
  day. Due cards are never capped. "Learn 10 more new words" on the end screen adds
  10 beyond the daily limit while eligible words remain. New words are ordered by
  lookup count, then most recently seen.
- A card answered *forgot* returns **once** at the end of the same session; the
  relearn answer is logged but does not change box or due date.
- A progress line above each card shows its position and the session total
  ("3 / 12"; the total grows when a forgotten card is re-queued or more words are
  added), a *Relearn* tag on repeats, a thin progress bar, and the session's
  remembered / forgot count of **first answers** (relearn repeats are not scored).
  Added at the user's request (2026-12-16); the end screen still shows no stats.
- The end screen reads "Done for now" (or "Nothing to review right now" when there
  was nothing to review) with the next due count, plus "Learn 10 more new words"
  while eligible words remain; no stats, streaks or celebration.
- Opening review while the window shows a finished session, or one begun before the
  current review day, starts a fresh session; an in-progress session from today is
  just brought to the front.
- Every answer is persisted immediately (`review_card`, `review_log`), so a session
  can be abandoned at any time. The log keeps enough detail to switch scheduler later.

## Invariants

- Review **never** changes `lookup_count`, `last_seen_at`, highlighting or
  `status`. The only exception is the explicit "Mark as understood" action, which
  uses the existing understood flow. Lookups never change the review schedule.
- Review makes **no network call** and works fully offline.

## Reminders

A reminder is sent only when **all** hold: reminders are enabled (default on);
there are cards to review now (due cards plus new words still allowed today);
the time is within active hours (default 09:00–22:00); fewer than 3 reminders have
been sent on the current calendar day (the cap resets at midnight, unlike the review
day, which rolls over at 04:00); at least 3 hours have passed since the previous
one; the user has not snoozed ("Later" snoozes 1 hour); no review session ended
within the last hour; and no review session is in progress in the review window (a
finished screen left open does not count). Evaluation runs about every 15 minutes
and on wake from sleep.

"Later" means "remind me again in about an hour": once the snooze has elapsed, the
3-hour gap is waived for that one reminder (every other rule, including the 3-per-day
cap, still applies); after it is sent the gap applies again.

The native notification reads "Memodics" with the body
`N cards to review · about M min` (about 20 seconds per card) and the actions
**Review now** (also a plain click) and **Later**. A new reminder replaces the
previous one in Notification Center. If notification permission is missing the app
says so (menu and review window) instead of pretending.

Native notifications are used **only** for review reminders. Lookup status messages
("No text selected", "Translation failed", "Detection is off", …) always appear in
the on-screen HUD, which Focus / Do Not Disturb cannot silence.

## Entry points

The reminder notification, the **Review (N)…** item in the menu-bar menu, and the
same item in the menu shown when the app is re-opened (e.g. from Spotlight). There
is no review hotkey; ⌥⌘L remains the lookup hotkey.

## Planned (not built)

A small desktop widget showing review counts is planned as future work.

# 31. English-Only Vocabulary

Memodics is a tool for learning English. Any selected language is translated: the
popup, the lookup history, the sentence cache and offline repeat lookups all work for
non-English text exactly as for English. Only **English** becomes vocabulary — stored,
counted, highlighted, listed in the dashboard, used for the level estimate and
reviewed. Non-English items are dropped before they reach the vocabulary tables.

**Guard rule.** A vocabulary item is English when its lemma contains at least one
letter and every letter is Latin script; the lookup pipeline requires both the lemma and
the surface form to pass. The v4 migration checks stored lemmas and stored occurrence
surface forms. A "letter" is a Unicode scalar whose general
category is uppercase, lowercase, titlecase or other letter; modifier letters, marks,
digits, spaces, punctuation and symbols (such as "→") are ignored. Latin-script ranges:
U+0041–U+005A, U+0061–U+007A, U+00C0–U+024F, U+1E00–U+1EFF and U+FB00–U+FB06. There is
no statistical language detection.

**Prompt rule.** The provider prompt asks for English-only vocabulary items; the guard
rule is the safety net when the provider returns others anyway (including from an old
cached analysis).

**Mixed text** (for example English text with a quoted Japanese phrase) keeps only its
English items. Japanese (or other non-English) text with English words inside is treated
as non-English: translated, no vocabulary.

**Migration.** Schema v4 removes the non-English vocabulary already stored, once,
together with its occurrences, review cards and review logs. It also removes occurrences
whose surface form is not Latin script (for example a Japanese loanword the model gave
an English lemma), and any word whose only occurrences were such; words that had no
occurrences to begin with are kept, and surviving words keep their lookup counts. The
purge includes non-English items marked understood. This is a one-time exception to §11,
approved by the user on 2026-12-16, and §31 grants no general permission to delete
vocabulary. Lookup history and the sentence cache are kept. Before migrating an existing database the app writes an
automatic backup next to it, named `<database path without extension>-pre-v<target
version>-backup.sqlite` (for example `memodics-pre-v4-backup.sqlite`); an existing
backup is never overwritten, and if the backup fails the migration does not run.

There is no language setting.

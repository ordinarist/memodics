# English-Only Vocabulary — Design (short)

**Date:** 2026-12-16
**Status:** Approved by user 2026-12-16 (existing non-English words: delete)
**Relates to:** SPEC §8 (lookup pipeline), §9–§10 (vocabulary extraction), §11
(understood is never deleted), §13 (highlighting), §19 (dashboard), §30 (review).

## Intent

The user sometimes selects Japanese (or other non-English) text just to get a
translation. They are learning English only. Memodics must keep translating any
language, but only English may become vocabulary: highlighted, listed on the
dashboard, counted in the level estimate, or reviewed.

Found in the live data: 137 of 1,798 vocabulary rows are Japanese (ステータス,
条件, 送信…); 3 of them already became review cards. The provider prompt says
"translate the user's English text", but the model still extracts Japanese
vocabulary when given Japanese, and cached analyses already hold those items.

## Goals

- Any-language selection → translation still shown (popup, history, offline cache).
- Only English vocabulary is stored, counted, highlighted, shown or reviewed.
- Mixed text (English with a quoted Japanese phrase) → only the English items.
- The 137 existing non-English words (with their occurrences, review cards and
  review logs) are deleted once; lookup history and sentence cache are kept.
- A backup of the database is written automatically before that deletion.

## Non-goals / anti-goals

- No language picker or setting; English is the only learning language.
- No change to translation itself, the cache key, or the target language.
- Never drop real English vocabulary because of a guess (no statistical language
  detection on short selections — a single English word is often misdetected).

## Approaches

1. **Prompt + local script guard** (chosen). The prompt tells the model the text
   may be in any language, to translate it, and to return vocabulary only for
   English (empty array for non-English text). A deterministic local guard drops
   any item whose lemma or surface form contains a letter outside the Latin
   script — this also cleans analyses already in the sentence cache.
   Covers Japanese/Chinese/Korean/Thai/Cyrillic… deterministically; other
   Latin-script languages (French, Spanish…) rely on the prompt.
2. On-device language detection (NaturalLanguage) per selection. Rejected:
   unreliable on one- or two-word selections, the main English use case.
3. Store a `language` column and hide instead of delete. Rejected by the user:
   keeping the words serves no purpose, and every vocabulary query would need a
   filter.

## Design

- **Guard (Core, pure):** an item is English iff its lemma and surface form each
  contain at least one letter and every letter is Latin script (Basic Latin,
  Latin-1 Supplement, Latin Extended-A/B, Latin Extended Additional). Digits,
  spaces, punctuation and symbols (e.g. "→") are ignored. Known limitation: an
  English lemma containing a Greek/other letter (e.g. "α-particle") is dropped.
- **Pipeline:** the guard runs on the analysis from both the cache-hit and the
  provider path, before any vocabulary upsert, count increment or occurrence.
  The lookup itself (text, translation, source app) is still recorded.
- **Prompt:** text may be in any language; translate it into the target
  language; vocabulary only for English words/expressions; non-English text →
  `"vocabulary": []`.
- **Migration v4:** one-time purge of vocabulary rows that fail the guard;
  `ON DELETE CASCADE` removes their occurrences, review cards and review logs.
  Before running any migration on an existing on-disk database, the app writes a
  copy next to it (`memodics-pre-v<N>-backup.sqlite`, `VACUUM INTO`), skipping
  the copy if that file already exists.
- **Popup:** a non-English selection shows the translation with no vocabulary
  list (existing empty-list behaviour).

## Left to the builder

File/type names, test layout, exact prompt wording within the rules above, and
the SPEC/ACCEPTANCE/README/CLAUDE.md wording.

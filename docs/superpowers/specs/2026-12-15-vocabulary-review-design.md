# Vocabulary Review (Spaced Retrieval) — Design

**Date:** 2026-12-15
**Status:** Approved by user 2026-12-15 (review hotkey removed)
**Relates to:** SPEC §2/§22 (non-negotiables), §11 (vocabulary states), §12 (lookup
count), §13 (highlighting — unchanged), §18 (occurrences), §19 (dashboard),
§24 (errors), §25 (MVP exclusions — amended by this design).

## Intent

Memodics already records every word the user looked up, with its meaning
(in the user's target language, default Vietnamese), CEFR level, lookup count,
and — most valuable — the **real sentences** the user was reading when they
looked it up (`vocabulary_occurrence.context`). Today that data is only browsed in
the dashboard. The user wants to turn it into **long-term memory** with a
flashcard-style review that is safe and simple to build.

How the user will use it (their words, paraphrased):

- Reviews happen **ad hoc**, whenever they have free time — no fixed schedule.
- They want the app to **remind them via notifications**.
- Entry into the review must not depend on the menu-bar icon, which is
  unreliable on their machine (several fix attempts failed; out of scope here).
- They want a **small widget** showing a little learning progress that also acts
  as an entry point.

## Goals

1. Scheduled review of `learning` vocabulary using a Leitner box system.
2. Cards built from the user's own reading contexts; two card modes that get
   harder as a card advances (multiple choice → typing).
3. Gentle, capped reminders through native macOS notifications with
   "Review now" / "Later" actions.
4. Entry points independent of the menu-bar icon: notification, app re-open
   menu, and (Part 2) a desktop/Notification Center widget. (No review hotkey —
   user decision.)
5. A review log rich enough to later switch the scheduler to FSRS by replaying it.

## Non-goals

- FSRS / SM-2 scheduling now (log is kept so it can be added later).
- Reviewing cards ahead of their due date.
- Generating new example sentences or any other AI/API call during review.
- Automatically marking words as understood.
- Fixing the menu-bar icon visibility bug.

## Anti-goals (would make this a failure even if it "works")

- **Gamification:** no streaks, points, badges, levels-up animations, or guilt
  messaging. SPEC §25 keeps gamification excluded.
- **Nagging:** more than 3 reminders a day, reminders during Focus/Do Not Disturb,
  or reminders when there is nothing to review.
- **Corrupting existing semantics:** review must never change `lookup_count`,
  `last_seen_at`, highlighting, or delete anything (SPEC §11, §12, §13).
- **Review debt explosion:** unbounded new cards per day.
- **Any network call** during review (SPEC §2, §20, §21).

## Constraints

- SPEC is the source of truth → this design requires a SPEC amendment (see
  "Documentation updates").
- TDD for `MemodicsCore`; AppKit layer stays thin (CLAUDE.md conventions).
- Swift 5 language mode, no external dependencies, system SQLite.
- Errors in review/reminders must never crash the background app (SPEC §24).
- Never fake capabilities: if notification permission is missing, surface it
  (SPEC §2).

## Approaches considered

### Scheduling algorithm

| Option | Summary | Verdict |
|---|---|---|
| **Leitner boxes** | Remembered → next box; forgot → box 1. Fixed interval per box. | **Chosen.** Trivial to reason about and test, deterministic, robust to missed days, binary grading (no "how well did you remember 0–5" fatigue). |
| SM-2 (SuperMemo/Anki legacy) | Per-card ease factor multiplies the interval. 0–5 grades. | More state; "ease hell" (hard cards stuck at short intervals); grading fatigue. |
| FSRS (Anki default since 2023) | Difficulty/Stability/Retrievability model with optimisable parameters. | Most efficient, but complex math and needs review history to optimise. Kept as a future upgrade via `review_log`. |
| Half-Life Regression (Duolingo) | ML model trained on large populations. | Not viable for a single-user local app. |

The user engaged with the Leitner design throughout (boxes, mode per box) and
chose it implicitly; no one argued for the alternatives.

### Notifications

Native `UNUserNotificationCenter` (chosen) vs. a custom always-on-top reminder
panel. The spike (below) proved native notifications work for this app, giving
Notification Center history, action buttons and Focus support for free.

### Widget build

Xcode project for the widget extension vs. **scripted `swiftc` build inside
`build-app.sh`** (chosen). The spike proved a WidgetKit extension built and
linked by `swiftc` registers, renders and opens the host app — so the repo stays
SwiftPM + script, no `.xcodeproj`.

## Spike findings (2026-12-15, throwaway code in `/tmp/memodics-spike`)

Two minimal host apps (one ad-hoc signed, one Apple Development signed with a
widget extension) on macOS 26.6.2 / Xcode 27.2:

1. **Notifications work with ad-hoc signing** — authorization granted, banner
   posted, and the "Review now" action was delivered to the app delegate
   (`action=REVIEW_NOW`). The comment in `UserNotifier.swift` / `HUDNotifier.swift`
   claiming macOS forbids ad-hoc apps from posting is **wrong**.
2. **Location matters.** Launched from `/tmp`, both apps failed with
   `UNErrorDomain Code=1 "Notifications are not allowed"`; usernoted logged
   *"Failed to find or validate client"*. Copied to `~/Applications` and
   re-registered with LaunchServices, both got the permission prompt.
3. **Widget extension via `swiftc` works** once linked like Xcode links
   app extensions: entry point `_NSExtensionMain` and `-application_extension`
   (from Xcode's `DarwinProductTypes.xcspec`, product type
   `com.apple.product-type.app-extension`). Without the entry point the
   extension starts and exits voluntarily within ~10 ms and never appears in the
   widget gallery.
4. **App Group data sharing works** with a team-prefixed group
   (`<TEAMID>.<name>`) and no provisioning profile: host (non-sandboxed) wrote
   JSON into the group container; sandboxed widget read it and displayed "12".
5. **Widget tap → `widgetURL` → host's `application(_:open:)`** received
   `memodicsspike://review`.
6. Signing identity available: Apple Development, Team ID `8WNUC76Y3S`,
   **expires 2027-01-15** (must be renewed in Xcode → Settings → Accounts).

Spike build flags (for Part 2 reference):

```bash
swiftc -swift-version 5 -sdk "$SDK" -target arm64-apple-macos14.0 -O \
  -parse-as-library -application-extension -module-name MemodicsWidget <sources> \
  -o MemodicsWidget -Xlinker -e -Xlinker _NSExtensionMain -Xlinker -application_extension
# appex Info.plist: CFBundlePackageType=XPC!,
#   NSExtension.NSExtensionPointIdentifier=com.apple.widgetkit-extension
# sign appex (sandbox + app-group entitlements) first, then the app (app-group); no --deep
```

## Design — Part 1: Review core, review window, reminders, entry points

### 1. Scheduling rules (Leitner)

- **Five boxes**, intervals: box 1 → 1 day, box 2 → 3 days, box 3 → 7 days,
  box 4 → 16 days, box 5 → 35 days.
- **Remembered:** box = min(box + 1, 5); due = review day + interval(new box).
  - A *remembered* answer **while already in box 5** is a **graduation**: the
    card stays in box 5 (due +35 days) and the UI offers "Mark as understood?"
    (user decision B — the app suggests, the user decides; SPEC §11).
- **Forgot:** box = 1; due = review day + 1 day. Lapse counter +1.
- **Day granularity with a 04:00 rollover:** "due on day D" means available from
  04:00 local time on day D, so a 23:30 session counts as the same day and an
  ad-hoc reviewer can do "tomorrow's" cards any time tomorrow. (call)
- **No reviewing ahead.** Only cards with due ≤ now are reviewable.
- **Eligible vocabulary:** `status = learning`. `understood` items are excluded
  from the queue but their `review_card` row is kept untouched.
- **Re-marked learning** (dashboard "mark learning" on an understood item):
  card resets to box 1, due now. (call)
- **Lookups do not change the schedule.** One sentence lookup increments
  `lookup_count` for *every* vocabulary item extracted from that sentence
  (`LookupPipeline.swift:81-85`), so a lookup is not reliable evidence that the
  user forgot a particular word.
- **Review never writes** `lookup_count`, `last_seen_at`, or `status` — except
  the explicit "Mark as understood" button, which calls the existing
  `VocabularyService.markUnderstood`.

### 2. New cards and limits

- A vocabulary item becomes a card when it is **first answered** — that is the
  moment of introduction, which creates its `review_card` row and sets
  `introduced_at`. Quitting a session before answering costs nothing: unanswered
  new words stay plain vocabulary and don't turn into uncapped due cards. (call)
- A new word is treated as box 1 for its first answer (choice mode); the normal
  rules then apply (remembered → box 2 due +3 days; forgot → box 1 due +1 day).
- **"Cards to review now"** = due cards + min(new words still allowed today,
  eligible new words). This single number drives the reminder condition, the
  menu item, the notification text and the widget. Without counting new words,
  a fresh install would never remind the user and the feature would never
  start. (call)
- **New-card order:** `lookup_count DESC, last_seen_at DESC` (the words the user
  keeps running into first — same ordering as the dashboard).
- **Daily new-card limit:** default 10, configurable in Settings (0–50).
  Counted by `introduced_at` (first answer) within the current (04:00-rollover)
  day. "Learn 10 more" raises today's allowance by 10.
- **Due cards are never capped** — the new-card limit is what keeps the daily
  load bounded. Every answer is persisted immediately, so the user can stop at
  any time.
- **"Learn 10 more new words"** button on the end-of-session screen introduces
  10 extra new cards beyond today's limit (only shown if eligible words remain).

### 3. Card modes

Both modes show the context sentence and its source app (from
`lookup.source_application`). Mode is chosen by box.

**Meaning shown is the meaning in *that* sentence.** `vocabulary.meaning` is
written on the first lookup and never updated, but a polysemous word ("bank")
can mean different things in different occurrences, and cards rotate through
occurrences. So the "correct meaning" (choice answer and typing hint) is taken
from the sentence's own analysis: occurrence → `lookup.normalized_text` →
sentence-cache key → `analysis_json` → the entry with the same lemma + type.
Fall back to `vocabulary.meaning` if not found. No network call. Distractors
must differ from both. (call)

**Box 1–2 — Choice (recognition: "see the word, know the meaning").**

```
 "The EU plans to **phase out** coal power plants by 2030."   — Safari
 What does “phase out” mean?
  [1] tăng cường đầu tư      [2] loại bỏ dần
  [3] trì hoãn               [4] khuyến khích            [ Don't know ]
```

- 1 correct meaning + 3 distractor meanings from *other* vocabulary items:
  prefer same `type`, then nearest CEFR level; exclude the same lemma and any
  meaning textually identical (normalized) to the correct one.
- Option order is shuffled with a seed so it is deterministic in tests.
- Picking an option **auto-grades** (correct → remembered; wrong or
  "Don't know" → forgot), reveals the right answer, Enter continues.
- **Fallback:** fewer than 3 usable distractors → *self-grade* card
  ("Show answer" → Forgot / Remembered).

**Box 3–5 — Typing (recall: produce the word).**

```
 "The EU plans to ______ coal power plants by 2030."   — Safari
  Hint: loại bỏ dần · p… o…
  [ ____________ ]                 [ Don't know ]  [ Check ⏎ ]
```

- The hint (meaning + first letter of each word of the expected answer) is
  required: without it, many words fit the blank and the card is unanswerable.
- **Cloze:** replace the occurrence's `surface_form` in the sentence with a blank.
  If the surface form cannot be located in the context (e.g. a split phrasal
  verb "take it into account"), show **no sentence** — only the hint and the
  input — rather than reveal the answer. (call)

**Context selection.** Rotate through the item's occurrences across reviews
(deterministically, e.g. `review_count mod occurrence_count` over occurrences
ordered by `created_at`), so the word is met in varied sentences. Trim a long
context (occurrences store the whole selection, possibly a paragraph) to the
sentence containing the surface form, capped at ~300 characters with ellipses.
(call)

### 4. Answer checking (typing mode)

Normalize both sides: trim, lowercase, collapse whitespace, curly → straight
apostrophes/quotes, strip trailing punctuation. Accepted answers = the lemma ∪
every `surface_form` recorded for the item.

| Outcome | Rule | UI |
|---|---|---|
| Correct | exact match after normalization | auto "remembered", Enter continues |
| Almost | edit distance 1 for answers ≥ 5 chars | shows "Almost: *phase out*", **Remembered** preselected, user confirms |
| Wrong | otherwise (incl. synonyms) | answer shown next to what was typed, **Forgot** preselected, user may pick Remembered |

Synonyms cannot be verified offline without an API call, so the user is the
final judge for non-exact answers. `review_log.auto_graded` records whether the
app's suggestion was accepted.

### 5. Session flow

- Queue: due cards (most overdue first), then new cards up to the remaining
  daily allowance.
- **Relearn pass:** cards answered *forgot* reappear **once** at the end of the
  same session. The relearn answer is logged (`is_relearn = 1`) but does not
  change box or due date.
- Graduation prompt appears inline after a remembered box-5 answer:
  *"You've remembered “phase out” through all 5 boxes. Mark as understood?"*
  **[Mark as understood] [Keep reviewing]** — "Keep reviewing" leaves it in box 5.
- End screen: "Done for now · next: 8 cards tomorrow" + "Learn 10 more new
  words". No streaks, scores or celebration.
- Keyboard-first: 1–4 to choose, Enter to check/continue, Esc closes.
- Time estimate used by reminders and the widget: **~20 s per card**.

### 6. Persistence — schema v3

```sql
CREATE TABLE review_card (
    vocabulary_id    INTEGER PRIMARY KEY REFERENCES vocabulary(id) ON DELETE CASCADE,
    box              INTEGER NOT NULL,          -- 1..5
    due_at           REAL NOT NULL,             -- epoch seconds (04:00 of due day)
    introduced_at    REAL NOT NULL,
    last_reviewed_at REAL,
    review_count     INTEGER NOT NULL DEFAULT 0,
    lapse_count      INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_review_card_due ON review_card(due_at);

CREATE TABLE review_log (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    vocabulary_id INTEGER NOT NULL REFERENCES vocabulary(id) ON DELETE CASCADE,
    reviewed_at   REAL NOT NULL,
    mode          TEXT NOT NULL,      -- 'choice' | 'typing' | 'self'
    result        TEXT NOT NULL,      -- 'remembered' | 'forgot'
    auto_graded   INTEGER NOT NULL,   -- 1 = app's grade accepted unchanged
    box_before    INTEGER NOT NULL,
    box_after     INTEGER NOT NULL,
    is_relearn    INTEGER NOT NULL DEFAULT 0,
    response_ms   INTEGER
);
CREATE INDEX idx_review_log_vocabulary ON review_log(vocabulary_id);
```

Additive only: no existing table or column changes. Vocabulary is never
deleted, so the cascades are defensive only.

### 7. Core components (`Sources/MemodicsCore/Review/`, all TDD)

| Component | Responsibility |
|---|---|
| `LeitnerSchedule` | Pure: intervals, next (box, due) for a result, 04:00 day rollover. |
| `ReviewService` | DB: introduce cards, due/new queries, record answer + log, counts (due now, next due time/count, introduced today), reset on re-learn. |
| `ReviewCardBuilder` | Context choice/rotation, sentence trimming, cloze, hint, distractor selection (seeded), fallbacks. |
| `AnswerChecker` | Pure normalization + correct/almost/wrong. |
| `ReviewSession` | Pure queue state machine: ordering, relearn pass, "learn more". |
| `ReminderPolicy` | Pure decision: should a reminder fire now? |
| `ReviewSnapshot` | Codable numbers-only summary (due now, est. minutes, learning/understood counts, upcoming due timeline) — used by menu and Part 2 widget. |

The "re-marked learning → reset card" rule must live in Core and be covered by
a test (the builder decides whether `VocabularyService.markLearning` calls into
`ReviewService` or a small coordinator does).

### 8. Reminders

`ReminderPolicy` fires a reminder only when **all** hold:

- reminders enabled (Settings, default on);
- cards to review now > 0 (due + new allowed today, see §2);
- now within active hours (Settings, default 09:00–22:00);
- fewer than 3 reminders already today;
- ≥ 3 h since the previous reminder;
- not snoozed ("Later" snoozes 1 h);
- no review session finished in the last 1 h and the review window isn't open.

The app evaluates the policy on a timer (~every 15 min) and on wake from sleep.
Notification: title "Memodics", body "12 cards to review · about 4 min",
category with actions **Review now** (opens the review window) and **Later**
(snooze 1 h). Clicking the banner itself = Review now. Focus / Do Not Disturb is
respected by the system.

**Fix `UserNotifier` first (time-boxed).** The spike shows ad-hoc signing is
not the blocker, so the real reason the installed app falls back to the HUD must
be found. The installed copy is already at `/Applications/Memodics.app` and
listed in System Settings → Notifications, so "wrong location" is unlikely to
be the whole story; other hypotheses: an earlier denial/disabled toggle, an
authorization race (`authorized` set asynchronously), or a stale LaunchServices
registration from a `build/` copy. Then: one notification owner that sets the
`UNUserNotificationCenter` delegate, registers the review category, and routes
actions. If permission is denied, show the status in the menu **and** in the
review window ("Review reminders: notifications are off — Open Settings")
instead of pretending (SPEC §2) — the menu alone may be invisible.

If native delivery still fails after the time box, **move the Part 2 signing
change into Part 1** (the user already approved switching to Apple Development
signing) and re-test. If it still fails, stop and report to the user — do not
silently substitute a custom reminder panel. (call)

### 9. Entry points (Part 1)

1. Notification (banner click / "Review now").
2. Menu item **"Review (12)"** — present in the status menu and in the
   re-open menu (`AppDelegate.applicationShouldHandleReopen` → `showMenu`), so
   Spotlight → "Memodics" reaches it even without the icon.

**No review hotkey** — the user decided against a second global hotkey.
`HotKeyManager` stays as is (⌥⌘L for lookup only).

### 10. Settings additions

New cards per day (default 10), reminders on/off (default on), active hours
(default 09:00–22:00). Max reminders/day (3), minimum gap (3 h) and snooze (1 h)
are constants for now.

## Design — Part 2: Widget

Built after Part 1 ships; consumes `ReviewSnapshot`.

- **Small widget** (`systemSmall`), numbers only — no words or sentences:

  ```
  ┌──────────────────┐   ┌──────────────────┐
  │ Memodics         │   │ Memodics         │
  │  12              │   │  ✓ Done for now  │
  │  to review       │   │  Next: 8 cards   │
  │  ~4 min          │   │  at 15:00        │
  │  84 learning     │   │  84 learning     │
  │  31 understood   │   │  31 understood   │
  └──────────────────┘   └──────────────────┘
  ```

- Tap → `memodics://review` (register `CFBundleURLTypes`) → review window.
- Data: host writes `ReviewSnapshot` JSON to the App Group container
  (`8WNUC76Y3S.<group-name>`) after every review answer, lookup, and status
  change, then calls `WidgetCenter.shared.reloadAllTimelines()`. The snapshot
  includes upcoming due times so the widget's timeline advances the count on
  its own.
- **Signing is optional at build time.** When a signing identity is supplied
  (env var, e.g. `MEMODICS_SIGN_IDENTITY`), `build-app.sh` derives the Team ID,
  builds and embeds the widget, writes the App Group ID into both entitlements
  files and both Info.plists (the app reads it at runtime), and signs per the
  spike recipe. **Without an identity it behaves exactly as today** — ad-hoc
  signed, no widget — so the public `Memodics.zip` release and other people's
  builds keep working unchanged. Shipping the widget in public releases is out
  of scope (it would need a distribution identity). (call)
  Consequences of the signed build, to document in README:
  - Accessibility permission must be re-granted **once** after the switch;
    afterwards grants are expected to survive rebuilds (designated requirement
    no longer tied to the binary hash).
  - Certificate expires 2027-01-15 — renew in Xcode before then.
  - The app must run from `/Applications` (or `~/Applications`) for the
    widget to register and notifications to work.
- The widget does not link `MemodicsCore`'s database; it only decodes the
  snapshot (shared Codable type or a small duplicated struct — builder's call).

## Documentation updates

- **SPEC.md:** §25 — move "spaced repetition" out of the exclusion list with a
  pointer to a new section; keep "gamification" excluded. Add a new section
  (e.g. §30 "Vocabulary Review") capturing the rules in Part 1 §1–§9 and the
  widget in Part 2.
- **ACCEPTANCE.md:** new review / reminder / widget criteria with
  PASS/READY status.
- **README.md:** review usage, reminders, widget install, signing and
  certificate renewal.
- **CLAUDE.md:** test count, `Review/` module, widget build notes.
- Correct the wrong ad-hoc-notification comments in `UserNotifier.swift` and
  `HUDNotifier.swift`.

## Testing

- **Core (TDD):** schedule intervals and rollover edge cases (23:59 / 03:59 /
  04:00); promote/demote/graduation; new-card limit and "learn more";
  understood exclusion; reset on re-learn; review never alters
  `lookup_count`/`last_seen_at`/`status`; card builder (sentence trimming,
  cloze found / not found, multi-word units, distractor rules + fallback,
  rotation); answer checker (case, apostrophes, surface forms, typo distance,
  short words, wrong); session queue (order, relearn once, no schedule change on
  relearn); reminder policy (each condition); migration v3 on a v2 database
  preserves all existing rows.
- **App (build + launch, manual):** notification permission + actions,
  menu item and re-open menu, review window flows in both modes, graduation
  prompt. Part 2: widget appears in the gallery, shows correct counts, tap
  opens the review window.

## Left to the builder

- SwiftUI layout/styling of the review window and widget.
- Exact `ReviewService` API shape and where the re-learn reset is wired (rule
  must be Core-tested).
- Whether the widget binary is a SwiftPM executable target (with
  `unsafeFlags` linker settings) or compiled directly by `build-app.sh`.
- App Group name suffix; snapshot file name.
- Timer mechanics for reminder evaluation.

## Calls made in this design (for the user to check)

1. UI text in **English**, matching the rest of the app; meanings stay in the
   configured target language (Vietnamese).
2. Day rollover at **04:00**.
3. Intervals **1 / 3 / 7 / 16 / 35 days**.
4. Typo tolerance: edit distance 1 for answers ≥ 5 characters.
5. Context rotates across occurrences; long contexts trimmed to one sentence.
6. If the blank can't be placed, the typing card shows no sentence.
7. Re-marking an understood word as learning resets its card to box 1.
8. "Keep reviewing" after graduation leaves the card in box 5 (35-day cycle).
9. ~~Hotkey ⌃⌥⌘R~~ — dropped by the user; no review hotkey.
10. Part 1 keeps the current ad-hoc signing; the signing change happens only in
    Part 2 with the widget — unless notifications can't be fixed under ad-hoc
    signing, in which case it moves into Part 1.
11. A new word becomes a card on its **first answer**; quitting early costs
    nothing.
12. Reminders, menu count and widget count **new words allowed today** as well
    as due cards ("12 cards to review").
13. Cards use the word's meaning **in the shown sentence** (from the sentence
    cache), not only the first-recorded meaning.
14. Widget/signing is opt-in at build time; the public release stays ad-hoc
    without the widget.

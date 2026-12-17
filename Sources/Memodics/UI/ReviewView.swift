import SwiftUI
import MemodicsCore

/// Drives one review window session. Orchestrates `ReviewEngine` calls and UI state only;
/// scheduling, card building and answer checking all live in MemodicsCore. Every engine
/// call is caught and logged so a bad card is skipped instead of crashing the app (SPEC §24).
@MainActor
final class ReviewViewModel: ObservableObject {

    static let skippedMessage = "Something went wrong — this card was skipped."

    struct Graduation: Equatable {
        let vocabularyId: Int64
        let lemma: String
    }

    struct Finished: Equatable {
        let nothingQueued: Bool
        let nextDue: String?
        let canLearnMore: Bool
    }

    /// What is shown once an answer has been recorded and the user only needs to continue.
    enum Reveal: Equatable {
        case choice(picked: Int?)
        case typedCorrect(typed: String)
        case typedGaveUp(expected: String)
        case graded
    }

    enum Stage: Equatable {
        case asking
        /// Self-grade card with its meaning shown, waiting for Forgot / Remembered.
        case selfRevealed
        /// Typed answer was not exact; the user decides Forgot / Remembered.
        case grading(typed: String, verdict: AnswerVerdict)
        case revealed(Reveal)
    }

    @Published private(set) var card: ReviewCardContent?
    @Published private(set) var stage: Stage = .asking
    @Published private(set) var graduation: Graduation?
    @Published private(set) var finished: Finished?
    @Published private(set) var message: String?
    @Published private(set) var notificationsOff = false
    /// Changes for every presented card so the view can reset per-card state.
    @Published private(set) var cardToken = 0
    /// Session totals and score; refreshed on every card and after every answer.
    @Published private(set) var progress = ReviewProgress(completed: 0, total: 0, remembered: 0, forgot: 0)
    /// 1-based position of the card on screen, fixed while it is shown.
    @Published private(set) var cardPosition = 0
    @Published private(set) var cardIsRelearn = false
    @Published var typedText = ""

    private let environment: AppEnvironment
    private let settings: SettingsStore
    private let notificationsAllowed: () -> Bool?
    private let onOpenNotificationSettings: () -> Void
    private let onSessionEnded: () -> Void
    private let logger: Logging

    private var engine: ReviewEngine?
    private var sessionStartedAt: Date?
    /// `answeredCount` when the session end was last reported, so closing the window after the
    /// finished screen doesn't report the same session again.
    private var answeredCountAtLastReport = 0
    private var hadCards = false
    private var shownAt = Date()
    private var firstActionMs: Int?

    init(environment: AppEnvironment, settings: SettingsStore,
         notificationsAllowed: @escaping () -> Bool?,
         onOpenNotificationSettings: @escaping () -> Void,
         onSessionEnded: @escaping () -> Void,
         logger: Logging) {
        self.environment = environment
        self.settings = settings
        self.notificationsAllowed = notificationsAllowed
        self.onOpenNotificationSettings = onOpenNotificationSettings
        self.onSessionEnded = onSessionEnded
        self.logger = logger
    }

    var answeredCount: Int { engine?.session.answeredCount ?? 0 }

    /// True while a session started in the current review day (04:00 rollover) has not
    /// reached its finished screen. A finished or stale session is not "in progress".
    func isInProgress(now: Date = Date()) -> Bool {
        guard let sessionStartedAt, finished == nil else { return false }
        return sessionStartedAt >= LeitnerSchedule.reviewDayStart(for: now, calendar: .autoupdatingCurrent)
    }

    /// Reports the session end (quiet period for reminders) when cards were answered since
    /// the last report. Called on reaching the finished screen and when the window closes.
    func reportSessionEndIfNeeded() {
        let answered = answeredCount
        guard answered > answeredCountAtLastReport else { return }
        answeredCountAtLastReport = answered
        onSessionEnded()
    }

    // MARK: - Session

    /// Begins a fresh session with a new engine.
    func start() {
        card = nil
        finished = nil
        graduation = nil
        message = nil
        typedText = ""
        hadCards = false
        sessionStartedAt = Date()
        answeredCountAtLastReport = 0
        cardPosition = 0
        cardIsRelearn = false
        refreshNotificationStatus()

        let engine = environment.makeReviewEngine(newPerDay: settings.reviewNewPerDay)
        self.engine = engine
        do {
            try engine.start()
        } catch {
            logger.error("Review start failed: \(error)")
            message = "Something went wrong — the review could not be loaded."
        }
        loadNext()
    }

    func refreshNotificationStatus() {
        notificationsOff = notificationsAllowed() == false
        // The status is re-read asynchronously; look once more shortly after.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self else { return }
            self.notificationsOff = self.notificationsAllowed() == false
        }
    }

    func openNotificationSettings() { onOpenNotificationSettings() }

    private func loadNext() {
        guard let engine else { return }
        while true {
            do {
                guard let content = try engine.currentCard() else {
                    showFinished()
                    return
                }
                present(content)
                return
            } catch {
                logger.error("Review card failed: \(error)")
                message = Self.skippedMessage
                hadCards = true
                engine.skipCurrent()
            }
        }
    }

    private func present(_ content: ReviewCardContent) {
        card = content
        finished = nil
        stage = .asking
        typedText = ""
        hadCards = true
        shownAt = Date()
        firstActionMs = nil
        refreshProgress()
        cardPosition = progress.completed + 1
        cardIsRelearn = engine?.session.current?.isRelearn ?? false
        cardToken += 1
    }

    private func refreshProgress() {
        if let engine { progress = engine.session.progress }
    }

    private func showFinished() {
        card = nil
        refreshProgress()
        var next: String?
        var canMore = false
        if let engine {
            do {
                if let due = try engine.nextDue() {
                    next = Self.nextDueText(dueAt: due.dueAt, count: due.count)
                }
            } catch {
                logger.error("Review nextDue failed: \(error)")
            }
            do {
                canMore = try engine.canLearnMore()
            } catch {
                logger.error("Review canLearnMore failed: \(error)")
            }
        }
        finished = Finished(nothingQueued: !hadCards, nextDue: next, canLearnMore: canMore)
        reportSessionEndIfNeeded()
    }

    /// `Next: 8 cards tomorrow` / `Next: 1 card on Dec 18`.
    static func nextDueText(dueAt: Date, count: Int, now: Date = Date(),
                            calendar: Calendar = .current) -> String {
        let today = LeitnerSchedule.reviewDayStart(for: now, calendar: calendar)
        let dueDay = LeitnerSchedule.reviewDayStart(for: dueAt, calendar: calendar)
        let days = calendar.dateComponents([.day], from: today, to: dueDay).day ?? 0
        let when: String
        if days == 1 {
            when = "tomorrow"
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.dateFormat = "MMM d"
            when = "on \(formatter.string(from: dueDay))"
        }
        return "Next: \(count) card\(count == 1 ? "" : "s") \(when)"
    }

    // MARK: - Answering

    /// Choice card: pick option `index` (0-based).
    func pick(_ index: Int) {
        guard stage == .asking, let card, card.mode == .choice,
              card.choices.indices.contains(index) else { return }
        markFirstAction()
        let correct = index == card.correctChoiceIndex
        if submit(correct ? .remembered : .forgot, autoGraded: true) {
            stage = .revealed(.choice(picked: index))
        }
    }

    /// "Don't know" on a choice or typing card: counts as forgotten.
    func dontKnow() {
        guard stage == .asking, let card, card.mode != .selfGrade else { return }
        markFirstAction()
        guard submit(.forgot, autoGraded: true) else { return }
        stage = card.mode == .choice
            ? .revealed(.choice(picked: nil))
            : .revealed(.typedGaveUp(expected: expectedAnswer(card)))
    }

    /// Typing card: check what was typed.
    func check() {
        guard stage == .asking, let card, card.mode == .typing else { return }
        let typed = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        markFirstAction()
        let verdict = AnswerChecker.check(typed, accepted: card.acceptedAnswers)
        if verdict == .correct {
            if submit(.remembered, autoGraded: true) {
                stage = .revealed(.typedCorrect(typed: typed))
            }
        } else {
            stage = .grading(typed: typed, verdict: verdict)
        }
    }

    /// Self-grade card: reveal the meaning.
    func showAnswer() {
        guard stage == .asking, let card, card.mode == .selfGrade else { return }
        markFirstAction()
        stage = .selfRevealed
    }

    /// Forgot / Remembered after a typing check or a self-grade reveal.
    func grade(_ result: ReviewResult) {
        let autoGraded: Bool
        switch stage {
        case .grading(_, let verdict): autoGraded = result == verdict.suggestedResult
        case .selfRevealed: autoGraded = false
        default: return
        }
        guard submit(result, autoGraded: autoGraded) else { return }
        if graduation == nil {
            loadNext()
        } else {
            stage = .revealed(.graded)
        }
    }

    /// "Next" after an auto-graded answer was revealed.
    func next() {
        guard case .revealed = stage, graduation == nil else { return }
        loadNext()
    }

    func markUnderstood() {
        guard let graduation else { return }
        do {
            try environment.vocabulary.markUnderstood(id: graduation.vocabularyId)
        } catch {
            logger.error("Mark understood failed: \(error)")
            message = "Couldn’t mark “\(graduation.lemma)” as understood."
        }
        self.graduation = nil
        loadNext()
    }

    func keepReviewing() {
        graduation = nil
        loadNext()
    }

    func learnMore() {
        guard let engine else { return }
        do {
            try engine.learnMore()
        } catch {
            logger.error("Review learnMore failed: \(error)")
            message = Self.skippedMessage
        }
        loadNext()
    }

    // MARK: - Helpers

    func expectedAnswer(_ card: ReviewCardContent) -> String {
        card.acceptedAnswers.first ?? card.lemma
    }

    private func markFirstAction() {
        if firstActionMs == nil {
            firstActionMs = max(0, Int(Date().timeIntervalSince(shownAt) * 1000))
        }
    }

    /// Records the answer; on failure logs, skips the card and moves on (returns false).
    private func submit(_ result: ReviewResult, autoGraded: Bool) -> Bool {
        guard let engine, let card else { return false }
        message = nil
        do {
            let outcome = try engine.submit(result: result, mode: card.mode, autoGraded: autoGraded,
                                            responseMs: firstActionMs)
            if outcome.graduated {
                graduation = Graduation(vocabularyId: card.vocabularyId, lemma: card.lemma)
            }
            refreshProgress()
            return true
        } catch {
            logger.error("Review submit failed: \(error)")
            message = Self.skippedMessage
            engine.skipCurrent()
            loadNext()
            return false
        }
    }
}

// MARK: - Views

struct ReviewView: View {
    @ObservedObject var model: ReviewViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if model.notificationsOff { banner }
            Group {
                if let finished = model.finished {
                    FinishedView(model: model, finished: finished)
                } else if let card = model.card {
                    VStack(alignment: .leading, spacing: 16) {
                        ReviewProgressHeader(position: model.cardPosition, isRelearn: model.cardIsRelearn,
                                             progress: model.progress)
                        ReviewCardView(model: model, card: card)
                            .id(model.cardToken)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 400, idealHeight: 440)
        .background {
            // Esc closes the window.
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshNotificationStatus()
        }
    }

    private var banner: some View {
        HStack {
            Image(systemName: "bell.slash")
            Text("Review reminders are off — notifications are disabled for Memodics.")
                .font(.callout)
            Spacer()
            Button("Open Settings…") { model.openNotificationSettings() }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.yellow.opacity(0.25))
    }
}

private struct ReviewCardView: View {
    @ObservedObject var model: ReviewViewModel
    let card: ReviewCardContent
    @FocusState private var typingFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let sentence = card.sentence {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ReviewSentenceText.attributed(sentence))
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let app = card.sourceApplication, !app.isEmpty {
                        Text("— \(app)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            switch card.mode {
            case .choice: choiceBody
            case .typing: typingBody
            case .selfGrade: selfGradeBody
            }

            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var question: some View {
        Text("What does “\(card.lemma)” mean?").font(.headline)
    }

    // MARK: Choice

    private var choiceBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            question
            // 2×2 grid in reading order: 1 2 / 3 4. Each row is as tall as its taller tile.
            VStack(spacing: 10) {
                ForEach(Array(stride(from: 0, to: card.choices.count, by: 2)), id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(row..<min(row + 2, card.choices.count), id: \.self) { index in
                            choiceTile(index)
                        }
                        if row + 1 >= card.choices.count {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            actions
        }
    }

    private func choiceTile(_ index: Int) -> some View {
        Button { model.pick(index) } label: {
            Text(card.choices[index])
        }
        .buttonStyle(ChoiceTileStyle(number: index + 1, state: choiceState(index)))
        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
    }

    private func choiceState(_ index: Int) -> ChoiceTileState {
        guard case .revealed(.choice(let picked)) = model.stage else { return .idle }
        if index == card.correctChoiceIndex { return .correct }
        if index == picked { return .wrong }
        return .dimmed
    }

    // MARK: Typing

    private var typingBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let hint = card.hint {
                Text("Hint: \(hint)").font(.callout).foregroundStyle(.secondary)
            }
            typingField
            actions
        }
    }

    @ViewBuilder
    private var typingField: some View {
        switch model.stage {
        case .asking:
            TextField("Type the word or phrase", text: $model.typedText)
                .textFieldStyle(.roundedBorder)
                .focused($typingFocused)
                .onSubmit { model.check() }
                .onAppear { typingFocused = true }
        case .grading(let typed, let verdict):
            HStack(spacing: 12) {
                Text(typed).strikethrough(isWrong(verdict))
                switch verdict {
                case .almost(let expected):
                    Text("Almost: \(expected)").foregroundStyle(.orange).bold()
                case .wrong(let expected):
                    Text("Answer: \(expected)").foregroundStyle(.red).bold()
                case .correct:
                    EmptyView()
                }
            }
        case .revealed(.typedCorrect(let typed)):
            HStack(spacing: 12) {
                Text(typed).foregroundStyle(.green).bold()
                Image(systemName: "checkmark").foregroundStyle(.green)
            }
        case .revealed(.typedGaveUp(let expected)):
            Text("Answer: \(expected)").foregroundStyle(.red).bold()
        default:
            EmptyView()
        }
    }

    private func isWrong(_ verdict: AnswerVerdict) -> Bool {
        if case .wrong = verdict { return true }
        return false
    }

    // MARK: Self-grade

    private var selfGradeBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            question
            if model.stage == .selfRevealed {
                Text(card.meaning).font(.title3).foregroundStyle(.green)
            }
            actions
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        if let graduation = model.graduation {
            GraduationPrompt(model: model, graduation: graduation)
        } else {
            switch model.stage {
            case .asking:
                askingActions
            case .selfRevealed:
                HStack {
                    Spacer()
                    Button("Forgot") { model.grade(.forgot) }
                    Button("Remembered") { model.grade(.remembered) }
                }
            case .grading(_, let verdict):
                HStack {
                    Spacer()
                    gradeButton("Forgot", .forgot, suggested: verdict.suggestedResult)
                    gradeButton("Remembered", .remembered, suggested: verdict.suggestedResult)
                }
            case .revealed:
                HStack {
                    Spacer()
                    Button("Next") { model.next() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    @ViewBuilder
    private var askingActions: some View {
        switch card.mode {
        case .choice:
            HStack {
                Button("Don't know") { model.dontKnow() }
                Spacer()
            }
        case .typing:
            HStack {
                Button("Don't know") { model.dontKnow() }
                Spacer()
                Button("Check") { model.check() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        case .selfGrade:
            HStack {
                Spacer()
                Button("Show answer") { model.showAnswer() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private func gradeButton(_ title: String, _ result: ReviewResult, suggested: ReviewResult) -> some View {
        if result == suggested {
            Button(title) { model.grade(result) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        } else {
            Button(title) { model.grade(result) }
        }
    }
}

private struct GraduationPrompt: View {
    @ObservedObject var model: ReviewViewModel
    let graduation: ReviewViewModel.Graduation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("You’ve remembered “\(graduation.lemma)” through all 5 boxes. Mark as understood?")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Mark as understood") { model.markUnderstood() }
                // Return keeps reviewing: the safe default for an action that stops highlighting.
                Button("Keep reviewing") { model.keepReviewing() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct FinishedView: View {
    @ObservedObject var model: ReviewViewModel
    let finished: ReviewViewModel.Finished

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            Text(finished.nothingQueued ? "Nothing to review right now" : "Done for now")
                .font(.title2.bold())
            if let next = finished.nextDue {
                Text(next).foregroundStyle(.secondary)
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
            if finished.canLearnMore {
                Button("Learn \(ReviewEngine.learnMoreCount) more new words") { model.learnMore() }
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

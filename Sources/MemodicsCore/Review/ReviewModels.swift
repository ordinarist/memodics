import Foundation

/// How a card was presented and answered.
public enum ReviewMode: String, Sendable {
    case choice
    case typing
    case selfGrade = "self"
}

/// Leitner scheduling state for one vocabulary item.
public struct ReviewCard: Equatable, Sendable {
    public var vocabularyId: Int64
    public var box: Int
    public var dueAt: Date
    public var introducedAt: Date
    public var lastReviewedAt: Date?
    public var reviewCount: Int
    public var lapseCount: Int

    public init(vocabularyId: Int64, box: Int, dueAt: Date, introducedAt: Date,
                lastReviewedAt: Date?, reviewCount: Int, lapseCount: Int) {
        self.vocabularyId = vocabularyId
        self.box = box
        self.dueAt = dueAt
        self.introducedAt = introducedAt
        self.lastReviewedAt = lastReviewedAt
        self.reviewCount = reviewCount
        self.lapseCount = lapseCount
    }
}

/// One answer given during a review session.
public struct ReviewAnswer: Sendable {
    public var vocabularyId: Int64
    public var mode: ReviewMode
    public var result: ReviewResult
    public var autoGraded: Bool
    /// Re-asked after a miss in the same session: logged, but never moves the card.
    public var isRelearn: Bool
    public var responseMs: Int?

    public init(vocabularyId: Int64, mode: ReviewMode, result: ReviewResult, autoGraded: Bool,
                isRelearn: Bool = false, responseMs: Int? = nil) {
        self.vocabularyId = vocabularyId
        self.mode = mode
        self.result = result
        self.autoGraded = autoGraded
        self.isRelearn = isRelearn
        self.responseMs = responseMs
    }
}

public struct ReviewOutcome: Equatable, Sendable {
    public var card: ReviewCard
    public var graduated: Bool

    public init(card: ReviewCard, graduated: Bool) {
        self.card = card
        self.graduated = graduated
    }
}

/// How much review work is waiting right now.
public struct ReviewCounts: Equatable, Sendable {
    public static let secondsPerCard = 20

    public var due: Int
    public var newAvailable: Int

    public init(due: Int, newAvailable: Int) {
        self.due = due
        self.newAvailable = newAvailable
    }

    public var total: Int { due + newAvailable }

    public var estimatedMinutes: Int {
        guard total > 0 else { return 0 }
        let seconds = total * Self.secondsPerCard
        return max(1, (seconds + 59) / 60)
    }

    public var reminderBody: String {
        "\(total) card\(total == 1 ? "" : "s") to review · about \(estimatedMinutes) min"
    }
}

/// One real sentence the user met a word in, with the meaning that sentence's own
/// cached analysis gave it (a polysemous word can differ per sentence).
public struct ReviewContext: Equatable, Sendable {
    public var surfaceForm: String
    public var text: String?
    public var sourceApplication: String?
    public var contextualMeaning: String?

    public init(surfaceForm: String, text: String?, sourceApplication: String?, contextualMeaning: String?) {
        self.surfaceForm = surfaceForm
        self.text = text
        self.sourceApplication = sourceApplication
        self.contextualMeaning = contextualMeaning
    }
}

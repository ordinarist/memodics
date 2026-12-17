import Foundation

/// One step in a review session: which card to show and why it is in the queue.
public struct ReviewQueueItem: Equatable, Sendable {
    public let vocabularyId: Int64
    public let isNew: Bool
    public let isRelearn: Bool

    public init(vocabularyId: Int64, isNew: Bool, isRelearn: Bool) {
        self.vocabularyId = vocabularyId
        self.isNew = isNew
        self.isRelearn = isRelearn
    }
}

/// Where a review session stands, for the review window's progress line.
/// `completed` counts every card passed (answered or skipped); `total` counts every queued
/// card, including relearn repeats and "learn more" words, so it can grow mid-session.
/// The score counts each card's first answer only: relearn repeats are practice.
public struct ReviewProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let remembered: Int
    public let forgot: Int

    public init(completed: Int, total: Int, remembered: Int, forgot: Int) {
        self.completed = completed
        self.total = total
        self.remembered = remembered
        self.forgot = forgot
    }
}

/// In-memory queue for one review session: due cards first, then new words.
/// A card answered `.forgot` comes back once at the end as a relearn item;
/// answering a relearn item never queues another repeat.
public struct ReviewSession: Equatable, Sendable {
    private var queue: [ReviewQueueItem]
    private var index = 0
    public private(set) var answeredCount = 0
    public private(set) var queuedNewIds: Set<Int64>
    private var rememberedCount = 0
    private var forgotCount = 0

    public init(dueIds: [Int64], newIds: [Int64]) {
        queue = dueIds.map { ReviewQueueItem(vocabularyId: $0, isNew: false, isRelearn: false) }
        queue += newIds.map { ReviewQueueItem(vocabularyId: $0, isNew: true, isRelearn: false) }
        queuedNewIds = Set(newIds)
    }

    public var current: ReviewQueueItem? {
        index < queue.count ? queue[index] : nil
    }

    public var isFinished: Bool {
        index >= queue.count
    }

    public var progress: ReviewProgress {
        ReviewProgress(completed: index, total: queue.count,
                       remembered: rememberedCount, forgot: forgotCount)
    }

    /// Records the answer for the current item and moves to the next one.
    /// No-op when the session is already finished.
    public mutating func advance(after result: ReviewResult) {
        guard let item = current else { return }
        index += 1
        answeredCount += 1
        guard !item.isRelearn else { return }
        switch result {
        case .remembered:
            rememberedCount += 1
        case .forgot:
            forgotCount += 1
            queue.append(ReviewQueueItem(vocabularyId: item.vocabularyId, isNew: false, isRelearn: true))
        }
    }

    /// Moves past the current item without counting it or queuing a relearn.
    /// Used when a card fails to load. No-op when the session is already finished.
    public mutating func skip() {
        guard current != nil else { return }
        index += 1
    }

    /// Adds new words to the end of the queue. Ids already queued are ignored.
    public mutating func appendNew(_ ids: [Int64]) {
        for id in ids where !queuedNewIds.contains(id) {
            queuedNewIds.insert(id)
            queue.append(ReviewQueueItem(vocabularyId: id, isNew: true, isRelearn: false))
        }
    }
}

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

/// In-memory queue for one review session: due cards first, then new words.
/// A card answered `.forgot` comes back once at the end as a relearn item;
/// answering a relearn item never queues another repeat.
public struct ReviewSession: Equatable, Sendable {
    private var queue: [ReviewQueueItem]
    private var index = 0
    public private(set) var answeredCount = 0
    public private(set) var queuedNewIds: Set<Int64>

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

    /// Records the answer for the current item and moves to the next one.
    /// No-op when the session is already finished.
    public mutating func advance(after result: ReviewResult) {
        guard let item = current else { return }
        index += 1
        answeredCount += 1
        if result == .forgot && !item.isRelearn {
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

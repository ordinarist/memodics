import XCTest
import SQLite3
@testable import MemodicsCore

final class DatabaseTests: XCTestCase {

    func testInMemoryMigrationCreatesAllTables() throws {
        let db = try Database.inMemory()
        let tables = try db.tableNames()
        XCTAssertTrue(tables.contains("sentence_cache"), "missing sentence_cache")
        XCTAssertTrue(tables.contains("vocabulary"), "missing vocabulary")
        XCTAssertTrue(tables.contains("lookup"), "missing lookup")
        XCTAssertTrue(tables.contains("vocabulary_occurrence"), "missing vocabulary_occurrence")
    }

    func testSchemaVersionIsSetAfterMigration() throws {
        let db = try Database.inMemory()
        XCTAssertEqual(db.schemaVersion, Database.currentSchemaVersion)
        XCTAssertGreaterThanOrEqual(db.schemaVersion, 1)
    }

    func testMigrationIsIdempotentAcrossReopen() throws {
        let path = NSTemporaryDirectory() + "memodics-test-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }

        let first = try Database(path: path)
        XCTAssertEqual(first.schemaVersion, Database.currentSchemaVersion)

        // Reopening the same file must not error or reset the version.
        let second = try Database(path: path)
        XCTAssertEqual(second.schemaVersion, Database.currentSchemaVersion)
        XCTAssertTrue(try second.tableNames().contains("vocabulary"))
    }

    func testExecuteAndScalarQuery() throws {
        let db = try Database.inMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        try db.execute("INSERT INTO t(x) VALUES (41)")
        try db.execute("INSERT INTO t(x) VALUES (1)")
        let sum = try db.queryScalarInt("SELECT SUM(x) FROM t")
        XCTAssertEqual(sum, 42)
    }

    func testSchemaV2AddsCefrColumn() throws {
        let db = try Database.inMemory()
        XCTAssertEqual(db.schemaVersion, Database.currentSchemaVersion)
        try db.run("""
            INSERT INTO vocabulary (lemma, type, meaning, translation, lookup_count, status, first_seen_at, last_seen_at, cefr)
            VALUES ('x', 'word', 'm', 't', 0, 'learning', 0, 0, 'b1')
            """)
        let level = try db.query("SELECT cefr FROM vocabulary WHERE lemma = 'x'") { $0.stringOptional(0) }.first
        XCTAssertEqual(level, "b1")
    }

    func testExistingRowsGetNullCefr() throws {
        let db = try Database.inMemory()
        try db.run("""
            INSERT INTO vocabulary (lemma, type, meaning, translation, lookup_count, status, first_seen_at, last_seen_at)
            VALUES ('y', 'word', 'm', 't', 0, 'learning', 0, 0)
            """)
        let level = try db.query("SELECT cefr FROM vocabulary WHERE lemma = 'y'") { $0.stringOptional(0) }.first ?? nil
        XCTAssertNil(level)
    }

    func testSchemaV3CreatesReviewTables() throws {
        let db = try Database.inMemory()
        XCTAssertEqual(db.schemaVersion, Database.currentSchemaVersion)
        let tables = try db.tableNames()
        XCTAssertTrue(tables.contains("review_card"))
        XCTAssertTrue(tables.contains("review_log"))
    }

    // MARK: - Transactions

    private struct Boom: Error {}

    func testTransactionCommitsAndReturnsTheBodyResult() throws {
        let db = try Database.inMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        let id = try db.transaction { () throws -> Int64 in
            try db.run("INSERT INTO t(x) VALUES (?)", [.int(1)])
            return try db.run("INSERT INTO t(x) VALUES (?)", [.int(2)])
        }
        XCTAssertEqual(id, 2)
        XCTAssertEqual(try db.queryScalarInt("SELECT COUNT(*) FROM t"), 2)
    }

    func testTransactionRollsBackAllWritesOnError() throws {
        let db = try Database.inMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        try db.execute("INSERT INTO t(x) VALUES (0)")
        XCTAssertThrowsError(try db.transaction {
            try db.run("INSERT INTO t(x) VALUES (1)")
            try db.execute("UPDATE t SET x = 10 WHERE x = 0")
            XCTAssertEqual(try db.queryScalarInt("SELECT COUNT(*) FROM t"), 2)
            _ = try db.query("SELECT x FROM t") { $0.intValue(0) }
            throw Boom()
        }) { XCTAssertTrue($0 is Boom) }
        XCTAssertEqual(try db.query("SELECT x FROM t ORDER BY x") { $0.intValue(0) }, [0])
        // No transaction left open: a new one starts and commits normally.
        try db.transaction { try db.run("INSERT INTO t(x) VALUES (3)") }
        XCTAssertEqual(try db.queryScalarInt("SELECT COUNT(*) FROM t"), 2)
    }

    func testTransactionHoldsTheConnectionAgainstOtherThreads() throws {
        let db = try Database.inMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        let otherStarted = DispatchSemaphore(value: 0)
        let otherDone = DispatchSemaphore(value: 0)
        XCTAssertThrowsError(try db.transaction {
            try db.run("INSERT INTO t(x) VALUES (1)")
            DispatchQueue.global().async {
                otherStarted.signal()
                try? db.run("INSERT INTO t(x) VALUES (99)")
                otherDone.signal()
            }
            otherStarted.wait()
            // The other thread's write must wait for this unit, not land inside it.
            XCTAssertEqual(otherDone.wait(timeout: .now() + 0.2), .timedOut)
            throw Boom()
        })
        XCTAssertEqual(otherDone.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(try db.query("SELECT x FROM t") { $0.intValue(0) }, [99])
    }

    func testV2DatabaseMigratesToV3KeepingRows() throws {
        let path = NSTemporaryDirectory() + "memodics-v2-\(UUID().uuidString).sqlite"
        defer {
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.removeItem(atPath: Database.backupPath(forDatabaseAt: path, targetVersion: Database.currentSchemaVersion))
        }
        let first = try Database(path: path)
        // Simulate a v2 database: drop the v3 tables and rewind the version.
        try first.execute("DROP TABLE review_log; DROP TABLE review_card; PRAGMA user_version = 2;")
        try first.run("""
            INSERT INTO vocabulary (lemma, type, meaning, translation, lookup_count, status, first_seen_at, last_seen_at)
            VALUES ('keep', 'word', 'm', 't', 7, 'understood', 1, 2)
            """)
        let reopened = try Database(path: path)
        XCTAssertEqual(reopened.schemaVersion, Database.currentSchemaVersion)
        XCTAssertTrue(try reopened.tableNames().contains("review_card"))
        let row = try reopened.query("SELECT lookup_count, status FROM vocabulary WHERE lemma = 'keep'") {
            ($0.intValue(0), $0.string(1)) }.first
        XCTAssertEqual(row?.0, 7)
        XCTAssertEqual(row?.1, "understood")
    }

    // MARK: - v4: English-only vocabulary purge + backup

    func testBackupPathSitsNextToTheDatabase() {
        XCTAssertEqual(Database.backupPath(forDatabaseAt: "/x/Memodics/memodics.sqlite", targetVersion: 4),
                       "/x/Memodics/memodics-pre-v4-backup.sqlite")
    }

    private func insertVocabulary(_ db: Database, _ lemma: String) throws -> Int64 {
        try db.run("""
            INSERT INTO vocabulary (lemma, type, meaning, translation, lookup_count, status, first_seen_at, last_seen_at)
            VALUES (?, 'word', 'm', 't', 1, 'learning', 0, 0)
            """, [.text(lemma)])
    }

    private func readOnlyScalar(_ path: String, _ sql: String) throws -> Int {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(handle) }
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(handle, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return Int(sqlite3_column_int64(stmt, 0))
    }

    func testV3DatabaseMigratesToV4PurgingNonEnglishVocabulary() throws {
        let path = NSTemporaryDirectory() + "memodics-v3-\(UUID().uuidString).sqlite"
        let backup = Database.backupPath(forDatabaseAt: path, targetVersion: 4)
        defer {
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.removeItem(atPath: backup)
        }
        let first = try Database(path: path)
        try first.execute("PRAGMA user_version = 3;")
        let withdrawId = try insertVocabulary(first, "withdraw")
        try first.run("UPDATE vocabulary SET status = 'understood', lookup_count = 7 WHERE id = ?", [.int(withdrawId)])
        _ = try insertVocabulary(first, "value→meaning mapping")
        _ = try insertVocabulary(first, "café")
        let japaneseId = try insertVocabulary(first, "送信")
        try first.run("UPDATE vocabulary SET status = 'understood' WHERE id = ?", [.int(japaneseId)])
        _ = try insertVocabulary(first, "공부")
        // Latin lemmas the model gave to Japanese loanwords (F4).
        let errorId = try insertVocabulary(first, "error")
        let giftId = try insertVocabulary(first, "gift")
        try first.run("UPDATE vocabulary SET lookup_count = 3 WHERE id = ?", [.int(giftId)])
        let orphanId = try insertVocabulary(first, "orphan")
        let lookupId = try first.run("""
            INSERT INTO lookup (selected_text, normalized_text, source_application, context, translation, created_at)
            VALUES ('s', 's', 'app', 'c', 't', 0)
            """)
        func occurrence(_ vid: Int64, _ surface: String) throws {
            try first.run("""
                INSERT INTO vocabulary_occurrence (vocabulary_id, lookup_id, surface_form, context, created_at)
                VALUES (?, ?, ?, 'c', 0)
                """, [.int(vid), .int(lookupId), .text(surface)])
        }
        try occurrence(withdrawId, "withdrew")
        try occurrence(japaneseId, "送信")
        try occurrence(errorId, "エラー")
        try occurrence(giftId, "gift")
        try occurrence(giftId, "ギフト")
        try first.run("""
            INSERT INTO review_card (vocabulary_id, box, due_at, introduced_at) VALUES (?, 1, 0, 0)
            """, [.int(japaneseId)])
        try first.run("""
            INSERT INTO review_log (vocabulary_id, reviewed_at, mode, result, auto_graded, box_before, box_after)
            VALUES (?, 0, 'choice', 'remembered', 1, 1, 2)
            """, [.int(japaneseId)])

        let reopened = try Database(path: path)
        XCTAssertEqual(reopened.schemaVersion, 4)
        XCTAssertEqual(Set(try reopened.query("SELECT lemma FROM vocabulary") { $0.string(0) }),
                       ["withdraw", "value→meaning mapping", "café", "gift", "orphan"])
        // A surviving row keeps its count and status (F6).
        XCTAssertEqual(try reopened.queryScalarInt("SELECT lookup_count FROM vocabulary WHERE lemma = 'withdraw'"), 7)
        XCTAssertEqual(try reopened.query("SELECT status FROM vocabulary WHERE lemma = 'withdraw'") { $0.string(0) },
                       ["understood"])
        // Non-English rows are purged whatever their status (F2).
        XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM vocabulary WHERE lemma = '送信'"), 0)
        // A Latin lemma whose only occurrence is non-English is deleted (F4).
        XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM vocabulary WHERE lemma = 'error'"), 0)
        // A mixed word keeps only its English occurrence and its count (F4).
        XCTAssertEqual(try reopened.query(
            "SELECT surface_form FROM vocabulary_occurrence WHERE vocabulary_id = ?", [.int(giftId)]) { $0.string(0) },
                       ["gift"])
        XCTAssertEqual(try reopened.queryScalarInt("SELECT lookup_count FROM vocabulary WHERE lemma = 'gift'"), 3)
        // A row with no occurrences to begin with is kept.
        XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM vocabulary WHERE id = \(orphanId)"), 1)
        XCTAssertEqual(Set(try reopened.query("SELECT surface_form FROM vocabulary_occurrence") { $0.string(0) }),
                       ["withdrew", "gift"])
        XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM lookup"), 1)
        XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM review_card"), 0)
        XCTAssertEqual(try reopened.queryScalarInt("SELECT COUNT(*) FROM review_log"), 0)
    }

    func testMigratingAnExistingDatabaseWritesABackupFirst() throws {
        let path = NSTemporaryDirectory() + "memodics-backup-\(UUID().uuidString).sqlite"
        let backup = Database.backupPath(forDatabaseAt: path, targetVersion: 4)
        defer {
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.removeItem(atPath: backup)
        }
        let first = try Database(path: path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup), "a fresh database needs no backup")
        try first.execute("PRAGMA user_version = 3;")
        _ = try insertVocabulary(first, "送信")

        let reopened = try Database(path: path)
        XCTAssertEqual(reopened.schemaVersion, 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup))
        XCTAssertEqual(try readOnlyScalar(backup, "PRAGMA user_version"), 3)
        XCTAssertEqual(try readOnlyScalar(backup, "SELECT COUNT(*) FROM vocabulary WHERE lemma = '送信'"), 1)
    }

    func testExistingBackupIsNotOverwritten() throws {
        let path = NSTemporaryDirectory() + "memodics-keep-\(UUID().uuidString).sqlite"
        let backup = Database.backupPath(forDatabaseAt: path, targetVersion: 4)
        defer {
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.removeItem(atPath: backup)
        }
        let first = try Database(path: path)
        try first.execute("PRAGMA user_version = 3;")
        try Data("keep".utf8).write(to: URL(fileURLWithPath: backup))

        let reopened = try Database(path: path)
        XCTAssertEqual(reopened.schemaVersion, 4)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: backup)), Data("keep".utf8))
    }
}

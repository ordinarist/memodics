import XCTest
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
        XCTAssertEqual(db.schemaVersion, 3)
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
        XCTAssertEqual(db.schemaVersion, 3)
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
        defer { try? FileManager.default.removeItem(atPath: path) }
        let first = try Database(path: path)
        // Simulate a v2 database: drop the v3 tables and rewind the version.
        try first.execute("DROP TABLE review_log; DROP TABLE review_card; PRAGMA user_version = 2;")
        try first.run("""
            INSERT INTO vocabulary (lemma, type, meaning, translation, lookup_count, status, first_seen_at, last_seen_at)
            VALUES ('keep', 'word', 'm', 't', 7, 'understood', 1, 2)
            """)
        let reopened = try Database(path: path)
        XCTAssertEqual(reopened.schemaVersion, 3)
        XCTAssertTrue(try reopened.tableNames().contains("review_card"))
        let row = try reopened.query("SELECT lookup_count, status FROM vocabulary WHERE lemma = 'keep'") {
            ($0.intValue(0), $0.string(1)) }.first
        XCTAssertEqual(row?.0, 7)
        XCTAssertEqual(row?.1, "understood")
    }
}

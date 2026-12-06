import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// SQLite 探测历史，每次写入后按保留窗口清理旧数据。
final class HistoryStore {
    private var database: OpaquePointer?
    private let lock = NSLock()
    private var closed = false

    private static let schema = """
    CREATE TABLE IF NOT EXISTS probe_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        recorded_at REAL NOT NULL,
        name TEXT NOT NULL,
        url TEXT NOT NULL,
        ok INTEGER NOT NULL,
        latency_ms REAL,
        detail TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_probe_history_recorded_at ON probe_history(recorded_at);
    """

    private static let insertSQL = """
    INSERT INTO probe_history (recorded_at, name, url, ok, latency_ms, detail)
    VALUES (?, ?, ?, ?, ?, ?)
    """

    private static let deleteBeforeSQL = "DELETE FROM probe_history WHERE recorded_at < ?"

    init(url: URL) {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            if let handle { sqlite3_close(handle) }
            FileHandle.standardError.write(Data("[history] 无法打开 \(url.path)\n".utf8))
            database = nil
            return
        }
        database = handle
        execute("PRAGMA journal_mode=WAL")
        execute(HistoryStore.schema)
    }

    func prune(retentionHours: Double) {
        let cutoff = Date().timeIntervalSince1970 - retentionHours * 3600
        withLock {
            guard let database else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, HistoryStore.deleteBeforeSQL, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, cutoff)
            if sqlite3_step(statement) != SQLITE_DONE {
                FileHandle.standardError.write(Data("[history] 清理失败\n".utf8))
            }
        }
    }

    func append(_ results: [ProbeResult], historyHours: Double) {
        let now = Date().timeIntervalSince1970
        let cutoff = now - historyHours * 3600
        withLock {
            guard let database else { return }
            execute("BEGIN IMMEDIATE")
            var inserted = true
            var statement: OpaquePointer?
            if sqlite3_prepare_v2(database, HistoryStore.insertSQL, -1, &statement, nil) == SQLITE_OK {
                for result in results {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    sqlite3_bind_double(statement, 1, now)
                    bind(statement, 2, result.name)
                    bind(statement, 3, result.url)
                    sqlite3_bind_int(statement, 4, result.ok ? 1 : 0)
                    if let latency = result.latencyMs {
                        sqlite3_bind_double(statement, 5, latency)
                    } else {
                        sqlite3_bind_null(statement, 5)
                    }
                    bind(statement, 6, result.detail)
                    if sqlite3_step(statement) != SQLITE_DONE { inserted = false }
                }
            } else {
                inserted = false
            }
            sqlite3_finalize(statement)

            var cleanup: OpaquePointer?
            if sqlite3_prepare_v2(database, HistoryStore.deleteBeforeSQL, -1, &cleanup, nil) == SQLITE_OK {
                sqlite3_bind_double(cleanup, 1, cutoff)
                if sqlite3_step(cleanup) != SQLITE_DONE { inserted = false }
            } else {
                inserted = false
            }
            sqlite3_finalize(cleanup)
            execute(inserted ? "COMMIT" : "ROLLBACK")
            if !inserted {
                FileHandle.standardError.write(Data("[history] 写入失败\n".utf8))
            }
        }
    }

    func close() {
        withLock {
            guard !closed else { return }
            closed = true
            if let database { sqlite3_close(database) }
            database = nil
        }
    }

    private func withLock(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        body()
    }

    private func execute(_ sql: String) {
        guard let database else { return }
        if sqlite3_exec(database, sql, nil, nil, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(database))
            FileHandle.standardError.write(Data("[history] SQL 失败: \(message)\n".utf8))
        }
    }

    private func bind(_ statement: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
    }
}

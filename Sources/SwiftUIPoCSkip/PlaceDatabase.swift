import Foundation
import SkipSQL

/// `PlaceDatabase` 오류.
enum PlaceDatabaseError: Error, CustomStringConvertible {
    /// DB 스키마가 앱이 아는 마이그레이션보다 새 버전이다(앱 다운그레이드).
    case newerSchema(found: Int64, known: Int)

    // MARK: - Properties
    var description: String {
        switch self {
        case .newerSchema(let found, let known):
            return "DB 스키마 v\(found)가 앱이 아는 v\(known)보다 새 버전"
        }
    }
}

/// D1: SkipSQL(`SQLContext`) 래퍼. 장소 테이블의 마이그레이션과 CRUD를 맡는다.
///
/// - SkipSQL 타입(`SQLContext`, `SQLValue`, `SQLCodable` …)은 이 파일 밖으로 내보내지 않는다. 바깥은 `Place`만 쓴다.
/// - SkipSQL은 잠금·스레드 관리를 하지 않는다 → 한 번에 한 실행 흐름에서만 쓴다. 앱에서는 `PlaceRepository`(actor)가 소유한다(D2).
/// - D2: `onUpdate` 훅(sqlite3_update_hook)으로 바뀐 행 수를 모은다. 훅은 쓰기 문장을 실행하는 스레드에서 동기로 불리고,
///   그 안에서 DB를 다시 부르면 안 된다(SQLite 규칙) → 개수만 세고, 소유자가 `takePendingChangeCount()`로 가져간다.
/// - iOS는 시스템 SQLite3, Android는 SkipFFI(JNA)로 기기 시스템 `libsqlite`를 호출한다(`SQLiteConfiguration.platform`).
final class PlaceDatabase {
    // MARK: - Properties
    let path: String
    private let context: SQLContext
    /// 마지막으로 가져간 뒤 훅이 알린 행 변경 수(INSERT/UPDATE/DELETE 행 단위).
    private var pendingChangeCount = 0
    /// 마지막 훅 호출이 메인 스레드였는지(검증 로그용).
    private(set) var isLastHookOnMainThread = false

    /// SQLite 라이브러리 버전 (Android는 기기마다 다르다).
    var sqliteVersion: String {
        self.context.version
    }

    /// `PRAGMA user_version` = 적용된 마이그레이션 수.
    var schemaVersion: Int64 {
        self.context.userVersion
    }

    /// 스키마 마이그레이션. `migrations[n]`이 v(n) → v(n+1)을 만든다. 한 번 배포한 항목은 고치지 않고 뒤에 추가만 한다.
    ///
    /// 현재 모델(`PlaceRecord.table`)에서 DDL을 만들지 않고 SQL을 고정해 둔다. 모델이 바뀌어도 과거 단계가 달라지지 않게 하기 위해서다.
    /// 클로저 배열은 Sendable이 아니라 `static let`에 둘 수 없다(Swift 6) → 계산 프로퍼티.
    static var migrations: [(SQLContext) throws -> Void] {
        [
            { ctx in
                try ctx.exec(sql: "CREATE TABLE places (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, latitude REAL NOT NULL, longitude REAL NOT NULL, created_at REAL NOT NULL)")
            },
            { ctx in
                try ctx.exec(sql: "ALTER TABLE places ADD COLUMN memo TEXT")
                try ctx.exec(sql: "CREATE INDEX idx_places_name ON places (name)")
            }
        ]
    }

    // MARK: - Init
    /// 파일 DB를 열고(없으면 생성) 마이그레이션을 적용한다.
    /// - Parameter migrationCount: 적용할 마이그레이션 수. nil이면 전부. 검증에서 구버전 앱 상태(v1)를 만들 때만 지정한다.
    init(path: String, migrationCount: Int? = nil) throws {
        self.path = path
        self.context = try SQLContext(path: path, flags: [.create, .readWrite], configuration: .platform)
        let known = migrationCount ?? Self.migrations.count
        // SkipSQL `migrate`는 `userVersion..<migrations.count` 범위를 돈다 → DB가 더 새 버전이면 Swift에서는 범위 생성 트랩이다. 먼저 막는다.
        let found = self.context.userVersion
        if found > Int64(known) {
            self.closeQuietly()
            throw PlaceDatabaseError.newerSchema(found: found, known: known)
        }
        var steps: [(SQLContext) throws -> Void] = []
        for index in 0..<known {
            steps.append(Self.migrations[index])
        }
        do {
            try self.context.migrate(migrations: steps)
        } catch {
            // 실패한 단계는 SkipSQL이 롤백한다. 핸들은 여기서 닫아 같은 파일을 다시 열 때 중복되지 않게 한다.
            self.closeQuietly()
            throw error
        }
        // 마이그레이션 뒤에 등록한다(스키마 변경 중 행 변경은 알리지 않는다).
        // iOS: SQLContext → 훅 → self 순환을 끊으려고 weak. Kotlin은 weak가 아니지만(D2) GC가 순환을 처리한다.
        self.context.onUpdate { [weak self] _, _, _, _ in
            guard let self else {
                return
            }
            self.pendingChangeCount += 1
            self.isLastHookOnMainThread = Thread.isMainThread
        }
    }

    // MARK: - Method
    func close() throws {
        try self.context.close()
    }

    /// 장소를 추가하고 DB가 부여한 id를 채워 돌려준다.
    func insert(_ place: Place) throws -> Place {
        let inserted = try self.context.insert(PlaceRecord(place: place))
        return inserted.place
    }

    func fetch(id: Int64) throws -> Place? {
        try self.context.fetch(PlaceRecord.self, primaryKeys: [SQLValue(id)])?.place
    }

    /// 전체 또는 이름에 `keyword`가 들어간 장소를 이름순으로 돌려준다.
    func fetchAll(nameContains keyword: String? = nil) throws -> [Place] {
        var predicate: SQLPredicate? = nil
        if let keyword {
            predicate = PlaceRecord.name.like(SQLValue("%" + keyword + "%"))
        }
        let records = try self.context.fetchAll(PlaceRecord.self, where: predicate, orderBy: PlaceRecord.name)
        return records.map { $0.place }
    }

    /// id가 있는 장소를 갱신하고 바뀐 행 수를 돌려준다.
    func update(_ place: Place) throws -> Int {
        try self.context.update(PlaceRecord(place: place))
        return Int(self.context.changes)
    }

    /// 바뀐(삭제된) 행 수를 돌려준다.
    func delete(id: Int64) throws -> Int {
        try self.context.delete(PlaceRecord.self, where: PlaceRecord.id.equals(SQLValue(id)))
        return Int(self.context.changes)
    }

    /// 지금까지 모인 행 변경 수를 돌려주고 0으로 되돌린다.
    func takePendingChangeCount() -> Int {
        let count = self.pendingChangeCount
        self.pendingChangeCount = 0
        return count
    }

    /// 전체 삭제. 바뀐 행 수를 돌려준다.
    ///
    /// 조건 없는 `DELETE`는 SQLite의 truncate 최적화 때문에 update 훅이 불리지 않는다 → `WHERE 1`로 행 단위 삭제를 강제한다.
    func deleteAll() throws -> Int {
        try self.context.exec(sql: "DELETE FROM places WHERE 1")
        return Int(self.context.changes)
    }

    func count() throws -> Int64 {
        try self.context.count(PlaceRecord.self)
    }

    /// `block`을 한 트랜잭션으로 실행한다. `block`이 throw하면 롤백하고 오류를 다시 던진다.
    func performInTransaction(_ block: (PlaceDatabase) throws -> Void) throws {
        try self.context.transaction {
            try block(self)
        }
    }

    /// 현재 `places` 테이블의 컬럼 이름.
    func columnNames() throws -> [String] {
        try self.context.columns(for: PlaceRecord.table.name).map { $0.name }
    }

    /// 모델을 거치지 않는 원시 INSERT. 구버전(v1) 스키마에 행을 넣거나 제약 위반을 일부러 만들 때 쓴다.
    func insertRaw(name: String?, latitude: Double, longitude: Double) throws {
        try self.context.exec(sql: "INSERT INTO places (name, latitude, longitude, created_at) VALUES (?, ?, ?, ?)", parameters: [SQLValue(name), SQLValue(latitude), SQLValue(longitude), SQLValue(Date().timeIntervalSince1970)])
    }

    /// SkipSQL/SkipSQLPlus 선택 근거: 이 SQLite가 지원하는 기능을 실제 SQL로 확인한다.
    func probeFeatures() -> [String] {
        var results: [String] = []
        results.append("upsert=\(self.context.supports(feature: .upsert))")
        results.append("returning=\(self.context.supports(feature: .selectReturning))")
        results.append("dropColumn=\(self.context.supports(feature: .dropColumn))")
        results.append("json=\(self.probe(sql: "SELECT json('{\"a\":1}')"))")
        results.append("fts5=\(self.probeVirtualTable(module: "fts5(body)"))")
        results.append("fts4=\(self.probeVirtualTable(module: "fts4(body)"))")
        results.append("rtree=\(self.probeVirtualTable(module: "rtree(id, minX, maxX)"))")
        return results
    }
}

// MARK: - Method
private extension PlaceDatabase {
    /// 임시 가상 테이블을 만들었다가 바로 지운다(다시 호출해도 "already exists"로 오판하지 않게).
    func probeVirtualTable(module: String) -> Bool {
        guard self.probe(sql: "CREATE VIRTUAL TABLE temp.feature_probe USING " + module) else {
            return false
        }
        do {
            try self.context.exec(sql: "DROP TABLE temp.feature_probe")
        } catch {
            logger.error("DB: 기능 확인용 테이블 삭제 실패 \(error)")
        }
        return true
    }

    func closeQuietly() {
        do {
            try self.context.close()
        } catch {
            logger.error("DB: close 실패 \(error)")
        }
    }

    func probe(sql: String) -> Bool {
        do {
            _ = try self.context.selectAll(sql: sql)
            return true
        } catch {
            logger.info("DB: 기능 확인 실패(지원 안 함) \(sql) — \(error)")
            return false
        }
    }
}

/// `places` 테이블 한 행. SkipSQL `SQLCodable` 매핑이며 `PlaceDatabase` 밖에서는 쓰지 않는다.
///
/// - 컬럼 `static let`을 먼저, 이를 참조하는 `table`을 마지막에 둔다(Kotlin companion은 선언 순서대로 초기화, CLAUDE.md [M6]).
/// - `private`로 두지 않는다: SkipSQL이 Android에서 `T::class.companionObjectInstance`(리플렉션)로 `table`을 읽는다(미검증 위험 회피).
struct PlaceRecord: SQLCodable {
    // MARK: - Properties
    var id: Int64?
    var name: String
    var latitude: Double
    var longitude: Double
    var createdAt: Date
    var memo: String?

    // 컬럼 정의 (table보다 먼저 선언)
    static let id = SQLColumn(name: "id", type: .long, primaryKey: true, autoincrement: true)
    static let name = SQLColumn(name: "name", type: .text, nullable: false)
    static let latitude = SQLColumn(name: "latitude", type: .real, nullable: false)
    static let longitude = SQLColumn(name: "longitude", type: .real, nullable: false)
    static let createdAt = SQLColumn(name: "created_at", type: .real, nullable: false)
    static let memo = SQLColumn(name: "memo", type: .text)
    static let table = SQLTable(name: "places", columns: [id, name, latitude, longitude, createdAt, memo])

    var place: Place {
        Place(id: self.id, name: self.name, coordinate: MapCoordinate(latitude: self.latitude, longitude: self.longitude), memo: self.memo, createdAt: self.createdAt)
    }

    // MARK: - Init
    init(place: Place) {
        self.id = place.id
        self.name = place.name
        self.latitude = place.coordinate.latitude
        self.longitude = place.coordinate.longitude
        self.createdAt = place.createdAt
        self.memo = place.memo
    }

    init(row: SQLRow, context: SQLContext) throws {
        self.id = try Self.id.longValueRequired(in: row)
        self.name = try Self.name.textValueRequired(in: row)
        self.latitude = try Self.latitude.realValueRequired(in: row)
        self.longitude = try Self.longitude.realValueRequired(in: row)
        self.createdAt = try Self.createdAt.dateValueRequired(in: row)
        self.memo = Self.memo.textValue(in: row)
    }

    // MARK: - Method
    func encode(row: inout SQLRow) throws {
        row[Self.id] = SQLValue(self.id)
        row[Self.name] = SQLValue(self.name)
        row[Self.latitude] = SQLValue(self.latitude)
        row[Self.longitude] = SQLValue(self.longitude)
        row[Self.createdAt] = SQLValue(self.createdAt.timeIntervalSince1970)
        row[Self.memo] = SQLValue(self.memo)
    }
}

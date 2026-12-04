import Foundation

/// D2: 장소 DB의 유일한 소유자. SkipSQL은 잠금을 하지 않으므로 모든 DB 접근을 이 actor로 직렬화한다.
///
/// - iOS는 Swift actor, Android는 Skip이 Kotlin `Actor`(+ `Dispatchers.Default.limitedParallelism(1)`)로 바꾼다 → 양쪽 모두 메인 스레드 밖에서 한 번에 하나씩 실행된다.
///   메서드 본문에 `await`가 없으므로 재진입도 없다.
/// - DB는 첫 호출 때 연다(앱 시작 시 메인 스레드에서 파일을 열지 않는다).
/// - 쓰기 메서드는 끝에서(실패·롤백 포함, `write`) update 훅이 모은 변경 수를 확인해 구독자에게 한 번 알린다.
///   상태 객체를 거치지 않은 쓰기도 같은 경로로 알린다. 단, 훅은 **이 연결의 쓰기만** 본다(다른 연결·프로세스의 쓰기는 모른다).
/// - 구독자는 여럿일 수 있고(D3: 지도 + 목록), 해제는 `removeObserver`로 명시한다. Skip은 `[weak self]`를 강한 참조로 바꾸므로(D2) weak에 기대지 않는다.
actor PlaceRepository {
    // MARK: - Properties
    /// 앱 전체에서 하나만 쓴다. 같은 파일을 여러 actor가 열면 직렬화가 깨진다.
    static let shared = PlaceRepository()
    let fileName: String
    private var database: PlaceDatabase?
    private var observers: [Int: @Sendable (PlaceChange) -> Void] = [:]
    private var nextObserverId = 0
    /// 알린 변경마다 1씩 오른다. 상태는 더 큰 버전의 스냅샷만 반영한다(재조회 순서 역전 방지).
    private var dataVersion = 0

    // MARK: - Init
    init(fileName: String = "places.sqlite") {
        self.fileName = fileName
    }

    // MARK: - Method
    /// 변경 구독. 돌려받은 id로 `removeObserver`를 불러 해제한다.
    func addObserver(_ handler: @escaping @Sendable (PlaceChange) -> Void) -> Int {
        self.nextObserverId += 1
        self.observers[self.nextObserverId] = handler
        logger.info("Store: 구독 추가 id=\(self.nextObserverId) (현재 \(self.observers.count)개)")
        return self.nextObserverId
    }

    func removeObserver(id: Int) {
        self.observers[id] = nil
        logger.info("Store: 구독 해제 id=\(id) (현재 \(self.observers.count)개)")
    }

    func fetchAll() throws -> PlaceSnapshot {
        let places = try self.openedDatabase().fetchAll()
        logger.info("Store: fetchAll \(places.count)개 v\(self.dataVersion) (메인 스레드=\(Thread.isMainThread))")
        return PlaceSnapshot(version: self.dataVersion, places: places)
    }

    func count() throws -> Int64 {
        try self.openedDatabase().count()
    }

    func fetch(id: Int64) throws -> Place? {
        try self.openedDatabase().fetch(id: id)
    }

    /// 이름에 `keyword`가 들어간 장소(LIKE, 인덱스를 못 쓰는 전체 스캔). 와일드카드(`%`, `_`)는 이스케이프하지 않는다(D4 측정용).
    func search(keyword: String) throws -> [Place] {
        try self.openedDatabase().fetchAll(nameContains: keyword)
    }

    /// 새 장소를 추가하고 id가 채워진 값을 돌려준다.
    func add(name: String, coordinate: MapCoordinate, source: String) throws -> Place {
        let database = try self.openedDatabase()
        return try self.write(source: source) {
            try database.insert(Place(id: nil, name: name, coordinate: coordinate, memo: nil, createdAt: Date()))
        }
    }

    func rename(id: Int64, to name: String, source: String) throws {
        let database = try self.openedDatabase()
        try self.write(source: source) {
            guard var place = try database.fetch(id: id) else {
                logger.error("Store: rename 대상 없음 id=\(id)")
                return
            }
            place.name = name
            _ = try database.update(place)
        }
    }

    /// id가 있는 장소의 이름·좌표·메모를 저장한다(D3).
    func update(_ place: Place, source: String) throws {
        let database = try self.openedDatabase()
        try self.write(source: source) {
            let changed = try database.update(place)
            if changed == 0 {
                logger.error("Store: update 대상 없음 id=\(place.id.map { String($0) } ?? "nil")")
            }
        }
    }

    func delete(id: Int64, source: String) throws {
        let database = try self.openedDatabase()
        try self.write(source: source) {
            _ = try database.delete(id: id)
        }
    }

    func deleteAll(source: String) throws {
        let database = try self.openedDatabase()
        try self.write(source: source) {
            let deleted = try database.deleteAll()
            logger.info("Store: deleteAll \(deleted)행")
        }
    }

    /// 여러 행을 한 트랜잭션으로 넣는다. 훅은 행마다 불리지만 알림은 한 번이다.
    func addBatch(names: [String], source: String) throws {
        let database = try self.openedDatabase()
        try self.write(source: source) {
            try database.performInTransaction { tx in
                for (index, name) in names.enumerated() {
                    let coordinate = MapCoordinate(latitude: 37.55 + Double(index) * 0.001, longitude: 126.97 + Double(index) * 0.001)
                    _ = try tx.insert(Place(id: nil, name: name, coordinate: coordinate, memo: nil, createdAt: Date()))
                }
            }
        }
    }
}

// MARK: - Method
private extension PlaceRepository {
    /// 쓰기를 실행하고 성공·실패 모두 훅이 모은 변경을 비우며 알린다.
    /// 롤백돼도 훅은 이미 불린 행만큼 호출되므로 실패 때도 비운다(알림이 한 번 더 가도 재조회는 멱등이다).
    /// `defer`를 쓰지 않는 이유: Skip은 `defer`를 일반 Kotlin 람다로 바꿔, 그 안에서 actor 메서드(`suspend`)를 부를 수 없다(D2).
    @discardableResult
    func write<T>(source: String, _ body: () throws -> T) throws -> T {
        do {
            let result = try body()
            self.notifyChanges(source: source)
            return result
        } catch {
            self.notifyChanges(source: source)
            throw error
        }
    }

    func openedDatabase() throws -> PlaceDatabase {
        if let database = self.database {
            return database
        }
        let directory = URL.applicationSupportDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(self.fileName).path
        let database = try PlaceDatabase(path: path)
        logger.info("Store: DB 열기 \(self.fileName) v\(database.schemaVersion) (메인 스레드=\(Thread.isMainThread))")
        self.database = database
        return database
    }

    func notifyChanges(source: String) {
        guard let database = self.database else {
            return
        }
        let count = database.takePendingChangeCount()
        guard count > 0 else {
            logger.info("Store: \(source) 변경 없음(훅 0회)")
            return
        }
        self.dataVersion += 1
        let change = PlaceChange(version: self.dataVersion, rowCount: count, source: source)
        logger.info("Store: 훅 \(count)회 → 구독 \(self.observers.count)개에 알림 v\(self.dataVersion) (\(source), 쓰기 메인 스레드=\(Thread.isMainThread), 훅 메인 스레드=\(database.isLastHookOnMainThread))")
        for handler in self.observers.values {
            handler(change)
        }
    }
}

/// 저장소가 알리는 변경 묶음.
struct PlaceChange: Sendable {
    /// 이 변경 뒤의 데이터 버전.
    let version: Int
    /// update 훅이 알린 행 변경 수.
    let rowCount: Int
    /// 쓰기를 일으킨 경로(로그용).
    let source: String
}

/// 특정 데이터 버전의 전체 목록.
struct PlaceSnapshot: Sendable {
    let version: Int
    let places: [Place]
}

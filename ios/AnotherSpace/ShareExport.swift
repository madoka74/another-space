import Foundation

/// 다른 앱(어나더 팸 등)과 공간 데이터를 나눔: 앱 그룹 폴더 another-space/ 에 최종 공간 데이터를 씀 (형식: AnotherSpaceShared.swift).
/// - 공간 저장(방·문 구성·테마)·가구 맞추기 저장·탐험 뒤 가구 저장·공간 지우기 때, 앱을 켤 때 모든 공간을 한 번
/// - 모두 낮은 우선순위로 메인 스레드 밖에서 (화면을 멈추지 않게), 같은 공간을 짧은 사이 여러 번 부르면 마지막 한 번만
enum ShareExport {
    private static let q = DispatchQueue(label: "share.export", qos: .utility)
    nonisolated(unsafe) private static var pending: [String: Int] = [:]      // q 안에서만 만짐
    nonisolated(unsafe) private static var current: String?

    /// 그 공간을 (1초 뒤) 다시 씀
    static func schedule(_ id: String) {
        q.async {
            let n = (pending[id] ?? 0) + 1
            pending[id] = n
            q.asyncAfter(deadline: .now() + 1) {
                guard pending[id] == n else { return }
                pending[id] = nil
                write(id)
                writeIndex()
            }
        }
    }

    /// 앱을 켤 때: 모든 공간을 다시 쓰고, 없어진 공간 폴더는 지움
    static func all() {
        q.async {
            guard let root = ASShare.root else { return }
            let ids = SpaceStore.list().map(\.id)
            for id in ids { write(id) }
            let have = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            for name in have where name != "index.json" && !ids.contains(name) {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
            }
            writeIndex()
        }
    }

    static func remove(_ id: String) {
        q.async {
            if let f = ASShare.folder(id) { try? FileManager.default.removeItem(at: f) }
            if current == id { current = nil }
            writeIndex()
        }
    }

    /// 탐험을 시작한 공간 (다른 앱이 공간을 고를 때 기본값)
    static func markCurrent(_ id: String) {
        q.async {
            current = id
            writeIndex()
        }
    }

    // MARK: 쓰기 (q 안)

    private static func write(_ id: String) {
        guard let dir = ASShare.folder(id), let d = SpaceStore.load(id) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let r = d.rec
        let sp = ASShare.Space(
            v: ASShare.version, id: r.id, name: r.name, at: r.at, cell: r.cell, angle: r.angle, ox: r.ox, oz: r.oz,
            w: r.w, h: r.h, floorY: r.floorY,
            rooms: r.rooms.map { ASShare.Room(id: $0.id, name: $0.name, ceil: $0.ceil, place: $0.place, weather: $0.weather,
                                             time: $0.time, look: $0.look ?? "color") },
            shapes: d.shapes.map { ASShare.Shape(id: $0.id, room: $0.room, u0: $0.u0, v0: $0.v0, u1: $0.u1, v1: $0.v1) },
            glassDoors: r.glassDoors ?? [], unified: r.isUnified)
        put(sp, dir.appendingPathComponent("space.json"))
        // 탐험용 배치 (5cm 칸·벽·문) — 어나더 스페이스가 벽·문을 세우는 바로 그 결과
        let L = Layout(d)
        let lf = ASShare.LayoutFile(
            v: ASShare.version, res: Layout.res, u0: L.u0, v0: L.v0, W: L.W, H: L.H, walk: Data(L.walk), owner: Data(L.owner),
            walls: L.walls.map { ASShare.Wall(a: [$0.a.x, $0.a.y], b: [$0.b.x, $0.b.y], n: [$0.n.x, $0.n.y], room: $0.room, window: $0.window, inner: $0.inner) },
            doors: L.doors.map { ASShare.Door(roomA: $0.roomA, roomB: $0.roomB, alongU: $0.alongU, nA: [$0.nA.x, $0.nA.y], pA: $0.pA, pB: $0.pB,
                                              s0: $0.s0, s1: $0.s1, glass: $0.glass) })
        put(lf, dir.appendingPathComponent("layout.json"))
        try? Data(d.kind).write(to: dir.appendingPathComponent("kind.bin"), options: .atomic)
        try? Data(d.win).write(to: dir.appendingPathComponent("win.bin"), options: .atomic)
        // 가구: 탐험에서 확인해 저장한 기둥 + 손으로 고친 것. 둘 다 없으면 (탐험 전) 파일 없음
        let saved = VoxStore.load(id) ?? [:]
        let edits = FurnStore.load(id)
        let fu = dir.appendingPathComponent("furniture.json")
        if saved.isEmpty && edits.adds.isEmpty && edits.erases.isEmpty {
            try? fm.removeItem(at: fu)
        } else {
            var flat: [Int32] = []
            for (u, v, h) in VoxelWorld.finalCols(saved: saved, edits: edits) { flat += [Int32(u), Int32(v), Int32(h)] }
            let f = ASShare.Furniture(v: ASShare.version, at: Date().timeIntervalSince1970, cell: Vox.size, cols: flat,
                                      boxes: edits.adds.map { ASShare.Box(cx: $0.cx, cz: $0.cz, w: $0.w, d: $0.d, h: $0.h, y: $0.base) })
            put(f, fu)
        }
    }

    private static func writeIndex() {
        guard let root = ASShare.root else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let list = SpaceStore.list()
        if let c = current, !list.contains(where: { $0.id == c }) { current = nil }
        var entries: [ASShare.Entry] = []
        for r in list {
            var hasF = false
            if let f = ASShare.folder(r.id) { hasF = FileManager.default.fileExists(atPath: f.appendingPathComponent("furniture.json").path) }
            entries.append(ASShare.Entry(id: r.id, name: r.name, at: r.at, rooms: r.rooms.count, furniture: hasF))
        }
        let idx = ASShare.Index(v: ASShare.version, at: Date().timeIntervalSince1970, current: current ?? list.first?.id, spaces: entries)
        put(idx, root.appendingPathComponent("index.json"))
    }

    private static func put<T: Encodable>(_ v: T, _ u: URL) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: u, options: .atomic)
    }
}

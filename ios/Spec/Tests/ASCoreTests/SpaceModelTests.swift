import Foundation
import simd
import XCTest
@testable import ASCore

/// 공간 편집(방 사각형 만들기·합치기·나누기·문으로·지우기·자동 정리)을 무작위로 많이 해 보고, 매번 공간이 망가지지 않았는지 봄
final class SpaceModelTests: XCTestCase {

    /// 편집 뒤 늘 지켜야 하는 것
    static func invariants(_ d: SpaceData, _ ctx: String) -> [String] {
        var out: [String] = []
        let ids = d.shapes.map(\.id)
        if Set(ids).count != ids.count { out.append("사각형 번호가 겹침 \(ids) \(ctx)") }
        let rids = d.rec.rooms.map(\.id)
        if Set(rids).count != rids.count { out.append("방 번호가 겹침 \(rids) \(ctx)") }
        let roomSet = Set(rids)
        for s in d.shapes {
            if !s.u0.isFinite || !s.u1.isFinite || !s.v0.isFinite || !s.v1.isFinite { out.append("사각형 \(s.id) 좌표가 숫자가 아님 \(s) \(ctx)") }
            if s.room < 0 || s.room > 255 { out.append("사각형 \(s.id) 방 번호 \(s.room) 가 0…255 밖 (탐험 배치가 UInt8 로 다룸) \(ctx)") }
            if !s.isDoor && !roomSet.contains(s.room) { out.append("사각형 \(s.id) 의 방 \(s.room) 기록이 없음 \(ctx)") }
        }
        let used = Set(d.shapes.map(\.room))
        for r in d.rec.rooms where !used.contains(r.id) { out.append("사각형이 없는 방 \(r.id) 이 남음 \(ctx)") }
        for r in d.rec.rooms {
            if !(r.ceil.isFinite && r.ceil > 1 && r.ceil < 5) { out.append("방 \(r.id) 천장 높이 \(r.ceil) \(ctx)") }
            if !Worlds.places.contains(where: { $0.id == r.place }) { out.append("방 \(r.id) 장소 \(r.place) 가 목록에 없음 \(ctx)") }
            if !Worlds.weathers.contains(where: { $0.id == r.weather }) { out.append("방 \(r.id) 날씨 \(r.weather) 가 목록에 없음 \(ctx)") }
            if !Worlds.times.contains(where: { $0.id == r.time }) { out.append("방 \(r.id) 시간 \(r.time) 이 목록에 없음 \(ctx)") }
        }
        return out
    }

    /// 사각형이 뒤집히거나 납작해지지 않았는지 (자동 정리 뒤)
    static func shapesSane(_ d: SpaceData, _ ctx: String) -> [String] {
        d.shapes.compactMap { s in
            s.width > 0.001 && s.depth > 0.001 ? nil : "사각형 \(s.id)(\(s.isDoor ? "문" : "방 \(s.room)")) 폭 \(s.width) 깊이 \(s.depth) — 뒤집히거나 납작해짐 \(ctx)"
        }
    }

    func testRandomEditsKeepSpaceValid() {
        var failures: [String] = []
        for round in 0..<Gen.rounds {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            var d = Gen.house(&g)
            failures += Self.invariants(d, "집 만든 직후 " + seedNote(seed))
            for step in 0..<40 {
                let ctx = "\(step)번째 편집 " + seedNote(seed)
                let ids = d.shapes.map(\.id)
                let pick: [Int] = ids.isEmpty ? [] : (0..<Gen.i(&g, 1, min(4, ids.count))).compactMap { _ in ids.randomElement(using: &g) }
                switch Gen.i(&g, 0, 9) {
                case 0:
                    let a = SIMD2<Float>(Gen.f(&g, -2, 10), Gen.f(&g, -2, 10))
                    d.addShape(a, a + SIMD2<Float>(Gen.f(&g, -3, 3), Gen.f(&g, -3, 3)), door: Gen.i(&g, 0, 3) == 0)
                    d.tidy(full: false)
                case 1: d.combine(pick)
                case 2: d.separate(pick)
                case 3: d.setDoor(pick, Bool.random(using: &g))
                case 4: if Gen.i(&g, 0, 3) == 0 { d.deleteShapes(Set(pick)) }
                case 5: d.tidy(full: Bool.random(using: &g))
                case 6:
                    // 모서리 끌기 (MapEditView 처럼 맞은편 모서리 기준, 20cm 보다 작아지지 않게)
                    if let id = pick.first, let s = d.shapes.first(where: { $0.id == id }) {
                        let i = Gen.i(&g, 0, 3)
                        let opp = s.corner((i + 2) % 4)
                        let q = s.corner(i) + SIMD2<Float>(Gen.f(&g, -1.5, 1.5), Gen.f(&g, -1.5, 1.5))
                        var t = ShapeRec.span(id: s.id, room: s.room, opp, q)
                        if t.width < 0.2 { if q.x < opp.x { t.u0 = opp.x - 0.2 } else { t.u1 = opp.x + 0.2 } }
                        if t.depth < 0.2 { if q.y < opp.y { t.v0 = opp.y - 0.2 } else { t.v1 = opp.y + 0.2 } }
                        d.updateShape(t)
                        d.tidy(full: false)
                    }
                case 7:
                    // 통째로 옮기기
                    if let id = pick.first, var t = d.shapes.first(where: { $0.id == id }) {
                        let dd = SIMD2<Float>(Gen.f(&g, -1, 1), Gen.f(&g, -1, 1))
                        t.u0 += dd.x; t.u1 += dd.x; t.v0 += dd.y; t.v1 += dd.y
                        d.updateShape(t)
                        d.tidy(full: false)
                    }
                case 8: d.shuffleAll()
                default:
                    if let r = d.rec.rooms.randomElement(using: &g) {
                        d.setTheme(r.id, place: Worlds.places.randomElement(using: &g)!.id, weather: "rain", time: "night", look: "mono")
                    }
                }
                failures += Self.invariants(d, ctx)
                if failures.count > 20 { break }
            }
            if failures.count > 20 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(20).joined(separator: "\n"))
    }

    /// 자동 정리(tidy)가 사각형을 뒤집거나 납작하게 만들지 않는지 — 만들면 그 방은 탐험 배치에서 사라짐
    func testTidyNeverInvertsShapes() {
        var failures: [String] = []
        for round in 0..<Gen.rounds {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            var d = Gen.house(&g)
            failures += Self.shapesSane(d, "만든 직후 " + seedNote(seed))
            d.tidy(full: false)
            failures += Self.shapesSane(d, "tidy(full: false) " + seedNote(seed))
            let before = d
            d.tidy(full: true)
            let bad = Self.shapesSane(d, "tidy(full: true) " + seedNote(seed))
            if !bad.isEmpty && failures.isEmpty { failures.append("  정리 전: \(LayoutTests.dump(before))\n  정리 뒤: \(LayoutTests.dump(d))") }
            failures += bad
            if failures.count > 20 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(20).joined(separator: "\n"))
    }

    /// 방 구성 화면은 '정리하면 2.5cm 넘게 바뀔 사각형'을 문제로 표시함 (MapEditView.issues).
    /// 정리를 한 번 한 뒤에도 또 바뀌면, 사용자가 정리 단추를 눌러도 표시가 없어지지 않음
    func testTidySettlesAfterOnePass() {
        var failures: [String] = []
        for round in 0..<Gen.rounds {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            let d0 = Gen.house(&g)
            var d = d0
            d.tidy(full: false)
            var t = d
            t.tidy(full: false)
            for a in d.shapes {
                guard let b = t.shapes.first(where: { $0.id == a.id }) else { continue }
                let m = max(abs(a.u0 - b.u0), abs(a.u1 - b.u1), abs(a.v0 - b.v0), abs(a.v1 - b.v1))
                if m > 0.025 {
                    failures.append("정리 두 번째에 사각형 \(a.id)(\(a.isDoor ? "문" : "방 \(a.room)")) 가 \(Int(m * 100))cm 더 바뀜 \(seedNote(seed))"
                                    + (failures.isEmpty ? "\n  처음: \(LayoutTests.dump(d0))\n  한 번: \(LayoutTests.dump(d))\n  두 번: \(LayoutTests.dump(t))" : ""))
                }
            }
            if failures.count > 20 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(20).joined(separator: "\n"))
    }

    /// 0.5.88 에서 고친 것 (검사가 찾은 집 그대로) — 다시 생기면 실패
    /// ① 이음새 정리(전체)의 '한 줄 맞추기'가 4.0~4.25m 에 촘촘한 변들을 사슬처럼 한 묶음으로 모아 문 17 이 납작해졌음
    func testRegressionTidyChainFlattenedDoor() {
        var d = Gen.fromList([
            (1, 1, 1.45, 0.95, 6.7, 4.25), (2, 1, 1.55, 4.25, 2.35, 6.0), (3, 2, 6.7, 2.25, 9.2, 4.7), (4, 3, 0.7, 4.15, 1.55, 5.65),
            (5, 4, 1.1, 6.0, 5.25, 10.15), (6, 4, 1.1, 10.15, 2.05, 11.1), (7, 5, 9.2, 2.7, 11.6, 4.1), (8, 6, 11.6, 2.05, 16.5, 4.05),
            (9, 7, 5.25, 5.45, 10.15, 7.6), (10, 7, 5.25, 7.6, 7.2, 8.6), (11, 0, 5.15, 8.2, 5.35, 8.6), (12, 0, 1.1, 5.65, 1.55, 6.0),
            (13, 0, 1.3, 4.05, 2.3, 4.5), (14, 0, 1.0, 10.8, 1.7, 11.4), (15, 0, 14.2, 3.9, 15.3, 4.15), (16, 0, 9.1, 2.8, 9.3, 3.75),
            (17, 0, 10.25, 4.0, 11.35, 4.2), (18, 0, 1.6, 5.9, 2.35, 6.1), (19, 0, 6.6, 3.35, 6.8, 4.25),
        ])
        d.tidy(full: true)
        XCTAssert(Self.shapesSane(d, "").isEmpty, Self.shapesSane(d, "").joined(separator: "\n"))
    }

    /// ② 세 사각형이 한 줄에서 만나면 정리가 3번 되풀이로 끝나지 않아, 정리를 다시 하면 또 5cm 움직였음
    func testRegressionTidySettlesAtJunction() {
        var d = Gen.fromList([
            (1, 1, 1.1, 1.3, 3.5716882, 4.3953786), (2, 1, 1.1, 4.3953786, 2.2141018, 5.4078164), (3, 2, 3.3896594, 1.9798926, 8.194925, 4.6429296),
            (4, 3, 3.0, 4.6, 8.118397, 9.358115), (5, 3, 3.0, 9.358115, 4.1289797, 11.267146), (6, 0, 3.2795768, 2.0162206, 3.8637996, 3.1264186),
        ])
        d.tidy(full: false)
        var t = d
        t.tidy(full: false)
        XCTAssertEqual(d.shapes, t.shapes, "정리 두 번째에 또 바뀜:\n한 번 \(LayoutTests.dump(d))\n두 번 \(LayoutTests.dump(t))")
    }

    /// 예전 버전이 저장한 space.json 을 지금 앱이 읽을 수 있는지 (빠진 칸이 있어도)
    func testOldSaveFormatsDecode() throws {
        let v01 = #"{"id":"a","name":"집","at":1,"cell":0.1,"angle":0.2,"ox":1,"oz":2,"w":10,"h":12,"floorY":-1.4,"anchors":[{"a":"x","p":[1,2,3]}],"rooms":[{"id":1,"name":"공간 1","place":"forest","weather":"clear","time":"dawn","ceil":2.4}]}"#
        let r1 = try JSONDecoder().decode(SpaceRec.self, from: Data(v01.utf8))
        XCTAssertNil(r1.shapes)
        XCTAssertFalse(r1.isUnified)
        XCTAssertEqual(r1.rooms[0].lookMode, .color)
        let v05 = #"{"id":"a","name":"집","at":1,"cell":0.1,"angle":0,"ox":0,"oz":0,"w":10,"h":12,"floorY":0,"anchors":[],"rooms":[{"id":1,"name":"a","place":"cafe","weather":"rain","time":"night","ceil":2.5,"look":"line"}],"shapes":[{"id":1,"room":1,"u0":0,"v0":0,"u1":1,"v1":1}],"unified":true,"glassDoors":[3]}"#
        let r5 = try JSONDecoder().decode(SpaceRec.self, from: Data(v05.utf8))
        XCTAssertEqual(r5.rooms[0].lookMode, .line)
        XCTAssertEqual(r5.glassDoors, [3])
        // 다시 쓰고 읽어도 같음
        let back = try JSONDecoder().decode(SpaceRec.self, from: JSONEncoder().encode(r5))
        XCTAssertEqual(back, r5)
        // 모르는 표시 방식은 컬러로
        var r = r5
        r.rooms[0].look = "sepia"
        XCTAssertEqual(r.rooms[0].lookMode, .color)
    }

    /// 스캔 격자에서 방 사각형 제안: 격자 밖으로 나가지 않고, 쓰인 방마다 기록이 있음
    func testProposeShapesFromScan() {
        var failures: [String] = []
        for round in 0..<min(Gen.rounds, 150) {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            var d = Gen.house(&g)
            Gen.rasterize(&d)
            d.proposeShapes(keepRooms: true)            // 앱은 늘 true 로 부름 (false 는 쓰는 곳이 없음 — WORKLOG 남은 일)
            let ctx = seedNote(seed)
            let maxU = Float(d.w) * d.rec.cell + 1e-3, maxV = Float(d.h) * d.rec.cell + 1e-3
            for s in d.shapes {
                if s.u0 < -1e-3 || s.v0 < -1e-3 || s.u1 > maxU || s.v1 > maxV { failures.append("제안한 사각형 \(s.id) 이 스캔 격자 밖 \(s) \(ctx)") }
                if s.width <= 0 || s.depth <= 0 { failures.append("제안한 사각형 \(s.id) 크기가 0 이하 \(s) \(ctx)") }
            }
            failures += Self.invariants(d, "proposeShapes " + ctx)
            if failures.count > 20 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(20).joined(separator: "\n"))
    }

    /// 가장 큰 직사각형 찾기가 맞는지 (작은 격자에서 모두 세어 본 답과 비교)
    func testLargestRectMatchesBruteForce() {
        for round in 0..<400 {
            var g = SeededRNG(seed: Gen.baseSeed &+ UInt64(round))
            let W = Gen.i(&g, 1, 9), H = Gen.i(&g, 1, 9)
            let p = Gen.f(&g, 0.3, 0.95)
            let m = (0..<(W * H)).map { _ in Gen.f(&g, 0, 1) < p }
            var best = 0
            for v0 in 0..<H { for u0 in 0..<W { for v1 in (v0 + 1)...H { for u1 in (u0 + 1)...W {
                var all = true
                for v in v0..<v1 { for u in u0..<u1 where !m[v * W + u] { all = false } }
                if all { best = max(best, (u1 - u0) * (v1 - v0)) }
            } } } }
            let r = Grid.largestRect(m, W, H)
            XCTAssertEqual(r?.area ?? 0, best, "격자 \(W)×\(H) seed \(round)")
            if let r {
                for v in r.v0..<r.v1 { for u in r.u0..<r.u1 { XCTAssertTrue(m[v * W + u], "답 안에 빈 칸") } }
            }
        }
    }
}

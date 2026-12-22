import Foundation
import simd
import XCTest
@testable import ASCore

/// (0.5.89) 손으로 정한 변(화살표·폭/깊이 입력·끌기)은 자동 정리가 되돌리지 않음 — 형선님 12/22 '정리를 누르면 수동으로 고쳤던 게 원복'
final class PinTests: XCTestCase {

    /// 정리에서 '어긋난 곳'으로 표시되는 사각형 (MapEditView.issues 와 같은 기준: 정리하면 2.5cm 넘게 바뀜)
    static func issues(_ d: SpaceData) -> Set<Int> {
        var t = d
        t.tidy(full: false)
        var out = Set<Int>()
        for a in d.shapes {
            guard let b = t.shapes.first(where: { $0.id == a.id }) else { continue }
            if abs(a.u0 - b.u0) > 0.025 || abs(a.u1 - b.u1) > 0.025 || abs(a.v0 - b.v0) > 0.025 || abs(a.v1 - b.v1) > 0.025 { out.insert(a.id) }
        }
        return out
    }

    /// 폭을 손으로 줄임 → 정리해도 그 폭은 그대로 (손대지 않은 옆방이 맞춰 옴), 정리 뒤 '어긋난 곳' 없음.
    /// 두 방 다 손으로 정했으면 사이 틈도 그대로이고 '어긋난 곳'으로 나오지 않음
    func testTypedWidthSurvivesTidy() {
        var d = Gen.empty()
        let a = d.addShape(SIMD2<Float>(0, 0), SIMD2<Float>(4, 3))!
        d.addShape(SIMD2<Float>(4, 0), SIMD2<Float>(7, 3))
        d.tidy(full: true)
        // EditModel.resize 와 같게: 폭 3.88m
        var t = d.shapes.first { $0.id == a }!
        t.u1 = t.u0 + 3.88; t.addPin(ShapeRec.pinU1)
        d.updateShape(t)
        XCTAssertFalse(Self.issues(d).contains(a), "손으로 정한 방이 '어긋난 곳'으로 나옴")
        for full in [false, true] {
            var e = d
            e.tidy(full: full)
            XCTAssertEqual(e.shapes.first { $0.id == a }!.u1, t.u1, accuracy: 1e-5, "정리(full: \(full))가 손으로 정한 폭을 되돌림")
            XCTAssertTrue(Self.issues(e).isEmpty, "정리 뒤에도 어긋난 곳 \(Self.issues(e))")
        }
        // 옆방도 손으로 정함 → 12cm 틈 그대로, 어긋난 곳 없음
        var b = d.shapes.first { $0.id != a }!
        b.addPin(ShapeRec.pinU0)
        d.updateShape(b)
        XCTAssertTrue(Self.issues(d).isEmpty, "둘 다 손으로 정했는데 어긋난 곳 \(Self.issues(d))")
        var e = d
        e.tidy(full: true)
        XCTAssertEqual(e.shapes, d.shapes)
    }

    /// 한쪽만 손으로 정했으면 이웃이 그 변에 맞춰 옴 (틈이 닫힘)
    func testNeighborFollowsPinnedEdge() {
        var d = Gen.empty()
        let a = d.addShape(SIMD2<Float>(0, 0), SIMD2<Float>(4, 3))!
        let b = d.addShape(SIMD2<Float>(4.2, 0), SIMD2<Float>(7, 3))!
        var t = d.shapes.first { $0.id == a }!
        t = t.draggingCorner(1, to: SIMD2<Float>(4.07, 0))        // 오른쪽 위 모서리를 4.07m 로 끎
        d.updateShape(t)
        d.tidy(full: false)
        let sa = d.shapes.first { $0.id == a }!, sb = d.shapes.first { $0.id == b }!
        XCTAssertEqual(sa.u1, 4.07, accuracy: 1e-5, "끈 변이 옮겨짐")
        XCTAssertEqual(sb.u0, 4.07, accuracy: 1e-5, "이웃이 끈 변에 맞춰 오지 않음")
    }

    /// 검사가 찾은 집(seed 20): 손대지 않은 변(방1 오른쪽)이 손으로 정한 변(방2 ㄱ자 아래쪽 왼변)과 방2 위쪽 왼변 사이에 낌 →
    /// 예전 고침에선 두 쪽 가운데를 오가다 5cm 어긋난 채 멈춰, 정리를 또 누르면 방2 가 또 5cm 움직였음. 세 변이 손으로 정한 줄로 모여야 함
    func testRegressionChainToPinnedEdge() {
        var d = Gen.fromList([(1, 1, 0.4, 1.95, 3.249547, 5.93985), (2, 2, 3.440825, 0.58212113, 8.282892, 4.199827),
                              (3, 2, 3.440825, 4.199827, 5.894035, 5.0310397), (4, 0, 1.1087066, 5.7803617, 2.1961403, 6.1115613)])
        var l = d.shapes
        l[2].pin = 9; l[3].pin = 2
        d.rec.shapes = l
        d.tidy(full: false)
        XCTAssertTrue(Self.issues(d).isEmpty, "정리 뒤에도 어긋난 곳 \(Self.issues(d)): \(LayoutTests.dump(d))")
        XCTAssertEqual(d.shapes[0].u1, 3.440825, accuracy: 1e-5)
        XCTAssertEqual(d.shapes[1].u0, 3.440825, accuracy: 1e-5)
    }

    /// 화살표로 옮긴 문은 문 자리 맞추기가 옮기지 않음
    func testNudgedDoorStays() {
        var d = Gen.empty()
        d.addShape(SIMD2<Float>(0, 0), SIMD2<Float>(4, 3))
        d.addShape(SIMD2<Float>(4, 0), SIMD2<Float>(7, 3))
        let door = d.addShape(SIMD2<Float>(3.8, 1), SIMD2<Float>(4.3, 1.9), door: true)!
        var t = d.shapes.first { $0.id == door }!
        t.u0 += 0.05; t.u1 += 0.05; t.v0 += 0.05; t.v1 += 0.05; t.addPin(ShapeRec.pinAll)    // EditModel.nudge 와 같게
        d.updateShape(t)
        d.tidy(full: true)
        XCTAssertEqual(d.shapes.first { $0.id == door }!, t, "손으로 옮긴 문이 정리로 바뀜")
    }

    /// 모서리 끌기: 20cm 보다 작아지지 않고, 끈 두 변이 손으로 정한 변이 되며, 뒤집혀도 맞은편의 손으로 정한 표시를 따라감
    func testDraggingCorner() {
        var g = SeededRNG(seed: Gen.baseSeed)
        for _ in 0..<500 {
            var s = ShapeRec(id: 1, room: 1, u0: 1, v0: 1, u1: 3, v1: 2.5)
            if Bool.random(using: &g) { s.pin = Gen.i(&g, 0, 15) }
            let i = Gen.i(&g, 0, 3)
            let q = SIMD2<Float>(Gen.f(&g, -2, 6), Gen.f(&g, -2, 6))
            let t = s.draggingCorner(i, to: q)
            XCTAssertGreaterThanOrEqual(t.width, 0.2 - 1e-5); XCTAssertGreaterThanOrEqual(t.depth, 0.2 - 1e-5)
            let opp = s.corner((i + 2) % 4)
            // 맞은편 모서리는 그대로 남음
            XCTAssertTrue((0..<4).contains { simd_distance(t.corner($0), opp) < 1e-5 })
            // 맞은편이 아닌 변 = 끈 변 = 손으로 정함
            XCTAssertTrue(t.pinned(t.u0 == opp.x ? ShapeRec.pinU1 : ShapeRec.pinU0))
            XCTAssertTrue(t.pinned(t.v0 == opp.y ? ShapeRec.pinV1 : ShapeRec.pinV0))
            // 맞은편 변의 표시는 그 변을 따라감
            let oppUWas = (i == 0 || i == 3) ? s.pinned(ShapeRec.pinU1) : s.pinned(ShapeRec.pinU0)
            XCTAssertEqual(t.pinned(t.u0 == opp.x ? ShapeRec.pinU0 : ShapeRec.pinU1), oppUWas)
        }
    }

    /// 무작위 집 + 무작위로 손으로 정한 변: 정리(두 가지 모두)가 그 변을 하나도 옮기지 않고, 한 번 정리하면 끝남
    func testRandomPinsNeverMove() {
        var failures: [String] = []
        for round in 0..<Gen.rounds {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            var d = Gen.house(&g)
            if Bool.random(using: &g) { d.tidy(full: false) }
            var list = d.shapes
            for k in list.indices where Gen.i(&g, 0, 2) == 0 {
                list[k].pin = Gen.i(&g, 1, 15)
                // 손으로 옮긴 것처럼 조금 어긋나게
                if list[k].pinned(ShapeRec.pinU1) { list[k].u1 += Gen.f(&g, -0.12, 0.12) }
                if list[k].pinned(ShapeRec.pinV0) { list[k].v0 += Gen.f(&g, -0.12, 0.12) }
                if list[k].width < 0.2 || list[k].depth < 0.2 { list[k] = d.shapes[k] }
            }
            d.rec.shapes = list
            for full in [false, true] {
                var e = d
                e.tidy(full: full)
                for a in d.shapes {
                    guard let b = e.shapes.first(where: { $0.id == a.id }) else { continue }
                    for (bit, x, y, name) in [(ShapeRec.pinU0, a.u0, b.u0, "u0"), (ShapeRec.pinU1, a.u1, b.u1, "u1"),
                                              (ShapeRec.pinV0, a.v0, b.v0, "v0"), (ShapeRec.pinV1, a.v1, b.v1, "v1")] where a.pinned(bit) && x != y {
                        failures.append("정리(full: \(full))가 손으로 정한 사각형 \(a.id) 의 \(name) 를 \(x) → \(y) 로 옮김 \(seedNote(seed))")
                    }
                }
                failures += SpaceModelTests.shapesSane(e, "손으로 정한 변 + 정리(full: \(full)) " + seedNote(seed))
                failures += LayoutTests.check(e, "손으로 정한 변 + 정리 " + seedNote(seed))
                // 한 번 정리한 뒤엔 '어긋난 곳'이 남지 않음
                let left = Self.issues(e)
                if !full && !left.isEmpty {
                    var e2 = e
                    e2.tidy(full: false)
                    failures.append("정리 뒤에도 어긋난 곳 \(left) \(seedNote(seed))\n  정리 전: \(LayoutTests.dump(d))\n  한 번: \(LayoutTests.dump(e))\n  두 번: \(LayoutTests.dump(e2))")
                }
            }
            if failures.count > 20 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(20).joined(separator: "\n"))
    }

    /// 손으로 정한 표시가 저장 파일에 남고, 예전 파일(표시 없음)도 읽힘
    func testPinSavedAndOldFilesRead() throws {
        var s = ShapeRec(id: 3, room: 2, u0: 0, v0: 0, u1: 1, v1: 1)
        s.addPin(ShapeRec.pinU1 | ShapeRec.pinV0)
        let back = try JSONDecoder().decode(ShapeRec.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        let old = try JSONDecoder().decode(ShapeRec.self, from: Data(#"{"id":1,"room":1,"u0":0,"v0":0,"u1":1,"v1":1}"#.utf8))
        XCTAssertNil(old.pin)
        XCTAssertFalse(old.pinned(ShapeRec.pinAll))
    }
}

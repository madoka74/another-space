import Foundation
import simd
import XCTest
@testable import ASCore

/// 탐험용 배치(Layout: 5cm 칸, 벽, 문)를 무작위 집에서 만들어 보고, 벽·문이 말이 되는지 봄
final class LayoutTests: XCTestCase {

    /// 실패했을 때 그 집을 그대로 다시 볼 수 있게 사각형 목록을 글로
    static func dump(_ d: SpaceData) -> String {
        d.shapes.map { "[\($0.id) 방\($0.room) \($0.u0),\($0.v0)~\($0.u1),\($0.v1)\(($0.pin ?? 0) != 0 ? " 손\($0.pin!)" : "")]" }.joined(separator: " ")
    }

    static func cell(_ L: Layout, _ p: SIMD2<Float>) -> Int? {
        let u = Int(((p.x - L.u0) / Layout.res).rounded(.down)), v = Int(((p.y - L.v0) / Layout.res).rounded(.down))
        guard u >= 0, v >= 0, u < L.W, v < L.H else { return nil }
        return v * L.W + u
    }

    static func check(_ d: SpaceData, _ ctx: String) -> [String] {
        var out: [String] = []
        let L = Layout(d)
        let n = L.W * L.H
        if L.walk.count != n || L.owner.count != n || L.dist.count != n || L.door.count != n { out.append("배치 칸 수가 맞지 않음 \(ctx)"); return out }
        let rooms = Set(d.rec.rooms.map(\.id))
        // 걸을 수 있는 칸의 방은 실제 방 (문·통로 칸도 그 문이 잇는 방 중 하나)
        for i in 0..<n where L.walk[i] != 0 {
            if !rooms.contains(Int(L.owner[i])) { out.append("걸을 수 있는 칸 \(i) 의 방 \(L.owner[i]) 이 없는 방 \(ctx)"); break }
        }
        for i in 0..<n where L.walk[i] == 0 && L.dist[i] != 0 { out.append("걸을 수 없는 칸의 벽까지 거리가 0이 아님 \(ctx)"); break }
        // 벽: 길이가 있고, n 은 길이 1·벽과 수직, n 쪽 바로 옆은 걸을 수 있는 그 방
        for w in L.walls {
            let ab = w.b - w.a
            let len = simd_length(ab)
            if !(len > 0.001) { out.append("길이 0인 벽 \(w.a) \(ctx)"); continue }
            if abs(simd_length(w.n) - 1) > 1e-3 { out.append("벽 방향 길이가 1이 아님 \(w.n) \(ctx)") }
            if abs(simd_dot(ab / len, w.n)) > 1e-3 { out.append("벽 방향이 벽과 수직이 아님 \(ctx)") }
            if !rooms.contains(w.room) { out.append("벽의 방 \(w.room) 이 없는 방 \(ctx)") }
            let mid = (w.a + w.b) / 2
            if let i = cell(L, mid + w.n * 0.03), L.walk[i] == 0 {
                out.append("벽 안쪽(방 \(w.room))이 걸을 수 없는 칸 — 벽이 바깥을 향함 \(mid) \(ctx)")
            }
        }
        // 문
        for dg in L.doors {
            if !(dg.s1 > dg.s0) { out.append("문 폭이 0 이하 \(dg.s0)…\(dg.s1) \(ctx)") }
            if !rooms.contains(dg.roomA) || !rooms.contains(dg.roomB) { out.append("문이 잇는 방 \(dg.roomA)·\(dg.roomB) 중 없는 방 \(ctx)") }
            if abs(simd_length(dg.nA) - 1) > 1e-3 { out.append("문 방향 길이가 1이 아님 \(ctx)") }
        }
        // 다른 방 사각형에 다 가려지지 않은 방은 걸을 수 있는 칸이 하나라도 있어야 함 (없으면 그 방은 탐험에서 사라짐)
        for s in d.shapes where !s.isDoor && s.width >= 0.2 && s.depth >= 0.2 {
            let c = s.center
            guard d.shapeAt(c)?.id == s.id else { continue }
            // 배치는 5cm 칸이라, 다른 방 사각형 가장자리에서 한 칸 안이면 어느 방이 될지 칸 반올림에 달림 → 검사 밖
            let m: Float = Layout.res * 1.2
            if d.shapes.contains(where: { $0.id != s.id && !$0.isDoor && c.x > $0.u0 - m && c.x < $0.u1 + m && c.y > $0.v0 - m && c.y < $0.v1 + m }) { continue }
            if let i = cell(L, c), !(L.walk[i] == 1 && Int(L.owner[i]) == s.room) {
                out.append("방 \(s.room) 사각형 \(s.id) 가운데가 그 방의 걸을 수 있는 칸이 아님 (칸 walk \(L.walk[i]) owner \(L.owner[i]), 배치 \(L.W)×\(L.H) 원점 \(L.u0),\(L.v0)) \(ctx)\n  사각형들: \(dump(d))")
            } else if cell(L, c) == nil {
                out.append("방 \(s.room) 사각형 \(s.id) 가운데가 배치 밖 (배치 \(L.W)×\(L.H) 원점 \(L.u0),\(L.v0)) \(ctx)\n  사각형들: \(dump(d))")
            }
        }
        return out
    }

    func testLayoutOnRandomHouses() {
        var failures: [String] = []
        for round in 0..<Gen.rounds {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            var d = Gen.house(&g)
            failures += Self.check(d, "만든 그대로 " + seedNote(seed))
            d.tidy(full: Bool.random(using: &g))
            failures += Self.check(d, "정리 뒤 " + seedNote(seed))
            if failures.count > 20 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(20).joined(separator: "\n"))
    }

    /// 두 방을 딱 붙이고 경계에 문을 그리면: 두 방 사이 벽이 서고, 문 자리만 뚫리고, 문이 두 방을 이음
    func testTwoRoomsWithDoor() {
        var d = Gen.empty()
        let a = d.addShape(SIMD2<Float>(0, 0), SIMD2<Float>(4, 3))!
        let b = d.addShape(SIMD2<Float>(4, 0), SIMD2<Float>(7, 3))!
        XCTAssertNotNil(d.addShape(SIMD2<Float>(3.85, 1), SIMD2<Float>(4.15, 1.9), door: true), "문 사각형을 못 만듦")
        d.tidy(full: true)
        let ra = d.shapes.first { $0.id == a }!.room, rb = d.shapes.first { $0.id == b }!.room
        let L = Layout(d)
        XCTAssertEqual(L.doors.count, 1)
        if let dg = L.doors.first {
            XCTAssertEqual(Set([dg.roomA, dg.roomB]), Set([ra, rb]))
            XCTAssertTrue(dg.alongU)
            XCTAssertEqual(dg.s0, 1, accuracy: 0.051)
            XCTAssertEqual(dg.s1, 1.9, accuracy: 0.051)
        }
        let inner = L.walls.filter { $0.inner }
        XCTAssertFalse(inner.isEmpty, "두 방 사이 벽이 없음")
        // 문 자리에는 사이 벽이 없음
        for w in inner where abs(w.a.x - 4) < 0.06 && abs(w.b.x - 4) < 0.06 {
            let lo = min(w.a.y, w.b.y), hi = max(w.a.y, w.b.y)
            XCTAssertFalse(lo < 1.85 && hi > 1.05, "문 자리(1~1.9m)에 벽이 섬: \(lo)…\(hi)")
        }
        XCTAssert(Self.check(d, "두 방").isEmpty, Self.check(d, "두 방").joined(separator: "\n"))
    }
}

import Foundation
import simd
import XCTest
@testable import ASCore

/// 검사용 무작위 집 만들기. 같은 seed면 같은 집 (실패를 다시 볼 수 있게 seed를 실패 메시지에 남김)
/// 기본 seed 묶음은 늘 같고, AS_FUZZ_SEED 환경 변수를 주면 그 seed부터 다른 집들을 만듦 (매일 도는 검사가 새 경우를 찾게)
enum Gen {
    static var baseSeed: UInt64 {
        if let s = ProcessInfo.processInfo.environment["AS_FUZZ_SEED"], let v = UInt64(s) { return v }
        return 1
    }
    static var rounds: Int {
        if let s = ProcessInfo.processInfo.environment["AS_FUZZ_ROUNDS"], let v = Int(s) { return v }
        return 300
    }

    static func f(_ g: inout SeededRNG, _ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &g) }
    static func i(_ g: inout SeededRNG, _ a: Int, _ b: Int) -> Int { Int.random(in: a...b, using: &g) }
    static func r5(_ x: Float) -> Float { (x / 0.05).rounded() * 0.05 }

    /// 빈 공간 (스캔 격자 w×h, 10cm)
    static func empty(w: Int = 120, h: Int = 100, angle: Float = 0, cell: Float = 0.1) -> SpaceData {
        let rec = SpaceRec(id: "t", name: "t", at: 0, cell: cell, angle: angle, ox: 0, oz: 0, w: w, h: h, floorY: 0,
                           anchors: [], rooms: [], shapes: [], unified: false)
        return SpaceData(rec: rec, kind: [UInt8](repeating: 0, count: w * h), room: [UInt8](repeating: 0, count: w * h),
                         win: [UInt8](repeating: 0, count: w * h))
    }

    /// 실제 집처럼: 방 사각형을 붙이거나 조금 띄워 늘어놓고, 방 사이에 문·통로 사각형을 둠 (5cm 격자가 아닌 값도 섞음)
    static func house(_ g: inout SeededRNG, rooms n: Int? = nil) -> SpaceData {
        var d = empty(w: i(&g, 40, 160), h: i(&g, 40, 160), angle: f(&g, -0.8, 0.8))
        let count = n ?? i(&g, 1, 7)
        var placed: [ShapeRec] = []
        for k in 0..<count {
            let w = f(&g, 0.9, 5.5), h = f(&g, 0.9, 5.0)
            var a: SIMD2<Float>
            if let base = placed.randomElement(using: &g), k > 0 {
                // 옆에 붙이거나(틈 0~30cm, 겹침 0~20cm 섞음) 아래에
                let gap = f(&g, -0.2, 0.3)
                if Bool.random(using: &g) {
                    a = SIMD2<Float>(base.u1 + gap, base.v0 + f(&g, -1.5, 1.5))
                } else {
                    a = SIMD2<Float>(base.u0 + f(&g, -1.5, 1.5), base.v1 + gap)
                }
            } else {
                a = SIMD2<Float>(f(&g, 0, 2), f(&g, 0, 2))
            }
            if Bool.random(using: &g) { a = SIMD2<Float>(r5(a.x), r5(a.y)) }
            let b = a + SIMD2<Float>(w, h)
            // 실제 집처럼: 다른 방과 20cm 넘게 겹치는 자리는 쓰지 않음 (그리다 조금 겹치는 정도만)
            let cand = ShapeRec.span(id: -1, room: 1, a, b)
            if placed.contains(where: { min(cand.u1, $0.u1) - max(cand.u0, $0.u0) > 0.2 && min(cand.v1, $0.v1) - max(cand.v0, $0.v0) > 0.2 }) { continue }
            if let id = d.addShape(a, b), let s = d.shapes.first(where: { $0.id == id }) { placed.append(s) }
            // ㄱ자 방: 같은 방에 사각형 하나 더
            if Bool.random(using: &g) && Bool.random(using: &g), let last = placed.last {
                let extra = SIMD2<Float>(last.u0, last.v1)
                let ext = ShapeRec.span(id: -1, room: 1, extra, extra + SIMD2<Float>(f(&g, 0.8, 2.5), f(&g, 0.8, 2.0)))
                if !placed.contains(where: { min(ext.u1, $0.u1) - max(ext.u0, $0.u0) > 0.2 && min(ext.v1, $0.v1) - max(ext.v0, $0.v0) > 0.2 }),
                   let id2 = d.addShape(SIMD2<Float>(ext.u0, ext.v0), SIMD2<Float>(ext.u1, ext.v1)) {
                    d.combine([last.id, id2])
                    if let s2 = d.shapes.first(where: { $0.id == id2 }) { placed.append(s2) }
                }
            }
        }
        // 문: 무작위 두 방 사이 경계 근처
        let rooms = d.shapes.filter { !$0.isDoor }
        for _ in 0..<i(&g, 0, max(0, rooms.count)) {
            guard let a = rooms.randomElement(using: &g) else { break }
            let horiz = Bool.random(using: &g)
            let c = horiz ? SIMD2<Float>(a.u1, f(&g, a.v0, a.v1)) : SIMD2<Float>(f(&g, a.u0, a.u1), a.v1)
            let half = SIMD2<Float>(horiz ? f(&g, 0.1, 0.4) : f(&g, 0.35, 0.6), horiz ? f(&g, 0.35, 0.6) : f(&g, 0.1, 0.4))
            d.addShape(c - half, c + half, door: true)
        }
        // 창 칸 몇 군데
        for _ in 0..<i(&g, 0, 30) { d.win[i(&g, 0, d.win.count - 1)] = 1 }
        return d
    }

    /// 검사에서 실패했던 집을 그대로 (사각형 [번호, 방, u0, v0, u1, v1]). 방 기록은 사각형의 방 번호로 만듦
    static func fromList(_ list: [(Int, Int, Float, Float, Float, Float)]) -> SpaceData {
        var d = empty(w: 200, h: 200)
        d.rec.shapes = list.map { ShapeRec(id: $0.0, room: $0.1, u0: $0.2, v0: $0.3, u1: $0.4, v1: $0.5) }
        for r in Set(list.map(\.1)).subtracting([0]).sorted() {
            d.rec.rooms.append(RoomRec(id: r, name: "공간 \(r)", place: "home", weather: "clear", time: "night", ceil: 2.4))
        }
        return d
    }

    /// 사각형들을 스캔 격자에 그린 것처럼 kind(바닥·벽)·room 격자를 채움 (proposeShapes·Align 검사용)
    static func rasterize(_ d: inout SpaceData) {
        let W = d.w, H = d.h, c = d.rec.cell
        d.kind = [UInt8](repeating: 0, count: W * H)
        d.room = [UInt8](repeating: 0, count: W * H)
        for s in d.shapes where !s.isDoor {
            let u0 = max(0, Int((s.u0 / c).rounded())), u1 = min(W, Int((s.u1 / c).rounded()))
            let v0 = max(0, Int((s.v0 / c).rounded())), v1 = min(H, Int((s.v1 / c).rounded()))
            guard u1 > u0, v1 > v0 else { continue }
            for v in v0..<v1 { for u in u0..<u1 {
                let edge = u == u0 || u == u1 - 1 || v == v0 || v == v1 - 1
                d.kind[v * W + u] = edge ? RoomSegment.WALL : RoomSegment.FLOOR
                d.room[v * W + u] = edge ? 0 : UInt8(min(255, max(0, s.room)))
            } }
        }
    }
}

/// 실패 메시지에 seed 를 붙여 다시 볼 수 있게
func seedNote(_ seed: UInt64) -> String { "(seed \(seed) — AS_FUZZ_SEED=\(seed) AS_FUZZ_ROUNDS=1 로 다시 볼 수 있음)" }

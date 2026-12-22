import Foundation
import simd
import XCTest
@testable import ASCore

/// 스캔 → 방 나누기 → 방 사각형 제안 → 탐험 배치까지 기기 없이 (가상 집의 그물을 만들어 넣음)
final class RoomSegmentTests: XCTestCase {

    /// 가상 그물 만들기 도우미: 세계 좌표 = 회전(yaw) + 이동
    struct Builder {
        var v: [SIMD3<Float>] = [], f: [UInt32] = [], c: [UInt8] = []
        let yaw: Float, t: SIMD3<Float>
        func w(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
            let c = cos(yaw), s = sin(yaw)
            return SIMD3<Float>(c * x - s * z, y, s * x + c * z) + t
        }
        mutating func quad(_ p: [SIMD3<Float>], _ k: UInt8) {
            let b = UInt32(v.count)
            v += p.map { w($0.x, $0.y, $0.z) }
            f += [b, b + 1, b + 2, b, b + 2, b + 3]
            c += [k, k]
        }
        /// 바닥·천장: 0.5m 조각
        mutating func floor(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, y: Float, ceil: Float) {
            var x = x0
            while x < x1 - 1e-3 {
                var z = z0
                let xe = min(x1, x + 0.5)
                while z < z1 - 1e-3 {
                    let ze = min(z1, z + 0.5)
                    quad([[x, y, z], [x, y, ze], [xe, y, ze], [xe, y, z]], MeshClass.floor)
                    quad([[x, y + ceil, z], [xe, y + ceil, z], [xe, y + ceil, ze], [x, y + ceil, ze]], MeshClass.ceiling)
                    z = ze
                }
                x = xe
            }
        }
        /// 벽 한 면 (x0,z0)→(x1,z1), 바닥에서 2.4m, 0.5m 조각. gaps: 뚫린 구간(벽을 따라 잰 거리 m)
        mutating func wall(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, y: Float, gaps: [(Float, Float)] = []) {
            let a = SIMD2<Float>(x0, z0), b = SIMD2<Float>(x1, z1)
            let len = simd_distance(a, b)
            var s: Float = 0
            while s < len - 1e-3 {
                let e = min(len, s + 0.5)
                let mid = (s + e) / 2
                if !gaps.contains(where: { mid > $0.0 && mid < $0.1 }) {
                    let p = a + (b - a) * (s / len), q = a + (b - a) * (e / len)
                    quad([[p.x, y, p.y], [q.x, y, q.y], [q.x, y + 2.4, q.y], [p.x, y + 2.4, p.y]], MeshClass.wall)
                }
                s = e
            }
        }
        var mesh: MeshCopy { MeshCopy(id: UUID(), m: matrix_identity_float4x4, v: v, f: f, c: c) }
    }

    /// 거실(5×4m)과 방(3.5×4m), 사이 벽(12cm)에 90cm 문
    func testTwoRoomApartment() throws {
        for round in 0..<6 {
            var g = SeededRNG(seed: Gen.baseSeed &+ UInt64(round))
            let y: Float = Gen.f(&g, -1.6, -1.2)
            var b = Builder(yaw: Gen.f(&g, -1.2, 1.2), t: SIMD3<Float>(Gen.f(&g, -3, 3), 0, Gen.f(&g, -3, 3)))
            b.floor(0, 0, 5, 4, y: y, ceil: 2.4)
            b.floor(5.12, 0, 8.62, 4, y: y, ceil: 2.4)
            b.floor(5, 1.5, 5.12, 2.4, y: y, ceil: 2.4)                  // 문턱
            // 바깥벽
            b.wall(0, 0, 8.62, 0, y: y); b.wall(0, 4, 8.62, 4, y: y)
            b.wall(0, 0, 0, 4, y: y); b.wall(8.62, 0, 8.62, 4, y: y)
            // 사이 벽 두 면, 문 1.5~2.4m
            b.wall(5, 0, 5, 4, y: y, gaps: [(1.5, 2.4)])
            b.wall(5.12, 0, 5.12, 4, y: y, gaps: [(1.5, 2.4)])
            var path: [SIMD3<Float>] = []
            for k in 0..<40 { let x = 0.5 + Float(k) * 0.2; path.append(b.w(x, y + 1.6, 1.95)) }
            for k in 0..<15 { path.append(b.w(2.5, y + 1.6, 0.6 + Float(k) * 0.2)) }
            for k in 0..<15 { path.append(b.w(7, y + 1.6, 0.6 + Float(k) * 0.2)) }
            let inp = RoomSegment.Input(meshes: [b.mesh], path: path, headY: y + 1.6)
            let res = try XCTUnwrap(RoomSegment.build(inp, id: "s", name: "s"), "가상 집으로 공간을 못 만듦 (seed \(round))")
            var d = res.0
            XCTAssertEqual(d.rec.floorY, y, accuracy: 0.03)
            let realRooms = d.rec.rooms.filter { d.area(of: $0.id) > 2 }
            XCTAssertEqual(realRooms.count, 2, "방 두 개여야 함 — 나온 방 \(d.rec.rooms.map { ($0.id, d.area(of: $0.id)) }) (seed \(round))")
            for r in d.rec.rooms { XCTAssertEqual(r.ceil, 2.4, accuracy: 0.1, "천장 높이") }
            XCTAssertFalse(res.1.isEmpty, "월드 앵커 자리 없음")
            d.tidy(full: true)
            let L = Layout(d)
            let two = L.doors.filter { !$0.single }
            XCTAssertEqual(two.count, 1, "두 방을 잇는 문 하나여야 함 — \(L.doors.map { ($0.roomA, $0.roomB, $0.s0, $0.s1) }) (seed \(round))")
            if let dg = two.first { XCTAssertEqual(dg.width, 0.9, accuracy: 0.25, "문 폭") }
            XCTAssert(LayoutTests.check(d, "가상 집").isEmpty, LayoutTests.check(d, "가상 집").joined(separator: "\n"))
            XCTAssert(SpaceModelTests.invariants(d, "가상 집").isEmpty, SpaceModelTests.invariants(d, "가상 집").joined(separator: "\n"))
        }
    }

    /// 무작위 격자로 방 나누기: 멈추지 않고, 방 번호는 1…250, 걸어 다닌 곳에서 닿지 않는 바닥은 남지 않음
    func testSegmentOnRandomGrids() {
        for round in 0..<max(40, Gen.rounds / 4) {
            var g = SeededRNG(seed: Gen.baseSeed &+ UInt64(round))
            let W = Gen.i(&g, 10, 120), H = Gen.i(&g, 10, 120)
            var kind = [UInt8](repeating: RoomSegment.EMPTY, count: W * H)
            let pw = Gen.f(&g, 0, 0.3), pf = Gen.f(&g, 0.2, 0.9)
            for i in kind.indices {
                let x = Gen.f(&g, 0, 1)
                kind[i] = x < pw ? RoomSegment.WALL : (x < pw + pf ? RoomSegment.FLOOR : RoomSegment.EMPTY)
            }
            let seeds = (0..<Gen.i(&g, 0, 10)).map { _ in Gen.i(&g, -5, W * H + 5) }
            let room = RoomSegment.segment(kind: &kind, w: W, h: H, seeds: seeds.isEmpty ? nil : seeds)
            XCTAssertEqual(room.count, W * H)
            let bad = (0..<(W * H)).filter { room[$0] > 0 && kind[$0] != RoomSegment.FLOOR }.count
            XCTAssertEqual(bad, 0, "바닥이 아닌 방 칸 \(bad)개 (seed \(round))")
            XCTAssertLessThanOrEqual(Int(room.max() ?? 0), 250)
        }
    }
}

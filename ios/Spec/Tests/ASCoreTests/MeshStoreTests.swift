import Foundation
import simd
import XCTest
@testable import ASCore

/// 스캔 중 그물 모으기 (MeshStore): 같은 덩어리가 모양을 바꿔 여러 번 와도, 세어 둔 개수·덩어리 표·주인 표가 서로 맞는지
@MainActor
final class MeshStoreTests: XCTestCase {

    static func randomMesh(_ g: inout SeededRNG, id: UUID, center: SIMD3<Float>, size: Float) -> MeshCopy {
        var v: [SIMD3<Float>] = [], f: [UInt32] = [], c: [UInt8] = []
        let n = Gen.i(&g, 5, 120)
        for _ in 0..<n {
            let p = center + SIMD3<Float>(Gen.f(&g, -size, size), Gen.f(&g, -size, size), Gen.f(&g, -size, size))
            let b = UInt32(v.count)
            v += [p, p + SIMD3<Float>(Gen.f(&g, 0.01, 0.06), 0, 0), p + SIMD3<Float>(0, Gen.f(&g, 0.01, 0.06), Gen.f(&g, 0, 0.03))]
            f += [b, b + 1, b + 2]
            c.append(UInt8(Gen.i(&g, 0, 7)))
        }
        // 가끔 잘못된 꼭짓점 번호·분류가 모자란 덩어리 (기기에서 올 수 있는 모양)
        if Gen.i(&g, 0, 9) == 0 { f += [UInt32(v.count + 5), 0, 1] }
        if Gen.i(&g, 0, 9) == 0 { c.removeLast(min(c.count, 3)) }
        return MeshCopy(id: id, m: matrix_identity_float4x4, v: v, f: f, c: c)
    }

    func testIngestKeepsBookkeepingConsistent() {
        var failures: [String] = []
        for round in 0..<max(20, Gen.rounds / 5) {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            let store = MeshStore()
            let ids = (0..<Gen.i(&g, 1, 6)).map { _ in UUID() }
            var centers: [UUID: SIMD3<Float>] = [:]
            for id in ids { centers[id] = SIMD3<Float>(Gen.f(&g, -3, 3), Gen.f(&g, -1, 1), Gen.f(&g, -3, 3)) }
            for step in 0..<30 {
                let id = ids.randomElement(using: &g)!
                // 같은 덩어리가 조금 옮겨지거나 줄어든 모양으로 다시 옴
                centers[id]! += SIMD3<Float>(Gen.f(&g, -0.1, 0.1), 0, Gen.f(&g, -0.1, 0.1))
                store.ingest(Self.randomMesh(&g, id: id, center: centers[id]!, size: Gen.f(&g, 0.1, 1.2)))
                let ctx = "\(step)번째 " + seedNote(seed)
                let sum = store.tris.values.reduce(0) { $0 + $1.count }
                if sum != store.count { failures.append("삼각형 개수 \(store.count) ≠ 실제 \(sum) \(ctx)"); break }
                for (k, ts) in store.tris {
                    if ts.isEmpty { failures.append("빈 칸이 남음 \(ctx)"); break }
                    if Set(ts.map(\.owner)).count != 1 { failures.append("한 칸에 여러 덩어리 삼각형 \(ctx)"); break }
                    for t in ts where MeshStore.key((t.a + t.b + t.c) / 3) != k { failures.append("삼각형이 엉뚱한 칸에 \(ctx)"); break }
                }
                // 화면에 그리는 덩어리(1.28m) 단위로 모아도 같은 개수
                var chunked = 0
                for ch in Set(store.tris.keys.map { MeshStore.chunk($0) }) { chunked += store.trisIn(ch).count }
                if chunked != store.count { failures.append("덩어리 단위로 센 삼각형 \(chunked) ≠ \(store.count) \(ctx)"); break }
                let snap = store.snapshot()
                if snap.f.count != store.count * 3 || snap.c.count != store.count { failures.append("통째 그물 크기가 다름 \(ctx)"); break }
            }
            if failures.count > 10 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(10).joined(separator: "\n"))
    }

    /// 칸 키: 음수 좌표·칸 경계에서도 이웃 칸 계산(키 ± 1)이 실제 이웃과 같은지
    func testKeyNeighborsMatchGeometry() {
        var g = SeededRNG(seed: Gen.baseSeed)
        for _ in 0..<2000 {
            let r = SIMD3<Float>(Gen.f(&g, -30, 30), Gen.f(&g, -5, 5), Gen.f(&g, -30, 30))
            let p = ((r / MeshStore.vox).rounded(.down) + 0.5) * MeshStore.vox          // 칸 가운데 (소수 오차로 칸 경계를 넘지 않게)
            let k = MeshStore.key(p)
            let dx = Gen.i(&g, -1, 1), dy = Gen.i(&g, -1, 1), dz = Gen.i(&g, -1, 1)
            let q = p + SIMD3<Float>(Float(dx), Float(dy), Float(dz)) * MeshStore.vox
            let viaKey = k + (Int64(dx) << 42) + (Int64(dy) << 21) + Int64(dz)
            XCTAssertEqual(viaKey, MeshStore.key(q), "점 \(p) 이웃 (\(dx),\(dy),\(dz))")
        }
    }
}

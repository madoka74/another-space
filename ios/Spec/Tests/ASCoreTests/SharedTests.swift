import Foundation
import simd
import XCTest
@testable import ASCore

/// 어나더 팸과 나누는 형식(AnotherSpaceShared.swift): 어나더 스페이스가 쓴 그대로를 읽는 쪽이 같게 해석하는지
final class SharedTests: XCTestCase {

    /// ShareExport.write 와 같은 방법으로 배치 파일을 만듦
    static func layoutFile(_ L: Layout) -> ASShare.LayoutFile {
        ASShare.LayoutFile(
            v: ASShare.version, res: Layout.res, u0: L.u0, v0: L.v0, W: L.W, H: L.H, walk: Data(L.walk), owner: Data(L.owner),
            walls: L.walls.map { ASShare.Wall(a: [$0.a.x, $0.a.y], b: [$0.b.x, $0.b.y], n: [$0.n.x, $0.n.y], room: $0.room, window: $0.window, inner: $0.inner) },
            doors: L.doors.map { ASShare.Door(roomA: $0.roomA, roomB: $0.roomB, alongU: $0.alongU, nA: [$0.nA.x, $0.nA.y], pA: $0.pA, pB: $0.pB,
                                              s0: $0.s0, s1: $0.s1, glass: $0.glass) })
    }

    func testLayoutFileReadsSameAsApp() throws {
        var failures: [String] = []
        for round in 0..<max(30, Gen.rounds / 5) {
            let seed = Gen.baseSeed &+ UInt64(round)
            var g = SeededRNG(seed: seed)
            var d = Gen.house(&g)
            d.tidy(full: true)
            let L = Layout(d)
            // JSON 으로 썼다 읽은 것 (실제로 파일을 거쳐 감)
            let lf = try JSONDecoder().decode(ASShare.LayoutFile.self, from: JSONEncoder().encode(Self.layoutFile(L)))
            for _ in 0..<300 {
                let p = SIMD2<Float>(Gen.f(&g, L.u0 - 0.5, L.u0 + Float(L.W) * Layout.res + 0.5),
                                     Gen.f(&g, L.v0 - 0.5, L.v0 + Float(L.H) * Layout.res + 0.5))
                if lf.walkable(p) != L.walkable(p) { failures.append("걸을 수 있는지가 다름 \(p) \(seedNote(seed))"); break }
                let appRoom = LayoutTests.cell(L, p).map { L.walk[$0] != 0 ? Int(L.owner[$0]) : 0 } ?? 0
                if lf.room(p) != appRoom { failures.append("방이 다름 \(p): 앱 \(appRoom), 공유 \(lf.room(p)) \(seedNote(seed))"); break }
            }
            for (a, b) in zip(L.doors, lf.doors) {
                for r in [a.roomA, a.roomB] {
                    let e1 = a.edge(for: r), e2 = b.edge(for: r)
                    if simd_distance(e1.0, e2.0) > 1e-5 || simd_distance(e1.1, e2.1) > 1e-5 || simd_distance(e1.2, e2.2) > 1e-5 {
                        failures.append("문 입구 줄이 다름 \(seedNote(seed))")
                    }
                }
                if simd_distance(a.mid, b.mid) > 1e-5 { failures.append("문 가운데가 다름 \(seedNote(seed))") }
            }
            if failures.count > 10 { break }
        }
        XCTAssert(failures.isEmpty, failures.prefix(10).joined(separator: "\n"))
    }

    /// 공간 좌표 변환이 앱(SpaceRec)과 공유 형식(ASShare.Space)에서 같고, 되돌리면 제자리
    func testSpaceCoordinatesMatchApp() {
        var g = SeededRNG(seed: Gen.baseSeed)
        for _ in 0..<500 {
            var d = Gen.empty(angle: Gen.f(&g, -3.2, 3.2))
            d.rec.ox = Gen.f(&g, -20, 20); d.rec.oz = Gen.f(&g, -20, 20)
            let s = AlignTests.shared(d)
            let x = Gen.f(&g, -30, 30), z = Gen.f(&g, -30, 30)
            XCTAssertLessThan(simd_distance(d.rec.plane(x, z), s.plane(x, z)), 1e-4)
            let p = s.plane(x, z)
            XCTAssertLessThan(simd_distance(s.flat(p.x, p.y), SIMD2<Float>(x, z)), 1e-3)
        }
    }

    /// ASFit 과 앱 Fit 의 변환이 같고, toSaved 가 toCurrent 를 되돌림
    func testFitRoundTrip() {
        var g = SeededRNG(seed: Gen.baseSeed)
        for _ in 0..<500 {
            let b = Gen.f(&g, -4, 4)
            let f = Fit(c: cos(b), s: sin(b), t: SIMD2<Float>(Gen.f(&g, -9, 9), Gen.f(&g, -9, 9)), y: Gen.f(&g, -1, 1))
            let a = ASFit(c: f.c, s: f.s, t: f.t, y: f.y)
            let p = SIMD3<Float>(Gen.f(&g, -9, 9), Gen.f(&g, -2, 2), Gen.f(&g, -9, 9))
            XCTAssertLessThan(simd_distance(f.toCurrent(p), a.toCurrent(p)), 1e-5)
            XCTAssertLessThan(simd_distance(f.toSaved(f.toCurrent(p)), p), 1e-3)
            XCTAssertLessThan(simd_distance(a.toSaved(a.toCurrent(p)), p), 1e-3)
        }
    }

    /// 가구 높이 찾기: 넣은 칸의 높이가 그대로 나옴
    func testFurnitureMap() {
        let f = ASShare.Furniture(v: 1, at: 0, cell: 0.1, cols: [0, 0, 7, -3, 4, 12, 10, -1, 3], boxes: [])
        let m = ASShare.FurnitureMap(f)
        XCTAssertEqual(m.height(at: SIMD2<Float>(0.05, 0.05)), 0.7, accuracy: 1e-5)
        XCTAssertEqual(m.height(at: SIMD2<Float>(-0.25, 0.45)), 1.2, accuracy: 1e-5)
        XCTAssertEqual(m.height(at: SIMD2<Float>(1.05, -0.05)), 0.3, accuracy: 1e-5)
        XCTAssertEqual(m.height(at: SIMD2<Float>(5, 5)), 0)
        XCTAssertEqual(m.maxHeight(around: SIMD2<Float>(0.15, 0.05), r: 0.12), 0.7, accuracy: 1e-5)
    }
}

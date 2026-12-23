import Foundation
import simd
import XCTest
@testable import ASCore

/// 세계(장소·날씨·시간) 표: 모든 조합에 이름·모양·빛 값이 제대로 있는지
final class WorldsTests: XCTestCase {
    func testEveryWorldHasStyleAndLabels() {
        for p in Worlds.places {
            XCTAssertNotEqual(Worlds.icon(p.id), "circle", "장소 \(p.id) 기호 없음")
            XCTAssertNotEqual(Worlds.label(Worlds.places, p.id), p.id)
            for t in Worlds.times {
                let st = Worlds.style(p.id, time: t.id)
                XCTAssertFalse(st.floor.isEmpty, "\(p.id) 바닥 무늬 없음")
                XCTAssertFalse(st.prop.isEmpty, "\(p.id) 가구 무늬 없음")
                XCTAssertFalse(st.ground.isEmpty, "\(p.id) 땅 무늬 없음")
                XCTAssertGreaterThan(st.floorTile, 0); XCTAssertGreaterThan(st.groundTile, 0); XCTAssertGreaterThan(st.propTile, 0)
                if st.open {
                    XCTAssertFalse(st.barrier.isEmpty, "\(p.id) 바깥 장소인데 울타리 없음")
                    XCTAssertGreaterThan(st.barrierH, 0)
                } else {
                    XCTAssertFalse(st.wall.isEmpty, "\(p.id) 실내 장소인데 벽 무늬 없음")
                    XCTAssertGreaterThan(st.wallTile, 0)
                }
                XCTAssertEqual(Worlds.indoor(p.id), !st.open, "\(p.id): 소리 구분(실내)과 모양(바깥)이 다름")
            }
        }
        for w in Worlds.weathers { XCTAssertNotEqual(Worlds.icon(w.id), "circle", "날씨 \(w.id) 기호 없음") }
        for t in Worlds.times { XCTAssertNotEqual(Worlds.icon(t.id), "circle", "시간 \(t.id) 기호 없음") }
    }

    /// 천장: 하늘로 열리는 곳은 바깥 장소와 채광창이 있는 카페(유리 지붕)·집(통나무집 채광창)뿐.
    /// 창 없는 방(전시관·음악감상실)은 천장도 막힘 — 0.5.94 까지 전시관 천장이 하늘로 뚫려 들보 사이로 하늘·나무가 보였음 (형선 기기 확인)
    func testWindowlessRoomsHaveClosedCeiling() {
        let openCeiling: Set<String> = ["cafe", "home"]
        for p in Worlds.places {
            for t in Worlds.times {
                let st = Worlds.style(p.id, time: t.id)
                if st.open { continue }
                XCTAssertEqual(st.skylight, openCeiling.contains(p.id), "\(p.id) (\(t.id)): 천장이 하늘로 열리는지가 정한 것과 다름")
            }
        }
        XCTAssertFalse(Worlds.style("gallery", time: "afternoon").skylight, "전시관 천장은 막힘")
        XCTAssertFalse(Worlds.style("music", time: "afternoon").skylight, "음악감상실 천장은 막힘")
    }

    func testEveryCombinationGivesFiniteLight() {
        for p in Worlds.places { for w in Worlds.weathers { for t in Worlds.times {
            let title = Worlds.title(place: p.id, weather: w.id, time: t.id)
            XCTAssertFalse(title.contains(p.id) || title.contains(t.id), "제목에 영문 id 가 그대로: \(title)")
            let vals = [Worlds.timeTint(t.id, indoor: Worlds.indoor(p.id)), Worlds.haze(t.id, weather: w.id), Worlds.sunDir(t.id)]
            for v in vals { XCTAssertTrue(v.x.isFinite && v.y.isFinite && v.z.isFinite, "\(p.id) \(w.id) \(t.id)") }
            XCTAssertTrue(Worlds.contrast(t.id, weather: w.id).allSatisfy { $0.isFinite && $0 > 0 && $0 <= 1 })
            XCTAssertGreaterThan(Worlds.weatherDim(w.id), 0)
            XCTAssertTrue(Worlds.skyName(time: t.id, weather: w.id).hasPrefix("sky_\(t.id)_"))
        } } }
    }

    func testRandomAvoidsUsedPlaces() {
        var g = SeededRNG(seed: Gen.baseSeed)
        for _ in 0..<300 {
            let avoid = Set(Worlds.places.map(\.id).filter { _ in Bool.random(using: &g) })
            let (p, w, t) = Worlds.random(using: &g, avoid: avoid)
            if avoid.count < Worlds.places.count { XCTAssertFalse(avoid.contains(p)) }
            XCTAssertTrue(Worlds.places.contains { $0.id == p })
            XCTAssertTrue(Worlds.weathers.contains { $0.id == w })
            XCTAssertTrue(Worlds.times.contains { $0.id == t })
        }
    }
}

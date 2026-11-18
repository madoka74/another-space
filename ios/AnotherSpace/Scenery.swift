import Foundation
import UIKit
import RealityKit
import simd

/// 장소마다 자연스럽게 움직이는 것들과 실내 꾸밈.
/// - far(하늘 세계, 벽·창·천장 너머로만 보임): 새·갈매기, 돛단배, 자동차 불빛, 비행기 불빛, 굴뚝·모닥불 연기, 낙엽, 계곡 물안개, 카페 창밖 행인
/// - near(방 안, 실제 공간): 카페 벽 선반·컵·메뉴판·펜던트 조명·김, 통나무집 벽난로, 전시관 먼지 빛
/// 하늘 세계의 물건은 방 안 자리에 있으면 벽 너머로 비쳐 보이므로 집 안(걸을 수 있는 곳)에는 두지 않음.
/// 방 안 꾸밈은 벽에 붙이거나(15cm 안) 머리 위(2m 위)에만 둠 — 걸어 다니는 곳을 막지 않게
@MainActor
final class Scenery {
    let far = Entity()
    let near = Entity()

    private final class Flyer {
        let root = Entity()
        var wings: [Entity] = []
        var ang: Float = 0
        var radius: Float = 20
        var height: Float = 15
        var speed: Float = 6
        var flap: Float = 9
        var phase: Float = 0
        var center = SIMD3<Float>(0, 0, 0)
        var dir: Float = 1
        let base = Entity()             // 도는 원의 가운데 (높이 포함) — 처음 각도만큼 돌려 둠
        let spin = Entity()             // 이것이 끝없이 돎 (새는 그 바깥 반지름 자리에)
        var started = false
        var gliding: Bool? = nil        // 날갯짓 상태 (바뀔 때만 날개 움직임을 새로 맡김)
    }
    private var flyers: [Flyer] = []
    private struct Mover { let e: Entity; let a: SIMD3<Float>; let d: SIMD3<Float>; let len: Float; let speed: Float; var s: Float; let bob: Float }
    private var movers: [Mover] = []
    // 도시 하늘 비행기 (가끔 한 번씩 지나감)
    private var plane: Entity?
    private var planeFloor: Float = 0
    private var planeWait: Float = 0
    private var planeA = SIMD3<Float>(0, 0, 0)
    private var planeDir = SIMD3<Float>(1, 0, 0)
    private var planeLen: Float = 200
    private var planeS: Float = 0
    private let planeSpeed: Float = 10
    private var planeSound: Entity?
    private var planeSoundAt: Float = 0
    private var plumes: [SmokePlume] = []
    /// 캠핑장 바깥 모닥불 자리 (블랭키씨가 곁에 앉음)
    private(set) var fireSpot: SIMD3<Float>?
    private var boats: [(Entity, SIMD3<Float>, Float, Float, Float)] = []     // 배, 가운데, 각도, 반지름, 각속도
    private var blinkers: [(ModelEntity, Float)] = []                       // 깜빡이는 불빛, 주기
    private var flames: [(Entity, Float)] = []                              // 흔들리는 불빛 (벽난로)
    // 카페: 에스프레소 머신 스팀·잔 소리
    private var cafeSteam: Entity?
    private var cafeSpot: SIMD3<Float>?
    private var nextSteam: Float = 12
    private var steamOff: Float = -1
    private var nextClink: Float = 8
    private var t: Float = 0

    private let look: LookMode
    private let center: SIMD3<Float>
    private let halfSize: SIMD2<Float>
    private let L: Layout
    private let ex: SIMD3<Float>
    private let ez: SIMD3<Float>
    private let sortGroup: ModelSortGroup
    private var blocked: Set<Int64>          // 가구 기둥이 있는 10cm 칸 (벽 꾸밈은 그 앞을 피함)
    private var tall: Set<Int64>             // 1m 넘는 가구 기둥 칸 (눈높이 포스터는 이것만 피함 — 소파·낮은 장 위 벽엔 걸 수 있음)
    private var posterCells: Set<Int64> = [] // 걸어 둔 포스터 앞 칸 (포스터끼리 겹치지 않게)
    /// 벽 꾸밈(벽난로·선반·메뉴판) 앞 칸 — 나중에 이곳에 가구가 생기면 다른 빈 벽으로 옮김
    private(set) var decorCells: Set<Int64> = []
    private let roomRec: RoomRec
    private let segsAll: [WallSeg]
    private let floorY0: Float
    private let ceilY0: Float

    private let roomCenter: SIMD3<Float>
    private let roomHalf: SIMD2<Float>

    /// center·halfSize: 하늘 세계 쪽 둘레 기준 (같은 세계 무리 전체), roomCenter·roomHalf: 이 방 자체 (방 안 먼지 등).
    /// far: 하늘 세계 쪽 것(새·배·차·연기·낙엽)을 만들지 — 같은 세계 무리에선 대표 방만 (방마다 만들면 같은 하늘에 두 번 겹침)
    init(room: RoomRec, look: LookMode, tint: SIMD3<Float>, center: SIMD3<Float>, halfSize: SIMD2<Float>, angle: Float,
         floorY: Float, ceilY: Float, segs: [WallSeg], layout: Layout, sortGroup: ModelSortGroup, blocked: Set<Int64> = [], tall: Set<Int64> = [],
         far farOn: Bool = true, roomCenter: SIMD3<Float>? = nil, roomHalf: SIMD2<Float>? = nil) {
        self.roomCenter = roomCenter ?? center
        self.roomHalf = roomHalf ?? halfSize
        self.blocked = blocked
        self.tall = tall
        self.roomRec = room
        self.segsAll = segs
        self.floorY0 = floorY
        self.ceilY0 = ceilY
        self.look = look
        self.center = center
        self.halfSize = halfSize
        self.L = layout
        self.sortGroup = sortGroup
        ex = SIMD3<Float>(layout.ex.x, 0, layout.ex.y)
        ez = SIMD3<Float>(layout.ez.x, 0, layout.ez.y)
        var g = SeededRNG(seed: UInt64(room.id * 4241 + room.place.count * 17 + 11))
        let night = room.time == "night"
        let wet = ["rain", "storm", "heavysnow"].contains(room.weather)
        let R = simd_length(halfSize)
        let sky = farOn && !night && !wet           // 새 (하늘 세계 쪽, 대표 방만)
        switch room.place {
        case "camp":
            if sky { addBirds(6, R: R, floorY: floorY, color: [0.12, 0.12, 0.14], using: &g) }
            if farOn { addCampfire(R: R, floorY: floorY, night: night || room.time == "dusk", using: &g) }
        case "forest":
            if sky { addBirds(5, R: R, floorY: floorY, color: [0.1, 0.1, 0.1], using: &g) }
            if farOn { addLeaves(R: R, floorY: floorY, tint: tint, using: &g) }
        case "valley":
            if sky { addBirds(2, R: R, floorY: floorY, color: [0.16, 0.12, 0.1], big: true, using: &g) }
            // (멀리 피어오르던 큰 물안개 입자는 뺌 — 크고 둥근 덩어리로 보이고 앞뒤가 깨져 보였음)
        case "sea":
            if sky { addBirds(7, R: R, floorY: floorY, color: [0.95, 0.95, 0.95], gull: true, using: &g) }
            if farOn { addBoats(R: R, floorY: floorY, night: night, using: &g) }
        case "village":
            if sky { addBirds(6, R: R, floorY: floorY, color: [0.12, 0.12, 0.12], using: &g) }
            // 마을 집과 굴뚝 연기는 RoomWorld.addVillageHouses (입체 집 지붕 위 굴뚝에서 작게)
        case "city":
            if sky { addBirds(4, R: R, floorY: floorY, color: [0.35, 0.35, 0.38], using: &g) }
            if farOn {
                addCars(R: R, floorY: floorY, night: night || room.time == "dusk", using: &g)
                addPlane(floorY: floorY, using: &g)
            }
        case "cafe":
            addCafe(segs, floorY: floorY, ceilY: ceilY, night: night, using: &g)
            // 창밖 사람·자동차는 뺌 (벽을 뚫고 지나가 어색했음). 대신 가로수 낙엽·가로등 켜짐/깜빡임 — RoomWorld.tickCafe
        case "gallery":
            if sky { addBirds(3, R: R, floorY: floorY, color: [0.15, 0.15, 0.15], using: &g) }
            addDust(floorY: floorY)
        case "music":
            break                    // 음악감상실: 턴테이블·랙·스피커는 ListeningRoom (ExploreSession)
        default:   // 집 (숲속 통나무집)
            if sky { addBirds(4, R: R, floorY: floorY, color: [0.1, 0.1, 0.1], using: &g) }
            addFireplace(segs, floorY: floorY, ceilY: ceilY, using: &g)
        }
    }

    /// 벽 꾸밈 앞에 가구가 새로 보이면(탐험하며 알게 된 가구) 가구 없는 다른 벽으로 옮김. 옮겼으면 true
    @discardableResult
    func relocate(blocked nb: Set<Int64>, tall nt: Set<Int64>) -> Bool {
        guard !decorCells.isEmpty, !decorCells.isDisjoint(with: nb) else { return false }
        blocked = nb
        tall = nt
        posterCells.removeAll()
        for c in Array(near.children) { c.removeFromParent() }
        fireCtl?.stop(); fireCtl = nil; fireSound = nil
        flames.removeAll()
        decorCells.removeAll()
        var g = SeededRNG(seed: UInt64(roomRec.id * 4241 + 77))
        Tex.with(look) {
            if roomRec.place == "cafe" {
                addCafe(segsAll, floorY: floorY0, ceilY: ceilY0, night: roomRec.time == "night", using: &g)
            } else if roomRec.place == "home" {
                addFireplace(segsAll, floorY: floorY0, ceilY: ceilY0, using: &g)
                setSound(true)                        // 옮기는 것은 지금 방뿐 — 새 자리에서 장작 소리
            }
        }
        return true
    }

    /// 벽 s 의 점 mid(평면 좌표) 앞, 폭 width·깊이 depth 안의 10cm 칸
    private func frontCells(_ s: WallSeg, mid: SIMD2<Float>, width: Float, depth: Float) -> Set<Int64> {
        let dir = (s.b - s.a) / max(0.01, simd_distance(s.a, s.b))
        var out = Set<Int64>()
        var t = -width / 2
        while t <= width / 2 + 1e-3 {
            var o: Float = 0.05
            while o <= depth + 1e-3 { out.insert(RoomWorld.clutterKey(mid + dir * t + s.n * o)); o += 0.1 }
            t += 0.1
        }
        return out
    }

    // MARK: 공통
    /// 표시 방식에 맞는 단색 재질 (선 그림이면 검정)
    /// 선 그림: 상자·공·원기둥 소품에 외곽선
    private func inkOut(_ e: ModelEntity) { if look == .line { Ink.hull(e) } }

    private func solid(_ c: SIMD3<Float>) -> UnlitMaterial {
        look == .line ? Ink.line : UnlitMaterial(color: Tex.color(c))
    }
    /// 입자 색 (선 그림이면 짙은 회색)
    private func pcolor(_ c: SIMD3<Float>, _ a: CGFloat = 1) -> UIColor {
        look == .line ? UIColor(white: 0.3, alpha: a) : Tex.color(c, alpha: a)
    }
    /// 집 안(걸을 수 있는 곳)에 걸치지 않는지 (반지름 r)
    private func free(_ p: SIMD3<Float>, _ r: Float) -> Bool {
        for k in 0..<9 {
            let a = Float(k) / 8 * 2 * .pi
            let q = k == 8 ? p : p + SIMD3<Float>(cos(a), 0, sin(a)) * r
            if L.walkable(L.plane(q.x, q.z)) { return false }
        }
        return true
    }
    private func ring(_ d: Float, _ a: Float) -> SIMD3<Float> { center + SIMD3<Float>(cos(a), 0, sin(a)) * d }
    private func emitter(_ pe: ParticleEmitterComponent, at p: SIMD3<Float>, into parent: Entity) {
        let e = Entity()
        e.components.set(pe)
        e.position = p
        e.components.set(ModelSortGroupComponent(group: sortGroup, order: 18))
        parent.addChild(e)
    }

    // MARK: 새
    /// gull: 바다 검은머리갈매기 — 흰 몸, 검은 머리(두건), 옅은 잿빛 날개 위·흰 앞 가장자리, 검은 날개 끝, 붉은 부리·다리
    private func addBirds<G: RandomNumberGenerator>(_ n: Int, R: Float, floorY: Float, color: SIMD3<Float>, big: Bool = false, gull: Bool = false, using g: inout G) {
        let mat = solid(color)
        let wingMat = solid(color * (color.x > 0.8 ? 0.82 : 1))          // 갈매기: 날개 위는 옅은 회색
        let span: Float = big ? 1.8 : 0.6
        // 날개 (머리 = -z, 오른쪽 날개 = +x): 몸 쪽은 넓고 끝으로 갈수록 좁게, 앞 가장자리는 둥글게 뒤로 젖힘. 큰 새는 끝 깃이 손가락처럼 갈라짐
        var wing = Geo()
        let s2 = span / 2
        wing.quad(SIMD3<Float>(0.02 * span, 0, -0.08 * span), SIMD3<Float>(s2 * 0.45, 0.01 * span, -0.07 * span),
                  SIMD3<Float>(s2 * 0.45, 0.01 * span, 0.09 * span), SIMD3<Float>(0.02 * span, 0, 0.11 * span), .zero, .zero, .zero, .zero)
        if big {
            for k in 0..<5 {
                let z0 = -0.07 * span + Float(k) * 0.032 * span
                wing.quad(SIMD3<Float>(s2 * 0.45, 0.01 * span, z0), SIMD3<Float>(s2 * (0.92 + 0.04 * Float(k % 2)), 0.0, z0 + 0.03 * span - 0.025 * span * Float(k) / 4),
                          SIMD3<Float>(s2 * (0.92 + 0.04 * Float(k % 2)), 0.0, z0 + 0.045 * span - 0.025 * span * Float(k) / 4), SIMD3<Float>(s2 * 0.45, 0.01 * span, z0 + 0.032 * span),
                          .zero, .zero, .zero, .zero)
            }
        } else {
            wing.quad(SIMD3<Float>(s2 * 0.45, 0.01 * span, -0.07 * span), SIMD3<Float>(s2, -0.005 * span, 0.0),
                      SIMD3<Float>(s2 * 0.98, -0.005 * span, 0.03 * span), SIMD3<Float>(s2 * 0.45, 0.01 * span, 0.09 * span), .zero, .zero, .zero, .zero)
        }
        guard var wm = wing.mesh("wing") else { return }
        var tipM: MeshResource? = nil, headM: MeshResource? = nil, redM: MeshResource? = nil
        if gull {
            // 날개: 안쪽(몸~45%)·가운데(45~78%)는 잿빛, 끝(78%~)은 검게 — 끝은 따로 된 그물
            var inner = Geo(), tip = Geo()
            inner.quad(SIMD3<Float>(0.02 * span, 0, -0.08 * span), SIMD3<Float>(s2 * 0.45, 0.01 * span, -0.07 * span),
                       SIMD3<Float>(s2 * 0.45, 0.01 * span, 0.09 * span), SIMD3<Float>(0.02 * span, 0, 0.11 * span), .zero, .zero, .zero, .zero)
            inner.quad(SIMD3<Float>(s2 * 0.45, 0.01 * span, -0.07 * span), SIMD3<Float>(s2 * 0.78, 0.002 * span, -0.035 * span),
                       SIMD3<Float>(s2 * 0.78, 0.002 * span, 0.05 * span), SIMD3<Float>(s2 * 0.45, 0.01 * span, 0.09 * span), .zero, .zero, .zero, .zero)
            tip.quad(SIMD3<Float>(s2 * 0.78, 0.002 * span, -0.035 * span), SIMD3<Float>(s2, -0.005 * span, 0.0),
                     SIMD3<Float>(s2 * 0.98, -0.005 * span, 0.03 * span), SIMD3<Float>(s2 * 0.78, 0.002 * span, 0.05 * span), .zero, .zero, .zero, .zero)
            if let m = inner.mesh("gullWing") { wm = m }
            tipM = tip.mesh("gullTip")
            // 검은 두건(머리 둥글게) + 붉은 부리·다리
            var hd = Geo()
            hd.trunk(from: SIMD3<Float>(0, 0.012 * span, -0.12 * span), to: SIMD3<Float>(0, 0.02 * span, -0.17 * span), r0: 0.024 * span, r1: 0.02 * span, sides: 8, segs: 2)
            hd.trunk(from: SIMD3<Float>(0, 0.02 * span, -0.17 * span), to: SIMD3<Float>(0, 0.018 * span, -0.185 * span), r0: 0.02 * span, r1: 0.009 * span, sides: 8, segs: 1)
            headM = hd.mesh("gullHead")
            var rd = Geo()
            rd.trunk(from: SIMD3<Float>(0, 0.016 * span, -0.183 * span), to: SIMD3<Float>(0, 0.012 * span, -0.215 * span), r0: 0.006 * span, r1: 0.001, sides: 6, segs: 1)
            for x: Float in [-0.012, 0.012] {
                rd.trunk(from: SIMD3<Float>(x * span, -0.02 * span, 0.1 * span), to: SIMD3<Float>(x * span, -0.018 * span, 0.17 * span), r0: 0.004 * span, r1: 0.003 * span, sides: 5, segs: 1)
            }
            redM = rd.mesh("gullRed")
        }
        // 몸: 꼬리에서 가슴으로 굵어졌다 머리·부리로 가늘어지는 둥근 몸 + 부채꼴 꼬리깃
        var bodyG = Geo()
        bodyG.trunk(from: SIMD3<Float>(0, 0, 0.16 * span), to: SIMD3<Float>(0, 0.005 * span, -0.05 * span), r0: 0.018 * span, r1: 0.042 * span, sides: 8, segs: 2)
        bodyG.trunk(from: SIMD3<Float>(0, 0.005 * span, -0.05 * span), to: SIMD3<Float>(0, 0.02 * span, -0.15 * span), r0: 0.042 * span, r1: 0.022 * span, sides: 8, segs: 2)
        bodyG.trunk(from: SIMD3<Float>(0, 0.02 * span, -0.15 * span), to: SIMD3<Float>(0, 0.015 * span, -0.2 * span), r0: 0.01 * span, r1: 0.001, sides: 6, segs: 1)
        bodyG.quad(SIMD3<Float>(-0.015 * span, 0, 0.14 * span), SIMD3<Float>(0.015 * span, 0, 0.14 * span), SIMD3<Float>(0.05 * span, 0, 0.26 * span),
                   SIMD3<Float>(-0.05 * span, 0, 0.26 * span), .zero, .zero, .zero, .zero)
        guard let body = bodyG.mesh("birdBody") else { return }
        let flock = ring(R + Float.random(in: 15...40, using: &g), Float.random(in: 0...(2 * .pi), using: &g))
        // 새마다 도는 반지름·높이를 3m·2.5m씩 벌리고 모두 같은 방향으로 — 예전엔 반지름·높이를 아무렇게나 고르고 셋 중 하나는 거꾸로 돌아,
        // 두 마리가 같은 거리·높이에서 마주 지나가며 겹쳤다 갈라져 한 마리가 이중으로 보이는 것 같았음. 빠르기도 낮춤(눈으로 따라가기 편하게)
        let flockDir: Float = Bool.random(using: &g) ? 1 : -1
        for i in 0..<n {
            let f = Flyer()
            f.center = big ? center : flock
            f.radius = big ? R + 30 + Float(i) * 12 + Float.random(in: 0...6, using: &g) : 8 + Float(i) * 3 + Float.random(in: 0...1.5, using: &g)
            f.height = floorY + (big ? 30 + Float(i) * 6 + Float.random(in: 0...3, using: &g) : 11 + Float(i) * 2.5 + Float.random(in: 0...1, using: &g))
            // 나는 속도는 천천히 (0.5.61), 날갯짓 빠르기는 실제 새처럼 (0.5.61에 줄였더니 딱딱해 보였음)
            f.speed = big ? Float.random(in: 2.4...3.2, using: &g) : Float.random(in: 2.6...3.6, using: &g)
            f.flap = big ? 2.5 : Float.random(in: 8...11, using: &g)
            f.ang = Float(i) / Float(n) * 2 * .pi + Float.random(in: 0...0.6, using: &g)
            f.phase = Float.random(in: 0...6, using: &g)
            f.dir = flockDir
            // 원 가운데(base) → 도는 축(spin) → 반지름 자리의 새. base를 처음 각도만큼 돌려 두면 새는 (cos a, sin a) 자리.
            // spin 이 -dir 쪽으로 돌면(위에서 볼 때 각도가 dir 쪽으로 늚) 새의 나아가는 쪽은 처음 자리에서 dir>0 이면 +z → 머리(-z)를 반 바퀴 돌려 둠
            f.base.position = SIMD3<Float>(f.center.x, f.height, f.center.z)
            f.base.orientation = simd_quatf(angle: -f.ang, axis: [0, 1, 0])
            f.base.addChild(f.spin)
            f.root.position = SIMD3<Float>(f.radius, 1.2 * sin(f.phase), 0)
            f.root.orientation = f.dir > 0 ? simd_quatf(angle: .pi, axis: [0, 1, 0]) : simd_quatf(angle: 0, axis: [0, 1, 0])
            f.spin.addChild(f.root)
            f.root.addChild(ModelEntity(mesh: body, materials: [mat]))
            if let h = headM { f.root.addChild(ModelEntity(mesh: h, materials: [solid([0.08, 0.07, 0.07])])) }
            if let r = redM { f.root.addChild(ModelEntity(mesh: r, materials: [solid([0.62, 0.1, 0.1])])) }
            for s: Float in [1, -1] {
                let w = ModelEntity(mesh: wm, materials: [gull ? solid([0.8, 0.82, 0.85]) : wingMat])
                w.scale = SIMD3<Float>(s, 1, 1)
                if let tm = tipM { w.addChild(ModelEntity(mesh: tm, materials: [solid([0.07, 0.07, 0.08])])) }    // 날개 끝은 날개와 같이 퍼덕임
                f.root.addChild(w)
                f.wings.append(w)
            }
            far.addChild(f.base)
            flyers.append(f)
        }
    }

    // MARK: 바다
    private func addBoats<G: RandomNumberGenerator>(R: Float, floorY: Float, night: Bool, using g: inout G) {
        for i in 0..<4 {
            let L: Float = [Float.random(in: 7...9, using: &g), Float.random(in: 10...13, using: &g), Float.random(in: 14...17, using: &g), Float.random(in: 8...12, using: &g)][i]
            let b = makeYacht(L: L, night: night, variant: i, using: &g)
            let rad = R + Float.random(in: 60...220, using: &g)
            let a = Float.random(in: 0...(2 * .pi), using: &g)
            let w = Float.random(in: 0.6...1.4, using: &g) / rad * (Bool.random(using: &g) ? 1 : -1)
            far.addChild(b)
            // 처음 자리를 바로 둠 (움직임은 지금 방 세계에서만 돌아, 옆방 바다의 배가 집 안 원점에 거대하게 남아 보였음)
            let c0 = SIMD3<Float>(center.x, floorY - 0.4, center.z)
            b.position = c0 + SIMD3<Float>(cos(a) * rad, 0, sin(a) * rad)
            let v0 = SIMD3<Float>(-sin(a), 0, cos(a)) * (w >= 0 ? 1 : -1)
            b.orientation = simd_quatf(angle: atan2(v0.x, v0.z), axis: [0, 1, 0])
            boats.append((b, c0, a, rad, w))
        }
    }

    /// 세일링 요트 (길이 L, 뱃머리 = +z): 뾰족한 뱃머리에서 넓어졌다 고물에서 조금 좁아지는 흰 선체(현호가 앞으로 살짝 솟음) +
    /// 물에 닿는 짙은 띠 + 나무 갑판 + 작은 선실(창 띠) + 돛대·붐 + 바람에 부푼 큰 돛(메인)·앞 돛(지브) + 앞뒤 버팀줄.
    /// 밤: 돛대 꼭대기 흰 등, 왼쪽 빨강·오른쪽 초록 항해등, 선실 창 불빛. 선 그림: 흰 면 + 검은 윤곽선
    private func makeYacht<G: RandomNumberGenerator>(L: Float, night: Bool, variant: Int, using g: inout G) -> Entity {
        let root = Entity()
        let line = look == .line
        // 배마다 다르게: 선체 색(흰·남색·짙은 초록·빨강·크림·하늘색), 줄무늬 색, 돛 빛깔(흰·크림·옛 갈색 돛·연회색), 돛대(알루미늄·니스 칠한 나무),
        // 돛 모양(한 돛대 슬루프 / 뒤에 작은 돛대가 하나 더 있는 케치), 폭(날씬한·통통한)
        let hulls: [(SIMD3<Float>, SIMD3<Float>)] = [([0.95, 0.95, 0.93], [0.12, 0.2, 0.42]), ([0.1, 0.16, 0.32], [0.86, 0.78, 0.5]),
                                                     ([0.1, 0.26, 0.2], [0.9, 0.86, 0.72]), ([0.62, 0.12, 0.1], [0.95, 0.95, 0.92]),
                                                     ([0.93, 0.89, 0.8], [0.45, 0.16, 0.12]), ([0.62, 0.78, 0.86], [0.95, 0.95, 0.95])]
        let sails: [SIMD3<Float>] = [[0.97, 0.96, 0.93], [0.95, 0.92, 0.84], [0.72, 0.42, 0.28], [0.86, 0.87, 0.88], [0.97, 0.96, 0.93]]
        let hc = hulls[Int.random(in: 0..<hulls.count, using: &g)]
        let sc = sails[Int.random(in: 0..<sails.count, using: &g)]
        let woodMast = Float.random(in: 0...1, using: &g) < 0.3
        let ketch = L > 11 && Float.random(in: 0...1, using: &g) < 0.5
        let B = L * Float.random(in: 0.15...0.19, using: &g)       // 반폭
        let hullM = line ? Ink.paper(0) : UnlitMaterial(color: Tex.color(hc.0))
        let stripeM = line ? Ink.line : UnlitMaterial(color: Tex.color(hc.1))
        let deckM = line ? Ink.paper(1) : UnlitMaterial(color: Tex.color([0.6, 0.46, 0.3]))
        let sailM = line ? Ink.paper(0) : UnlitMaterial(color: Tex.color(sc))
        let seamM = line ? Ink.line : UnlitMaterial(color: Tex.color(sc * 0.82))
        let rigM = line ? Ink.line : UnlitMaterial(color: Tex.color(woodMast ? [0.5, 0.33, 0.18] : [0.72, 0.74, 0.77]))
        let wireM = line ? Ink.line : UnlitMaterial(color: Tex.color([0.32, 0.33, 0.35]))
        let winM = line ? Ink.line : UnlitMaterial(color: night ? Tex.color([1, 0.82, 0.5]) : Tex.color([0.12, 0.15, 0.2]))
        let canvasM = line ? Ink.paper(1) : UnlitMaterial(color: Tex.color(hc.1 * 0.8 + SIMD3<Float>(repeating: 0.05)))
        // 선체: 고물(-L/2) → 뱃머리(+L/2) 단면들
        let n = 12
        func half(_ t: Float) -> Float { t < 0.6 ? B * (0.82 + 0.18 * sin(t / 0.6 * .pi / 2)) : B * cos((t - 0.6) / 0.4 * .pi / 2) }
        func sheer(_ t: Float) -> Float { L * (0.075 + 0.04 * t * t) }
        func zAt(_ t: Float) -> Float { -L / 2 + L * t }
        var hull = Geo(), deck = Geo(), stripe = Geo(), lines = Geo()
        for i in 0..<n {
            let t0 = Float(i) / Float(n), t1 = Float(i + 1) / Float(n)
            for side: Float in [-1, 1] {
                let a0 = SIMD3<Float>(side * half(t0), sheer(t0), zAt(t0)), a1 = SIMD3<Float>(side * half(t1), sheer(t1), zAt(t1))
                let c0 = SIMD3<Float>(side * half(t0) * 0.75, -L * 0.01, zAt(t0)), c1 = SIMD3<Float>(side * half(t1) * 0.75, -L * 0.01, zAt(t1))
                let k0 = SIMD3<Float>(0, -L * 0.05, zAt(t0)), k1 = SIMD3<Float>(0, -L * 0.05, zAt(t1))
                hull.quad(a0, a1, c1, c0, .zero, .zero, .zero, .zero)
                hull.quad(c0, c1, k1, k0, .zero, .zero, .zero, .zero)
                // 물에 닿는 짙은 띠 (옆면 아래쪽, 살짝 바깥)
                let s0 = c0 + (a0 - c0) * 0.18 + SIMD3<Float>(side * 0.01, 0, 0), s1 = c1 + (a1 - c1) * 0.18 + SIMD3<Float>(side * 0.01, 0, 0)
                stripe.quad(c0 + SIMD3<Float>(side * 0.01, 0, 0), c1 + SIMD3<Float>(side * 0.01, 0, 0), s1, s0, .zero, .zero, .zero, .zero)
                if line { lines.stroke(a0, a1, width: L * 0.006); lines.stroke(c0, c1, width: L * 0.004) }
            }
            let l0 = SIMD3<Float>(-half(t0), sheer(t0) - L * 0.004, zAt(t0)), r0 = SIMD3<Float>(half(t0), sheer(t0) - L * 0.004, zAt(t0))
            let l1 = SIMD3<Float>(-half(t1), sheer(t1) - L * 0.004, zAt(t1)), r1 = SIMD3<Float>(half(t1), sheer(t1) - L * 0.004, zAt(t1))
            deck.quad(l0, r0, r1, l1, .zero, .zero, .zero, .zero)
        }
        // 고물 판 (뒤를 막음)
        let tl = SIMD3<Float>(-half(0), sheer(0), zAt(0)), tr = SIMD3<Float>(half(0), sheer(0), zAt(0))
        hull.quad(tl, tr, SIMD3<Float>(half(0) * 0.75, -L * 0.01, zAt(0)), SIMD3<Float>(-half(0) * 0.75, -L * 0.01, zAt(0)), .zero, .zero, .zero, .zero)
        if line { lines.stroke(tl, tr, width: L * 0.006) }
        if let e = hull.entity("yachtHull", hullM) { root.addChild(e) }
        if let e = stripe.entity("yachtStripe", stripeM) { root.addChild(e) }
        if let e = deck.entity("yachtDeck", deckM) { root.addChild(e) }
        // 선실: 갑판 가운데 뒤쪽, 앞이 비스듬한 낮은 집 + 창 띠
        let cab = Entity()
        let cw = B * 1.1, ch = L * 0.055, cl = L * 0.3
        let cabin = ModelEntity(mesh: .generateBox(width: cw, height: ch, depth: cl, cornerRadius: ch * 0.3), materials: [hullM])
        cab.addChild(cabin)
        let win = ModelEntity(mesh: .generateBox(width: cw * 1.01, height: ch * 0.28, depth: cl * 0.7), materials: [winM])
        win.position = [0, ch * 0.08, 0]
        cab.addChild(win)
        cab.position = [0, sheer(0.35) + ch / 2, -L * 0.08]
        root.addChild(cab)
        // 선실 앞 바람막이 천(도저) + 선체 옆 둥근 창 + 갑판 둘레 난간 줄
        let dodger = ModelEntity(mesh: .generateBox(width: cw * 0.95, height: ch * 0.9, depth: cl * 0.22, cornerRadius: ch * 0.4), materials: [canvasM])
        dodger.position = [0, sheer(0.3) + ch * 1.1, -L * 0.08 - cl * 0.55]
        root.addChild(dodger)
        var dots = Geo(), rails = Geo()
        for side: Float in [-1, 1] {
            for k in 0..<3 {
                let t = 0.36 + Float(k) * 0.07
                dots.bulb(at: SIMD3<Float>(side * half(t) * 1.002, sheer(t) * 0.55, zAt(t)), r: L * 0.008)
            }
            var prev: SIMD3<Float>? = nil
            for k in 0...8 {
                let t = 0.08 + Float(k) / 8 * 0.8
                let p = SIMD3<Float>(side * half(t) * 0.96, sheer(t) + L * 0.045, zAt(t))
                if let q = prev { rails.stroke(q, p, width: L * 0.0015) }
                rails.stroke(p - SIMD3<Float>(0, L * 0.045, 0), p, width: L * 0.002)          // 난간 기둥
                prev = p
            }
        }
        if let e = dots.entity("yachtPorts", winM) { root.addChild(e) }
        if let e = rails.entity("yachtRails", wireM) { root.addChild(e) }
        // 돛대·붐
        let mastH = L * 1.25
        let mz = L * 0.08
        let deckY = sheer(0.58)
        let mast = ModelEntity(mesh: .generateCylinder(height: mastH, radius: L * 0.007), materials: [rigM])
        mast.position = [0, deckY + mastH / 2, mz]
        root.addChild(mast)
        let boomY = deckY + L * 0.13, boomL = L * 0.42
        let tack = Float.random(in: -0.35...0.35, using: &g)                // 바람 받는 쪽으로 돌린 붐
        let boomEnd = SIMD3<Float>(sin(tack) * boomL, boomY, mz - cos(tack) * boomL)
        var rig = Geo()
        rig.stroke(SIMD3<Float>(0, boomY, mz), boomEnd, width: L * 0.012)
        // 버팀줄: 뱃머리 → 돛대 꼭대기 → 고물
        let headT = SIMD3<Float>(0, deckY + mastH * 0.98, mz), bow = SIMD3<Float>(0, sheer(1), L / 2)
        var wires = Geo()
        wires.stroke(bow, headT, width: L * 0.003)
        wires.stroke(SIMD3<Float>(0, sheer(0), -L / 2), headT, width: L * 0.003)
        for side: Float in [-1, 1] { wires.stroke(SIMD3<Float>(side * half(0.58), deckY, mz), headT, width: L * 0.002) }   // 옆 버팀줄
        if let e = rig.entity("yachtRig", rigM) { root.addChild(e) }
        if let e = wires.entity("yachtWires", wireM) { root.addChild(e) }
        // 돛: 바람에 부푼 면 (가운데가 바깥으로 불룩) — 메인(돛대·붐 사이 세모), 지브(앞 버팀줄 쪽 세모)
        func sail(_ a: SIMD3<Float>, _ top: SIMD3<Float>, _ clew: SIMD3<Float>, belly: SIMD3<Float>) -> Geo {
            var s2 = Geo()
            let rows = 6
            for r in 0..<rows {
                let v0 = Float(r) / Float(rows), v1 = Float(r + 1) / Float(rows)
                // 아래 변(a→clew)에서 꼭대기로 좁아짐
                let l0 = a + (top - a) * v0, l1 = a + (top - a) * v1
                let e0 = clew + (top - clew) * v0, e1 = clew + (top - clew) * v1
                let m0 = (l0 + e0) / 2 + belly * (1 - v0) * 0.9, m1 = (l1 + e1) / 2 + belly * (1 - v1) * 0.9
                s2.quad(l0, m0, m1, l1, .zero, .zero, .zero, .zero)
                s2.quad(m0, e0, e1, m1, .zero, .zero, .zero, .zero)
            }
            return s2
        }
        let side = SIMD3<Float>(cos(tack), 0, sin(tack)) * (tack >= 0 ? -1 : 1)
        let main = sail(SIMD3<Float>(0, boomY + 0.05, mz), SIMD3<Float>(0, deckY + mastH * 0.95, mz - L * 0.02), boomEnd + SIMD3<Float>(0, 0.05, 0),
                        belly: side * L * 0.06)
        let jib = sail(bow + SIMD3<Float>(0, L * 0.02, -L * 0.03), headT - SIMD3<Float>(0, mastH * 0.18, -L * 0.01),
                       SIMD3<Float>(side.x * B * 0.9, deckY + L * 0.06, mz - L * 0.12), belly: side * L * 0.05)
        if let e = main.entity("yachtMain", sailM) { root.addChild(e) }
        if let e = jib.entity("yachtJib", sailM) { root.addChild(e) }
        // 돛 이음매 (가로 천 조각 선) — 실제 돛처럼
        var seams = Geo()
        let mainTop = SIMD3<Float>(0, deckY + mastH * 0.95, mz - L * 0.02), tackP = SIMD3<Float>(0, boomY + 0.05, mz)
        for k in 1..<6 {
            let v = Float(k) / 6
            let a2 = tackP + (mainTop - tackP) * v, b2 = (boomEnd + SIMD3<Float>(0, 0.05, 0)) + (mainTop - boomEnd) * v
            let m2 = (a2 + b2) / 2 + side * L * 0.06 * (1 - v) * 0.9
            seams.stroke(a2 + side * 0.01, m2 + side * 0.012, width: L * 0.002)
            seams.stroke(m2 + side * 0.012, b2 + side * 0.01, width: L * 0.002)
        }
        if let e = seams.entity("yachtSeams", seamM) { root.addChild(e) }
        // 케치: 고물 쪽에 작은 돛대와 돛 하나 더
        if ketch {
            let mzz = -L * 0.32, mh = mastH * 0.55
            let mm = ModelEntity(mesh: .generateCylinder(height: mh, radius: L * 0.005), materials: [rigM])
            mm.position = [0, sheer(0.18) + mh / 2, mzz]
            root.addChild(mm)
            let mb = SIMD3<Float>(sin(tack) * L * 0.2, sheer(0.18) + L * 0.1, mzz - cos(tack) * L * 0.2)
            let miz = sail(SIMD3<Float>(0, sheer(0.18) + L * 0.1, mzz), SIMD3<Float>(0, sheer(0.18) + mh * 0.95, mzz), mb, belly: side * L * 0.035)
            if let e = miz.entity("yachtMizzen", sailM) { root.addChild(e) }
            var r2 = Geo()
            r2.stroke(SIMD3<Float>(0, sheer(0.18) + L * 0.1, mzz), mb, width: L * 0.008)
            if let e = r2.entity("yachtMizBoom", rigM) { root.addChild(e) }
        }
        if line {
            let mt = SIMD3<Float>(0, deckY + mastH * 0.95, mz - L * 0.02)
            for (p, q) in [(SIMD3<Float>(0, boomY + 0.05, mz), mt), (mt, boomEnd), (bow, headT - SIMD3<Float>(0, mastH * 0.18, -L * 0.01))] {
                lines.stroke(p, q, width: L * 0.005)
            }
            if let e = lines.entity("yachtLines", Ink.line) { root.addChild(e) }
        }
        if night && !line {
            let top = ModelEntity(mesh: .generateSphere(radius: L * 0.018), materials: [UnlitMaterial(color: Tex.color([1, 0.97, 0.9]))])
            top.position = headT + SIMD3<Float>(0, L * 0.02, 0)
            root.addChild(top)
            for (x, c) in [(Float(-1), SIMD3<Float>(1, 0.15, 0.1)), (1, SIMD3<Float>(0.2, 1, 0.35))] {
                let l = ModelEntity(mesh: .generateSphere(radius: L * 0.014), materials: [UnlitMaterial(color: Tex.color(c))])
                l.position = [x * half(0.8), sheer(0.8) + L * 0.01, zAt(0.8)]
                root.addChild(l)
            }
            blinkers.append((top, 0))
        }
        return root
    }

    // MARK: 도시
    /// 도시 길 (옥상 30m 아래): 집(옥상) 둘레 블록을 감싸는 바둑판 길 — 집 가운데에서 가로·세로 축(ex, ez)으로 이만큼 떨어진 줄마다.
    /// 빌딩도 이 길(차도 + 보도)을 피해 세움 (RoomWorld 빌딩 고리) — 0.5.63 까지는 길이 아무 데나(18~140m) 나 빌딩을 뚫고 지나갔음
    static func cityRoads(R: Float) -> [Float] {
        let first = R + 26
        return [first, -first, first + 70, -(first + 70), first + 140, -(first + 140)]
    }
    static let roadHalf: Float = 7                                     // 차로 넷(한쪽 둘, 3.5m) — 가운데에서 끝까지
    static let walkW: Float = 4                                        // 보도 폭

    private func addCars<G: RandomNumberGenerator>(R: Float, floorY: Float, night: Bool, using g: inout G) {
        let y = floorY - 30
        let colors: [SIMD3<Float>] = [[0.72, 0.1, 0.1], [0.92, 0.92, 0.9], [0.12, 0.18, 0.34], [0.14, 0.14, 0.15], [0.62, 0.64, 0.66],
                                      [0.24, 0.34, 0.28], [0.95, 0.76, 0.12], [0.48, 0.5, 0.56]]
        // 길마다 가로(ex 따라)·세로(ez 따라) 한 줄씩: k 짝수 = ex 따라, 홀수 = ez 따라
        var offs: [Float] = []
        for o in Self.cityRoads(R: R) { offs += [o, o] }
        let len: Float = 360
        addRoads(offs, y: y, len: len, night: night, using: &g)
        for k in 0..<offs.count {
            let along = k % 2 == 0 ? ex : ez
            let side = k % 2 == 0 ? ez : ex
            let off = offs[k]
            let a = center + side * off - along * (len / 2) + SIMD3<Float>(0, y - center.y, 0)
            let n = abs(off) < R + 60 ? 4 : 3                                 // 가까운 길에 차가 조금 더
            for c in 0..<n {
                // 승용차·SUV·택시(노랑)·버스(가끔): 차체 + 유리창 둘레 + 바퀴 넷 + 앞 등·뒤 등 (밤엔 불빛이 또렷)
                let r = Float.random(in: 0...1, using: &g)
                let kind = r < 0.5 ? 0 : (r < 0.8 ? 1 : (r < 0.93 ? 2 : 3))
                let col = kind == 2 ? SIMD3<Float>(0.96, 0.78, 0.12) : (kind == 3 ? SIMD3<Float>(0.2, 0.42, 0.7) : colors[Int.random(in: 0..<colors.count, using: &g)])
                let car = makeCar(kind: kind, color: col, night: night)
                let fwd = Bool.random(using: &g)
                let dir = fwd ? along : -along
                // 오른쪽 통행: 가는 쪽 오른편 차로 둘 중 하나 (버스는 바깥 차로)
                let right = SIMD3<Float>(-dir.z, 0, dir.x)
                let laneO: Float = kind == 3 ? 5.25 : (Bool.random(using: &g) ? 1.75 : 5.25)
                let start = (fwd ? a : a + along * len) + right * laneO
                car.orientation = simd_quatf(angle: atan2(dir.x, dir.z), axis: [0, 1, 0])
                far.addChild(car)
                let s0 = (Float(c) * len / Float(n) + Float.random(in: 0...20, using: &g)).truncatingRemainder(dividingBy: max(1, len))
                // 처음 자리를 바로 둠: 움직임은 지금 방(과 대표 방) 세계에서만 돌아서, 옆방 세계의 차는 자리를 한 번도 못 받고
                // 만든 자리(저장 좌표 원점 = 집 안)에 남아 열린 문 너머로 거대하게 보였음 (들어가면 그제야 도로로 옮겨짐)
                car.position = start + dir * s0
                movers.append(Mover(e: car, a: start, d: dir, len: len, speed: kind == 3 ? 8 : Float.random(in: 9...15, using: &g),
                                    s: s0, bob: 0))
            }
        }
    }

    /// 길: 아스팔트 차도(한쪽 두 차로) + 연석(15cm 턱) + 보도블록 보도, 가운데 노란 겹선·차로 사이 흰 점선·끝 흰 실선,
    /// 교차로 앞 정지선·횡단보도(얼룩말 줄), 보도 위 가로수·가로등(밤엔 불빛). 교차로 안엔 차선을 긋지 않음
    private func addRoads<G: RandomNumberGenerator>(_ offs: [Float], y: Float, len: Float, night: Bool, using g: inout G) {
        var asphalt = Geo(), walk = Geo(), curb = Geo(), paint = Geo(), white = Geo(), lines = Geo()
        var poles = Geo(), lamps = Geo(), crowns = Geo(), trunks = Geo()
        let line = look == .line
        let half = Self.roadHalf, sw = Self.walkW
        let up = SIMD3<Float>(0, 1, 0)
        for k in 0..<offs.count {
            let along = k % 2 == 0 ? ex : ez
            let side = k % 2 == 0 ? ez : ex
            let c0 = center + side * offs[k] + SIMD3<Float>(0, y - center.y, 0)
            let lift: Float = k % 2 == 0 ? 0.03 : 0.05                      // 교차로에서 두 도로 면이 겹쳐 깜빡이지 않게
            let a = c0 - along * (len / 2)
            // 교차로 자리 (이 도로 따라 잰 거리): 직각으로 지나는 도로들
            let cross = offs.indices.filter { ($0 % 2) != (k % 2) }.map { offs[$0] }
            func inCross(_ s: Float, _ m: Float) -> Bool { cross.contains { abs($0 - s) < half + sw + m } }
            /// 길 따라 s0~s1, 옆으로 o0~o1 네모 (높이 dy). uv 는 길이·폭(m)/tile
            func rect(_ gg: inout Geo, _ s0: Float, _ s1: Float, _ o0: Float, _ o1: Float, _ dy: Float, tile: Float) {
                let u = up * (lift + dy)
                let p0 = a + along * (s0 + len / 2) + side * o0 + u, p1 = a + along * (s1 + len / 2) + side * o0 + u
                let p2 = a + along * (s1 + len / 2) + side * o1 + u, p3 = a + along * (s0 + len / 2) + side * o1 + u
                gg.quad(p0, p1, p2, p3, SIMD2<Float>(s0, o0) / tile, SIMD2<Float>(s1, o0) / tile, SIMD2<Float>(s1, o1) / tile, SIMD2<Float>(s0, o1) / tile)
            }
            rect(&asphalt, -len / 2, len / 2, -half, half, 0, tile: 8)
            // 보도: 교차로(직각 차도) 자리에선 끊김 — 보도 면 15cm 위, 차도 쪽 연석 옆면
            var s: Float = -len / 2
            var segs: [(Float, Float)] = []
            var cur: Float? = nil
            while s <= len / 2 {
                let blocked = cross.contains { abs($0 - s) < half }
                if blocked { if let c = cur { segs.append((c, s)); cur = nil } } else if cur == nil { cur = s }
                s += 0.5
            }
            if let c = cur { segs.append((c, len / 2)) }
            for (s0, s1) in segs {
                for sg: Float in [-1, 1] {
                    let o0 = sg * half, o1 = sg * (half + sw)
                    rect(&walk, s0, s1, min(o0, o1), max(o0, o1), 0.15, tile: 2)
                    // 연석 옆면 (차도 쪽)
                    let u0 = up * lift, u1 = up * (lift + 0.15)
                    let q0 = a + along * (s0 + len / 2) + side * o0, q1 = a + along * (s1 + len / 2) + side * o0
                    curb.quad(q0 + u0, q1 + u0, q1 + u1, q0 + u1, SIMD2<Float>(s0 / 2, 0), SIMD2<Float>(s1 / 2, 0), SIMD2<Float>(s1 / 2, 0.08), SIMD2<Float>(s0 / 2, 0.08))
                    if line { lines.stroke(q0 + u1, q1 + u1, width: 0.12) }
                    // 가로수(14m마다)·가로등(28m마다, 나무 사이) — 차도에서 1m 안쪽 보도 위, 교차로 모퉁이 6m 는 비움
                    var t = s0 + 6
                    var n = 0
                    while t < s1 - 6 {
                        let base = a + along * (t + len / 2) + side * (sg * (half + 1)) + up * (lift + 0.15)
                        if n % 2 == 0 {
                            let h = Float.random(in: 4.5...6.5, using: &g)
                            trunks.box(base: base, w: 0.25, d: 0.25, h: h * 0.55, yaw: 0, tile: 1)
                            crowns.band(center: base, radii: [0.01, h * 0.28, h * 0.36, h * 0.3, 0.01], ys: [h * 0.98, h * 0.88, h * 0.65, h * 0.45, h * 0.42],
                                        vs: [0, 0.3, 0.55, 0.8, 1], segments: 9, tile: 1.6)
                        } else {
                            poles.box(base: base, w: 0.16, d: 0.16, h: 7, yaw: 0, tile: 1)
                            // 차도 쪽으로 뻗은 팔 + 등
                            let arm = base + up * 7 - side * sg * 1.2
                            poles.box(base: base + up * 6.9 - side * sg * 0.6, w: 0.1, d: 1.2, h: 0.1, yaw: atan2(side.x, side.z), tile: 1)
                            lamps.box(base: arm - up * 0.18, w: 0.5, d: 0.5, h: 0.18, yaw: 0, tile: 1)
                        }
                        n += 1
                        t += 14
                    }
                }
            }
            // 차선 (교차로 안·횡단보도 자리 빼고): 노란 겹선, 차로 사이 흰 점선(3m 칠·5m 빔), 끝 흰 실선
            s = -len / 2
            while s < len / 2 {
                let s1 = min(len / 2, s + 1)
                if !inCross(s, 3.5) && !inCross(s1, 3.5) {
                    for (o, w, dash) in [(Float(-0.15), Float(0.12), false), (0.15, 0.12, false), (-3.5, 0.12, true), (3.5, 0.12, true),
                                         (-half + 0.3, 0.15, false), (half - 0.3, 0.15, false)] {
                        if dash && (s + len).truncatingRemainder(dividingBy: 8) >= 3 { continue }
                        if line { if abs(o) < 0.2 { rect(&lines, s, s1, o - w / 2, o + w / 2, 0.012, tile: 1) }; continue }
                        if abs(o) < 0.2 { rect(&paint, s, s1, o - w / 2, o + w / 2, 0.012, tile: 1) } else { rect(&white, s, s1, o - w / 2, o + w / 2, 0.012, tile: 1) }
                    }
                }
                s = s1
            }
            // 교차로마다 이 길 쪽 두 횡단보도(얼룩말 줄 0.5m 칠·0.5m 빔, 폭 3m) + 정지선
            if !line {
                for cs in cross where abs(cs) < len / 2 - 10 {
                    for dirS: Float in [-1, 1] {
                        let z0 = cs + dirS * (half + sw + 0.3)                     // 직각 길 보도 앞
                        let z1 = z0 + dirS * 3
                        var o = -half + 0.5
                        while o < half - 0.5 {
                            rect(&white, min(z0, z1), max(z0, z1), o, o + 0.5, 0.014, tile: 1)
                            o += 1
                        }
                        let st = z1 + dirS * 1.2                                    // 정지선 (교차로로 들어오는 쪽 차로만 — 오른쪽 통행)
                        let d = along * -dirS
                        let rs: Float = simd_dot(SIMD3<Float>(-d.z, 0, d.x), side) > 0 ? 1 : -1
                        let o0: Float = rs > 0 ? 0.3 : -half + 0.3, o1: Float = rs > 0 ? half - 0.3 : -0.3
                        rect(&white, min(st, st + dirS * 0.4), max(st, st + dirS * 0.4), o0, o1, 0.014, tile: 1)
                    }
                }
            }
        }
        let dk: Float = night ? 0.45 : 1
        let am: RealityKit.Material = line ? Ink.paper(1) : Tex.unlit("asphalt", tint: SIMD3<Float>(repeating: 0.95 * dk), folder: "tex", sampler: Tex.tiling)
        let wm: RealityKit.Material = line ? Ink.paper(0) : Tex.unlit("sidewalk", tint: SIMD3<Float>(repeating: 0.95 * dk), folder: "tex", sampler: Tex.tiling)
        let cm: RealityKit.Material = line ? Ink.paper(0) : Tex.unlit("concrete", tint: SIMD3<Float>(repeating: 0.7 * dk), folder: "tex", sampler: Tex.tiling)
        if let e = asphalt.entity("cityRoads", am) { far.addChild(e) }
        if let e = walk.entity("citySidewalks", wm) { far.addChild(e) }
        if let e = curb.entity("cityCurbs", cm) { far.addChild(e) }
        if !line, let e = paint.entity("cityRoadPaint", UnlitMaterial(color: Tex.color(SIMD3<Float>(0.9, 0.74, 0.22) * dk))) { far.addChild(e) }
        if !line, let e = white.entity("cityRoadEdge", UnlitMaterial(color: Tex.color(SIMD3<Float>(0.86, 0.86, 0.84) * dk))) { far.addChild(e) }
        if line, let e = lines.entity("cityRoadLines", Ink.line) { far.addChild(e) }
        let poleM: RealityKit.Material = line ? Ink.line : UnlitMaterial(color: Tex.color(SIMD3<Float>(0.3, 0.31, 0.33) * dk))
        if let e = poles.entity("cityPoles", poleM) { far.addChild(e) }
        if let e = lamps.entity("cityLamps", line ? Ink.paper(0) : UnlitMaterial(color: Tex.color(night ? [1, 0.86, 0.6] : [0.82, 0.82, 0.8]))) { far.addChild(e) }
        if let e = trunks.entity("cityTreeTrunks", line ? Ink.line : Tex.unlit("bark", tint: SIMD3<Float>(repeating: 0.7 * dk), folder: "tex", sampler: Tex.tiling)) { far.addChild(e) }
        if let e = crowns.entity("cityTreeCrowns", line ? Ink.paper(0) : Tex.unlit("moss", tint: SIMD3<Float>(0.75, 0.9, 0.7) * dk, folder: "tex", sampler: Tex.tiling)) { far.addChild(e) }
    }

    private func makeCar(kind: Int, color: SIMD3<Float>, night: Bool) -> Entity {
        let car = Entity()
        let line = look == .line
        let specs: [(Float, Float, Float, Float)] = [(4.5, 1.8, 0.75, 0.62), (4.7, 1.9, 0.95, 0.75), (4.6, 1.8, 0.75, 0.6), (11, 2.5, 2.2, 0.75)]
        let (L, W, H, cab) = specs[kind]
        let dim: Float = night ? 0.35 : 1
        let bodyM = line ? Ink.paper(0) : UnlitMaterial(color: Tex.color(color * dim))
        let glassM = line ? Ink.line : UnlitMaterial(color: Tex.color(night ? [0.08, 0.09, 0.12] : [0.24, 0.3, 0.38]))
        let tireM = line ? Ink.line : UnlitMaterial(color: Tex.color([0.06, 0.06, 0.06]))
        let body = ModelEntity(mesh: .generateBox(width: W, height: H, depth: L, cornerRadius: min(0.3, H * 0.3)), materials: [bodyM])
        body.position = [0, 0.35 + H / 2, 0]
        car.addChild(body)
        if kind == 3 {
            // 버스: 옆 창 띠
            let win = ModelEntity(mesh: .generateBox(width: W * 1.01, height: H * 0.38, depth: L * 0.86), materials: [glassM])
            win.position = [0, 0.35 + H * 0.66, -0.2]
            car.addChild(win)
        } else {
            // 지붕(유리창 둘레): 앞뒤가 비스듬한 작은 상자 + 유리 띠
            let cl = L * 0.5
            let roof = ModelEntity(mesh: .generateBox(width: W * 0.86, height: cab * 0.5, depth: cl * 0.7, cornerRadius: 0.12), materials: [bodyM])
            roof.position = [0, 0.35 + H + cab * 0.75, -L * 0.06]
            car.addChild(roof)
            let gl = ModelEntity(mesh: .generateBox(width: W * 0.88, height: cab * 0.55, depth: cl, cornerRadius: 0.15), materials: [glassM])
            gl.position = [0, 0.35 + H + cab * 0.28, -L * 0.06]
            car.addChild(gl)
            if kind == 2 {
                let sign = ModelEntity(mesh: .generateBox(width: 0.5, height: 0.16, depth: 0.2), materials: [line ? Ink.paper(0) : UnlitMaterial(color: Tex.color(night ? [1, 0.9, 0.5] : [0.95, 0.95, 0.9]))])
                sign.position = [0, 0.35 + H + cab + 0.08, -L * 0.06]
                car.addChild(sign)
            }
        }
        for zx in [(L * 0.32, Float(1)), (L * 0.32, -1), (-L * 0.32, 1), (-L * 0.32, -1)] {
            let wh = ModelEntity(mesh: .generateCylinder(height: 0.22, radius: kind == 3 ? 0.5 : 0.34), materials: [tireM])
            wh.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            wh.position = [zx.1 * (W / 2 - 0.08), kind == 3 ? 0.5 : 0.34, zx.0]
            car.addChild(wh)
        }
        let headM = line ? Ink.line : UnlitMaterial(color: Tex.color(night ? [1, 0.95, 0.8] : [0.9, 0.9, 0.86]))
        let tailM = line ? Ink.line : UnlitMaterial(color: Tex.color(night ? [1, 0.12, 0.08] : [0.6, 0.1, 0.08]))
        for x: Float in [-1, 1] {
            let h = ModelEntity(mesh: .generateBox(width: 0.32, height: 0.14, depth: 0.06, cornerRadius: 0.04), materials: [headM])
            h.position = [x * (W / 2 - 0.3), 0.35 + H * 0.65, L / 2 + 0.01]
            car.addChild(h)
            let tl = ModelEntity(mesh: .generateBox(width: 0.3, height: 0.12, depth: 0.06, cornerRadius: 0.03), materials: [tailM])
            tl.position = [x * (W / 2 - 0.3), 0.35 + H * 0.7, -L / 2 - 0.01]
            car.addChild(tl)
            if night && !line {
                // 밤: 앞 등 불빛 번짐
                let gl = ModelEntity(mesh: .generateSphere(radius: 0.3), materials: [UnlitMaterial(color: Tex.color([1, 0.95, 0.82]))])
                gl.scale = [1, 0.6, 0.4]
                gl.position = [x * (W / 2 - 0.3), 0.35 + H * 0.65, L / 2 + 0.08]
                car.addChild(gl)
            }
        }
        return car
    }

    /// 여객기 (앞 = +z): 둥근 몸통 + 뒤로 젖힌 날개·엔진 둘 + 꼬리 날개. 날개 끝 빨강(왼)·초록(오른) 등, 깜빡이는 흰 섬광등
    private func addPlane<G: RandomNumberGenerator>(floorY: Float, using g: inout G) {
        let p = Entity()
        let line = look == .line
        let skin = line ? Ink.paper(0) : solid([0.9, 0.91, 0.93])
        let dark = line ? Ink.line : solid([0.3, 0.32, 0.36])
        var body = Geo(), wings = Geo(), lines = Geo()
        body.trunk(from: SIMD3<Float>(0, 0, -18), to: SIMD3<Float>(0, 0.3, 14), r0: 0.9, r1: 2.0, sides: 12, segs: 2)      // 꼬리 쪽은 가늘게
        body.trunk(from: SIMD3<Float>(0, 0.3, 14), to: SIMD3<Float>(0, 0.1, 19), r0: 2.0, r1: 0.4, sides: 12, segs: 3)    // 둥근 기수
        for sx: Float in [-1, 1] {
            // 주날개: 뿌리 넓고 끝 좁게, 뒤로 젖힘
            wings.quad(SIMD3<Float>(sx * 1.6, -0.6, 4), SIMD3<Float>(sx * 17, 0.6, -6), SIMD3<Float>(sx * 17, 0.6, -8), SIMD3<Float>(sx * 1.6, -0.6, -2.5), .zero, .zero, .zero, .zero)
            // 꼬리 수평 날개
            wings.quad(SIMD3<Float>(sx * 0.6, 0.6, -13), SIMD3<Float>(sx * 6, 0.9, -17.5), SIMD3<Float>(sx * 6, 0.9, -18.8), SIMD3<Float>(sx * 0.6, 0.6, -17.5), .zero, .zero, .zero, .zero)
            body.trunk(from: SIMD3<Float>(sx * 6, -1.6, 4.2), to: SIMD3<Float>(sx * 6, -1.6, 0.4), r0: 1.0, r1: 0.85, sides: 10, segs: 1)   // 엔진
            if line {
                lines.stroke(SIMD3<Float>(sx * 1.6, -0.6, 4), SIMD3<Float>(sx * 17, 0.6, -6), width: 0.25)
                lines.stroke(SIMD3<Float>(sx * 17, 0.6, -6), SIMD3<Float>(sx * 17, 0.6, -8), width: 0.25)
                lines.stroke(SIMD3<Float>(sx * 17, 0.6, -8), SIMD3<Float>(sx * 1.6, -0.6, -2.5), width: 0.25)
            }
        }
        wings.quad(SIMD3<Float>(0, 1.5, -12.5), SIMD3<Float>(0, 7.5, -17.5), SIMD3<Float>(0, 7.5, -19.3), SIMD3<Float>(0, 1.5, -18), .zero, .zero, .zero, .zero)    // 수직 꼬리
        if let e = body.entity("planeBody", skin) { p.addChild(e) }
        if let e = wings.entity("planeWings", line ? Ink.paper(0) : solid([0.82, 0.84, 0.87])) { p.addChild(e) }
        if line, let e = lines.entity("planeLines", Ink.line) { p.addChild(e) }
        let win = ModelEntity(mesh: .generateBox(width: 4.05, height: 0.3, depth: 22), materials: [dark])
        win.position = [0, 0.6, -1]
        p.addChild(win)
        let red = ModelEntity(mesh: .generateSphere(radius: 0.5), materials: [solid([1, 0.2, 0.15])])
        let green = ModelEntity(mesh: .generateSphere(radius: 0.5), materials: [solid([0.2, 1, 0.35])])
        let white = ModelEntity(mesh: .generateSphere(radius: 0.6), materials: [solid([1, 1, 1])])
        red.position = [-17, 0.6, -7]; green.position = [17, 0.6, -7]; white.position = [0, 7.6, -18.8]
        p.addChild(red); p.addChild(green); p.addChild(white)
        blinkers.append((white, 1.3))
        // 실제 크기(38m)로 멀리(1.4km 길) 날리면 하늘 공(300m)·달(190m) 바깥으로 나가 달에 가리고 잘려 보였음 →
        // 작게 줄여(약 5m) 하늘 안쪽(가장 멀어도 175m)으로만 지나가게. 보이는 크기·빠르기는 1km 남짓 위를 지나는 여객기쯤
        p.scale = SIMD3<Float>(repeating: 0.14)
        p.isEnabled = false
        far.addChild(p)
        plane = p
        planeFloor = floorY
        planeWait = Float.random(in: 6...20, using: &g)
    }

    /// 비행기 한 번 지나가기: 방 위 아무 방향으로, 높이 105~125m, 옆으로 20~50m 비껴서. 지나갈 때 엔진 소리 (비행기 쪽에서)
    private func startPlanePass() {
        guard let p = plane else { return }
        let a = Float.random(in: 0...(2 * .pi))
        let dir = SIMD3<Float>(cos(a), 0, sin(a))
        let alt = Float.random(in: 105...125), off = Float.random(in: 20...50) * (Bool.random() ? 1 : -1)
        let half = sqrt(max(400, 175 * 175 - alt * alt - off * off))
        planeLen = half * 2
        planeA = SIMD3<Float>(center.x, planeFloor + alt, center.z) - dir * half + SIMD3<Float>(-dir.z, 0, dir.x) * off
        planeDir = dir
        planeS = 0
        planeSound = nil
        planeSoundAt = max(0, half - 7 * planeSpeed)          // 소리(약 14초)의 가장 큰 곳이 가장 가까이 올 때와 맞게
        p.orientation = simd_quatf(angle: atan2(dir.x, dir.z), axis: [0, 1, 0])
        p.position = planeA
        p.isEnabled = true
    }

    private func tickPlane(_ dt: Float) {
        guard let p = plane else { return }
        if !p.isEnabled {
            planeWait -= dt
            if planeWait <= 0 { startPlanePass() }
            return
        }
        planeS += planeSpeed * dt
        p.position = planeA + planeDir * planeS
        // 소리는 비행기 방향 12m 앞에 둔 소리 자리에서 (실제 거리로 두면 거의 안 들림) — 비행기를 따라 움직여 방향이 맞음
        let toward = simd_normalize(p.position - center) * 12
        if planeSound == nil && planeS >= planeSoundAt {
            planeSound = Sfx.play(Bool.random() ? "plane_pass" : "plane_pass2", in: near, at: center + toward, gain: -3, life: 20, rolloff: 0.5)
        }
        planeSound?.position = center + toward
        if planeS > planeLen {
            p.isEnabled = false
            planeWait = Float.random(in: 40...90)
        }
    }

    // MARK: 연기·불·낙엽·안개
    private func smoke(size: Float, rate: Float, dark: Float) -> ParticleEmitterComponent {
        var pe = ParticleEmitterComponent()
        pe.mainEmitter.image = Tex.particle("smoke_puff")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
        pe.emitterShape = .sphere
        pe.emitterShapeSize = SIMD3<Float>(repeating: size * 0.3)
        pe.birthDirection = .world
        pe.emissionDirection = [0.15, 1, 0.05]
        pe.speed = 0.7
        pe.speedVariation = 0.25
        pe.mainEmitter.birthRate = rate
        pe.mainEmitter.lifeSpan = 9
        pe.mainEmitter.size = size
        pe.mainEmitter.sizeMultiplierAtEndOfLifespan = 3.5
        pe.mainEmitter.noiseStrength = 0.15
        pe.mainEmitter.noiseScale = 2
        pe.mainEmitter.color = .constant(.single(pcolor(SIMD3<Float>(repeating: dark), 0.35)))
        pe.mainEmitter.opacityCurve = .gradualFadeInOut
        return pe
    }

    private func addChimneys<G: RandomNumberGenerator>(R: Float, floorY: Float, using g: inout G) {
        for _ in 0..<3 {
            for _ in 0..<6 {
                let p = ring(R + Float.random(in: 35...90, using: &g), Float.random(in: 0...(2 * .pi), using: &g))
                if free(p, 4) { emitter(smoke(size: 1.2, rate: 2.5, dark: 0.82), at: p + SIMD3<Float>(0, floorY - p.y + 6, 0), into: far); break }
            }
        }
    }

    private func addCampfire<G: RandomNumberGenerator>(R: Float, floorY: Float, night: Bool, using g: inout G) {
        for _ in 0..<8 {
            let p = ring(R + Float.random(in: 5...10, using: &g), Float.random(in: 0...(2 * .pi), using: &g))
            guard free(p, 1.5) else { continue }
            let base = SIMD3<Float>(p.x, floorY, p.z)
            fireSpot = base
            var fire = ParticleEmitterComponent()
            fire.mainEmitter.image = Tex.particle("smoke_puff")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
            fire.emitterShape = .sphere
            fire.emitterShapeSize = [0.35, 0.1, 0.35]
            fire.birthDirection = .world
            fire.emissionDirection = [0, 1, 0]
            fire.speed = 0.6
            fire.speedVariation = 0.3
            fire.mainEmitter.birthRate = 70
            fire.mainEmitter.lifeSpan = 0.9
            fire.mainEmitter.size = 0.16
            fire.mainEmitter.sizeMultiplierAtEndOfLifespan = 0.2
            fire.mainEmitter.color = .evolving(start: .single(pcolor([1, 0.8, 0.35])), end: .single(pcolor([0.9, 0.25, 0.05])))
            fire.mainEmitter.blendMode = look == .line ? .alpha : .additive
            fire.mainEmitter.opacityCurve = .quickFadeInOut
            emitter(fire, at: base + SIMD3<Float>(0, 0.15, 0), into: far)
            // 연기는 그림 판 (입자는 뒤의 숲 띠가 나중에 그려지며 덮어 깨져 보였음)
            let pl = SmokePlume(at: base + SIMD3<Float>(0, 0.7, 0), size: 0.3, height: 4, alpha: 0.3,
                                color: night ? [0.5, 0.5, 0.52] : [0.82, 0.82, 0.84], look: look, sortGroup: sortGroup)
            far.addChild(pl.root)
            plumes.append(pl)
            // 둘레 돌
            var stones = Geo()
            var rg = SeededRNG(seed: 99)
            for k in 0..<9 {
                let a = Float(k) / 9 * 2 * .pi
                stones.rock(at: base + SIMD3<Float>(cos(a) * 0.55, 0, sin(a) * 0.55), size: 0.13, using: &rg)
            }
            // 선 그림: 흰 돌 + 같은 펜 굵기 외곽선 (예전엔 검게 칠한 덩어리)
            if let e = stones.entity("stones", look == .line ? Ink.paper(1) : solid([0.42, 0.4, 0.38])) { far.addChild(e) }
            if look == .line, let h = stones.inkHull("stonesInk", width: { p in Geo.penWidth(at: simd_distance(p, self.center + SIMD3<Float>(0, 1.5, 0))) }) { far.addChild(h) }
            return
        }
    }

    private func addLeaves<G: RandomNumberGenerator>(R: Float, floorY: Float, tint: SIMD3<Float>, using g: inout G) {
        var placed = 0
        for _ in 0..<20 where placed < 5 {
            let p = ring(R + Float.random(in: 4...12, using: &g), Float.random(in: 0...(2 * .pi), using: &g))
            guard free(p, 3.2) else { continue }
            var pe = ParticleEmitterComponent()
            pe.mainEmitter.image = Tex.particle("leaf_bit")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
            pe.emitterShape = .box
            pe.emitterShapeSize = [5, 0.5, 5]
            pe.birthLocation = .volume
            pe.birthDirection = .world
            pe.emissionDirection = [0.3, -1, 0.1]
            pe.speed = 0.5
            pe.speedVariation = 0.2
            pe.mainEmitter.birthRate = 4
            pe.mainEmitter.lifeSpan = 14
            pe.mainEmitter.size = 0.05
            pe.mainEmitter.sizeVariation = 0.015
            pe.mainEmitter.angularSpeed = 2
            pe.mainEmitter.angularSpeedVariation = 1.5
            pe.mainEmitter.noiseStrength = 0.4
            pe.mainEmitter.noiseScale = 1.5
            pe.mainEmitter.color = .constant(.random(a: pcolor(SIMD3<Float>(0.72, 0.5, 0.18) * tint), b: pcolor(SIMD3<Float>(0.5, 0.6, 0.2) * tint)))
            pe.mainEmitter.opacityCurve = .gradualFadeInOut
            emitter(pe, at: SIMD3<Float>(p.x, floorY + 8, p.z), into: far)
            placed += 1
        }
    }

    private func addMist<G: RandomNumberGenerator>(R: Float, floorY: Float, using g: inout G) {
        for _ in 0..<4 {
            let p = ring(R + Float.random(in: 25...70, using: &g), Float.random(in: 0...(2 * .pi), using: &g))
            guard free(p, 12) else { continue }
            var pe = ParticleEmitterComponent()
            pe.mainEmitter.image = Tex.particle("smoke_puff")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
            pe.emitterShape = .box
            pe.emitterShapeSize = [24, 2, 24]
            pe.birthLocation = .volume
            pe.speed = 0.25
            pe.speedVariation = 0.15
            pe.mainEmitter.birthRate = 3
            pe.mainEmitter.lifeSpan = 16
            pe.mainEmitter.size = 5
            pe.mainEmitter.sizeMultiplierAtEndOfLifespan = 1.6
            // 선 그림: 흰 종이 위 옅은 회색 안개 (빛을 더하는 방식이면 흰 바탕에서 안 보임)
            pe.mainEmitter.color = .constant(.single(look == .line ? UIColor(white: 0.55, alpha: 0.1) : pcolor([0.95, 0.96, 0.98], 0.18)))
            if look == .line { pe.mainEmitter.blendMode = .alpha }
            pe.mainEmitter.opacityCurve = .gradualFadeInOut
            emitter(pe, at: SIMD3<Float>(p.x, floorY + 1.5, p.z), into: far)
        }
    }

    // MARK: 카페
    /// 창이 아닌 벽: 선반(컵·병·유리병)과 메뉴판, 천장엔 짧은 펜던트 조명, 컵 하나엔 김
    private func addCafe<G: RandomNumberGenerator>(_ segs: [WallSeg], floorY: Float, ceilY: Float, night: Bool, using g: inout G) {
        let top = ceilY - floorY
        var doorEnds: [SIMD2<Float>] = []
        for ds in L.doors {
            for r in [ds.roomA, ds.roomB] where segs.first?.room == r {
                let (a, b, _) = ds.edge(for: r)
                doorEnds += [a, b]
            }
        }
        // 쓸 벽: 창이 아니고 1.3m 넘는 벽, 긴 것부터
        var walls = segs.filter { !$0.window && simd_distance($0.a, $0.b) > 1.3 }.sorted { simd_distance($0.a, $0.b) > simd_distance($1.a, $1.b) }
        func p3(_ p: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { let f = L.flat(p); return SIMD3<Float>(f.x, floorY + y, f.y) }
        func span(_ s: WallSeg) -> (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)? {
            // 문 끝에서 40cm 떨어지고, 벽 앞 60cm 안에 가구가 없는 가장 긴 구간
            let len = simd_distance(s.a, s.b), dir = (s.b - s.a) / len
            guard let bb = clearRun(s, doorEnds: doorEnds, depth: 0.6, minLen: 0.9) else { return nil }
            return (s.a + dir * bb.0, s.a + dir * bb.1, dir)
        }
        let wood = look == .line ? Ink.paper(0) : Tex.unlit("planks", tint: [0.9, 0.82, 0.74], folder: "tex", sampler: Tex.tiling)
        var lines = Geo()
        func paper(_ c: SIMD3<Float>) -> UnlitMaterial { look == .line ? Ink.paper(0) : UnlitMaterial(color: Tex.color(c)) }
        // 벽 아래쪽 나무 판벽(징두리) + 위 끝 몰딩: 붉은 벽돌 위아래로 나뉘어 아늑한 카페 벽
        var wain = Geo(), rail = Geo()
        for sg in segs {
            let a2 = L.flat(sg.a), b2 = L.flat(sg.b)
            let len = simd_distance(a2, b2)
            guard len > 0.1 else { continue }
            let nw = L.flat(sg.n) - L.flat(.zero)
            let n3 = SIMD3<Float>(nw.x, 0, nw.y)
            let h: Float = sg.window ? min(0.84, RoomWorld.windowBand(place: "cafe", top: top).0 - 0.01) : 0.9      // 통창 아래는 창턱 높이까지만
            let a = SIMD3<Float>(a2.x, floorY, a2.y) + n3 * 0.012, b = SIMD3<Float>(b2.x, floorY, b2.y) + n3 * 0.012
            wain.face(a, b, toward: n3, y0: 0, y1: h, u0: 0, u1: len / 1.2, v0: 0, v1: h / 1.2)
            rail.face(a + n3 * 0.012, b + n3 * 0.012, toward: n3, y0: h - 0.02, y1: h + 0.035, u0: 0, u1: len / 0.8, v0: 0, v1: 0.05)
            if look == .line {
                lines.stroke(a + n3 * 0.03 + SIMD3<Float>(0, h + 0.035, 0), b + n3 * 0.03 + SIMD3<Float>(0, h + 0.035, 0), width: 0.01)
            }
        }
        if let e = wain.entity("wainscot", look == .line ? Ink.paper(1) : Tex.unlit("planks_dark", tint: [0.85, 0.72, 0.6], folder: "tex", sampler: Tex.tiling)) { near.addChild(e) }
        // 몰딩: 징두리 위 끝을 덮는 짙은 나무 띠 (예전엔 밝은 나무색 얇은 띠라 벽에 흰 줄처럼 보였음)
        let railM: RealityKit.Material = look == .line ? Ink.paper(1) : Tex.unlit("planks_dark", tint: [0.62, 0.48, 0.36], folder: "tex", sampler: Tex.tiling)
        if let e = rail.entity("rail", railM) { near.addChild(e) }
        // 메뉴판 (가장 긴 벽 가운데)
        if let s = walls.first, let sp = span(s), top > 2.1 {
            let (a, b, dir) = sp
            walls.removeFirst()
            let mid = (a + b) / 2
            let w = min(1.0, simd_distance(a, b) - 0.2), h = min(1.15, top - 1.25)
            decorCells.formUnion(frontCells(s, mid: mid, width: w, depth: 0.6))
            let n = s.n
            let c = p3(mid + n * 0.04, 1.15 + h / 2)                 // 칠판 면은 나무 틀 앞면(3.7cm)보다 앞에 (예전엔 틀 앞면이 칠판을 덮어 나무 판만 보였음), 틀 뒷면은 벽에서 7mm
            let n3 = SIMD3<Float>((L.flat(n) - L.flat(.zero)).x, 0, (L.flat(n) - L.flat(.zero)).y)
            let r3 = SIMD3<Float>((L.flat(dir) - L.flat(.zero)).x, 0, (L.flat(dir) - L.flat(.zero)).y)
            var board = Geo()
            let hw = r3 * (w / 2), hh = SIMD3<Float>(0, h / 2, 0)
            board.quad(c - hw - hh, c + hw - hh, c + hw + hh, c - hw + hh, SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
            // 칠판 그림 (선 그림이면 윤곽선 그림 menu_board_ln, 흑백이면 색을 뺀 그림 — Tex 가 표시 방식대로 읽음)
            let bm: UnlitMaterial = {
                var m = UnlitMaterial(color: look == .line ? .white : Tex.color([0.12, 0.14, 0.13]))
                if let t = Tex.get("menu_board") { var p = MaterialParameters.Texture(t); p.sampler = Tex.clamp; m.color = .init(tint: .white, texture: p) }
                return m
            }()
            if let e = board.entity("menu", bm) { near.addChild(e) }
            let frame = ModelEntity(mesh: .generateBox(width: w + 0.08, height: h + 0.08, depth: 0.03), materials: [wood])
            frame.position = c - n3 * 0.018                        // 틀: 벽에서 0.3~3.3cm
            frame.orientation = simd_quatf(angle: atan2(n3.x, n3.z), axis: [0, 1, 0])
            near.addChild(frame)
            if look == .line {
                let fw = r3 * (w / 2 + 0.04), fh = SIMD3<Float>(0, h / 2 + 0.04, 0), o = c + n3 * 0.01
                for (p, q) in [(o - fw - fh, o + fw - fh), (o + fw - fh, o + fw + fh), (o + fw + fh, o - fw + fh), (o - fw + fh, o - fw - fh)] {
                    lines.stroke(p, q, width: 0.012)
                }
            }
            // 메뉴판 아래 바 카운터 (깊이 42cm): 나무 앞판·대리석 상판, 에스프레소 머신·그라인더·케이크 진열
            let cw = min(2.4, simd_distance(a, b) - 0.2)
            if cw >= 1.2 {
                let yaw = atan2(n3.x, n3.z)
                let rot = simd_quatf(angle: yaw, axis: [0, 1, 0])
                let base = p3(mid, 0) + n3 * 0.218                  // 뒷면을 벽에서 8mm 띄움
                decorCells.formUnion(frontCells(s, mid: mid, width: cw + 0.2, depth: 0.9))
                func box(_ w: Float, _ h: Float, _ d: Float, _ at: SIMD3<Float>, _ m: RealityKit.Material, outline: Bool = true) {
                    let e = ModelEntity(mesh: .generateBox(width: w, height: h, depth: d), materials: [m])
                    e.position = at
                    e.orientation = rot
                    near.addChild(e)
                    if look == .line && outline {
                        lines.boxOutline(base: at - SIMD3<Float>(0, h / 2, 0), w: w, d: d, h: h, yaw: yaw, width: 0.008)
                    }
                }
                func cyl(_ r: Float, _ h: Float, _ at: SIMD3<Float>, _ m: RealityKit.Material) {
                    let e = ModelEntity(mesh: .generateCylinder(height: h, radius: r), materials: [m])
                    e.position = at
                    inkOut(e)
                    near.addChild(e)
                }
                let front = look == .line ? Ink.paper(1) : Tex.unlit("planks_dark", tint: [0.8, 0.66, 0.54], folder: "tex", sampler: Tex.tiling)
                box(cw, 0.93, 0.42, base + SIMD3<Float>(0, 0.465, 0), front)
                box(cw + 0.06, 0.04, 0.48, base + SIMD3<Float>(0, 0.95, 0.0) + n3 * 0.02, look == .line ? Ink.paper(0) : Tex.unlit("marble", tint: [0.95, 0.93, 0.9], folder: "tex", sampler: Tex.tiling))
                let topY: Float = 0.97
                // 에스프레소 머신 (스테인리스 몸통, 그룹 헤드 두 개, 포터필터 손잡이, 위에 잔)
                let mPos = base + r3 * (-cw / 4) + SIMD3<Float>(0, topY, 0) - n3 * 0.02
                let steel = paper([0.74, 0.76, 0.79]), darkM = paper([0.12, 0.12, 0.13]), cupW = paper([0.96, 0.95, 0.92])
                box(0.56, 0.36, 0.34, mPos + SIMD3<Float>(0, 0.18, 0), steel)
                box(0.56, 0.03, 0.34, mPos + SIMD3<Float>(0, 0.375, 0), darkM)
                box(0.5, 0.025, 0.12, mPos + SIMD3<Float>(0, 0.0125, 0) + n3 * 0.2, darkM)
                for k: Float in [-0.13, 0.13] {
                    cyl(0.036, 0.05, mPos + r3 * k + n3 * 0.19 + SIMD3<Float>(0, 0.14, 0), darkM)
                    box(0.022, 0.022, 0.13, mPos + r3 * k + n3 * 0.29 + SIMD3<Float>(0, 0.12, 0), darkM, outline: false)
                    cyl(0.03, 0.055, mPos + r3 * k + n3 * 0.2 + SIMD3<Float>(0, 0.053, 0), cupW)
                }
                for k in 0..<3 { cyl(0.035, 0.06, mPos + r3 * (Float(k) * 0.08 - 0.08) + SIMD3<Float>(0, 0.42, 0), cupW) }
                let wand = ModelEntity(mesh: .generateCylinder(height: 0.16, radius: 0.006), materials: [steel])
                wand.position = mPos + r3 * 0.31 + n3 * 0.17 + SIMD3<Float>(0, 0.13, 0)
                wand.orientation = simd_quatf(angle: 0.25, axis: simd_normalize(r3))
                near.addChild(wand)
                cafeSpot = mPos + r3 * 0.31 + n3 * 0.19 + SIMD3<Float>(0, 0.05, 0)
                var pe = ParticleEmitterComponent()
                pe.emitterShape = .point
                pe.birthDirection = .world
                pe.emissionDirection = [0, 1, 0]
                pe.speed = 0.25
                pe.speedVariation = 0.1
                pe.mainEmitter.birthRate = 60                                     // 작고 옅은 김을 많이 (큰 동그라미가 겹쳐 보이지 않게)
                pe.mainEmitter.lifeSpan = 1.4
                pe.mainEmitter.lifeSpanVariation = 0.4
                pe.mainEmitter.size = 0.01
                pe.mainEmitter.sizeMultiplierAtEndOfLifespan = 5
                pe.mainEmitter.noiseStrength = 0.06
                pe.mainEmitter.noiseScale = 3
                pe.mainEmitter.blendMode = .alpha
                pe.mainEmitter.color = .constant(.single(pcolor([1, 1, 1], 0.15)))
                pe.mainEmitter.opacityCurve = .gradualFadeInOut
                if let puff = Tex.particle("smoke_puff") { pe.mainEmitter.image = puff }
                pe.isEmitting = false
                let se = Entity()
                se.components.set(pe)
                se.position = cafeSpot ?? mPos
                se.components.set(ModelSortGroupComponent(group: sortGroup, order: 18))
                near.addChild(se)
                cafeSteam = se
                // 그라인더 (원두 통)
                let gPos = mPos + r3 * 0.42
                box(0.16, 0.3, 0.2, gPos + SIMD3<Float>(0, 0.15, 0), darkM)
                cyl(0.07, 0.13, gPos + SIMD3<Float>(0, 0.365, 0), paper([0.36, 0.22, 0.12]))
                // 케이크 진열: 접시 + 케이크 + 유리 덮개
                let cPos = base + r3 * (cw / 4) + SIMD3<Float>(0, topY, 0)
                cyl(0.15, 0.012, cPos + SIMD3<Float>(0, 0.006, 0), cupW)
                cyl(0.1, 0.07, cPos + SIMD3<Float>(0, 0.047, 0), paper([0.42, 0.24, 0.14]))
                cyl(0.1, 0.014, cPos + SIMD3<Float>(0, 0.089, 0), paper([0.96, 0.9, 0.78]))
                if look != .line {
                    var glass = UnlitMaterial(color: UIColor(white: 1, alpha: 1))
                    glass.blending = .transparent(opacity: .init(floatLiteral: 0.16))
                    glass.writesDepth = false                 // 반투명 판이 뒤의 나무·물건을 네모나게 지우지 않게
                    let dome = ModelEntity(mesh: .generateSphere(radius: 0.155), materials: [glass])
                    dome.position = cPos + SIMD3<Float>(0, 0.012, 0)
                    dome.scale = [1, 1.05, 1]
                    inkOut(dome)
                    near.addChild(dome)
                }
                // 작은 화분
                let pPos = base + r3 * (cw / 2 - 0.15) + SIMD3<Float>(0, topY, 0) - n3 * 0.08
                cyl(0.055, 0.1, pPos + SIMD3<Float>(0, 0.05, 0), paper([0.72, 0.38, 0.24]))
                let leaf = ModelEntity(mesh: .generateSphere(radius: 0.085), materials: [paper([0.24, 0.46, 0.22])])
                leaf.position = pPos + SIMD3<Float>(0, 0.16, 0)
                leaf.scale = [1, 0.85, 1]
                inkOut(leaf)
                near.addChild(leaf)
            }
        }
        // 선반 (다음 벽 두 개): 1.55m·1.9m, 깊이 14cm
        let cupM = solid([0.95, 0.93, 0.88]), bottleM = solid([0.16, 0.32, 0.22]), jarM = solid([0.78, 0.52, 0.22])
        var steamDone = false
        for s in walls.prefix(2) {
            guard let sp = span(s) else { continue }
            let (a, b, dir) = sp
            let len = min(1.8, simd_distance(a, b) - 0.1)
            let mid = (a + b) / 2
            decorCells.formUnion(frontCells(s, mid: mid, width: len, depth: 0.6))
            let n3 = SIMD3<Float>((L.flat(s.n) - L.flat(.zero)).x, 0, (L.flat(s.n) - L.flat(.zero)).y)
            let r3 = SIMD3<Float>((L.flat(dir) - L.flat(.zero)).x, 0, (L.flat(dir) - L.flat(.zero)).y)
            let yaw = atan2(n3.x, n3.z)
            for y: Float in [1.55, 1.9] where y < top - 0.25 {
                let c = p3(mid, y) + n3 * 0.078                     // 뒷면을 벽에서 8mm 띄움 (옆방 벽과 같은 줄에 겹쳐 그 방에서 가는 막대로 비쳐 보였음)
                let shelf = ModelEntity(mesh: .generateBox(width: len, height: 0.025, depth: 0.14), materials: [wood])
                shelf.position = c
                shelf.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
                near.addChild(shelf)
                if look == .line {
                    lines.stroke(c - r3 * (len / 2) + n3 * 0.07 + SIMD3<Float>(0, 0.013, 0), c + r3 * (len / 2) + n3 * 0.07 + SIMD3<Float>(0, 0.013, 0), width: 0.01)
                    lines.stroke(c - r3 * (len / 2) + n3 * 0.07 - SIMD3<Float>(0, 0.013, 0), c + r3 * (len / 2) + n3 * 0.07 - SIMD3<Float>(0, 0.013, 0), width: 0.01)
                }
                var x = -len / 2 + 0.1
                while x < len / 2 - 0.08 {
                    let kind = Int.random(in: 0...5, using: &g)
                    let base = c + r3 * x + SIMD3<Float>(0, 0.0125, 0)
                    let e: ModelEntity
                    var h: Float = 0.08
                    switch kind {
                    case 0, 1, 2: e = ModelEntity(mesh: .generateCylinder(height: 0.08, radius: 0.035), materials: [cupM])
                    case 3: h = 0.24; e = ModelEntity(mesh: .generateCylinder(height: h, radius: 0.03), materials: [bottleM])
                    default: h = 0.14; e = ModelEntity(mesh: .generateCylinder(height: h, radius: 0.05), materials: [jarM])
                    }
                    e.position = base + SIMD3<Float>(0, h / 2, 0)
                    inkOut(e)
                    near.addChild(e)
                    if kind == 0 && !steamDone && y < 1.7 {
                        steamDone = true
                        var pe = ParticleEmitterComponent()
                        pe.mainEmitter.image = Tex.particle("smoke_puff")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
                        pe.emitterShape = .point
                        pe.birthDirection = .world
                        pe.emissionDirection = [0, 1, 0]
                        pe.speed = 0.06
                        pe.speedVariation = 0.02
                        pe.mainEmitter.birthRate = 6
                        pe.mainEmitter.lifeSpan = 2.5
                        pe.mainEmitter.size = 0.015
                        pe.mainEmitter.sizeMultiplierAtEndOfLifespan = 4
                        pe.mainEmitter.noiseStrength = 0.02
                        pe.mainEmitter.color = .constant(.single(pcolor([1, 1, 1], 0.35)))
                        pe.mainEmitter.opacityCurve = .gradualFadeInOut
                        emitter(pe, at: base + SIMD3<Float>(0, h + 0.01, 0), into: near)
                    }
                    x += Float.random(in: 0.11...0.2, using: &g)
                }
            }
        }
        // 포스터: 큰 빈 벽에 자연스럽게 — 창·메뉴판·선반·문 끝(50cm)을 피한 벽의 빈 구간마다, 눈높이 앞(벽 앞 30cm)에
        // 1m 넘는 가구가 없는 곳에 1.6m 남짓마다 한 장꼴 (벽 하나에 3장, 방 하나에 8장까지).
        // 예전엔 '긴 벽 셋째부터·벽마다 가장 긴 빈 구간 하나·벽 앞 35cm 바닥에 낮은 가구도 없어야·방에 4장까지'라
        // 모두 같은 카페 테마로 하면 소파·낮은 장이 붙은 넓은 벽이나 가장 긴 벽들이 휑하게 비었음
        var posterK = Int.random(in: 0...3, using: &g)
        var placed = 0
        let posterWalls = segs.filter { !$0.window && simd_distance($0.a, $0.b) > 0.8 }.sorted { simd_distance($0.a, $0.b) > simd_distance($1.a, $1.b) }
        for s in posterWalls where placed < 8 && top > 2.0 {
            let L0 = simd_distance(s.a, s.b), dir = (s.b - s.a) / L0
            var onWall = 0
            for run in posterRuns(s, doorEnds: doorEnds) where placed < 8 && onWall < 3 {
                let runLen = run.1 - run.0
                let n = min(3 - onWall, max(1, Int((runLen + 0.4) / 1.6)))
                for k in 0..<n where placed < 8 {
                    let mid = s.a + dir * (run.0 + runLen * (Float(k) + 0.5) / Float(n))
                    let cells = frontCells(s, mid: mid, width: 0.52, depth: 0.3)
                    guard cells.isDisjoint(with: decorCells), cells.isDisjoint(with: posterCells) else { continue }
                    addPoster(s, mid: mid, idx: posterK % 4, floorY: floorY, top: top, lines: &lines)
                    posterK += 1
                    placed += 1
                    onWall += 1
                }
            }
        }
        // 펜던트 조명: 짧게(아래 끝이 천장 30cm 아래) — 머리에 닿지 않게 천장이 2.3m 넘을 때만, 벽에서 60cm 안쪽에 1.6m 간격
        if top >= 2.3 {
            let shadeM = solid([0.12, 0.12, 0.13]), bulbM = solid(night ? [1, 0.82, 0.5] : [1, 0.92, 0.75])
            var cone = Geo()
            let segN = 16
            for k in 0..<segN {
                let a0 = Float(k) / Float(segN) * 2 * .pi, a1 = Float(k + 1) / Float(segN) * 2 * .pi
                cone.quad(SIMD3<Float>(cos(a0) * 0.04, 0.14, sin(a0) * 0.04), SIMD3<Float>(cos(a1) * 0.04, 0.14, sin(a1) * 0.04),
                          SIMD3<Float>(cos(a1) * 0.15, 0, sin(a1) * 0.15), SIMD3<Float>(cos(a0) * 0.15, 0, sin(a0) * 0.15), .zero, .zero, .zero, .zero)
            }
            let coneMesh = cone.mesh("shade")
            var count = 0
            for r in L.rects(segs.first?.room ?? 0) where count < 8 {
                var u = r.0.x + 0.8
                while u < r.1.x - 0.6 && count < 8 {
                    var v = r.0.y + 0.8
                    while v < r.1.y - 0.6 && count < 8 {
                        let p = SIMD2<Float>(u, v)
                        if L.walkable(p), let cm = coneMesh {
                            let base = p3(p, top - 0.3)
                            let shadeE = ModelEntity(mesh: cm, materials: [shadeM])
                            shadeE.position = base
                            near.addChild(shadeE)
                            let cord = ModelEntity(mesh: .generateBox(width: 0.008, height: 0.16, depth: 0.008), materials: [shadeM])
                            cord.position = base + SIMD3<Float>(0, 0.22, 0)
                            near.addChild(cord)
                            let bulb = ModelEntity(mesh: .generateSphere(radius: 0.035), materials: [bulbM])
                            bulb.position = base + SIMD3<Float>(0, 0.02, 0)
                            near.addChild(bulb)
                            count += 1
                        }
                        v += 1.6
                    }
                    u += 1.6
                }
            }
        }
        if let e = lines.entity("cafeLines", Ink.line) { near.addChild(e) }
    }

    /// 액자 속 포스터 하나 (벽 s 의 mid 앞, 가운데 높이 1.45m — 천장이 낮으면 더 낮게)
    private func addPoster(_ s: WallSeg, mid: SIMD2<Float>, idx: Int, floorY: Float, top: Float, lines: inout Geo) {
        let w: Float = 0.42, h: Float = 0.58
        let cy = min(1.45, top - 0.25 - h / 2)
        let n3 = SIMD3<Float>((L.flat(s.n) - L.flat(.zero)).x, 0, (L.flat(s.n) - L.flat(.zero)).y)
        let d2 = (s.b - s.a) / max(0.01, simd_distance(s.a, s.b))
        let r3 = SIMD3<Float>((L.flat(d2) - L.flat(.zero)).x, 0, (L.flat(d2) - L.flat(.zero)).y)
        let f = L.flat(mid)
        let base = SIMD3<Float>(f.x, floorY + cy, f.y)
        // 액자 (얇은 검은 나무 틀, 벽에서 0.2~2.2cm) + 그 앞 포스터 (2.4cm)
        let frameM: RealityKit.Material = look == .line ? Ink.paper(0) : UnlitMaterial(color: Tex.color([0.1, 0.09, 0.08]))
        let frame = ModelEntity(mesh: .generateBox(width: w + 0.05, height: h + 0.05, depth: 0.02), materials: [frameM])
        frame.position = base + n3 * 0.018                  // 뒷면이 벽에서 8mm
        frame.orientation = simd_quatf(angle: atan2(n3.x, n3.z), axis: [0, 1, 0])
        near.addChild(frame)
        var m = UnlitMaterial(color: .white)
        if let t = Tex.get("cafe_poster_\(idx)") { var p = MaterialParameters.Texture(t); p.sampler = Tex.clamp; m.color = .init(tint: .white, texture: p) }
        var q = Geo()
        let c = base + n3 * 0.03
        let hw = r3 * (w / 2), hh = SIMD3<Float>(0, h / 2, 0)
        q.quad(c - hw - hh, c + hw - hh, c + hw + hh, c - hw + hh, SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
        if let e = q.entity("poster\(idx)", m) { near.addChild(e) }
        if look == .line {
            let fw = r3 * (w / 2 + 0.025), fh = SIMD3<Float>(0, h / 2 + 0.025, 0), o = base + n3 * 0.032
            for (p, r) in [(o - fw - fh, o + fw - fh), (o + fw - fh, o + fw + fh), (o + fw + fh, o - fw + fh), (o - fw + fh, o - fw - fh)] {
                lines.stroke(p, r, width: 0.01)
            }
        }
        posterCells.formUnion(frontCells(s, mid: mid, width: w + 0.3, depth: 0.35))
    }

    /// 포스터 걸 수 있는 벽 구간들 (벽을 따라 a→b 거리, 0.62m 넘는 것 모두): 문 끝에서 50cm, 벽 앞 30cm 안에 1m 넘는 가구 없음
    private func posterRuns(_ s: WallSeg, doorEnds: [SIMD2<Float>]) -> [(Float, Float)] {
        let len = simd_distance(s.a, s.b)
        guard len > 0.62 else { return [] }
        let dir = (s.b - s.a) / len
        let step: Float = 0.05
        var out: [(Float, Float)] = []
        var start: Float? = nil
        var t: Float = 0.15
        while t <= len - 0.15 + 1e-3 {
            let q = s.a + dir * t
            var ok = !doorEnds.contains { simd_distance($0, q) < 0.5 }
            if ok {
                var o: Float = 0.05
                while o <= 0.3 + 1e-3 {
                    if tall.contains(RoomWorld.clutterKey(q + s.n * o)) { ok = false; break }
                    o += 0.1
                }
            }
            if ok && start == nil { start = t }
            let last = t + step > len - 0.15 + 1e-3
            if let st = start, !ok || last {
                let en = ok ? t : t - step
                if en - st >= 0.62 { out.append((st, en)) }
                start = nil
            }
            t += step
        }
        return out.sorted { $0.1 - $0.0 > $1.1 - $1.0 }
    }

    /// 카페 창밖 길을 지나가는 사람들 (창이 있는 벽 바깥 4~6m, 벽과 나란히 걸어감)
    private func addPassersby<G: RandomNumberGenerator>(_ segs: [WallSeg], floorY: Float, using g: inout G) {
        let wins = segs.filter { $0.window }
        guard !wins.isEmpty else { return }
        var made = 0
        for s in wins where made < 8 {
            let len = simd_distance(s.a, s.b)
            let dir = (s.b - s.a) / max(0.01, len)
            let mid = (s.a + s.b) / 2
            let dist = Float.random(in: 4...6, using: &g)
            let line0 = mid - s.n * dist - dir * 7, line1 = mid - s.n * dist + dir * 7
            // 길 전체가 집 밖이어야 함
            var ok = true
            for k in 0...14 {
                let q = line0 + (line1 - line0) * (Float(k) / 14)
                if L.walkable(q) || L.walkable(q + s.n * 0.6) || L.walkable(q - s.n * 0.6) { ok = false; break }
            }
            guard ok else { continue }
            let a3 = { () -> SIMD3<Float> in let f = L.flat(line0); return SIMD3<Float>(f.x, floorY, f.y) }()
            let b3 = { () -> SIMD3<Float> in let f = L.flat(line1); return SIMD3<Float>(f.x, floorY, f.y) }()
            let d3 = simd_normalize(b3 - a3)
            let n3 = SIMD3<Float>((L.flat(s.n) - L.flat(.zero)).x, 0, (L.flat(s.n) - L.flat(.zero)).y)
            for k in 0..<3 {
                let tex = "person_\(Int.random(in: 0...3, using: &g))"
                let h = Float.random(in: 1.55...1.85, using: &g)
                let w = h * 0.42
                var q = Geo()
                q.quad(SIMD3<Float>(-w / 2, 0, 0), SIMD3<Float>(w / 2, 0, 0), SIMD3<Float>(w / 2, h, 0), SIMD3<Float>(-w / 2, h, 0),
                       SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
                let tint: SIMD3<Float> = [Float.random(in: 0.3...0.9, using: &g), Float.random(in: 0.3...0.8, using: &g), Float.random(in: 0.3...0.8, using: &g)]
                guard let e = q.entity("person", Tex.cutout(tex, tint: tint, sampler: Tex.clamp)) else { continue }
                e.orientation = simd_quatf(angle: atan2(n3.x, n3.z), axis: [0, 1, 0])
                e.components.set(ModelSortGroupComponent(group: sortGroup, order: 7))
                let forward = k % 2 == 0
                far.addChild(e)
                let s0 = Float.random(in: 0...14, using: &g)
                e.position = (forward ? a3 : b3) + (forward ? d3 : -d3) * s0             // 처음 자리를 바로 (차와 같은 까닭)
                movers.append(Mover(e: e, a: forward ? a3 : b3, d: forward ? d3 : -d3, len: 14, speed: Float.random(in: 0.9...1.4, using: &g),
                                    s: s0, bob: 0.025))
                made += 1
            }
        }
    }

    /// 벽 s 를 따라 문 끝(margin 안)을 피하고, 벽 앞 depth m 안에 가구 기둥이 없는 가장 긴 구간 (벽 시작점에서 거리 t0, t1)
    /// strict: 앞쪽이 모두 이 방 바닥이고 문이 쓸고 지나가는 자리도 아니어야 (벽난로처럼 앞이 트여 보여야 하는 것)
    private func clearRun(_ s: WallSeg, doorEnds: [SIMD2<Float>], depth: Float, minLen: Float, strict: Bool = false) -> (Float, Float)? {
        let len = simd_distance(s.a, s.b)
        guard len > minLen else { return nil }
        let dir = (s.b - s.a) / len
        let step: Float = 0.05
        var best: (Float, Float)? = nil
        var start: Float? = nil
        var t: Float = 0.15
        while t <= len - 0.15 + 1e-3 {
            let q = s.a + dir * t
            var ok = !doorEnds.contains { simd_distance($0, q) < 0.5 }
            if ok {
                var o: Float = 0.05
                while o <= depth + 1e-3 {
                    let qq = q + s.n * o
                    if blocked.contains(RoomWorld.clutterKey(qq)) { ok = false; break }
                    if strict {
                        let w = L.flat(qq)
                        if L.at(x: w.x, z: w.y).room != s.room || Skin.inSwing(L, qq) { ok = false; break }
                    }
                    o += 0.1
                }
            }
            if ok && start == nil { start = t }
            let last = t + step > len - 0.15 + 1e-3
            if let st = start, !ok || last {
                let en = ok ? t : t - step
                if en - st >= minLen && (best == nil || en - st > best!.1 - best!.0) { best = (st, en) }
                start = nil
            }
            t += step
        }
        return best
    }

    // MARK: 통나무집 벽난로
    private func addFireplace<G: RandomNumberGenerator>(_ segs: [WallSeg], floorY: Float, ceilY: Float, using g: inout G) {
        // 자리: 창이 아닌 벽 중 문 끝에서 50cm 떨어지고, 벽 앞 1.3m가 모두 이 방의 빈 바닥(가구·문 쓸리는 자리 없음)인 1.7m 구간 (긴 벽부터).
        // 그런 곳이 없으면 벽난로를 두지 않음 (가구에 묻히거나 막힌 자리에 억지로 두지 않게)
        var doorEnds: [SIMD2<Float>] = []
        for ds in L.doors {
            for r in [ds.roomA, ds.roomB] where segs.first?.room == r {
                let (a, b, _) = ds.edge(for: r)
                doorEnds += [a, b]
            }
        }
        var pick: (WallSeg, SIMD2<Float>)? = nil
        for s in segs.filter({ !$0.window && simd_distance($0.a, $0.b) > 1.6 }).sorted(by: { simd_distance($0.a, $0.b) > simd_distance($1.a, $1.b) }) {
            guard let run = clearRun(s, doorEnds: doorEnds, depth: 1.3, minLen: 1.7, strict: true) else { continue }
            let dir = (s.b - s.a) / simd_distance(s.a, s.b)
            pick = (s, s.a + dir * ((run.0 + run.1) / 2))
            break
        }
        guard let pk = pick else { return }
        let s = pk.0, mid = pk.1
        let f = L.flat(mid)
        let n3 = SIMD3<Float>((L.flat(s.n) - L.flat(.zero)).x, 0, (L.flat(s.n) - L.flat(.zero)).y)
        let yaw = atan2(n3.x, n3.z)
        let root = Entity()
        root.position = SIMD3<Float>(f.x, floorY, f.y)
        root.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
        let stone = look == .line ? Ink.paper(0) : Tex.unlit("rock", tint: [0.85, 0.82, 0.78], folder: "tex", sampler: Tex.tiling)
        let dark = solid([0.05, 0.04, 0.04])
        // 둘레(양옆 기둥 + 위 선반) 깊이 22cm
        for x: Float in [-0.5, 0.5] {
            let p = ModelEntity(mesh: .generateBox(width: 0.24, height: 0.95, depth: 0.22), materials: [stone])
            p.position = [x, 0.475, 0.118]                    // 뒷면·윤곽선을 벽에서 8mm 띄움 (옆방 벽과 같은 줄에 겹쳐 그 방에서 비쳐 보이지 않게)
            root.addChild(p)
        }
        let mantel = ModelEntity(mesh: .generateBox(width: 1.36, height: 0.12, depth: 0.28), materials: [stone])
        mantel.position = [0, 1.0, 0.148]
        root.addChild(mantel)
        let box = ModelEntity(mesh: .generateBox(width: 0.76, height: 0.8, depth: 0.04), materials: [dark])
        box.position = [0, 0.4, 0.028]
        root.addChild(box)
        if look == .line {
            var l = Geo()
            l.boxOutline(base: [-0.5, 0, 0.118], w: 0.24, d: 0.22, h: 0.95, yaw: 0, width: 0.012)
            l.boxOutline(base: [0.5, 0, 0.118], w: 0.24, d: 0.22, h: 0.95, yaw: 0, width: 0.012)
            l.boxOutline(base: [0, 0.94, 0.148], w: 1.36, d: 0.28, h: 0.12, yaw: 0, width: 0.012)
            if let e = l.entity("fireLines", Ink.line) { root.addChild(e) }
        }
        // 불: 주황빛 입자 + 깜빡이는 불빛
        var fire = ParticleEmitterComponent()
        fire.mainEmitter.image = Tex.particle("smoke_puff")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
        fire.emitterShape = .box
        fire.emitterShapeSize = [0.45, 0.05, 0.12]
        fire.birthLocation = .volume
        fire.birthDirection = .world
        fire.emissionDirection = [0, 1, 0]
        fire.speed = 0.35
        fire.speedVariation = 0.15
        fire.mainEmitter.birthRate = 60
        fire.mainEmitter.lifeSpan = 0.8
        fire.mainEmitter.size = 0.07
        fire.mainEmitter.sizeMultiplierAtEndOfLifespan = 0.2
        fire.mainEmitter.color = .evolving(start: .single(pcolor([1, 0.85, 0.4])), end: .single(pcolor([0.95, 0.3, 0.05])))
        fire.mainEmitter.blendMode = look == .line ? .alpha : .additive
        fire.mainEmitter.opacityCurve = .quickFadeInOut
        let fe = Entity()
        fe.components.set(fire)
        fe.position = [0, 0.08, 0.1]
        fe.components.set(ModelSortGroupComponent(group: sortGroup, order: 18))
        root.addChild(fe)
        // 장작 두 개 + 불꽃 세 갈래 (불꽃 모양 그림을 십자로 세워 흔들림)
        let logM = look == .line ? Ink.paper(1) : Tex.unlit("bark", tint: [0.6, 0.5, 0.42], folder: "tex", sampler: Tex.tiling)
        for (x, a) in [(Float(-0.06), Float(0.25)), (Float(0.07), Float(-0.3))] {
            let log = ModelEntity(mesh: .generateCylinder(height: 0.42, radius: 0.04), materials: [logM])
            log.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1]) * simd_quatf(angle: a, axis: [1, 0, 0])
            log.position = [x, 0.05, 0.1]
            inkOut(log)
            root.addChild(log)
        }
        var flameM = UnlitMaterial(color: look == .line ? UIColor(white: 0.15, alpha: 1) : Tex.color([1, 0.75, 0.35]))
        if let t = Tex.get("flame", color: look == .color) {
            var p = MaterialParameters.Texture(t)
            p.sampler = Tex.clamp
            flameM.color = .init(tint: look == .line ? UIColor(white: 0.15, alpha: 1) : .white, texture: p)
        }
        if let mask = Tex.get("flame_a", raw: true) {
            var p = MaterialParameters.Texture(mask)
            p.sampler = Tex.clamp
            flameM.blending = .transparent(opacity: .init(scale: 1, texture: p))
            flameM.writesDepth = false                 // 반투명 판이 뒤의 나무·물건을 네모나게 지우지 않게
        }
        for (k, x) in [Float(-0.12), 0, 0.12].enumerated() {
            let h: Float = k == 1 ? 0.36 : 0.26
            var q = Geo()
            q.crossTree(at: .zero, width: h * 0.55, height: h, yaw: 0.4)
            guard let fl = q.entity("flame", flameM) else { continue }
            fl.position = [x, 0.07, 0.1]
            fl.components.set(ModelSortGroupComponent(group: sortGroup, order: 17))
            root.addChild(fl)
            flames.append((fl, Float(k) * 1.7 + Float.random(in: 0...1, using: &g)))
        }
        // 장작 타는 소리 (벽난로 자리에서, 이 방에 있을 때만 — setSound)
        let snd = Entity()
        snd.position = [0, 0.3, 0.15]
        var sa = SpatialAudioComponent()
        sa.gain = 0
        sa.distanceAttenuation = .rolloff(factor: 1.4)
        snd.components.set(sa)
        root.addChild(snd)
        fireSound = snd
        near.addChild(root)
        decorCells.formUnion(frontCells(s, mid: mid, width: 1.7, depth: 1.3))
    }

    /// 벽난로 장작 소리: 이 방(같은 세계 무리)에 있을 때만 천천히 커지고, 나가면 줄어듦
    private var fireSound: Entity?
    private var fireCtl: AudioPlaybackController?
    func setSound(_ on: Bool) {
        guard let e = fireSound, e.parent != nil else { fireCtl?.stop(); fireCtl = nil; return }
        if on {
            if fireCtl == nil, let u = Bundle.main.url(forResource: "fire_loop", withExtension: "wav", subdirectory: "sfx"),
               let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: .init(loadingStrategy: .preload, shouldLoop: true)) {
                let c = e.playAudio(r)
                c.gain = -60
                fireCtl = c
            }
            fireCtl?.fade(to: -6, duration: 1.5)
        } else {
            fireCtl?.fade(to: -60, duration: 1.0)
        }
    }

    // MARK: 전시관 먼지 빛
    private func addDust(floorY: Float) {
        var pe = ParticleEmitterComponent()
        pe.mainEmitter.image = Tex.particle("spark_dot")      // 기본 동그라미(둥근 원반) 대신 부드러운 그림
        pe.emitterShape = .box
        pe.emitterShapeSize = SIMD3<Float>(max(0.5, roomHalf.x * 2 - 0.8), 1.4, max(0.5, roomHalf.y * 2 - 0.8))
        pe.birthLocation = .volume
        pe.speed = 0.02
        pe.speedVariation = 0.02
        pe.mainEmitter.birthRate = min(30, 2.5 * roomHalf.x * roomHalf.y * 4)
        pe.mainEmitter.lifeSpan = 8
        pe.mainEmitter.size = 0.004
        pe.mainEmitter.noiseStrength = 0.03
        pe.mainEmitter.color = .constant(.single(pcolor([1, 0.95, 0.8], 0.8)))
        pe.mainEmitter.blendMode = look == .line ? .alpha : .additive
        pe.mainEmitter.opacityCurve = .gradualFadeInOut
        let e = Entity()
        e.components.set(pe)
        e.position = roomCenter + SIMD3<Float>(0, 1.4, 0)
        e.orientation = simd_quatf(angle: atan2(-ex.z, ex.x), axis: [0, 1, 0])
        e.components.set(ModelSortGroupComponent(group: sortGroup, order: 19))
        near.addChild(e)
    }

    /// 새 한 마리의 끝없는 원 돌기 + 천천히 오르내림을 RealityKit에 맡김 (앱 갱신과 상관없이 매 화면 고르게).
    /// 한 바퀴를 120°씩 세 토막(회전 사이 각이 180° 밑이라 돌아가는 쪽이 늘 같음)으로 이어 붙여 끝없이 되풀이 (360° = 0°라 이음새 없음)
    private func startFlight(_ f: Flyer) {
        f.started = true
        let period = TimeInterval(2 * Float.pi * f.radius / max(0.5, f.speed))
        var parts: [AnimationResource] = []
        for k in 0..<3 {
            let a0 = -f.dir * Float(k) * 2 * .pi / 3, a1 = -f.dir * Float(k + 1) * 2 * .pi / 3
            let anim = FromToByAnimation<Transform>(from: Transform(rotation: simd_quatf(angle: a0, axis: [0, 1, 0])),
                                                    to: Transform(rotation: simd_quatf(angle: a1, axis: [0, 1, 0])),
                                                    duration: period / 3, timing: .linear, bindTarget: .transform)
            if let r = try? AnimationResource.generate(with: anim) { parts.append(r) }
        }
        if parts.count == 3, let seq = try? AnimationResource.sequence(with: parts) {
            f.spin.playAnimation(seq.repeat())
        }
        // 오르내림 ±1.2m (8~12초에 한 번 오갔다 돌아옴)
        let lo = Transform(scale: f.root.scale, rotation: f.root.orientation, translation: SIMD3<Float>(f.radius, -1.2, 0))
        let hi = Transform(scale: f.root.scale, rotation: f.root.orientation, translation: SIMD3<Float>(f.radius, 1.2, 0))
        let bob = FromToByAnimation<Transform>(from: lo, to: hi, duration: TimeInterval(4 + f.phase / 1.5), timing: .easeInOut,
                                               bindTarget: .transform, repeatMode: .autoReverse)
        if let r = try? AnimationResource.generate(with: bob) { f.root.playAnimation(r) }
    }

    // MARK: 매 프레임 (지금 방만)
    func tick(_ dt: Float) {
        t += dt
        tickPlane(dt)
        for p in plumes { p.tick(dt) }
        for f in flyers {
            // 새가 원을 도는 움직임은 앱이 구간마다 맡기지 않고, 처음 한 번 RealityKit에 '끝없이 도는 애니메이션'으로 맡김 (startFlight).
            // 예전 방식(짧은 이동을 이어 맡김)은 앱 갱신이 늦을 때마다 구간 사이에서 멈칫해 두 겹으로 보였고(0.5.40),
            // 0.5.41에서 미리 맡기게 바꾸자 RealityKit의 이동이 '이미 끝 자리로 옮겨진 자리'에서 다시 시작해 가다 서다 했음
            if !f.started && f.base.scene != nil { startFlight(f) }
            // 날갯짓 (가끔 미끄러지듯 쉼) — 날개도 매 화면 앱이 직접 돌리지 않고 되풀이 움직임(애니메이션)을 RealityKit에 맡김.
            // 앱 갱신이 화면 주사율보다 느리면 초당 8~12번 퍼덕이는 날개가 띄엄띄엄 그려져 새가 흐릿하게(초점이 안 맞는 것처럼) 보였음.
            // 앱은 쉼↔날갯짓이 바뀔 때만 손댐
            let glide = sin(t * 0.35 + f.phase) > 0.2                     // 날갯짓하다 가끔 미끄러지듯
            if f.gliding != glide && f.wings.count == 2 {
                f.gliding = glide
                for (k, w) in f.wings.enumerated() {
                    w.stopAllAnimations()
                    let sg: Float = k == 0 ? 1 : -1
                    if glide {
                        w.orientation = simd_quatf(angle: 0.08 * sg, axis: [0, 0, 1])
                    } else {
                        let a = Transform(scale: w.scale, rotation: simd_quatf(angle: -0.55 * sg, axis: [0, 0, 1]), translation: w.position)
                        let b = Transform(scale: w.scale, rotation: simd_quatf(angle: 0.55 * sg, axis: [0, 0, 1]), translation: w.position)
                        let anim = FromToByAnimation<Transform>(from: a, to: b, duration: TimeInterval(Float.pi / max(1, f.flap)),
                                                                timing: .easeInOut, bindTarget: .transform, repeatMode: .autoReverse)
                        if let res = try? AnimationResource.generate(with: anim) { w.playAnimation(res) }
                    }
                }
            }
        }
        for i in movers.indices {
            var m = movers[i]
            m.s += m.speed * dt
            if m.s > m.len { m.s -= m.len }
            m.e.position = m.a + m.d * m.s + SIMD3<Float>(0, m.bob * abs(sin(m.s * 3.2)), 0)
            movers[i] = m
        }
        for i in boats.indices {
            var b = boats[i]
            b.2 += b.4 * dt
            let p = b.1 + SIMD3<Float>(cos(b.2) * b.3, 0.12 * sin(t * 0.8 + Float(i)), sin(b.2) * b.3)
            b.0.position = p
            let v = SIMD3<Float>(-sin(b.2), 0, cos(b.2)) * (b.4 >= 0 ? 1 : -1)
            b.0.orientation = simd_quatf(angle: atan2(v.x, v.z), axis: [0, 1, 0]) * simd_quatf(angle: 0.04 * sin(t * 1.1 + Float(i)), axis: [0, 0, 1])
            boats[i] = b
        }
        for (e, period) in blinkers where period > 0 {
            let on = (t / period).truncatingRemainder(dividingBy: 1) < 0.15
            if e.isEnabled != on { e.isEnabled = on }
        }
        // 카페: 가끔 우유 스팀 (치이익 + 김), 잔 달그락
        if let spot = cafeSpot {
            if t > nextSteam {
                nextSteam = t + Float.random(in: 25...55)
                steamOff = t + 3
                if var pe = cafeSteam?.components[ParticleEmitterComponent.self] { pe.isEmitting = true; cafeSteam?.components.set(pe) }
                Sfx.play("espresso_steam", in: near, at: spot, gain: -6)
            }
            if steamOff > 0 && t > steamOff {
                steamOff = -1
                if var pe = cafeSteam?.components[ParticleEmitterComponent.self] { pe.isEmitting = false; cafeSteam?.components.set(pe) }
            }
            if t > nextClink {
                nextClink = t + Float.random(in: 10...28)
                Sfx.play("cup_clink\(Int.random(in: 1...2))", in: near, at: spot + SIMD3<Float>(Float.random(in: -0.6...0.6), 0, Float.random(in: -0.3...0.3)), gain: -4)
            }
        }
        for (e, ph) in flames {
            let k = 0.8 + 0.2 * sin(t * 9 + ph) * sin(t * 5.3 + ph * 2)
            e.scale = SIMD3<Float>(1 + 0.08 * sin(t * 7 + ph), k, 1)
            e.orientation = simd_quatf(angle: 0.08 * sin(t * 3.1 + ph), axis: [0, 0, 1])
        }
    }
}

/// 굴뚝·모닥불 연기: 입자 대신 그림 판(늘 나를 보는 판) 여러 장을 직접 띄워 올림.
/// 입자는 그리는 순서를 정할 수 없어 더 먼 산·숲 띠가 나중에 그려지며 가까운 연기를 덮어 깨져 보였음 →
/// 그림 판은 다른 풍경과 같은 순서 묶음(order 30, 맨 나중)에 넣고 깊이는 쓰지 않아, 앞의 것엔 가리고 뒤의 것 위엔 보임
@MainActor
final class SmokePlume {
    let root = Entity()
    private var puffs: [(e: ModelEntity, age: Float, life: Float, side: SIMD3<Float>)] = []
    private let rise: Float, grow: Float, size0: Float, alpha: Float
    private let wind: SIMD3<Float>

    /// at: 연기가 나오는 곳, size: 처음 덩이 크기(m), height: 오르는 높이(m), alpha: 가장 짙을 때 불투명도
    init(at p: SIMD3<Float>, size: Float, height: Float, alpha: Float, color: SIMD3<Float>, look: LookMode,
         sortGroup: ModelSortGroup, wind: SIMD3<Float> = [0.12, 0, 0.05], count: Int = 10, life: Float = 7) {
        root.position = p
        size0 = size
        rise = height / life
        grow = size * 3.2 / life
        self.alpha = alpha
        self.wind = wind
        var m = UnlitMaterial(color: look == .line ? UIColor(white: 0.45, alpha: 1) : Tex.color(color))
        if look != .line, let t = Tex.get("smoke_wisp") {
            var tp = MaterialParameters.Texture(t); tp.sampler = Tex.clamp
            m.color = .init(tint: Tex.color(color), texture: tp)
        }
        if let mk = Tex.get("smoke_wisp_a", raw: true) {
            var mp = MaterialParameters.Texture(mk); mp.sampler = Tex.clamp
            m.blending = .transparent(opacity: .init(scale: 1, texture: mp))
        } else {
            m.blending = .transparent(opacity: .init(floatLiteral: 0.3))
        }
        m.writesDepth = false
        var q = Geo()
        q.quad(SIMD3<Float>(-0.5, -0.5, 0), SIMD3<Float>(0.5, -0.5, 0), SIMD3<Float>(0.5, 0.5, 0), SIMD3<Float>(-0.5, 0.5, 0),
               SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
        guard let mesh = q.mesh("smokeWisp") else { return }
        for i in 0..<count {
            let e = ModelEntity(mesh: mesh, materials: [m])
            e.components.set(BillboardComponent())
            e.components.set(ModelSortGroupComponent(group: sortGroup, order: 30))
            e.setOpacity(0)
            root.addChild(e)
            let side = SIMD3<Float>(Float.random(in: -1...1), 0, Float.random(in: -1...1)) * size * 0.4
            puffs.append((e: e, age: life * Float(i) / Float(count), life: life * Float.random(in: 0.85...1.15), side: side))
        }
    }

    func tick(_ dt: Float) {
        for i in puffs.indices {
            var p = puffs[i]
            p.age += dt
            if p.age > p.life {
                p.age -= p.life
                p.side = SIMD3<Float>(Float.random(in: -1...1), 0, Float.random(in: -1...1)) * size0 * 0.4
            }
            let k = p.age / p.life
            // 오르며 바람에 기울고 점점 퍼지며 옅어짐 (처음 잠깐 짙어짐)
            p.e.position = SIMD3<Float>(0, rise * p.age, 0) + wind * pow(p.age, 1.4) + p.side * k
            p.e.scale = SIMD3<Float>(repeating: size0 + grow * p.age)
            let fade = min(1, k / 0.12) * pow(1 - k, 1.3)
            p.e.setOpacity(alpha * fade)
            puffs[i] = p
        }
    }
}

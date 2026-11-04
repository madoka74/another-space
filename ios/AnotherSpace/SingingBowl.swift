import Foundation
import UIKit
import RealityKit
import simd

/// 숲 싱잉볼: 별자리가 보이지 않는 숲(낮·비·눈 등)에서 공간 가운데쯤 평평한 가구 위에 놓이는 놋쇠 그릇과 말렛.
/// 말렛은 동물 장난감처럼 집음(ToyTag, 이름 "bowlmallet") — 쥔 손(손 추적)의 방향대로 망치 쥐듯 엄지 쪽 앞으로 뻗음.
/// 물리에 가깝게: 말렛 머리(지름 3.2cm 천 뭉치)는 그릇(옆모습을 돌린 놋쇠 껍데기)·가구 윗면을 뚫지 못하고 겉에 닿아 멈춤.
/// - 치기: 떨어져 있던 머리가 겉면에 닿는 순간, 겉면 쪽으로 다가온 빠르기만큼 세기(살살~세게 소리 크기·밝기가 이어서 달라짐).
///   한 번 닿으면 1cm 넘게 떨어졌다 다시 닿아야 다음 소리 (그릇 속을 지나며 소리 나던 것 없앰)
/// - 문지르기: 머리를 테두리 아래 바깥 겉면에 댄 채 둘레를 따라 돌리면 '웅~' 하고 노래(bowl_sing)가 점점 차오름, 멈추면 잦아듦
/// - 놓으면 그때 빠르기로 떨어져 가구 윗면(그릇 둘레)이나 바닥에 눕힘. 좌표는 저장 좌표 (공간 뿌리 아래), 계산은 그릇 자리 기준
@MainActor
final class SingingBowl {
    let root = Entity()
    let mallet: ModelEntity
    let roomId: Int
    let look: LookMode
    private let c: SIMD3<Float>                 // 그릇 밑 가운데 (가구 윗면)
    private let floorL: Float                   // 바닥 높이 (그릇 자리 기준)
    private let rest: Transform                 // 말렛 제자리
    private var held = false
    private var falling = false
    private var fallV = SIMD3<Float>(0, 0, 0)
    private var lastWant: SIMD3<Float>?         // 손이 바라는 머리 자리 (지난 화면)
    private var vel = SIMD3<Float>(0, 0, 0)     // 손이 바라는 머리 빠르기
    private var touching = false
    private var t: Float = 0
    private var ring: Float = 0                 // 친 뒤 그릇이 아주 살짝 떨림
    private var sing: Float = 0                 // 문지른 노래 크기 (0~1)
    private var singE: Entity?
    private let bowl: Entity

    /// 그릇 옆모습 (반지름 x, 높이 y) — 바깥 밑에서 테두리까지, 안쪽으로 내려와 안 바닥까지
    static let prof: [SIMD2<Float>] = [[0, 0.004], [0.045, 0.004], [0.062, 0.016], [0.076, 0.034], [0.084, 0.056], [0.087, 0.074],
                                       [0.0855, 0.078], [0.081, 0.077], [0.079, 0.058], [0.071, 0.036], [0.056, 0.019], [0.038, 0.011], [0, 0.009]]
    static let lift: Float = 0.022              // 방석 위로 뜬 높이
    static let headAt: Float = 0.19            // 말렛 머리 가운데 (말렛 축 +x 따라)
    static let headR: Float = 0.016             // 머리 반지름 (닿는 판정)
    static let gripAt: Float = 0.06             // 쥐는 자리 (자루 끝에서)

    /// top: 가구 윗면 가운데 (저장 좌표), toMe: 그 자리에서 나를 향한 쪽(수평) — 말렛을 그릇 오른쪽 앞에 둠, floorY: 바닥 높이 (떨어뜨리면 바닥까지)
    init(top: SIMD3<Float>, toMe: SIMD3<Float>, floorY: Float, look: LookMode, roomId: Int) {
        self.c = top
        self.floorL = floorY - top.y
        self.look = look
        self.roomId = roomId
        var kids: [Entity] = []
        func mat(_ col: SIMD3<Float>, rough: Float, metal: Float) -> RealityKit.Material {
            if look == .line { return Ink.paper(0) }
            if look == .mono {
                let l = min(1, max(0, col.x * 0.3 + col.y * 0.59 + col.z * 0.11))
                return UnlitMaterial(color: UIColor(white: CGFloat(0.12 + 0.8 * l), alpha: 1))
            }
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: Tex.with(look) { Tex.color(col) })
            m.roughness = .init(scale: rough)
            m.metallic = .init(scale: metal)
            return m
        }
        // 방석 (둥근 고리)
        var cu = Solid()
        var loop: [SIMD3<Float>] = []
        for k in 0...24 { let a = Float(k) / 24 * 2 * .pi; loop.append(SIMD3<Float>(cos(a) * 0.058, 0.014, sin(a) * 0.058)) }
        cu.tube(loop, radius: { _ in 0.015 }, seg: 10)
        cu.disc(r: 0.05, at: SIMD3<Float>(0, 0.006, 0))
        if let m = cu.mesh("bowlCushion") {
            let e = ModelEntity(mesh: m, materials: [mat([0.55, 0.16, 0.14], rough: 0.9, metal: 0)])
            kids.append(e)
            if look == .line { Ink.hull(e) }
        }
        // 그릇 (놋쇠)
        let b = Entity()
        b.position = SIMD3<Float>(0, Self.lift, 0)
        var bs = Solid()
        bs.lathe(Self.prof, at: .zero, seg: 40)
        if let m = bs.mesh("bowl") {
            let e = ModelEntity(mesh: m, materials: [mat([0.78, 0.6, 0.32], rough: 0.32, metal: 0.9)])
            e.components.set(GroundingShadowComponent(castsShadow: true))
            b.addChild(e)
            if look == .line { Ink.hull(e) }
        }
        kids.append(b)
        bowl = b
        // 말렛: 나무 자루 + 천을 감은 머리 (축 +x, 0 = 자루 끝)
        var ms = Solid()
        ms.tube([SIMD3<Float>(0, 0, 0), SIMD3<Float>(0.22, 0, 0)], radius: { _ in 0.0085 })
        var hs = Solid()
        hs.tube([SIMD3<Float>(Self.headAt - 0.03, 0, 0), SIMD3<Float>(Self.headAt + 0.03, 0, 0)], radius: { u in 0.012 + 0.003 * sin(u * .pi) })
        let me = ModelEntity()
        if let m = ms.mesh("malletStick") { me.addChild(ModelEntity(mesh: m, materials: [mat([0.45, 0.28, 0.15], rough: 0.6, metal: 0)])) }
        if let m = hs.mesh("malletHead") { me.addChild(ModelEntity(mesh: m, materials: [mat([0.32, 0.22, 0.16], rough: 1, metal: 0)])) }
        if look == .line { for ch in me.children { if let e = ch as? ModelEntity { Ink.hull(e) } } }
        me.name = "bowlmallet"
        me.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [0.26, 0.06, 0.06]).offsetBy(translation: [0.11, 0, 0])]))
        me.components.set(InputTargetComponent())
        me.components.set(HoverEffectComponent())
        me.components.set(ToyTag())
        mallet = me
        // 제자리: 그릇 옆(나를 향한 쪽에서 오른쪽으로 비켜) 윗면 위에 눕힘, 머리가 그릇 쪽
        var fm = SIMD3<Float>(toMe.x, 0, toMe.z)
        fm = simd_length(fm) > 0.01 ? simd_normalize(fm) : SIMD3<Float>(0, 0, 1)
        let right = SIMD3<Float>(-fm.z, 0, fm.x)
        let p = fm * 0.13 + right * 0.06 + SIMD3<Float>(0, Self.headR, 0)
        let axis = simd_normalize(-right * 0.9 - fm * 0.3)               // 머리가 그릇 쪽(조금 안쪽)을 봄
        let q = simd_quatf(from: SIMD3<Float>(1, 0, 0), to: axis)
        rest = Transform(scale: .one, rotation: q, translation: p - axis * 0.1)
        me.transform = rest
        kids.append(me)
        root.position = top
        for k in kids { root.addChild(k) }
    }

    func remove() { root.removeFromParent() }

    /// 집고 있음 (저장 좌표): grip 쥔 손 자리, axis 말렛이 뻗는 쪽 (손 추적: 엄지 쪽 앞 — 망치·채 쥐듯)
    func hold(grip: SIMD3<Float>, axis: SIMD3<Float>, dt: Float) {
        if !held { held = true; falling = false; lastWant = nil; touching = false }
        let ax = simd_length(axis) > 0.01 ? simd_normalize(axis) : SIMD3<Float>(0, 0, -1)
        let q = simd_quatf(from: SIMD3<Float>(1, 0, 0), to: ax)
        let g = grip - c
        let want = g + ax * (Self.headAt - Self.gripAt)          // 손이 바라는 머리 자리
        if let lw = lastWant, dt > 0 { vel += ((want - lw) / dt - vel) * min(1, dt * 30) }
        lastWant = want
        // 그릇·가구 윗면을 뚫지 않게 머리를 겉으로 밀어냄 (말렛 전체를 그만큼 옮김)
        let (head, n, gap) = Self.resolve(want, floor: 0)
        mallet.transform = Transform(scale: .one, rotation: q, translation: g - ax * Self.gripAt + (head - want))
        contact(n: n, gap: gap, at: head, dt: dt)
    }

    func release() {
        guard held else { return }
        held = false
        falling = true
        fallV = vel
        lastWant = nil
        touching = false
    }

    /// 닿음 처리: 떨어져 있다가 닿는 순간 치는 소리, 테두리 아래 겉면에 댄 채 둘레로 돌리면 노래
    private func contact(n: SIMD3<Float>?, gap: Float, at head: SIMD3<Float>, dt: Float) {
        var rubbing = false
        if let n, gap <= 0.002 {
            let into = -simd_dot(vel, n)                             // 겉면 쪽으로 다가온 빠르기
            if !touching {
                touching = true
                if into > 0.05 { strike(into) }
            }
            // 바깥 겉면(옆을 향함)·테두리 근처(높이 5cm 위)에서 겉면을 따라 움직임
            let y = head.y - Self.lift
            let tang = vel - n * simd_dot(vel, n)
            if abs(n.y) < 0.6 && y > 0.045 && simd_length(tang) > 0.06 { rubbing = true }
        } else if gap > 0.01 {
            touching = false
        }
        sing = rubbing ? min(1, sing + dt * 0.35) : max(0, sing - dt * 0.6)
        updateSing()
    }

    private func strike(_ speed: Float) {
        let k = min(1, max(0, (speed - 0.05) / 1.1))               // 살살(0) ~ 세게(1)
        ring = max(ring, 0.2 + 0.8 * k)
        let name = k > 0.35 ? "bowl_strike" : "bowl_soft"
        let gain = -30 + 27 * k.squareRoot()
        Sfx.play(name, in: root, at: SIMD3<Float>(0, Self.lift + 0.06, 0), gain: Double(gain), life: 19, rolloff: 0.5,
                 speed: Double(1 + Float.random(in: -0.004...0.004)))
    }

    private func updateSing() {
        if sing > 0.005 {
            if singE == nil, let u = Bundle.main.url(forResource: "bowl_sing", withExtension: "wav", subdirectory: "sfx"),
               let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: .init(loadingStrategy: .preload, shouldLoop: true)) {
                let e = Entity()
                var sa = SpatialAudioComponent()
                sa.gain = -60
                sa.distanceAttenuation = .rolloff(factor: 0.5)
                e.components.set(sa)
                e.position = SIMD3<Float>(0, Self.lift + 0.06, 0)
                root.addChild(e)
                e.playAudio(r)
                singE = e
            }
            if var sa = singE?.components[SpatialAudioComponent.self] {
                sa.gain = Double(-42 + 34 * sing.squareRoot())
                singE?.components.set(sa)
            }
            ring = max(ring, sing * 0.5)
        } else if let e = singE {
            e.stopAllAudio()
            e.removeFromParent()
            singE = nil
        }
    }

    func tick(_ dt: Float) {
        t += dt
        if !held && falling && dt > 0 {
            // 놓은 말렛: 그 빠르기로 떨어짐. 그릇 둘레 20cm 안이면 가구 윗면, 밖이면 바닥에 눕힘
            var tr = mallet.transform
            fallV.y -= 9.8 * dt
            fallV *= max(0, 1 - dt * 0.4)
            tr.translation += fallV * dt
            let ax = tr.rotation.act(SIMD3<Float>(1, 0, 0))
            var flat = SIMD3<Float>(ax.x, 0, ax.z)
            flat = simd_length(flat) > 0.05 ? simd_normalize(flat) : SIMD3<Float>(1, 0, 0)
            tr.rotation = simd_slerp(tr.rotation, simd_quatf(from: SIMD3<Float>(1, 0, 0), to: flat), min(1, dt * 5))
            let head = tr.translation + tr.rotation.act(SIMD3<Float>(Self.headAt, 0, 0))
            let onTable = simd_length(SIMD2<Float>(head.x, head.z)) < 0.2 && head.y > -0.05
            let ground = (onTable ? 0 : floorL) + Self.headR
            let (h2, _, _) = Self.resolve(head, floor: onTable ? 0 : floorL)
            tr.translation += h2 - head
            if tr.translation.y <= ground && fallV.y <= 0 {
                tr.translation.y = ground
                fallV = .zero
                tr.rotation = simd_quatf(from: SIMD3<Float>(1, 0, 0), to: flat)
                falling = false
            }
            mallet.transform = tr
        }
        if !held { if sing > 0 { sing = max(0, sing - dt * 0.6); updateSing() } }
        // 친 뒤 아주 살짝 떨림 (보일 듯 말 듯)
        if ring > 0.001 {
            ring *= exp(-dt * 1.2)
            let w = 1 + 0.004 * ring * sin(t * 2 * .pi * 9)
            bowl.scale = SIMD3<Float>(w, 1, 2 - w)
        } else if bowl.scale != .one { bowl.scale = .one }
    }

    /// 머리(구, 그릇 자리 기준)를 그릇 껍데기·윗면 밖으로 밀어냄 → (밀어낸 자리, 닿은 면의 바깥 쪽, 겉면까지 틈)
    static func resolve(_ p: SIMD3<Float>, floor: Float) -> (SIMD3<Float>, SIMD3<Float>?, Float) {
        var q = p
        var nOut: SIMD3<Float>? = nil
        var gap: Float = 1
        // 그릇: 옆모습(반지름·높이)에서 껍데기 단면까지의 부호 있는 거리
        let rxz = simd_length(SIMD2<Float>(q.x, q.z))
        let radial = rxz > 1e-4 ? SIMD3<Float>(q.x / rxz, 0, q.z / rxz) : SIMD3<Float>(1, 0, 0)
        let pt = SIMD2<Float>(rxz, q.y - lift)
        let (sd, nrm) = sdProfile(pt)
        if sd < headR + 0.03 {
            gap = sd - headR
            nOut = radial * nrm.x + SIMD3<Float>(0, nrm.y, 0)
            if sd < headR, let n = nOut {
                q += n * (headR - sd)
                gap = 0
            }
        }
        // 가구 윗면(또는 바닥)
        if q.y < floor + headR {
            let g2 = q.y - floor - headR
            if g2 < gap { gap = max(0, g2) }
            q.y = floor + headR
            if nOut == nil { nOut = nil }          // 윗면은 치는 면이 아님 (소리 없음)
        }
        return (q, nOut, gap)
    }

    /// 옆모습 단면(닫힌 다각형: 바깥 → 테두리 → 안쪽 → 가운데 축)까지 부호 있는 거리(안 = 음수)와 바깥 쪽 방향(반지름, 높이)
    static func sdProfile(_ p: SIMD2<Float>) -> (Float, SIMD2<Float>) {
        let poly = prof + [SIMD2<Float>(0, 0.004)]
        var best: Float = .infinity
        var dir = SIMD2<Float>(0, 1)
        var inside = false
        for i in 0..<(poly.count - 1) {
            let a = poly[i], b = poly[i + 1]
            let ab = b - a
            let tt = max(0, min(1, simd_dot(p - a, ab) / max(1e-9, simd_length_squared(ab))))
            let cpt = a + ab * tt
            let d = simd_distance(p, cpt)
            if d < best {
                best = d
                dir = d > 1e-6 ? (p - cpt) / d : SIMD2<Float>(-ab.y, ab.x) / max(1e-6, simd_length(ab))
            }
            if (a.y > p.y) != (b.y > p.y) {
                let x = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if p.x < x { inside.toggle() }
            }
        }
        // 축 너머(반지름 음수 쪽)도 같은 단면 — 가운데에선 안 바닥 위·아래로만 판정
        if inside { return (-best, -dir) }
        return (best, dir)
    }
}

import Foundation
import UIKit
import RealityKit
import simd

/// 숲 싱잉볼: 별자리가 보이지 않는 숲(낮·비·눈 등)에서 공간 가운데쯤 평평한 가구 위에 놓이는 놋쇠 그릇과 말렛.
/// 말렛은 동물 장난감처럼 집어(ToyTag, 이름 "bowlmallet") 그릇 옆면이나 테두리를 치면 은은한 울림(bowl_strike / bowl_soft).
/// 놓으면 그릇 옆 제자리로 천천히 돌아감. 좌표는 저장 좌표 (공간 뿌리 아래)
@MainActor
final class SingingBowl {
    let root = Entity()
    let mallet: ModelEntity
    let roomId: Int
    let look: LookMode
    private let c: SIMD3<Float>                 // 그릇 밑 가운데 (가구 윗면)
    private let rest: Transform                 // 말렛 제자리
    private var held = false
    private var back: Float = 1                 // 제자리로 돌아가는 정도 (1 = 제자리)
    private var from = Transform()
    private var lastHead: SIMD3<Float>?
    private var vel = SIMD3<Float>(0, 0, 0)
    private var lastHit: Float = -10
    private var t: Float = 0
    private var ring: Float = 0                 // 친 뒤 그릇이 아주 살짝 떨림
    private let bowl: Entity

    /// 그릇 옆모습 (반지름 x, 높이 y) — 바깥 밑에서 테두리까지, 안쪽으로 내려와 안 바닥까지
    static let prof: [SIMD2<Float>] = [[0, 0.004], [0.045, 0.004], [0.062, 0.016], [0.076, 0.034], [0.084, 0.056], [0.087, 0.074],
                                       [0.0855, 0.078], [0.081, 0.077], [0.079, 0.058], [0.071, 0.036], [0.056, 0.019], [0.038, 0.011], [0, 0.009]]
    static let lift: Float = 0.022              // 방석 위로 뜬 높이
    static let headAt: Float = 0.19            // 말렛 머리 가운데 (말렛 축 +x 따라)

    /// top: 가구 윗면 가운데 (저장 좌표), toMe: 그 자리에서 나를 향한 쪽(수평) — 말렛을 그릇 오른쪽 앞에 둠
    init(top: SIMD3<Float>, toMe: SIMD3<Float>, look: LookMode, roomId: Int) {
        self.c = top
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
        let p = fm * 0.13 + right * 0.06 + SIMD3<Float>(0, 0.009, 0)
        let axis = simd_normalize(-right * 0.9 - fm * 0.3)               // 머리가 그릇 쪽(조금 안쪽)을 봄
        let q = simd_quatf(from: SIMD3<Float>(1, 0, 0), to: axis)
        rest = Transform(scale: .one, rotation: q, translation: p - axis * 0.1)
        me.transform = rest
        kids.append(me)
        root.position = top
        for k in kids { root.addChild(k) }
    }

    func remove() { root.removeFromParent() }

    /// 집고 있음: grab 은 손으로 잡은 자리(저장 좌표), eye 는 눈 자리 — 말렛은 눈에서 손 쪽으로 뻗어, 자루를 쥔 손 앞으로 머리가 나감
    func hold(at grab: SIMD3<Float>, eye: SIMD3<Float>) {
        if !held { held = true; lastHead = nil }
        var d = grab - eye
        d.y -= 0.12                                                   // 살짝 아래로 (치기 좋게)
        d = simd_length(d) > 0.01 ? simd_normalize(d) : SIMD3<Float>(0, 0, -1)
        let q = simd_quatf(from: SIMD3<Float>(1, 0, 0), to: d)
        mallet.transform = Transform(scale: .one, rotation: q, translation: grab - c - d * 0.07)
    }

    func release() {
        guard held else { return }
        held = false
        from = mallet.transform
        back = 0
        lastHead = nil
    }

    func tick(_ dt: Float) {
        t += dt
        if !held && back < 1 {
            back = min(1, back + dt / 0.9)
            let k = back * back * (3 - 2 * back)
            mallet.transform = Transform(scale: .one, rotation: simd_slerp(from.rotation, rest.rotation, k),
                                         translation: from.translation + (rest.translation - from.translation) * k)
        }
        // 친 뒤 아주 살짝 떨림 (보일 듯 말 듯)
        if ring > 0.001 {
            ring *= exp(-dt * 1.2)
            let w = 1 + 0.004 * ring * sin(t * 2 * .pi * 9)
            bowl.scale = SIMD3<Float>(w, 1, 2 - w)
        } else if bowl.scale != .one { bowl.scale = .one }
        guard held, dt > 0 else { return }
        // 말렛 머리 자리 (그릇 밑 가운데 기준)
        let h = mallet.transform.translation + mallet.transform.rotation.act(SIMD3<Float>(Self.headAt, 0, 0))
        if let lh = lastHead { vel += ((h - lh) / dt - vel) * min(1, dt * 25) }
        lastHead = h
        guard t - lastHit > 0.35 else { return }
        let y = h.y - Self.lift
        let rxz = simd_length(SIMD2<Float>(h.x, h.z))
        guard rxz > 0.01 else { return }
        let out = SIMD3<Float>(h.x / rxz, 0, h.z / rxz)
        // 옆면: 그 높이의 그릇 바깥 반지름 근처(머리 굵기 1.4cm + 1cm)로 안쪽을 향해 들어옴
        var hit: Float = 0
        if y > 0.012 && y < 0.082 {
            let wall = Self.outerR(y)
            let inward = -simd_dot(vel, out)
            if abs(rxz - wall) < 0.024 && inward > 0.1 { hit = inward }
        }
        // 테두리 위: 테두리 높이 근처로 내려옴
        if hit == 0 && abs(rxz - 0.084) < 0.02 && y > 0.07 && y < 0.1 && -vel.y > 0.1 { hit = -vel.y }
        guard hit > 0 else { return }
        lastHit = t
        let k = min(1, hit / 0.9)
        ring = max(ring, k)
        let name = k > 0.45 ? "bowl_strike" : "bowl_soft"
        Sfx.play(name, in: root, at: SIMD3<Float>(0, Self.lift + 0.06, 0), gain: Double(-14 + 10 * k), life: 19, rolloff: 0.5)
    }

    /// 그 높이의 그릇 바깥 반지름
    static func outerR(_ y: Float) -> Float {
        let o = prof.prefix(6)
        for (a, b) in zip(o, o.dropFirst()) where y >= a.y && y <= b.y {
            let u = (y - a.y) / max(1e-4, b.y - a.y)
            return a.x + (b.x - a.x) * u
        }
        return y < 0.004 ? 0.045 : 0.087
    }
}

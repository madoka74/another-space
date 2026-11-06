import Foundation
import UIKit
import RealityKit
import simd

/// 숲 싱잉볼: 별자리가 보이지 않는 숲(낮·비·눈 등)에서 공간 가운데쯤 평평한 가구 위에 놓이는 놋쇠 그릇과 말렛.
/// 말렛은 동물 장난감처럼 집음(ToyTag, 이름 "bowlmallet"). 말렛은 두 점(자루 끝 E, 머리 H — 19cm 막대로 이어짐)으로 된 작은 물리 몸 (0.5.57):
/// - 쥐고 있을 때: 쥔 자리(G)는 손을 부드럽게 따르고(손짓이 띄엄띄엄 와도 매 화면 이어서 — 0.5.56 툭툭 끊기며 순간 이동),
///   머리는 G 둘레로 '바라는 기울기'에 용수철처럼 끌려가며 관성으로 뒤따라 휨 — 손을 휘두르면 머리가 늦게 따라와 손목을 친 듯 그릇에 닿음.
///   바로 쥐면(손 추적) 바라는 기울기 = 망치 쥐듯 엄지 쪽, 멀리서 집으면 연필 쥐듯 아래·앞·몸 가운데 쪽.
/// - 닿음: 머리(1.6cm)·자루 점들이 그릇 껍데기(옆모습 단면 부호 거리)·가구 윗면을 뚫지 못함(1/240초씩 나눠 계산). 머리가 그릇에 닿는 순간
///   그 겉면 쪽 빠르기로 세기(살살~세게), 천 뭉치라 30%만 튕겨 나옴. 1cm 넘게 떨어졌다 다시 닿아야 다음 소리.
/// - 문지르기: 머리를 테두리 아래 바깥 겉면에 댄 채 둘레를 따라 돌리면 노래(bowl_sing)가 차오름
/// - 놓으면 두 점이 따로 떨어지며(머리가 더 무거움) 그릇·윗면·바닥에 걸려 구르다 눕힘 — 그릇 테두리에 걸치면 머리 쪽으로 기울어 미끄러져 내려옴
@MainActor
final class SingingBowl {
    let root = Entity()
    let mallet: ModelEntity
    let roomId: Int
    let look: LookMode
    private let c: SIMD3<Float>                 // 그릇 밑 가운데 (가구 윗면)
    private let groundAt: (SIMD3<Float>) -> Float
    private let rest: Transform                 // 말렛 제자리
    private var held = false
    private var sleeping = true                 // 놓여 멈춤 (계산 안 함)
    private var E = SIMD3<Float>(0, 0, 0), H = SIMD3<Float>(0, 0, 0)      // 자루 끝·머리 (그릇 자리 기준)
    private var Ev = SIMD3<Float>(0, 0, 0), Hv = SIMD3<Float>(0, 0, 0)
    private var G = SIMD3<Float>(0, 0, 0)       // 쥔 자리 (부드럽게 따름)
    private var Gv = SIMD3<Float>(0, 0, 0)
    private var tgtG: SIMD3<Float>?             // 손이 바라는 쥔 자리
    private var tgtA = SIMD3<Float>(0, -1, 0)   // 바라는 기울기
    private var rigid = false                   // 손으로 직접 쥠 (드럼 스틱처럼 손에 붙어 움직임)
    private var tgtPrev: SIMD3<Float>?          // 지난 화면의 쥔 자리 (화면 사이를 이어서 — 빠르게 휘둘러도 건너뛰지 않게)
    /// 지금 말렛 자리 (그릇 자리 기준: 자루 끝·머리) — 손으로 잡는 판정용
    var ends: (SIMD3<Float>, SIMD3<Float>) {
        let tr = mallet.transform
        return (tr.translation, tr.translation + tr.rotation.act(SIMD3<Float>(Self.headAt, 0, 0)))
    }
    private var calm: Float = 0                 // 놓인 뒤 거의 안 움직인 시간
    private var tidy: Float = 1                 // 그릇 위에 멈춘 말렛을 제자리로 옮기는 정도
    private var tidyFrom = Transform()
    private var touching = false
    private var contactN: SIMD3<Float>?         // 닿아 있는 그릇 겉면의 바깥 쪽
    private var t: Float = 0
    private var ring: Float = 0                 // 친 뒤 그릇이 아주 살짝 떨림
    private var sing: Float = 0                 // 문지른 노래 크기 (0~1)
    private var singE: Entity?
    private let bowl: Entity

    /// 그릇 옆모습 (반지름 x, 높이 y) — 바깥 밑에서 테두리까지, 안쪽으로 내려와 안 바닥까지
    static let prof: [SIMD2<Float>] = [[0, 0.004], [0.045, 0.004], [0.062, 0.016], [0.076, 0.034], [0.084, 0.056], [0.087, 0.074],
                                       [0.0855, 0.078], [0.081, 0.077], [0.079, 0.058], [0.071, 0.036], [0.056, 0.019], [0.038, 0.011], [0, 0.009]]
    static let lift: Float = 0.022              // 방석 위로 뜬 높이
    static let headAt: Float = 0.19            // 말렛 머리 가운데 (자루 끝에서)
    static let headR: Float = 0.016             // 머리 반지름
    static let stickR: Float = 0.009
    static let gripAt: Float = 0.07             // 쥐는 자리 (자루 끝에서)
    static let cushionR: Float = 0.058, cushionY: Float = 0.014, cushionT: Float = 0.015     // 방석 고리 (반지름·높이·굵기)
    /// 부딪힘용 그릇 단면: 속이 찬 그릇(바깥 겉면 + 테두리 위를 덮은 뚜껑) — 얇은 벽(5mm)은 빠른 말렛이 한 번에 건너뛰어 반대쪽으로
    /// 밀려나 '관통'했음(0.5.57). 꽉 찬 덩어리면 어디서 들어가도 늘 바깥(옆·위)으로 밀려남. 그릇 안쪽은 치지 않음
    static let solid: [SIMD2<Float>] = [[0, 0.004], [0.045, 0.004], [0.062, 0.016], [0.076, 0.034], [0.084, 0.056], [0.087, 0.074], [0.0855, 0.078], [0, 0.078]]

    /// top: 가구 윗면 가운데 (저장 좌표), toMe: 그 자리에서 나를 향한 쪽(수평) — 말렛을 그릇 오른쪽 앞에 둠,
    /// ground: 그 자리(저장 좌표 xz)의 가구 윗면·바닥 높이(저장 좌표 y) — 놓은 말렛이 그 위에 떨어져 눕고, 가구 속으로 숨지 않게
    init(top: SIMD3<Float>, toMe: SIMD3<Float>, ground: @escaping (SIMD3<Float>) -> Float, look: LookMode, roomId: Int) {
        self.c = top
        self.groundAt = ground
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
        // 둥근 고리(토러스)를 직접 — 관을 고리로 이어 붙이면 시작·끝에서 단면이 비틀려 한쪽이 뚫려 보였음(0.5.57)
        let nu = 32, nv = 12
        let base = UInt32(cu.pos.count)
        for i in 0...nu {
            let a = Float(i) / Float(nu) * 2 * .pi
            let cdir = SIMD3<Float>(cos(a), 0, sin(a))
            for j in 0...nv {
                let b = Float(j) / Float(nv) * 2 * .pi
                let nrm = cdir * cos(b) + SIMD3<Float>(0, sin(b), 0)
                cu.pos.append(cdir * Self.cushionR + SIMD3<Float>(0, Self.cushionY, 0) + nrm * Self.cushionT)
                cu.nrm.append(nrm)
            }
        }
        for i in 0..<UInt32(nu) {
            for j in 0..<UInt32(nv) {
                let a = base + i * UInt32(nv + 1) + j, b = a + UInt32(nv + 1)
                cu.idx += [a, b, a + 1, a + 1, b, b + 1, a, a + 1, b, a + 1, b + 1, b]
            }
        }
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
        // 나(그릇을 보는 사람)의 오른쪽 = 앞(-fm) × 위. 0.5.63 까지는 (-fm.z, 0, fm.x)로 왼쪽이라 손잡이가 왼쪽에 놓였음
        let right = SIMD3<Float>(fm.z, 0, -fm.x)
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

    /// 그릇 자리 기준 가구 윗면·바닥 높이
    private func groundL(_ p: SIMD3<Float>) -> Float {
        if simd_length(SIMD2<Float>(p.x, p.z)) < 0.17 { return 0 }          // 그릇이 놓인 윗면
        return groundAt(p + c) - c.y
    }

    /// 멀리서 집기 손짓으로 쥠 (저장 좌표): 연필 쥐듯 머리가 아래·앞·몸 가운데 쪽으로 (눈에서 옆모습이 보이게)
    func hold(grip: SIMD3<Float>, eye: SIMD3<Float>, right: SIMD3<Float>, side: Float, dt: Float) {
        var fw = grip - eye
        fw.y = 0
        fw = simd_length(fw) > 0.01 ? simd_normalize(fw) : SIMD3<Float>(0, 0, -1)
        holdAxis(grip: grip, axis: simd_normalize(SIMD3<Float>(0, -0.58, 0) + fw * 0.48 - right * side * 0.42), dt: dt)
    }

    /// 쥔 자리·바라는 기울기를 받음 (저장 좌표). 실제 움직임은 tick 에서 매 화면 물리로
    func holdAxis(grip: SIMD3<Float>, axis: SIMD3<Float>, dt: Float) {
        if !held {
            held = true
            sleeping = false
            tidy = 1
            syncFromMallet()
            G = simd_length(H - E) > 1e-4 ? E + simd_normalize(H - E) * Self.gripAt : E
            Gv = .zero
            touching = false
        }
        tgtG = grip - c
        tgtA = simd_length(axis) > 0.01 ? simd_normalize(axis) : SIMD3<Float>(0, -1, 0)
    }

    /// 손으로 직접 쥠 (그릇 자리 기준 자루 끝·머리 자리 — 쥔 순간 손에 대한 말렛 자리를 그대로 지킨 값). 드럼 스틱처럼 손을 바로 따르고,
    /// 머리만 아주 단단한 용수철로 매달려 그릇을 치면 튕겨 올랐다가 제자리로 (스틱 반동)
    func holdRigid(e: SIMD3<Float>, h: SIMD3<Float>) {
        let d = h - e
        guard simd_length(d) > 1e-4 else { return }
        let ax = simd_normalize(d)
        if !held { tgtPrev = nil }
        holdAxis(grip: e + ax * Self.gripAt + c, axis: ax, dt: 0)
        rigid = true
    }

    /// 손을 폄: 자루 끝·머리가 손에서 움직이던 빠르기 그대로 (두 점이 다르게 움직였으면 돌면서) 날아감
    func releaseRigid(vE: SIMD3<Float>, vH: SIMD3<Float>) {
        guard held else { return }
        held = false
        rigid = false
        tgtG = nil
        tgtPrev = nil
        calm = 0
        func cap(_ v: SIMD3<Float>) -> SIMD3<Float> { simd_length(v) > 12 ? v * (12 / simd_length(v)) : v }
        Ev = cap(vE); Hv = cap(vH)
    }

    func release() {
        guard held else { return }
        held = false
        rigid = false
        tgtPrev = nil
        tgtG = nil
        calm = 0
        // 손이 움직이던 빠르기를 그대로 지니고 떨어짐
        Ev = Gv; Hv = Hv * 0.5 + Gv * 0.5
    }

    private func syncFromMallet() {
        let tr = mallet.transform
        E = tr.translation
        H = tr.translation + tr.rotation.act(SIMD3<Float>(Self.headAt, 0, 0))
    }

    /// 한 점(반지름 r)을 그릇·윗면 밖으로: (밀어낼 만큼, 그릇에 닿았으면 그 바깥 쪽, 그릇 겉면까지 틈)
    private func push(_ x: SIMD3<Float>, _ r: Float) -> (SIMD3<Float>, SIMD3<Float>?, Float, Bool) {
        var p = SIMD3<Float>(0, 0, 0)
        var n: SIMD3<Float>? = nil
        let (d, nrm) = Self.bowlDist(x)
        if d < r + 0.03 { n = nrm }
        if d < r { p += nrm * (r - d) }
        let gy = groundL(x + p)
        var onGround = false
        if x.y + p.y < gy + r { p.y += gy + r - (x.y + p.y); onGround = true }
        return (p, n, d - r, onGround)
    }

    /// 머리와 자루 끝 사이 자루 점들이 뚫고 들어가면 두 점을 같이 밀어냄
    private func stickPush() {
        for k in 1...4 {
            let u = Float(k) / 5
            let x = E + (H - E) * u
            var (p, _, _, _) = push(x, Self.stickR)
            let pl = simd_length(p)
            if pl > 0.03 { p *= 0.03 / pl }                                   // 한 번에 3cm까지만 (값이 튀어 커지지 않게)
            if pl > 1e-6 { E += p * (1 - u) * 1.6; H += p * u * 1.6 }
        }
    }

    private func rod() {
        let d = H - E
        let l = simd_length(d)
        guard l > 1e-5 else { return }
        let corr = (l - Self.headAt) / l
        // 머리가 자루보다 무거움(2:1) — 머리 쪽이 덜 움직임
        E += d * corr * (2.0 / 3.0)
        H -= d * corr * (1.0 / 3.0)
    }

    func tick(_ dt: Float) {
        t += dt
        let fdt = min(dt, 0.05)
        if held, let tg = tgtG {
            let n = max(1, Int((fdt / (1.0 / 240)).rounded(.up)))
            let h = fdt / Float(n)
            var hitN: SIMD3<Float>? = nil, hitGap: Float = 1
            let tp = tgtPrev ?? tg
            for si in 0..<n {
                // 쥔 자리: 손으로 직접 쥐었으면 손을 바로 따름(지난 화면 자리에서 이번 자리까지 나눠 이어서),
                // 멀리서 집었으면 30ms 늦게 부드럽게
                let g0 = G
                var dG = rigid ? (tp + (tg - tp) * (Float(si + 1) / Float(n)) - G) : (tg - G) * min(1, h / 0.03)
                // 그릇에 닿아 있는 동안: 손이 그릇 쪽으로 밀면 말렛은 그 자리에 멈춤(마찰 1.2) — 미는 힘보다 옆으로 크게 움직일 때만 미끄러짐.
                // 0.5.58은 닿은 뒤에도 손을 따라 겉면을 미끄러져 휙 지나갔음 (치고 멈추는 것과 스쳐 지나가는 것이 같아 보임)
                if touching, let cn = contactN {
                    let into = -simd_dot(dG, cn)
                    if into > 0 {
                        let tang = dG + cn * into
                        let tl = simd_length(tang)
                        dG = tl <= 1.2 * into ? .zero : tang * (1 - 1.2 * into / tl)
                    }
                }
                G += dG
                Gv = (G - g0) / h
                // 머리: 바라는 자리(쥔 자리 + 기울기)로 용수철처럼 끌림 + 관성 (감쇠 0.7)
                let want = G + tgtA * (Self.headAt - Self.gripAt)
                // 직접 쥠: 단단하게(ω 60, 감쇠 0.5) — 손목을 돌리면 바로 따라 돌고, 치면 짧게 튕겼다 돌아옴
                let w: Float = rigid ? 60 : 26
                let zeta: Float = rigid ? 0.5 : 0.7
                let acc = (want - H) * (w * w) - (Hv - Gv) * (2 * zeta * w)
                Hv += acc * h
                let hl = simd_length(Hv)
                if hl > 20 { Hv *= 20 / hl }
                H += Hv * h
                // 막대: 머리는 쥔 자리에서 늘 12cm
                var gh = H - G
                let gl = simd_length(gh)
                if gl > 1e-5 { gh /= gl } else { gh = tgtA }
                H = G + gh * (Self.headAt - Self.gripAt)
                E = G - gh * Self.gripAt
                // 머리가 그릇·윗면에 닿음: 밖으로 밀고, 그릇 쪽으로 가던 빠르기는 30%만 튕김
                let (p, nrm, gap, _) = push(H, Self.headR)
                if gap < hitGap { hitGap = gap; hitN = nrm }
                if gap <= 0.003, let n2 = nrm { contactN = n2 } else if gap > 0.01 { contactN = nil }
                if simd_length(p) > 1e-6 {
                    let pn = simd_normalize(p)
                    let into = -simd_dot(Hv - Gv, pn)
                    if let n2 = nrm, !touching, gap <= 0.002 {
                        let sp = -simd_dot(Hv, n2)
                        touching = true
                        let rx = simd_length(SIMD2<Float>(H.x, H.z))
                        if sp > 0.05 && (abs(n2.y) < 0.8 || rx > 0.065) { strike(sp) }     // 옆면·테두리 (그릇 위 가운데·방석은 소리 없음)
                    }
                    H += p
                    if into > 0 { Hv += pn * into * (rigid ? 1.45 : 1.3) }      // 그릇 쪽 빠르기를 뒤집어 튕김 (직접 쥠: 45%)
                }
                // 자루가 그릇·윗면을 뚫으면 쥔 자리째 밀어냄 (손이 그릇 속으로 들어가도 말렛은 겉에 머묾)
                let e0 = E, h0 = H
                stickPush()
                let (pe, _, _, _) = push(E, Self.stickR)
                E += pe
                if simd_length(E - e0) > 1e-6 || simd_length(H - h0) > 1e-6, simd_length(H - E) > 1e-4 {
                    G = E + simd_normalize(H - E) * Self.gripAt
                }
                if gap > 0.01 { touching = false }
            }
            tgtPrev = tg
            rubCheck(hitN, hitGap, fdt)
            place()
        } else if !sleeping && fdt > 0 {
            // 놓은 말렛: 두 점이 떨어지고 막대로 이어짐 (Verlet 비슷하게 1/240초씩)
            let n = max(1, Int((fdt / (1.0 / 240)).rounded(.up)))
            let h = fdt / Float(n)
            for _ in 0..<n {
                Ev.y -= 9.8 * h; Hv.y -= 9.8 * h
                // 거의 곧게 선 채 한 점으로 닿으면 쓰러짐 (완벽히 균형 잡혀 서 있지 않게)
                let dEH = H - E
                let ax = simd_length(dEH) > 1e-4 ? dEH / simd_length(dEH) : SIMD3<Float>(1, 0, 0)
                if abs(ax.y) > 0.85 {
                    var hz = SIMD3<Float>(ax.x, 0, ax.z)
                    hz = simd_length(hz) > 1e-4 ? simd_normalize(hz) : SIMD3<Float>(0.7, 0, 0.7)
                    if ax.y > 0 { Hv += hz * 0.6 * h } else { Ev -= hz * 0.6 * h }
                }
                let e0 = E, h0 = H
                E += Ev * h; H += Hv * h
                for _ in 0..<2 {
                    rod()
                    let (pe, _, _, ge) = push(E, Self.stickR)
                    let (ph, nh, gap, gh) = push(H, Self.headR)
                    E += pe; H += ph
                    stickPush()
                    // 닿은 점은 미끄러짐을 줄임 (마찰), 그릇에 닿은 머리는 바깥으로 살짝 굴러 내려감
                    if let nn = nh, gap < 0.002, nn.y > 0.2 { Hv += SIMD3<Float>(nn.x, 0, nn.z) * 0.02 }
                    _ = ge; _ = gh
                }
                // 빠르기는 실제로 옮겨진 만큼 (부딪혀 막힌 쪽은 사라짐) + 윗면·바닥에 닿은 점은 마찰로 미끄러짐이 줄어듦
                Ev = (E - e0) / h; Hv = (H - h0) / h
                for v in [0, 1] {                                              // 20m/s 넘게는 빠르지 않게 (값이 튀어 커지지 않게)
                    let l = simd_length(v == 0 ? Ev : Hv)
                    if l > 20 { if v == 0 { Ev *= 20 / l } else { Hv *= 20 / l } }
                }
                let k = exp(-10 * h)
                if E.y <= groundL(E) + Self.stickR + 0.002 { Ev.x *= k; Ev.z *= k }
                if H.y <= groundL(H) + Self.headR + 0.002 { Hv.x *= k; Hv.z *= k }
            }
            let still = simd_length(Ev) < 0.03 && simd_length(Hv) < 0.03
            calm = still ? calm + fdt : 0
            if calm > 0.4 {
                sleeping = true; Ev = .zero; Hv = .zero
                // 그릇 위·속에 걸쳐 멈췄으면 그릇 옆 제자리로 내려놓음 (그릇 위에 말렛이 얹혀 있지 않게)
                // (실제로 그릇·방석에 닿아 걸쳐 있을 때만 — 0.5.57은 곁에 누워 있어도 옮겨서, 옮기는 길에 그릇을 뚫고 지나갔음)
                func onBowl(_ x: SIMD3<Float>, _ r: Float) -> Bool { Self.bowlDist(x).0 < r + 0.004 }
                if onBowl(E, Self.stickR) || onBowl(H, Self.headR) || onBowl((E + H) / 2, Self.stickR) { tidy = 0; tidyFrom = mallet.transform }
            }
            place()
            if sing > 0 { sing = max(0, sing - dt * 0.6); updateSing() }
        } else if tidy < 1 {
            tidy = min(1, tidy + dt / 0.8)
            let k = tidy * tidy * (3 - 2 * tidy)
            // 그릇 위로 들어 올렸다가(그릇 높이 + 12cm) 제자리에 내려놓음 — 곧게 옮기면 그릇을 뚫고 지나감
            let lift = sin(k * .pi) * max(0, Self.lift + 0.12 - min(tidyFrom.translation.y, rest.translation.y))
            mallet.transform = Transform(scale: .one, rotation: simd_slerp(tidyFrom.rotation, rest.rotation, k),
                                         translation: tidyFrom.translation + (rest.translation - tidyFrom.translation) * k + SIMD3<Float>(0, lift, 0))
        } else if sing > 0 {
            sing = max(0, sing - dt * 0.6); updateSing()
        }
        // 친 뒤 아주 살짝 떨림 (보일 듯 말 듯)
        if ring > 0.001 {
            ring *= exp(-dt * 1.2)
            let w = 1 + 0.004 * ring * sin(t * 2 * .pi * 9)
            bowl.scale = SIMD3<Float>(w, 1, 2 - w)
        } else if bowl.scale != .one { bowl.scale = .one }
    }

    /// 두 점으로 말렛 엔티티를 놓음 (자루 끝이 원점, 축 +x 가 머리 쪽)
    private func place() {
        func ok(_ v: SIMD3<Float>) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite && simd_length(v) < 50 }
        guard ok(E), ok(H), ok(G), ok(Ev), ok(Hv), simd_distance(E, H) > 0.05 else {
            // 계산이 망가졌으면(0으로 나눔 등) 제자리로 — 엔티티 자리에 NaN 이 들어가면 앱이 강제 종료될 수 있음
            E = rest.translation; H = rest.translation + rest.rotation.act(SIMD3<Float>(Self.headAt, 0, 0))
            Ev = .zero; Hv = .zero; Gv = .zero; G = E
            held = false; tgtG = nil; sleeping = true
            mallet.transform = rest
            return
        }
        let d = H - E
        let ax = simd_length(d) > 1e-5 ? d / simd_length(d) : SIMD3<Float>(1, 0, 0)
        mallet.transform = Transform(scale: .one, rotation: simd_quatf(from: SIMD3<Float>(1, 0, 0), to: ax), translation: E)
    }

    /// 문지르기: 머리가 테두리 아래 바깥 겉면에 닿은 채 겉면을 따라 움직이면 노래가 차오름
    private func rubCheck(_ n: SIMD3<Float>?, _ gap: Float, _ dt: Float) {
        var rubbing = false
        if let n, gap <= 0.003 {
            let y = H.y - Self.lift
            let tang = Hv - n * simd_dot(Hv, n)
            if abs(n.y) < 0.6 && y > 0.045 && simd_length(tang) > 0.06 { rubbing = true }
        }
        sing = rubbing ? min(1, sing + dt * 0.35) : max(0, sing - dt * 0.6)
        updateSing()
    }

    /// 점(그릇 자리 기준)에서 그릇 껍데기까지 부호 있는 거리와 바깥 쪽 방향
    static func bowlDist(_ x: SIMD3<Float>) -> (Float, SIMD3<Float>) {
        let rxz = simd_length(SIMD2<Float>(x.x, x.z))
        let radial = rxz > 1e-4 ? SIMD3<Float>(x.x / rxz, 0, x.z / rxz) : SIMD3<Float>(1, 0, 0)
        let (sd, nrm) = sdSolid(SIMD2<Float>(rxz, x.y - lift))
        var best = sd
        var n3 = radial * nrm.x + SIMD3<Float>(0, nrm.y, 0)
        // 방석 고리
        let q = SIMD2<Float>(rxz - cushionR, x.y - cushionY)
        let ql = simd_length(q)
        let dc = ql - cushionT
        if dc < best {
            best = dc
            n3 = ql > 1e-5 ? radial * (q.x / ql) + SIMD3<Float>(0, q.y / ql, 0) : SIMD3<Float>(0, 1, 0)
        }
        let l = simd_length(n3)
        return (best, l > 1e-5 ? n3 / l : SIMD3<Float>(0, 1, 0))
    }

    /// 꽉 찬 단면(가운데 축까지 닫힘)까지 부호 있는 거리 — 가운데 축 선은 겉면이 아니므로 거리에서 뺌
    static func sdSolid(_ p: SIMD2<Float>) -> (Float, SIMD2<Float>) {
        let poly = solid + [solid[0]]
        var best: Float = .infinity
        var dir = SIMD2<Float>(0, 1)
        var inside = false
        for i in 0..<(poly.count - 1) {
            let a = poly[i], b = poly[i + 1]
            let ab = b - a
            if (a.y > p.y) != (b.y > p.y) {
                let x = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if p.x < x { inside.toggle() }
            }
            if a.x == 0 && b.x == 0 { continue }                     // 가운데 축
            let tt = max(0, min(1, simd_dot(p - a, ab) / max(1e-9, simd_length_squared(ab))))
            let cpt = a + ab * tt
            let d = simd_distance(p, cpt)
            if d < best {
                best = d
                dir = d > 1e-6 ? (p - cpt) / d : SIMD2<Float>(-ab.y, ab.x) / max(1e-6, simd_length(ab))
            }
        }
        if inside { return (-best, -dir) }
        return (best, dir)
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

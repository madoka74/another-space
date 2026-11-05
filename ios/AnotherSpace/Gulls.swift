import Foundation
import UIKit
import RealityKit
import simd

/// 바다: 가까이 오는 검은머리갈매기 몇 마리 (멀리 도는 무리는 Scenery.addBirds 그대로).
/// 집 둘레 가까이(6~14m, 4~9m 높이)를 날다가, 바깥 쪽에서 낮게 내려와 가까운 모래사장(어느 방에서든 1.5m 넘게 밖)에 내려앉고,
/// 서서 고개를 돌리거나 몇 걸음 걷다가 다시 날아오름. 내가(2.5m)·블랭키씨가(2m) 다가오면 바로 날아오름.
/// 서 있는 모습은 사용자가 준 사진 기준: 흰 몸·가슴, 검은 두건 머리(흰 눈테), 붉은 부리·다리, 옅은 잿빛 접은 날개, 꼬리 너머로 검은 날개 끝.
/// 좌표는 세계(저장 좌표). 몸 길이 38cm, 날개 편 폭 1m
@MainActor
final class BeachGulls {
    let root = Entity()
    struct Env {
        let center: SIMD3<Float>
        let ground: Float
        let inner: Float                                     // 모래사장 안쪽 반지름 (집에서 이만큼은 떨어져 앉음)
        let outer: Float                                     // 물가 반지름
        let free: (SIMD3<Float>, Float) -> Bool
        let look: LookMode
    }
    private enum State { case fly, approach, land, stand, takeoff }
    private final class Gull {
        let e = Entity()                                     // 몸 (머리 = -z)
        let wingsUp = Entity()                               // 편 날개 둘 (날 때)
        let wingL = Entity(), wingR = Entity()
        let folded = Entity()                                // 접은 날개 (설 때)
        let legs = Entity()
        let head = Entity()
        var state: State = .fly
        var p = SIMD3<Float>(0, 0, 0)
        var v = SIMD3<Float>(0, 0, 0)
        var yaw: Float = 0, bank: Float = 0, pitch: Float = 0
        var orbitA: Float = 0, orbitR: Float = 10, orbitH: Float = 6, orbitDir: Float = 1
        var spot = SIMD3<Float>(0, 0, 0)                      // 내려앉을 자리
        var entry = SIMD3<Float>(0, 0, 0)                     // 내려오기 시작할 자리 (바깥 쪽 위)
        var timer: Float = 0
        var flapPh: Float = 0
        var flapAmp: Float = 0.6
        var headYaw: Float = 0, headWant: Float = 0
        var walkTo: SIMD3<Float>?
        var phase: Float = 0
        var callT: Float = Float.random(in: 3...12)
        var glideT: Float = 0
        var segEnd: Float = -1
    }
    private var gulls: [Gull] = []
    private let env: Env
    private var t: Float = 0
    var viewer: SIMD3<Float>?
    var others: [SIMD3<Float>] = []                          // 블랭키씨 자리
    /// 지금 보이는 자리 (해파리가 비켜 가게)
    var positions: [SIMD3<Float>] { gulls.map { $0.e.position(relativeTo: root) } }

    init(_ env: Env, count: Int) {
        self.env = env
        let line = env.look == .line
        func mat(_ c: SIMD3<Float>) -> RealityKit.Material { line ? (c.x < 0.3 ? Ink.line : Ink.paper(0)) : UnlitMaterial(color: Tex.color(c)) }
        let white = mat([0.96, 0.96, 0.95]), grey = mat([0.76, 0.78, 0.8]), black = mat([0.07, 0.07, 0.08]), red = mat([0.62, 0.12, 0.1])
        func ell(_ r: SIMD3<Float>, _ m: RealityKit.Material, at p: SIMD3<Float>, rot: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0]), to parent: Entity) {
            let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
            e.scale = r
            e.position = p
            e.orientation = rot
            parent.addChild(e)
        }
        func wingMesh(tip: Bool) -> MeshResource? {
            var g = Geo()
            if tip {
                g.quad(SIMD3<Float>(0.36, 0.0, -0.05), SIMD3<Float>(0.5, -0.01, -0.01), SIMD3<Float>(0.49, -0.01, 0.02), SIMD3<Float>(0.36, 0.0, 0.05), .zero, .zero, .zero, .zero)
            } else {
                g.quad(SIMD3<Float>(0.03, 0, -0.06), SIMD3<Float>(0.2, 0.01, -0.07), SIMD3<Float>(0.2, 0.01, 0.07), SIMD3<Float>(0.03, 0, 0.08), .zero, .zero, .zero, .zero)
                g.quad(SIMD3<Float>(0.2, 0.01, -0.07), SIMD3<Float>(0.36, 0.0, -0.05), SIMD3<Float>(0.36, 0.0, 0.05), SIMD3<Float>(0.2, 0.01, 0.07), .zero, .zero, .zero, .zero)
            }
            return g.mesh(tip ? "gullWingTip" : "gullWingIn")
        }
        let wIn = wingMesh(tip: false), wTip = wingMesh(tip: true)
        for i in 0..<count {
            let gl = Gull()
            // 몸: 흰 몸통(가슴이 둥글게), 꼬리 쪽으로 가늘게
            ell([0.055, 0.058, 0.13], white, at: [0, 0, 0], to: gl.e)
            ell([0.035, 0.03, 0.07], white, at: [0, 0.008, 0.11], to: gl.e)
            // 가슴·목: 몸에서 머리까지 매끈하게 이어 올라감 (0.5.55는 머리 밑에 따로 붙인 흰 목이 불룩하게 보였음)
            ell([0.047, 0.046, 0.06], white, at: [0, 0.022, -0.075], to: gl.e)
            // 머리: 검은 두건이 목 위까지 넉넉히 덮음 (사진처럼) + 흰 눈테 + 짙은 부리
            gl.head.position = [0, 0.07, -0.1]
            gl.e.addChild(gl.head)
            ell([0.034, 0.034, 0.042], black, at: [0, 0, 0], to: gl.head)
            ell([0.039, 0.032, 0.04], black, at: [0, -0.03, 0.008], to: gl.head)
            for s: Float in [1, -1] {
                ell([0.004, 0.006, 0.006], white, at: [s * 0.029, 0.008, -0.014], to: gl.head)   // 눈 둘레 흰 테
                ell([0.002, 0.003, 0.003], black, at: [s * 0.0325, 0.008, -0.014], to: gl.head)
            }
            let bill = ModelEntity(mesh: .generateCone(height: 0.038, radius: 0.0055), materials: [mat([0.22, 0.06, 0.06])])
            bill.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            bill.position = [0, -0.004, -0.058]
            gl.head.addChild(bill)
            // 접은 날개: 옅은 잿빛이 등을 덮고 꼬리 너머로 검은 날개 끝
            for s: Float in [1, -1] {
                ell([0.03, 0.03, 0.14], grey, at: [s * 0.042, 0.025, 0.04], rot: simd_quatf(angle: s * 0.08, axis: [0, 1, 0]), to: gl.folded)
                ell([0.013, 0.01, 0.08], black, at: [s * 0.018, 0.03, 0.2], rot: simd_quatf(angle: s * 0.05, axis: [0, 1, 0]) * simd_quatf(angle: -0.12, axis: [1, 0, 0]), to: gl.folded)
            }
            gl.e.addChild(gl.folded)
            // 다리 (붉은 갈색) + 발
            for s: Float in [1, -1] {
                let leg = ModelEntity(mesh: .generateCylinder(height: 0.075, radius: 0.0045), materials: [red])
                leg.position = [s * 0.018, -0.075, 0.0]
                gl.legs.addChild(leg)
                ell([0.013, 0.003, 0.02], red, at: [s * 0.018, -0.112, -0.008], to: gl.legs)
            }
            gl.e.addChild(gl.legs)
            // 편 날개 (오른쪽 = +x, 왼쪽은 거울)
            for (w, s) in [(gl.wingR, Float(1)), (gl.wingL, Float(-1))] {
                if let m = wIn { w.addChild(ModelEntity(mesh: m, materials: [grey])) }
                if let m = wTip { w.addChild(ModelEntity(mesh: m, materials: [black])) }
                w.scale = [s, 1, 1]
                w.position = [s * 0.02, 0.03, -0.01]
                gl.wingsUp.addChild(w)
            }
            gl.e.addChild(gl.wingsUp)
            if line { for case let m as ModelEntity in gl.e.children { Ink.hull(m, width: 0.004) } }
            gl.orbitA = Float(i) / Float(max(1, count)) * 2 * .pi + Float.random(in: 0...1)
            gl.orbitR = Float.random(in: 6...13) + env.inner * 0.5
            gl.orbitH = Float.random(in: 4.5...8.5)
            gl.orbitDir = Bool.random() ? 1 : -1
            gl.phase = Float.random(in: 0...10)
            gl.p = orbitPoint(gl)
            gl.timer = Float.random(in: 6...20)
            gl.e.position = gl.p
            root.addChild(gl.e)
            gulls.append(gl)
        }
    }

    private func orbitPoint(_ g: Gull) -> SIMD3<Float> {
        SIMD3<Float>(env.center.x + cos(g.orbitA) * g.orbitR, env.ground + g.orbitH + 0.8 * sin(g.orbitA * 2 + g.phase), env.center.z + sin(g.orbitA) * g.orbitR)
    }

    /// 내려앉을 모래사장 자리: 집 둘레 inner~outer, 어느 방에서든 1.5m 넘게 밖, 다른 갈매기와 1m 넘게
    private func pickSpot(_ g: Gull) -> SIMD3<Float>? {
        for _ in 0..<16 {
            let a = Float.random(in: 0...(2 * .pi))
            let r = Float.random(in: env.inner...max(env.inner + 0.5, env.outer))
            let q = SIMD3<Float>(env.center.x + cos(a) * r, env.ground, env.center.z + sin(a) * r)
            guard env.free(q, 1.5) else { continue }
            if gulls.contains(where: { $0 !== g && $0.state != .fly && simd_distance($0.spot, q) < 1 }) { continue }
            if let me = viewer, simd_distance(SIMD2<Float>(me.x, me.z), SIMD2<Float>(q.x, q.z)) < 3 { continue }
            return q
        }
        return nil
    }

    private func steer(_ g: Gull, to target: SIMD3<Float>, speed: Float, turn: Float, _ dt: Float) {
        let d = target - g.p
        let want = simd_length(d) > 0.01 ? simd_normalize(d) * speed : .zero
        g.v += (want - g.v) * min(1, dt * turn)
        g.p += g.v * dt
    }

    private func step(_ g: Gull, _ dt: Float) {
        g.timer -= dt
        let flying = g.state != .stand
        switch g.state {
        case .fly:
            // 바닷바람을 타고 천천히 미끄러지듯(3m/s, 날갯짓은 가끔 느리게) — 화면이 초당 45번만 바뀌면 빠르게 지나는 것은 두 겹으로 보이므로
            // 눈으로 따라가도 한 장면 사이 움직임이 작게 (해파리·요트가 겹쳐 보이지 않는 것과 같은 까닭)
            g.orbitA += g.orbitDir * dt * 3.0 / max(4, g.orbitR)
            steer(g, to: orbitPoint(g), speed: 3.0, turn: 1.2, dt)
            g.glideT += dt
            g.flapAmp = sin(g.glideT * 0.35 + g.phase) > -0.3 ? 0.04 : 0.45
            if g.timer <= 0 {
                if let s = pickSpot(g) {
                    g.spot = s
                    var out = s - env.center; out.y = 0
                    out = simd_length(out) > 0.01 ? simd_normalize(out) : SIMD3<Float>(1, 0, 0)
                    g.entry = s + out * 7 + SIMD3<Float>(0, 3.5, 0)             // 바깥(물 쪽) 위에서 집 쪽을 보며 내려옴 (방 앞을 지나지 않게)
                    g.state = .approach
                } else { g.timer = 5 }
            }
        case .approach:
            steer(g, to: g.entry, speed: 3.0, turn: 1.2, dt)
            g.flapAmp = 0.35
            if simd_distance(g.p, g.entry) < 1.2 { g.state = .land }
        case .land:
            // 날갯짓을 크게 하며 속도를 줄이고 다리를 내림
            let to = g.spot + SIMD3<Float>(0, 0.115, 0) - g.p
            let dist = simd_length(to)
            let sp = max(0.6, min(5, dist * 1.1))
            steer(g, to: g.spot + SIMD3<Float>(0, 0.115, 0), speed: sp, turn: 2.2, dt)
            g.flapAmp = dist < 2 ? 0.9 : 0.3
            if dist < 0.08 {
                g.p = g.spot + SIMD3<Float>(0, 0.115, 0)
                g.v = .zero
                g.state = .stand
                g.timer = Float.random(in: 10...28)
            }
        case .stand:
            // 서서 고개를 돌리고, 가끔 몇 걸음
            if abs(g.headYaw - g.headWant) < 0.05 && Float.random(in: 0...1) < dt * 0.5 { g.headWant = Float.random(in: -0.9...0.9) }
            g.headYaw += (g.headWant - g.headYaw) * min(1, dt * 5)
            if g.walkTo == nil && Float.random(in: 0...1) < dt * 0.12 {
                let a = Float.random(in: 0...(2 * .pi))
                let q = g.p + SIMD3<Float>(cos(a), 0, sin(a)) * Float.random(in: 0.2...0.5)
                if env.free(SIMD3<Float>(q.x, env.ground, q.z), 1.5) { g.walkTo = q }
            }
            if let w = g.walkTo {
                let d = w - g.p
                if simd_length(d) < 0.02 { g.walkTo = nil } else {
                    let want = atan2(-d.x, -d.z)
                    g.yaw += BK.adiff(want, g.yaw) * min(1, dt * 6)
                    g.p += simd_normalize(d) * min(simd_length(d), 0.35 * dt)
                    g.p.y = env.ground + 0.115 + 0.006 * abs(sin(t * 14))    // 걸음마다 살짝 오르내림
                }
            }
            var scared = false
            if let me = viewer, simd_distance(SIMD2<Float>(me.x, me.z), SIMD2<Float>(g.p.x, g.p.z)) < 2.5 { scared = true }
            if others.contains(where: { simd_distance(SIMD2<Float>($0.x, $0.z), SIMD2<Float>(g.p.x, g.p.z)) < 2 }) { scared = true }
            if g.timer <= 0 || scared {
                g.state = .takeoff
                if scared || Bool.random() { g.callT = 0.15 }                // 놀라 날아오르며 울음
                var out = g.p - env.center; out.y = 0
                out = simd_length(out) > 0.01 ? simd_normalize(out) : SIMD3<Float>(1, 0, 0)
                g.entry = g.p + out * 6 + SIMD3<Float>(0, 4, 0)            // 바깥(물 쪽) 위로 날아오름
                g.v = out * 0.5 + SIMD3<Float>(0, 1.2, 0)
            }
        case .takeoff:
            steer(g, to: g.entry, speed: 3.2, turn: 1.5, dt)
            g.flapAmp = 0.95
            if simd_distance(g.p, g.entry) < 1 {
                g.state = .fly
                g.timer = Float.random(in: 12...35)
                // 지금 자리에서 가장 가까운 둘레 각도로 이어 돎
                g.orbitA = atan2(g.p.z - env.center.z, g.p.x - env.center.x)
            }
        }
        // 몸 방향: 나는 쪽(머리 = -z), 돌 때 기울임
        if flying, simd_length(SIMD2<Float>(g.v.x, g.v.z)) > 0.2 {
            let want = atan2(-g.v.x, -g.v.z)
            let dy = BK.adiff(want, g.yaw)
            g.yaw += dy * min(1, dt * 4)
            g.bank += (max(-0.6, min(0.6, -dy * 2)) - g.bank) * min(1, dt * 3)
            let climb = atan2(g.v.y, max(0.3, simd_length(SIMD2<Float>(g.v.x, g.v.z))))
            g.pitch += (climb * 0.6 - g.pitch) * min(1, dt * 3)
        } else {
            g.bank *= max(0, 1 - dt * 4)
            g.pitch += (0.2 - g.pitch) * min(1, dt * 4)                        // 서면 가슴을 들고 꼬리를 내림 (사진처럼)
        }
        if flying { g.flapPh += dt * (g.flapAmp > 0.1 ? 6 : 1.5) }            // 날갯짓 1초에 한 번 남짓 (빠른 날갯짓도 두 겹으로 보임)
    }

    /// 지금 몸 자세 (세계 기준)·날개 각도
    private func pose(_ g: Gull) -> (Transform, Float) {
        let q = simd_quatf(angle: g.yaw, axis: [0, 1, 0]) * simd_quatf(angle: g.pitch, axis: [1, 0, 0]) * simd_quatf(angle: g.bank, axis: [0, 0, 1])
        return (Transform(scale: .one, rotation: q, translation: g.p), g.flapAmp * sin(g.flapPh) + 0.1)
    }

    /// 보이는 모양을 지금 상태에 맞춤 (편 날개·접은 날개·다리)
    private func look(_ g: Gull, as st: State? = nil) {
        let state = st ?? g.state
        let flying = state != .stand
        g.wingsUp.isEnabled = flying
        g.folded.isEnabled = !flying
        g.legs.isEnabled = state == .stand || state == .land
        g.head.orientation = simd_quatf(angle: flying ? 0 : g.headYaw, axis: [0, 1, 0]) * simd_quatf(angle: flying ? 0 : -g.pitch, axis: [1, 0, 0])
        g.legs.orientation = simd_quatf(angle: -g.pitch, axis: [1, 0, 0])            // 다리는 곧게 아래로
    }

    /// 나는 동안: 앞으로 최대 4초(또는 상태가 바뀔 때까지)를 1/60초 간격으로 미리 계산해 RealityKit 애니메이션으로 맡김 —
    /// RealityKit이 화면마다 그 사이를 이어 그리므로 앱 갱신이 45번/초여도 두 겹으로 보이지 않음 (먼 새 무리와 같은 방식, 기준서 5-0).
    /// 0.5.56은 앱 갱신마다 move(to:)를 다시 맡겨, 맡길 때마다 앞 움직임이 끊겨 새로 시작하며 그대로 두 겹이었음
    private func flySegment(_ g: Gull) {
        let fdt: Float = 1.0 / 60
        let st0 = g.state
        var body: [Transform] = [pose(g).0]
        var wr: [Transform] = [], wl: [Transform] = []
        func wings(_ a: Float) {
            wr.append(Transform(scale: g.wingR.scale, rotation: simd_quatf(angle: a, axis: [0, 0, 1]), translation: g.wingR.position))
            wl.append(Transform(scale: g.wingL.scale, rotation: simd_quatf(angle: -a, axis: [0, 0, 1]), translation: g.wingL.position))
        }
        wings(pose(g).1)
        var n = 0
        while n < 240 {
            step(g, fdt)
            n += 1
            let (tr, a) = pose(g)
            body.append(tr); wings(a)
            if g.state != st0 { break }
        }
        let dur = Float(n) * fdt
        func play(_ e: Entity, _ fr: [Transform]) {
            let anim = SampledAnimation<Transform>(frames: fr, name: "gull", tweenMode: .linear, frameInterval: fdt, isAdditive: false,
                                                   bindTarget: .transform, fillMode: .forwards)
            if let r = try? AnimationResource.generate(with: anim) { e.playAnimation(r) }
        }
        look(g, as: st0)
        play(g.e, body); play(g.wingR, wr); play(g.wingL, wl)
        g.segEnd = t + dur
    }

    func tick(_ dt: Float) {
        guard dt > 0 else { return }
        t += dt
        for g in gulls {
            if g.state == .stand {
                // 서 있을 땐 느리게(고개 돌림·몇 걸음) — 매 화면 바로
                step(g, dt)
                if g.state == .stand {
                    g.e.stopAllAnimations()
                    g.e.transform = pose(g).0
                    look(g)
                } else {
                    flySegment(g)                                            // 날아오름
                }
            } else if t >= g.segEnd {
                if g.state == .stand { g.e.stopAllAnimations(); g.e.transform = pose(g).0; look(g) } else { flySegment(g) }
            }
            // 울음: 날 때 가끔(5~18초), 날아오를 때 놀라서, 서 있을 땐 드물게. 들리되 거슬리지 않게 (그 자리에서, 멀수록 작게)
            g.callT -= dt
            if g.callT <= 0 {
                let flying = g.state != .stand
                g.callT = flying ? Float.random(in: 5...18) : Float.random(in: 20...45)
                if let n = Sfx.pick(["gull_call1", "gull_call2", "gull_call3", "gull_call4"]) {
                    Sfx.play(n, in: root, at: g.e.position(relativeTo: root), gain: flying ? -9 : -13, life: 3, rolloff: 0.7,
                             speed: Double(Float.random(in: 0.94...1.06)))
                }
            }
        }
    }
}

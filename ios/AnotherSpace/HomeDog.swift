import Foundation
import UIKit
import RealityKit
import simd

/// 시골 테마의 강아지 '설이' (갈색 곱슬 토이 푸들 느낌의 선 그림 카툰 — 큰 머리·늘어진 귀, 다리는 몸과 한 덩어리). 고양이 방울이와 같은 방식(그림 판이 늘 나를 바라보고,
/// 가까이서 내려다볼 땐 판이 내 눈 쪽으로 젖혀짐)이지만 성격이 다름:
/// - 활발하게 이곳저곳 돌아다니고(킁킁 냄새 맡으며), 소파·침대처럼 낮은 가구(30~65cm)엔 폴짝 올라가 엎드리기도 함. 늘 내 시야 근처
/// - 혼자서: 앉아 꼬리 흔들기, 헥헥, 땅 파기, 벌러덩, 엎드리기, 놀자 자세(엉덩이 들기), 우다다, 가끔 아우우 하울링
/// - 막대 놀이: 막대를 엄지·검지로 집으면(손에 붙어 따라옴) 설이가 앞에 와서 놀자 자세로 들썩이며 기다림 →
///   던지면(손을 휘두른 빠르기 그대로) 막대가 날아가 떨어지고, 달려가 물어 와 발치에 놓음. 막대를 톡 치면 물어서 가져다줌
/// - 나와 놀기: 가만히 서 있으면 발치에 와서 마주 보고 앉아 헥헥, 앉으면 옆에 엎드렸다 잠, 손을 내밀면 킁킁 냄새 맡음(♥),
///   손을 빠르게 흔들면 신나서 뛰어오름, 오래 바라보면 고개를 갸웃하며 낑
/// - 톡 치면: 꼬리 흔들며 헥헥(♥), 손 주기, 벌러덩, 폴짝, 놀자 자세+멍, 고개 갸웃, 아우우. 자꾸 치면 화내지 않고 신나서 우다다
@MainActor
final class HomeDog {
    typealias Ctx = HomeCat.Ctx

    let root = Entity()
    let propRoot = Entity()                      // 막대 (저장 좌표)
    private(set) var done = false
    private let card = ModelEntity()
    private let bubble = ModelEntity()
    private var shadow: ModelEntity?
    private let look: LookMode
    private var mats: [String: UnlitMaterial] = [:]
    private var pending: [String] = []
    private static let size: Float = 0.56        // 그림 판 크기 (작은 강아지 — 예전 0.72는 강아지 느낌에 비해 컸음)

    private enum Act {
        case sit, walk, lie, sleep, sniff, dig, roll, bow, jump, bark, howl, pant, tilt, paw, love, fetch, bring, wait,
             jumpUp, onTop, jumpDown, enter, leave,
             spin,                                       // 제 꼬리를 쫓아 빙글빙글
             beg,                                        // 뒷다리로 서서 앞발을 모으고 통통 (재롱)
             shake,                                      // 몸을 부르르 털기
             scratch,                                    // 앉아서 뒷발로 귀 긁기
             stretch,                                    // 앞으로 쭉 기지개
             yawn,                                       // 하품
             playDead,                                   // 벌러덩 누워 꼼짝 않기 (빵!)
             pounce                                      // 막대를 향해 살금살금 다가가다 폴짝 덮침
    }
    /// 이어서 할 일 (한 동작이 끝나 '앉기'로 돌아갈 때 대신 이어 함 — 여러 동작을 엮은 놀이)
    private enum Step { case act(Act, Float), walk(SIMD2<Float>, Act, Float, Bool) }
    private var queue: [Step] = []
    private var draining = false
    /// 같은 것만 되풀이하지 않게: 요즘 고른 것(5개)은 덜 고름. 기분(1~2분마다 바뀜)에 따라 고르는 것이 달라짐
    private enum Mood { case playful, lazy, curious, cuddly }
    private var mood: Mood = .playful
    private var moodT: Float = 0
    private var recent: [String] = []
    private var wig: Float = 0                                  // 몸 떨기·긁기 (그림 판 좌우 흔들림)
    private var standUp: Float = 0                              // 뒷다리로 섬 (그림 판을 위로 늘림)
    private var pounceFrom = SIMD2<Float>(0, 0), pounceTo = SIMD2<Float>(0, 0)
    private var act: Act = .enter
    private var actT: Float = 0
    private var actDur: Float = 1
    private var pos: SIMD2<Float>
    private var elev: Float = 0                  // 가구 위면 그 높이
    private var hop: Float = 0
    private var face: Float = 1
    private var turnFrom: Float = 1
    private var turnT: Float = -1
    private var frontal = false
    private var moveDir = SIMD2<Float>(1, 0)
    private var goal: SIMD2<Float>?
    private var running = false
    private var then: Act = .sit
    private var thenDur: Float = 3
    private var sniffing = false
    private var jumpFrom = SIMD3<Float>(0, 0, 0), jumpTo = SIMD3<Float>(0, 0, 0)
    private var t: Float = 0
    private var frameT: Float = 0
    private var blinkT: Float = 3
    private var hidden: Float = 0
    private var playUntil: Float = 0                        // 이때까지는 내가 막대로 놀아 주는 중 (톡·집기·던지기) — 그동안은 막대를 쫓느라 시야 밖에 있어도 됨
    private var gazeT: Float = 0
    private var voiceCool: Float = 3
    private var talkT: Float = 9
    private var tagT: Float = 0
    private var followT: Float = 0
    private var panting: Float = 0               // 뛰고 나면 한동안 헥헥
    private var lastHands: [SIMD3<Float>] = []
    private var pantLoop: AudioPlaybackController?
    private var pantOn = false
    private var opacity: Float = 0
    private var floorY: Float = 0
    private var yaw: Float = 0
    private var lastHead = SIMD3<Float>(0, 1.5, 0)
    private var lastDt: Float = 1 / 90
    private var taps: [Float] = []
    private var lastCtx: Ctx?
    // 막대
    private var stick: ModelEntity?
    private var stickPos = SIMD2<Float>(0, 0)               // 바닥에 놓인 자리
    private var stickYaw: Float = 0.6
    private var carrying = false
    private var stickHeld = false                           // 내가 손으로 집고 있음
    private var heldAt = SIMD3<Float>(0, 0, 0)
    private var stickAir: (SIMD3<Float>, SIMD3<Float>)?     // 날아가는 중 (자리, 빠르기)
    private var stickSpin: Float = 0
    private var heldRot: simd_quatf?                                  // 손에 쥔 막대의 방향 (쥔 손을 그대로 따름)
    private var airRot: simd_quatf?, airSpin = SIMD3<Float>(0, 0, 0)  // 던진 막대: 방향과 도는 빠르기 (손이 돌던 그대로)
    /// 손으로 직접 잡는 판정용 (ExploreSession)
    var stickEntity: Entity? { stick }
    private var pickT: Float = 0                            // 막대 앞에서 고개 숙여 무는 중
    private var nav = PetNav()                              // 막대·나에게 가는 길 (가구를 돌아서)
    private var fetchRest: Float = 0                        // 이때까지는 혼자 막대 놀이를 고르지 않음 (막대가 닿지 않는 곳에 있어 포기했을 때)
    private var wantFetch = false                           // 가구 위에서 막대를 보면 내려와서 가져옴
    private var seekAt: Float = 0                           // 이때까지는 '시야 밖 → 보이는 자리로'를 다시 고르지 않음 (갈 곳이 없거나 막혔을 때)
    private var route: [SIMD2<Float>] = []                  // 이어서 들를 자리 (내 둘레를 빙 도는 우다다)
    private var spinT: Float = 0
    private var landT: Float = -10
    private var reachCache: PetReach?
    private var reachT: Float = -10
    // 말풍선
    private var bubbleT: Float = -1
    private var bubbleDur: Float = 1.4

    private static let walkFrames = (0..<6).map { "dog_walk\($0)" }
    private static let runFrames = (0..<4).map { "dog_run\($0)" }
    private static let fwalkFrames = (0..<4).map { "dog_fwalk\($0)" }
    private static let bwalkFrames = (0..<4).map { "dog_bwalk\($0)" }
    private static let all: [String] = ["dog_sit0", "dog_sit1", "dog_blink", "dog_pant0", "dog_pant1", "dog_howl", "dog_paw", "dog_bark",
                                        "dog_sniff0", "dog_sniff1", "dog_lie0", "dog_lie1", "dog_sleep0", "dog_sleep1", "dog_bow0", "dog_bow1",
                                        "dog_jump0", "dog_jump1", "dog_roll0", "dog_roll1", "dog_dig0", "dog_dig1", "dog_stand0", "dog_stand1",
                                        "dog_fsit0", "dog_fsit1", "dog_fblink", "dog_ftilt", "dog_fhappy", "dog_bsit"]
                                       + walkFrames + runFrames + fwalkFrames + bwalkFrames + carryFrames
    /// 막대를 문 그림 (걷기·뛰기·앞·뒤)
    private static let carryFrames: [String] = {
        var l: [String] = []
        for i in 0..<6 { l.append("dog_cwalk\(i)") }
        for i in 0..<4 { l += ["dog_crun\(i)", "dog_cfwalk\(i)", "dog_cbwalk\(i)"] }
        return l
    }()
    private static let cwalkFrames: [String] = (0..<6).map { "dog_cwalk\($0)" }

    init(at p: SIMD2<Float>, floorY: Float, look: LookMode) {
        self.look = look
        self.pos = p
        self.floorY = floorY
        let s = Self.size
        var g = Geo()
        let y0: Float = -s * (26.0 / 512.0)                 // 발 맨 아래(그림의 486/512 줄 — 푸들 그림에서 잰 값)가 바닥에 닿게
        g.quad(SIMD3<Float>(-s / 2, y0, 0), SIMD3<Float>(s / 2, y0, 0), SIMD3<Float>(s / 2, y0 + s, 0), SIMD3<Float>(-s / 2, y0 + s, 0),
               SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
        if let m = g.mesh("dog") { card.model = ModelComponent(mesh: m, materials: [UnlitMaterial(color: .clear)]) }
        card.name = "homedog"
        // 탭 판은 얇게 (2cm) — 두꺼운 상자 앞면이 곁의 막대보다 앞에 있어 막대를 집으려 해도 강아지 탭이 되던 것 (HomeCat 참고)
        card.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [s * 0.74, s * 0.62, 0.02]).offsetBy(translation: [0, s * 0.31, 0])]))
        card.components.set(InputTargetComponent())
        root.addChild(card)
        var bq = Geo()
        let b: Float = 0.16
        bq.quad(SIMD3<Float>(-b / 2, 0, 0), SIMD3<Float>(b / 2, 0, 0), SIMD3<Float>(b / 2, b, 0), SIMD3<Float>(-b / 2, b, 0),
                SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
        if let m = bq.mesh("bubble") { bubble.model = ModelComponent(mesh: m, materials: [UnlitMaterial(color: .clear)]) }
        bubble.isEnabled = false
        root.addChild(bubble)
        var sg = Geo()
        let sw = s * 0.44, sd = s * 0.17
        sg.quad(SIMD3<Float>(-sw, 0.012, -sd), SIMD3<Float>(sw, 0.012, -sd), SIMD3<Float>(sw, 0.012, sd), SIMD3<Float>(-sw, 0.012, sd),
                SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))
        var sm = UnlitMaterial(color: UIColor(white: 0, alpha: 1))
        if let mask = Tex.get("glow_a", raw: true) {
            var mp = MaterialParameters.Texture(mask); mp.sampler = Tex.clamp
            sm.blending = .transparent(opacity: .init(scale: 0.42, texture: mp))      // 발밑이 바닥에 닿아 보이게 조금 짙게
            sm.writesDepth = false                 // 반투명 판이 뒤의 나무·물건을 네모나게 지우지 않게
        } else {
            sm.blending = .transparent(opacity: .init(floatLiteral: 0.15))
            sm.writesDepth = false                 // 반투명 판이 뒤의 나무·물건을 네모나게 지우지 않게
        }
        if let e = sg.entity("dogShadow", sm) { shadow = e; root.addChild(e) }
        root.position = SIMD3<Float>(p.x, floorY, p.y)
        // 그리는 순서: 포털(0번) 뒤에 그림자 → 몸 → 말풍선 (하늘·풍경 쪽에서 지워지지 않게)
        if let sh = shadow { Sorting.apply(sh, 27) }
        Sorting.apply(card, 28)
        Sorting.apply(bubble, 29)
        root.setOpacity(0)
        pending = Self.all
        show("dog_fwalk0")
        Sfx.play("dog_yip1", in: root, at: [0, 0.35, 0], gain: -4)
        emote("heart")
    }

    // MARK: 그림
    private func mat(_ n: String) -> UnlitMaterial {
        if let m = mats[n] { return m }
        var m = UnlitMaterial(color: .white)
        let mode: LookMode = look == .color ? .color : .mono
        if let tx = look == .line ? Tex.inked(n) : Tex.with(mode, { Tex.get(n) }) {      // 선 그림: 윤곽선만 검게, 칠은 흰 종이
            var p = MaterialParameters.Texture(tx); p.sampler = Tex.clamp
            m.color = .init(tint: .white, texture: p)
        }
        if let a = Tex.get(n + "_a", raw: true) {
            var p = MaterialParameters.Texture(a); p.sampler = Tex.clamp
            m.blending = .transparent(opacity: .init(scale: 1, texture: p))
        }
        m.opacityThreshold = 0.5
        mats[n] = m
        return m
    }

    private var shown = ""
    /// 몸 맨 아래가 기본(486줄)과 다른 장 (누운 자세) — 그만큼 판을 올리거나(+) 내려(-) 바닥에 딱 닿게 (픽셀)
    private static let footPx: [String: Float] = ["dog_roll0": -12, "dog_roll1": -12, "dog_sleep0": -12, "dog_sleep1": -8, "dog_lie0": 6, "dog_lie1": 6]      // 그림마다 바닥 줄이 486에서 벗어난 만큼 (잰 값)
    private func show(_ n: String) {
        guard n != shown else { return }
        shown = n
        card.model?.materials = [mat(n)]
        card.position.y = 0.003 + (Self.footPx[n] ?? 0) * Self.size / 512      // 발 끝이 방 바닥 판(6mm 위)에 3mm 닿아 묻히게 — 떠 보이지 않게 (보이는 묻힘은 1mm 남짓)
    }

    private func loop(_ frames: [String], fps: Float) -> String {
        frames[Int(frameT * fps) % max(1, frames.count)]
    }

    private func emote(_ name: String, _ dur: Float = 1.5) {
        bubble.model?.materials = [mat("emote_" + name)]
        bubble.isEnabled = true
        bubbleT = 0
        bubbleDur = dur
    }

    // MARK: 소리
    private func say(_ name: String, _ gain: Double = -3) {
        voiceCool = Float.random(in: 7...14)         // 스스로 내는 소리 사이 (탭엔 늘 바로 대답)
        Sfx.play(name, in: root, at: [0.15 * face, 0.35, 0], gain: min(0, gain), rolloff: 0.6, speed: Double.random(in: 0.95...1.1))      // 실제 강아지 녹음, 거리에 따라 덜 줄게 (빠르기를 조금씩 달리 — 매번 다른 높이)
    }
    private func bark(_ gain: Double = -3) { say("dog_bark\(Int.random(in: 1...3))", gain) }
    private func yip(_ gain: Double = -4) { say("dog_yip\(Int.random(in: 1...2))", gain) }

    private func setPant(_ on: Bool) {
        guard on != pantOn else { return }
        pantOn = on
        if on {
            if pantLoop == nil, let u = Bundle.main.url(forResource: "dog_pant", withExtension: "wav", subdirectory: "sfx") {
                let cfg = AudioFileResource.Configuration(loadingStrategy: .preload, shouldLoop: true)
                if let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: cfg) {
                    let e = Entity()
                    var sa = SpatialAudioComponent()
                    sa.gain = 0
                    e.components.set(sa)
                    e.position = [0, 0.35, 0]
                    root.addChild(e)
                    let c = e.playAudio(r)
                    c.gain = -60
                    pantLoop = c
                }
            }
            pantLoop?.fade(to: -6, duration: 0.8)
        } else {
            pantLoop?.fade(to: -60, duration: 1.2)
        }
    }

    // MARK: 동작
    private func start(_ a: Act, _ dur: Float) {
        // 엮은 놀이가 남아 있으면 '앉기' 대신 다음 것을 이어 함
        if a == .sit && !queue.isEmpty && !draining {
            draining = true
            let st = queue.removeFirst()
            switch st {
            case .act(let na, let nd): start(na, nd)
            case .walk(let p, let na, let nd, let run): go(p, then: na, nd, run: run)
            }
            draining = false
            return
        }
        wig = 0
        standUp = 0
        // 동작이 바뀌면 통통 뛰던 높이는 늘 0에서 다시 (뛰는 동작은 매 화면 새로 정함). 0.5.64 까지는 뛰다가(폴짝·뒷다리 서기)
        // 손·탭·재롱으로 끊기면 그 높이(최대 10cm)가 그대로 남아, 바닥을 떠서 다니고 가구에도 뜬 채로 올라갔다가 다음에 뛰고 나서야 내려왔음
        hop = 0
        nav.reset()
        if a == .fetch { pickT = 0 }
        reachSide = nil
        reachFlipped = false
        act = a
        actT = 0
        actDur = dur
        frameT = 0
    }

    private func go(_ to: SIMD2<Float>, then a: Act, _ dur: Float, run: Bool = false, sniff: Bool = false) {
        route = []
        goal = to
        then = a
        thenDur = dur
        running = run || simd_distance(to, pos) > 1.4
        sniffing = sniff && !running
        start(.walk, 30)
    }

    private var onFurniture: Bool { elev > 0.05 }

    /// 톡 침 (바라보고 탭)
    /// 탭할 때마다 꼭 소리로 대답함 (멀리서도 또렷하게)
    func poke() {
        guard act != .leave && act != .enter else { return }
        queue.removeAll()
        if act == .jumpUp || act == .jumpDown { yip(0); emote("exclaim"); return }     // 뛰는 중엔 대답만
        taps = taps.filter { t - $0 < 6 } + [t]
        if carrying { dropStick(); yip(0); emote("exclaim"); start(.bow, 1.5); return }
        goal = nil
        if taps.count >= 4 && !onFurniture {                   // 자꾸 치면 신나서 우다다
            taps.removeAll()
            bark(0)
            emote("exclaim")
            if let c = lastCtx { zoomies(c) } else { start(.jump, 1.0) }
            return
        }
        switch act {
        case .sleep, .lie:
            say("dog_whine", -2); emote("question"); frontal = true; start(.tilt, 1.6); return
        case .fetch, .bring, .wait:
            yip(0); emote("exclaim"); return
        default: break
        }
        if onFurniture {
            yip(-1); emote("heart"); panting = 4; frontal = true; start(.love, 2.5)
            return
        }
        switch Int.random(in: 0...6) {
        case 0: yip(-1); frontal = true; emote("heart"); panting = 4; start(.love, 3)
        case 1: emote("heart"); yip(0); start(.paw, 2)
        case 2: emote("heart"); say("dog_playgrowl", -1); start(.roll, 2.4)
        case 3: yip(0); emote("exclaim"); start(.jump, 1.2)
        case 4: bark(0); emote("exclaim"); start(.bow, 1.8)
        case 5: say("dog_whine", -2); emote("question"); frontal = true; start(.tilt, 1.8)
        default: say("dog_howl", -2); emote("note", 2.4); start(.howl, 2.6)
        }
    }

    /// 막대를 톡 침: 설이가 물어서 내 앞에 가져다 놓음
    func tapStick() {
        guard stick != nil, !stickHeld, stickAir == nil, !carrying else { return }
        playUntil = t + 12
        yip(-3)
        emote("exclaim", 1)
        fetchRest = 0
        if onFurniture { wantFetch = true } else { start(.fetch, 15) }
    }

    /// 막대를 손으로 집음: 막대가 손을 따라오고, 설이는 앞에 와서 놀자 자세로 들썩이며 기다림
    func holdStick(at p: SIMD3<Float>, rot: simd_quatf? = nil) {
        guard stick != nil else { return }
        heldRot = rot
        playUntil = t + 12
        if carrying { carrying = false }
        if !stickHeld {
            stickHeld = true
            stickAir = nil
            if act != .leave && act != .enter {
                yip(-3)
                emote("exclaim", 1)
                if onFurniture { wantFetch = true } else { goal = nil; start(.wait, 60) }
            }
        }
        heldAt = p
    }

    /// 놓음: 손의 빠르기 그대로 날아가 떨어짐 → 달려가 물어 옴
    func releaseStick(vel: SIMD3<Float>, spin: SIMD3<Float> = .zero) {
        guard stickHeld else { return }
        playUntil = t + 12
        stickHeld = false
        var v = vel
        let sp = simd_length(v)
        if sp > 8 { v *= 8 / sp }
        stickAir = (heldAt, v)
        stickSpin = 0
        // 손에 쥔 방향 그대로 날아가며, 놓을 때 손목이 돌던 빠르기로 돎 (초당 25 rad 까지)
        airRot = heldRot ?? stick?.orientation
        var w = spin
        if simd_length(w) > 25 { w *= 25 / simd_length(w) }
        airSpin = w
        heldRot = nil
        fetchRest = 0
        if act != .leave && act != .enter {
            if onFurniture { wantFetch = true } else { bark(-4); start(.fetch, 15) }
        }
    }

    /// 장난감이 나와 있음 (사용법 알림용)
    var hasToy: Bool { stick != nil }

    func leave() {
        guard act != .leave else { return }
        setPant(false)
        start(.leave, 0.6)
    }

    func remove() {
        pantLoop?.stop()
        root.removeFromParent()
        propRoot.removeFromParent()
        done = true
    }

    // MARK: 매 프레임
    func tick(_ dt: Float, _ c: Ctx) {
        guard !done else { return }
        lastCtx = c
        t += dt
        lastDt = dt
        lastHead = c.head
        actT += dt
        frameT += dt
        voiceCool -= dt
        talkT -= dt
        panting -= dt
        floorY = c.floorY
        if let n = pending.first { _ = mat(n); pending.removeFirst() }
        unstick(c)
        settle(dt, c)

        let me = SIMD2<Float>(c.head.x, c.head.z)
        let to = pos - me
        let dist = simd_length(to)
        let dir = dist > 0.01 ? to / dist : c.fwd
        let inView = dist > 0.3 && dist < 4.2 && simd_dot(dir, c.fwd) > 0.6
        hidden = inView ? 0 : hidden + dt

        let eye = SIMD3<Float>(pos.x, floorY + elev + 0.3, pos.y) - c.head
        let looking = simd_length(eye) < 3.5 && simd_dot(simd_normalize(eye), c.gaze) > 0.985
        gazeT = looking ? gazeT + dt : 0

        var handNear: SIMD3<Float>? = nil
        var handFast = false
        if !stickHeld {
            for h in c.hands {
                let hp = SIMD2<Float>(h.x, h.z)
                guard simd_distance(hp, pos) < 0.4, h.y - (floorY + elev) < 0.9 else { continue }
                handNear = h
                if let l = lastHands.min(by: { simd_distance($0, h) < simd_distance($1, h) }), dt > 0, simd_distance(l, h) / dt > 0.9 { handFast = true }
            }
        }
        lastHands = c.hands

        // 혼자 시작한 막대 가지러 가기(fetch)는 시야 밖으로 벗어나면 그만두고 내가 보는 쪽으로 옴 (예전엔 막대 곁에만 머물렀음).
        // 내가 놀아 줄 때(톡·집기·던지기 12초 안)와 물고 오는 중(bring — 내 앞으로 옴)·기다리는 중(wait)은 그대로
        let busy = act == .leave || act == .enter || act == .jump || (act == .fetch && t < playUntil) || act == .bring || act == .wait
            || act == .jumpUp || act == .jumpDown || act == .spin || act == .pounce
        if !busy {
            if let h = handNear {
                queue.removeAll()
                faceToward(SIMD2<Float>(h.x, h.z))
                if handFast && !onFurniture {
                    if act != .jump { goal = nil; yip(-3); emote("exclaim", 1); start(.jump, 1.0) }
                } else if act != .love && act != .sniff {
                    goal = nil
                    frontal = true
                    say("dog_sniff", -6)
                    emote("heart")
                    start(.love, 2.5)
                }
            } else if hidden > 1.3 && t >= seekAt && (act != .walk || (hidden > 2.2 && !running)) {
                // 시야 밖 → 보이는 자리로 (걸어서 갈 수 있는 곳만 — PetReach). 갈 곳이 없으면 그 자리에서 짖어 부르고 2초 뒤 다시 봄
                if onFurniture { jumpDownNear(c, prefer: me + c.fwd * 1.3) } else if let s = viewSpot(c, near: 1.4), simd_distance(s, pos) > 0.3 { go(s, then: .sit, 2.5, run: true) } else {
                    seekAt = t + 2
                    if act != .bark { bark(-5); start(.bark, 1.2) }
                }
            } else if c.userSpeed > 0.3 && act != .walk && !onFurniture {
                followT -= dt
                if followT <= 0, let s = viewSpot(c, near: 1.1) { followT = 0.5; go(s, then: .sit, 2) }
            } else if gazeT > 2.5 && (act == .sit || act == .lie || act == .pant || act == .onTop) && voiceCool <= 0 {
                // 오래 바라봐 주면 재롱: 갸웃·뒷다리로 서기·손·구르기·꼬리 쫓기·빵! 중 하나 (가구 위에선 갸웃·서기·좋아함만)
                gazeT = 0
                voiceCool = 4
                frontal = true
                let r = Int.random(in: 0...(onFurniture ? 2 : 6))
                switch r {
                case 0: say("dog_whine", -6); emote("question", 1.2); start(.tilt, 1.8)
                case 1: yip(-4); emote("heart", 1.2); start(.beg, 2.2)
                case 2: yip(-5); emote("heart"); start(.love, 2.4)
                case 3: emote("heart"); yip(-4); start(.paw, 1.6); queue = [.act(.beg, 1.6)]
                case 4: say("dog_playgrowl", -6); start(.roll, 2.2); queue = [.act(.bow, 1.2)]
                case 5: yip(-4); start(.spin, 1.6); queue = [.act(.playDead, 2.6), .act(.jump, 0.9)]
                default: bark(-5); emote("exclaim", 1); start(.bow, 1.4); queue = [.act(.beg, 1.8)]
                }
            }
        }

        // 혼잣말
        if talkT <= 0 {
            talkT = Float.random(in: 20...45)          // 가끔만 (예전 7~15초는 너무 잦았음)
            switch act {
            case .sleep: emote("zzz", 2)
            case .walk where sniffing: say("dog_sniff", -8)
            case .leave, .enter, .wait: break
            default:
                let r = Int.random(in: 0...5)
                if r == 0 { bark(-8) } else if r == 1 { yip(-9) } else if r == 2 { say("dog_whine", -12) } else if r == 3 { panting = 5 }
            }
        }
        setPant(panting > 0 && act != .sleep && act != .howl && act != .bark)

        switch act {
        case .enter:
            opacity = min(1, opacity + dt * 2.5)
            root.setOpacity(opacity)
            if opacity >= 1 { frontal = true; start(.sit, 1.5) }
            show("dog_fsit1")
        case .leave:
            opacity = max(0, opacity - dt * 2)
            root.setOpacity(opacity)
            if opacity <= 0 { remove(); return }
        case .walk:
            stepWalk(dt, c)
        case .sit:
            sitFrame()
            if actT > actDur { decide(c) }
        case .pant, .love:
            show(frontal ? loop(["dog_fhappy", "dog_fsit1"], fps: 2) : loop(["dog_pant0", "dog_pant1"], fps: 3))
            if actT > actDur { start(onFurniture ? .onTop : .sit, onFurniture ? 5 : 2) }
        case .lie:
            show(loop(["dog_lie0", "dog_lie1"], fps: 0.3))
            if actT > actDur || (c.userSpeed > 0.4 && actT > 1) { start(.sit, 1.5) }
        case .sleep:
            show(loop(["dog_sleep0", "dog_sleep1"], fps: 0.45))
            if (actT > actDur && !c.seated) || c.userSpeed > 0.4 {
                yip(-8)
                if onFurniture { start(.onTop, 2) } else { start(.bow, 1.4) }
            }
        case .sniff:
            show(loop(["dog_sniff0", "dog_sniff1"], fps: 3))
            if actT > actDur { start(.sit, 1.2) }
        case .dig:
            show(loop(["dog_dig0", "dog_dig1"], fps: 7))
            if actT > actDur { panting = 4; start(.sit, 1.5) }
        case .roll:
            show(loop(["dog_roll0", "dog_roll1"], fps: 3))
            if actT > actDur { start(.sit, 1.5) }
        case .bow:
            show(loop(["dog_bow0", "dog_bow1"], fps: 3))
            if actT > actDur { if queue.isEmpty && Bool.random() { zoomies(c) } else { start(.sit, 1.5) } }
        case .jump:
            let k = min(1, actT / actDur)
            hop = abs(sin(k * .pi * 2)) * 0.1
            show(loop(["dog_jump0", "dog_jump1"], fps: 5))
            if k >= 1 { hop = 0; panting = 4; start(.sit, 1.2) }
        case .bark:
            show(actT.truncatingRemainder(dividingBy: 0.6) < 0.3 ? "dog_bark" : "dog_stand0")
            if actT > actDur { start(.sit, 1.5) }
        case .howl:
            show("dog_howl")
            if actT > actDur { start(onFurniture ? .onTop : .sit, 2) }
        case .tilt:
            show(frontal ? "dog_ftilt" : "dog_sit0")
            if actT > actDur { start(onFurniture ? .onTop : .sit, 2) }
        case .paw:
            show("dog_paw")
            if actT > actDur { start(.sit, 1.5) }
        case .spin:
            // 제 꼬리를 쫓아 빙글빙글: 좌우로 재빨리 돌아서며 뜀, 끝나면 헥헥
            spinT -= dt
            if spinT <= 0 { spinT = 0.22; turnFrom = face; face = -face; turnT = 0 }
            show(loop(Self.runFrames, fps: 12))
            if actT > actDur { panting = 5; frontal = true; start(.pant, 2) }
        case .beg:
            // 뒷다리로 서서 앞발을 모으고 통통 (나를 봄)
            frontal = true
            faceToward(me)
            standUp = min(1, actT / 0.3) * (actT > actDur - 0.3 ? max(0, (actDur - actT) / 0.3) : 1)
            hop = 0.03 * abs(sin(actT * 6.5)) * standUp
            show(loop(["dog_fhappy", "dog_fsit1"], fps: 3.2))
            if actT > actDur { hop = 0; start(onFurniture ? .onTop : .sit, 1.5) }
        case .shake:
            // 부르르: 처음엔 세게, 점점 잦아듦. 목걸이 짤랑
            let k = min(1, actT / actDur)
            wig = 0.16 * sin(actT * 40) * (1 - k)
            show("dog_stand0")
            tagT -= dt
            if tagT <= 0 { tagT = 0.09; say("dog_tag\(Int.random(in: 1...2))", -11) }
            if k >= 1 { start(.sit, 1.2) }
        case .scratch:
            // 앉아서 뒷발로 귀를 박박 (몸이 조금씩 흔들림)
            wig = 0.035 * sin(actT * 32)
            show(loop(["dog_sit0", "dog_sit1"], fps: 9))
            tagT -= dt
            if tagT <= 0 { tagT = 0.16; say("dog_tag\(Int.random(in: 1...2))", -15) }
            if actT > actDur { start(.sit, 1.5) }
        case .stretch:
            // 앞다리를 쭉 뻗고 엉덩이를 들었다가(길게) 일어섬
            show(actT < actDur * 0.7 ? "dog_bow0" : "dog_stand0")
            if actT > actDur { start(.sit, 1.2) }
        case .yawn:
            show(actT < actDur * 0.75 ? "dog_howl" : "dog_sit0")
            if actT > actDur { start(onFurniture ? .onTop : .sit, 2) }
        case .playDead:
            // 빵! 벌러덩 누워 꼼짝 않다가 벌떡
            show("dog_roll1")
            if actT > actDur { yip(-4); start(.sit, 1.0) }
        case .pounce:
            // 살금살금 다가간 자리에서 막대 쪽으로 폴짝 (낮은 포물선), 내려앉아 바로 물기
            let k = min(1, actT / actDur)
            pos = pounceFrom + (pounceTo - pounceFrom) * k
            hop = sin(k * .pi) * 0.13
            faceToward(pounceTo + (pounceTo - pounceFrom))
            show(k < 0.15 ? "dog_bow1" : (k < 0.85 ? "dog_jump1" : "dog_jump0"))
            if k >= 1 { hop = 0; landT = t; say("dog_playgrowl", -8); start(.fetch, 8) }
        case .wait:
            stepWait(dt, c)
        case .fetch:
            stepFetch(dt, c)
        case .bring:
            stepBring(dt, c)
        case .jumpUp, .jumpDown:
            let k = min(1, actT / actDur)
            let p = jumpFrom + (jumpTo - jumpFrom) * k
            pos = SIMD2<Float>(p.x, p.z)
            elev = p.y + 4 * k * (1 - k) * 0.25
            show(k < 0.2 ? "dog_jump0" : (k < 0.85 ? "dog_jump1" : "dog_jump0"))
            if k >= 1 {
                elev = jumpTo.y
                landT = t
                say("dog_tag\(Int.random(in: 1...2))", -12)
                if act == .jumpUp {
                    start(.onTop, Float.random(in: 5...10))
                } else if wantFetch && stick != nil {
                    wantFetch = false
                    start(stickHeld ? .wait : .fetch, stickHeld ? 60 : 15)
                } else {
                    start(.sit, 1.5)
                }
            }
        case .onTop:
            // 가구 위: 엎드려 쉬다가 헥헥, 가끔 잠 — 막대 놀이가 시작되면 내려옴
            let phase = actT / actDur
            if phase < 0.25 { sitFrame() } else { show(loop(["dog_lie0", "dog_lie1"], fps: 0.3)) }
            if c.seated && phase > 0.5 && actDur < 20 { start(.sleep, Float.random(in: 15...30)); break }
            if wantFetch { jumpDownNear(c, prefer: stickPos) } else if actT > actDur { jumpDownNear(c, prefer: me + c.fwd * 1.2) }
        }
        tickStick(dt, c)
        tickBubble(dt)
        place(c)
    }

    private func sitFrame() {
        blinkT -= lastDt
        if blinkT < 0 { blinkT = Float.random(in: 2.5...6) }
        if blinkT < 0.15 { show(frontal ? "dog_fblink" : "dog_blink"); return }
        if panting > 0 { show(frontal ? loop(["dog_fhappy", "dog_fsit1"], fps: 3) : loop(["dog_pant0", "dog_pant1"], fps: 3)); return }
        show(frontal ? loop(["dog_fsit0", "dog_fsit1"], fps: 0.6) : loop(["dog_sit0", "dog_sit1"], fps: 2.2))   // 꼬리 살랑
    }

    private func place(_ c: Ctx) {
        let p3 = SIMD3<Float>(pos.x, floorY + elev + hop, pos.y)
        root.position = p3
        let d = c.head - p3
        let want = atan2(d.x, d.z)
        var diff = want - yaw
        while diff > .pi { diff -= 2 * .pi }
        while diff < -.pi { diff += 2 * .pi }
        yaw += diff * min(1, lastDt * 8)
        let q = simd_quatf(angle: yaw, axis: [0, 1, 0])
        // 가까이서 내려다볼 때도 잘 보이게 그림 판을 내 눈 쪽으로 젖힘 (발밑을 축으로)
        let flat = max(0.2, simd_length(SIMD2<Float>(d.x, d.z)))
        let pitch = min(0.95, max(0, atan2(d.y - 0.3, flat))) * 0.5      // 많이 젖히면 바닥에서 일어선 판처럼 떠 보여 덜 젖힘
        let tilt = simd_quatf(angle: -pitch, axis: [1, 0, 0])
        card.orientation = q * tilt * simd_quatf(angle: wig, axis: [0, 0, 1])
        bubble.orientation = q * tilt
        var sx = face
        if turnT >= 0 {
            turnT += lastDt
            let k = min(1, turnT / 0.3)
            let w = 0.8 + 0.2 * abs(cos(k * .pi))
            sx = (k < 0.5 ? turnFrom : face) * w
            if k >= 1 { turnT = -1 }
        }
        // 숨쉬기: 가만히 앉거나 누워 있을 땐 몸이 아주 조금 오르내림 (헥헥일 땐 빠르게) / 뛰어내려 앉을 땐 잠깐 살짝 눌렸다 펴짐
        var sy: Float = 1
        switch act {
        case .sit, .lie, .onTop, .tilt, .pant, .love, .wait: sy = 1 + (panting > 0 ? 0.014 * sin(t * 9) : 0.01 * sin(t * 2.2))
        case .sleep: sy = 1 + 0.016 * sin(t * 1.3)
        default: break
        }
        let lk = (t - landT) / 0.18
        if lk >= 0 && lk < 1 { let q = sin(lk * .pi) * 0.07; sy -= q; sx *= 1 + q * 0.6 }
        sy += 0.1 * standUp; sx *= 1 - 0.05 * standUp                  // 뒷다리로 서면 키가 커지고 조금 홀쭉
        if act == .stretch && actT < actDur * 0.7 { let e = sin(min(1, actT / (actDur * 0.7)) * .pi); sx *= 1 + 0.07 * e; sy -= 0.03 * e }   // 기지개: 길게 늘어남
        if act == .yawn && actT < actDur * 0.75 { sy += 0.04 * sin(actT / (actDur * 0.75) * .pi) }
        card.scale = SIMD3<Float>(sx, sy, 1)
        if act == .jumpUp || act == .jumpDown {
            shadow?.position = [0, min(0, min(jumpTo.y, jumpFrom.y) - elev), 0]
        } else {
            shadow?.position = [0, -hop, 0]
        }
        // 물고 있는 막대: 강아지 그림(dog_c…)에 함께 그려져 있으므로 입체 막대는 숨김. 막대 그림이 없는 동작이면 입 앞에 둠
        if let s = stick {
            let drawn = carrying && shown.hasPrefix("dog_c")
            if s.isEnabled == drawn { s.isEnabled = !drawn }
            if carrying && !drawn {
                let r = cardRight()
                let frontish = shown.contains("fsit") || shown.contains("fhappy")
                let side: Float = frontish ? 0 : 0.2 * face
                let mouth = SIMD2<Float>(pos.x, pos.y) + r * side
                s.position = SIMD3<Float>(mouth.x, floorY + elev + hop + Self.size * 0.52, mouth.y)      // 푸들 입 높이
                s.orientation = simd_quatf(angle: atan2(r.x, r.y), axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            }
        }
    }

    private func tickBubble(_ dt: Float) {
        guard bubbleT >= 0 else { return }
        bubbleT += dt
        let k = bubbleT
        let pop: Float = k < 0.18 ? (k / 0.18) * 1.15 : (k < 0.3 ? 1.15 - (k - 0.18) / 0.12 * 0.15 : 1)
        let fade: Float = k > bubbleDur - 0.3 ? max(0, (bubbleDur - k) / 0.3) : 1
        bubble.scale = SIMD3<Float>(repeating: max(0.01, pop * fade))
        let top: Float = (act == .sleep || act == .lie || act == .onTop) ? Self.size * 0.5 : Self.size * 0.82     // 머리 위 (강아지 크기에 맞게)
        // 그림 판과 같이 돌리고 젖힌 자리 (판 기준 머리 위). 뛰어오름(hop)은 뿌리 자리에 이미 들어 있음 — 예전엔 판 방향을 무시한
        // 세계 좌표 옆으로 밀고 hop을 두 번 더해, 머리 위가 아니라 내 쪽(앞)에 떠 보였음
        bubble.position = card.position + card.orientation.act(SIMD3<Float>(0.11 * face, top + 0.02 * sin(t * 3), 0.01))
        if k > bubbleDur { bubble.isEnabled = false; bubbleT = -1 }
    }

    /// 그 자리를 보려면 어느 쪽 옆모습이어야 하는지 (faceToward 와 같은 기준)
    private func sideFor(_ b: SIMD2<Float>) -> Float {
        let v = b - pos
        guard simd_length(v) > 0.02 else { return face }
        let side = simd_dot(simd_normalize(v), cardRight())
        return abs(side) > 0.25 ? (side >= 0 ? 1 : -1) : face
    }
    /// 입이 막대에 닿는지: 옆모습 그림에서 입은 몸 가운데에서 보는 쪽으로 22cm 앞
    private func mouthTouch(_ b: SIMD2<Float>, reach: Float = 0.14) -> Bool {
        // 막대가 몸 바로 앞·아래(발치)에 있어도 닿음 — 옆모습 입 자리만 보면 좁은 틈에서 발치의 막대를 '닿지 않음'으로 포기했음 (HomeCat.pawTouch)
        simd_distance(pos + cardRight() * sideFor(b) * 0.22, b) < reach || simd_distance(pos, b) < reach + 0.04
    }
    /// 입이 그 자리에 닿도록 몸이 설 자리: 막대의 어느 쪽에 설지는 가지러 가기 시작할 때 한 번 정함 (가는 동안 좌우가 바뀌어 목표가 오락가락하지 않게).
    /// 그쪽이 막혔으면 한 번 반대쪽으로
    private var reachSide: Float?
    private var reachFlipped = false
    private func mouthSpot(_ b: SIMD2<Float>, _ c: Ctx? = nil) -> SIMD2<Float> {
        let f = reachSide ?? sideFor(b)
        reachSide = f
        let s = b - cardRight() * f * 0.22
        guard let c, !c.free(s) else { return s }
        // 그쪽 설 자리가 막힘: 반대쪽, 그것도 막히면 막대 바로 곁 (몸 가운데로 닿음 — mouthTouch)
        let o = b + cardRight() * f * 0.22
        if c.free(o) { reachSide = -f; return o }
        return standNear(b, c)
    }
    /// 장난감 곁에서 설 수 있는 가장 가까운 바닥 (장난감 자리가 가구·벽 곁이라 몸이 못 서는 경우 — 둘레 50cm까지 5cm씩)
    private func standNear(_ b: SIMD2<Float>, _ c: Ctx) -> SIMD2<Float> {
        if c.free(b) { return b }
        var r: Float = 0.05
        while r <= 0.5 {
            var best: (SIMD2<Float>, Float)? = nil
            for k in 0..<16 {
                let a = Float(k) / 16 * 2 * .pi
                let q = b + SIMD2<Float>(cos(a), sin(a)) * r
                guard c.free(q) else { continue }
                let d = simd_distance(q, pos)
                if best == nil || d < best!.1 { best = (q, d) }
            }
            if let bb = best { return bb.0 }
            r += 0.05
        }
        return b
    }


    private func cardRight() -> SIMD2<Float> {
        let d = SIMD2<Float>(lastHead.x - pos.x, lastHead.z - pos.y)
        let y = atan2(d.x, d.y)
        return SIMD2<Float>(cos(y), -sin(y))
    }

    private func faceToward(_ p: SIMD2<Float>) {
        let v = p - pos
        guard simd_length(v) > 0.02 else { return }
        // 나를 향해·등지고 거의 곧게 움직일 땐(옆 성분 25% 안) 지금 방향 그대로 (좌우가 매 프레임 바뀌며 돌아서는 그림이 끼어들지 않게)
        let side = simd_dot(simd_normalize(v), cardRight())
        guard abs(side) > 0.25 else { return }
        let nf: Float = side >= 0 ? 1 : -1
        if nf != face { turnFrom = face; face = nf; turnT = 0 }
    }

    /// 걷는 그림. 막대를 물고 있으면 막대를 입에 문 그림으로 (따로 띄운 막대가 입 위에 겹쳐 보이지 않게)
    private func walkFrame(_ v: SIMD2<Float>) -> String {
        let n = walkFrame0(v)
        guard carrying else { return n }
        if n.hasPrefix("dog_sniff") { return loop(Self.cwalkFrames, fps: 8) }
        return n.replacingOccurrences(of: "dog_", with: "dog_c")
    }

    private func walkFrame0(_ v: SIMD2<Float>) -> String {
        let toMe = SIMD2<Float>(lastHead.x - pos.x, lastHead.z - pos.y)
        let c = simd_length(toMe) > 0.01 ? simd_dot(simd_normalize(v), simd_normalize(toMe)) : 0
        if turnT >= 0 { return "dog_fwalk1" }
        if c > 0.6 { return loop(Self.fwalkFrames, fps: running ? 10 : 6) }
        if c < -0.6 { return loop(Self.bwalkFrames, fps: running ? 10 : 6) }
        if sniffing { return loop(["dog_sniff0", "dog_sniff1"], fps: 4) }
        return running ? loop(Self.runFrames, fps: 12) : loop(Self.walkFrames, fps: 8)
    }

    private func jingle(_ dt: Float) {
        tagT -= dt
        if tagT <= 0 {
            tagT = running ? Float.random(in: 0.4...0.7) : Float.random(in: 1.0...1.8)
            Sfx.play("dog_tag\(Int.random(in: 1...2))", in: root, at: [0.15 * face, 0.3, 0], gain: running ? -10 : -15)
        }
    }

    /// 받침 확인: 뛰어오르내리는 중이 아닌데 발밑 높이(가구 윗면 또는 바닥)보다 떠 있으면 바로 내려앉음.
    /// (가구 위에 있다가 장난감·손짓 등으로 다른 일을 시작하면 그 높이 그대로 공중을 걸어 다니는 경우가 있었음)
    private func settle(_ dt: Float, _ c: Ctx) {
        guard ![Act.jumpUp, .jumpDown, .enter, .leave].contains(act), elev > 0.005 else { return }
        let ground = c.height(pos)
        if ground < elev - 0.05 {
            elev = max(ground, elev - dt * 2.5)                  // 가장자리를 벗어나면 짧게 뛰어내리듯
            if elev < 0.01 { elev = 0 }
        } else if ground < elev - 0.003 {
            // 5cm 안쪽으로 조금 떠 있으면(뛰어내린 자리 높이를 높게 쟀거나 밑 가구 높이가 낮아짐) 살며시 내려앉음 —
            // 예전엔 이 경우를 그대로 두어 2~3cm 뜬 채 한동안 걸어 다녔음
            elev = max(ground, elev - dt * 0.4)
            if elev < 0.005 { elev = 0 }
        } else if act != .onTop && ground > 0.05 {
            elev = ground                                         // 가구 위를 걸을 땐 그 윗면 높이에 딱 붙어서
        }
    }

    /// 바닥에 있는데 그림 판이 가구·벽에 파고드는 자리면(가구가 새로 보였거나 밀려 들어감) 가장 가까운 넉넉한 빈자리로 비켜남
    private func unstick(_ c: Ctx) {
        // 걸어 지나가는 중(길 따라 걷기·막대/공 쫓기)엔 지나갈 수 있는 곳(문이 쓸고 지나가는 자리 포함)이면 그대로 — 문간에서 밀려나 멈추지 않게
        let moving = goal != nil || nav.isActive
        guard elev < 0.02, ![Act.jumpUp, .onTop, .jumpDown, .enter, .leave].contains(act), !(moving ? c.pass(pos) : c.free(pos)) else { return }
        for r in stride(from: Float(0.1), through: 1.2, by: 0.1) {
            for k in 0..<16 {
                let a = Float(k) / 16 * 2 * .pi
                let q = pos + SIMD2<Float>(cos(a), sin(a)) * r
                if c.free(q) { pos += (q - pos) * min(1, lastDt * 3); return }
            }
        }
    }

    private func stepWalk(_ dt: Float, _ c: Ctx) {
        guard let g = goal else { start(.sit, 1.5); return }
        let v = g - pos
        let d = simd_length(v)
        let speed: Float = running ? 1.8 : (sniffing ? 0.4 : 0.75)
        if d > 0.001 { moveDir = v / d }
        show(walkFrame(moveDir))
        jingle(dt)
        if d < 0.06 && !route.isEmpty {
            goal = route.removeFirst()                        // 다음 자리로 이어서 (멈추지 않고)
            nav.reset()
            return
        }
        if d < 0.06 {
            goal = nil
            if running { panting = 5 }
            let toMe = SIMD2<Float>(lastHead.x - pos.x, lastHead.z - pos.y)
            frontal = simd_length(toMe) > 0.01 && simd_dot(moveDir, simd_normalize(toMe)) > 0.2 ? true : Float.random(in: 0...1) < 0.5
            start(then, thenDur)
            return
        }
        // 길을 찾아 돌아서 감 (가구를 돌고 문을 지나 옆방으로도). 갈 길이 없거나 막히면 앉음
        // (예전엔 곧장만 걷다 가구·문이 쓸고 지나가는 자리에 막히면 그대로 앉아, 다른 방으로 따라오지 않았음)
        switch nav.step(from: pos, to: g, reach: 0.05, speed: speed, dt, c) {
        case .move(let np):
            if simd_length(np - pos) > 1e-4 { moveDir = simd_normalize(np - pos) }
            faceToward(pos + moveDir)
            pos = np
        case .hold:
            break
        case .arrived:
            pos = c.free(g) ? g : pos
        case .blocked:
            // 길이 막힘: 1.5초 동안은 '보이는 자리로'를 다시 고르지 않음 (앉기 ↔ 걷기 그림이 매 프레임 번갈아 겹쳐 보이지 않게)
            goal = nil
            seekAt = t + 1.5
            start(.sit, 1.5)
        }
    }

    /// 걸어갈 수 있는 바닥 (0.7초 또는 20cm 움직이면 새로 셈)
    private func reachNow(_ c: Ctx) -> PetReach {
        if let r = reachCache, t - reachT < 0.7, simd_distance(r.from, pos) < 0.2 { return r }
        let r = PetReach(from: pos, c)
        reachCache = r
        reachT = t
        return r
    }

    private func zoomies(_ c: Ctx) {
        // 절반은 내 둘레를 한 바퀴 넘게 신나게 빙 돎 (갈 수 있는 자리만 이어서), 아니면 보이는 먼 곳까지 우다다
        if Bool.random() {
            let me = SIMD2<Float>(c.head.x, c.head.z)
            let a0 = atan2(pos.y - me.y, pos.x - me.x)
            let dir: Float = Bool.random() ? 1 : -1
            let R = reachNow(c)
            var pts: [SIMD2<Float>] = []
            for k in 1...9 {
                let a = a0 + dir * Float(k) * 0.8
                let p = me + SIMD2<Float>(cos(a), sin(a)) * Float.random(in: 1.0...1.3)
                if c.free(p) && R.reach(p) { pts.append(p) }
            }
            if pts.count >= 5 {
                yip(-4)
                go(pts[0], then: .bow, 1.2, run: true)
                route = Array(pts.dropFirst())
                return
            }
        }
        if let s = roamSpot(c, far: true) {
            go(s, then: .bow, 1.2, run: true)
        } else {
            start(.jump, 1.0)
        }
    }

    // MARK: 막대
    private func makeStick(near p: SIMD2<Float>) {
        guard stick == nil else { return }
        let m: RealityKit.Material
        if look == .line {
            m = Ink.paper(1)
        } else {
            var um = UnlitMaterial(color: look == .color ? UIColor(red: 0.48, green: 0.33, blue: 0.2, alpha: 1) : UIColor(white: 0.36, alpha: 1))
            if let tx = Tex.with(look == .color ? .color : .mono, { Tex.get("stick") }) {
                var tp = MaterialParameters.Texture(tx); tp.sampler = Tex.tiling
                um.color = .init(tint: .white, texture: tp)
            }
            m = um
        }
        let e = ModelEntity(mesh: .generateCylinder(height: 0.27, radius: 0.013), materials: [m])     // 작은 강아지 입에 맞는 나뭇가지
        let twig = ModelEntity(mesh: .generateCylinder(height: 0.09, radius: 0.007), materials: [m])
        twig.position = [0.02, 0.05, 0]
        twig.orientation = simd_quatf(angle: -0.7, axis: [0, 0, 1])
        e.addChild(twig)
        if look == .line {
            Ink.hull(e, width: 0.005); Ink.hull(twig, width: 0.004)        // 막대 외곽선
            var l = Geo()
            l.stroke([0, -0.135, 0], [0, 0.135, 0], width: 0.005)
            if let le = l.entity("stickLine", Ink.line) { e.addChild(le) }
        }
        e.name = "dogstick"
        e.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [0.14, 0.34, 0.14])]))
        e.components.set(InputTargetComponent())
        e.components.set(ToyTag())
        propRoot.addChild(e)
        stick = e
        stickPos = p
        carrying = true                          // 처음엔 물고 나타남
    }

    private func dropStick() {
        guard carrying else { return }
        carrying = false
        let r = cardRight()
        stickPos = pos + r * 0.3 * face
        if let c = lastCtx, !c.free(stickPos) { stickPos = pos }
        stickYaw = Float.random(in: 0...3)
        if onFurniture { stickAir = (SIMD3<Float>(stickPos.x, floorY + elev, stickPos.y), .zero) }    // 가구 위에서 놓으면 떨어짐
    }

    /// 손에 든 장난감 자리: 방 안(벽에서 떨어진 곳), 바닥·가구 윗면 위, 천장 아래
    static func heldSpot(_ p: SIMD3<Float>, _ c: Ctx, radius r: Float = 0.03) -> SIMD3<Float> {
        var q = HomeCat.inside(p, c, radius: r)
        let ground = c.floorY + c.height(SIMD2<Float>(q.x, q.z)) + r
        q.y = min(max(q.y, ground), c.floorY + c.ceil - 0.06 - r)
        return q
    }

    private func tickStick(_ dt: Float, _ c: Ctx) {
        guard let s = stick, !carrying else { return }
        if stickHeld {
            // 손에 든 막대: 바닥 위·방 안에만 (손을 바닥 쪽으로 내려도 바닥 아래로 사라지지 않게, 벽 너머로 넘어가지 않게)
            // 방향은 내가 바라보는 쪽과 직각으로 가로로 듦 (예전엔 강아지 그림 판 방향을 따라 손을 움직이면 엉뚱하게 돌아갔음)
            // 손으로 직접 쥐었으면 쥔 손의 방향 그대로 — 막대 끝까지 바닥·벽 밖에 (세워 쥐면 아래 끝이 바닥 속으로 들어가지 않게)
            let rot = heldRot ?? simd_quatf(angle: atan2(-c.fwd.x, -c.fwd.y), axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2 - 0.3, axis: [0, 0, 1])
            let ax = rot.act(SIMD3<Float>(0, 1, 0))
            let ext = 0.135 * abs(ax.y) + 0.014
            let p = Self.heldSpot(heldAt, c, radius: max(0.03, ext))
            heldAt = p
            s.position = p
            s.orientation = rot
            stickPos = SIMD2<Float>(p.x, p.z)
            return
        }
        if var air = stickAir {
            var vel = air.1
            let st = HomeCat.toyStep(air.0, &vel, dt, c, radius: 0.05)
            var np = st.0
            if st.1 && simd_length(vel) > 1 { Sfx.play("fire_pop1", in: propRoot, at: np, gain: -26) }   // 벽·가구에 탁 부딪힘
            air.1 = vel
            stickSpin += dt * min(14, simd_length(air.1) * 2.2)
            // 도는 막대는 아래 끝이 먼저 바닥에 닿음 (끝 높이 = 가운데 − 반 길이 × 세로 기울기)
            if let r = airRot {
                let wl = simd_length(airSpin)
                if wl > 1e-4 { airRot = simd_quatf(angle: wl * dt, axis: airSpin / wl) * r }
            }
            let ax = (airRot ?? s.orientation).act(SIMD3<Float>(0, 1, 0))
            let low = 0.135 * abs(ax.y) + 0.016
            if np.y <= floorY + low {
                np.y = floorY + low
                if air.1.y < -2 {
                    air.1.y = -air.1.y * 0.25
                    air.1.x *= 0.5; air.1.z *= 0.5
                    // 끝이 먼저 닿으면 그 반동으로 눕는 쪽으로 돎 (세워진 채 튀지 않게)
                    var hz = SIMD3<Float>(ax.x, 0, ax.z)
                    if simd_length(hz) < 1e-3 { hz = SIMD3<Float>(1, 0, 0) }
                    let tip = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), simd_normalize(hz))) * (ax.y > 0 ? -1 : 1)
                    airSpin = airSpin * 0.4 + tip * (6 * abs(ax.y))
                    Sfx.play("fire_pop1", in: propRoot, at: np, gain: -24)          // 나무 막대가 바닥에 탁
                } else {
                    stickPos = SIMD2<Float>(np.x, np.z)
                    // 누운 방향 = 마지막 막대 방향 (가로로 놓임)
                    let pref = simd_length(SIMD2<Float>(ax.x, ax.z)) > 0.2 ? atan2(ax.z, -ax.x) : atan2(air.1.x, air.1.z)
                    stickYaw = restYaw(stickPos, pref, c)
                    stickAir = nil
                    airRot = nil
                    s.position = np
                    return
                }
            }
            air.0 = np
            stickAir = air
            stickPos = SIMD2<Float>(np.x, np.z)
            s.position = np
            if let r = airRot {
                s.orientation = r
            } else {
                let hv = SIMD2<Float>(air.1.x, air.1.z)
                let sa = simd_length(hv) > 0.05 ? simd_normalize(SIMD3<Float>(hv.y, 0, -hv.x)) : SIMD3<Float>(1, 0, 0)
                s.orientation = simd_quatf(angle: stickSpin, axis: sa) * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            }
            return
        }
        if !c.room(stickPos) {                                   // 벽 너머에 놓였으면 방 안 가장 가까운 자리로 (강아지가 벽 앞에 붙박이지 않게)
            let q = HomeCat.inside(SIMD3<Float>(stickPos.x, floorY + 0.016, stickPos.y), c, radius: 0.05)
            stickPos = SIMD2<Float>(q.x, q.z)
        }
        s.position = SIMD3<Float>(stickPos.x, floorY + 0.016, stickPos.y)
        s.orientation = simd_quatf(angle: stickYaw, axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
    }

    /// 막대를 든 나를 기다림: 내 앞 80cm 쯤에 와서(가구는 돌아서) 놀자 자세로 들썩, 가끔 멍.
    /// 더 다가갈 수 없으면 그 자리에서 놀자 자세 (예전엔 곧장만 가다 가구에 막히면 그 자리에서 발만 굴렀음)
    /// 바닥에 놓인 막대(길이 27cm)의 두 끝이 가구·벽에 묻히지 않는 방향 — 가운데만 비어 있으면 끝이 가구 속으로 들어가 보였음.
    /// 던진 방향에서 가까운 쪽부터 15°씩 돌려 봄 (모두 묻히면 원래 방향)
    private func restYaw(_ p: SIMD2<Float>, _ yaw: Float, _ c: Ctx) -> Float {
        func ok(_ a: Float) -> Bool {
            let d = SIMD2<Float>(cos(a), -sin(a)) * 0.14           // 막대 길이 방향 = y축으로 a만큼 돌린 x축
            for q in [p + d, p - d] where !c.room(q) || c.height(q) > 0.02 { return false }
            return true
        }
        for k in 0..<12 {
            let a = yaw + Float((k + 1) / 2) * (.pi / 12) * (k % 2 == 0 ? 1 : -1)
            if ok(a) { return a }
        }
        return yaw
    }

    private var waitSpot: SIMD2<Float>?
    private var waitFrom = SIMD2<Float>(0, 0)
    private var waitFwd = SIMD2<Float>(0, 1)
    private var waitGo = false
    private func stepWait(_ dt: Float, _ c: Ctx) {
        guard stickHeld else { start(.sit, 1); return }
        let me = SIMD2<Float>(c.head.x, c.head.z)
        // 기다릴 자리는 내가 40cm 넘게 움직이거나 크게 돌아설 때만 다시 정함 — 매 화면 다시 고르면(막힌 곳이면 viewSpot) 자리가 튀어
        // 걷기·놀자 자세가 번갈아 번쩍였음. 걷기 시작은 30cm 넘게 떨어질 때, 멈춤은 12cm 안 (경계에서 오락가락하지 않게)
        if waitSpot == nil || simd_distance(me, waitFrom) > 0.4 || simd_dot(c.fwd, waitFwd) < 0.8 || !c.free(waitSpot!) {
            var tg = me + c.fwd * 0.85
            if !c.free(tg) { tg = viewSpot(c, near: 0.9) ?? pos }
            waitSpot = tg; waitFrom = me; waitFwd = c.fwd
        }
        let target = waitSpot ?? pos
        let d = simd_distance(target, pos)
        if d > 0.3 { waitGo = true } else if d < 0.12 { waitGo = false }
        var walking = false
        if waitGo {
            running = d > 0.8
            switch nav.step(from: pos, to: target, reach: 0.12, speed: running ? 1.6 : 0.8, dt, c) {
            case .move(let np):
                if simd_length(np - pos) > 1e-4 { moveDir = simd_normalize(np - pos) }
                pos = np
                walking = true
            case .hold:
                walking = true
            case .arrived, .blocked:
                waitSpot = pos; waitGo = false          // 더 못 가면 이 자리에서 기다림 (다시 가려다 막히기를 되풀이하지 않게)
            }
        }
        if walking {
            show(walkFrame(moveDir))
            jingle(dt)
            faceToward(pos + moveDir)
        } else {
            // 든 막대가 몸 위(20cm 안)에 겹쳐 있으면 방향을 바꾸지 않음 — 손이 조금만 움직여도 좌우로 번쩍 돌아섰음
            let hp = SIMD2<Float>(heldAt.x, heldAt.z)
            if simd_distance(hp, pos) > 0.2 { faceToward(hp) }
            let k = actT.truncatingRemainder(dividingBy: 2.4)
            show(k < 1.6 ? loop(["dog_bow0", "dog_bow1"], fps: 4) : loop(["dog_fhappy", "dog_fsit1"], fps: 4))
            panting = 2
            if voiceCool <= 0 && Float.random(in: 0...1) < dt * 0.1 { bark(-6) }     // 놀자고 가끔 멍 (예전엔 매 화면마다 1/91 — 몇 초마다 짖었음)
        }
    }

    /// 막대 물어 오기: 막대까지 길을 찾아(가구를 돌아서) 달려가 고개 숙여 킁킁 → 덥석.
    /// 막대가 가구 곁이라 몸이 더 못 다가가면 65cm 안이면 고개를 내밀어 물고, 그보다 멀면(닿지 않는 틈) 갸웃하고 포기 —
    /// 예전엔 길 끝(막대 40cm 앞)에서 막대 쪽 한 걸음이 막혀 '길 다시 찾기 → 또 막힘'을 되풀이하며 바로 옆 막대 앞에서 발만 굴렀음
    private func stepFetch(_ dt: Float, _ c: Ctx) {
        guard stick != nil else { start(.sit, 1); return }
        if stickHeld { start(.wait, 60); return }
        running = true
        sniffing = false
        let target = stickPos
        if stickAir == nil && (pickT > 0 || mouthTouch(target)) {
            pickT += dt
            faceToward(target)
            show(loop(["dog_sniff0", "dog_sniff1"], fps: 6))
            if pickT < 0.4 { return }
            pickT = 0
            carrying = true
            say("dog_playgrowl", -8)
            start(.bring, 12)
            return
        }
        if actT > actDur { start(.sit, 2); return }
        // 몸 가운데가 아니라 입이 막대에 닿는 자리(막대 옆 22cm, 나에게 보이는 옆모습 기준)로 감
        switch nav.step(from: pos, to: mouthSpot(target, c), reach: 0.05, far: 0.22, speed: 1.9, dt, c) {
        case .move(let np):
            if simd_length(np - pos) > 1e-4 { moveDir = simd_normalize(np - pos) }
            pos = np
            show(walkFrame(moveDir))
            jingle(dt)
            faceToward(pos + moveDir)
        case .hold:
            show(walkFrame(moveDir))
        case .arrived, .blocked:
            if stickAir != nil {                                   // 아직 날아가는 중: 떨어질 때까지 지켜봄
                faceToward(target)
                show(loop(["dog_fhappy", "dog_fsit1"], fps: 4))
            } else if mouthTouch(target, reach: 0.2) || simd_distance(pos, target) < 0.42 {      // 가구·벽 곁 막대: 몸이 더 못 다가가도 42cm 안이면 고개를 내밀어 묾
                pickT = dt                                         // 고개를 내밀어 물기 (입이 20cm 안일 때만 — 닿지 않는데 물지 않게)
            } else if !reachFlipped {
                reachFlipped = true                                // 이쪽이 막혔으면 막대 반대쪽으로 돌아가 봄
                reachSide = -(reachSide ?? face)
                nav.reset()
            } else {
                fetchRest = t + 25
                say("dog_whine", -6)
                emote("question", 1.2)
                frontal = true
                start(.tilt, 1.6)
            }
        }
    }

    /// 물고 와서 내 앞 60cm에 놓음 (가구는 돌아서). 더 못 다가오면 그 자리에 놓고 놀자 자세
    private func stepBring(_ dt: Float, _ c: Ctx) {
        let me = SIMD2<Float>(c.head.x, c.head.z)
        var target = me + c.fwd * 0.6
        if !c.free(target) { target = viewSpot(c, near: 0.7) ?? pos }
        let d = simd_distance(target, pos)
        running = d > 1.0
        var arrived = d < 0.12 || actT > actDur
        if !arrived {
            switch nav.step(from: pos, to: target, reach: 0.1, speed: running ? 1.6 : 0.75, dt, c) {
            case .move(let np):
                if simd_length(np - pos) > 1e-4 { moveDir = simd_normalize(np - pos) }
                pos = np
                show(walkFrame(moveDir))
                jingle(dt)
                faceToward(pos + moveDir)
            case .hold:
                show(walkFrame(moveDir))
            case .arrived, .blocked:
                arrived = true
            }
        }
        if arrived {
            dropStick()
            frontal = true
            panting = 6
            yip(-4)
            emote("heart")
            start(.bow, 1.6)
        }
    }

    // MARK: 가구 오르내리기
    /// 시야 안 낮은 가구(30~65cm, 평평한 윗면) 위로: 가구 옆 바닥까지 걸어가서 폴짝
    private func jumpUpSomewhere(_ c: Ctx) -> Bool {
        let me = SIMD2<Float>(c.head.x, c.head.z)
        var found: [(SIMD2<Float>, SIMD2<Float>, Float)] = []
        for dd in stride(from: Float(0.8), through: Float(3.0), by: 0.2) {
            for a in stride(from: Float(-0.9), through: Float(0.9), by: 0.15) {
                let v = SIMD2<Float>(c.fwd.x * cos(a) - c.fwd.y * sin(a), c.fwd.x * sin(a) + c.fwd.y * cos(a))
                let p = me + v * dd
                guard let h = c.top(p), h >= 0.3, h <= 0.65 else { continue }
                let back = simd_normalize(pos - p)
                var q = p
                var ok: SIMD2<Float>? = nil
                for _ in 0..<8 {
                    q += back * 0.1
                    if c.free(q) { ok = q; break }
                }
                guard let f = ok, pathOK(pos, f, c) else { continue }
                let land = f - back * (simd_distance(f, p) + 0.12)
                guard let lh = c.top(land), abs(lh - h) < 0.12 else { continue }
                found.append((land, f, lh))
            }
        }
        guard let pick = found.randomElement() else { return false }
        jumpFrom = SIMD3<Float>(pick.1.x, 0, pick.1.y)
        jumpTo = SIMD3<Float>(pick.0.x, pick.2, pick.0.y)
        go(pick.1, then: .jumpUp, 0.55)
        return true
    }

    private func jumpDownNear(_ c: Ctx, prefer: SIMD2<Float>) {
        // 가장 가까운 거리부터 둘레를 넓혀 가며(최대 1.8m) 내려설 바닥을 찾고, 그 거리 안에서는 prefer 쪽으로.
        // 예전엔 70~80cm 안만 봐서, 넓은 가구(ㄱ자 조리대 등) 가운데로 건너간 뒤엔 내려설 곳이 없어 그 위에 계속 머물렀음
        var best: (SIMD2<Float>, Float)? = nil
        var r: Float = 0.4
        while r <= 1.8 && best == nil {
            for k in 0..<24 {
                let a = Float(k) / 24 * 2 * .pi
                let p = pos + SIMD2<Float>(cos(a), sin(a)) * r
                guard c.free(p) else { continue }
                let s = simd_distance(p, prefer)
                if best == nil || s < best!.1 { best = (p, s) }
            }
            r += 0.15
        }
        guard let b = best else { start(.onTop, 3); return }
        jumpFrom = SIMD3<Float>(pos.x, elev, pos.y)
        jumpTo = SIMD3<Float>(b.0.x, 0, b.0.y)
        faceToward(b.0)
        start(.jumpDown, 0.5 + max(0, simd_distance(b.0, pos) - 0.8) * 0.3)      // 멀리 뛰어내릴수록 조금 길게
    }

    // MARK: 무엇을 할지
    private func decide(_ c: Ctx) {
        let me = SIMD2<Float>(c.head.x, c.head.z)
        let dist = simd_distance(pos, me)
        if c.seated {
            if dist > 0.9, let s = sideSpot(c, 0.65) { go(s, then: .lie, Float.random(in: 8...14)); return }
            start(Bool.random() ? .lie : .sleep, Float.random(in: 15...30))
            return
        }
        // 가만히 서 있으면 발치에 와서 마주 보고 앉음
        if c.still > 3, dist > 0.75, Float.random(in: 0...1) < 0.45 {
            let s = me + c.fwd * 0.6
            if c.free(s) && pathOK(pos, s, c) { go(s, then: .pant, 3); return }
        }
        // 기분: 1~2분마다 바뀜 (신남·느긋·호기심·애교) — 같은 순서로만 놀지 않게
        if t > moodT {
            moodT = t + Float.random(in: 60...120)
            mood = [Mood.playful, .lazy, .curious, .cuddly].randomElement()!
        }
        func mm(_ k: String) -> Float {
            switch mood {
            case .playful: return ["zoom", "spin", "fetch", "bow", "combo_play", "pounce", "trick"].contains(k) ? 1.8 : (["lie", "sleep", "yawn"].contains(k) ? 0.5 : 1)
            case .lazy: return ["lie", "sleep", "yawn", "stretch", "sit", "scratch"].contains(k) ? 1.9 : (["zoom", "spin", "combo_play"].contains(k) ? 0.4 : 1)
            case .curious: return ["roam", "sniffdig", "up", "combo_explore"].contains(k) ? 1.8 : 1
            case .cuddly: return ["come", "trick", "beg", "pant"].contains(k) ? 2.0 : 1
            }
        }
        var opts: [(String, Float, () -> Bool)] = []
        opts.append(("sit", 1.0, { [unowned self] in start(.sit, Float.random(in: 1.5...3)); return true }))
        opts.append(("lie", 0.8, { [unowned self] in start(.lie, Float.random(in: 4...8)); return true }))
        opts.append(("pant", 0.6, { [unowned self] in panting = 5; start(.pant, 2.5); return true }))
        // 이곳저곳 킁킁거리며 돌아다니기
        opts.append(("roam", 2.6, { [unowned self] in
            guard let s = roamSpot(c, far: false) else { return false }
            go(s, then: Bool.random() ? .sniff : .sit, Float.random(in: 1.2...2.5), sniff: Bool.random()); return true
        }))
        // 가구 위로 (자주 — 올라가서 나를 내려다보며 쉼)
        opts.append(("up", 2.6, { [unowned self] in jumpUpSomewhere(c) }))
        opts.append(("sniffdig", 0.8, { [unowned self] in start(.dig, Float.random(in: 2...3.5)); queue = [.act(.shake, 1.1)]; return true }))   // 파고 나서 흙을 털어 냄
        opts.append(("roll", 0.6, { [unowned self] in say("dog_playgrowl", -8); start(.roll, 2.4); return true }))
        opts.append(("bow", 0.7, { [unowned self] in bark(-6); start(.bow, 1.6); return true }))
        opts.append(("bark", 0.4, { [unowned self] in bark(-7); start(.bark, 1.4); return true }))
        opts.append(("howl", 0.2, { [unowned self] in say("dog_howl", -8); emote("note", 2.4); start(.howl, 2.6); return true }))
        opts.append(("zoom", 0.8, { [unowned self] in zoomies(c); return true }))
        opts.append(("spin", 0.45, { [unowned self] in yip(-5); emote("exclaim", 1); start(.spin, 1.8); return true }))      // 꼬리 쫓기
        opts.append(("shake", 0.5, { [unowned self] in start(.shake, 1.0); return true }))
        opts.append(("scratch", 0.6, { [unowned self] in start(.scratch, Float.random(in: 1.4...2.4)); return true }))
        opts.append(("stretch", 0.6, { [unowned self] in start(.stretch, 2.2); queue = Bool.random() ? [.act(.shake, 0.9)] : []; return true }))
        opts.append(("yawn", 0.4, { [unowned self] in say("dog_whine", -14); start(.yawn, 1.5); queue = [.act(.lie, Float.random(in: 5...9))]; return true }))
        // 나에게 와서 재롱 (앞에 와 서서 통통 → 손 → 갸웃)
        if dist > 0.9 {
            opts.append(("come", 1.1, { [unowned self] in
                let s = me + c.fwd * 0.7
                guard c.free(s), pathOK(pos, s, c) else { return false }
                go(s, then: .beg, 2.0)
                queue = [.act(.paw, 1.4), .act(.tilt, 1.4)]
                return true
            }))
        }
        // 엮은 놀이: 놀자고 엎드렸다(짖고) 멀리 우다다 → 돌아서 다시 엎드림 → 내게 달려와 헥헥
        opts.append(("combo_play", 0.7, { [unowned self] in
            guard let far = roamSpot(c, far: true) else { return false }
            bark(-5); emote("exclaim", 1)
            start(.bow, 1.3)
            let back = me + c.fwd * 0.75
            queue = [.walk(far, .bow, 1.1, true)] + (c.free(back) ? [.walk(back, .pant, 2.5, true)] : [])
            return true
        }))
        // 엮은 탐색: 킁킁 따라가다 파고 → 털고 → 긁고
        opts.append(("combo_explore", 0.7, { [unowned self] in
            guard let s = roamSpot(c, far: false) else { return false }
            go(s, then: .sniff, 1.6, sniff: true)
            queue = [.act(.dig, 2.2), .act(.shake, 1.0), .act(.scratch, 1.4)]
            return true
        }))
        // 막대를 물고 와서 발치에 놓음 (놀자는 뜻) / 막대가 보이면 살금살금 다가가 폴짝 덮침
        opts.append(("fetch", stick == nil ? 2.2 : 2.8, { [unowned self] in          // 막대 놀이는 자주
            if !carrying && stick != nil && t < fetchRest { return false }     // 닿지 않는 곳의 막대는 한동안 포기
            // 혼자 하는 막대 놀이는 막대가 내 시야(앞 4.2m 안) 안에 있을 때만 — 내가 다른 쪽을 보는데 뒤쪽 막대에만 붙어 있지 않게
            if !carrying, stick != nil, !HomeCat.inView(stickPos, c) { return false }
            if stick == nil { makeStick(near: pos) }
            start(carrying ? .bring : .fetch, 10)
            return true
        }))
        if !carrying, stick != nil, stickAir == nil, !stickHeld, HomeCat.inView(stickPos, c) {
            opts.append(("pounce", 1.0, { [unowned self] in
                let v = pos - stickPos
                guard simd_length(v) > 1.0 else { return false }
                let from = stickPos + simd_normalize(v) * 0.55
                guard c.free(from), pathOK(pos, from, c), pathOK(from, mouthSpot(stickPos, c), c) else { return false }
                go(from, then: .bow, 0.7, sniff: true)                      // 살금살금 (냄새 맡듯 천천히) → 엎드려 노려봄
                pounceFrom = from
                pounceTo = mouthSpot(stickPos, c)
                queue = [.act(.pounce, 0.55)]
                return true
            }))
        }
        if c.still > 20 { opts.append(("sleep", 1.0, { [unowned self] in start(.sleep, Float.random(in: 12...25)); return true })) }
        var pool = opts.map { o -> (String, Float, () -> Bool) in (o.0, o.1 * mm(o.0) * (recent.contains(o.0) ? 0.3 : 1), o.2) }
        while !pool.isEmpty {
            let total = pool.reduce(Float(0)) { $0 + $1.1 }
            var r = Float.random(in: 0..<max(0.001, total))
            var idx = 0
            for (i, o) in pool.enumerated() {
                r -= o.1
                if r <= 0 { idx = i; break }
            }
            if pool[idx].2() {
                recent.append(pool[idx].0)
                if recent.count > 5 { recent.removeFirst() }
                return
            }
            pool.remove(at: idx)
        }
        start(.sit, 2)
    }

    private func pathOK(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: Ctx) -> Bool {
        let d = simd_distance(a, b)
        let n = max(1, Int(d / 0.1))
        for i in 1...n where !c.free(a + (b - a) * (Float(i) / Float(n))) { return false }
        return true
    }

    /// 돌아다닐 곳: 내 앞쪽 넓게(양옆 75도) 빈 바닥 중 지금 자리에서 떨어져 있고 바로 갈 수 있는 곳 아무 데나
    private func roamSpot(_ c: Ctx, far: Bool) -> SIMD2<Float>? {
        let me = SIMD2<Float>(c.head.x, c.head.z)
        for _ in 0..<24 {
            let a = Float.random(in: -1.3...1.3)
            let dd = far ? Float.random(in: 1.6...3.4) : Float.random(in: 0.9...3.2)
            let v = SIMD2<Float>(c.fwd.x * cos(a) - c.fwd.y * sin(a), c.fwd.x * sin(a) + c.fwd.y * cos(a))
            let p = me + v * dd
            if c.free(p) && simd_distance(p, pos) > (far ? 1.0 : 0.6) && pathOK(pos, p, c) { return p }
        }
        return nil
    }

    private func viewSpot(_ c: Ctx, near: Float) -> SIMD2<Float>? {
        reachNow(c).seek(c, near: near, spread: 0.6, dmin: 0.7, dmax: 2.8, pos: pos)
    }

    private func sideSpot(_ c: Ctx, _ r: Float) -> SIMD2<Float>? {
        let me = SIMD2<Float>(c.head.x, c.head.z)
        for a in [Float(0.6), -0.6, 0.35, -0.35, 0.9, -0.9] {
            let v = SIMD2<Float>(c.fwd.x * cos(a) - c.fwd.y * sin(a), c.fwd.x * sin(a) + c.fwd.y * cos(a))
            let p = me + v * r
            if c.free(p) { return p }
        }
        return nil
    }
}

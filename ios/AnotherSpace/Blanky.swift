import Foundation
import UIKit
import RealityKit
import simd

/// 블랭키씨 (Blanky C Works 캐릭터) — 테마마다 숨어 있는 이스터에그.
/// 모습(사용자 피규어 사진 기준): 머리부터 몸통까지 목·어깨·허리 없이 하나로 이어진 세로로 긴 알약(캡슐) 몸 — 머리 쪽이 조금 좁고
/// 배·엉덩이 쪽이 조금 넓음, 아래 끝은 다리로 좁아지며 이어짐. 몸 옆에서 바로 뻗어 나온 가늘고 긴 팔(무릎 아래까지), 몸 아래에서 바로 이어진
/// 가는 다리와 앞으로 뻗은 발. 마디가 드러나지 않음. 매트한 딥 다크 차콜, 머리 쪽 정면에 점 눈 둘 + 사이 작은 일자.
/// 배 가운데 앞뒤로 뚫린 세로 타원 구멍, 그 안에 떠 있는 빛 구슬 0~여러 개.
/// (0.5.46 첫 모습은 목·어깨·허리가 따로 있는 로봇 같은 모양이라 사진과 전혀 달랐음 → 0.5.47에서 몸통을 한 덩어리로 다시 만듦)
/// 움직임은 천천히 흐느적 (골반·등·고개가 느리게 기울고, 팔뚝이 한 박자 늦게 따라옴).
/// - 바깥(하늘 세계): BlankyCrowd — 세계마다 2~3명, 실제 크기(멀면 작게). 집(어느 방이든) 밖 1.5m 넘게만 다님(기준서 1·5-0)
/// - 실내(방 안): BlankyIndoor — 지금 방 하나에 1명, 방 크기에 맞춘 키 (카페·도시·전시관)
/// 그늘은 빛 계산 없이 그물 uv 에 미리 구운 밝기(차콜 그라데이션 그림)로 — 세계·방 안·흑백 어디서나 같은 질감. 선 그림은 흰 몸 + 외곽선

// MARK: - 공통 계산
@MainActor
enum BK {
    static func rx(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: [1, 0, 0]) }
    static func ry(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: [0, 1, 0]) }
    static func rz(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: [0, 0, 1]) }
    /// a - b 를 -π~π 로
    static func adiff(_ a: Float, _ b: Float) -> Float {
        var d = a - b
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d
    }
    /// 0→1→0 부드러운 올림 (x0~x1 오름, x1~x2 머묾, x2~x3 내림)
    static func bump(_ x: Float, _ x0: Float, _ x1: Float, _ x2: Float, _ x3: Float) -> Float {
        func ss(_ v: Float) -> Float { let c = min(1, max(0, v)); return c * c * (3 - 2 * c) }
        if x < x0 || x > x3 { return 0 }
        if x < x1 { return ss((x - x0) / max(1e-3, x1 - x0)) }
        if x <= x2 { return 1 }
        return 1 - ss((x - x2) / max(1e-3, x3 - x2))
    }
    /// 배 구멍 속 빛: 모두 하나씩 (빛깔만 저마다)
    static func orbCount<G: RandomNumberGenerator>(_ g: inout G) -> Int { 1 }
}

// MARK: - 그물
/// 블랭키씨 모양 (키 1 기준 — 엔티티 크기로 키를 맞춤).
/// 몸·팔·다리·손·발이 하나로 이어진 매끈한 껍데기(Resources/model/blanky_mesh.bin)를 씀 — 사용자가 준 정면 그림에서 줄마다 잰 윤곽으로
/// 몸통(구멍 포함)·팔·다리를 부드럽게 녹여 붙인 모양을 앱 밖(tools 의 계산)에서 한 번 만들어 둔 것. 0.5.48 까지는 몸통과 팔다리를 따로 만들어
/// 붙여 이음매(구분선)가 보였고 어깨 비탈 옆이 불룩했음.
/// 껍데기 점마다 '어느 팔다리를 얼마나 따르는지'(무게)가 있어, 팔다리를 휘면 그 곡선을 따라 점이 옮겨 감 (마디 없이 둥글게 휨, 이음매 없음).
/// 팔다리를 전혀 따르지 않는 점(몸 대부분)은 움직이지 않는 그물 하나로 모든 블랭키씨가 같이 씀
@MainActor
enum BlankyMesh {
    static let hipY: Float = 0.44                               // 엉덩이 마디 (다리 뿌리, 몸 아래 끝 0.40 위)
    static let legX: Float = 0.0455                             // 다리 가운데
    static let armRoot = SIMD2<Float>(0.046, 0.765)             // 팔 뿌리 (어깨 비탈 속 — 바닥에서)
    static let hollowY: Float = 0.199                           // 배 구멍 가운데 (등뼈 = 엉덩이 마디 기준, 바닥에서 0.639)
    // 머리 (눈·일자를 앞면에 붙일 때만 씀 — 껍데기와 같은 식): 0.5.66 부터 사진처럼 둥근 기둥 머리에 반구 꼭대기.
    // 반지름 headR, 앞뒤 = 좌우의 0.98배, 단면 초타원 2.4제곱 (0.5.65 까지: 반폭 0.0645, 앞뒤 0.059, 3제곱 — 앞뒤가 납작했음)
    static let headR: Float = 0.0635                            // 0.5.67: 0.07 은 머리가 몸통만큼 커 무거워 보였음 (사진: 머리 폭 ≈ 배 폭의 3/4)
    static let bodyPow: Float = 2.4
    // 팔: 뿌리에서 손목까지 길이 s 마다 몸 바깥쪽 기울기(라디안) — 그림처럼 어깨 비탈을 따라 벌어졌다 손 쪽에서 살짝 안으로 (껍데기 계산과 같은 표)
    static let armLen: Float = 0.357
    static let armS: [Float] = [0, 0.072, 0.176, 0.227, 0.277, 0.317, 0.357]
    static let armTh: [Float] = [0.44, 0.355, 0.31, 0.225, 0.115, 0.065, 0.03]
    static let legLen: Float = 0.405
    static let thigh: Float = 0.21, shin: Float = 0.23           // 앉기 계산용 (무릎이 휘는 곳 가운데까지 / 그 아래 발바닥까지)
    /// 앉을 때 엉덩이 마디를 앉는 면보다 이만큼 위에 (키 1 기준). 껍데기에서 잰 값: 엉덩이(움직이지 않는 몸) 아래 끝 0.425 (0.5.67 껍데기; 0.5.66 0.4287, 0.5.65 까지 0.432),
    /// 눕힌 허벅지 아랫면은 마디에서 0.035~0.043 아래. 0.5.63 0.045 는 엉덩이가 떴고, 0.5.64 0.012 는 허벅지가 파묻혔음 →
    /// 엉덩이를 면에 닿게 두고, 면 아래로 내려가는 허벅지 살은 Pose.seatY 로 면 위에 눌러 폄 (앉은 사람 허벅지가 눌려 펴지듯)
    static let sitOn: Float = 0.0115
    static let M = 24                                            // 팔다리 곡선 점 수

    static func lerp(_ t: [(Float, Float)], _ y: Float) -> Float {
        guard let f = t.first, let l = t.last else { return 0 }
        if y <= f.0 { return f.1 }
        if y >= l.0 { return l.1 }
        var i = 0
        while i + 1 < t.count && t[i + 1].0 < y { i += 1 }
        let a = t[i], b = t[i + 1]
        return a.1 + (b.1 - a.1) * (y - a.0) / max(1e-6, b.0 - a.0)
    }
    static func lerp(_ xs: [Float], _ vs: [Float], _ x: Float) -> Float {
        if x <= xs[0] { return vs[0] }
        var i = 0
        while i + 2 < xs.count && xs[i + 1] < x { i += 1 }
        return vs[i] + (vs[i + 1] - vs[i]) * min(1, (x - xs[i]) / max(1e-6, xs[i + 1] - xs[i]))
    }
    static func ss(_ t: Float) -> Float { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }
    /// 머리 앞면 깊이 (정면 x, y) — 껍데기 계산(tools 의 거리장)과 같은 식 (눈 자리에서 0.01mm 안으로 맞춰 봄)
    static func zf(_ x: Float, _ y: Float) -> Float {
        let y0 = 1 - headR
        let w = y <= y0 ? headR : sqrt(max(0, headR * headR - (y - y0) * (y - y0)))
        guard w > 1e-6 else { return 0 }
        let d = 0.98 * w
        return d * pow(max(0, 1 - pow(abs(x / w), bodyPow)), 1 / bodyPow)
    }

    static let light = simd_normalize(SIMD3<Float>(0.35, 0.85, 0.45))
    /// 빛 받는 정도 (몸 기준 법선) — 움직이지 않는 그물과 휘는 그물이 같은 식이어야 이음매가 안 보임
    nonisolated static func shadeOf(_ n: SIMD3<Float>, _ lt: SIMD3<Float>) -> Float {
        let x = max(0, (simd_dot(n, lt) + 0.4) / 1.4)
        return min(0.98, max(0.02, 0.14 + 0.86 * x * sqrt(sqrt(x))))
    }
    static func shade(_ n: SIMD3<Float>) -> Float { shadeOf(n, light) }

    /// 팔다리 곡선 (뿌리 기준 M+1 점의 자리·돌림). f: 뿌리에서 앞으로, o: 몸 바깥으로, bend: 팔꿈치(앞으로)·무릎(뒤로) 굽힘, twist: 굽는 면 돌림.
    /// 굽힘은 한 점이 아니라 구간(팔 0.13~0.23 — 팔이 몸에서 떨어져 나오는 곳 아래, 다리 0.14~0.28)에 나눠 둥글게
    static func frames(arm: Bool, side: Float, f: Float, o: Float, bend: Float, twist: Float) -> ([SIMD3<Float>], [simd_float3x3]) {
        let L = arm ? armLen : legLen
        let base = simd_quatf(angle: side * o, axis: [0, 0, 1]) * simd_quatf(angle: -f, axis: [1, 0, 0]) * simd_quatf(angle: side * twist, axis: [0, 1, 0])
        var P: [SIMD3<Float>] = [], R: [simd_float3x3] = []
        P.reserveCapacity(M + 1); R.reserveCapacity(M + 1)
        var p = SIMD3<Float>(0, 0, 0)
        var prev = SIMD3<Float>(0, -1, 0)
        for i in 0...M {
            let s = L * Float(i) / Float(M)
            let q: simd_quatf
            if arm {
                q = base * simd_quatf(angle: side * lerp(armS, armTh, s), axis: [0, 0, 1]) * simd_quatf(angle: -bend * ss((s - 0.13) / 0.10), axis: [1, 0, 0])
            } else {
                q = base * simd_quatf(angle: bend * ss((s - 0.14) / 0.14), axis: [1, 0, 0])
            }
            let m = simd_matrix3x3(q)
            let d = m * SIMD3<Float>(0, -1, 0)
            if i > 0 { p += (prev + d) * (0.5 * L / Float(M)) }
            prev = d
            P.append(p); R.append(m)
        }
        return (P, R)
    }
    static let limbArm: [Bool] = [true, true, false, false]
    static let limbSide: [Float] = [1, -1, 1, -1]
    /// 팔다리 뿌리 (등뼈·골반 기준 = 엉덩이 마디 원점)
    static func limbRoot(_ k: Int) -> SIMD3<Float> {
        limbArm[k] ? SIMD3<Float>(limbSide[k] * armRoot.x, armRoot.y - hipY, 0) : SIMD3<Float>(limbSide[k] * legX, 0, 0)
    }

    /// 껍데기 (모든 블랭키씨가 같이 씀)
    final class Skin {
        let still: MeshResource                     // 움직이지 않는 몸 (등뼈 기준)
        let stillPos: [SIMD3<Float>], stillNrm: [SIMD3<Float>], stillIdx: [UInt32]
        let face: MeshResource
        // 휘는 쪽 (점마다)
        let idx: [UInt32]
        let limb: [Int8]                            // -1 몸만, 0 왼팔·1 오른팔·2 왼다리·3 오른다리
        let w: [Float]                              // 그 팔다리를 따르는 정도
        let seg: [Int32], segT: [Float]             // 곡선 칸 번호·사이
        let rel: [SIMD3<Float>], nrm: [SIMD3<Float>]    // 몸 기준 자리·법선 (등뼈 원점)
        let loc: [SIMD3<Float>], locN: [SIMD3<Float>]   // 쉬는 곡선 기준 자리·법선
        init(still: MeshResource, stillPos: [SIMD3<Float>], stillNrm: [SIMD3<Float>], stillIdx: [UInt32], face: MeshResource, idx: [UInt32], limb: [Int8], w: [Float],
             seg: [Int32], segT: [Float], rel: [SIMD3<Float>], nrm: [SIMD3<Float>], loc: [SIMD3<Float>], locN: [SIMD3<Float>]) {
            self.still = still; self.stillPos = stillPos; self.stillNrm = stillNrm; self.stillIdx = stillIdx; self.face = face
            self.idx = idx; self.limb = limb; self.w = w; self.seg = seg; self.segT = segT; self.rel = rel; self.nrm = nrm; self.loc = loc; self.locN = locN
        }
    }
    private static var skinCache: Skin?
    private static var tried = false
    static var skin: Skin? {
        if !tried { tried = true; skinCache = load() }
        return skinCache
    }

    /// 곡선 칸 사이 자리·돌림 (쉬는 곡선과 지금 곡선 모두 같은 식)
    static func at(_ P: [SIMD3<Float>], _ R: [simd_float3x3], _ i: Int, _ t: Float) -> (SIMD3<Float>, simd_float3x3) {
        let p = P[i] + (P[i + 1] - P[i]) * t
        let a = R[i], b = R[i + 1]
        return (p, simd_float3x3(a.columns.0 + (b.columns.0 - a.columns.0) * t, a.columns.1 + (b.columns.1 - a.columns.1) * t, a.columns.2 + (b.columns.2 - a.columns.2) * t))
    }

    /// 그물은 앱 안 model/ 에 (tex/ 는 빌드할 때 지우고 새로 만드는 폴더라 0.5.50에 넣었더니 지워져 블랭키씨가 안 나왔음)
    private static func load() -> Skin? {
        guard let url = Bundle.main.url(forResource: "blanky_mesh", withExtension: "bin", subdirectory: "model"),
              let data = try? Foundation.Data(contentsOf: url), data.count > 20 else { return nil }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Skin? in
            guard raw.count > 20, raw.load(fromByteOffset: 0, as: UInt32.self) == 0x314D_4B42 else { return nil }     // 'BKM1'
            func u32(_ o: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            func f32(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            let ns = u32(4), fs = u32(8), nd = u32(12), fd = u32(16)
            var o = 20
            guard raw.count >= 20 + ns * 24 + fs * 12 + nd * 36 + fd * 12 else { return nil }
            let off = SIMD3<Float>(0, hipY, 0)
            var sp: [SIMD3<Float>] = [], sn: [SIMD3<Float>] = []
            sp.reserveCapacity(ns); sn.reserveCapacity(ns)
            for _ in 0..<ns {
                sp.append(SIMD3<Float>(f32(o), f32(o + 4), f32(o + 8)) - off)
                sn.append(SIMD3<Float>(f32(o + 12), f32(o + 16), f32(o + 20)))
                o += 24
            }
            var si: [UInt32] = []
            si.reserveCapacity(fs * 3)
            for _ in 0..<(fs * 3) { si.append(UInt32(u32(o))); o += 4 }
            // 쉬는 자세 곡선
            var restP: [[SIMD3<Float>]] = [], restR: [[simd_float3x3]] = []
            for k in 0..<4 {
                let (P, R) = frames(arm: limbArm[k], side: limbSide[k], f: 0, o: 0, bend: 0, twist: 0)
                restP.append(P); restR.append(R)
            }
            var lim: [Int8] = [], ww: [Float] = [], sg: [Int32] = [], st: [Float] = []
            var rl: [SIMD3<Float>] = [], rn: [SIMD3<Float>] = [], lc: [SIMD3<Float>] = [], ln: [SIMD3<Float>] = []
            for _ in 0..<nd {
                let p = SIMD3<Float>(f32(o), f32(o + 4), f32(o + 8)) - off
                let n = SIMD3<Float>(f32(o + 12), f32(o + 16), f32(o + 20))
                let k = Int(f32(o + 24).rounded()), s = f32(o + 28), wv = f32(o + 32)
                o += 36
                rl.append(p); rn.append(n)
                if k >= 0 && k < 4 && wv > 0 {
                    let L = limbArm[k] ? armLen : legLen
                    let u = min(Float(M), max(0, s / L * Float(M)))
                    let i = min(M - 1, Int(u))
                    let t = u - Float(i)
                    let (P0, R0) = at(restP[k], restR[k], i, t)
                    let RT = R0.transpose
                    lim.append(Int8(k)); ww.append(wv); sg.append(Int32(i)); st.append(t)
                    lc.append(RT * (p - limbRoot(k) - P0)); ln.append(RT * n)
                } else {
                    lim.append(-1); ww.append(0); sg.append(0); st.append(0)
                    lc.append(.zero); ln.append(.zero)
                }
            }
            var di: [UInt32] = []
            di.reserveCapacity(fd * 3)
            for _ in 0..<(fd * 3) { di.append(UInt32(u32(o))); o += 4 }
            // 움직이지 않는 몸 그물 (그늘 구움)
            var g = Geo()
            g.pos = sp
            g.uv = sn.map { SIMD2<Float>(shade($0), 0.5) }
            g.idx = si
            // 얼굴: 머리 앞면에 점 눈 둘 + 두 눈 사이 작은 일자 (그림에서 잰 자리)
            var face = Geo()
            var nn: [SIMD3<Float>] = []
            for sx: Float in [1, -1] {
                let x = sx * 0.0268, y: Float = 0.9097
                ellipsoid(&face, c: SIMD3<Float>(x, y, zf(x, y) - 0.002) - off, r: SIMD3<Float>(0.0055, 0.0055, 0.0035), lat: 6, lon: 10, nOut: &nn)
            }
            ellipsoid(&face, c: SIMD3<Float>(0, 0.9097, zf(0, 0.9097) - 0.0006) - off, r: SIMD3<Float>(0.0065, 0.0011, 0.0022), lat: 4, lon: 10, nOut: &nn)
            guard let still = g.mesh("bkStill"), let fc = face.mesh("bkFace") else { return nil }
            return Skin(still: still, stillPos: sp, stillNrm: sn, stillIdx: si, face: fc, idx: di, limb: lim, w: ww, seg: sg, segT: st,
                        rel: rl, nrm: rn, loc: lc, locN: ln)
        }
    }

    /// 격자 점(줄 × 칸, 칸은 둘레로 이어짐)을 삼각형으로 (눈 같은 작은 타원체용). 법선 쪽이 앞면이 되게 감음
    static func emit(_ g: inout Geo, _ rows: [[SIMD3<Float>]], wrapRows: Bool, inside: (Int, Int) -> SIMD3<Float>,
                     dim: (Int, Int) -> Float = { _, _ in 1 }, nOut: inout [SIMD3<Float>]) {
        let nr = rows.count
        guard nr > 1, let nc = rows.first?.count, nc > 2 else { return }
        let base = g.pos.count
        var nrm = [SIMD3<Float>](repeating: .zero, count: nr * nc)
        for i in 0..<nr {
            for j in 0..<nc {
                let p = rows[i][j]
                let du = rows[i][(j + 1) % nc] - rows[i][(j + nc - 1) % nc]
                let i0 = wrapRows ? (i + nr - 1) % nr : max(0, i - 1)
                let i1 = wrapRows ? (i + 1) % nr : min(nr - 1, i + 1)
                let dv = rows[i1][j] - rows[i0][j]
                let out = p - inside(i, j)
                var n = simd_cross(du, dv)
                if simd_length(n) < 1e-9 { n = out }
                n = simd_length(n) > 1e-9 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
                if simd_dot(n, out) < 0 { n = -n }
                nrm[i * nc + j] = n
                g.pos.append(p)
                g.uv.append(SIMD2<Float>(shade(n) * dim(i, j), 0.5))
            }
        }
        nOut += nrm
        let pairs = wrapRows ? nr : nr - 1
        for i in 0..<pairs {
            let i2 = (i + 1) % nr
            for j in 0..<nc {
                let j2 = (j + 1) % nc
                let a = i * nc + j, b = i * nc + j2, c = i2 * nc + j2, d = i2 * nc + j
                for (x, y, z) in [(a, b, c), (a, c, d)] {
                    let px = g.pos[base + x], py = g.pos[base + y], pz = g.pos[base + z]
                    let fn = simd_cross(py - px, pz - px)
                    if simd_length(fn) < 1e-12 { continue }
                    let vn = nrm[x] + nrm[y] + nrm[z]
                    let ux = UInt32(base + x), uy = UInt32(base + y), uz = UInt32(base + z)
                    if simd_dot(fn, vn) >= 0 { g.idx += [ux, uy, uz] } else { g.idx += [ux, uz, uy] }
                }
            }
        }
    }

    static func ellipsoid(_ g: inout Geo, c: SIMD3<Float>, r: SIMD3<Float>, lat: Int = 12, lon: Int = 20, nOut: inout [SIMD3<Float>]) {
        var rows: [[SIMD3<Float>]] = []
        for i in 0...lat {
            let v = Float.pi / 2 - Float.pi * Float(i) / Float(lat)
            var row: [SIMD3<Float>] = []
            for j in 0..<lon {
                let u = 2 * Float.pi * Float(j) / Float(lon)
                row.append(c + SIMD3<Float>(r.x * cos(v) * cos(u), r.y * sin(v), r.z * cos(v) * sin(u)))
            }
            rows.append(row)
        }
        emit(&g, rows, wrapRows: false, inside: { _, _ in c }, nOut: &nOut)
    }

    /// 매트한 딥 다크 차콜 그라데이션 (그늘 → 빛 받는 쪽). 무채색이라 흑백에서도 그대로
    private static var rampTex: TextureResource?
    static func ramp() -> TextureResource? {
        if let r = rampTex { return r }
        let w = 64
        guard let ctx = CGContext(data: nil, width: w, height: 1, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * 4)
        for i in 0..<w {
            let s = Float(i) / Float(w - 1)
            let v = UInt8(min(255, max(0, (0.04 + 0.3 * s) * 255)))
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = 255
        }
        guard let cg = ctx.makeImage() else { return nil }
        rampTex = try? TextureResource.generate(from: cg, options: .init(semantic: .color))
        return rampTex
    }

    static func bodyMat(_ look: LookMode, tint: SIMD3<Float>) -> RealityKit.Material {
        if look == .line { return Ink.paper(0) }
        let tc = Tex.with(look) { Tex.color(Worlds.safe(tint, min: 0.45)) }
        var m = UnlitMaterial(color: tc)
        if let t = ramp() {
            var p = MaterialParameters.Texture(t)
            p.sampler = Tex.clamp
            m.color = .init(tint: tc, texture: p)
        }
        // 양면: 팔을 앞으로 내밀면 겨드랑이 접히는 곳의 작은 삼각형들이 뒤집혀(뒷면) 안 그려져 그 틈으로 뒤가 하얗게 비쳤음
        m.faceCulling = .none
        return m
    }
}

// MARK: - 휘는 껍데기
private struct BKVert {
    var p: SIMD3<Float>
    var uv: SIMD2<Float>
}

/// 한 명의 휘는 껍데기 (팔다리와 그 둘레 — 골반 기준). 매 화면 팔다리 곡선을 따라 점을 다시 놓음 (LowLevelMesh).
/// 몸 쪽 점은 등뼈 돌림을, 팔다리 쪽 점은 그 곡선을, 그 사이는 무게만큼 섞어 → 어깨·엉덩이가 끊김 없이 늘어남
@MainActor
final class BlankySkin {
    let entity: ModelEntity
    private let hull: (LowLevelMesh, ModelEntity)?             // 선 그림 외곽선 껍데기
    private let mesh: LowLevelMesh
    private let S: BlankyMesh.Skin
    private let grow: Float
    private(set) var hand = SIMD3<Float>(0, 0, 0)              // 오른손 쥐는 자리 (등뼈 기준)

    init?(_ S: BlankyMesh.Skin, material: RealityKit.Material, grow: Float) {
        self.S = S
        self.grow = grow
        func make(_ mat: RealityKit.Material) -> (LowLevelMesh, ModelEntity)? {
            let attrs = [LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: MemoryLayout<BKVert>.offset(of: \BKVert.p) ?? 0),
                         LowLevelMesh.Attribute(semantic: .uv0, format: .float2, offset: MemoryLayout<BKVert>.offset(of: \BKVert.uv) ?? 16)]
            let desc = LowLevelMesh.Descriptor(vertexCapacity: S.rel.count, vertexAttributes: attrs,
                                               vertexLayouts: [LowLevelMesh.Layout(bufferIndex: 0, bufferStride: MemoryLayout<BKVert>.stride)],
                                               indexCapacity: S.idx.count)
            guard let m = try? LowLevelMesh(descriptor: desc) else { return nil }
            let ids = S.idx
            m.withUnsafeMutableIndices { raw in
                ids.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
            }
            m.parts.replaceAll([LowLevelMesh.Part(indexCount: ids.count, topology: .triangle,
                                                  bounds: BoundingBox(min: SIMD3<Float>(repeating: -0.9), max: SIMD3<Float>(repeating: 0.9)))])
            guard let res = try? MeshResource(from: m) else { return nil }
            return (m, ModelEntity(mesh: res, materials: [mat]))
        }
        guard let main = make(material) else { return nil }
        mesh = main.0
        entity = main.1
        hull = grow > 0 ? make(Ink.hullMat) : nil
        if let h = hull { entity.addChild(h.1) }
    }

    /// spine: 등뼈 돌림 (골반 기준), limbs: 왼팔·오른팔·왼다리·오른다리 (앞으로, 바깥으로, 굽힘, 굽는 면 돌림)
    /// contact: 앉는 면 (골반 기준 높이, 앞 모서리 z, 세기) — 면보다 아래로 내려간 점을 면 위로 부드럽게 올려 폄 (모서리 앞쪽만)
    /// rig: 이 자세의 골반·등뼈·손 자리 놓기 — 휜 껍데기를 담을 때 함께 함 (따로 먼저 놓으면, 계산이 끝나기 전 한두 장 동안
    /// 등뼈에 붙은 몸(안 휘는 부분)과 휜 팔다리가 서로 다른 자세라 이음매가 벌어져 껍데기가 깨져 보였음 — 0.5.66)
    func update(spine: simd_quatf, limbs: [SIMD4<Float>], contact: SIMD3<Float>? = nil, rig rig0: @escaping (SIMD3<Float>) -> Void = { _ in }) {
        let Rs = simd_matrix3x3(spine), RsT = Rs.transpose
        var P: [[SIMD3<Float>]] = [], R: [[simd_float3x3]] = []
        for k in 0..<4 {
            let a = limbs[k]
            let (p, r) = BlankyMesh.frames(arm: BlankyMesh.limbArm[k], side: BlankyMesh.limbSide[k], f: a.x, o: a.y, bend: a.z, twist: a.w)
            P.append(p); R.append(r)
        }
        let roots = (0..<4).map { BlankyMesh.limbRoot($0) }
        // 오른손 쥐는 자리: 팔 끝에서 손바닥 가운데 (손은 손목에서 0.1 안으로 기움)
        let Re = R[1][BlankyMesh.M] * simd_matrix3x3(simd_quatf(angle: 0.1, axis: [0, 0, 1]))
        hand = roots[1] + P[1][BlankyMesh.M] + Re * SIMD3<Float>(0, -0.05, 0)
        let lt = BlankyMesh.light, gw = grow
        // 팔다리 곡선 칸마다 자리·돌림과 다음 칸까지의 차이를 한 번만 (점마다 다시 빼지 않게) — 0.5.58까지는 점마다 칸 둘을 꺼내 섞고
        // 배열을 새로 만들어 블랭키씨 한 명이 매 화면 1ms 넘게 걸렸음 (바다 세계 4ms의 대부분)
        let M = BlankyMesh.M
        var segP = [SIMD3<Float>](repeating: .zero, count: 4 * M), segDP = segP
        var segR = [simd_float3x3](repeating: simd_float3x3(1), count: 4 * M), segDR = segR
        for k in 0..<4 {
            for i in 0..<M {
                let j = k * M + i
                segP[j] = (k < 2 ? roots[k] : roots[k]) + P[k][i]
                segDP[j] = P[k][i + 1] - P[k][i]
                segR[j] = R[k][i]
                segDR[j] = R[k][i + 1] - R[k][i]
            }
        }
        let job = SkinJob(Rs: Rs, RsT: RsT, segP: segP, segDP: segDP, segR: segR, segDR: segDR, M: M, contact: contact, lt: lt, gw: gw,
                          hasHull: hull != nil && gw > 0, rel: S.rel, nrm: S.nrm, w: S.w, limb: S.limb, seg: S.seg, segT: S.segT, loc: S.loc, locN: S.locN)
        // 점 1만 5천 개를 휘는 계산은 메인 스레드 밖에서 (메인은 다 된 것을 껍데기에 옮겨 담기만). 0.5.58~0.5.63 은 메인에서 해서
        // 한 명마다 화면 한 장의 시간을 많이 먹었고, 그걸 줄이려 멀리 있는 블랭키씨 자세를 덜 자주 바꿨다가 움직임이 끊겼음.
        // 처음 한 번만 바로 (껍데기가 비어 보이지 않게). 계산 중이면 가장 최근 자세만 남겨 두었다가 끝나면 이어서
        let hv = hand
        let rig: () -> Void = { rig0(hv) }                              // 이 자세의 손 자리를 함께 넘김
        if !started {
            started = true
            let r = Self.compute(job)
            commit(r.0, r.1)
            rig()
            return
        }
        if busy { pendingJob = (job, rig); return }
        launch(job, rig)
    }

    private var started = false, busy = false
    private var pendingJob: (SkinJob, () -> Void)?

    private func launch(_ job: SkinJob, _ rig: @escaping () -> Void) {
        busy = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let r = BlankySkin.compute(job)
            Task { @MainActor [weak self] in self?.finish(r, rig) }
        }
    }

    private func finish(_ r: ([BKVert], [BKVert]), _ rig: () -> Void) {
        commit(r.0, r.1)
        rig()
        busy = false
        if let p = pendingJob { pendingJob = nil; launch(p.0, p.1) }
    }

    private func commit(_ a: [BKVert], _ b: [BKVert]) {
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            a.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        if let h = hull, !b.isEmpty {
            h.0.withUnsafeMutableBytes(bufferIndex: 0) { raw in
                b.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
            }
        }
    }

    nonisolated private static func compute(_ job: SkinJob) -> ([BKVert], [BKVert]) {
        let n = job.rel.count
        var buf = [BKVert](repeating: BKVert(p: .zero, uv: .zero), count: n)
        var hbuf = [BKVert](repeating: BKVert(p: .zero, uv: .zero), count: job.hasHull ? n : 0)
        let Rs = job.Rs, RsT = job.RsT, M = job.M, lt = job.lt, gw = job.gw, hasHull = job.hasHull, contact = job.contact
        let segP = job.segP, segDP = job.segDP, segR = job.segR, segDR = job.segDR
        job.rel.withUnsafeBufferPointer { rel in
        job.nrm.withUnsafeBufferPointer { nrm in
        job.w.withUnsafeBufferPointer { wt in
        job.limb.withUnsafeBufferPointer { lb in
        job.seg.withUnsafeBufferPointer { sg in
        job.segT.withUnsafeBufferPointer { st in
        job.loc.withUnsafeBufferPointer { loc in
        job.locN.withUnsafeBufferPointer { locN in
        buf.withUnsafeMutableBufferPointer { out in
        hbuf.withUnsafeMutableBufferPointer { hout in
            for v in 0..<n {
                var pos = Rs * rel[v]
                var ns = nrm[v]                                   // 등뼈 기준 법선 (그늘은 이것으로 — 움직이지 않는 몸과 같게)
                let w = wt[v]
                if w > 0 {
                    let k = Int(lb[v])
                    let j = k * M + Int(sg[v])
                    let tt = st[v]
                    let rk = segR[j] + segDR[j] * tt
                    var lp = segP[j] + segDP[j] * tt + rk * loc[v]
                    var ln = rk * locN[v]
                    if k < 2 {
                        lp = Rs * lp                                // 팔: 등뼈 기준 → 골반 기준
                    } else {
                        ln = RsT * ln                               // 다리: 그늘용 등뼈 기준 법선
                    }
                    pos = pos * (1 - w) + lp * w
                    let nb = ns * (1 - w) + ln * w
                    let l = simd_length(nb)
                    if l > 1e-6 { ns = nb / l }
                }
                if let c = contact {
                    // 부드러운 최댓값 max(y, 면): 면 가까이에선 둥글게 이어져 접힌 자국이 나지 않음 (면에 닿은 곳은 면 위 5mm 안)
                    let d = pos.y - c.x
                    if d < 0.02 && pos.z < c.y + 0.03 {
                        let up = c.x + (d + (d * d + 1e-4).squareRoot()) * 0.5
                        let wz = max(0, min(1, (c.y + 0.03 - pos.z) / 0.03)) * c.z
                        pos.y += (up - pos.y) * wz
                    }
                }
                let sh = BlankyMesh.shadeOf(ns, lt)
                out[v] = BKVert(p: pos, uv: SIMD2<Float>(sh, 0.5))
                if hasHull { hout[v] = BKVert(p: pos + Rs * ns * gw, uv: SIMD2<Float>(sh, 0.5)) }
            }
        }}}}}}}}}}
        return (buf, hbuf)
    }
}

/// 휘는 계산 한 번에 필요한 것 (모두 값 — 메인 스레드 밖에서 써도 되게)
private struct SkinJob {
    let Rs: simd_float3x3, RsT: simd_float3x3
    let segP: [SIMD3<Float>], segDP: [SIMD3<Float>]
    let segR: [simd_float3x3], segDR: [simd_float3x3]
    let M: Int
    let contact: SIMD3<Float>?
    let lt: SIMD3<Float>, gw: Float
    let hasHull: Bool
    let rel: [SIMD3<Float>], nrm: [SIMD3<Float>], w: [Float], limb: [Int8], seg: [Int32], segT: [Float], loc: [SIMD3<Float>], locN: [SIMD3<Float>]
}

// MARK: - 한 명
@MainActor
final class BlankyFigure {
    let root = Entity()                 // 발바닥 자리, 바라보는 쪽(+z)
    let H: Float                        // 키 (m)
    private let pelvis = Entity(), spine = Entity()
    private var skin: BlankySkin?                       // 팔다리·어깨·엉덩이 둘레 (휘는 껍데기)
    let hand = Entity()                 // 오른손 쥐는 자리 (자리만 따라감 — 잔·담배는 몸과 같은 방향으로 바로 섬)
    let chest = Entity()                // 가슴 앞 (펼친 책)
    private var orbs: [(e: Entity, base: SIMD3<Float>, amp: Float, period: Float, core: Entity, glow: Entity?, r: Float)] = []
    private var orbsGo = false
    private let look: LookMode
    private let tint: SIMD3<Float>
    private let pen: Float
    private let order: Int32

    /// 몸 자세 (키 1 기준 거리, 라디안). 팔다리는 그림의 선 자세(팔이 어깨 비탈을 따라 벌어져 늘어진 모양)에서 더하는 값
    struct Pose {
        var lift: Float = 0                         // 엉덩이 마디 높이 더함
        var sway = SIMD2<Float>(0, 0)               // 골반 옆(x)·앞(z) 밀림
        var pelvisYaw: Float = 0, pelvisRoll: Float = 0
        var lean: Float = 0, twist: Float = 0, side: Float = 0          // 몸 숙임(앞 +)·비틂·옆 기울임
        var headPitch: Float = 0, headYaw: Float = 0, headRoll: Float = 0  // 머리가 몸과 한 덩어리 → 몸을 조금 더 숙이고·돌리고·기울여 나타냄
        var arm: [SIMD3<Float>] = [SIMD3<Float>(0, 0, 0.03), SIMD3<Float>(0, 0, 0.03)]   // 앞으로·바깥으로·팔꿈치 굽힘
        var armTwist: [Float] = [0, 0]                                                  // 팔 굽는 면 돌림
        var leg: [SIMD3<Float>] = [SIMD3<Float>(0, 0, 0), SIMD3<Float>(0, 0, 0)]      // 엉덩이 앞으로·옆으로·무릎 굽힘
        /// 앉는 면 (발바닥 기준 높이, 키 1 기준)과 엉덩이 마디에서 앞 모서리까지 거리: 있으면 면보다 아래로 내려간 살(엉덩이·허벅지)을
        /// 면 위로 눌러 펴서 닿게 함 — 엉덩이와 눕힌 허벅지 아랫면 높이가 껍데기에서 3.7% 달라, 엉덩이 마디 높이만으로는
        /// 어느 한쪽이 뜨거나(0.5.63) 파묻혔음(0.5.64)
        var seatY: Float? = nil
        var seatEdge: Float = 9

        static func mix(_ a: Pose, _ b: Pose, _ k: Float) -> Pose {
            func l(_ x: Float, _ y: Float) -> Float { x + (y - x) * k }
            var p = Pose()
            p.lift = l(a.lift, b.lift); p.sway = a.sway + (b.sway - a.sway) * k
            p.pelvisYaw = l(a.pelvisYaw, b.pelvisYaw); p.pelvisRoll = l(a.pelvisRoll, b.pelvisRoll)
            p.lean = l(a.lean, b.lean); p.twist = l(a.twist, b.twist); p.side = l(a.side, b.side)
            p.headPitch = l(a.headPitch, b.headPitch); p.headYaw = l(a.headYaw, b.headYaw); p.headRoll = l(a.headRoll, b.headRoll)
            for i in 0..<2 {
                p.arm[i] = a.arm[i] + (b.arm[i] - a.arm[i]) * k
                p.armTwist[i] = l(a.armTwist[i], b.armTwist[i])
                p.leg[i] = a.leg[i] + (b.leg[i] - a.leg[i]) * k
            }
            p.seatY = b.seatY ?? a.seatY
            p.seatEdge = b.seatY != nil ? b.seatEdge : a.seatEdge
            return p
        }
    }

    /// height: 키(m), orbs: 배 구멍 빛 구슬 수, pen: 선 그림 외곽선 굵기(m), order: 그리는 순서 (세계 6, 방 안 26)
    init?(height: Float, look: LookMode, tint: SIMD3<Float>, orbs n: Int, seed: UInt64, pen: Float, order: Int32) {
        guard let S = BlankyMesh.skin else { return nil }
        H = height
        self.look = look
        self.tint = tint
        self.pen = pen
        self.order = order
        root.scale = SIMD3<Float>(repeating: height)
        let body = BlankyMesh.bodyMat(look, tint: tint)
        let eye: RealityKit.Material = look == .line ? Ink.line : UnlitMaterial(color: UIColor(white: 0.012, alpha: 1))
        pelvis.position = SIMD3<Float>(0, BlankyMesh.hipY, 0)
        root.addChild(pelvis)
        pelvis.addChild(spine)
        let w = pen / height
        // 움직이지 않는 몸 (등뼈를 따라 기울기만) + 얼굴
        let still = ModelEntity(mesh: S.still, materials: [body])
        spine.addChild(still)
        Sorting.apply(still, Int(order))
        if look == .line {
            // 외곽선: 법선 쪽으로 펜 굵기만큼 부풀린 껍데기의 뒷면 (몸과 휘는 껍데기가 같은 방식이라 이음매에서 선이 끊기지 않게)
            var g = Geo()
            g.pos = zip(S.stillPos, S.stillNrm).map { $0 + $1 * w }
            g.uv = S.stillPos.map { _ in SIMD2<Float>(0.5, 0.5) }
            g.idx = S.stillIdx
            if let e = g.entity("bkStillHull", Ink.hullMat) { spine.addChild(e); Sorting.apply(e, Int(order)) }
        }
        let face = ModelEntity(mesh: S.face, materials: [eye])
        spine.addChild(face)
        Sorting.apply(face, Int(order))
        if let sk = BlankySkin(S, material: body, grow: look == .line ? w : 0) {
            pelvis.addChild(sk.entity)
            Sorting.apply(sk.entity, Int(order))
            skin = sk
        }
        spine.addChild(hand)
        chest.position = SIMD3<Float>(0, 0.225, 0.235)                  // 책: 읽는 자세에서 두 손(armBook, 몸 앞 23cm·몸 높이 0.217)이 양쪽 아래를 받치는 자리
        chest.orientation = BK.rx(0.9)
        spine.addChild(chest)
        // 배 구멍 속 빛 하나: 빛깔은 저마다(무작위), 천천히 떠오르내리며 은은하게 숨 쉬듯 커졌다 작아짐 (빛무리는 반투명, 깊이 안 씀)
        var g = SeededRNG(seed: seed)
        let cols: [SIMD3<Float>] = [[0.2, 0.78, 0.86], [0.84, 0.58, 0.16], [1.0, 0.36, 0.72], [0.62, 1.0, 0.38], [1.0, 0.88, 0.35], [0.45, 0.6, 1.0], [0.75, 0.5, 1.0]]
        let core = MeshResource.generateSphere(radius: 1)
        for _ in 0..<min(1, n) {
            let c = cols[Int(g.next() % UInt64(cols.count))]
            let r = Float.random(in: 0.021...0.026, using: &g)
            let holder = Entity()
            let base = SIMD3<Float>(Float.random(in: -0.006...0.006, using: &g), BlankyMesh.hollowY + Float.random(in: -0.02...0.02, using: &g), 0)
            holder.position = base
            spine.addChild(holder)
            let mat: RealityKit.Material = look == .line ? Ink.paper(0) : Tex.with(look) { UnlitMaterial(color: Tex.color(c)) }
            let e = ModelEntity(mesh: core, materials: [mat])
            e.scale = SIMD3<Float>(repeating: r)
            holder.addChild(e)
            if look == .line { Ink.hull(e, width: pen / height) }
            Sorting.apply(e, Int(order))
            var glow: Entity? = nil
            if look != .line {
                var hm = Tex.with(look) { UnlitMaterial(color: Tex.color(c)) }
                hm.blending = .transparent(opacity: .init(scale: 0.3))
                hm.writesDepth = false
                let h = ModelEntity(mesh: core, materials: [hm])
                h.scale = SIMD3<Float>(repeating: r * 1.5)
                Sorting.apply(h, 30)
                holder.addChild(h)
                glow = h
            }
            orbs.append((holder, base, Float.random(in: 0.006...0.01, using: &g), Float.random(in: 2.6...3.8, using: &g), e, glow, r))
        }
        apply(Pose())
    }

    /// 방 조명에 맞춰 어둡게 (음악감상실 — 방·가구와 같이). 배 속 빛은 그대로 (스스로 빛남)
    private var dimBase: [ObjectIdentifier: [RealityKit.Material]] = [:]
    private var dimNow: Float = 1
    func dim(_ k: Float) {
        guard abs(k - dimNow) > 0.01 else { return }
        dimNow = k
        let skip = Set(orbs.map { ObjectIdentifier($0.e) })
        func walk(_ e: Entity) {
            if skip.contains(ObjectIdentifier(e)) { return }
            if let m = e as? ModelEntity, var mc = m.model {
                let id = ObjectIdentifier(m)
                let base = dimBase[id] ?? mc.materials
                dimBase[id] = base
                mc.materials = base.map { mt in
                    guard var u = mt as? UnlitMaterial else { return mt }
                    var r: CGFloat = 0, gg: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    u.color.tint.getRed(&r, green: &gg, blue: &b, alpha: &a)
                    let q = CGFloat(k)
                    u.color.tint = UIColor(red: r * q, green: gg * q, blue: b * q, alpha: a)
                    return u
                }
                m.model = mc
            }
            for ch in e.children { walk(ch) }
        }
        walk(root)
    }

    private func part(_ m: MeshResource, _ mat: RealityKit.Material, _ parent: Entity, ink: Bool = true) {
        let e = ModelEntity(mesh: m, materials: [mat])
        parent.addChild(e)
        if look == .line && ink { Ink.hull(e, width: pen / H) }
        Sorting.apply(e, Int(order))
    }

    private func propMat(_ c: SIMD3<Float>) -> RealityKit.Material {
        look == .line ? Ink.paper(0) : Tex.with(look) { UnlitMaterial(color: Tex.color(c * Worlds.safe(tint, min: 0.5))) }
    }
    private func prop(_ m: MeshResource, _ mat: RealityKit.Material, _ parent: Entity, at p: SIMD3<Float>, rot: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0])) -> ModelEntity {
        let e = ModelEntity(mesh: m, materials: [mat])
        e.position = p
        e.orientation = rot
        parent.addChild(e)
        if look == .line { Ink.hull(e, width: pen / H) }
        Sorting.apply(e, Int(order))
        return e
    }

    /// 오른손 머그잔 (몸과 같은 방향으로 바로 섬)
    private(set) var cupBase = SIMD3<Float>.zero
    func addCup() -> Entity {
        let k = 1 / H
        let holder = Entity()
        hand.addChild(holder)
        // 잔 옆면이 손바닥에 닿게: 손(오른손)보다 몸 안쪽(+x)으로 잔 반지름 + 손바닥 두께만큼 — 0.5.46은 잔 가운데를 손 자리에 둬 손이 잔에 파묻혔음
        holder.position = SIMD3<Float>(0.04 * k + 0.013, 0.008, 0.004)
        cupBase = holder.position
        _ = prop(.generateCylinder(height: 0.095 * k, radius: 0.04 * k), propMat([0.93, 0.91, 0.87]), holder, at: .zero)
        let coffee: RealityKit.Material = look == .line ? Ink.paper(1) : Tex.with(look) { UnlitMaterial(color: Tex.color(SIMD3<Float>(0.24, 0.14, 0.07) * Worlds.safe(tint, min: 0.5))) }
        _ = prop(.generateCylinder(height: 0.004 * k, radius: 0.034 * k), coffee, holder, at: SIMD3<Float>(0, 0.046 * k, 0))
        return holder
    }

    /// 가슴 앞에 펼친 책 (양쪽 장이 V자로 벌어짐)
    func addBook<G: RandomNumberGenerator>(using g: inout G) -> Entity {
        let k = 1 / H
        let holder = Entity()
        chest.addChild(holder)
        let covers: [SIMD3<Float>] = [[0.55, 0.16, 0.14], [0.14, 0.28, 0.5], [0.2, 0.4, 0.26], [0.75, 0.6, 0.3]]
        let cover = propMat(covers[Int(g.next() % UInt64(covers.count))])
        let page = propMat([0.95, 0.92, 0.84])
        for s: Float in [1, -1] {
            let half = Entity()
            half.orientation = BK.ry(s * 0.28)
            holder.addChild(half)
            _ = prop(.generateBox(width: 0.13 * k, height: 0.19 * k, depth: 0.012 * k), page, half, at: SIMD3<Float>(s * 0.066 * k, 0, 0))
            _ = prop(.generateBox(width: 0.135 * k, height: 0.195 * k, depth: 0.004 * k), cover, half, at: SIMD3<Float>(s * 0.066 * k, 0, 0.008 * k))
        }
        return holder
    }

    func apply(_ p: Pose) {
        // 자세는 매 화면 (0.5.59에 넣은 '멀수록 덜 자주(초당 15~30번)'는 걸음·몸짓을 끊어 보이게 해서 0.5.64에 뺌 — 화면 갱신 수와 상관 없었음)
        let pp = SIMD3<Float>(p.sway.x, BlankyMesh.hipY + p.lift, p.sway.y)
        let pq = BK.ry(p.pelvisYaw) * BK.rz(p.pelvisRoll)
        let sq = BK.ry(p.twist + 0.4 * p.headYaw) * BK.rx(p.lean + 0.5 * p.headPitch) * BK.rz(p.side + 0.5 * p.headRoll)
        guard let sk = skin else {
            pelvis.position = pp; pelvis.orientation = pq; spine.orientation = sq
            return
        }
        // 앉는 면: 골반 기준 높이로. 엉덩이가 앉는 높이(면 + sitOn)에 3cm 안으로 내려왔을 때만 (앉고 일어서는 동안 서 있는 다리를 펴지 않게)
        var contact: SIMD3<Float>? = nil
        if let sy = p.seatY {
            let hip = BlankyMesh.hipY + p.lift
            let w = max(0, min(1, 1 - (hip - sy - BlankyMesh.sitOn) / 0.03))
            if w > 0 { contact = SIMD3<Float>(sy - hip, p.seatEdge, w) }
        }
        sk.update(spine: sq, limbs: [SIMD4<Float>(p.arm[0], p.armTwist[0]), SIMD4<Float>(p.arm[1], p.armTwist[1]),
                                     SIMD4<Float>(p.leg[0], 0), SIMD4<Float>(p.leg[1], 0)], contact: contact) { [weak self] hv in
            // 휜 껍데기와 같은 때에 놓음 (위 update 설명)
            guard let self else { return }
            self.pelvis.position = pp; self.pelvis.orientation = pq; self.spine.orientation = sq
            self.hand.position = hv
        }
    }

    /// 빛 구슬 떠오르내림은 장면에 들어간 뒤 한 번 RealityKit 되풀이 움직임으로 맡김 (앱이 매 화면 옮기지 않게 — 기준서 5-0)
    func tick() {
        guard !orbsGo, root.scene != nil else { return }
        orbsGo = true
        let id = simd_quatf(angle: 0, axis: [0, 1, 0])
        func loop(_ e: Entity, _ a: Transform, _ b: Transform, _ d: Float) {
            let anim = FromToByAnimation<Transform>(from: a, to: b, duration: TimeInterval(d), timing: .easeInOut, bindTarget: .transform, repeatMode: .autoReverse)
            if let r = try? AnimationResource.generate(with: anim) { e.playAnimation(r) }
        }
        for o in orbs {
            loop(o.e, Transform(scale: .one, rotation: id, translation: o.base - SIMD3<Float>(0, o.amp, 0)),
                 Transform(scale: .one, rotation: id, translation: o.base + SIMD3<Float>(0, o.amp, 0)), o.period)
            // 숨 쉬는 빛 (들숨 2.2초·날숨 2.2초): 작고 어두울 때 → 크고 밝게, 다시 작고 어둡게 — 크기와 밝기를 한 묶음(같은 시간·같은 곡선)으로.
            // 0.5.80 까지는 크기만, 0.5.81 은 밝기만(크기 숨쉬기를 빼서 숨 쉬는 느낌이 사라졌고 밝기 차도 작았음).
            // 밝기는 투명도로: 빛 알은 배 구멍의 어두운 속을 비쳐 0.12 일 땐 거의 꺼진 듯, 빛무리는 사라졌다 퍼짐. 선 그림은 종이라 크기만
            func breathe(_ e: Entity, _ s0: Float, _ s1: Float, _ a0: Float?, _ a1: Float) {
                let tr = FromToByAnimation<Transform>(from: Transform(scale: SIMD3<Float>(repeating: s0), rotation: id, translation: .zero),
                                                      to: Transform(scale: SIMD3<Float>(repeating: s1), rotation: id, translation: .zero),
                                                      duration: 2.2, timing: .easeInOut, bindTarget: .transform, repeatMode: .autoReverse)
                guard let rt = try? AnimationResource.generate(with: tr) else { return }
                guard let a0 else { e.playAnimation(rt); return }
                e.components.set(OpacityComponent(opacity: a0))
                let op = FromToByAnimation<Float>(from: a0, to: a1, duration: 2.2, timing: .easeInOut, bindTarget: .opacity, repeatMode: .autoReverse)
                // 같은 엔티티에 따로 두 번 틀면 나중 것이 앞 것을 갈아치울 수 있어 한 묶음으로
                if let ro = try? AnimationResource.generate(with: op), let g = try? AnimationResource.group(with: [rt, ro]) {
                    e.playAnimation(g)
                } else {
                    e.playAnimation(rt)
                }
            }
            let lit = o.glow != nil                                         // 선 그림엔 빛무리가 없음
            breathe(o.core, o.r * 0.9, o.r * 1.06, lit ? 0.12 : nil, 1)
            if let gl = o.glow { breathe(gl, o.r * 1.15, o.r * 2.0, 0.1, 1) }
        }
    }

    // MARK: 자세
    /// 다리(무릎이 휘는 곳 가운데까지 0.21, 그 아래 발바닥까지 0.23)로 엉덩이 마디(바닥에서 h)에서 앞 z 의 바닥에 발을 둠 → (엉덩이 앞으로, 무릎 굽힘)
    static func legIK(h: Float, z: Float) -> (Float, Float) {
        let L1 = BlankyMesh.thigh, L2 = BlankyMesh.shin
        let d = min(L1 + L2 - 0.001, max(abs(L1 - L2) + 0.02, sqrt(h * h + z * z)))
        let th = atan2(z, h)
        let a = acos(min(1, max(-1, (L1 * L1 + d * d - L2 * L2) / (2 * L1 * d))))
        let b = acos(min(1, max(-1, (L1 * L1 + L2 * L2 - d * d) / (2 * L1 * L2))))
        return (th + a, Float.pi - b)
    }

    // 팔 자세 (손이 닿는 자리를 팔 길이로 풀어 둔 값 — 앞으로, 바깥으로, 굽힘, 굽는 면 돌림)
    // 서 있는 기본 자세(어깨 비탈을 따라 옆으로 늘어진 팔)에서 그대로 앞으로 내밀어 닿게: 어깨를 몸 쪽으로 당기지 않고(바깥으로 0 이상),
    // 팔 가운데 줄이 몸 속을 지나지 않게(몸 겉 + 팔 굵기 밖) 팔 길이로 풀어 둔 값. 굽힘은 팔이 몸에서 떨어져 나오는 곳 아래에서 둥글게.
    // (0.5.49 까지는 손 자리만 맞춰 어깨를 몸 쪽으로 당기고 굽는 면을 돌려, 팔이 몸 안으로 파고들거나 뒤에서 나오는 것처럼 보였음)
    static let armSip = SIMD4<Float>(0.55, 0.3, 2.6, 0)               // 손(잔)을 입 앞으로 (몸을 조금 숙여 마심)
    // 손이 닿는 자세는 모두 '서 있는 기본 자세(옆으로 늘어뜨림)'에서 위팔을 앞으로만 내밀고(f ≥ 0) 팔꿈치를 굽혀 풂.
    // 0.5.49는 위팔을 뒤로 젖힌(f < 0) 값이라 팔이 등 뒤에서 돌아 나오는 것처럼 보였음
    // 0.5.81: 팔 길이로 손 자리를 계산해 보니(몸 숙임 0.1 포함) 1.0·1.1 은 손바닥 가운데가 허벅지 윗면(마디 위 0.04)보다 1~3cm(키 1 기준) 아래 —
    // 손이 무릎에 파묻히고 잔 밑이 허벅지 속에 박혀 있었음 → 손바닥이 무릎 위에 얹히고(0.056), 잔 밑이 허벅지 윗면에 닿게(0.07)
    static let armLap = SIMD4<Float>(0, 0, 1.32, 0)                   // 앉아서 잔을 무릎 위에
    static let armKnee = SIMD4<Float>(0, 0, 1.25, 0)                  // 앉아서 손을 무릎에
    static let armBook = SIMD4<Float>(0, 0, 1.9, 0)                   // 가슴 앞 책 (위팔은 몸 옆에 내리고 아래팔만 앞으로)
    static let armWarm = SIMD4<Float>(0.45, 0, 0.9, 0)                // 모닥불에 손 쬠
    static let armWaist = SIMD4<Float>(0, 0.1, 1.1, 0)                // 손을 허리 앞에
    static let armGround = SIMD4<Float>(-1.15, 0.05, 0.9, 0)          // 뒤로 바닥 짚음 (몸 0.55 젖힘)
    static func setArm(_ p: inout Pose, _ k: Int, _ a: SIMD4<Float>) {
        p.arm[k] = SIMD3<Float>(a.x, a.y, a.z)
        p.armTwist[k] = a.w
    }
    static func mixArm(_ p: inout Pose, _ k: Int, _ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) { setArm(&p, k, a + (b - a) * t) }

    /// 걷기: ph 걸음 위상(한 바퀴 = 두 걸음). 골반이 느리게 흔들리고 팔은 한 박자 늦게 둥글게 휘며 따라옴 (흐느적)
    static func walk(_ ph: Float, t: Float) -> Pose {
        var p = Pose()
        let s = sin(ph), c = cos(ph)
        p.leg[0] = SIMD3<Float>(0.3 * s, 0.01, 0.06 + 0.55 * max(0, c))
        p.leg[1] = SIMD3<Float>(-0.3 * s, 0.01, 0.06 + 0.55 * max(0, -c))
        p.lift = -0.012 + 0.01 * cos(2 * ph)
        p.pelvisYaw = 0.1 * s
        p.pelvisRoll = 0.04 * s
        p.sway = SIMD2<Float>(0.009 * s, 0)
        p.twist = -0.1 * s
        p.lean = 0.05
        p.side = -0.06 * s + 0.035 * sin(t * 0.37)
        let la = sin(ph - 0.6)
        p.arm[0] = SIMD3<Float>(-0.28 * la, 0.03 + 0.02 * s, 0.06 + 0.2 * (0.5 + 0.5 * sin(ph - 1.6)))
        p.arm[1] = SIMD3<Float>(0.28 * la, 0.03 - 0.02 * s, 0.06 + 0.2 * (0.5 - 0.5 * sin(ph - 1.6)))
        p.headPitch = 0.04 * sin(2 * ph - 0.9)
        p.headRoll = 0.1 * sin(t * 0.31) + 0.03 * s
        p.headYaw = 0.12 * sin(t * 0.23)
        return p
    }

    /// 서 있기: 숨 쉬듯 몸이 오르내리고, 무게를 이쪽저쪽으로 옮기며 기우뚱, 팔은 늘어져 흔들, 가끔 두리번·발 고쳐 딛기.
    /// 0.5.51까지는 움직임이 아주 느리고(두리번 한 번에 48초) 작아 가구처럼 우두커니 서 있는 것으로 보였음
    static func idle(t: Float) -> Pose {
        var p = Pose()
        let br = sin(t * 1.5)                                                   // 숨 (4초쯤)
        let w = sin(t * 0.7) + 0.35 * sin(t * 1.9 + 0.5)                        // 무게 옮김 (9초쯤 + 잔떨림)
        let fid = BK.bump(t.truncatingRemainder(dividingBy: 13), 4, 4.6, 5.4, 6)   // 13초마다 한쪽 발을 살짝 들어 고쳐 딛음
        let look = BK.bump(t.truncatingRemainder(dividingBy: 17), 8, 9, 11.5, 12.5)   // 17초마다 한쪽을 돌아봄
        p.sway = SIMD2<Float>(0.018 * w, 0.004 * br)
        p.pelvisRoll = 0.04 * w
        p.pelvisYaw = 0.06 * sin(t * 0.41)
        p.leg[0] = SIMD3<Float>(0.02 + 0.12 * fid, 0.0, 0.04 + 0.12 * max(0, -w) + 0.35 * fid)
        p.leg[1] = SIMD3<Float>(0.02, 0.0, 0.04 + 0.12 * max(0, w))
        p.lift = -0.004 - 0.007 * abs(w) + 0.004 * br
        p.side = -0.06 * w + 0.03 * sin(t * 0.29)
        p.lean = 0.03 + 0.025 * sin(t * 0.33) + 0.012 * br
        // 팔은 편하게 펴서 늘어뜨림 (굽힘은 아주 조금 흔들릴 만큼만 — 서 있는데 팔꿈치를 굽히고 있으면 어색함)
        p.arm[0] = SIMD3<Float>(0.07 * sin(t * 0.8 + 1), 0.03 + 0.03 * sin(t * 0.55), 0.03 + 0.04 * (0.5 + 0.5 * sin(t * 0.7)))
        p.arm[1] = SIMD3<Float>(0.07 * sin(t * 0.8 + 2.4), 0.03 + 0.03 * sin(t * 0.55 + 1), 0.03 + 0.04 * (0.5 + 0.5 * sin(t * 0.7 + 1)))
        p.headYaw = 0.3 * sin(t * 0.27) + 0.12 * sin(t * 0.71 + 1) + 0.5 * look * (sin(t * 0.05) > 0 ? 1 : -1)
        p.headPitch = 0.06 * sin(t * 0.37) - 0.01 * br
        p.headRoll = 0.12 * sin(t * 0.23)
        return p
    }

    /// 앉기: seat 엉덩이 마디 높이(바닥에서), foot 발 놓는 앞 거리 (키 1 기준). 손은 무릎에
    static func sit(seat: Float, foot: Float, t: Float) -> Pose {
        var p = Pose()
        p.lift = seat - BlankyMesh.hipY
        // 의자·통나무처럼 앉는 면이 있으면: 허벅지는 앉는 면 위에 눕히고(엉덩이에서 앞 모서리까지 면 위), 모서리 너머에서 무릎을 굽혀
        // 정강이를 늘어뜨림. 낮은 자리면 발이 바닥에 닿게 무릎을 들어 올림. 예전엔 발 자리만 맞춰 다리를 비스듬히 뻗어,
        // 높은 자리에서 허벅지가 가구 속으로 파묻혔음. 바닥에 앉을 때(seat 0.15 밑)만 발 자리로 풂
        var (a, b) = legIK(h: seat, z: foot)
        if seat > 0.15 {
            let L1 = BlankyMesh.thigh, L2 = BlankyMesh.shin + 0.02
            let up = asin(min(1, max(0, (L2 - seat) / L1)))            // 무릎을 드는 만큼 (발이 바닥에 닿게)
            a = .pi / 2 + up
            b = a - (seat > L2 ? 0.12 : 0)                               // 정강이: 바닥에 닿으면 곧게 아래로, 떠 있으면 살짝 앞으로
        }
        p.leg[0] = SIMD3<Float>(a, 0.07, b)
        p.leg[1] = SIMD3<Float>(a + 0.03 * sin(t * 0.2), 0.07, b)
        p.lean = 0.1 + 0.03 * sin(t * 0.23)
        p.side = 0.04 * sin(t * 0.17)
        setArm(&p, 0, armKnee)
        setArm(&p, 1, armKnee)
        p.headYaw = 0.3 * sin(t * 0.11)
        p.headPitch = 0.04 * sin(t * 0.15)
        p.headRoll = 0.12 * sin(t * 0.13)
        return p
    }
}

// MARK: - 바깥 (하늘 세계)
/// 세계 하나에 2~3명. 만들 때 바로 제자리에 두고(기준서 5-0), 움직임은 그 세계가 지금 방·대표 방일 때만(RoomWorld.tick)
@MainActor
final class BlankyCrowd {
    let root = Entity()
    struct Env {
        let place: String
        let center: SIMD3<Float>
        let ground: Float                                       // 땅 높이 (y)
        let look: LookMode
        let tint: SIMD3<Float>
        let time: String
        let ring: (Float, Float) -> SIMD3<Float>                // 무리 둘레 사각 띠 위 자리 (둘레 0~1, 벽에서 d m) — 땅 높이
        let free: (SIMD3<Float>, Float) -> Bool                 // 어느 방에서든 r m 넘게 밖 + 나무·바위·텐트·집·물길을 피함
        let freeWet: (SIMD3<Float>, Float) -> Bool              // 물길은 괜찮음 (냇물 걷기)
        var fire: SIMD3<Float>? = nil
        var river: [SIMD3<Float>] = []
        var doors: [(door: SIMD3<Float>, out: SIMD3<Float>)] = []           // 시골 집 문 (문간 바닥, 바깥쪽)
        var street: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []       // 카페 맞은편 보도 (시작, 끝, 가게 쪽)
        var beachR: Float = 0
        var stars = false                                       // 숲 별자리가 보이는 하늘
        var roof: Float = 0                                     // 도시 옥상 반지름
    }
    private enum Kind { case wander(ClosedRange<Float>), beach, river, visitor, fire, gaze, smoker, street(Int) }
    private final class Agent {
        let fig: BlankyFigure
        let kind: Kind
        var pos: SIMD3<Float>
        var yaw: Float
        var path: [SIMD3<Float>] = []
        var speed: Float
        var wait: Float
        var phase: Float = 0
        var t: Float
        var blend: Float = 0                // 0 섬 → 1 걸음
        var hidden = false
        var face: Float? = nil              // 멈춰서 바라볼 쪽
        var house = 0
        var dir: Float = 1
        var seat: Float = 0, foot: Float = 0
        var lookDown = false
        var blockT: Float = 0              // 다른 블랭키씨에 막혀 기다린 시간
        var avoid: SIMD3<Float>?           // 막았던 블랭키씨 자리 (다음 길은 그 반대쪽으로)
        init(_ f: BlankyFigure, _ k: Kind, at p: SIMD3<Float>, yaw y: Float, speed s: Float, t t0: Float, wait w: Float) {
            fig = f; kind = k; pos = p; yaw = y; speed = s; t = t0; wait = w
        }
    }
    private var agents: [Agent] = []
    /// 보이는 블랭키씨 자리 (갈매기가 가까이 오면 날아오르게)
    var walkers: [SIMD3<Float>] { agents.filter { !$0.hidden }.map { $0.pos } }
    private var plumes: [SmokePlume] = []
    private let env: Env
    private var g: SeededRNG
    private let margin: Float = 1.5

    init(_ env: Env, seed: UInt64) {
        self.env = env
        g = SeededRNG(seed: seed)
        switch env.place {
        case "camp":
            addFireSitter()
            addWanderers(2, 3...13)
        case "forest":
            // 별자리가 보이는 하늘(밤·새벽·해질녘, 맑음·흐림·바람)이면 한 명은 앉아서 별자리를 봄, 아니면 모두 숲을 거닒
            if env.stars { addGazer() }
            addWanderers(env.stars ? 2 : 3, 4...14)
        case "valley":
            addWader()
            addWanderers(agents.isEmpty ? 2 : 1, 4...16)
        case "sea":
            addBeach(3)
        case "village":
            addVisitor()
            addWanderers(2, 6...24)
        case "city":
            addSmoker()
        case "cafe":
            addStreet(2)
        case "home":
            addWanderers(2, 2.5...9)
        default:
            break
        }
    }

    // MARK: 만들기
    private func figure(at p: SIMD3<Float>) -> BlankyFigure? {
        let h = Float.random(in: 1.62...1.86, using: &g)
        let pen = Ink.width(at: simd_distance(p, env.center))
        let n = BK.orbCount(&g)
        return BlankyFigure(height: h, look: env.look, tint: env.tint, orbs: n, seed: g.next(), pen: pen, order: 6)
    }
    @discardableResult
    private func add(_ k: Kind, at p: SIMD3<Float>, yaw: Float, speed: Float) -> Agent? {
        guard let f = figure(at: p) else { return nil }
        let a = Agent(f, k, at: p, yaw: yaw, speed: speed, t: Float.random(in: 0...50, using: &g), wait: Float.random(in: 1...6, using: &g))
        f.root.position = p
        f.root.orientation = BK.ry(yaw)
        f.apply(BlankyFigure.idle(t: a.t))
        root.addChild(f.root)
        agents.append(a)
        return a
    }
    private func spot(_ d: ClosedRange<Float>, r: Float) -> SIMD3<Float>? {
        for _ in 0..<20 {
            let p = env.ring(Float.random(in: 0...1, using: &g), Float.random(in: d, using: &g))
            if env.free(p, r) { return p }
        }
        return nil
    }
    private func yawTo(_ v: SIMD3<Float>) -> Float { atan2(v.x, v.z) }

    private func addWanderers(_ n: Int, _ d: ClosedRange<Float>) {
        for _ in 0..<n {
            guard let p = spot(d, r: margin) else { continue }
            add(.wander(d), at: p, yaw: Float.random(in: -Float.pi...Float.pi, using: &g), speed: Float.random(in: 0.34...0.48, using: &g))
        }
    }

    /// 캠핑장: 모닥불 둘레 아무 쪽 통나무에 앉아 불을 향해 손을 쬠 (불 너머·옆·등진 쪽 — 탐험마다 다름)
    private func addFireSitter() {
        guard let f = env.fire else { return }
        let d0 = SIMD3<Float>(1, 0, 0)
        var angs = (0..<12).map { Float($0) / 12 * 2 * .pi + Float.random(in: -0.2...0.2, using: &g) }
        angs.shuffle(using: &g)
        for a in angs {
            let d = BK.ry(a).act(d0)
            let p = SIMD3<Float>(f.x, env.ground, f.z) + d * 1.05
            guard env.free(p, 1.0) else { continue }
            guard let ag = add(.fire, at: p, yaw: yawTo(-d), speed: 0) else { return }
            // 둥근 통나무(아래 log: 축 높이 0.14m, 가운데 반지름 0.14m, 축이 엉덩이보다 불 반대쪽으로 4cm) 엉덩이 밑 윗면 = 0.14 + √(0.14²−0.04²) ≈ 0.274m.
            // 0.5.85 까지는 윗면을 0.29m 로 잡고 엉덩이를 거기서 0.045(키 1 기준, 0.5.63 의자 값 — 의자에서 떠서 0.5.64~67 에 sitOn 으로 바꿈)만큼 더 올려
            // 키 1.7m 면 엉덩이 아래 끝이 통나무에서 약 7cm 떠 있었음 → 의자와 같은 sitOn + 허벅지 눌러 펴기(seatY)
            let top: Float = 0.14 + (0.14 * 0.14 - 0.04 * 0.04).squareRoot()
            ag.seat = top / ag.fig.H + BlankyMesh.sitOn
            ag.foot = 0.4 / ag.fig.H
            // 앉은 통나무 (불과 나란히 가로로)
            let side = SIMD3<Float>(-d.z, 0, d.x)
            var log = Geo()
            log.trunk(from: p - side * 0.6 + SIMD3<Float>(0, 0.14, 0) + d * 0.04, to: p + side * 0.6 + SIMD3<Float>(0, 0.14, 0) + d * 0.04,
                      r0: 0.15, r1: 0.13, sides: 10, segs: 1)
            let mat: RealityKit.Material = env.look == .line ? Ink.paper(1) : Tex.with(env.look) { Tex.unlit("bark", tint: Worlds.safe(env.tint * 0.85, min: 0.25)) }
            if let e = log.entity("blankyLog", mat) {
                Sorting.apply(e, 5)
                root.addChild(e)
                if env.look == .line { Ink.hull(e, width: Ink.width(at: simd_distance(p, env.center))); Sorting.apply(e, 5) }
            }
            ag.fig.apply(firePose(ag))
            return
        }
    }

    /// 숲: 별자리가 보일 때 풀밭에 앉아 몸을 뒤로 젖히고 별자리를 올려다봄
    private func addGazer() {
        guard let p = spot(5...10, r: margin) else { return }
        var to = env.center - p
        to.y = 0
        guard let ag = add(.gaze, at: p, yaw: yawTo(to) + Float.random(in: -0.6...0.6, using: &g), speed: 0) else { return }
        ag.fig.apply(gazePose(ag))
    }

    /// 계곡: 냇물 속을 천천히 거닒 (방에서 4m 넘게 떨어진 물길 토막을 오감)
    private func addWader() {
        let pts = env.river
        guard pts.count > 2 else { return }
        var best: (Int, Int)? = nil
        var i = 0
        while i < pts.count {
            guard env.freeWet(pts[i], 4) else { i += 1; continue }
            var j = i
            while j + 1 < pts.count && env.freeWet(pts[j + 1], 4) { j += 1 }
            if j > i, best.map({ j - i > $0.1 - $0.0 }) ?? true { best = (i, j) }
            i = j + 1
        }
        guard best != nil else { return }
        // 물길 토막 중 아무 데나 (폭포 아래만이 아니라 물가 가운데 등) — 3m 넘게 걸을 수 있는 토막 모두에서 고르고 그 안에서 시작점도 고름
        var segs: [(Int, Int)] = []
        var k = 0
        while k < pts.count {
            guard env.freeWet(pts[k], 4) else { k += 1; continue }
            var j = k
            while j + 1 < pts.count && env.freeWet(pts[j + 1], 4) { j += 1 }
            var l: Float = 0
            for q in k..<j { l += simd_distance(pts[q], pts[q + 1]) }
            if l > 3 { segs.append((k, j)) }
            k = j + 1
        }
        guard let pick = segs.randomElement(using: &g) else { return }
        var i0 = pick.0
        let i1 = pick.1
        var tail: Float = 0
        for q in i0..<i1 { tail += simd_distance(pts[q], pts[q + 1]) }
        // 시작점: 남은 길이가 3m 넘게 남는 데까지 아무 데서나
        var starts: [Int] = []
        var rem = tail
        for q in i0..<i1 { if rem > 3.2 { starts.append(q) }; rem -= simd_distance(pts[q], pts[q + 1]) }
        if let st = starts.randomElement(using: &g) { i0 = st }
        // 10m 남짓 토막만
        var len: Float = 0
        var e = i0
        while e < i1 && len < 11 { len += simd_distance(pts[e], pts[e + 1]); e += 1 }
        guard len > 3 else { return }
        let seg = pts[i0...e].map { SIMD3<Float>($0.x, env.ground - 0.17, $0.z) }
        guard let first = seg.first, let ag = add(.river, at: first, yaw: yawTo(seg[1] - seg[0]), speed: 0.3) else { return }
        riverSeg = seg
        ag.path = Array(seg.dropFirst())
        ag.wait = 0
    }

    /// 바다: 모래사장 물가를 따라 거닒 (가끔 멈춰 바다를 봄)
    private func addBeach(_ n: Int) {
        let r = env.beachR
        guard r > 1 else { return }
        for _ in 0..<n {
            for _ in 0..<12 {
                let a = Float.random(in: -Float.pi...Float.pi, using: &g)
                let p = SIMD3<Float>(env.center.x + cos(a) * r, env.ground, env.center.z + sin(a) * r)
                guard env.free(p, margin) else { continue }
                guard !agents.contains(where: { simd_distance($0.pos, p) < 3 }) else { continue }      // 서로 3m 넘게 떨어져 시작
                if let ag = add(.beach, at: p, yaw: 0, speed: Float.random(in: 0.3...0.42, using: &g)) {
                    ag.dir = Bool.random(using: &g) ? 1 : -1
                    ag.yaw = yawTo(SIMD3<Float>(-sin(a), 0, cos(a)) * ag.dir)
                    ag.fig.root.orientation = BK.ry(ag.yaw)
                }
                break
            }
        }
    }

    /// 시골: 집 문으로 들어갔다(안 보임) 한참 뒤 나와서 다른 집으로
    private func addVisitor() {
        let ds = env.doors
        guard ds.count >= 2 else { return }
        let i = Int(g.next() % UInt64(ds.count))
        let p = ds[i].door + ds[i].out * 1.5
        guard let ag = add(.visitor, at: SIMD3<Float>(p.x, env.ground, p.z), yaw: yawTo(-ds[i].out), speed: 0.4) else { return }
        ag.house = i
        ag.path = [ds[i].door + ds[i].out * 0.75 + SIMD3<Float>(0, 0.15, 0), ds[i].door + ds[i].out * 0.35 + SIMD3<Float>(0, 0.3, 0), ds[i].door + SIMD3<Float>(0, 0.45, 0)]
    }

    /// 도시: 옥상 끝에 서서 밖(도시)을 내다봄 (0.5.63 까지는 담배를 피웠음 — 사용자 요청으로 뺌)
    private func addSmoker() {
        for _ in 0..<24 {
            let p = env.ring(Float.random(in: 0...1, using: &g), Float.random(in: 1.4...2.4, using: &g))
            guard simd_distance(SIMD2<Float>(p.x, p.z), SIMD2<Float>(env.center.x, env.center.z)) < env.roof - 0.8, env.free(p, 1.2) else { continue }
            var out = p - env.center
            out.y = 0
            guard let ag = add(.smoker, at: p, yaw: yawTo(out) + Float.random(in: -0.5...0.5, using: &g), speed: 0) else { return }
            ag.fig.apply(lookoutPose(ag))
            return
        }
    }

    /// 카페: 창밖 길 건너편 보도를 오가며 가끔 가게 창을 들여다봄
    private func addStreet(_ n: Int) {
        var lines = Array(env.street.indices)
        lines.shuffle(using: &g)
        var made = 0
        for k in lines where made < n {
            let (a, b, _) = env.street[k]
            guard segFree(a, b, r: 1.0) else { continue }
            let s = Float.random(in: 0.1...0.9, using: &g)
            let p = a + (b - a) * s
            if let ag = add(.street(k), at: p, yaw: 0, speed: Float.random(in: 0.36...0.5, using: &g)) {
                ag.dir = Bool.random(using: &g) ? 1 : -1
                ag.path = [ag.dir > 0 ? b : a]
                ag.yaw = yawTo((ag.dir > 0 ? b : a) - p)
                ag.fig.root.orientation = BK.ry(ag.yaw)
                ag.wait = 0
                made += 1
            }
        }
    }

    // MARK: 길
    private func segFree(_ a: SIMD3<Float>, _ b: SIMD3<Float>, r: Float? = nil, wet: Bool = false) -> Bool {
        let n = max(1, Int(simd_distance(a, b) / 0.5))
        for i in 0...n {
            let q = a + (b - a) * (Float(i) / Float(n))
            if !(wet ? env.freeWet(q, r ?? margin) : env.free(q, r ?? margin)) { return false }
        }
        return true
    }

    /// a → b: 곧게 갈 수 없으면 무리 가운데를 둘레로 돌아가는 길 (집 안·옆방 자리를 지나지 않게)
    private func route(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> [SIMD3<Float>]? {
        if segFree(a, b) { return [b] }
        let c = env.center
        let va = a - c, vb = b - c
        let aa = atan2(va.z, va.x), ab = atan2(vb.z, vb.x)
        let da = BK.adiff(ab, aa)
        let r0 = max(simd_length(SIMD2<Float>(va.x, va.z)), simd_length(SIMD2<Float>(vb.x, vb.z)))
        for extra: Float in [0, 3, 8, 16] {
            for sgn: Float in [1, -1] {
                let span = sgn > 0 ? da : (da > 0 ? da - 2 * .pi : da + 2 * .pi)
                let rr = r0 + extra
                let n = max(2, Int(abs(span) * rr / 3))
                var pts: [SIMD3<Float>] = []
                for i in 1..<n {
                    let a1 = aa + span * Float(i) / Float(n)
                    pts.append(SIMD3<Float>(c.x + cos(a1) * rr, a.y, c.z + sin(a1) * rr))
                }
                pts.append(b)
                var prev = a, ok = true
                for q in pts {
                    if !segFree(prev, q) { ok = false; break }
                    prev = q
                }
                if ok { return pts }
            }
        }
        return nil
    }

    // MARK: 매 프레임
    func tick(_ dt: Float) {
        for p in plumes { p.tick(dt) }
        for a in agents { step(a, dt) }
    }

    private func step(_ a: Agent, _ dt: Float) {
        a.t += dt
        a.fig.tick()
        switch a.kind {
        case .fire: a.fig.apply(firePose(a)); return
        case .gaze: a.fig.apply(gazePose(a)); return
        case .smoker: a.fig.apply(lookoutPose(a)); return
        default: break
        }
        if a.hidden {
            a.wait -= dt
            if a.wait <= 0 { leaveHouse(a) }
            return
        }
        var walking = false
        if let w = a.path.first {
            var v = w - a.pos
            v.y = 0
            let d = simd_length(v)
            if d < 0.04 {
                a.pos = w
                a.path.removeFirst()
                if a.path.isEmpty { arrived(a) }
            } else {
                let want = atan2(v.x, v.z)
                turn(a, want, dt)
                if abs(BK.adiff(want, a.yaw)) < 0.7 {
                    let stepLen = min(d, a.speed * dt)
                    let np = a.pos + (w - a.pos) * (stepLen / d)
                    // 다른 블랭키씨와 서로 통과하지 않게: 다음 걸음이 누군가의 70cm 안으로 더 다가가면 서서 기다림(상대가 지나가면 감).
                    // 상대가 앉아 있거나 서 있어 1.5초 넘게 막히면 다른 곳으로 (0.5.52까지 서로 몸을 뚫고 지나감)
                    // 앞(가는 쪽 ±70°)에 있는 블랭키씨만 막는 것으로 침 — 옆·뒤에 있는 이까지 치면 나란히 선 셋이 서로를 기다리며
                    // 몇 분이고 못 움직였음(0.5.54). 막히면 1.2초 기다렸다가, 물가 거닐기는 돌아서 반대쪽으로, 그 밖은 막은 이의 반대쪽으로 새 길
                    let mv = SIMD2<Float>(np.x - a.pos.x, np.z - a.pos.z)
                    let blocker = agents.first { b in
                        guard b !== a, !b.hidden else { return false }
                        let ab = SIMD2<Float>(b.pos.x - a.pos.x, b.pos.z - a.pos.z)
                        let d0 = simd_length(ab)
                        guard d0 < 0.9, d0 > 1e-3, simd_length(mv) > 1e-5 else { return false }
                        return simd_dot(simd_normalize(mv), ab / d0) > 0.34
                    }
                    let near = blocker != nil
                    if let bk = blocker {
                        a.blockT += dt
                        if a.blockT > 1.2 {
                            a.blockT = 0
                            if let det = detour(a, around: bk) {
                                // 막은 이를 오른쪽으로 비켜 돌아 지나감 (둘이 마주 오면 서로 오른쪽으로 비켜 엇갈림).
                                // 0.5.63 까지는 돌아서기만 해서, 돌아선 쪽이 바위·텐트로 막혔으면 다시 마주 보고 돌아서기를 되풀이하며 한참 서 있었음
                                a.path = det
                            } else {
                                a.path = []
                                a.avoid = bk.pos
                                if case .beach = a.kind { a.dir = -a.dir }
                                a.wait = Float.random(in: 0.2...1.6, using: &g)      // 서로 같은 때 다시 떠나 또 마주치지 않게 조금씩 다르게
                            }
                        }
                    } else {
                        a.blockT = 0
                        a.pos = np
                        a.phase += 2 * .pi * stepLen / (0.62 * a.fig.H)
                    }
                    walking = !near                         // 기다리는 동안은 서 있는 자세
                } else {
                    a.phase += dt * 2.2                     // 돌아서는 동안 제자리 걸음
                    walking = true
                }
            }
        } else {
            if let f = a.face { turn(a, f, dt) }
            a.wait -= dt
            if a.wait <= 0 { plan(a) }
        }
        a.blend = min(1, max(0, a.blend + (walking ? dt : -dt) * 2.5))
        var p = BlankyFigure.Pose.mix(BlankyFigure.idle(t: a.t), BlankyFigure.walk(a.phase, t: a.t), a.blend)
        if a.lookDown && !walking { p.headPitch += 0.3; p.lean += 0.1 }
        a.fig.apply(p)
        a.fig.root.position = a.pos
        a.fig.root.orientation = BK.ry(a.yaw)
    }

    /// 앞을 막은 이 b 를 옆으로 비켜 지나가는 길: 오른쪽(안 되면 왼쪽)으로 1~1.4m 비켜 b 너머까지, 그다음 원래 길 중 b 너머 점들로 이어감
    private func detour(_ a: Agent, around b: Agent) -> [SIMD3<Float>]? {
        var ab = b.pos - a.pos; ab.y = 0
        guard simd_length(ab) > 1e-3 else { return nil }
        let f = simd_normalize(ab)
        let right = SIMD3<Float>(-f.z, 0, f.x)
        var wet = false
        if case .river = a.kind { wet = true }
        for side: Float in [1, -1] {
            for off: Float in [1.0, 1.4] {
                var s1 = a.pos + right * side * off + f * 0.3
                var s2 = b.pos + right * side * off + f * 1.0
                s1.y = a.pos.y; s2.y = a.pos.y
                guard segFree(a.pos, s1, wet: wet), segFree(s1, s2, wet: wet) else { continue }
                if agents.contains(where: { o in o !== a && !o.hidden && (simd_distance(o.pos, s1) < 0.9 || simd_distance(o.pos, s2) < 0.9) }) { continue }
                let past = simd_dot(s2 - a.pos, f)
                let rest = a.path.filter { simd_dot($0 - a.pos, f) > past + 0.3 }
                if let n = rest.first, !segFree(s2, n, wet: wet) { continue }
                return [s1, s2] + rest
            }
        }
        return nil
    }

    private func turn(_ a: Agent, _ want: Float, _ dt: Float) {
        let d = BK.adiff(want, a.yaw)
        a.yaw += max(-1.3 * dt, min(1.3 * dt, d))
    }

    private func arrived(_ a: Agent) {
        a.face = nil
        a.lookDown = false
        switch a.kind {
        case .wander:
            a.wait = Float.random(in: 3...11, using: &g)
            if Float.random(in: 0...1, using: &g) < 0.35 { a.face = yawTo(env.center - a.pos) }      // 가끔 이쪽(방)을 봄
        case .beach:
            a.wait = Float.random(in: 0...1, using: &g) < 0.4 ? Float.random(in: 4...10, using: &g) : 0.2
            if a.wait > 1 { var o = a.pos - env.center; o.y = 0; a.face = yawTo(o) }                     // 멈춰 바다를 봄
        case .river:
            a.wait = Float.random(in: 3...8, using: &g)
            a.lookDown = true                                                                          // 물속을 들여다봄
        case .visitor:
            if a.pos.y > env.ground + 0.3 {                                                            // 문간에 닿음 → 들어감
                a.hidden = true
                a.fig.root.isEnabled = false
                a.wait = Float.random(in: 15...45, using: &g)
            } else {
                a.wait = 0.5
            }
        case .street(let k):
            a.wait = Float.random(in: 2...6, using: &g)
            a.face = yawTo(env.street[k].2)                                                            // 가게 창을 들여다봄
        default:
            a.wait = 2
        }
    }

    private func plan(_ a: Agent) {
        switch a.kind {
        case .wander(let d):
            for _ in 0..<8 {
                guard let q = spot(d, r: margin), simd_distance(q, a.pos) > 2.5, simd_distance(q, a.pos) < 16 else { continue }
                if let av = a.avoid, simd_dot(q - a.pos, av - a.pos) > 0 { continue }       // 막았던 이 쪽으로는 가지 않음
                if let r = route(a.pos, q) { a.path = r; a.avoid = nil; return }
            }
            a.wait = 4
        case .beach:
            let r = env.beachR
            let c = env.center
            let a0 = atan2(a.pos.z - c.z, a.pos.x - c.x)
            for _ in 0..<2 {
                let span = a.dir * Float.random(in: 0.25...0.6, using: &g)
                let n = max(2, Int(abs(span) * r / 2))
                var pts: [SIMD3<Float>] = []
                var prev = a.pos, ok = true
                for i in 1...n {
                    let an = a0 + span * Float(i) / Float(n)
                    let q = SIMD3<Float>(c.x + cos(an) * r, env.ground, c.z + sin(an) * r)
                    if !segFree(prev, q) { ok = false; break }
                    pts.append(q)
                    prev = q
                }
                if ok { a.path = pts; return }
                a.dir = -a.dir                                                                         // 막히면 돌아섬
            }
            a.wait = 3
        case .river:
            a.path = riverLeg(a)                                    // 지금 끝에서 반대 끝으로 (처음 고른 토막을 되짚음)
            if a.path.isEmpty { a.wait = 5 }
        case .visitor:
            break
        case .street(let k):
            let (s, e, _) = env.street[k]
            a.dir = -a.dir
            a.path = [a.dir > 0 ? e : s]
        default:
            break
        }
    }

    private var riverSeg: [SIMD3<Float>] = []                   // 냇물 걷는 토막 (addWader)
    /// 냇물 걷는 토막을 지금 있는 끝에서 반대 끝으로
    private func riverLeg(_ a: Agent) -> [SIMD3<Float>] {
        guard riverSeg.count > 1 else { return [] }
        let dFirst = simd_distance(a.pos, riverSeg[0]), dLast = simd_distance(a.pos, riverSeg[riverSeg.count - 1])
        return dFirst < dLast ? Array(riverSeg.dropFirst()) : Array(riverSeg.reversed().dropFirst())
    }

    private func leaveHouse(_ a: Agent) {
        let ds = env.doors
        guard ds.count >= 2 else { a.wait = 30; return }
        let from = ds[a.house]
        var next = Int(g.next() % UInt64(ds.count))
        if next == a.house { next = (next + 1) % ds.count }
        let front0 = from.door + from.out * 1.5, front1 = ds[next].door + ds[next].out * 1.5
        let f0 = SIMD3<Float>(front0.x, env.ground, front0.z), f1 = SIMD3<Float>(front1.x, env.ground, front1.z)
        guard let mid = route(f0, f1) else { a.wait = 20; return }
        a.hidden = false
        a.fig.root.isEnabled = true
        a.pos = from.door + SIMD3<Float>(0, 0.45, 0)
        a.yaw = yawTo(from.out)
        a.house = next
        let to = ds[next]
        a.path = [from.door + from.out * 0.35 + SIMD3<Float>(0, 0.3, 0), from.door + from.out * 0.75 + SIMD3<Float>(0, 0.15, 0), f0]
            + mid
            + [to.door + to.out * 0.75 + SIMD3<Float>(0, 0.15, 0), to.door + to.out * 0.35 + SIMD3<Float>(0, 0.3, 0), to.door + SIMD3<Float>(0, 0.45, 0)]
        a.fig.root.position = a.pos
        a.fig.root.orientation = BK.ry(a.yaw)
    }

    // MARK: 머무는 자세
    private func firePose(_ a: Agent) -> BlankyFigure.Pose {
        var p = BlankyFigure.sit(seat: a.seat, foot: a.foot, t: a.t)
        p.seatY = a.seat - BlankyMesh.sitOn                 // 통나무 윗면: 그보다 내려가는 엉덩이·허벅지 살은 면 위로 폄
        p.seatEdge = 0.06 / a.fig.H                         // 둥근 통나무라 엉덩이 앞 6cm 까지만 면이 높음 (그 앞은 둥글게 내려감)
        let rub = BK.bump(a.t.truncatingRemainder(dividingBy: 14), 2, 3, 6, 7)                       // 가끔 손을 비빔
        let w = 0.04 * sin(a.t * 0.7)
        p.lean = 0.25 + 0.04 * sin(a.t * 0.21)
        BlankyFigure.setArm(&p, 0, BlankyFigure.armWarm + SIMD4<Float>(w, 0.05 * rub * (0.5 + 0.5 * sin(a.t * 7)), 0.12 * rub, 0))
        BlankyFigure.setArm(&p, 1, BlankyFigure.armWarm + SIMD4<Float>(-w, 0.05 * rub * (0.5 - 0.5 * sin(a.t * 7)), 0.12 * rub, 0))
        p.headPitch = 0.16 + 0.05 * sin(a.t * 0.17)
        p.headYaw = 0.2 * sin(a.t * 0.09)
        return p
    }

    private func gazePose(_ a: Agent) -> BlankyFigure.Pose {
        var p = BlankyFigure.sit(seat: BlankyMesh.sitOn + 0.01, foot: 0.3, t: a.t)
        p.seatY = 0
        p.lean = -0.45 + 0.03 * sin(a.t * 0.2)
        BlankyFigure.setArm(&p, 0, BlankyFigure.armGround)                                           // 뒤로 짚은 두 손
        BlankyFigure.setArm(&p, 1, BlankyFigure.armGround)
        p.headPitch = -0.2 + 0.08 * sin(a.t * 0.07)
        p.headYaw = 0.55 * sin(a.t * 0.05)
        p.headRoll = 0.15 * sin(a.t * 0.09)
        p.leg[1] = SIMD3<Float>(p.leg[1].x - 0.25, 0.15, p.leg[1].z - 0.3)                               // 한쪽 다리는 조금 뻗음
        return p
    }

    /// 옥상 끝에서 도시를 내다봄: 두 손을 허리 앞에 모으고, 천천히 고개를 돌려 둘러보다가 가끔(23초마다) 몸을 숙여 아래 거리를 내려다봄
    private func lookoutPose(_ a: Agent) -> BlankyFigure.Pose {
        var p = BlankyFigure.idle(t: a.t)
        let peer = BK.bump(a.t.truncatingRemainder(dividingBy: 23), 9, 11, 15, 17)
        BlankyFigure.setArm(&p, 0, BlankyFigure.armWaist)
        BlankyFigure.setArm(&p, 1, BlankyFigure.armWaist)
        p.lean = 0.03 + 0.22 * peer + 0.02 * sin(a.t * 0.2)
        p.headYaw = 0.45 * sin(a.t * 0.06) * (1 - 0.6 * peer)
        p.headPitch = 0.05 * sin(a.t * 0.13) + 0.3 * peer
        return p
    }
}

// MARK: - 실내 (방 안)
/// 지금 방 하나에 1명 (ExploreSession 이 지금 방이 카페·도시·전시관일 때 만듦). 키는 방 크기·천장에 맞춤.
/// - 카페: 앉을 만한 가구(윗면 35~62cm, 앞이 바닥)에 앉아 커피를 마시거나 책을 읽음. 앉을 데가 없으면 커피를 들고 서성임
/// - 도시: 방 안을 서성임 / 전시관: 그림 앞에 서서 감상하고 다른 그림으로
/// - 음악감상실: 음악이 없으면 전시관처럼 천천히 거닒. 재생이 시작되면(1.5초 이어짐) 앉을 자리(카페와 같은 기준, 턴테이블 쪽을 보는 자리 먼저)로
///   천천히 걸어가 돌아서서 앉아 감상, 음악이 멎으면(4초 — 곡 넘김에 들썩이지 않게) 일어나 다시 거닒. 앉을 데가 없으면 턴테이블 쪽을 보고 선 채 감상
/// 처음 나타나는 자리는 내 시야 밖. 걷는 길은 동물과 같은 길찾기(PetNav — 가구·벽을 돌아서), 내 곁 70cm 안이면 멈춰서 나를 봄
@MainActor
final class BlankyIndoor {
    let root = Entity()
    let roomId: Int
    let place: String
    let look: LookMode
    private var fig: BlankyFigure?
    private let H: Float
    private let floorY: Float
    private let tint: SIMD3<Float>
    private var g: SeededRNG
    private var pos = SIMD2<Float>(0, 0)
    private var yaw: Float = 0
    private var target: SIMD2<Float>?
    private var path: [SIMD2<Float>] = []         // 찾아 둔 길 (경유점 — 곧장 가도 막히지 않는 데까지 건너뛴 점들)
    private var startTurn = false                 // 길을 떠나기 전 그 자리에서 먼저 돌아섬 (가는 중엔 멈추지 않고 돌면서 감)
    private var replans = 0
    private var face: Float?
    private var wait: Float = 0
    private var t: Float = 0
    private var phase: Float = 0
    private var blend: Float = 0
    private var seat: (p: SIMD2<Float>, dir: SIMD2<Float>, h: Float)?
    private var nearOK = false                                           // 지금 길은 내 곁을 살짝 비켜 지나가도 되는 길 (go near)
    var seatSpot: SIMD2<Float>? { seat?.p }
    private var stuckW: SIMD2<Float>?, stuckBest: Float = 0, stuckT: Float = 0
    private var cup: Entity?
    private var book: Entity?
    private var reading = false
    private var actUntil: Float = 0
    private var art = -1
    private var artLook: Float = 0
    private var headYaw: Float = 0
    private var stopT: Float = 0
    private(set) var placed = false
    private var wantSit: Bool?
    // 음악감상실
    typealias Seat = (p: SIMD2<Float>, dir: SIMD2<Float>, h: Float)
    private var mWant = false, mOnT: Float = 0, mOffT: Float = 0
    private var mGo: Seat?                        // 앉으러 가는 자리
    private var mSeat: Seat?                      // 앉는 중·앉음·일어나는 중인 자리
    private var mAlign = false                    // 자리 앞에 와서 앉을 쪽으로 돌아서는 중
    private var sitK: Float = 0                   // 0 선 채 ↔ 1 앉음
    private var sitV: Float = 0                   // +1 앉는 중, -1 일어나는 중
    private var mStand = false                    // 앉을 데가 없어 선 채 감상
    private var mRetry: Float = 0
    private var mFocus: SIMD2<Float>?

    /// area: 방 넓이(m²), ceil: 천장 높이(m)
    init(roomId: Int, place: String, look: LookMode, tint: SIMD3<Float>, floorY: Float, ceil: Float, area: Float, seed: UInt64) {
        self.roomId = roomId
        self.place = place
        self.look = look
        self.tint = tint
        self.floorY = floorY
        g = SeededRNG(seed: seed)
        H = max(1.3, min(1.74, ceil * 0.67, 1.25 + 0.06 * area))
    }

    func remove() { root.removeFromParent() }

    /// 방 밝기 (음악감상실 조명 — 1 보통)
    func setLight(_ k: Float) { fig?.dim(k) }

    /// 서서 잔을 허리 앞에 든 자세(armWaist)에서 잔 가운데·손 자리 (키 1 기준, 몸 기준: x 왼쪽+, y 바닥에서, z 앞) — 팔 길이 식으로 계산한 값
    /// (scratchpad bk/hand.py: 손 (-0.146, 0.497, 0.206), 잔 가운데 (-0.108, 0.505, 0.21))
    private static let waistCup = SIMD3<Float>(-0.108, 0.505, 0.21), waistHand = SIMD3<Float>(-0.146, 0.497, 0.206)
    /// 서서 든 잔이 자리 p·방향 a 에서 가구·벽에 걸치는지: 잔 둘레(반지름 4cm + 1cm)와 손이 놓일 바닥 자리의 가구 높이가
    /// 잔 밑(가운데 - 5cm) - 2cm 보다 높거나, 벽 6cm 안이면 걸침.
    /// 0.5.81 은 몸 앞 14cm 한 점(지나갈 수 있는 바닥인지)만 봐서 잔(몸 앞 30cm·옆 16cm, 탁자 높이)이 탁자에 묻혀도 몰랐고,
    /// 다가오는 나를 보려고 돌아설 때·길이 막혀 그 자리에 설 때는 아예 보지 않았음
    private func cupHits(_ p: SIMD2<Float>, _ a: Float, _ c: HomeCat.Ctx) -> Bool {
        let cs = cos(a), sn = sin(a)
        func at(_ l: SIMD3<Float>) -> SIMD2<Float> {
            // 몸 기준 (x, z) → 바닥 (BK.ry(a): 앞 z 가 (sin a, cos a))
            p + SIMD2<Float>(l.x * cs + l.z * sn, -l.x * sn + l.z * cs) * H
        }
        let cp = at(Self.waistCup), hp = at(Self.waistHand)
        let bottom = Self.waistCup.y * H - 0.05
        for q in [cp, hp, cp + SIMD2<Float>(0.05, 0), cp - SIMD2<Float>(0.05, 0), cp + SIMD2<Float>(0, 0.05), cp - SIMD2<Float>(0, 0.05)] {
            if !c.room(q) || c.height(q) > bottom - 0.02 { return true }
        }
        return false
    }
    /// 잔을 걸치지 않으려고 가슴 앞으로 들어 올린 정도 (0~1)
    private var cupLift: Float = 0
    private var cupStuck = false

    /// 한 모금 (r 0~1): 잔을 입술 쪽으로 2.5cm(키 1 기준) 당기며 0.55 rad 기울임 — 예전엔 잔이 얼굴 앞 6cm 에 곧게 선 채라 마시는 게 아니라 들고만 있었음
    private func sipCup(_ r: Float) {
        guard let cp = cup, let f = fig else { return }
        cp.position = f.cupBase + SIMD3<Float>(0, 0.008 * r, -0.025 * r)
        cp.orientation = BK.rx(-0.55 * r)
    }

    private func make() -> BlankyFigure? {
        if let f = fig { return f }
        guard let f = BlankyFigure(height: H, look: look, tint: tint, orbs: BK.orbCount(&g), seed: g.next(), pen: Ink.w, order: 26) else { return nil }
        root.addChild(f.root)
        fig = f
        if place == "cafe" {
            cup = f.addCup()
            book = f.addBook(using: &g)
            reading = Bool.random(using: &g)
            cup?.isEnabled = !reading
            book?.isEnabled = reading
            actUntil = Float.random(in: 40...80, using: &g)
        }
        return f
    }

    /// seats: 카페에서 앉을 만한 자리 (저장 좌표 xz, 바라보는 쪽, 앉는 면 높이), sample: 이 방 안 아무 자리, arts: 걸린 그림 (가운데, 앞쪽)
    /// music: 음악감상실에서 판이 돌며 음악이 나오는 중, focus: 턴테이블 자리 (음악감상실)
    func tick(_ dt: Float, _ c: HomeCat.Ctx, seats: [(SIMD2<Float>, SIMD2<Float>, Float)], sample: () -> SIMD2<Float>?,
              arts: [(SIMD3<Float>, SIMD3<Float>)], music: Bool = false, focus: SIMD2<Float>? = nil) {
        t += dt
        let me = SIMD2<Float>(c.head.x, c.head.z)
        lastCtx = c
        mFocus = focus
        if place == "music" {
            if music { mOnT += dt; mOffT = 0 } else { mOffT += dt; mOnT = 0 }
            if mOnT > 1.5 { mWant = true } else if mOffT > 4 { mWant = false }
        }
        if !placed {
            // 내 시야 밖에서 나타남 (눈앞에서 갑자기 생기지 않게)
            // 카페: 셋 중 둘은 빈자리에 앉고, 하나는 커피를 들고 서성임 (늘 같은 모습이 되지 않게)
            if wantSit == nil { wantSit = Int.random(in: 0..<3, using: &g) != 0 }
            if place == "music", music, !seats.isEmpty {
                // 이미 음악이 나오는 중에 들어오면 처음부터 (내 시야 밖) 자리에 앉아 감상 중
                let ok = seats.filter { !HomeCat.inView($0.0, c) && simd_distance($0.0, me) > 1.2 }
                if let s = ok.randomElement(using: &g) {
                    mSeat = (s.0, s.1, s.2)
                    sitK = 1
                    mWant = true
                    mOnT = 2
                    pos = s.0
                    yaw = atan2(s.1.x, s.1.y)
                }
            }
            if mSeat != nil {
            } else if place == "cafe", !seats.isEmpty, wantSit == true {
                let ok = seats.filter { !HomeCat.inView($0.0, c) && simd_distance($0.0, me) > 1.0 }
                guard let s = ok.randomElement(using: &g) else { return }
                seat = (s.0, s.1, s.2)
                pos = s.0
                yaw = atan2(s.1.x, s.1.y)
            } else {
                var found: SIMD2<Float>? = nil
                for _ in 0..<12 {
                    guard let p = sample() else { continue }
                    if c.free(p) && !HomeCat.inView(p, c) && simd_distance(p, me) > 1.5 { found = p; break }
                }
                guard let p = found else { return }
                pos = p
                yaw = Float.random(in: -Float.pi...Float.pi, using: &g)
                wait = Float.random(in: 1...4, using: &g)
            }
            guard make() != nil else { return }
            placed = true
        }
        guard let f = fig else { return }
        f.tick()
        let toMe = me - pos
        let dMe = simd_length(toMe)
        var p: BlankyFigure.Pose
        if let s = seat {
            p = seatedPose(s, dt)
        } else if place == "music", let mp = musicStep(dt, c, me, seats) {
            p = mp
        } else {
            var walking = false
            // 내 곁 1.2m 안으로는 다가오지 않음 (고개를 돌리다 바로 옆에 서 있으면 놀람) → 멈춰서 나를 보고, 다음엔 나와 먼 곳으로
            //   (이미 나에게서 멀어지는 중이면 그대로 감)
            // 다음 길 토막이 지금보다 나에게 더 가까이(10cm 넘게) 오거나 1m 안으로 들어올 때만 멈춤 — 내 곁을 비켜 돌아가는 길까지
            // 멈추게 하면(0.5.63: 다음 점이 내 쪽이기만 하면 멈춤) 내 옆에 선 블랭키씨가 떠나려 할 때마다 서서 다시 찾다 계속 제자리였음
            if dMe < 1.2 && target != nil && !nearOK, let w = path.first, Self.closest(me, pos, w) < min(1.0, dMe) - 0.1 {
                target = nil
                path = []
                stopT = 2
            }
            if stopT > 0 {
                stopT -= dt
                face = atan2(toMe.x, toMe.y)
            }
            // 길 따라 걷기: 길은 떠날 때 한 번 찾고(동물과 같은 길찾기 — 가구·벽·모서리를 돌아 곧장 갈 수 있는 점만 경유),
            // 걷는 동안은 멈추지 않고 몸을 천천히 돌리며 꺾인 곳에서만 느려짐. 예전엔 매 순간 다음 한 걸음을 다시 받아
            // 방향이 크게 바뀔 때마다 서서 돌고 다시 걸어 구석·가구 곁에서 움찔움찔했음
            if let tg = target, let w = path.first {
                let v = w - pos
                let d = simd_length(v)
                // 경유점에 2.5초 넘게 가까워지지 못하면(옆으로 비켜 디디며 맴돎) 막힌 것으로 침
                if w != stuckW { stuckW = w; stuckBest = d; stuckT = 0 }
                if d < stuckBest - 0.02 { stuckBest = d; stuckT = 0 } else { stuckT += dt }
                if d < 0.03 {
                    pos = w
                    path.removeFirst()
                    if path.isEmpty { target = nil; arrivedIn(arts) }
                } else {
                    let dir = v / d
                    let want = atan2(dir.x, dir.y)
                    let diff = BK.adiff(want, yaw)
                    yaw += max(-1.8 * dt, min(1.8 * dt, diff))
                    if startTurn && abs(diff) > 0.35 {
                        phase += dt * 1.6                                   // 떠나기 전 제자리에서 천천히 돌아섬
                    } else {
                        startTurn = false
                        let sp: Float = 0.36 * max(0.35, cos(min(abs(diff), 1.2)))
                        let stepLen = min(d, sp * dt)
                        var np = pos + dir * stepLen
                        // 앉을 자리 앞 마지막 몇 걸음은 가구 곁으로 곧장 (앉는 면 모서리 앞 20cm쯤에 섬 — 지나갈 길 기준으로는 막힌 곳)
                        let lastLeg = mGo != nil && path.count == 1
                        // 길(칸 가운데를 이은 선)이 가구 모서리를 살짝 스치면 그 한 걸음만 막힘 → 서서 길을 다시 찾지 않고
                        // 옆으로 조금(20~60°) 비켜 디딤. 0.5.51까지는 바로 멈추고 다시 찾다 포기해 구석에서 우왕좌왕했음
                        if !lastLeg && !c.pass(np) && c.pass(pos) {
                            for k: Float in [0.35, -0.35, 0.7, -0.7, 1.05, -1.05] {
                                let cs = cos(k), sn = sin(k)
                                let d2 = SIMD2<Float>(dir.x * cs - dir.y * sn, dir.x * sn + dir.y * cs)
                                if c.pass(pos + d2 * stepLen) { np = pos + d2 * stepLen; break }
                            }
                        }
                        // 커피를 든 채 걸으면 잔이 몸 앞 키의 20%(30cm 남짓)에 있음 → 그 앞도 지나갈 수 있어야 (탁자 모서리에 잔이 걸치던 것)
                        // (그리고 잔·손이 실제로 놓일 자리가 가구·벽에 걸치지 않아야 — cupHits)
                        let cupOK = cup == nil || seat != nil || !(cup?.isEnabled ?? false) || (c.pass(np + dir * 0.14) && !cupHits(np, yaw, c))
                        if (lastLeg || (c.pass(np) && cupOK) || !c.pass(pos)) && stuckT < 2.5 {
                            pos = np
                            phase += 2 * .pi * stepLen / (0.62 * H)
                        } else if replans < 2, let pth = HomeCat.plan(from: pos, to: tg, reach: 0.12, c), !pth.isEmpty {
                            replans += 1                                    // 그새 가구가 보여 길이 막힘 → 한 번 다시 찾음
                            path = pth
                            stuckW = nil
                        } else {
                            target = nil
                            path = []
                            wait = 1
                        }
                    }
                    walking = true
                }
            } else {
                // 커피를 들고 선 채: 지금 방향이나 돌아서려는 방향(나를 보려고 등)에서 잔이 가구·벽에 걸치면, 걸치지 않는 방향 중
                // 가장 가까운 쪽으로 돌아섬. 어느 쪽도 안 되면 그 자리를 떠남 (돌아서는 동안은 잔을 가슴 앞으로 들어 올림 — 아래 cupLift)
                if place == "cafe", seat == nil, cup?.isEnabled == true {
                    let wantYaw = face ?? yaw
                    if cupHits(pos, yaw, c) || cupHits(pos, wantYaw, c) {
                        var best: Float? = nil
                        for k in 1..<16 {
                            let a = wantYaw + Float(k % 2 == 1 ? (k + 1) / 2 : -(k / 2)) * (.pi / 8)
                            if !cupHits(pos, a, c) { best = a; break }
                        }
                        if !cupHits(pos, wantYaw, c) { best = wantYaw }
                        if let b = best { face = b; cupStuck = false }
                        else if !cupStuck { cupStuck = true; wait = 0; stopT = 0 }      // 한 번만 떠나 봄 (길이 없으면 잔을 든 채 기다렸다 평소처럼 다시)
                    } else {
                        cupStuck = false
                    }
                }
                if let fc = face { yaw += max(-1.3 * dt, min(1.3 * dt, BK.adiff(fc, yaw))) }
                wait -= dt
                if wait <= 0 && stopT <= 0 { planIn(c, me, sample: sample, arts: arts) }
            }
            blend = min(1, max(0, blend + (walking ? dt : -dt) * 2.5))
            p = BlankyFigure.Pose.mix(BlankyFigure.idle(t: t), BlankyFigure.walk(phase, t: t), blend)
            if place == "music" && mWant { wait = max(wait, 1) }           // 음악이 나오는 동안엔 거닐러 가지 않음 (앉으러 감)
            if place == "gallery" && !walking && art >= 0 {
                // 그림 감상: 팔은 편하게 늘어뜨리고 그림 높이를 봄, 고개(몸)를 천천히 갸웃
                p.headPitch = artLook + 0.03 * sin(t * 0.2)
                p.headRoll = 0.16 * sin(t * 0.13)
                p.headYaw = 0.1 * sin(t * 0.09)
            }
            if place == "cafe", cup != nil {                              // 앉을 데가 없는 카페: 커피를 들고 서성이다 가끔 마심
                // 허리 앞 잔이 가구·벽에 걸치는 자리·방향이면 잔을 가슴 앞(마시는 자리)으로 들어 올린 채 돌아서거나 비켜 감
                let lift: Float = cupHits(pos, yaw, c) ? 1 : 0
                cupLift += (lift - cupLift) * min(1, dt * 5)
                let r = max(BK.bump(t.truncatingRemainder(dividingBy: 12), 2, 3, 4.2, 5.2) * (1 - blend), cupLift)
                BlankyFigure.mixArm(&p, 1, BlankyFigure.armWaist, BlankyFigure.armSip, r)
                p.lean = p.lean * (1 - r) + 0.25 * r
                p.headPitch *= 1 - r
                sipCup(r)
                cup?.isEnabled = true
                book?.isEnabled = false
            }
        }
        // 가까이(2.2m) 앞쪽에 있으면 가끔 고개를 돌려 나를 봄
        let rel = BK.adiff(atan2(toMe.x, toMe.y), yaw)
        let want: Float = (dMe < 2.2 && abs(rel) < 1.6 && sin(t * 0.21) > -0.2) ? max(-1.0, min(1.0, rel)) : 0
        headYaw += (want - headYaw) * min(1, dt * 1.5)
        p.headYaw = p.headYaw * (1 - min(1, abs(headYaw))) + headYaw
        f.apply(p)
        f.root.position = SIMD3<Float>(pos.x, floorY, pos.y)
        f.root.orientation = BK.ry(yaw)
    }

    private func seatedPose(_ s: (p: SIMD2<Float>, dir: SIMD2<Float>, h: Float), _ dt: Float) -> BlankyFigure.Pose {
        if t > actUntil {                                                  // 커피 ↔ 책을 가끔 바꿈
            reading.toggle()
            actUntil = t + Float.random(in: 40...90, using: &g)
            cup?.isEnabled = !reading
            book?.isEnabled = reading
        }
        var p = BlankyFigure.sit(seat: s.h / H + BlankyMesh.sitOn, foot: 0.36 / H, t: t)
        p.seatY = s.h / H
        p.seatEdge = 0.15 / H
        if reading {
            // 두 손으로 책을 가슴 앞에 들고 내려다봄. 가끔 장을 넘김
            let turn = BK.bump(t.truncatingRemainder(dividingBy: 17), 3, 3.6, 4.2, 4.8)
            BlankyFigure.setArm(&p, 0, BlankyFigure.armBook)
            BlankyFigure.setArm(&p, 1, BlankyFigure.armBook + SIMD4<Float>(0.15 * turn, 0.2 * turn, -0.4 * turn, 0))
            p.headPitch = 0.26 + 0.03 * sin(t * 0.3)
            p.headYaw = 0.05 * sin(t * 0.4)
            p.lean = 0.2
        } else {
            // 커피: 잔을 무릎 위에 들고 있다가 가끔 천천히 한 모금
            let r = BK.bump(t.truncatingRemainder(dividingBy: 11), 2, 3.2, 4.4, 5.6)
            BlankyFigure.mixArm(&p, 1, BlankyFigure.armLap, BlankyFigure.armSip, r)
            BlankyFigure.setArm(&p, 0, BlankyFigure.armKnee)
            p.lean = 0.1 + 0.15 * r
            p.headPitch *= 1 - r
            sipCup(r)
        }
        return p
    }

    private func arrivedIn(_ arts: [(SIMD3<Float>, SIMD3<Float>)]) {
        if place == "gallery", art >= 0, art < arts.count {
            let (c, n) = arts[art]
            face = atan2(-n.x, -n.z)
            let eye = floorY + H * 0.88
            let d = max(0.5, simd_distance(SIMD2<Float>(c.x, c.z), pos))
            artLook = -atan2(c.y - eye, d) * 0.9
            wait = Float.random(in: 10...22, using: &g)
        } else if place == "music", let s = mGo {
            face = nil
            mAlign = true                                                  // 자리 앞: 앉을 쪽(자리 등지고)으로 돌아섬
            _ = s
        } else {
            face = nil
            wait = place == "music" ? Float.random(in: 3...8, using: &g) : Float.random(in: 2...6, using: &g)
            // 커피를 들고 서면 잔(몸 앞)이 가구에 걸치지 않게 앞이 트인 쪽으로 돌아섬
            if let c = lastCtx, cup?.isEnabled == true, seat == nil {
                let fw = SIMD2<Float>(sin(yaw), cos(yaw))
                if !c.pass(pos + fw * 0.14) {
                    for k in 1..<8 {
                        let a = yaw + Float(k % 2 == 1 ? (k + 1) / 2 : -(k / 2)) * (.pi / 4)
                        if c.pass(pos + SIMD2<Float>(sin(a), cos(a)) * 0.14) { face = a; break }
                    }
                }
            }
        }
    }
    private var lastCtx: HomeCat.Ctx?

    // MARK: 음악감상실 — 앉으러 가기·앉기·일어나기
    /// 앉은 자세에서 발이 놓이는 앞 거리 (키 1 기준, 엉덩이 마디에서): 앉기 전 이 자리(엉덩이 바로 아래 발)에 서서, 발을 그대로 둔 채 엉덩이를 뒤로·아래로
    private func footSeat(_ s: Seat) -> Float {
        let sp = BlankyFigure.sit(seat: s.h / H + BlankyMesh.sitOn, foot: 0.36 / H, t: 0)
        let a = sp.leg[0].x, b = sp.leg[0].z
        return BlankyMesh.thigh * sin(a) + BlankyMesh.shin * sin(a - b)
    }
    private func standSpot(_ s: Seat) -> SIMD2<Float> { s.p + s.dir * footSeat(s) * H }

    /// 감상하며 앉은 자세: 두 손은 무릎에, 천천히 몸·고개가 음악에 맞춰 흔들림, 가끔 오른손이 무릎을 톡톡
    private func listenPose(_ s: Seat) -> BlankyFigure.Pose {
        var p = BlankyFigure.sit(seat: s.h / H + BlankyMesh.sitOn, foot: 0.36 / H, t: t)
        p.seatY = s.h / H
        p.seatEdge = 0.15 / H
        let tap = BK.bump(t.truncatingRemainder(dividingBy: 23), 6, 7, 13, 14)
        BlankyFigure.setArm(&p, 0, BlankyFigure.armKnee)
        BlankyFigure.setArm(&p, 1, BlankyFigure.armKnee + SIMD4<Float>(0, 0, 0.12 * tap * max(0, sin(t * 4.4)), 0))
        p.lean = 0.04 + 0.03 * sin(t * 0.5)
        p.headPitch = 0.05 + 0.05 * sin(t * 2.3) * (0.4 + 0.6 * tap) + 0.04 * sin(t * 0.13)
        p.headRoll = 0.1 * sin(t * 0.37)
        p.headYaw = 0.12 * sin(t * 0.07)
        return p
    }

    /// 앉기·일어서기 (k: 0 섬 → 1 앉음): 발은 그 자리에 두고, 무릎을 굽히며 엉덩이를 뒤로·아래로(다리 길이로 풂),
    /// 몸은 앞으로 숙여 무게를 싣다가 앉으면서 펴짐. 엉덩이는 내려가기만 해서 앉는 면 위를 지날 땐 늘 면보다 높음(파묻히지 않음).
    /// 끝 15%는 앉은 자세와 섞어 이어 붙임
    private func transPose(_ s: Seat, _ k: Float) -> (BlankyFigure.Pose, SIMD2<Float>) {
        let sitP = listenPose(s)
        let e = k * k * (3 - 2 * k)
        let fz = footSeat(s)
        let hs = BlankyMesh.hipY
        let hSeat = s.h / H + BlankyMesh.sitOn
        let z = fz * e
        let h = hs + (hSeat - hs) * e
        let (a, b) = BlankyFigure.legIK(h: h, z: z)
        var p = BlankyFigure.Pose.mix(BlankyFigure.idle(t: t), sitP, e)
        let bend = sin(.pi * k)
        p.lift = h - BlankyMesh.hipY
        p.leg[0] = SIMD3<Float>(a, 0.07 * e, b)
        p.leg[1] = SIMD3<Float>(a, 0.07 * e, b)
        p.lean += 0.38 * bend
        p.headPitch += 0.1 * bend
        p.arm[0].x += 0.25 * bend
        p.arm[1].x += 0.25 * bend
        p.seatY = s.h / H
        p.seatEdge = 0.15 / H
        if k > 0.85 { p = BlankyFigure.Pose.mix(p, sitP, (k - 0.85) / 0.15) }
        return (p, standSpot(s) - s.dir * z * H)
    }

    /// 음악감상실 한 화면: 앉는 중·앉음·일어나는 중·돌아서는 중·선 채 감상이면 그 자세(돌려줌), 걷거나 거닐 땐 nil (보통 걷기로)
    private func musicStep(_ dt: Float, _ c: HomeCat.Ctx, _ me: SIMD2<Float>, _ seats: [(SIMD2<Float>, SIMD2<Float>, Float)]) -> BlankyFigure.Pose? {
        if let s = mSeat {
            if mWant && sitV < 0 { sitV = 1 }                       // 일어나다 다시 음악 → 다시 앉음
            if !mWant && sitV >= 0 && (sitV > 0 || sitK >= 1) { sitV = -1 }
            if sitV != 0 { sitK += sitV * dt / (sitV > 0 ? 1.7 : 1.4) }
            if sitK >= 1 { sitK = 1; sitV = 0 }
            if sitK <= 0 {                                           // 다 일어섬 → 잠깐 섰다가 거닒
                sitK = 0; sitV = 0
                mSeat = nil
                pos = standSpot(s)
                face = nil
                target = nil; path = []
                wait = Float.random(in: 1.5...3, using: &g)
                return BlankyFigure.idle(t: t)
            }
            yaw = atan2(s.dir.x, s.dir.y)
            let (p, root) = transPose(s, sitK)
            pos = root
            return p
        }
        if mAlign, let s = mGo {
            guard mWant else { mAlign = false; mGo = nil; return nil }
            let want = atan2(s.dir.x, s.dir.y)
            let diff = BK.adiff(want, yaw)
            yaw += max(-1.4 * dt, min(1.4 * dt, diff))
            phase += dt * 1.3                                         // 제자리에서 발을 옮겨 돌아섬
            if abs(diff) < 0.06 {
                mAlign = false
                mGo = nil
                pos = standSpot(s)
                mSeat = s
                sitK = 0
                sitV = 1
            }
            return BlankyFigure.Pose.mix(BlankyFigure.idle(t: t), BlankyFigure.walk(phase, t: t), min(1, abs(diff) * 2) * 0.35)
        }
        guard mWant else {
            mStand = false
            if mGo != nil { mGo = nil; target = nil; path = []; wait = 0.5 }   // 앉으러 가다 음악이 멎음 → 거닐기로
            return nil
        }
        if mGo != nil && target != nil { return nil }                 // 앉으러 걸어가는 중
        mGo = nil
        mRetry -= dt
        if mRetry <= 0 {
            mRetry = mStand ? 6 : 3
            target = nil; path = []
            if pickSeat(c, me, seats) { mStand = false; return nil }
            mStand = true
        }
        guard mStand else { return nil }
        // 선 채 감상: 턴테이블 쪽을 보고 서서 천천히 몸·고개를 흔듦 (팔은 편하게 늘어뜨림)
        if let fo = mFocus {
            let v = fo - pos
            if simd_length(v) > 0.1 { yaw += max(-1.2 * dt, min(1.2 * dt, BK.adiff(atan2(v.x, v.y), yaw))) }
        }
        var p = BlankyFigure.idle(t: t)
        p.headPitch = 0.05 + 0.05 * sin(t * 2.3)
        p.side += 0.03 * sin(t * 1.15)
        return p
    }

    /// 앉을 자리 고르기: 자리 앞(발 둘 곳)과 그 앞 35cm 가 비어 있고 내 곁 1.2m 밖. 턴테이블을 바라보는(1~4m) 자리 먼저. 길이 있으면 떠남
    private func pickSeat(_ c: HomeCat.Ctx, _ me: SIMD2<Float>, _ seats: [(SIMD2<Float>, SIMD2<Float>, Float)]) -> Bool {
        var cands: [(Seat, Float)] = []
        for s0 in seats {
            let s: Seat = (s0.0, s0.1, s0.2)
            let st = standSpot(s)
            guard simd_distance(st, me) > 1.2, simd_distance(s.p, me) > 1.0, c.room(st), c.free(st + s.dir * 0.35) else { continue }
            var sc = simd_distance(st, pos) * 0.3
            if let fo = mFocus {
                let v = fo - s.p
                let d = simd_length(v)
                if d > 0.1 { sc -= simd_dot(s.dir, v / d) * 1.5 }
                if d < 1.0 || d > 4.0 { sc += 1 }
            }
            cands.append((s, sc + Float.random(in: 0...0.3, using: &g)))
        }
        cands.sort { $0.1 < $1.1 }
        for (s, _) in cands.prefix(6) {
            let st = standSpot(s)
            let ap = st + s.dir * 0.35
            if go(ap, c, me) || go(ap, c, me, near: true) {
                path.append(st)
                target = st
                mGo = s
                return true
            }
        }
        return false
    }

    private func planIn(_ c: HomeCat.Ctx, _ me: SIMD2<Float>, sample: () -> SIMD2<Float>?, arts: [(SIMD3<Float>, SIMD3<Float>)]) {
        face = nil
        if place == "gallery", !arts.isEmpty {
            // 다른 그림 앞으로 (그림 앞 0.9~1.5m, 내 곁은 피함)
            var order = Array(arts.indices).filter { $0 != art }
            order.shuffle(using: &g)
            if order.isEmpty { order = [0] }
            for k in order {
                let (ac, n) = arts[k]
                for d: Float in [1.2, 1.5, 0.95] {
                    let q = SIMD2<Float>(ac.x + n.x * d, ac.z + n.z * d)
                    if c.free(q) && simd_distance(q, me) > 1.5 && go(q, c, me) { art = k; return }
                }
            }
        }
        art = -1
        // 서성임: 1.2~3m 떨어진 빈 바닥으로
        for _ in 0..<10 {
            guard let q = sample() else { continue }
            let d = simd_distance(q, pos)
            if d > 1.2 && d < 3.2 && c.free(q) && simd_distance(q, me) > 1.6 && go(q, c, me) { return }
        }
        // 내가 곁에 서 있어 길이 모두 내 곁을 지나야 하면: 그림 앞·빈 바닥 어디든 내 곁을 살짝 비켜 지나가는 길로 (그대로 서 있지 않게)
        if simd_distance(me, pos) < 1.6 {
            if place == "gallery" {
                for k in arts.indices.shuffled(using: &g) where k != art {
                    let (ac, n) = arts[k]
                    let q = SIMD2<Float>(ac.x + n.x * 1.2, ac.z + n.z * 1.2)
                    if c.free(q) && simd_distance(q, me) > 1.5 && go(q, c, me, near: true) { art = k; return }
                }
            }
            for _ in 0..<14 {
                guard let q = sample() else { continue }
                if c.free(q) && simd_distance(q, pos) > 1.2 && simd_distance(q, me) > 1.6 && go(q, c, me, near: true) { return }
            }
        }
        wait = 2
    }

    static func closest(_ m: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a
        let tt = max(0, min(1, simd_dot(m - a, ab) / max(1e-6, simd_length_squared(ab))))
        return simd_distance(m, a + ab * tt)
    }

    /// q 까지 길이 있으면 떠남 (없으면 다른 곳을 고르게 false). 길이 내 곁 1m 안을 지나가도 고르지 않음.
    /// near: 내가 곁에 있어 보통 길이 하나도 없을 때 — 내 곁을 조금 가까이(지금보다 30cm 안, 60cm 밖) 지나가는 길도 받음
    private func go(_ q: SIMD2<Float>, _ c: HomeCat.Ctx, _ me: SIMD2<Float>, near: Bool = false) -> Bool {
        guard let pth = HomeCat.plan(from: pos, to: q, reach: 0.12, c), !pth.isEmpty else { return false }
        // 내가 이미 1m 안에 있으면(내가 다가간 경우) 지금보다 더 가까워지지만 않으면 됨
        let d0 = simd_distance(me, pos)
        let lim = near ? min(0.6, d0 - 0.3) : min(1.0, d0 - 0.05)
        var a = pos
        for b in pth {
            if Self.closest(me, a, b) < lim { return false }
            a = b
        }
        target = q
        path = pth
        startTurn = true
        replans = 0
        nearOK = near
        return true
    }
}

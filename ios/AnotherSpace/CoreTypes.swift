import Foundation
import simd

// 비전프로·화면(RealityKit·ARKit·UIKit) 없이 쓰는 기본 자료형 — 자동 검사(ios/Spec)가 앱과 같은 코드를 그대로 컴파일하도록
// Common.swift 에서 옮겨 옴 (0.5.88, 내용은 그대로). 그물 받기(MeshAnchor)·RealityKit 변환은 Common.swift 의 extension 에 남음

/// 그물 면 분류 번호 (MeshAnchor.MeshClassification 의 rawValue)
enum MeshClass {
    static let none: UInt8 = 0
    static let wall: UInt8 = 1
    static let floor: UInt8 = 2
    static let ceiling: UInt8 = 3
    static let table: UInt8 = 4
    static let seat: UInt8 = 5
    static let window: UInt8 = 6
    static let door: UInt8 = 7
}

/// 그물 한 덩어리를 계산하기 좋게 복사해 둔 것 (다른 스레드로 넘김)
struct MeshCopy: Sendable {
    let id: UUID
    let m: simd_float4x4             // 앵커 → 세계
    let v: [SIMD3<Float>]
    let f: [UInt32]
    let c: [UInt8]

    init(id: UUID, m: simd_float4x4, v: [SIMD3<Float>], f: [UInt32], c: [UInt8]) {
        self.id = id; self.m = m; self.v = v; self.f = f; self.c = c
    }
}

/// 저장할 때의 좌표(저장 좌표) ↔ 지금 좌표: 위에서 본 회전(c, s)·이동(t) + 높이 차이(y)
struct Fit: Equatable, Sendable {
    var c: Float = 1
    var s: Float = 0
    var t = SIMD2<Float>(0, 0)
    var y: Float = 0

    func toCurrent(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(c * p.x - s * p.z + t.x, p.y + y, s * p.x + c * p.z + t.y)
    }
    func toSaved(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let qx = p.x - t.x, qz = p.z - t.y
        return SIMD3<Float>(c * qx + s * qz, p.y - y, -s * qx + c * qz)
    }
    /// 방향만 (이동 없이)
    func dirToCurrent(_ d: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(c * d.x - s * d.z, d.y, s * d.x + c * d.z) }
    func dirToSaved(_ d: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(c * d.x + s * d.z, d.y, -s * d.x + c * d.z) }

    /// o 쪽으로 k(0~1)만큼 (회전은 짧은 쪽으로)
    func lerp(_ o: Fit, _ k: Float) -> Fit {
        let a0 = atan2(s, c), a1 = atan2(o.s, o.c)
        var d = a1 - a0
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        let a = a0 + d * k
        var f = Fit()
        f.c = cos(a); f.s = sin(a)
        f.t = t + (o.t - t) * k
        f.y = y + (o.y - y) * k
        return f.differs(o, meters: 0.002, radians: 0.001) ? f : o
    }

    func differs(_ o: Fit, meters: Float, radians: Float) -> Bool {
        let da = abs(atan2(s * o.c - c * o.s, c * o.c + s * o.s))
        return simd_distance(t, o.t) > meters || abs(y - o.y) > meters || da > radians
    }
}

/// 같은 seed면 같은 결과가 나오는 난수
struct SeededRNG: RandomNumberGenerator {
    private var st: UInt64
    init(seed: UInt64) { st = seed == 0 ? 0x1234_5678 : seed }
    mutating func next() -> UInt64 {
        st &+= 0x9E3779B97F4A7C15
        var z = st
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension SIMD3 where Scalar == Float {
    var xz: SIMD2<Float> { SIMD2<Float>(x, z) }
}

import Foundation
import UIKit
import RealityKit
import MusicKit
import simd

/// 음악감상실 기기 옮기기 막대 (턴테이블·랙·앰프·스피커마다 앞 아래) — 잡고 끌면 그 기기만 따라오고, 놓은 자리의 가장 높은 면(가구 윗면·바닥) 위에 섬
struct LPMoveTag: Component { var unit: Int = 0 }

// MARK: - Apple Music 보관함

/// 보관함 앨범 하나 (등·슬리브·라벨 색은 앨범 그림의 바탕색·글자색에서)
struct LPAlbum: Sendable {
    let album: Album
    let id: MusicItemID
    let title: String
    let artist: String
    let bg: SIMD3<Float>
    let fg: SIMD3<Float>
}

/// Apple Music 보관함 앨범 (최근에 추가한 순). 앱을 켠 동안 한 번 읽어 둠
@MainActor
final class LPLibrary {
    enum State: Equatable { case idle, loading, ready, empty, denied, failed }
    static let shared = LPLibrary()
    private(set) var state: State = .idle
    private(set) var albums: [LPAlbum] = []
    /// 목록이 바뀐 횟수 (랙이 다시 채움)
    private(set) var version = 0

    private var reading = false
    private var fresh: [LPAlbum]?

    /// 음악감상실에 들어갈 때: 아직 못 읽었으면 읽음 (처음이면 권한을 물음). 이미 읽었으면 아무것도 안 함 — 갱신은 앱을 켤 때 한 번(prefetch)
    func load() {
        guard state == .idle || state == .failed || state == .denied, !reading else { return }
        state = .loading
        read(ask: true)
    }

    /// 앱을 켤 때(다른 앱에 있다가 돌아올 때도) 뒤에서 한 번: 이미 허락받았으면 조용히 최신 목록을 읽어 둠 (권한을 묻지 않음).
    /// 아직 하나도 없으면 바로 채우고, 랙에 이미 있으면 랙이 가만있을 때 바꿔 끼움(takeFresh). 앱이 떠 있는 동안엔 그 목록을 그대로 씀
    func prefetch() {
        guard !reading, MusicAuthorization.currentStatus == .authorized else { return }
        // 앱을 열 때마다(창이 다시 뜨거나 앱으로 돌아올 때) 부름 — 1분 안에 이미 읽었으면 다시 읽지 않음
        if let l = lastRead, Date().timeIntervalSince(l) < 60 { return }
        if state == .idle || state == .failed { state = .loading }
        read(ask: false)
    }
    private var lastRead: Date?

    /// 다시 읽은 목록이 있고 달라졌으면 바꿔 끼움 (랙이 꺼낸 앨범 없이 가만있을 때만 부름 — 번호가 바뀌어도 꺼낸 판과 어긋나지 않게)
    /// keep: 플레이어에 얹혀 있는(랙에서 꺼낸) 앨범 — 새 목록에 그 앨범이 있어야 바꿔 끼움(랙이 새 번호로 다시 가리킴). 없으면 판을 꺼낼 때까지 기다림
    func takeFresh(keep: MusicItemID? = nil) -> Bool {
        guard let f = fresh else { return false }
        if let k = keep, !f.contains(where: { $0.id == k }) { return false }
        fresh = nil
        guard f.map(\.id) != albums.map(\.id) else { return false }
        albums = f
        state = f.isEmpty ? .empty : .ready
        version += 1
        return true
    }

    /// 읽기·정렬·색 뽑기는 모두 메인 스레드 밖(낮은 우선순위)에서 하고, 다 된 목록만 메인에서 받음.
    /// 0.5.81 까지는 이 일을 메인에서 해서(앨범 수천 장 정렬·색 변환) 읽는 동안 화면·블랭키씨가 멈췄음.
    /// 0.5.82 는 보관함 전체(200장씩 끝까지)를 다 읽은 뒤에야 랙에 넘겨, 앱을 켜고 바로 음악감상실에 들어가면 한참 비어 있었음 →
    ///   ① 앱을 켤 때 지난번에 읽은 목록(기기에 저장)을 먼저 넘김 (랙이 비었을 때만)
    ///   ② 보관함에 '최근 추가 순'으로 달라고 해 첫 묶음(60장 = 랙 앞쪽)을 받자마자 넘김
    ///   ③ 끝까지 다 읽은 목록은 랙이 가만있을 때 바꿔 끼움(takeFresh)하고 기기에 저장 (다음 실행 때 ①)
    private func read(ask: Bool) {
        reading = true
        lastRead = Date()
        let useCache = !cacheTried
        cacheTried = true
        Task.detached(priority: .utility) {
            if useCache, MusicAuthorization.currentStatus == .authorized, let old = LPLibrary.loadCache(), !old.isEmpty {
                await MainActor.run { LPLibrary.shared.early(old) }
            }
            let r = await LPLibrary.fetchList(ask: ask) { first in
                await MainActor.run { LPLibrary.shared.early(first) }
            }
            await MainActor.run {
                let lib = LPLibrary.shared
                lib.reading = false
                guard let list = r else {
                    if lib.state == .loading { lib.state = MusicAuthorization.currentStatus == .authorized ? .failed : .denied }
                    return
                }
                if lib.state == .loading || lib.albums.isEmpty {
                    lib.albums = list
                    lib.state = list.isEmpty ? .empty : .ready
                    lib.version += 1
                } else {
                    lib.fresh = list
                }
            }
        }
    }
    private var cacheTried = false

    /// 다 읽기 전에 먼저 보일 목록 (지난번 목록·최신 첫 묶음): 랙이 비었으면 바로 채우고, 이미 있으면 첫 묶음을 앞에 두고
    /// 나머지는 있던 목록 그대로 이어 붙여 (랙이 가만있을 때) 바꿔 끼움 — 새로 넣은 앨범이 끝까지 다 읽기 전에도 왼쪽에 보이게
    private func early(_ list: [LPAlbum]) {
        guard !list.isEmpty else { return }
        if albums.isEmpty {
            albums = list
            state = .ready
            version += 1
        } else {
            let ids = Set(list.map(\.id))
            fresh = list + albums.filter { !ids.contains($0.id) }
        }
    }

    nonisolated private static var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("lp-albums-2.json")   // 0.5.87: 0.5.86 이 저장한 목록(같은 앨범 두 번)은 쓰지 않음
    }

    nonisolated private static func loadCache() -> [LPAlbum]? {
        guard let u = cacheURL, let d = try? Data(contentsOf: u), let list = try? JSONDecoder().decode([Album].self, from: d) else { return nil }
        return list.map(make)
    }

    nonisolated private static func saveCache(_ list: [Album]) {
        guard let u = cacheURL, let d = try? JSONEncoder().encode(list) else { return }
        try? d.write(to: u, options: .atomic)
    }

    /// first: 최근 추가 순 첫 묶음을 받자마자 부름
    nonisolated private static func fetchList(ask: Bool, first: @Sendable ([LPAlbum]) async -> Void) async -> [LPAlbum]? {
        let st = ask ? await MusicAuthorization.request() : MusicAuthorization.currentStatus
        guard st == .authorized else { return nil }
        do {
            // ① Apple Music '최근 추가된 항목'(음악 앱과 같은 목록·순서, 서버에서) — 이 기기 보관함이 아직 덜 맞춰졌어도 최신이 앞에
            let recent = await recentlyAdded()
            // ② 이 기기 보관함 (최근 추가 순)
            var req = MusicLibraryRequest<Album>()
            req.sort(by: \.libraryAddedDate, ascending: false)
            req.limit = 60
            let res = try await req.response()
            var all: [Album] = Array(res.items)
            await first(merge(recent, all).map(make))
            var batch = res.items
            // 다음 묶음씩 끝까지 (아주 큰 보관함은 2000장까지)
            while batch.hasNextBatch, all.count < 2000 {
                guard let nb = try await batch.nextBatch(limit: 200), !nb.isEmpty else { break }
                all += Array(nb)
                batch = nb
            }
            // 보관함이 이미 최근 추가 순으로 주지만, 날짜 없는 앨범은 맨 뒤로 (예전과 같은 순서)
            let keyed = all.enumerated().map { ($0.element, $0.element.libraryAddedDate ?? .distantPast, $0.offset) }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            let sorted = merge(recent, keyed.map { $0.0 })
            saveCache(sorted)
            return sorted.map(make)
        } catch {
            return nil
        }
    }

    /// Apple Music API /v1/me/library/recently-added — 음악 앱 '최근 추가된 항목'과 같은 목록(서버). 앨범만, 25개씩 4번(100개)까지.
    /// 0.5.84 까지는 이 기기 보관함(MusicLibraryRequest)의 추가한 날 순서만 봐서, 다른 기기에서 넣은 앨범이 이 기기 보관함에 아직 없거나
    /// 추가한 날이 음악 앱의 '최근 추가'와 다르면 랙 앞쪽이 음악 앱과 달랐음. 실패하면 빈 목록(보관함 순서만)
    nonisolated private static func recentlyAdded() async -> [Album] {
        var out: [Album] = []
        var path: String? = "/v1/me/library/recently-added?limit=25"
        var pages = 0
        while let pth = path, pages < 4 {
            pages += 1
            guard let url = URL(string: "https://api.music.apple.com" + pth),
                  let resp = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response(),
                  let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
                  let data = obj["data"] as? [[String: Any]] else { break }
            for item in data where (item["type"] as? String) == "library-albums" {
                if let d = try? JSONSerialization.data(withJSONObject: item), let a = try? JSONDecoder().decode(Album.self, from: d) { out.append(a) }
            }
            path = obj["next"] as? String
        }
        return out
    }

    /// 랙에 꽂는 앨범은 늘 이 기기 보관함 앨범만(이름·재생 모두 이 기기 것). 서버 '최근 추가'는 앞쪽 순서를 정하는 데만 씀.
    /// 0.5.86 은 서버 앨범을 제목+아티스트 글자로 이 기기 앨범과 맞췄는데, 서버는 아티스트를 영어로(예: 알렉상드르 타로 → Alexandre Tharaud),
    /// 이 기기는 한글로 줘서 한글 이름이 있는 앨범은 서로 다른 앨범으로 보고 서버 것(영어)을 앞에, 이 기기 것(한글)을 뒤에 한 번 더 꽂았음.
    /// → 맞추기: ① 제목+아티스트(대소문자·띄어쓰기·문장부호 무시) ② 안 맞으면 제목만(이 기기 보관함에 그 제목이 하나뿐일 때)
    ///   ③ 그래도 못 맞춘 서버 앨범은 꽂지 않음(이 기기 보관함 제자리 순서로 이미 들어 있거나, 아직 이 기기에 없는 앨범) — 같은 앨범이 두 번 꽂히지 않게.
    ///   이 기기 앨범은 번호로 한 번만 씀.
    nonisolated private static func merge(_ recent: [Album], _ local: [Album]) -> [Album] {
        func norm(_ s: String) -> String { String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })) }
        var byKey: [String: Int] = [:]
        var byTitle: [String: [Int]] = [:]
        for (i, a) in local.enumerated() {
            let t = norm(a.title)
            let k = t + "|" + norm(a.artistName)
            if byKey[k] == nil { byKey[k] = i }
            byTitle[t, default: []].append(i)
        }
        var used = Set<Int>()
        var out: [Album] = []
        for r in recent {
            let t = norm(r.title)
            var hit = byKey[t + "|" + norm(r.artistName)]
            if hit == nil, let c = byTitle[t], c.count == 1 { hit = c[0] }
            guard let i = hit, used.insert(i).inserted else { continue }
            out.append(local[i])
        }
        for (i, a) in local.enumerated() where !used.contains(i) { out.append(a) }
        return out
    }

    nonisolated private static func make(_ a: Album) -> LPAlbum {
        var bg = rgb(a.artwork?.backgroundColor) ?? hashColor(a.title + a.artistName)
        var fg = rgb(a.artwork?.primaryTextColor) ?? (lum(bg) > 0.5 ? SIMD3<Float>(0.08, 0.08, 0.08) : SIMD3<Float>(0.95, 0.94, 0.9))
        if abs(lum(bg) - lum(fg)) < 0.3 { fg = lum(bg) > 0.5 ? SIMD3<Float>(0.08, 0.08, 0.08) : SIMD3<Float>(0.95, 0.94, 0.9) }
        bg = simd_clamp(bg, SIMD3<Float>(repeating: 0.03), SIMD3<Float>(repeating: 0.97))
        return LPAlbum(album: a, id: a.id, title: a.title, artist: a.artistName, bg: bg, fg: fg)
    }

    nonisolated static func lum(_ c: SIMD3<Float>) -> Float { c.x * 0.3 + c.y * 0.59 + c.z * 0.11 }

    nonisolated static func rgb(_ c: CGColor?) -> SIMD3<Float>? {
        guard let c, let s = CGColorSpace(name: CGColorSpace.sRGB),
              let k = c.converted(to: s, intent: .defaultIntent, options: nil)?.components, k.count >= 3 else { return nil }
        return SIMD3<Float>(Float(k[0]), Float(k[1]), Float(k[2]))
    }

    /// 그림 색이 없는 앨범: 이름으로 정한 차분한 색
    nonisolated static func hashColor(_ s: String) -> SIMD3<Float> {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let hue = Float(h % 360) / 360, sat = 0.35 + Float((h >> 9) % 30) / 100, v = 0.35 + Float((h >> 17) % 40) / 100
        let i = Int(hue * 6) % 6, f = hue * 6 - Float(Int(hue * 6))
        let p = v * (1 - sat), q = v * (1 - f * sat), t = v * (1 - (1 - f) * sat)
        switch i {
        case 0: return [v, t, p]
        case 1: return [q, v, p]
        case 2: return [p, v, t]
        case 3: return [p, q, v]
        case 4: return [t, p, v]
        default: return [v, p, q]
        }
    }
}

// MARK: - 그물·그림 도우미

/// 법선·uv 가 있는 작은 그물 (면마다 앞면 방향을 법선으로 맞춰 감음)
struct LPMesh {
    var pos: [SIMD3<Float>] = []
    var nrm: [SIMD3<Float>] = []
    var uv: [SIMD2<Float>] = []
    var idx: [UInt32] = []

    /// 네 점 면 (둘레 순서). n 쪽이 앞면
    mutating func face(_ q: [SIMD3<Float>], n: SIMD3<Float>, uv u: [SIMD2<Float>]) {
        let b = UInt32(pos.count)
        pos += q; uv += u
        nrm += [n, n, n, n]
        if simd_dot(simd_cross(q[1] - q[0], q[2] - q[0]), n) >= 0 {
            idx += [b, b + 1, b + 2, b, b + 2, b + 3]
        } else {
            idx += [b, b + 2, b + 1, b, b + 3, b + 2]
        }
    }

    /// 상자의 한 면 (가운데 c, 크기 s, 방향 축 a(0 x, 1 y, 2 z)·부호 sg). uv 는 0~1 또는 m/tile
    mutating func boxFace(_ c: SIMD3<Float>, _ s: SIMD3<Float>, axis a: Int, sign sg: Float, tile: Float) {
        let h = s / 2
        var n = SIMD3<Float>(0, 0, 0); n[a] = sg
        let u = (a + 1) % 3, v = (a + 2) % 3
        var du = SIMD3<Float>(0, 0, 0); du[u] = h[u]
        var dv = SIMD3<Float>(0, 0, 0); dv[v] = h[v]
        let fc = c + n * h[a]
        let q = [fc - du - dv, fc + du - dv, fc + du + dv, fc - du + dv]
        let su = tile > 0 ? s[u] / tile : 1, sv = tile > 0 ? s[v] / tile : 1
        face(q, n: n, uv: [SIMD2<Float>(0, 0), SIMD2<Float>(su, 0), SIMD2<Float>(su, sv), SIMD2<Float>(0, sv)])
    }

    /// 납작한 원 (위 또는 아래를 봄), uv = 원 안의 자리 (0~1)
    mutating func cap(r: Float, y: Float, up: Bool, seg: Int = 64) {
        let b = UInt32(pos.count)
        let n = SIMD3<Float>(0, up ? 1 : -1, 0)
        pos.append([0, y, 0]); nrm.append(n); uv.append([0.5, 0.5])
        for k in 0...seg {
            let a = Float(k) / Float(seg) * 2 * .pi
            pos.append([cos(a) * r, y, sin(a) * r]); nrm.append(n)
            uv.append([0.5 + cos(a) * 0.5, 0.5 - sin(a) * 0.5])
        }
        for k in 0..<UInt32(seg) {
            if up { idx += [b, b + 2 + k, b + 1 + k] } else { idx += [b, b + 1 + k, b + 2 + k] }
        }
    }

    /// 둘레 띠 (원기둥 옆)
    mutating func rim(r: Float, y0: Float, y1: Float, seg: Int = 64, u: Float = 0.99) {
        let b = UInt32(pos.count)
        for k in 0...seg {
            let a = Float(k) / Float(seg) * 2 * .pi
            let n = SIMD3<Float>(cos(a), 0, sin(a))
            pos += [n * r + [0, y0, 0], n * r + [0, y1, 0]]
            nrm += [n, n]
            uv += [[u, 0.5], [u, 0.5]]
        }
        for k in 0..<UInt32(seg) {
            let a = b + k * 2
            idx += [a, a + 1, a + 3, a, a + 3, a + 2]
        }
    }

    func desc(_ name: String, part: UInt32) -> MeshDescriptor? {
        guard !idx.isEmpty else { return nil }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        d.materials = .allFaces(part)
        return d
    }

    @MainActor
    static func mesh(_ parts: [LPMesh], _ name: String) -> MeshResource? {
        var ds: [MeshDescriptor] = []
        for (i, p) in parts.enumerated() { if let d = p.desc(name + "\(i)", part: UInt32(i)) { ds.append(d) } }
        guard ds.count == parts.count else { return nil }
        return try? MeshResource.generate(from: ds)
    }

    /// 상자: [윗면, 앞뒤, 옆, 밑면] 네 부분 (그늘을 다르게 — 빛을 받지 않는 재질로도 입체로 보이게)
    @MainActor
    static func box(_ s: SIMD3<Float>, at c: SIMD3<Float> = .zero, tile: Float = 0, name: String = "box") -> MeshResource? {
        var top = LPMesh(), fb = LPMesh(), side = LPMesh(), bot = LPMesh()
        top.boxFace(c, s, axis: 1, sign: 1, tile: tile)
        fb.boxFace(c, s, axis: 2, sign: 1, tile: tile); fb.boxFace(c, s, axis: 2, sign: -1, tile: tile)
        side.boxFace(c, s, axis: 0, sign: 1, tile: tile); side.boxFace(c, s, axis: 0, sign: -1, tile: tile)
        bot.boxFace(c, s, axis: 1, sign: -1, tile: tile)
        return mesh([top, fb, side, bot], name)
    }
}

/// 런타임에 그리는 그림 (등 글씨·레코드 홈과 라벨·스트로브 점)
@MainActor
enum LPArt {
    static func image(_ w: Int, _ h: Int, opaque: Bool = true, _ draw: (CGContext) -> Void) -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = opaque
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { draw($0.cgContext) }.cgImage
    }

    static func tex(_ cg: CGImage?, look: LookMode) -> TextureResource? {
        guard var cg else { return nil }
        if look == .mono, let g = Tex.gray(cg) { cg = g }
        return try? TextureResource.generate(from: cg, options: .init(semantic: .color))
    }

    static func ui(_ c: SIMD3<Float>) -> UIColor {
        UIColor(red: CGFloat(min(1, max(0, c.x))), green: CGFloat(min(1, max(0, c.y))), blue: CGFloat(min(1, max(0, c.z))), alpha: 1)
    }

    /// 등: 56×860 (가로 = 두께, 세로 = 높이). 글씨는 위에서 아래로 (세운 LP 를 고개를 오른쪽으로 기울여 읽는 방향)
    static func spine(_ a: LPAlbum, look: LookMode) -> TextureResource? {
        let W = 32, H = 860
        let line = look == .line
        let bg = line ? UIColor.white : ui(a.bg)
        let fg = line ? UIColor(white: 0.07, alpha: 1) : ui(a.fg)
        let cg = image(W, H) { c in
            bg.setFill(); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            // 종이 결: 아주 옅은 세로 줄
            c.setFillColor(UIColor(white: line ? 0 : 1, alpha: line ? 0.0 : 0.05).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 2, height: H))
            c.setFillColor(UIColor(white: 0, alpha: line ? 1 : 0.3).cgColor)
            c.fill(CGRect(x: W - 2, y: 0, width: 2, height: H))
            if line { c.fill(CGRect(x: 0, y: 0, width: 2, height: H)) }
            c.saveGState()
            c.translateBy(x: CGFloat(W), y: 0)
            c.rotate(by: .pi / 2)
            // 회전한 좌표: x = 위→아래 (0~H), y = 오른쪽→왼쪽 (0~W)
            let pad: CGFloat = 40
            let room = CGFloat(H) - pad * 2
            var size: CGFloat = 17
            func text(_ s: CGFloat) -> NSAttributedString {
                let t = NSMutableAttributedString(string: a.title, attributes: [.font: UIFont.systemFont(ofSize: s, weight: .bold), .foregroundColor: fg])
                t.append(NSAttributedString(string: "   " + a.artist, attributes: [.font: UIFont.systemFont(ofSize: s * 0.86, weight: .regular), .foregroundColor: fg.withAlphaComponent(0.85)]))
                return t
            }
            var t = text(size)
            while t.size().width > room && size > 11 { size -= 1; t = text(size) }
            let sz = t.size()
            let y = (CGFloat(W) - sz.height) / 2
            t.draw(with: CGRect(x: pad, y: y, width: room, height: sz.height + 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            c.restoreGState()
        }
        return tex(cg, look: look)
    }

    /// 랙 안내 카드 (1024×176): 어두운 종이에 밝은 글씨
    static func note(_ s: String, look: LookMode) -> TextureResource? {
        let line = look == .line
        let W = 1024, H = 176
        let cg = image(W, H) { c in
            (line ? UIColor.white : UIColor(red: 0.12, green: 0.105, blue: 0.09, alpha: 1)).setFill()
            c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let fg = line ? UIColor(white: 0.07, alpha: 1) : UIColor(red: 0.93, green: 0.88, blue: 0.8, alpha: 1)
            let p = NSMutableParagraphStyle(); p.alignment = .center
            var size: CGFloat = 54
            var t = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: fg, .paragraphStyle: p])
            while t.size().width > CGFloat(W) - 60 && size > 28 {
                size -= 2
                t = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: fg, .paragraphStyle: p])
            }
            let h = t.size().height
            t.draw(in: CGRect(x: 30, y: (CGFloat(H) - h) / 2, width: CGFloat(W) - 60, height: h + 2))
        }
        return tex(cg, look: look)
    }

    /// 자켓 윗면 (8×32, 세로 = 두께): 앞·뒤 판지 두 겹 사이로 안의 검은 판이 비침 — 위에서 봐도 책이 아니라 LP
    static func jacketTop(look: LookMode) -> TextureResource? {
        let line = look == .line
        let cg = image(8, 32) { c in
            let rows: [(Int, Int, CGFloat)] = line ? [(0, 32, 1), (13, 6, 0.1)] : [(0, 32, 0.9), (0, 3, 1), (29, 3, 1), (7, 18, 0.16), (9, 14, 0.08)]
            for (y, h, w) in rows {
                UIColor(white: w, alpha: 1).setFill()
                c.fill(CGRect(x: 0, y: y, width: 8, height: h))
            }
        }
        return tex(cg, look: look)
    }

    /// 레코드 한 면 (1024², 가운데 = 스핀들). gaps: 곡 사이 띠 자리 (0 = 바깥 첫 홈 ~ 1 = 마지막 홈)
    static func record(_ a: LPAlbum, gaps: [Float], look: LookMode) -> TextureResource? {
        let S = 1024
        let R = Float(S) / 2
        let line = look == .line
        let rDisc: Float = 0.151, rIn: Float = 0.146, rOut: Float = 0.062, rLab: Float = 0.0508
        func px(_ r: Float) -> CGFloat { CGFloat(r / rDisc * R) }
        var g = SeededRNG(seed: UInt64(truncatingIfNeeded: a.title.hashValue & 0xffff) + 7)
        let cg = image(S, S, opaque: false) { c in
            let ctr = CGPoint(x: CGFloat(R), y: CGFloat(R))
            func circle(_ r: CGFloat) -> CGRect { CGRect(x: ctr.x - r, y: ctr.y - r, width: r * 2, height: r * 2) }
            c.setFillColor(UIColor(white: line ? 1 : 0.035, alpha: 1).cgColor)
            c.fillEllipse(in: circle(CGFloat(R)))
            // 홈: 가는 동심원 (밝기가 조금씩 다름 — 소리가 큰 곳은 홈 폭이 넓어 빛이 달리 비침)
            var r = px(rIn)
            var k = 0
            while r > px(rOut) {
                let u = Float((px(rIn) - r) / (px(rIn) - px(rOut)))
                var w: CGFloat = line ? 0 : 0.05 + CGFloat(Float.random(in: 0...0.05, using: &g))
                if gaps.contains(where: { abs($0 - u) < 0.006 }) { w = line ? 0.0 : 0.012 }     // 곡 사이: 홈 없이 반들반들 (어둡게 비침)
                if !line || k % 6 == 0 {
                    c.setStrokeColor(UIColor(white: line ? 0.2 : w, alpha: line ? 0.35 : 1).cgColor)
                    c.setLineWidth(line ? 0.8 : 1.3)
                    c.strokeEllipse(in: circle(r))
                }
                r -= 1.45
                k += 1
            }
            // 곡 사이 띠 (선 그림: 가는 선)
            for gp in gaps {
                let rr = px(rIn - (rIn - rOut) * gp)
                c.setStrokeColor(UIColor(white: line ? 0.07 : 0.11, alpha: 1).cgColor)
                c.setLineWidth(line ? 2 : 3.2)
                c.strokeEllipse(in: circle(rr))
            }
            // 가장자리 매끈한 띠, 끝 쪽 매끈한 곳
            c.setStrokeColor(UIColor(white: line ? 0.07 : 0.07, alpha: 1).cgColor)
            c.setLineWidth(line ? 3 : 2)
            c.strokeEllipse(in: circle(CGFloat(R) - 2))
            // 라벨
            let lab = line ? UIColor.white : ui(a.bg)
            let ink = line ? UIColor(white: 0.07, alpha: 1) : ui(a.fg)
            lab.setFill()
            c.fillEllipse(in: circle(px(rLab)))
            c.setStrokeColor(ink.withAlphaComponent(line ? 1 : 0.5).cgColor)
            c.setLineWidth(line ? 3 : 2)
            c.strokeEllipse(in: circle(px(rLab) - 10))
            func centered(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight, y: CGFloat, maxW: CGFloat) {
                var f = size
                var t = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: f, weight: weight), .foregroundColor: ink])
                while t.size().width > maxW && f > 10 { f -= 1; t = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: f, weight: weight), .foregroundColor: ink]) }
                let sz = t.size()
                t.draw(with: CGRect(x: ctr.x - min(sz.width, maxW) / 2, y: y, width: maxW, height: sz.height + 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
            let lr = px(rLab)
            centered(a.title, 26, .bold, y: ctr.y - lr * 0.62, maxW: lr * 1.45)
            centered(a.artist, 20, .regular, y: ctr.y + lr * 0.30, maxW: lr * 1.3)
            centered("33⅓ RPM", 13, .medium, y: ctr.y + lr * 0.62, maxW: lr)
            // 스핀들 구멍
            c.setFillColor(UIColor(white: 0.02, alpha: 1).cgColor)
            c.fillEllipse(in: circle(5))
        }
        return tex(cg, look: look)
    }

    /// 플래터 테두리 스트로브 점 (가로로 한 바퀴)
    static func strobe(look: LookMode) -> TextureResource? {
        let W = 1024, H = 64
        let line = look == .line
        let cg = image(W, H) { c in
            c.setFillColor(UIColor(white: line ? 1 : 0.62, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            c.setFillColor(UIColor(white: line ? 0.07 : 0.18, alpha: 1).cgColor)
            for (row, n) in [(0, 180), (1, 216), (2, 150)] {
                let y = CGFloat(8 + row * 18)
                let step = CGFloat(W) / CGFloat(n)
                for i in 0..<n { c.fill(CGRect(x: CGFloat(i) * step, y: y, width: step * 0.5, height: 9)) }
            }
        }
        return tex(cg, look: look)
    }

    /// 슬리브 뒷면 (곡 목록 대신 앨범 이름·아티스트)
    static func back(_ a: LPAlbum, look: LookMode) -> TextureResource? {
        let S = 512
        let line = look == .line
        let bg = line ? UIColor.white : ui(a.bg * 0.92)
        let fg = line ? UIColor(white: 0.07, alpha: 1) : ui(a.fg)
        let cg = image(S, S) { c in
            bg.setFill(); c.fill(CGRect(x: 0, y: 0, width: S, height: S))
            let t = NSMutableAttributedString(string: a.title + "\n", attributes: [.font: UIFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: fg])
            t.append(NSAttributedString(string: a.artist, attributes: [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: fg.withAlphaComponent(0.8)]))
            t.draw(with: CGRect(x: 40, y: 48, width: S - 80, height: 200), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            c.setStrokeColor(fg.withAlphaComponent(0.35).cgColor)
            c.setLineWidth(2)
            for i in 0..<9 { c.move(to: CGPoint(x: 40, y: 260 + i * 24)); c.addLine(to: CGPoint(x: S - 40 - (i % 3) * 60, y: 260 + i * 24)) }
            c.strokePath()
        }
        return tex(cg, look: look)
    }
}

// MARK: - 움직임 (자리·방향을 부드럽게 옮김)

/// 엔티티를 여러 자리로 차례로 옮김 (부모 기준). arc: 가운데에서 위로 솟는 높이
@MainActor
final class LPMover {
    struct Step { var to: Transform; var dur: Float; var arc: Float = 0; var done: (() -> Void)? = nil }
    let e: Entity
    private var steps: [Step] = []
    private var from = Transform()
    private var u: Float = 0
    init(_ e: Entity) { self.e = e }
    var busy: Bool { !steps.isEmpty }
    func go(_ s: [Step]) { steps = s; from = e.transform; u = 0 }
    func cancel() { steps = [] }
    func tick(_ dt: Float) {
        guard let s = steps.first else { return }
        u = min(1, u + dt / max(0.01, s.dur))
        let k = u * u * (3 - 2 * u)
        var tr = Transform()
        tr.translation = from.translation + (s.to.translation - from.translation) * k + SIMD3<Float>(0, s.arc * sin(.pi * u), 0)
        tr.rotation = simd_slerp(from.rotation, s.to.rotation, k)
        tr.scale = from.scale + (s.to.scale - from.scale) * k
        e.transform = tr
        if u >= 1 {
            steps.removeFirst()
            from = e.transform
            u = 0
            s.done?()
        }
    }
}

// MARK: - 음악감상실

/// 음악감상실: 낮고 넓은 가구 윗면(없으면 벽에 붙인 가상 거실장)에 턴테이블·LP 랙(·앰프), 둘레에 톨보이 스피커 한 쌍.
/// - 랙: Apple Music 보관함 앨범을 최근 추가한 순서로 왼쪽→오른쪽. 등을 잡고 좌우로 끌어 넘기고, 탭하면 그 앨범이 랙에서 솟아올라 표지를 보임
/// - 떠 있는 앨범을 손으로 쥐고 플레이어 위로 가져가 놓으면(플래터 위 가까이) 판이 슬리브에서 나와 플래터에 얹히고 슬리브는 랙 위 '지금 듣는 판' 받침에 섬
/// - 재생: 플래터가 33⅓ rpm 으로 돌고, 톤암이 지금 곡 자리의 홈(곡 시작 반지름)으로 가서 천천히 내려앉는 순간 음악이 남. 재생하는 동안 바늘이 시간에 맞춰 안쪽으로
/// - 정지: 바늘이 들려 제자리로 돌아가고 플래터가 멈춤. 이전·다음 곡: 바늘이 들려 그 곡 홈으로 옮겨 내려앉음. 꺼내기: 모두 처음 상태로
/// - 조명: 들어오면 조금 어둡게, 재생하면 더 어둡게, 멈추면 다시 재생 전 밝기 (ExploreSession 이 방 바닥·벽·천장·가구에도 같은 밝기를 입힘)
@MainActor
final class ListeningRoom {
    struct Plan {
        var top: SIMD3<Float>               // 가구 윗면 가운데 (저장 좌표)
        var front: SIMD3<Float>             // 방 쪽 (수평 단위)
        var length: Float
        var depth: Float
        var virtualH: Float?                // 가상 거실장 높이 (실제 가구 윗면이 없을 때)
        var speakers: [(SIMD3<Float>, SIMD3<Float>)] = []      // 바닥 가운데 (저장 좌표), 앞이 향할 쪽
        var ampFloor: (SIMD3<Float>, SIMD3<Float>)?            // 앰프 받침 (윗면이 좁을 때)

        /// 저장용 (높이는 바닥 기준 — 다음 탐험에서 바닥 높이가 조금 달라도 맞게)
        func pack(floorY: Float) -> [Float] {
            var a: [Float] = [1, top.x, top.y - floorY, top.z, front.x, front.z, length, depth, virtualH ?? -1, Float(speakers.count)]
            for (p, f) in speakers { a += [p.x, p.z, f.x, f.z] }
            if let af = ampFloor { a += [1, af.0.x, af.0.z, af.1.x, af.1.z] } else { a += [0] }
            return a
        }

        static func unpack(_ a: [Float], floorY: Float) -> Plan? {
            guard a.count >= 11, a[0] == 1 else { return nil }
            var p = Plan(top: SIMD3<Float>(a[1], floorY + a[2], a[3]), front: simd_normalize(SIMD3<Float>(a[4], 0, a[5]) + 1e-6),
                         length: a[6], depth: a[7], virtualH: a[8] > 0 ? a[8] : nil)
            let n = Int(a[9])
            var i = 10
            for _ in 0..<n {
                guard i + 4 <= a.count else { return nil }
                p.speakers.append((SIMD3<Float>(a[i], floorY, a[i + 1]), SIMD3<Float>(a[i + 2], 0, a[i + 3])))
                i += 4
            }
            guard i < a.count else { return nil }
            if a[i] == 1, i + 5 <= a.count { p.ampFloor = (SIMD3<Float>(a[i + 1], floorY, a[i + 2]), SIMD3<Float>(a[i + 3], 0, a[i + 4])) }
            return p
        }
    }

    enum Phase { case idle, popping, presented, held, falling, resting, returning, setting, ready, ejecting }

    let root = Entity()
    let base = Entity()                      // 가구 윗면 가운데 (x = 긴 쪽, z = 방 쪽, y 위)
    let roomId: Int
    let look: LookMode
    private(set) var plan: Plan
    private let floorY: Float
    /// 따로 옮길 수 있는 기기: 0 턴테이블, 1 랙, 2 앰프, 3~ 스피커 (모두 base 기준, 놓인 면 위)
    private var units: [Entity] = []
    private var unitHalf: [SIMD2<Float>] = []           // 바닥 반 크기 (x, z) — 놓일 면 높이를 잴 때
    private var tt = Entity()
    private var amp = Entity()
    private var tint: SIMD3<Float>
    private(set) var srcTint: SIMD3<Float>
    private let groundAt: (SIMD3<Float>) -> Float
    private let lib = LPLibrary.shared
    private var libVersion = -1
    private(set) var phase: Phase = .idle
    private var t: Float = 0

    // 조명
    static let dimIdle: Float = 0.72
    static let dimPlay: Float = 0.42
    private(set) var level: Float = 1
    private var litLevel: Float = -1
    private var litAt: Float = -1

    // 배치 (base 기준)
    private var rackIn: Float = 0.6          // 랙 안쪽 길이
    private static let spineT: Float = 0.012                      // 칸 폭 (자켓 하나 — 실제 LP 처럼 얇게, 책 같지 않게)
    private static let sleeveS: Float = 0.315
    private static let rackH: Float = 0.345, rackD: Float = 0.33, wallT: Float = 0.018

    // 턴테이블 (턴테이블 기준: 가운데 바닥 = 가구 윗면, +z = 앞)
    private static let spindle = SIMD3<Float>(-0.06, 0, 0)
    private static let pivot = SIMD2<Float>(0.165, -0.131)        // 스핀들 기준 톤암 축
    private static let effL: Float = 0.229                          // 유효 길이 (축 → 바늘)
    private static let recY: Float = 0.120                          // 판 윗면 높이
    private static let rLead: Float = 0.146, rEnd: Float = 0.062
    private static let liftUp: Float = 0.05, liftRest: Float = 0.022
    private static let rpm: Float = 2 * .pi * (100.0 / 3.0) / 60    // 33⅓ rpm (rad/s)
    private var platter = Entity()
    private var platterAngle: Float = 0
    private var spin: Float = 0
    private var armYaw = Entity()
    private var armPitch = Entity()
    private var cueLever = Entity()
    private var armPhi: Float = .pi / 2
    private var armLift: Float = 0.022
    private enum ArmMode { case rest, cue, track, ret, hover }
    private var armMode: ArmMode = .rest
    private var armStep = 0
    private var armR: Float = 0.146
    private var playOnTouch = false
    private var ledOn: ModelEntity?
    private var strobeLight: ModelEntity?
    private var ghost: ModelEntity?
    /// 쥔 자켓이 플레이어 위 (지금 놓으면 얹힘)
    private var overPlayer: Bool {
        let d = sleeve.position - spindleB
        return simd_length(SIMD2<Float>(d.x, d.z)) < 0.17 && d.y > -0.04 && d.y < 0.3
    }
    private var sheen: Entity?

    // 랙
    private var rack = Entity()
    private var pool: [ModelEntity] = []
    private var poolIdx: [Int] = []
    private var poolMats: [[Mat]] = []
    private var spineTex: [MusicItemID: TextureResource] = [:]
    private var topTex: TextureResource?
    private var noteCard: ModelEntity?
    private var noteText = ""

    /// 랙 안내 카드: 앨범이 하나라도 보이면 숨김, 아니면 보관함 상태를 글로 (불러오는 중엔 점이 차오름)
    private func tickNote() {
        guard let nc = noteCard else { return }
        let show = lib.albums.isEmpty
        if nc.isEnabled != show { nc.isEnabled = show }
        guard show else { return }
        let msg: String
        switch lib.state {
        case .denied: msg = "Apple Music 접근을 허용하면 앨범이 꽂혀요"
        case .empty: msg = "Apple Music 보관함에 앨범이 없어요"
        case .failed: msg = "Apple Music 보관함을 읽지 못했어요"
        default: msg = "앨범을 꽂는 중" + String(repeating: "·", count: 1 + Int(t * 2) % 3)
        }
        guard msg != noteText else { return }
        noteText = msg
        let tx = Tex.with(look) { LPArt.note(msg, look: look) }
        let ms: [Mat] = [.img(tx, SIMD3<Float>(1, 1, 1) * tint)]
        if let i = lit.firstIndex(where: { $0.0 === nc }) { lit[i].1 = ms }
        nc.model?.materials = Tex.with(look) { ms.map(mat) }
    }
    private var offset: Float = 0
    private var vel: Float = 0
    private var dragging = false             // 손가락으로 쓸어 넘기는 중

    // 고른 앨범
    private(set) var sel: Int?
    private(set) var album: LPAlbum?
    let sleeve = Entity()                    // 꺼낸 슬리브 (base 기준) — 손으로 쥠(이름 lpsleeve)
    let coverHost = Entity()                 // 표지 (ExploreSession 이 Apple Music 그림 창을 여기에 붙임)
    let backHost = Entity()                  // 뒷면 (곡 목록 창)
    /// 슬리브를 뒤집어 뒷면(곡 목록)을 봄
    private(set) var flipped = false
    private var sleeveBody: ModelEntity?
    private var sleeveMats: [Mat] = []
    private lazy var sleeveMove = LPMover(sleeve)
    private let disc = Entity()
    private var discModel: ModelEntity?
    private var discMats: [Mat] = []
    private lazy var discMove = LPMover(disc)
    private var onPlatter = false
    private var fallV = SIMD3<Float>(0, 0, 0)
    private var fallW = SIMD3<Float>(0, 0, 0)
    private var heldTrail: [(Float, SIMD3<Float>)] = []

    // 곡
    private var tracks: [Track] = []
    private var durs: [Double] = []
    private var cum: [Double] = []
    private var total: Double = 0
    private(set) var trackIdx = 0
    private var pos: Double = 0              // 지금 곡에서 지난 시간 (초)
    private var syncAt: Float = 0
    private var entryAt: Float = 0
    private var notPlayingFor: Float = 0
    private var ended = false
    private var queued = false
    private var tracksDone = false
    private var player: ApplicationMusicPlayer { ApplicationMusicPlayer.shared }
    /// 바늘이 판에 닿아 소리가 나는 중
    var needleDown: Bool { armMode == .track }
    /// 재생 버튼 쪽 상태 (재생 중이거나 재생하러 바늘이 가는 중)
    var playing: Bool { armMode == .track || (armMode == .cue && playOnTouch) }
    var recordSet: Bool { onPlatter && (phase == .ready) }
    var sleeveGrabbable: Bool { phase == .presented || phase == .held || phase == .resting || phase == .falling }
    var trackText: String {
        guard album != nil else { return "" }
        if tracks.isEmpty { return album?.title ?? "" }
        return "\(trackIdx + 1) / \(tracks.count)"
    }
    var trackTitle: String { trackIdx < tracks.count ? tracks[trackIdx].title : (album?.title ?? "") }
    /// 잠깐 알릴 말 (ExploreSession 이 알림판에 띄우고 지움)
    var note: String?

    // 스피커·앰프 (재생 중 은근한 움직임)
    private var cones: [(Entity, Float)] = []        // 울림판, 크기
    private var needles: [Entity] = []
    private var vuGlow: [ModelEntity] = []
    private var sig: Float = 0
    private var vus: [Float] = []
    private var beatPh: Float = 0
    private var bpm: Float = 104
    private var crackle: AudioPlaybackController?
    private var motorWas = false
    private var cueSounded = false
    private var cueAt: SIMD3<Float> { tp(SIMD3<Float>(Self.spindle.x + Self.pivot.x + 0.035, 0.1, Self.spindle.z + Self.pivot.y + 0.05)) }
    private var crackleE: Entity?

    // 재질 (밝기에 따라 다시 입힘)
    enum Mat {
        case solid(SIMD3<Float>, Float)              // 색, 그늘
        case tex(String, SIMD3<Float>, Float, Float) // 무늬, 색, 그늘, 크기(m)
        case metal(SIMD3<Float>, Float)              // 색, 거칠기 (빛을 받음)
        case glow(SIMD3<Float>)                      // 스스로 빛나는 것 (밝기 영향 적게)
        case img(TextureResource?, SIMD3<Float>)     // 런타임 그림
        case clear(SIMD3<Float>, Float)              // 반투명 (아크릴·유리)
    }
    private var lit: [(ModelEntity, [Mat])] = []

    private let inRoom: (SIMD3<Float>) -> Bool
    private let spotOK: (SIMD3<Float>) -> Bool

    /// inRoom: 손으로 옮길 때 갈 수 있는 곳 (이 방 안·벽에서 떨어짐), spot: 처음 저절로 놓을 때 (거기에 더해 문이 쓸고 지나가는 곳 밖)
    /// rackLen: 전에 이 방에 놓았던 랙 안쪽 길이 (있으면 그대로 — 다시 와도 같은 랙)
    init(plan: Plan, look: LookMode, tint: SIMD3<Float>, roomId: Int, floorY: Float, ground: @escaping (SIMD3<Float>) -> Float,
         inRoom: @escaping (SIMD3<Float>) -> Bool, spot: @escaping (SIMD3<Float>) -> Bool, rackLen: Float? = nil) {
        self.inRoom = inRoom
        self.spotOK = spot
        self.plan = plan
        self.floorY = floorY
        self.look = look
        self.tint = Worlds.safe(tint, min: 0.55)
        self.srcTint = tint
        self.roomId = roomId
        self.groundAt = ground
        root.name = "listening"
        root.addChild(base)
        base.position = plan.top
        let up = SIMD3<Float>(0, 1, 0)
        let fz = simd_normalize(SIMD3<Float>(plan.front.x, 0, plan.front.z))
        let fx = simd_normalize(simd_cross(up, fz))
        base.orientation = simd_quatf(simd_float3x3(columns: (fx, up, fz)))
        level = Self.dimIdle
        Tex.with(look) {
            layoutTop()
            if let r = rackLen, r.isFinite, r >= 0.3, r <= 1.1 { rackIn = r; fixedRack = true }
            placeUnits()
            buildTurntable()
            buildRack()
            buildAmp()
            buildSleeve()
            for k in units.indices { addMoveBar(k) }
        }
        relight(force: true)
        lib.load()
    }

    // MARK: 놓을 자리 찾기

    /// 지금 방에서 낮고 넓은 평평한 가구 윗면(30~95cm, 길이 95cm·깊이 30cm 넘게)을 찾고, 둘레에 스피커·앰프 자리를 정함.
    /// 없고 allowVirtual 이면 가장 넓은 벽 앞 빈 바닥에 가상 거실장. 못 찾으면 nil
    static func plan(L: Layout, room: Int, height: (SIMD2<Float>) -> Float, free: (SIMD2<Float>, Float) -> Bool,
                     head: SIMD3<Float>, allowVirtual: Bool) -> Plan? {
        let rects = L.rects(room)
        guard !rects.isEmpty else { return nil }
        var lo = rects[0].0, hi = rects[0].1
        for r in rects { lo = simd_min(lo, r.0); hi = simd_max(hi, r.1) }
        let cs = Vox.size
        func cell(_ u: Int, _ v: Int) -> SIMD2<Float> { (SIMD2<Float>(Float(u), Float(v)) + 0.5) * cs }
        func inRoom(_ p: SIMD2<Float>) -> Bool { let f = L.flat(p); return L.at(x: f.x, z: f.y).room == room }
        func dir3(_ d: SIMD2<Float>) -> SIMD3<Float> { let w = L.flat(d) - L.flat(SIMD2<Float>(0, 0)); return simd_normalize(SIMD3<Float>(w.x, 0, w.y)) }
        func at3(_ p: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { let f = L.flat(p); return SIMD3<Float>(f.x, y, f.y) }
        let u0 = Int((lo.x / cs).rounded(.down)) - 2, u1 = Int((hi.x / cs).rounded(.up)) + 2
        let v0 = Int((lo.y / cs).rounded(.down)) - 2, v1 = Int((hi.y / cs).rounded(.up)) + 2
        var seen = Set<SIMD2<Int>>()
        var best: (Plan, Float)? = nil
        for u in u0...u1 {
            for v in v0...v1 {
                let c0 = SIMD2<Int>(u, v)
                guard !seen.contains(c0) else { continue }
                let h0 = height(cell(u, v))
                guard h0 >= 0.3, h0 <= 0.95, inRoom(cell(u, v)) else { continue }
                // 같은 높이로 이어진 윗면 칸
                var region: [SIMD2<Int>] = []
                var q = [c0]
                seen.insert(c0)
                while let c = q.popLast(), region.count < 1500 {
                    region.append(c)
                    for d in [SIMD2<Int>(1, 0), SIMD2<Int>(-1, 0), SIMD2<Int>(0, 1), SIMD2<Int>(0, -1)] {
                        let n = c &+ d
                        guard !seen.contains(n) else { continue }
                        let hn = height(cell(n.x, n.y))
                        guard abs(hn - h0) < 0.06 else { continue }
                        seen.insert(n)
                        q.append(n)
                    }
                }
                guard region.count >= 30 else { continue }
                // 칸 안에서 가장 큰 사각형 (격자 축 그대로 — 가구 칸은 방 격자에 맞춰 놓임)
                var minU = Int.max, maxU = Int.min, minV = Int.max, maxV = Int.min
                for c in region { minU = min(minU, c.x); maxU = max(maxU, c.x); minV = min(minV, c.y); maxV = max(maxV, c.y) }
                let nu = maxU - minU + 1, nv = maxV - minV + 1
                var grid = [Bool](repeating: false, count: nu * nv)
                for c in region { grid[(c.y - minV) * nu + (c.x - minU)] = true }
                var hist = [Int](repeating: 0, count: nu)
                var rbest: (Int, Int, Int, Int, Float)? = nil        // u0, v0, w, h(칸), 점수
                for j in 0..<nv {
                    for i in 0..<nu { hist[i] = grid[j * nu + i] ? hist[i] + 1 : 0 }
                    for i in 0..<nu {
                        var hmin = Int.max
                        for k in i..<nu {
                            hmin = min(hmin, hist[k])
                            if hmin == 0 { break }
                            let w = k - i + 1
                            let long = max(w, hmin), short = min(w, hmin)
                            guard long >= 10, short >= 3 else { continue }
                            let sc = Float(min(long, 20)) + Float(min(short, 5)) * 0.5
                            if rbest == nil || sc > rbest!.4 { rbest = (i, j - hmin + 1, w, hmin, sc) }
                        }
                    }
                }
                guard let rb = rbest else { continue }
                let pa = cell(minU + rb.0, minV + rb.1) - cs / 2
                let pb = cell(minU + rb.0 + rb.2 - 1, minV + rb.1 + rb.3 - 1) + cs / 2
                let mid = (pa + pb) / 2
                let alongU = rb.2 >= rb.3
                let len = alongU ? pb.x - pa.x : pb.y - pa.y
                let dep = alongU ? pb.y - pa.y : pb.x - pa.x
                // 앞: 사람이 설 수 있는 쪽 (양쪽이면 방 가운데 쪽)
                let nPl: [SIMD2<Float>] = alongU ? [SIMD2<Float>(0, 1), SIMD2<Float>(0, -1)] : [SIMD2<Float>(1, 0), SIMD2<Float>(-1, 0)]
                let rc = (lo + hi) / 2
                var fr: SIMD2<Float>? = nil, frS: Float = -1
                for n in nPl {
                    let p = mid + n * (dep / 2 + 0.45)
                    guard inRoom(p), height(p) < 0.05 else { continue }
                    let f = L.flat(p)
                    let s = L.at(x: f.x, z: f.y).wall + simd_dot(n, simd_normalize(rc - mid + 1e-4)) * 0.2
                    if s > frS { frS = s; fr = n }
                }
                guard let fn = fr else { continue }
                var p = Plan(top: at3(mid, L.floorY + h0), front: dir3(fn), length: len, depth: dep)
                let score = Float(min(len, 2)) + (h0 >= 0.38 && h0 <= 0.8 ? 0.4 : 0) - simd_distance(mid, rc) * 0.05
                if best == nil || score > best!.1 {
                    p = finish(p, L: L, room: room, free: free, head: head)
                    best = (p, score)
                }
            }
        }
        if let b = best { return b.0 }
        guard allowVirtual else { return nil }
        // 가상 거실장: 이 방 벽 앞 빈 바닥 (벽 가운데쯤, 문 여닫는 곳 밖)
        let conD: Float = 0.44
        var vb: (Plan, Float)? = nil
        for s in L.walls where s.room == room {
            let len = simd_distance(s.a, s.b)
            for conL: Float in [1.6, 1.3, 1.05] {
                guard len >= conL + 0.2 else { continue }
                let d = (s.b - s.a) / len
                var tt = conL / 2 + 0.1
                while tt <= len - conL / 2 - 0.1 {
                    let c = s.a + d * tt + s.n * (conD / 2 + 0.035)
                    tt += 0.1
                    var ok = true
                    var x: Float = -conL / 2
                    pts: while x <= conL / 2 + 1e-3 {
                        for z in [-conD / 2, 0, conD / 2] {
                            let q = c + d * x + s.n * z
                            if !free(L.flat(q), 0.03) { ok = false; break pts }
                        }
                        x += 0.1
                    }
                    guard ok else { continue }
                    let fp = c + s.n * (conD / 2 + 0.6)
                    guard inRoom(fp), free(L.flat(fp), 0.2) else { continue }
                    let sc = conL - abs(tt - len / 2) * 0.3
                    if vb == nil || sc > vb!.1 {
                        // 바닥에 둠 (가상 가구는 만들지 않음 — 쓰는 사람이 기기마다 원하는 가구 위로 옮김)
                        let p = Plan(top: at3(c, L.floorY), front: dir3(s.n), length: conL, depth: conD)
                        vb = (p, sc)
                    }
                }
                if vb != nil { break }
            }
        }
        if let v = vb { return finish(v.0, L: L, room: room, free: free, head: head) }
        // 벽 앞에도 넓은 빈자리가 없으면 (좁고 가구가 많은 방) 방 가운데에 가장 가까운 빈 바닥 — 기기마다 placeUnits 가 둘레의 된 자리를 다시 찾음
        let rc = (lo + hi) / 2
        var cb: (SIMD2<Float>, Float)? = nil
        var gu = lo.x
        while gu <= hi.x {
            var gv = lo.y
            while gv <= hi.y {
                let q = SIMD2<Float>(gu, gv)
                gv += 0.1
                guard inRoom(q), free(L.flat(q), 0.2) else { continue }
                let dd = simd_distance(q, rc)
                if cb == nil || dd < cb!.1 { cb = (q, dd) }
            }
            gu += 0.1
        }
        let cp = L.flat(cb?.0 ?? rc)
        var fr = SIMD3<Float>(head.x - cp.x, 0, head.z - cp.y)
        fr = simd_length(fr) > 0.1 ? simd_normalize(fr) : dir3(SIMD2<Float>(0, 1))
        return finish(Plan(top: SIMD3<Float>(cp.x, L.floorY, cp.y), front: fr, length: 1.05, depth: 0.44), L: L, room: room, free: free, head: head)
    }

    /// 스피커 한 쌍·앰프 받침 자리 (가구 양옆 빈 바닥, 내 자리·문 여닫는 곳 밖). 스피커는 듣는 자리(가구 앞 2m 쯤)를 향해 살짝 안쪽으로
    private static func finish(_ p0: Plan, L: Layout, room: Int, free: (SIMD2<Float>, Float) -> Bool, head: SIMD3<Float>) -> Plan {
        var p = p0
        let up = SIMD3<Float>(0, 1, 0)
        let fz = p.front
        let fx = simd_normalize(simd_cross(up, fz))
        let floorY = L.floorY
        func ok(_ c: SIMD3<Float>, _ hw: Float, _ hd: Float, _ fwd: SIMD3<Float>) -> Bool {
            let sx = simd_normalize(simd_cross(up, fwd))
            for (a, b) in [(Float(0), Float(0)), (-1, -1), (1, -1), (-1, 1), (1, 1), (0, 1), (0, -1)] {
                let q = c + sx * (a * hw) + fwd * (b * hd)
                if !free(SIMD2<Float>(q.x, q.z), 0.04) { return false }
            }
            return simd_distance(SIMD2<Float>(c.x, c.z), SIMD2<Float>(head.x, head.z)) > 0.5
        }
        // 윗면이 좁으면 앰프는 바닥 받침에 (왼쪽 끝 옆)
        let avail = p.length - 0.05 - 0.45 - 0.04
        var leftUsed: Float = 0
        if avail < 0.55 + 0.43 + 0.04 {
            search: for e: Float in [0, 0.1, 0.2, 0.3] {
                for z: Float in [0, -0.05, 0.08] {
                    let c = p.top + fx * (-(p.length / 2 + 0.3 + e)) + fz * (z - p.depth / 2 + 0.24)
                    let c0 = SIMD3<Float>(c.x, floorY, c.z)
                    if ok(c0, 0.26, 0.23, fz) { p.ampFloor = (c0, fz); leftUsed = 0.56 + e; break search }
                }
            }
        }
        _ = leftUsed                                // 바닥 톨보이 스피커는 두지 않음 (방마다 자리가 들쭉날쭉해 하나만 생기거나 안 생김)
        return p
    }

    // MARK: 만들기

    private func mat(_ m: Mat) -> RealityKit.Material {
        let k = level
        func shade(_ s: Float) -> Int { s > 0.93 ? 0 : (s > 0.7 ? 1 : 2) }
        switch m {
        case .solid(let c, let s):
            if look == .line { return Ink.paper(shade(s)) }
            return UnlitMaterial(color: Tex.color(c * tint * s * k))
        case .tex(let n, let c, let s, _):
            if look == .line { return Ink.paper(shade(s)) }
            return Tex.unlit(n, tint: c * tint * s * k)
        case .metal(let c, let r):
            if look == .line { return Ink.paper(0) }
            // 흑백: 빛 받는 금속은 방(현실)의 색을 그대로 비춰 앰프 앞판·플레이어가 컬러로 보였음 → 빛 안 받는 회색
            if look == .mono { return UnlitMaterial(color: Tex.color(c * k * (0.95 - r * 0.3))) }
            var pm = PhysicallyBasedMaterial()
            pm.baseColor = .init(tint: Tex.color(c * k))
            pm.roughness = .init(scale: r)
            pm.metallic = .init(scale: 1)
            return pm
        case .glow(let c):
            if look == .line { return UnlitMaterial(color: UIColor(white: 0.97, alpha: 1)) }
            return UnlitMaterial(color: Tex.color(c * (0.55 + 0.45 * k)))
        case .img(let tx, let c):
            var u = UnlitMaterial(color: Tex.color(look == .line ? SIMD3<Float>(1, 1, 1) : c * k))
            if let tx {
                var p = MaterialParameters.Texture(tx)
                p.sampler = Tex.clamp
                u.color = .init(tint: look == .line ? .white : Tex.color(c * k), texture: p)
            }
            return u
        case .clear(let c, let a):
            var u = UnlitMaterial(color: Tex.color(look == .line ? SIMD3<Float>(1, 1, 1) : c * k * tint, alpha: CGFloat(a)))
            u.blending = .transparent(opacity: .init(scale: a))
            u.writesDepth = false
            return u
        }
    }

    @discardableResult
    private func model(_ mesh: MeshResource?, _ mats: [Mat], at p: SIMD3<Float> = .zero, in par: Entity, hull: Bool = true) -> ModelEntity {
        let e = ModelEntity()
        if let mesh { e.model = ModelComponent(mesh: mesh, materials: mats.map(mat)) }
        e.position = p
        par.addChild(e)
        lit.append((e, mats))
        if look == .line && hull && mesh != nil { outline(e, parts: mats.count) }
        return e
    }

    /// 선 그림 외곽선 (Ink.hull 과 같되, 여러 부분 그물이면 부분마다 검은 뒷면 재질)
    private func outline(_ e: ModelEntity, parts: Int) {
        guard let mesh = e.model?.mesh else { return }
        let b = mesh.bounds
        let ex = simd_max(b.extents, SIMD3<Float>(repeating: 0.002))
        let sc = simd_max(simd_abs(e.scale), SIMD3<Float>(repeating: 1e-3))
        let k = SIMD3<Float>(1, 1, 1) + (2 * Ink.w) / (ex * sc)
        let o = ModelEntity(mesh: mesh, materials: Array(repeating: Ink.hullMat, count: max(1, parts)))
        o.name = "inkHull"
        o.scale = k
        o.position = b.center * (SIMD3<Float>(1, 1, 1) - k)
        e.addChild(o)
    }

    /// 상자 (네 면 그늘): 같은 무늬·색으로
    @discardableResult
    private func box(_ s: SIMD3<Float>, _ m: (Float) -> Mat, at p: SIMD3<Float>, in par: Entity, tile: Float = 0) -> ModelEntity {
        model(LPMesh.box(s, tile: tile), [m(1), m(0.86), m(0.74), m(0.5)], at: p, in: par)
    }

    private func cyl(_ h: Float, _ r: Float, _ m: Mat, at p: SIMD3<Float>, in par: Entity, axis: SIMD3<Float> = [0, 1, 0]) -> ModelEntity {
        let e = model(MeshResource.generateCylinder(height: h, radius: r), [m], at: p, in: par)
        if axis != SIMD3<Float>(0, 1, 0) { e.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(axis)) }
        return e
    }

    /// 방 시간·날씨 색이 바뀜 (같은 음악감상실에서 시간만 바꿈): 판·랙은 그대로 두고 색만 다시
    func retint(_ c: SIMD3<Float>) {
        guard c != srcTint else { return }
        srcTint = c
        tint = Worlds.safe(c, min: 0.55)
        for k in poolMats.indices { poolMats[k] = [] }        // 등도 다시 칠함
        relight(force: true)
        layoutSpines()
    }

    /// 밝기가 바뀌면 재질을 다시 입힘 (15번/초까지)
    func relight(force: Bool = false) {
        guard force || (abs(level - litLevel) > 0.008 && t - litAt > 1.0 / 15) else { return }
        litLevel = level
        litAt = t
        Tex.with(look) {
            for (e, ms) in lit where e.model != nil { e.model?.materials = ms.map(mat) }
            for (i, e) in pool.enumerated() where i < poolMats.count && e.model != nil { e.model?.materials = poolMats[i].map(mat) }
            if let b = sleeveBody, !sleeveMats.isEmpty { b.model?.materials = sleeveMats.map(mat) }
            if let d = discModel, !discMats.isEmpty { d.model?.materials = discMats.map(mat) }
        }
    }

    private static let walnut = SIMD3<Float>(0.62, 0.44, 0.3)
    private static let black = SIMD3<Float>(0.06, 0.06, 0.065)

    /// 처음 자리: 윗면 오른쪽 끝 턴테이블, 가운데 랙, 넓으면 왼쪽 끝 앰프 (좁으면 앰프는 왼쪽 옆 바닥)
    private var ttAt0 = SIMD3<Float>(0, 0, 0)
    private var rackAt0 = SIMD3<Float>(0, 0, 0)
    private var ampAt0 = SIMD3<Float>(0, 0, 0)
    private func layoutTop() {
        let L = plan.length, D = plan.depth
        let ttW: Float = 0.45, ttD: Float = 0.355
        let zTT: Float = D >= ttD ? D / 2 - ttD / 2 - 0.015 : 0          // 앞쪽에 붙여 (깊은 윗면이면 뒤가 남음)
        ttAt0 = SIMD3<Float>(L / 2 - ttW / 2 - 0.025, 0, zTT)
        let avail = L - 0.05 - ttW - 0.04
        let ampTop = plan.ampFloor == nil && avail >= 0.55 + 0.43 + 0.04
        var left = -L / 2 + 0.025
        if ampTop {
            ampAt0 = SIMD3<Float>(left + 0.215, 0, max(-(D / 2 - 0.19), min(D / 2 - 0.2, 0)))
            left += 0.43 + 0.04
        } else if let a = plan.ampFloor {
            let pb = base.convert(position: a.0, from: root)
            ampAt0 = SIMD3<Float>(pb.x, floorY - plan.top.y, pb.z)
        } else {
            ampAt0 = SIMD3<Float>(-L / 2 - 0.3, floorY - plan.top.y, 0)
        }
        let right = ttAt0.x - ttW / 2 - 0.04
        let outer = max(0.4, min(1.1, right - left))
        rackIn = outer - Self.wallT * 2
        let zR: Float = D >= Self.rackD ? D / 2 - Self.rackD / 2 - 0.02 : 0
        rackAt0 = SIMD3<Float>(right - outer / 2, 0, zR)
    }

    private var fixedRack = false

    /// 기기마다 놓일 자리를 확인·찾음 (만들기 전, base 기준): 그 기기 바닥 넓이 전체가 이 방 안의 평평한 한 면(가구 윗면 또는 바닥, 높낮이 2cm 안) 위이고
    /// 다른 기기와 겹치지 않아야 함. 처음 정한 자리가 안 되면 둘레(35cm → 1.6m)에서 가장 가까운 된 자리 — 좁은 방에서 기기가 가구 밑이나 가구 속에 겹쳐 생기던 것.
    /// 랙은 안 되면 10cm씩 짧게(40cm까지, 전에 놓았던 길이가 있으면 그 길이 그대로). 어디에도 안 되면 처음 자리의 가장 높은 면 위
    private func placeUnits() {
        let ttH = SIMD2<Float>(0.225, 0.18), ampH = SIMD2<Float>(0.215, 0.19)
        var placed: [(SIMD3<Float>, SIMD2<Float>)] = []
        func support(_ c: SIMD3<Float>, _ h: SIMD2<Float>) -> Float? {
            var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
            for a: Float in [-1, -0.5, 0, 0.5, 1] {
                for b: Float in [-1, 0, 1] {
                    let w = base.convert(position: c + SIMD3<Float>(a * h.x, 0, b * h.y), to: root)
                    guard w.x.isFinite, w.z.isFinite, spotOK(w) else { return nil }
                    let g = groundAt(w)
                    lo = min(lo, g); hi = max(hi, g)
                }
            }
            guard hi - lo < 0.02, hi - floorY < 1.3 else { return nil }
            return hi - base.position.y
        }
        func free(_ c: SIMD3<Float>, _ h: SIMD2<Float>) -> Bool {
            !placed.contains { abs($0.0.x - c.x) < $0.1.x + h.x + 0.03 && abs($0.0.z - c.z) < $0.1.y + h.y + 0.03 }
        }
        func find(_ p0: SIMD3<Float>, _ h: SIMD2<Float>, within R: Float) -> SIMD3<Float>? {
            var best: (SIMD3<Float>, Float)? = nil
            var r: Float = 0
            while r <= R + 1e-3 {
                let n = r == 0 ? 1 : max(8, Int(2 * .pi * r / 0.08))
                for k in 0..<n {
                    let a = Float(k) / Float(n) * 2 * .pi
                    var c = p0 + SIMD3<Float>(cos(a) * r, 0, sin(a) * r)
                    guard free(c, h), let y = support(c, h) else { continue }
                    c.y = y
                    let up = y + base.position.y - floorY                 // 바닥에서 그 면까지
                    let sc = r + abs(y) * 0.6 + (up < 0.25 ? 0.4 : 0)       // 가까울수록·처음 면 높이일수록·가구 위일수록
                    if best == nil || sc < best!.1 { best = (c, sc) }
                }
                if let b = best, b.1 < r { break }                         // 더 먼 곳은 더 나을 수 없음
                r += 0.05
            }
            return best?.0
        }
        func settle(_ p0: SIMD3<Float>, _ h: SIMD2<Float>) -> SIMD3<Float> {
            var c = p0
            var top = -Float.greatestFiniteMagnitude
            for a: Float in [-1, 0, 1] { for b: Float in [-1, 0, 1] {
                top = max(top, groundAt(base.convert(position: c + SIMD3<Float>(a * h.x, 0, b * h.y), to: root)))
            } }
            c.y = top - base.position.y
            return c
        }
        // 턴테이블
        let tp0 = find(ttAt0, ttH, within: 0.35) ?? find(ttAt0, ttH, within: 1.6) ?? settle(ttAt0, ttH)
        ttAt0 = tp0
        placed.append((tp0, ttH))
        // 랙 (길이를 줄여 가며)
        var lens: [Float] = [rackIn]
        if !fixedRack { var l = rackIn - 0.1; while l >= 0.36 { lens.append(l); l -= 0.1 } }
        func rackH(_ l: Float) -> SIMD2<Float> { SIMD2<Float>(l / 2 + Self.wallT, Self.rackD / 2) }
        var rk: (SIMD3<Float>, Float)? = nil
        for R: Float in [0.35, 1.6] {
            for l in lens {
                // 줄인 만큼 턴테이블 쪽으로 붙임
                var p0 = rackAt0
                p0.x += (rackIn - l) / 2
                if let c = find(p0, rackH(l), within: R) { rk = (c, l); break }
            }
            if rk != nil { break }
        }
        if let r = rk { rackAt0 = r.0; rackIn = r.1 } else { rackAt0 = settle(rackAt0, rackH(rackIn)) }
        placed.append((rackAt0, rackH(rackIn)))
        // 앰프
        ampAt0 = find(ampAt0, ampH, within: 0.35) ?? find(ampAt0, ampH, within: 1.6) ?? settle(ampAt0, ampH)
    }

    /// 판이 돌며 음악이 나오는 중 (곡을 넘기려 바늘이 들린 동안도 — 블랭키씨가 앉아 감상)
    var musicOn: Bool { onPlatter && (armMode == .track || (armMode == .cue && playOnTouch)) }

    /// 턴테이블 자리 (저장 좌표 xz — 블랭키씨가 바라봄)
    var focusXZ: SIMD2<Float>? {
        guard let e = units.first else { return nil }
        let p = e.position(relativeTo: root)
        return SIMD2<Float>(p.x, p.z)
    }

    /// 기기 바닥 넓이(+pad) 안인지 (저장 좌표 xz) — 바닥에 둔 앰프 등은 가구 블록에 없으므로 블랭키씨가 지나가지 않게
    func occupies(_ q: SIMD2<Float>, pad: Float) -> Bool {
        for (k, e) in units.enumerated() where k < unitHalf.count {
            let h = unitHalf[k]
            let l = e.convert(position: SIMD3<Float>(q.x, e.position(relativeTo: root).y, q.y), from: root)
            if abs(l.x) < h.x + pad && abs(l.z) < h.y + pad { return true }
        }
        return false
    }

    /// 기기 둘레 (저장 좌표 xz, 반지름) — 앉을 자리 고를 때 기기를 둔 가구 윗면은 빼려고
    var footprints: [(SIMD2<Float>, Float)] {
        units.enumerated().compactMap { k, e in
            guard k < unitHalf.count else { return nil }
            let p = e.position(relativeTo: root)
            return (SIMD2<Float>(p.x, p.z), simd_length(unitHalf[k]))
        }
    }

    /// 랙 안쪽 길이 (저장 — 다음에 와도 같은 길이)
    var rackLength: Float { rackIn }

    /// 턴테이블·랙 기준 자리를 base 기준으로
    private func tp(_ v: SIMD3<Float>) -> SIMD3<Float> { tt.convert(position: v, to: base) }
    private func rp(_ v: SIMD3<Float>) -> SIMD3<Float> { rack.convert(position: v, to: base) }

    // MARK: 기기마다 옮기기
    /// 기기 앞 아래 가운데 막대 (창 막대 모양)
    private func addMoveBar(_ k: Int) {
        LPMoveTag.registerComponent()
        let bar = ModelEntity(mesh: .generateBox(width: 0.14, height: 0.012, depth: 0.012, cornerRadius: 0.006),
                              materials: [UnlitMaterial(color: UIColor(white: 0.92, alpha: 1))])
        bar.name = "lpmove"
        bar.position = SIMD3<Float>(0, 0.012, unitHalf[k].y + 0.05)
        bar.components.set(LPMoveTag(unit: k))
        bar.components.set(InputTargetComponent())
        bar.components.set(CollisionComponent(shapes: [.generateBox(size: [0.26, 0.08, 0.08])]))
        bar.components.set(HoverEffectComponent())
        units[k].addChild(bar)
    }

    private func addUnit(_ e: Entity, half: SIMD2<Float>) {
        units.append(e)
        unitHalf.append(half)
    }

    /// 기기가 놓일 면 높이 (base 기준): 그 기기 바닥 넓이 안 가장 높은 가구 윗면 — 없으면 바닥. 가구 속으로 가라앉지 않음
    private func surfaceY(_ k: Int, at c: SIMD3<Float>, rot q: simd_quatf) -> Float {
        let h = unitHalf[k]
        var top = floorY
        for a: Float in [-1, -0.5, 0, 0.5, 1] {
            for b: Float in [-1, 0, 1] {
                let pb = c + q.act(SIMD3<Float>(a * h.x * 0.9, 0, b * h.y * 0.9))
                top = max(top, groundAt(base.convert(position: pb, to: root)))
            }
        }
        return top - base.position.y
    }

    private var moveFrom: (Int, SIMD3<Float>, SIMD3<Float>)?      // (기기, 손 자리, 그때 기기 자리) — base 기준

    /// 옮기는 중 (손 자리·머리, 저장 좌표): 손을 따라 바닥 위를 미끄러지고, 그 자리 가장 높은 면에 바로 앉아 보임, 앞이 나를 향함
    func moveDrag(unit k: Int, to p: SIMD3<Float>, head: SIMD3<Float>) {
        guard k < units.count else { return }
        let e = units[k]
        let pb = base.convert(position: p, from: root)
        if moveFrom?.0 != k { moveFrom = (k, pb, e.position) }
        guard let mf = moveFrom else { return }
        var np = mf.2 + SIMD3<Float>(pb.x - mf.1.x, 0, pb.z - mf.1.z)
        var f = base.convert(position: head, from: root) - np; f.y = 0
        var q = e.orientation
        if simd_length(f) > 0.3 { q = simd_slerp(q, simd_quatf(angle: atan2(f.x, f.z), axis: [0, 1, 0]), 0.25) }
        // 방 밖·벽 속·높은 가구 속으로는 가지 않음 (그 너머로 끌면 마지막 괜찮던 자리에 멈춰 있음 — 사라져 못 찾던 것)
        guard fits(k, at: np, rot: q) else { return }
        np.y = surfaceY(k, at: np, rot: q)
        e.position = np
        e.orientation = q
    }

    /// 그 자리(base 기준)에 기기가 놓일 수 있나: 바닥 넓이 모서리·가운데가 모두 이 방 안 빈 곳, 그 자리 면이 1.3m 아래
    private func fits(_ k: Int, at c: SIMD3<Float>, rot q: simd_quatf) -> Bool {
        let h = unitHalf[k]
        for (a, b) in [(Float(0), Float(0)), (-1, -1), (1, -1), (-1, 1), (1, 1)] {
            let pb = c + q.act(SIMD3<Float>(a * h.x, 0, b * h.y))
            let w = base.convert(position: pb, to: root)
            guard w.x.isFinite, w.z.isFinite, inRoom(w) else { return false }
            if groundAt(w) - floorY > 1.3 { return false }
        }
        return true
    }

    func moveEnd() { if moveFrom != nil { moveFrom = nil; Sfx.play("lp_click", in: base, at: .zero, gain: -26) } }

    /// 기기 자리 저장용 (기기마다 x, 바닥 기준 높이, z, 방향 — 저장 좌표)
    func unitPoses() -> [Float] {
        var a: [Float] = [3, Float(units.count), rackIn]
        for e in units {
            let p = e.convert(position: .zero, to: root)
            let f = e.convert(direction: SIMD3<Float>(0, 0, 1), to: root)
            a += [p.x, p.y - floorY, p.z, atan2(f.x, f.z)]
        }
        return a
    }

    /// 저장한 랙 길이 (형식 3부터)
    static func savedRackLen(_ a: [Float]) -> Float? { a.count >= 3 && a[0] == 3 ? a[2] : nil }

    func applyUnitPoses(_ a: [Float]) {
        guard a.count >= 2, a[0] == 2 || a[0] == 3 else { return }
        let n = Int(a[1])
        let h = a[0] == 3 ? 3 : 2                   // 앞머리 (형식 3: 랙 길이)
        guard n >= 3, a.count == h + n * 4 else { return }
        for (k, e) in units.enumerated() where k < n {
            let i = h + k * 4
            let p0 = e.position, q0 = e.orientation
            guard [a[i], a[i + 1], a[i + 2], a[i + 3]].allSatisfy({ $0.isFinite }) else { continue }
            e.setPosition(SIMD3<Float>(a[i], floorY + a[i + 1], a[i + 2]), relativeTo: root)
            e.setOrientation(simd_quatf(angle: a[i + 3], axis: [0, 1, 0]), relativeTo: root)
            // 방이 바뀌어 그 자리가 이제 벽 속·방 밖이면 처음 자리 그대로
            if !fits(k, at: e.position, rot: e.orientation) { e.position = p0; e.orientation = q0; continue }
            // 가구가 바뀌었을 수 있으니 그 자리 면에 다시 앉힘
            e.position.y = surfaceY(k, at: e.position, rot: e.orientation)
        }
    }

    // MARK: 턴테이블
    private func buildTurntable() {
        tt.position = ttAt0
        base.addChild(tt)
        addUnit(tt, half: SIMD2<Float>(0.225, 0.18))
        let W: Float = 0.45, D: Float = 0.355
        // 받침 발 넷, 몸통 (검은 무광), 위판
        for (sx, sz) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1)] {
            _ = cyl(0.012, 0.028, .solid(SIMD3<Float>(0.1, 0.1, 0.1), 0.7), at: [sx * (W / 2 - 0.045), 0.006, sz * (D / 2 - 0.045)], in: tt)
        }
        box([W, 0.072, D], { .solid(Self.black, $0) }, at: [0, 0.012 + 0.036, 0], in: tt)
        box([W - 0.004, 0.003, D - 0.004], { .metal(SIMD3<Float>(0.16, 0.16, 0.17), 0.45 + 0 * $0) }, at: [0, 0.0855, 0], in: tt)
        let sp = Self.spindle
        // 플래터 (돌아감): 알루미늄 테두리 + 스트로브 점, 고무 매트, 스핀들
        let pl = Entity()
        pl.position = [sp.x, 0.087, sp.z]
        tt.addChild(pl)
        platter = pl
        var rim = LPMesh(), topC = LPMesh()
        rim.rim(r: 0.15, y0: 0, y1: 0.028, seg: 96)
        topC.cap(r: 0.15, y: 0.028, up: true, seg: 96)
        // 테두리 띠의 uv: 둘레 한 바퀴 = 그림 가로
        rim.uv = rim.uv.indices.map { i in SIMD2<Float>(Float(i / 2) / 96, i % 2 == 0 ? 0 : 1) }
        let strobe = LPArt.strobe(look: look)
        model(LPMesh.mesh([rim], "platterRim"), [.img(strobe, SIMD3<Float>(0.85, 0.85, 0.86))], in: pl)
        model(LPMesh.mesh([topC], "platterTop"), [.metal(SIMD3<Float>(0.6, 0.6, 0.62), 0.35)], in: pl, hull: false)
        _ = cyl(0.003, 0.146, .solid(SIMD3<Float>(0.07, 0.07, 0.075), 0.9), at: [0, 0.0295, 0], in: pl)
        _ = cyl(0.02, 0.0036, .metal(SIMD3<Float>(0.85, 0.85, 0.87), 0.15), at: [0, 0.041, 0], in: pl)
        // 톤암 받침 (축 둘레 둥근 받침 + 축 기둥)
        let pv = SIMD3<Float>(sp.x + Self.pivot.x, 0, sp.z + Self.pivot.y)
        _ = cyl(0.008, 0.036, .metal(SIMD3<Float>(0.55, 0.55, 0.57), 0.3), at: [pv.x, 0.091, pv.z], in: tt)
        _ = cyl(0.046, 0.016, .metal(SIMD3<Float>(0.72, 0.72, 0.74), 0.25), at: [pv.x, 0.112, pv.z], in: tt)
        let armY: Float = Self.recY + 0.018                 // 관 가운데 = 판 + 카트리지 높이 (바늘 끝이 판에 닿음)
        let yawE = Entity()
        yawE.position = [pv.x, armY, pv.z]
        tt.addChild(yawE)
        armYaw = yawE
        let pitchE = Entity()
        yawE.addChild(pitchE)
        armPitch = pitchE
        _ = cyl(0.016, 0.019, .metal(SIMD3<Float>(0.3, 0.3, 0.32), 0.35), at: [0, 0, 0], in: pitchE, axis: [0, 0, 1])      // 짐벌 고리
        // 관: 축 뒤 6cm (추) ~ 헤드셸 이음 J. 바늘 = (유효 길이, -1.8cm 아래, 0), 헤드셸은 스핀들 쪽(+z)으로 22° 틀어짐
        let off: Float = 22 * .pi / 180
        let hdir = SIMD3<Float>(cos(off), 0, sin(off))
        let stylus = SIMD3<Float>(Self.effL, 0, 0)
        let J = stylus - hdir * 0.048
        var tube = Solid()
        tube.tube([SIMD3<Float>(-0.035, 0, 0), J * 0.5, J], radius: { _ in 0.0042 }, seg: 12)
        model(tube.mesh("armTube"), [.metal(SIMD3<Float>(0.86, 0.86, 0.88), 0.18)], in: pitchE, hull: false)
        _ = cyl(0.036, 0.017, .metal(SIMD3<Float>(0.42, 0.42, 0.44), 0.3), at: [-0.062, 0, 0], in: pitchE, axis: [1, 0, 0])     // 추
        _ = cyl(0.006, 0.019, .solid(SIMD3<Float>(0.1, 0.1, 0.1), 0.8), at: [-0.078, 0, 0], in: pitchE, axis: [1, 0, 0])
        // 헤드셸 (납작한 판) + 손잡이 + 카트리지 (검은 몸통·바늘대)
        let hs = Entity()
        hs.position = J + hdir * 0.024
        hs.orientation = simd_quatf(angle: -off, axis: [0, 1, 0])
        pitchE.addChild(hs)
        box([0.05, 0.003, 0.018], { .metal(SIMD3<Float>(0.8, 0.8, 0.82) * $0, 0.25) }, at: [0, 0.0, 0], in: hs)
        box([0.004, 0.003, 0.022], { .metal(SIMD3<Float>(0.8, 0.8, 0.82) * $0, 0.25) }, at: [0.016, 0.004, 0.018], in: hs)
        box([0.026, 0.015, 0.016], { .solid(SIMD3<Float>(0.1, 0.1, 0.11), $0) }, at: [0.012, -0.009, 0], in: hs)
        box([0.004, 0.004, 0.003], { .solid(SIMD3<Float>(0.85, 0.2, 0.15), $0) }, at: [0.024, -0.016, 0], in: hs)
        // 받침대 (톤암을 걸쳐 두는 곳) — 쉴 때 관이 닿는 자리
        let restAt = SIMD3<Float>(pv.x, 0, pv.z) + SIMD3<Float>(0, 0, 0.16)
        _ = cyl(armY - 0.006 - 0.087, 0.004, .metal(SIMD3<Float>(0.7, 0.7, 0.72), 0.3), at: [restAt.x, 0.087 + (armY - 0.006 - 0.087) / 2, restAt.z], in: tt)
        box([0.014, 0.006, 0.01], { .solid(SIMD3<Float>(0.12, 0.12, 0.12), $0) }, at: [restAt.x, armY - 0.006, restAt.z], in: tt)
        // 큐 레버 (바늘 올림·내림 — 톤암이 움직일 때 함께 젖혀짐)
        let cl = Entity()
        cl.position = [pv.x + 0.035, 0.092, pv.z + 0.05]
        tt.addChild(cl)
        box([0.006, 0.026, 0.006], { .metal(SIMD3<Float>(0.75, 0.75, 0.77) * $0, 0.3) }, at: [0, 0.013, 0], in: cl)
        cueLever = cl
        // 앞 왼쪽 모서리 (플래터 가장자리에서 3cm 넘게 떨어진 곳): 낮은 시작·정지 단추(누르는 면 가장자리에 켜짐 표시),
        // 그 옆 둥근 33·45 속도 단추 둘. 오른쪽 앞: 속도 미세 조절 홈과 손잡이
        box([0.044, 0.004, 0.026], { .metal(SIMD3<Float>(0.62, 0.62, 0.64) * $0, 0.35) }, at: [-W / 2 + 0.035, 0.088, D / 2 - 0.025], in: tt)
        ledOn = model(MeshResource.generateBox(size: [0.006, 0.0012, 0.0025]), [.glow(SIMD3<Float>(0.04, 0.01, 0.01))],
                      at: [-W / 2 + 0.035 + 0.014, 0.0907, D / 2 - 0.025 + 0.009], in: tt, hull: false)
        for x in [Float(-0.145), -0.125] {
            _ = cyl(0.003, 0.0065, .metal(SIMD3<Float>(0.6, 0.6, 0.62), 0.35), at: [x, 0.0875, D / 2 - 0.013], in: tt)
        }
        box([0.012, 0.002, 0.07], { .solid(SIMD3<Float>(0.02, 0.02, 0.02), $0) }, at: [W / 2 - 0.028, 0.0865, D / 2 - 0.07], in: tt)
        box([0.016, 0.006, 0.01], { .metal(SIMD3<Float>(0.7, 0.7, 0.72) * $0, 0.3) }, at: [W / 2 - 0.028, 0.089, D / 2 - 0.07], in: tt)
        // 스트로브 등: 플래터 왼쪽 앞 아래 작은 원통 집 — 테두리 점을 비추는 쪽(플래터 쪽)만 렌즈, 돌 때만 붉게
        let sa: Float = 2.5                                         // 스핀들에서 본 방향 (왼쪽 앞)
        let sd = SIMD3<Float>(cos(sa), 0, sin(sa))
        let lampAt = SIMD3<Float>(sp.x, 0.093, sp.z) + sd * 0.163
        let housing = cyl(0.012, 0.008, .solid(SIMD3<Float>(0.05, 0.05, 0.05), 0.8), at: lampAt, in: tt)
        _ = housing
        let lens = model(MeshResource.generateCylinder(height: 0.001, radius: 0.004), [.glow(SIMD3<Float>(0.04, 0.01, 0.01))],
                         at: lampAt - sd * 0.0085 + SIMD3<Float>(0, 0.001, 0), in: tt, hull: false)
        lens.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: -sd)
        strobeLight = lens
        // 스트로브 등이 비추는 곳: 판 위가 아니라 플래터 옆면(점 무늬) 한 자리만 붉게 — 돌 때만
        if look != .line, let g = Tex.get("glow", color: look == .color), let mk = Tex.get("glow_a", raw: true) {
            var m = UnlitMaterial(color: .white)
            var tp = MaterialParameters.Texture(g); tp.sampler = Tex.clamp
            m.color = .init(tint: Tex.color(SIMD3<Float>(1, 0.25, 0.12)), texture: tp)
            var mp = MaterialParameters.Texture(mk); mp.sampler = Tex.clamp
            m.blending = .transparent(opacity: .init(scale: 0.55, texture: mp))
            m.writesDepth = false
            let rg = ModelEntity(mesh: .generatePlane(width: 0.07, height: 0.04), materials: [m])
            rg.position = SIMD3<Float>(sp.x, 0.101, sp.z) + sd * 0.1515
            rg.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: sd)
            rg.isEnabled = false
            tt.addChild(rg)
            Sorting.apply(rg, 27)
            sheen = rg
        }
        // 놓을 자리 미리 보기: 자켓을 쥐고 플레이어 위로 오면 플래터 위에 판 모양이 은은히 떠서 '여기서 놓으면 얹힘'을 알림
        let gh = ModelEntity(mesh: .generateCylinder(height: 0.002, radius: 0.151), materials: [mat(.clear(SIMD3<Float>(1, 0.95, 0.85), 0.28))])
        gh.position = SIMD3<Float>(sp.x, Self.recY + 0.002, sp.z)
        gh.isEnabled = false
        tt.addChild(gh)
        ghost = gh
        // 지금 듣는 판 받침 (투명 아크릴): 플레이어 바로 뒤 — 받침 판·기둥·자켓이 얹히는 턱
        let sx = sp.x - 0.02, sz = -D / 2 - 0.014
        let acr: Mat = .clear(SIMD3<Float>(0.85, 0.9, 0.95), 0.22)
        _ = model(MeshResource.generateBox(size: [0.2, 0.006, 0.07]), [acr], at: [sx, 0.003, sz - 0.02], in: tt, hull: false)
        _ = model(MeshResource.generateBox(size: [0.02, Self.standY, 0.006]), [acr], at: [sx, Self.standY / 2, sz - 0.012], in: tt, hull: false)
        _ = model(MeshResource.generateBox(size: [0.26, 0.006, 0.03]), [acr], at: [sx, Self.standY, sz + 0.004], in: tt, hull: false)
        applyArm()
    }

    private func applyArm() {
        armYaw.orientation = simd_quatf(angle: -armPhi, axis: [0, 1, 0])
        armPitch.orientation = simd_quatf(angle: armLift, axis: [0, 0, 1])
        cueLever.orientation = simd_quatf(angle: armLift > 0.03 ? -0.5 : 0, axis: [1, 0, 0])
    }

    /// 바늘이 반지름 r 의 홈에 있을 때 톤암 각 (턴테이블 xz 면에서 (cos, sin) 방향)
    private static func phiFor(_ r: Float) -> Float {
        let P = pivot
        let d = simd_length(P)
        let psi = atan2(-P.y, -P.x)
        let c = (d * d + effL * effL - r * r) / (2 * d * effL)
        return psi - acos(max(-1, min(1, c)))
    }

    // MARK: 랙
    private func buildRack() {
        let rk = Entity()
        rk.position = rackAt0
        base.addChild(rk)
        rack = rk
        let W = rackIn + Self.wallT * 2, H = Self.rackH, D = Self.rackD, T = Self.wallT
        addUnit(rk, half: SIMD2<Float>(W / 2, D / 2))
        let wood: (Float) -> Mat = { .tex("walnut", Self.walnut * 1.25, $0, 0.6) }
        box([W, T, D], wood, at: [0, T / 2, 0], in: rk, tile: 0.6)
        for sx: Float in [-1, 1] { box([T, H, D], wood, at: [sx * (W / 2 - T / 2), H / 2, 0], in: rk, tile: 0.6) }
        box([W - T * 2, H, T], wood, at: [0, H / 2, -D / 2 + T / 2], in: rk, tile: 0.6)
        box([W - T * 2, 0.04, T], wood, at: [0, T + 0.02, D / 2 - T / 2], in: rk, tile: 0.6)       // 앞 턱 (낮게 — 등이 보이게)
        // 앨범이 아직 없을 때 빈 랙 안에 세워 두는 안내 카드 (불러오는 중·권한 없음·비었음)
        let nw = min(rackIn - 0.04, 0.52)                     // 그림(1024×176)과 같은 비율 — 랙이 길어도 글씨가 옆으로 늘어나지 않게
        let nc = model(MeshResource.generatePlane(width: nw, height: nw * 176 / 1024), [.solid([0.1, 0.09, 0.08], 1)],
                       at: [0, T + 0.13, 0], in: rk, hull: false)
        nc.orientation = simd_quatf(angle: -0.12, axis: [1, 0, 0])
        noteCard = nc
        // 등 (보이는 칸 + 양끝 하나씩)
        let n = Int(rackIn / Self.spineT) + 2
        let s = SIMD3<Float>(Self.spineT - 0.0015, Self.sleeveS - 0.003, Self.sleeveS - 0.01)
        var spineF = LPMesh(), rest = LPMesh(), topF = LPMesh()
        spineF.boxFace(.zero, s, axis: 2, sign: 1, tile: 0)
        topF.boxFace(.zero, s, axis: 1, sign: 1, tile: 0)          // 윗면 uv: v = 두께 방향
        for (a, sg) in [(0, Float(1)), (0, -1), (1, -1), (2, -1)] { rest.boxFace(.zero, s, axis: a, sign: sg, tile: 0) }
        // 등 면 uv: 그림은 가로 = 두께(x), 세로 = 높이(y)
        spineF.uv = [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)]
        let mesh = LPMesh.mesh([rest, topF, spineF], "lpSpine")
        topTex = Tex.with(look) { LPArt.jacketTop(look: look) }
        // 등은 손가락으로 직접 닿아야 함 (touch) — 바라보고 집는 탭·끌기는 받지 않음
        for k in 0..<n {
            let e = ModelEntity()
            if let mesh { e.model = ModelComponent(mesh: mesh, materials: [mat(.solid([0.2, 0.2, 0.2], 0.8)), mat(.solid([0.2, 0.2, 0.2], 0.7)), mat(.solid([0.2, 0.2, 0.2], 1))]) }
            e.name = "lpspine-\(k)"
            e.isEnabled = false
            rk.addChild(e)
            pool.append(e)
            poolIdx.append(-1)
            poolMats.append([])
        }
    }

    /// 랙 기준 칸 i 의 가운데 x (넘김 offset 반영)
    private func slotX(_ i: Int) -> Float { -rackIn / 2 + (Float(i) + 0.5) * Self.spineT - offset }

    private var maxOffset: Float { max(0, Float(lib.albums.count) * Self.spineT - rackIn) }

    /// 넘김·고른 앨범에 맞춰 등을 칸에 놓음 (양끝은 옆판에 걸린 만큼만 보이게 잘라 냄)
    private func layoutSpines() {
        let albums = lib.albums
        let first = max(0, Int((offset / Self.spineT).rounded(.down)))
        var made = 0
        for k in pool.indices {
            let i = first + k
            let e = pool[k]
            guard i < albums.count, i != sel || phase == .idle else {
                if e.isEnabled { e.isEnabled = false }
                poolIdx[k] = -1                 // 다시 보일 때 그 칸 앨범 그림을 새로 입힘 (옛 그림이 남아 옆 앨범 이름으로 보이던 것)
                continue
            }
            let cx = slotX(i)
            let x0 = max(-rackIn / 2, cx - Self.spineT / 2), x1 = min(rackIn / 2, cx + Self.spineT / 2)
            guard x1 - x0 > 0.0015 else { if e.isEnabled { e.isEnabled = false }; continue }
            if poolIdx[k] != i || poolMats[k].isEmpty {
                let a = albums[i]
                var tx = spineTex[a.id]
                if tx == nil && made < 3 {
                    tx = Tex.with(look) { LPArt.spine(a, look: look) }
                    spineTex[a.id] = tx
                    made += 1
                }
                let ms: [Mat] = [.solid(a.bg * 0.82, 0.8), topTex != nil ? .img(topTex, (a.bg * 0.7 + 0.12) * tint) : .solid(a.bg * 0.6, 0.7),
                                 tx != nil ? .img(tx, SIMD3<Float>(1, 1, 1) * tint) : .solid(a.bg, 1)]
                if tx != nil || poolIdx[k] != i {
                    poolMats[k] = ms
                    e.model?.materials = Tex.with(look) { ms.map(mat) }
                }
                if tx != nil { poolIdx[k] = i } else { poolIdx[k] = -2 - i }       // 그림이 아직: 다음 화면에 다시
            }
            if !e.isEnabled { e.isEnabled = true }
            // 손가락이 가리킨 앨범은 살짝 솟음 (실제로 판을 고를 때 손끝으로 들어 올려 보듯), 판마다 아주 조금씩 기울고 앞뒤가 달라 책처럼 반듯하지 않게
            let lift: Float = i == hoverSlot ? 0.016 * hoverAmt + liftShow : 0
            let h = UInt32(truncatingIfNeeded: i &* 2654435761)
            let lean = (Float(h % 1000) / 1000 - 0.5) * 0.012
            let dz = (Float((h >> 10) % 1000) / 1000 - 0.5) * 0.006
            e.position = SIMD3<Float>((x0 + x1) / 2, Self.wallT + Self.sleeveS / 2 + 0.0005 + lift, dz)
            e.orientation = simd_quatf(angle: lean, axis: [0, 0, 1])
            e.scale = SIMD3<Float>((x1 - x0) / Self.spineT, 1, 1)
        }
    }

    // MARK: 슬리브·판
    private func buildSleeve() {
        sleeve.name = "lpsleeve"
        sleeve.isEnabled = false
        base.addChild(sleeve)
        let S = Self.sleeveS
        let body = ModelEntity()
        sleeve.addChild(body)
        sleeveBody = body
        _ = S
        coverHost.position = [0, 0, 0.0034]
        sleeve.addChild(coverHost)
        backHost.position = [0, 0, -0.0034]
        backHost.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        sleeve.addChild(backHost)
        disc.isEnabled = false
        base.addChild(disc)
        let dm = ModelEntity()
        disc.addChild(dm)
        discModel = dm
    }

    /// 고른 앨범으로 슬리브·판 그림을 입힘
    private func dress(_ a: LPAlbum) {
        let S = Self.sleeveS
        var front = LPMesh(), back = LPMesh(), edge = LPMesh()
        let s = SIMD3<Float>(S, S, 0.0055)
        front.boxFace(.zero, s, axis: 2, sign: 1, tile: 0)
        back.boxFace(.zero, s, axis: 2, sign: -1, tile: 0)
        back.uv = [SIMD2<Float>(1, 0), SIMD2<Float>(0, 0), SIMD2<Float>(0, 1), SIMD2<Float>(1, 1)]
        for (ax, sg) in [(0, Float(1)), (0, -1), (1, 1), (1, -1)] { edge.boxFace(.zero, s, axis: ax, sign: sg, tile: 0) }
        let backTx = Tex.with(look) { LPArt.back(a, look: look) }
        sleeveMats = [.solid(a.bg, 1), .img(backTx, SIMD3<Float>(1, 1, 1) * tint * 0.9), .solid(a.bg * 0.75, 0.8)]
        if let m = LPMesh.mesh([front, back, edge], "lpSleeve") {
            sleeveBody?.model = ModelComponent(mesh: m, materials: Tex.with(look) { sleeveMats.map(mat) })
            if look == .line, let b = sleeveBody { for c in Array(b.children) where c.name == "inkHull" { c.removeFromParent() }; outline(b, parts: 3) }
        }
        // 판: 위·아래 면 (곡 사이 띠까지 그린 그림) + 옆
        var top = LPMesh(), bot = LPMesh(), side = LPMesh()
        top.cap(r: 0.151, y: 0.001, up: true, seg: 96)
        bot.cap(r: 0.151, y: -0.001, up: false, seg: 96)
        side.rim(r: 0.151, y0: -0.001, y1: 0.001, seg: 96)
        let gaps: [Float] = total > 0 && cum.count > 2 ? cum[1..<(cum.count - 1)].map { Float($0 / total) } : []
        let rec = Tex.with(look) { LPArt.record(a, gaps: Array(gaps.prefix(40)), look: look) }
        discMats = [.img(rec, SIMD3<Float>(1, 1, 1) * tint), .img(rec, SIMD3<Float>(1, 1, 1) * tint * 0.8), .solid(SIMD3<Float>(0.05, 0.05, 0.05), 0.8)]
        if let m = LPMesh.mesh([top, bot, side], "lpDisc") {
            discModel?.model = ModelComponent(mesh: m, materials: Tex.with(look) { discMats.map(mat) })
        }
    }

    // 자리 (base 기준 — 랙·턴테이블은 따로 옮겨졌을 수 있으므로 그 기기 기준으로 잼)
    private func slotPose(_ i: Int) -> Transform {
        var tr = Transform()
        tr.translation = rp(SIMD3<Float>(slotX(i), Self.wallT + Self.sleeveS / 2 + 0.001, 0))
        tr.rotation = rack.orientation * simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        return tr
    }

    /// 뒤집었으면 세운 축으로 반 바퀴 (뒷면 곡 목록이 나를 봄)
    private func flipRot(_ q: simd_quatf) -> simd_quatf { flipped ? q * simd_quatf(angle: .pi, axis: [0, 1, 0]) : q }

    private func presentPose(_ headB: SIMD3<Float>) -> Transform {
        let i = sel ?? 0
        var p = rp(SIMD3<Float>(max(-rackIn / 2 + 0.16, min(rackIn / 2 - 0.16, slotX(i))), 0.62, Self.rackD / 2 + 0.1))
        p.y += 0.004 * sin(t * 1.3)
        var to = headB - p
        to.y *= 0.6
        let yaw = atan2(to.x, to.z)
        let pitch = atan2(to.y, max(0.05, simd_length(SIMD2<Float>(to.x, to.z))))
        var tr = Transform()
        tr.translation = p
        tr.rotation = flipRot(simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: -max(-0.5, min(0.5, pitch)), axis: [1, 0, 0]))
        return tr
    }

    /// 재생 중 앨범 자켓: 플레이어 바로 뒤 투명 받침에 세워 플레이어 위로 보이게 (톤암 추 왼쪽)
    private func standPose() -> Transform {
        var tr = Transform()
        tr.translation = tp(SIMD3<Float>(Self.spindle.x - 0.02, Self.standY + Self.sleeveS / 2 + 0.004, -0.1775 - 0.014))
        tr.rotation = flipRot(tt.orientation * simd_quatf(angle: -0.1, axis: [1, 0, 0]))
        return tr
    }
    private static let standY: Float = 0.15

    /// 판을 넣고 빼는 자켓 자리: 플레이어 왼쪽 위에 곧게 세워 표지가 앞(나)을 봄 — 열린 쪽(오른쪽)으로 판이 지름만큼 나오면
    /// 판 가운데가 스핀들 바로 위 (판 위 40cm)
    private func workPose() -> Transform {
        var tr = Transform()
        tr.translation = tp(SIMD3<Float>(Self.spindle.x - Self.slideOut, Self.recY + 0.40, Self.spindle.z))
        tr.rotation = tt.orientation
        return tr
    }
    private static let slideOut: Float = 0.318                  // 판이 자켓에서 다 빠져나오는 거리 (지름 + 1cm)

    /// 판 자리: 자켓 안 (같은 면), out 이면 열린 쪽으로 다 빠져나옴
    private func discIn(_ j: Transform, out: Bool = false) -> Transform {
        var tr = j
        tr.rotation = j.rotation * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        if out { tr.translation = j.translation + j.rotation.act(SIMD3<Float>(Self.slideOut, 0, 0)) }
        return tr
    }

    /// 판이 놓이는 자리 (base 기준, 스핀들 위)
    private var spindleB: SIMD3<Float> { tp(SIMD3<Float>(Self.spindle.x, Self.recY - 0.001, Self.spindle.z)) }
    private func seatPose(lift: Float) -> Transform {
        var tr = Transform()
        tr.translation = spindleB + SIMD3<Float>(0, lift, 0)
        tr.rotation = tt.orientation
        return tr
    }

    // MARK: 손가락으로 랙 만지기
    /// 등에 손가락이 닿은 채 (한 손씩): 시작 때, 시작 자리 x(다듬은), 그때 넘김, 옆으로 쓸었는지, 빠르기 재기, 닿을 때 가리킨 앨범
    private struct Touch { var t0: Float; var x0: Float; var off0: Float; var moved: Bool; var trail: [(Float, Float)]; var slot: Int }
    private var touches: [Int: Touch] = [:]
    private var tipX: [Int: Float] = [:]                    // 손마다 다듬은 손가락 x (손 추적 떨림을 걸러 냄)
    private var hoverSlot: Int?                             // 손가락이 가리키는 앨범 (그 등이 살짝 솟음)
    private var hoverAmt: Float = 0
    private var hoverSince: Float = 0
    private var shownLift: Float = -1
    /// 들어 올려 꺼내기 (손마다): 솟은 등 윗머리에 손가락을 댄 그때의 앨범·x·y·시각
    private struct Lift { var slot: Int; var x0: Float; var y0: Float; var t0: Float }
    private var lifts: [Int: Lift] = [:]
    private var tipY: [Int: Float] = [:]
    private var liftShow: Float = 0                         // 손가락을 따라 더 솟은 만큼 (꺼내기 전)
    private var liftCool: Float = 0

    /// 검지 끝 (두 손, 저장 좌표 — 손을 쥐고 있으면 nil).
    /// - 등 앞 5cm 안으로 가져가면 가리킨 앨범이 1.6cm 솟음 (칸 경계를 6mm 넘게 벗어나야 옆 앨범으로 — 떨림에 왔다갔다 하지 않게)
    /// - 등을 누르듯 닿은 채(앞면 4mm 안, 떼는 건 2.2cm 밖으로) 옆으로 2.5cm 넘게 쓸면 넘기기 (손가락과 1:1), 그 전엔 넘기지 않음
    /// - 쓸지 않고 1초 안에 떼면 그 앨범을 꺼냄
    /// - 솟은 앨범 윗머리(위아래 5cm·1.5cm 안)에 손가락을 0.25초 넘게 둔 뒤, 옆으로 1.8cm 안 벗어나고 1.5초 안에 6cm 넘게 위로 올리면 꺼냄
    ///   (올리는 동안 그 앨범이 손가락을 따라 조금 더 솟음) — 실제로 판을 손끝으로 들어 올려 꺼내듯
    func touch(_ tips: [SIMD3<Float>?]) {
        let front = (Self.sleeveS - 0.01) / 2
        var near: Float? = nil
        var show: Float = 0
        for k in tips.indices {
            guard let tp = tips[k], phase != .setting, phase != .ejecting else { endTouch(k); tipX[k] = nil; tipY[k] = nil; lifts[k] = nil; continue }
            let p = rack.convert(position: tp, from: root)
            let x = tipX[k].map { $0 + (p.x - $0) * 0.45 } ?? p.x
            tipX[k] = x
            let y = tipY[k].map { $0 + (p.y - $0) * 0.45 } ?? p.y
            tipY[k] = y
            // 들어 올려 꺼내기
            let top = Self.wallT + Self.sleeveS + 0.016                  // 솟은 등 윗머리
            let zIn = p.z > -Self.rackD / 2 - 0.02 && p.z < front + 0.07
            if let g = lifts[k] {
                let rise = y - g.y0
                if abs(x - g.x0) > 0.018 || !zIn || t - g.t0 > 1.5 || rise < -0.03 || dragging || g.slot != hoverSlot {
                    lifts[k] = nil
                } else if rise > 0.06 {
                    lifts = [:]
                    touches = [:]                                       // 닿아 있던 손가락을 떼도 탭으로 또 고르지 않게
                    dragging = false
                    liftShow = 0
                    liftCool = t + 0.8
                    pick(g.slot)
                    continue
                } else {
                    show = max(show, rise)
                }
            } else if let h = hoverSlot, h != sel, hoverAmt > 0.95, t - hoverSince > 0.25, t > liftCool, !dragging, zIn,
                      abs(x - slotX(h)) < Self.spineT / 2 + 0.008, y > top - 0.05, y < top + 0.015 {
                lifts[k] = Lift(slot: h, x0: x, y0: y, t0: t)
            }
            let inX = abs(x) < rackIn / 2 + 0.01, inY = p.y > Self.wallT && p.y < Self.wallT + Self.sleeveS + 0.03
            if inX && inY && p.z < front + 0.05 && p.z > front - 0.08 { near = x }
            let was = touches[k] != nil
            let contact = inX && inY && p.z > -Self.rackD / 2 && p.z < front + (was ? 0.022 : 0.004)
            guard contact else { endTouch(k); continue }
            if var c = touches[k] {
                if !c.moved && abs(x - c.x0) > 0.025 { c.moved = true; c.x0 = x; c.off0 = offset; hoverSlot = nil }
                if c.moved {
                    offset = max(-0.02, min(maxOffset + 0.02, c.off0 - (x - c.x0)))
                    layoutSpines()
                }
                c.trail.append((t, offset))
                while let f = c.trail.first, t - f.0 > 0.12 { c.trail.removeFirst() }
                touches[k] = c
            } else {
                let slot = hoverSlot ?? slotAt(x)
                touches[k] = Touch(t0: t, x0: x, off0: offset, moved: false, trail: [(t, offset)], slot: slot)
                vel = 0
            }
        }
        dragging = touches.values.contains { $0.moved }
        liftShow = min(0.045, max(0, show) * 0.7)
        // 가리킨 앨범 (넘기는 중엔 없음)
        var hs = hoverSlot
        if dragging || near == nil {
            hs = nil
        } else if let x = near {
            let cur = slotAt(x)
            if let h = hs {
                let cx = slotX(h)
                if abs(x - cx) > Self.spineT / 2 + 0.006 { hs = cur }     // 칸 경계를 6mm 넘게 벗어나야 바꿈 (손 떨림에 왔다갔다 하지 않게)
            } else {
                hs = cur
            }
        }
        if let g = lifts.values.first, !dragging { hs = g.slot }          // 들어 올리는 중엔 손가락이 등 위로 벗어나도 그 앨범
        if hs != hoverSlot { hoverSlot = hs; hoverAmt = 0; hoverSince = t }
    }

    private func slotAt(_ x: Float) -> Int { Int(((x + rackIn / 2 + offset) / Self.spineT).rounded(.down)) }

    private func endTouch(_ k: Int) {
        guard let c = touches.removeValue(forKey: k) else { return }
        if c.moved {
            if let a = c.trail.first, let b = c.trail.last, b.0 - a.0 > 0.03 { vel = max(-0.8, min(0.8, (b.1 - a.1) / (b.0 - a.0))) }
        } else if t - c.t0 < 1.0 {
            pick(c.slot)
        }
        dragging = touches.values.contains { $0.moved }
    }

    /// 앨범 i 를 고름: 떠 있던 것은 꽂고 이것을 꺼냄, 같은 것이면 다시 꽂음
    private func pick(_ i: Int) {
        guard i >= 0, i < lib.albums.count else { return }
        if onPlatter || phase == .setting || phase == .ejecting { note = "먼저 재생 막대의 꺼내기를 눌러 주세요"; return }
        if phase == .popping || phase == .returning || phase == .held { return }
        if let s = sel, s == i { putBack(); return }
        if sel != nil { putBack(then: { [weak self] in self?.pop(i) }); return }
        pop(i)
    }

    /// 뒤집기 (표지 ↔ 곡 목록) — 떠 있을 때·받침에 섰을 때
    var canFlip: Bool { (phase == .presented || (phase == .ready && onPlatter)) && !sleeveMove.busy }
    func flip() {
        guard canFlip else { return }
        flipped.toggle()
        Sfx.play("lp_sleeve", in: base, at: sleeve.position, gain: -26, speed: 1.3)
    }

    /// 지금 재생 중인 곡 (곡 목록 표시용, 없으면 nil)
    var nowTrack: Int? { onPlatter && (armMode == .track || armMode == .hover || armMode == .cue) && !tracks.isEmpty ? trackIdx : nil }
    var trackList: [(String, Double)] { tracks.enumerated().map { ($0.element.title, $0.offset < durs.count ? durs[$0.offset] : 0) } }

    /// 랙에서 꺼냄: 처음 몇 cm 는 이웃 판에 끼어 천천히, 그다음 쭉 뽑아 올려 표지를 나에게
    private func pop(_ i: Int) {
        guard i < lib.albums.count else { return }
        let a = lib.albums[i]
        sel = i
        album = a
        flipped = false
        tracks = []; durs = []; cum = []; total = 0; trackIdx = 0; pos = 0; ended = false; queued = false; tracksDone = false
        dress(a)
        loadTracks(a)
        sleeve.transform = slotPose(i)
        sleeve.isEnabled = true
        phase = .popping
        layoutSpines()
        var nudge = slotPose(i)
        nudge.translation.y += 0.035
        nudge.translation.z += 0.004
        var up = slotPose(i)
        up.translation.y += Self.sleeveS + 0.03
        Sfx.play("lp_sleeve", in: base, at: up.translation, gain: -14)
        sleeveMove.go([
            .init(to: nudge, dur: 0.4),
            .init(to: up, dur: 0.45),
            .init(to: presentPose(lastHead), dur: 0.65, done: { [weak self] in self?.phase = .presented }),
        ])
    }

    /// 랙 제자리에 꽂음: 칸 위로 가서 세로로 맞추고, 내려가다 마지막 몇 cm 는 이웃 판 사이로 천천히
    private func putBack(then: (() -> Void)? = nil) {
        guard let i = sel else { then?(); return }
        phase = .returning
        flipped = false
        sleeveMove.cancel()
        var above = slotPose(i)
        above.translation.y += Self.sleeveS + 0.04
        var near = slotPose(i)
        near.translation.y += 0.04
        Sfx.play("lp_sleeve", in: base, at: above.translation, gain: -16)
        sleeveMove.go([
            .init(to: above, dur: 0.6, arc: 0.05),
            .init(to: near, dur: 0.35),
            .init(to: slotPose(i), dur: 0.45, done: { [weak self] in
                guard let self else { return }
                self.sleeve.isEnabled = false
                self.sel = nil
                self.album = nil
                self.phase = .idle
                self.layoutSpines()
                then?()
            }),
        ])
    }

    /// 손에 쥔 슬리브 (base 기준 자리) — 쥐고 있는 동안 매 화면
    func hold(_ tr: Transform) {
        guard sleeveGrabbable else { return }
        if phase != .held { sleeveMove.cancel(); heldTrail = [] }
        phase = .held
        flipped = false
        sleeve.transform = Transform(scale: SIMD3<Float>(1, 1, 1), rotation: tr.rotation, translation: tr.translation)
        heldTrail.append((t, tr.translation))
        while let f = heldTrail.first, t - f.0 > 0.15 { heldTrail.removeFirst() }
        // 플래터 바로 위(4cm 안)로 내려 놓으면 손을 놓지 않아도 얹힘
        let d = sleeve.position - spindleB
        if simd_length(SIMD2<Float>(d.x, d.z)) < 0.11 && d.y < 0.05 && d.y > -0.03 { setOnPlayer() }
    }

    /// 손을 폄 (vel: base 기준 빠르기). 플레이어 위면 얹음, 랙 위면 제자리에 꽂음, 아니면 떨어짐
    func release(vel: SIMD3<Float>, spin: SIMD3<Float>) {
        guard phase == .held else { return }
        if overPlayer { setOnPlayer(); return }
        let r = rack.convert(position: sleeve.position, from: base)
        if abs(r.x) < rackIn / 2 + 0.05 && abs(r.z) < Self.rackD / 2 + 0.12 && r.y > Self.rackH - 0.05 && r.y < Self.rackH + 0.45 { putBack(); return }
        fallV = simd_length(vel) > 6 ? simd_normalize(vel) * 6 : vel
        fallW = simd_length(spin) > 12 ? simd_normalize(spin) * 12 : spin
        phase = .falling
    }

    /// 쥔 손을 놓게 해야 하는지 (플레이어에 얹혀 손에서 떠남)
    var heldReleased: Bool { phase != .held }

    /// 판을 플레이어에: 자켓을 플레이어 왼쪽 위에 세워 들면 → 판이 열린 쪽으로 곧게 미끄러져 나와(판 가운데가 스핀들 위) →
    /// 그 자리에서 눕혀지며 내려와 → 구멍을 스핀들에 맞춰 마지막 1.5cm 를 살며시 내려앉음 → 자켓은 플레이어 뒤 받침으로
    private func setOnPlayer() {
        guard album != nil else { return }
        phase = .setting
        flipped = false
        sleeveMove.cancel()
        let w = workPose()
        sleeveMove.go([.init(to: w, dur: 0.5, arc: 0.03, done: { [weak self] in self?.slideOutDisc(w) })])
        prepareQueue()
    }

    private func slideOutDisc(_ w: Transform) {
        disc.transform = discIn(w)
        disc.isEnabled = true
        var flat = seatPose(lift: 0.015)
        flat.rotation = tt.orientation
        Sfx.play("lp_slide", in: base, at: w.translation, gain: -16)
        discMove.go([
            .init(to: discIn(w, out: true), dur: 0.55),
            .init(to: flat, dur: 0.6),
            .init(to: seatPose(lift: 0), dur: 0.3, done: { [weak self] in self?.landed() }),
        ])
    }

    private func landed() {
        // 플래터에 붙임 (함께 돎)
        disc.removeFromParent()
        platter.addChild(disc)
        disc.transform = Transform(scale: SIMD3<Float>(1, 1, 1), rotation: simd_quatf(angle: 0, axis: [0, 1, 0]),
                                   translation: SIMD3<Float>(0, Self.recY - 0.087 - 0.001, 0))
        onPlatter = true
        Sfx.play("lp_click", in: base, at: spindleB, gain: -20)
        sleeveMove.go([.init(to: standPose(), dur: 0.6, arc: 0.03, done: { [weak self] in self?.phase = .ready })])
    }

    // MARK: 재생 버튼
    func play() {
        guard recordSet, !tracks.isEmpty || album != nil else { return }
        guard armMode == .rest || armMode == .hover || armMode == .ret else { return }
        if ended {
            ended = false
            trackIdx = 0
            pos = 0
            queued = false
            prepareQueue()
        }
        Sfx.play("lp_click", in: base, at: tp(SIMD3<Float>(-0.18, 0.1, 0.15)), gain: -18)
        cueTo(radius(), play: true)
    }

    func stop() {
        guard recordSet else { return }
        if armMode == .track || armMode == .cue || armMode == .hover {
            if armMode == .track { player.pause(); syncPos() }
            Sfx.play("lp_click", in: base, at: tp(SIMD3<Float>(-0.18, 0.1, 0.15)), gain: -18)
            armMode = .ret
            armStep = 0
        }
    }

    func next() {
        guard recordSet, trackIdx + 1 < max(1, tracks.count) else { return }
        jump(trackIdx + 1)
    }

    func prev() {
        guard recordSet else { return }
        if pos > 3 || trackIdx == 0 { jump(trackIdx, restart: true) } else { jump(trackIdx - 1) }
    }

    private func jump(_ i: Int, restart: Bool = false) {
        let moving = armMode == .track || armMode == .cue || armMode == .hover
        if armMode == .track { player.pause() }
        let from = trackIdx
        trackIdx = i
        pos = 0
        ended = false
        Task { [weak self] in
            guard let self else { return }
            if restart || i == from {
                self.player.playbackTime = 0
            } else if i == from + 1 {
                try? await self.player.skipToNextEntry()
            } else if i == from - 1 {
                try? await self.player.skipToPreviousEntry()
                self.player.playbackTime = 0
            }
        }
        if moving { cueTo(radius(), play: true) }
    }

    func eject() {
        guard onPlatter, phase == .ready else { return }
        phase = .ejecting
        if armMode == .track { player.pause() }
        if armMode != .rest { armMode = .ret; armStep = 0 }
        ejectWait = true
    }
    private var ejectWait = false

    /// 꺼내기 이어서: 바늘이 제자리, 플래터가 멈추면 → 판을 스핀들에서 곧게 들어 올리고(자켓은 플레이어 왼쪽 위로) →
    /// 판을 세우며 자켓 열린 쪽 앞으로 → 자켓 안으로 곧게 밀어 넣음 → 자켓을 랙 제자리 위에서 세로로 맞춰 천천히 꽂음
    private func ejectStep() {
        guard ejectWait, armMode == .rest, spin < 0.05, sel != nil else { return }
        ejectWait = false
        onPlatter = false
        flipped = false
        // 판을 base 로 (지금 보이는 자리 그대로)
        let W = disc.transformMatrix(relativeTo: base)
        disc.removeFromParent()
        base.addChild(disc)
        disc.transform = Transform(matrix: W)
        var lift = disc.transform
        lift.translation.y += 0.03                                 // 스핀들(2cm)을 다 빠져나오게 곧게 위로
        let w = workPose()
        Sfx.play("lp_click", in: base, at: spindleB, gain: -24)
        sleeveMove.go([.init(to: w, dur: 0.55, arc: 0.03)])
        discMove.go([
            .init(to: lift, dur: 0.3),
            .init(to: discIn(w, out: true), dur: 0.6),
            .init(to: discIn(w), dur: 0.5, done: { [weak self] in
                guard let self else { return }
                self.disc.isEnabled = false                         // 자켓 안
                self.ejectReturn()
            }),
        ])
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.9))
            guard let self, self.phase == .ejecting else { return }
            Sfx.play("lp_slide", in: self.base, at: w.translation, gain: -16)
        }
    }

    private func ejectReturn() {
        guard let i = sel else { return }
        var above = slotPose(i)
        above.translation.y += Self.sleeveS + 0.04
        var near = slotPose(i)
        near.translation.y += 0.04
        sleeveMove.go([
            .init(to: above, dur: 0.6, arc: 0.05),
            .init(to: near, dur: 0.3),
            .init(to: slotPose(i), dur: 0.4, done: { [weak self] in
                guard let self else { return }
                self.sleeve.isEnabled = false
                self.sel = nil
                self.album = nil
                self.tracks = []
                self.phase = .idle
                self.queued = false
                self.player.stop()
                self.layoutSpines()
            }),
        ])
        Sfx.play("lp_sleeve", in: base, at: sleeve.position, gain: -16)
    }

    // MARK: 곡
    private func loadTracks(_ a: LPAlbum) {
        let id = a.id
        Task { [weak self] in
            let full = try? await a.album.with([.tracks])
            guard let self, self.album?.id == id else { return }
            let ts = full?.tracks.map { Array($0) } ?? []
            self.tracks = ts
            self.durs = ts.map { max(1, $0.duration ?? 210) }
            var c: [Double] = [0]
            for d in self.durs { c.append((c.last ?? 0) + d) }
            self.cum = c
            self.total = c.last ?? 0
            self.tracksDone = true
            if ts.isEmpty { self.note = "이 앨범의 곡을 읽지 못했어요" }
            // 홈 그림에 곡 사이 띠를 넣어 다시 입힘
            if self.phase != .idle { self.dress(a) }
            if self.phase == .setting || self.phase == .ready { self.prepareQueue() }
        }
    }

    private func prepareQueue() {
        guard !queued else { return }
        if tracks.isEmpty {
            // 곡 목록을 읽지 못한 앨범: 앨범 통째로 (바늘은 첫 홈 자리에 머묾)
            guard tracksDone, let a = album else { return }
            queued = true
            player.queue = ApplicationMusicPlayer.Queue(for: [a.album])
        } else {
            queued = true
            let ts = tracks
            let start = min(trackIdx, ts.count - 1)
            player.queue = ApplicationMusicPlayer.Queue(for: ts, startingAt: ts[start])
        }
        Task { [weak self] in
            do { try await self?.player.prepareToPlay() } catch { self?.note = "Apple Music 에서 이 앨범을 재생할 수 없어요" }
        }
    }

    /// 지금 자리(곡·시간)의 홈 반지름
    private func radius() -> Float {
        guard total > 0, trackIdx < durs.count else { return Self.rLead }
        let p = (cum[trackIdx] + min(pos, durs[trackIdx])) / total
        return Self.rLead - (Self.rLead - Self.rEnd) * Float(max(0, min(1, p)))
    }

    private func cueTo(_ r: Float, play: Bool) {
        armR = r
        playOnTouch = play
        armMode = .cue
        armStep = 0
    }

    private func syncPos() {
        let pt = player.playbackTime
        if pt.isFinite, pt >= 0 { pos = pt }
    }

    /// 바늘이 판에 닿음
    private func touchdown() {
        Sfx.play("lp_drop", in: base, at: spindleB + SIMD3<Float>(0.1, 0.02, 0.05), gain: -11)
        startCrackle()
        if playOnTouch {
            if !queued { prepareQueue() }
            Task { [weak self] in try? await self?.player.play() }
            notPlayingFor = -2                     // 재생이 시작되기까지 잠깐 기다림
            bpm = Float.random(in: 84...126)
        }
    }

    private func startCrackle() {
        guard crackle == nil, let u = Bundle.main.url(forResource: "lp_crackle", withExtension: "wav", subdirectory: "sfx"),
              let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: .init(loadingStrategy: .preload, shouldLoop: true)) else { return }
        let e = Entity()
        var sa = SpatialAudioComponent()
        sa.gain = -27
        sa.distanceAttenuation = .rolloff(factor: 1.5)
        e.components.set(sa)
        e.position = spindleB + SIMD3<Float>(0.05, 0.02, 0)
        base.addChild(e)
        let c = e.playAudio(r)
        c.gain = -40
        c.fade(to: 0, duration: 0.6)
        crackle = c
        crackleE = e
    }

    private func stopCrackle() {
        guard let c = crackle else { return }
        c.fade(to: -50, duration: 0.3)
        let e = crackleE
        crackle = nil
        crackleE = nil
        Task { try? await Task.sleep(for: .seconds(0.5)); e?.removeFromParent() }
    }

    // MARK: 매 화면
    private var lastHead = SIMD3<Float>(0, 1.5, 1)

    /// here: 내가 이 방에 있음, head: 머리 (저장 좌표)
    func tick(_ dt: Float, here: Bool, head: SIMD3<Float>) {
        t += dt
        lastHead = base.convert(position: head, from: root)
        // 앱을 켤 때 뒤에서 읽어 둔 새 목록은 앨범을 꺼내지 않고 가만있을 때만 바꿔 끼움
        // 판이 플레이어에 얹혀 있는 동안(ready)도: 새 목록에 그 앨범이 있으면 바꿔 끼우고 새 번호로 다시 가리킴
        // (0.5.84 까지는 랙이 완전히 빈손일 때만이라, 판을 걸어 둔 채면 새 목록이 끝내 안 들어왔음)
        if touches.isEmpty && !dragging {
            if phase == .idle && sel == nil { _ = lib.takeFresh() }
            else if phase == .ready, let a = album, lib.takeFresh(keep: a.id) { sel = lib.albums.firstIndex(where: { $0.id == a.id }) }
        }
        if libVersion != lib.version {
            libVersion = lib.version
            offset = min(offset, maxOffset)
            hoverSlot = nil; lifts = [:]
            for k in poolIdx.indices { poolIdx[k] = -1 }         // 칸 번호로 기억한 등 그림은 목록이 바뀌면 다른 앨범 — 다시 입힘
            layoutSpines()
        }
        // 방 밖으로 나가면 (방음된 방: 문을 나서면 소리가 끊김) 바늘을 들어 멈춤
        if !here && (armMode == .track || armMode == .cue) { stop() }
        tickRack(dt)
        tickNote()
        sleeveMove.tick(dt)
        discMove.tick(dt)
        switch phase {
        case .presented, .ready:
            // 떠 있을 땐 나를 향해, 받침에 섰을 땐 그 자리 — 뒤집으면 반 바퀴 돌아 뒷면
            if !sleeveMove.busy && (phase == .presented || onPlatter) {
                let g = phase == .presented ? presentPose(lastHead) : standPose()
                let k = min(1, dt * 4)
                sleeve.position += (g.translation - sleeve.position) * k
                sleeve.orientation = simd_slerp(sleeve.orientation, g.rotation, k)
            }
        case .falling:
            tickFall(dt)
        default: break
        }
        tickArm(dt)
        tickMusic(dt)
        ejectStep()
        // 플래터: 바늘이 판 위에 있거나 가는 중이면 33⅓, 아니면 멈춤 (빨리 붙고 천천히 섬)
        let motor = onPlatter && armMode != .rest
        if motor { spin = min(Self.rpm, spin + Self.rpm / 1.1 * dt) } else { spin = max(0, spin - Self.rpm / 1.6 * dt) }
        platterAngle -= spin * dt                      // 위에서 보아 시계 방향
        if platterAngle < -2 * .pi { platterAngle += 2 * .pi }
        platter.orientation = simd_quatf(angle: platterAngle, axis: [0, 1, 0])
        let on = motor || spin > 0.2
        if motor != motorWas {
            motorWas = motor
            Sfx.play(motor ? "lp_motor_on" : "lp_motor_off", in: base, at: spindleB + SIMD3<Float>(0, -0.02, 0), gain: motor ? -15 : -17)
        }
        // 재생 중 가끔 먼지 '톡' (판마다 다른 자리, 1분에 열 번 남짓)
        if armMode == .track && spin > Self.rpm * 0.9 && Float.random(in: 0..<1) < dt * 0.17 {
            Sfx.play("lp_pop\(Int.random(in: 1...3))", in: base, at: spindleB + SIMD3<Float>(0.08, 0.02, 0.04), gain: Double.random(in: -30 ... -22))
        }
        if let l = ledOn { l.isEnabled = true; setGlow(l, on ? SIMD3<Float>(1.0, 0.3, 0.12) : SIMD3<Float>(0.04, 0.01, 0.01)) }
        if let l = strobeLight { setGlow(l, on ? SIMD3<Float>(1.0, 0.18, 0.08) : SIMD3<Float>(0.04, 0.01, 0.01)) }
        if let g = sheen, g.isEnabled != on { g.isEnabled = on }
        // 놓을 자리 미리 보기 (자켓을 쥐고 플레이어 위 — 놓으면 얹히는 곳)
        if let g = ghost {
            let show = phase == .held && overPlayer
            if g.isEnabled != show { g.isEnabled = show; if show { Sfx.play("lp_click", in: base, at: spindleB, gain: -30, speed: 1.4) } }
            if show { g.scale = SIMD3<Float>(repeating: 1 + 0.015 * sin(t * 6)) }
        }
        tickSpeakers(dt)
        // 밝기: 재생 중이면 더 어둡게 (천천히 — 2초 남짓)
        // 판을 플레이어에 얹는 순간 어둡게, 꺼내면 다시 밝게 (재생·정지와는 상관없이)
        let want = (onPlatter || phase == .setting) && !(phase == .ejecting && !onPlatter) ? Self.dimPlay : Self.dimIdle
        level += (want - level) * min(1, dt * 1.4)
        if abs(level - want) < 0.003 { level = want }
        relight()
    }

    private var glowState: [ObjectIdentifier: SIMD3<Float>] = [:]
    private func setGlow(_ e: ModelEntity, _ c: SIMD3<Float>) {
        let id = ObjectIdentifier(e)
        guard glowState[id] != c else { return }
        glowState[id] = c
        if let i = lit.firstIndex(where: { $0.0 === e }) { lit[i].1 = [.glow(c)] }
        e.model?.materials = Tex.with(look) { [mat(.glow(c))] }
    }

    private func tickRack(_ dt: Float) {
        let ha = hoverSlot == nil ? 0 : min(1, hoverAmt + dt * 6)
        hoverAmt = ha
        let lift = hoverSlot == nil ? 0 : ha + liftShow * 20
        if abs(lift - shownLift) > 0.01 { shownLift = lift; layoutSpines() }
        guard !dragging else { return }
        if abs(vel) > 0.001 {
            offset += vel * dt
            vel *= exp(-dt * 5)
            if offset < 0 { offset = 0; vel = 0 }
            if offset > maxOffset { offset = maxOffset; vel = 0 }
            layoutSpines()
        } else {
            // 칸에 맞춰 멈춤
            let snap = (offset / Self.spineT).rounded() * Self.spineT
            let target = max(0, min(maxOffset, snap))
            if abs(target - offset) > 0.0003 {
                offset += (target - offset) * min(1, dt * 8)
                layoutSpines()
            } else if pool.contains(where: { $0.isEnabled }) == false && !lib.albums.isEmpty {
                layoutSpines()
            } else if poolIdx.contains(where: { $0 <= -2 }) {
                layoutSpines()                         // 아직 그림이 없는 등
            }
        }
    }

    /// 떨어지는 슬리브: 종이라 공기에 크게 늦춰지고, 닿으면 표지가 위로 눕혀짐
    private func tickFall(_ dt: Float) {
        fallV.y -= 9.8 * dt
        fallV *= exp(-dt * 2.4)
        fallW *= exp(-dt * 3)
        var p = sleeve.position + fallV * dt
        let w = simd_length(fallW)
        if w > 1e-4 { sleeve.orientation = simd_normalize(simd_quatf(angle: w * dt, axis: fallW / w) * sleeve.orientation) }
        let g = groundB(p)
        if p.y - 0.004 <= g {
            p.y = g + 0.004
            // 눕힌 방향 (지금 가로축은 그대로)
            var ax = sleeve.orientation.act(SIMD3<Float>(1, 0, 0)); ax.y = 0
            ax = simd_length(ax) > 0.01 ? simd_normalize(ax) : SIMD3<Float>(1, 0, 0)
            let z = SIMD3<Float>(0, 1, 0)
            let y = simd_cross(z, ax)
            var flat = Transform()
            flat.translation = p
            flat.rotation = simd_quatf(simd_float3x3(columns: (ax, y, z)))
            sleeve.position = p
            phase = .resting
            sleeveMove.go([.init(to: flat, dur: 0.25)])
            let d = p - spindleB
            if simd_length(SIMD2<Float>(d.x, d.z)) < 0.16 { setOnPlayer() }
            return
        }
        sleeve.position = p
    }

    /// base 기준 아래 면 높이 (랙·턴테이블 위, 가구 윗면, 바닥)
    private func groundB(_ p: SIMD3<Float>) -> Float {
        let r = rack.convert(position: p, from: base)
        if abs(r.x) < rackIn / 2 + 0.02, abs(r.z) < Self.rackD / 2 { return rack.position.y + Self.rackH }
        let tq = tt.convert(position: p, from: base)
        if abs(tq.x) < 0.225, abs(tq.z) < 0.18 { return tt.position.y + (onPlatter ? Self.recY + 0.002 : 0.12) }
        let s = base.convert(position: p, to: root)
        return groundAt(s) - base.position.y
    }

    // MARK: 톤암
    private func tickArm(_ dt: Float) {
        let up = Self.liftUp
        func liftTo(_ g: Float, down: Bool) -> Bool {
            let rate: Float = down ? up / 1.3 : up / 0.3          // 내릴 땐 기름 댐퍼처럼 천천히
            if armLift < g { armLift = min(g, armLift + rate * dt) } else { armLift = max(g, armLift - rate * dt) }
            return abs(armLift - g) < 1e-4
        }
        func swing(_ g: Float) -> Bool {
            let e = g - armPhi
            let v = max(-0.75, min(0.75, e * 3.5))
            armPhi += abs(v * dt) > abs(e) ? e : v * dt
            return abs(g - armPhi) < 0.0015
        }
        switch armMode {
        case .rest:
            _ = swing(.pi / 2)
            _ = liftTo(Self.liftRest, down: true)
        case .cue:
            switch armStep {
            case 0:
                if !cueSounded { cueSounded = true; Sfx.play("lp_cue_up", in: base, at: cueAt, gain: -14) }
                if liftTo(up, down: false) { armStep = 1; cueSounded = false; Sfx.play("lp_lift", in: base, at: tp(SIMD3<Float>(0.1, 0.13, 0)), gain: -16) }
            case 1:
                if swing(Self.phiFor(armR)) && spin > Self.rpm * 0.85 { armStep = 2; Sfx.play("lp_cue_down", in: base, at: cueAt, gain: -14) }
            default:
                _ = swing(Self.phiFor(armR))
                if liftTo(0, down: true) { armMode = .track; touchdown() }
            }
        case .track:
            armLift = 0
            armPhi = Self.phiFor(radius())
        case .ret:
            switch armStep {
            case 0:
                stopCrackle()
                if !cueSounded { cueSounded = true; Sfx.play("lp_cue_up", in: base, at: cueAt, gain: -14) }
                if liftTo(up, down: false) { armStep = 1; cueSounded = false; Sfx.play("lp_lift", in: base, at: tp(SIMD3<Float>(0.1, 0.13, 0)), gain: -16) }
            case 1:
                if swing(.pi / 2) { armStep = 2 }
            default:
                if liftTo(Self.liftRest, down: true) { armMode = .rest }
            }
        case .hover:
            stopCrackle()
            _ = liftTo(up, down: false)
            _ = swing(Self.phiFor(radius()))
        }
        applyArm()
    }

    // MARK: 음악 상태 맞추기
    private func tickMusic(_ dt: Float) {
        guard onPlatter else { return }
        let st = player.state.playbackStatus
        if armMode == .track {
            if st == .playing {
                pos += Double(dt)
                notPlayingFor = 0
                if t - syncAt > 0.25 { syncAt = t; syncPos() }
                // 곡이 저절로 넘어감 (지금 곡 찾기)
                if t - entryAt > 0.5 {
                    entryAt = t
                    if let en = player.queue.currentEntry {
                        var k: Int? = nil
                        if case .song(let sg)? = en.item { k = tracks.firstIndex { $0.id == sg.id } }
                        if k == nil { k = tracks.firstIndex { $0.title == en.title } }
                        if let k, k != trackIdx { trackIdx = k; syncPos() }
                    }
                }
                if trackIdx < durs.count { pos = min(pos, durs[trackIdx]) }
            } else {
                notPlayingFor += dt
                if notPlayingFor > 0.8 {
                    let lastNearEnd = trackIdx >= max(0, tracks.count - 1) && trackIdx < durs.count && pos > durs[trackIdx] - 3
                    if lastNearEnd || tracks.isEmpty {
                        // 앨범 끝: 끝 홈에서 바늘이 저절로 들려 제자리로 (자동 리턴)
                        ended = true
                        armMode = .ret
                        armStep = 0
                    } else {
                        // 다른 곳(제어 센터 등)에서 멈춤: 바늘만 들어 그 자리 위에 머묾
                        armMode = .hover
                    }
                    notPlayingFor = 0
                }
            }
        } else if armMode == .hover {
            if st == .playing { cueTo(radius(), play: false) }      // 다른 곳에서 다시 재생: 바늘을 내림
        }
    }

    // MARK: 스피커·앰프
    /// 톨보이 스피커 (호두나무 몸통·검은 앞판·트위터·미드우퍼 둘·아래 덕트). 받침 스파이크 위
    private func buildSpeaker(at p: SIMD3<Float>, facing f: SIMD3<Float>) {
        let sp = Entity()
        let pb = base.convert(position: p, from: root)
        sp.position = SIMD3<Float>(pb.x, floorY - plan.top.y, pb.z)        // 바닥
        let fb = base.convert(direction: f, from: root)
        sp.orientation = simd_quatf(angle: atan2(fb.x, fb.z), axis: [0, 1, 0])
        base.addChild(sp)
        addUnit(sp, half: SIMD2<Float>(0.17, 0.21))
        let W: Float = 0.22, H: Float = 0.96, D: Float = 0.3
        box([W + 0.06, 0.022, D + 0.06], { .solid(SIMD3<Float>(0.09, 0.09, 0.1), $0) }, at: [0, 0.011 + 0.012, 0], in: sp)
        for (sx, sz) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1)] {
            _ = cyl(0.012, 0.006, .metal(SIMD3<Float>(0.7, 0.7, 0.72), 0.3), at: [sx * (W / 2 + 0.015), 0.006, sz * (D / 2 + 0.015)], in: sp)
        }
        let y0: Float = 0.034
        box([W, H, D], { .tex("walnut", Self.walnut * 1.3, $0, 0.7) }, at: [0, y0 + H / 2, 0], in: sp, tile: 0.7)
        box([W - 0.012, H - 0.012, 0.008], { .solid(SIMD3<Float>(0.045, 0.045, 0.05), $0) }, at: [0, y0 + H / 2, D / 2 + 0.004], in: sp)
        let fz = D / 2 + 0.008
        func driver(_ y: Float, _ r: Float) {
            let d = Entity()
            d.position = [0, y0 + y, fz]
            sp.addChild(d)
            _ = cyl(0.006, r + 0.012, .metal(SIMD3<Float>(0.3, 0.3, 0.32), 0.4), at: [0, 0, 0.003], in: d, axis: [0, 0, 1])     // 테 (금속 링)
            _ = cyl(0.004, r + 0.002, .solid(SIMD3<Float>(0.12, 0.12, 0.13), 0.9), at: [0, 0, 0.006], in: d, axis: [0, 0, 1])   // 고무 테
            let cone = Entity()
            cone.position = [0, 0, 0.0]
            d.addChild(cone)
            var lat = Solid()
            lat.lathe([SIMD2<Float>(r * 0.3, -0.016), SIMD2<Float>(r * 0.7, -0.008), SIMD2<Float>(r * 0.98, 0.005)], at: .zero, seg: 36)
            let cm = model(lat.mesh("cone"), [.solid(SIMD3<Float>(0.16, 0.15, 0.14), 0.85)], at: [0, 0, 0.004], in: cone, hull: false)
            cm.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            let cap = model(MeshResource.generateSphere(radius: r * 0.3), [.solid(SIMD3<Float>(0.08, 0.08, 0.085), 0.9)], at: [0, 0, -0.004], in: cone, hull: false)
            cap.scale = [1, 1, 0.4]
            cones.append((cone, r))
        }
        // 트위터: 둥근 돔 + 얕은 혼
        let tw = Entity()
        tw.position = [0, y0 + H - 0.12, fz]
        sp.addChild(tw)
        _ = cyl(0.006, 0.04, .metal(SIMD3<Float>(0.3, 0.3, 0.32), 0.4), at: [0, 0, 0.003], in: tw, axis: [0, 0, 1])
        let dome = model(MeshResource.generateSphere(radius: 0.0135), [.metal(SIMD3<Float>(0.62, 0.6, 0.55), 0.3)], at: [0, 0, 0.005], in: tw, hull: false)
        dome.scale = [1, 1, 0.55]
        cones.append((tw, 0.0135))
        driver(H - 0.31, 0.07)
        driver(H - 0.53, 0.07)
        // 아래 덕트 (검은 둥근 구멍)
        _ = cyl(0.006, 0.026, .solid(SIMD3<Float>(0.01, 0.01, 0.01), 0.9), at: [0, y0 + 0.13, fz + 0.002], in: sp, axis: [0, 0, 1])
    }

    /// 앰프 (따로 옮길 수 있는 기기 하나)
    private func buildAmp() {
        amp.position = ampAt0
        base.addChild(amp)
        buildAmpBody(in: amp, scale: 1)
        addUnit(amp, half: SIMD2<Float>(0.215, 0.19))
    }

    /// 프리메인 앰프: 은빛 앞판, 호박색으로 빛나는 VU 미터 둘(바늘이 소리에 맞춰 출렁), 큰 볼륨 손잡이, 작은 손잡이들, 전원 불
    private func buildAmpBody(in par: Entity, scale s: Float) {
        par.scale = SIMD3<Float>(repeating: s)
        let W: Float = 0.43, H: Float = 0.14, D: Float = 0.38
        box([W, H, D], { .solid(SIMD3<Float>(0.08, 0.08, 0.085), $0) }, at: [0, H / 2 + 0.012, 0], in: par)
        for (sx, sz) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1)] {
            _ = cyl(0.012, 0.022, .solid(SIMD3<Float>(0.1, 0.1, 0.1), 0.7), at: [sx * (W / 2 - 0.05), 0.006, sz * (D / 2 - 0.05)], in: par)
        }
        box([W + 0.004, H + 0.002, 0.012], { .metal(SIMD3<Float>(0.78, 0.78, 0.8) * $0, 0.32) }, at: [0, H / 2 + 0.012, D / 2 + 0.006], in: par)
        let fz = D / 2 + 0.013
        for sx: Float in [-1, 1] {
            let mx = sx * 0.1
            box([0.13, 0.068, 0.004], { .solid(SIMD3<Float>(0.03, 0.03, 0.03), $0) }, at: [mx, 0.012 + H * 0.62, fz], in: par)
            let g = model(MeshResource.generatePlane(width: 0.118, height: 0.056), [.glow(SIMD3<Float>(1.0, 0.68, 0.3))], at: [mx, 0.012 + H * 0.62, fz + 0.0025], in: par, hull: false)
            vuGlow.append(g)
            // 눈금 (가는 검은 선 몇 개)
            for k in 0..<7 {
                let a = (Float(k) / 6 - 0.5) * 1.1
                let tick = model(MeshResource.generateBox(size: [0.0012, 0.008, 0.0005]), [.solid(SIMD3<Float>(0.12, 0.08, 0.04), 1)],
                                 at: [mx + sin(a) * 0.05, 0.012 + H * 0.62 - 0.03 + cos(a) * 0.05, fz + 0.003], in: par, hull: false)
                tick.orientation = simd_quatf(angle: -a, axis: [0, 0, 1])
            }
            let nd = Entity()
            nd.position = [mx, 0.012 + H * 0.62 - 0.03, fz + 0.0035]
            par.addChild(nd)
            _ = model(MeshResource.generateBox(size: [0.0016, 0.05, 0.0006]), [.solid(SIMD3<Float>(0.08, 0.05, 0.03), 1)], at: [0, 0.025, 0], in: nd, hull: false)
            nd.orientation = simd_quatf(angle: 0.55, axis: [0, 0, 1])
            needles.append(nd)
        }
        // 큰 볼륨 손잡이 (가운데 아래), 양옆 작은 손잡이, 전원 불
        _ = cyl(0.022, 0.03, .metal(SIMD3<Float>(0.8, 0.8, 0.82), 0.25), at: [0, 0.012 + H * 0.28, fz + 0.011], in: par, axis: [0, 0, 1])
        for x: Float in [-0.17, -0.12, 0.12, 0.17] {
            _ = cyl(0.014, 0.011, .metal(SIMD3<Float>(0.74, 0.74, 0.76), 0.3), at: [x, 0.012 + H * 0.25, fz + 0.007], in: par, axis: [0, 0, 1])
        }
        _ = model(MeshResource.generateSphere(radius: 0.003), [.glow(SIMD3<Float>(1, 0.55, 0.2))], at: [-0.19, 0.012 + H * 0.62, fz + 0.002], in: par, hull: false)
    }

    /// 재생 중: 울림판이 은근히 앞뒤로(박자처럼 낮게 출렁 + 잔떨림), VU 바늘이 출렁. 멈추면 가만히
    private func tickSpeakers(_ dt: Float) {
        let on = armMode == .track && player.state.playbackStatus == .playing
        beatPh += dt * bpm / 60
        let kick = pow(max(0, sin(beatPh * 2 * .pi)), 6)
        let target: Float = on ? 0.45 + 0.4 * kick + 0.15 * sin(t * 7.3) * sin(t * 2.1) : 0
        sig += (target - sig) * min(1, dt * (on ? 18 : 4))
        for (c, r) in cones {
            let ex = sig * (r > 0.03 ? 0.0018 : 0.0003) + (on ? 0.00015 * sin(t * 61 + r * 100) : 0)
            c.position = SIMD3<Float>(0, 0, ex)
        }
        // VU: 왼쪽·오른쪽 채널마다 따로 (소리가 같지 않으니 바늘도 따로 놂) — 박자는 같이 타되 크기·떨림·늦음이 서로 다르고,
        // 바늘은 오를 땐 빠르게(약 0.1초)·내릴 땐 느리게(약 0.3초). 예전엔 한 값으로 두 바늘이 똑같이 움직였음
        for (i, n) in needles.enumerated() {
            let c = Float(i)
            while vus.count <= i { vus.append(0) }
            let kick2 = pow(max(0, sin((beatPh - 0.03 * c) * 2 * .pi)), 6)
            let mus = 0.12 * sin(t * (3.1 + 1.9 * c) + 2.1 * c) + 0.08 * sin(t * (7.7 + 2.6 * c) + 1.3 * c) + 0.05 * sin(t * (13.1 + 3.3 * c))
            let vt: Float = on ? max(0, 0.33 + 0.3 * sig + 0.22 * kick2 * (0.7 + 0.3 * sin(t * 0.9 + 3 * c)) + mus) : 0
            vus[i] += (vt - vus[i]) * min(1, dt * (vt > vus[i] ? 10 : 3.5))
            n.orientation = simd_quatf(angle: 0.55 - vus[i] * 1.1, axis: [0, 0, 1])
        }
    }

    // MARK: 끝
    /// 방을 떠나거나 테마가 바뀜: 소리를 멈추고 치움
    /// 같은 테마 음악감상실로 옮겨 갈 때 넘겨줄 상태 (판이 플레이어에 얹혀 가만있을 때만 — 꺼내는·얹는 중엔 nil)
    struct Handoff {
        var albumId: MusicItemID
        var album: LPAlbum
        var tracks: [Track], durs: [Double], cum: [Double], total: Double, tracksDone: Bool
        var trackIdx: Int, pos: Double, ended: Bool, queued: Bool
        var needle: Int                      // 0 쉼, 1 판 위 재생, 2 판 위로 들림(다른 곳에서 멈춤), 3 재생하러 가는 중
        var platterAngle: Float, spin: Float, flipped: Bool
    }

    func handoff() -> Handoff? {
        guard onPlatter, phase == .ready, let a = album else { return nil }
        syncPos()
        let nd: Int
        switch armMode {
        case .track: nd = 1
        case .hover: nd = 2
        case .cue: nd = playOnTouch ? 3 : 2
        case .rest, .ret: nd = 0
        }
        return Handoff(albumId: a.id, album: a, tracks: tracks, durs: durs, cum: cum, total: total, tracksDone: tracksDone,
                       trackIdx: trackIdx, pos: pos, ended: ended, queued: queued, needle: nd,
                       platterAngle: platterAngle, spin: spin, flipped: flipped)
    }

    /// 넘겨받은 상태 그대로 (움직임 없이 바로): 판은 플래터 위, 자켓은 받침에, 바늘·플래터·조명도 그 상태. 음악은 끊지 않음
    @discardableResult
    func adopt(_ h: Handoff) -> Bool {
        guard phase == .idle, sel == nil, let i = lib.albums.firstIndex(where: { $0.id == h.albumId }) else { return false }
        sel = i
        album = h.album
        tracks = h.tracks; durs = h.durs; cum = h.cum; total = h.total; tracksDone = h.tracksDone
        trackIdx = h.trackIdx; pos = h.pos; ended = h.ended; queued = h.queued
        flipped = h.flipped
        Tex.with(look) { dress(h.album) }
        disc.removeFromParent()
        platter.addChild(disc)
        disc.transform = Transform(scale: SIMD3<Float>(1, 1, 1), rotation: simd_quatf(angle: 0, axis: [0, 1, 0]),
                                   translation: SIMD3<Float>(0, Self.recY - 0.087 - 0.001, 0))
        disc.isEnabled = true
        onPlatter = true
        sleeve.transform = standPose()
        sleeve.isEnabled = true
        phase = .ready
        platterAngle = h.platterAngle
        spin = h.spin
        switch h.needle {
        case 1:
            armMode = .track
            armLift = 0
            armPhi = Self.phiFor(radius())
            motorWas = true
            startCrackle()
        case 2:
            armMode = .hover
            armLift = Self.liftUp
            armPhi = Self.phiFor(radius())
            motorWas = true
        case 3:
            armLift = Self.liftUp
            armPhi = Self.phiFor(radius())
            motorWas = true
            cueTo(radius(), play: true)
            armStep = 1
        default:
            armMode = .rest
        }
        applyArm()
        level = Self.dimPlay
        relight(force: true)
        layoutSpines()
        return true
    }

    func remove(keepPlaying: Bool = false) {
        if !keepPlaying && (armMode == .track || onPlatter) { player.stop() }
        stopCrackle()
        root.removeFromParent()
    }
}

import SwiftUI

/// 장소 아이콘 오른쪽 위 작은 표시 — 그 장소의 특별한 것
enum PlaceMark {
    case symbol(String, Color)
    case lp            // 음악감상실: LP 판 (검은 판·홈·라벨)
    case bowl          // 숲(별자리가 안 보일 때): 싱잉볼과 말렛
    case neon          // 도시: 네온사인
}

extension Worlds {
    /// 장소마다의 특별한 것 (아이콘 오른쪽 위 작은 표시). 새 장소 효과가 생기면 여기에 함께 넣음.
    /// time·weather 를 알면 그 세계에 실제로 나오는 것으로 (숲: 별자리가 보이는 밤·새벽·해질녘의 맑음·흐림·바람이면 별, 아니면 싱잉볼 — RoomWorld.forestSkyOpen 과 같은 조건)
    static func special(_ place: String, time: String? = nil, weather: String? = nil) -> PlaceMark? {
        switch place {
        case "cafe": return .symbol("music.note", Color(red: 0.98, green: 0.72, blue: 0.35))          // 오르골 음악
        case "camp": return .symbol("flame.fill", Color(red: 1.0, green: 0.48, blue: 0.2))            // 모닥불
        case "forest":
            if let time, let weather,
               !(["night", "dusk", "dawn"].contains(time) && ["clear", "cloudy", "wind"].contains(weather)) { return .bowl }   // 싱잉볼
            return .symbol("sparkles", Color(red: 0.62, green: 0.78, blue: 1.0))                       // 별자리
        case "village": return .symbol("dog.fill", Color(red: 0.78, green: 0.84, blue: 0.95))         // 강아지
        case "home": return .symbol("cat.fill", Color(red: 1.0, green: 0.8, blue: 0.55))              // 고양이
        case "gallery": return .symbol("paintpalette.fill", Color(red: 0.95, green: 0.55, blue: 0.7))  // 그림
        case "sea": return .symbol("bubbles.and.sparkles", Color(red: 0.62, green: 0.72, blue: 1.0))  // 해파리
        case "valley": return .symbol("fish.fill", Color(red: 1.0, green: 0.55, blue: 0.3))          // 물고기
        case "city": return .neon                                                                       // 네온사인
        case "music": return .lp                                                                        // LP 판
        default: return nil
        }
    }
}

/// 장소 아이콘 + 오른쪽 위 작은 표시 (그 장소의 특별한 것). 어디서 쓰든 같은 모양:
/// 아이콘은 size×size 칸 가운데, 표시는 그 칸의 오른쪽 위 모서리에 칸 크기에 비례해 (기호 모양·글자 크기와 상관없이 늘 같은 자리).
/// 장소가 아닌 기호(날씨·시간·표시 방식)는 표시 없이 같은 칸에. time·weather: 그 방의 시간·날씨 (숲 표시가 달라짐)
struct PlaceIcon: View {
    let id: String
    var symbol: String? = nil
    var size: CGFloat = 26
    var time: String? = nil
    var weather: String? = nil

    var body: some View {
        ZStack {
            Image(systemName: symbol ?? Worlds.icon(id))
                .font(.system(size: size * 0.72, weight: .regular))
                .frame(width: size, height: size)
            if let mk = Worlds.special(id, time: time, weather: weather) {
                mark(mk)
                    .frame(width: size * 0.5, height: size * 0.5)
                    .position(x: size * 0.98, y: size * 0.04)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder private func mark(_ mk: PlaceMark) -> some View {
        switch mk {
        case .symbol(let s, let c):
            Image(systemName: s)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(c)
                .shadow(color: .black.opacity(0.55), radius: 1)
        case .lp:
            // 검은 판 + 홈 두 줄 + 가운데 라벨(호박색) + 구멍, 가장자리 밝은 테두리로 어느 바탕에서도 보이게
            Canvas { g, sz in
                let r = min(sz.width, sz.height) / 2 - 0.5
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                func circ(_ rr: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)) }
                g.fill(circ(r), with: .color(Color(white: 0.06)))
                g.stroke(circ(r), with: .color(Color(white: 0.85).opacity(0.9)), lineWidth: max(0.8, r * 0.1))
                for k: CGFloat in [0.78, 0.6] { g.stroke(circ(r * k), with: .color(Color(white: 0.45)), lineWidth: max(0.5, r * 0.05)) }
                g.fill(circ(r * 0.36), with: .color(Color(red: 0.95, green: 0.62, blue: 0.25)))
                g.fill(circ(r * 0.08), with: .color(.black))
            }
            .shadow(color: .black.opacity(0.45), radius: 1)
        case .bowl:
            // 놋쇠 그릇(옆에서 본 반원 + 위 테두리 타원)과 비스듬한 말렛
            Canvas { g, sz in
                let w = sz.width, h = sz.height
                let brass = Color(red: 0.93, green: 0.7, blue: 0.32)
                var bowl = Path()
                bowl.move(to: CGPoint(x: w * 0.06, y: h * 0.48))
                bowl.addQuadCurve(to: CGPoint(x: w * 0.94, y: h * 0.48), control: CGPoint(x: w * 0.5, y: h * 1.22))
                bowl.closeSubpath()
                g.fill(bowl, with: .color(brass))
                g.stroke(bowl, with: .color(.black.opacity(0.5)), lineWidth: max(0.6, w * 0.04))
                let rim = Path(ellipseIn: CGRect(x: w * 0.06, y: h * 0.4, width: w * 0.88, height: h * 0.16))
                g.fill(rim, with: .color(Color(red: 0.55, green: 0.36, blue: 0.14)))
                g.stroke(rim, with: .color(Color(red: 1.0, green: 0.86, blue: 0.5)), lineWidth: max(0.6, w * 0.05))
                var stick = Path()
                stick.move(to: CGPoint(x: w * 0.62, y: h * 0.36))
                stick.addLine(to: CGPoint(x: w * 0.96, y: h * 0.02))
                g.stroke(stick, with: .color(Color(red: 0.6, green: 0.4, blue: 0.22)), style: StrokeStyle(lineWidth: max(1, w * 0.12), lineCap: .round))
            }
            .shadow(color: .black.opacity(0.45), radius: 1)
        case .neon:
            // 네온사인: 분홍 관으로 두른 둥근 판 + 안의 하늘색 물결 관, 둘레가 번지듯 빛남
            Canvas { g, sz in
                let w = sz.width, h = sz.height
                let pink = Color(red: 1.0, green: 0.3, blue: 0.78), cyan = Color(red: 0.35, green: 0.95, blue: 1.0)
                let frame = Path(roundedRect: CGRect(x: w * 0.08, y: h * 0.18, width: w * 0.84, height: h * 0.64), cornerRadius: h * 0.22)
                g.stroke(frame, with: .color(pink), lineWidth: max(1, w * 0.11))
                var wave = Path()
                wave.move(to: CGPoint(x: w * 0.26, y: h * 0.56))
                wave.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.5), control1: CGPoint(x: w * 0.32, y: h * 0.3), control2: CGPoint(x: w * 0.44, y: h * 0.3))
                wave.addCurve(to: CGPoint(x: w * 0.74, y: h * 0.44), control1: CGPoint(x: w * 0.56, y: h * 0.7), control2: CGPoint(x: w * 0.68, y: h * 0.7))
                g.stroke(wave, with: .color(cyan), style: StrokeStyle(lineWidth: max(0.9, w * 0.09), lineCap: .round))
            }
            .shadow(color: Color(red: 1.0, green: 0.3, blue: 0.78).opacity(0.9), radius: 2)
            .shadow(color: .black.opacity(0.4), radius: 1)
        }
    }
}

import SwiftUI

extension View {
    /// 직접 그린 둥근 사각 버튼: 누르는 자리와 바라볼 때 빛나는 모양을 그 둥근 사각 그대로 (기본은 원·캡슐 모양으로 빛남)
    func tileHover(_ radius: CGFloat) -> some View {
        self.contentShape(.interaction, RoundedRectangle(cornerRadius: radius))
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: radius))
            .hoverEffect(.highlight)
    }
}

/// 방의 세계(장소·날씨·시간)를 칩 한 번 누르기로 바꾸는 판. 메인 메뉴·편집·탐험 중 안내판에서 같이 씀.
/// 판 폭(놓인 자리의 폭)을 재서 칩 크기를 맞춤: 장소가 늘어도 넘기거나 잘리지 않고 모두 보이게 —
/// 칩이 52pt 보다 좁아져야 한 줄에 들면 줄을 나눠 늘어놓음 (좁은 창)
struct ThemePicker: View {
    let room: RoomRec
    var compact = false
    /// (장소, 날씨, 시간, 표시 방식)
    let set: (String, String, String, String) -> Void
    @State private var avail: CGFloat = 0

    private var look: String { room.lookMode.rawValue }
    private static let looks = LookMode.allCases.map { AxisItem(id: $0.rawValue, label: $0.label) }
    private static let gap: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            row("장소", Worlds.places, room.place) { set($0, room.weather, room.time, look) }
            row("날씨", Worlds.weathers, room.weather) { set(room.place, $0, room.time, look) }
            row("시간", Worlds.times, room.time) { set(room.place, room.weather, $0, look) }
            lookRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { avail = $0 }
    }

    /// 가장 긴 줄(장소)이 판 폭에 들도록 정한 칩 폭 (넓으면 기본 크기 그대로)
    private var chipW: CGFloat {
        let base: CGFloat = compact ? 60 : 64
        guard avail > 10 else { return base }
        let n = CGFloat(Worlds.places.count)
        let fit = ((avail - Self.gap * (n - 1)) / n).rounded(.down)
        return min(base, max(52, fit))
    }
    private var chipH: CGFloat { compact ? 54 : 60 }
    /// 한 줄에 놓을 칩 수
    private var cols: Int { avail > 10 ? max(1, Int((avail + Self.gap) / (chipW + Self.gap))) : 99 }

    /// 표시 줄: 컬러·흑백·선 그림 칩 + 오른쪽 끝에 '아무 세계나' (칩과 같은 높이, 판 오른쪽 끝에 맞춤)
    private var lookRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("표시").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: Self.gap) {
                ForEach(Self.looks, id: \.id) { it in
                    chip(it, on: it.id == look) { set(room.place, room.weather, room.time, it.id) }
                }
                Spacer(minLength: 8)
                Button {
                    var g = SystemRandomNumberGenerator()
                    let (p, w, t) = Worlds.random(using: &g, avoid: [room.place])
                    set(p, w, t, look)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dice").font(.system(size: 20))
                        Text("아무 세계나").font(.callout).lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: chipH)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .tileHover(14)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(_ it: AxisItem, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button {
            pick()
        } label: {
            VStack(spacing: 4) {
                PlaceIcon(id: it.id, symbol: LookMode(rawValue: it.id)?.icon, size: 26, time: room.time, weather: room.weather)
                Text(it.label).font(.caption).lineLimit(1).minimumScaleFactor(0.65)      // '음악감상실'처럼 긴 이름도 한 줄에
                    .padding(.horizontal, 2)
            }
            .frame(width: chipW, height: chipH)
            .background(on ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 14))
            .tileHover(14)
        }
        .buttonStyle(.plain)
    }

    private func row(_ title: String, _ items: [AxisItem], _ cur: String, _ pick: @escaping (String) -> Void) -> some View {
        let n = max(1, min(cols, items.count))
        let lines = stride(from: 0, to: items.count, by: n).map { Array(items[$0..<min(items.count, $0 + n)]) }
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: Self.gap) {
                ForEach(lines.indices, id: \.self) { k in
                    HStack(spacing: Self.gap) {
                        ForEach(lines[k], id: \.id) { it in chip(it, on: it.id == cur) { pick(it.id) } }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

#!/usr/bin/env python3
"""사실감 점검 (0.5.90~) — 빌드 때 만든 그림 재료로 '실제와 다른 곳'과 '성능 예산'을 숫자와 그림으로 봄.

  python3 tools/check/realism.py [--out docs/realism] [--budget-only] [--update-budget]

1) 성능 예산 (빌드를 막는 검사): 앱이 담는 그림을 기기에서 펼쳤을 때의 메모리(가로×세로×4바이트×밉맵 4/3)를 모아
   tools/check/budget_baseline.json 과 비교. 전체가 5% 넘게 늘거나, 한 장이 MAX_PX(make_assets) 를 넘으면 실패.
   (예전에 큰 실사 그림이 방마다 쌓여 화면이 버벅이고 겹쳐 보이고, 기기가 다시 켜지기도 했음 — WORKLOG 0.5.90)
2) 하늘 해 방향 (빌드를 막는 검사): 하늘 그림에서 해(가장 밝은 쪽) 방위를 재어, 앱이 가구·벽·텐트 그늘에 쓰는 해 방향
   (Worlds.sunDir = 방위 135°)과 20° 넘게 다르면 실패. 해가 또렷하지 않은 흐린 하늘·밤하늘은 재기만 함.
3) 실사 무늬 크기: Poly Haven 이 알려 주는 실제 크기(가로 m)와 앱이 그 무늬 한 장을 까는 길이(Worlds.swift)를 비교 (알림만).
4) 장면 미리보기 그림 (--out): 바깥 장소마다 시간대별로, 앱과 같은 규칙(하늘 구·땅 원판·지평선 띠, 빛 없이 색만 곱함)으로
   사람 눈높이(1.6m)에서 해 쪽·반대쪽을 본 그림. 기기 화면이 아니라 '큰 면' 셋의 근사 — 나무·울타리·가구는 없음.
"""
import os, sys

# 이 폴더의 warnings.py(경고 검사)가 파이썬 기본 warnings 를 가려 numpy 가 안 읽힘 → 이 폴더를 찾는 길에서 먼저 뺌
_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path = [p for p in sys.path if os.path.abspath(p or '.') != _HERE]
_w = sys.modules.get('warnings')
if _w is not None and os.path.dirname(os.path.abspath(getattr(_w, '__file__', '') or '/')) == _HERE:
    del sys.modules['warnings']
import json, math, re, urllib.request
import numpy as np
from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
RES = os.path.join(ROOT, 'ios', 'AnotherSpace', 'Resources')
SRC = os.path.join(ROOT, 'ios', 'AnotherSpace')
BASELINE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'budget_baseline.json')
sys.path.insert(0, os.path.join(ROOT, 'tools'))

SUN_AZ = 135.0
MAX_PX = 4096 * 1024
GROW_LIMIT = 1.05


# ───────────── 1) 성능 예산 ─────────────
def gpu_bytes(w, h):
    return int(w * h * 4 * 4 / 3)


def budget():
    rows = []
    for folder in ('tex', 'sky', 'art'):
        d = os.path.join(RES, folder)
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if not f.lower().endswith(('.png', '.jpg', '.jpeg')):
                continue
            try:
                with Image.open(os.path.join(d, f)) as im:
                    w, h = im.size
            except Exception:
                continue
            rows.append((folder + '/' + f, w, h, gpu_bytes(w, h)))
    per = {}
    for name, w, h, b in rows:
        k = name.split('/')[0]
        per[k] = per.get(k, 0) + b
    total = sum(r[3] for r in rows)
    big = sorted(rows, key=lambda r: -r[3])[:12]
    over = [r for r in rows if r[1] * r[2] > MAX_PX]
    return dict(total=total, per=per, count=len(rows), big=big, over=over)


def check_budget(b, update=False):
    msgs, ok = [], True
    mb = lambda x: f'{x / 1e6:.1f}MB'
    msgs.append(f"그림 {b['count']}장, 기기에서 펼치면 모두 {mb(b['total'])} (" + ', '.join(f'{k} {mb(v)}' for k, v in sorted(b['per'].items())) + ')')
    for name, w, h, _ in b['over']:
        ok = False
        msgs.append(f'  ✗ {name} {w}×{h} 가 한 장 최대({MAX_PX:,}픽셀)를 넘음')
    base = None
    if os.path.exists(BASELINE):
        base = json.load(open(BASELINE))
    if update or base is None:
        json.dump({'total': b['total'], 'per': b['per']}, open(BASELINE, 'w'), indent=1, sort_keys=True)
        msgs.append(f'  기준값 저장: {BASELINE}')
    else:
        # 막는 기준은 tex·sky 합 (명화 art 는 받아지는 수가 그때그때 달라 — 위키미디어가 막기도 함 — 알림만)
        gate = lambda d: d.get('tex', 0) + d.get('sky', 0)
        lim = gate(base['per']) * GROW_LIMIT
        if gate(b['per']) > lim:
            ok = False
            msgs.append(f"  ✗ tex·sky 가 기준 {mb(gate(base['per']))} 보다 5% 넘게 늘어남 ({mb(gate(b['per']))}). 늘린 그림이 꼭 필요하면 "
                        f'python3 tools/check/realism.py --update-budget 로 기준을 올리고 WORKLOG 에 까닭을 적기')
        else:
            msgs.append(f"  tex·sky {mb(gate(b['per']))}: 기준 {mb(gate(base['per']))} 안 (한도 {mb(lim)})")
    msgs.append('  큰 그림: ' + ', '.join(f'{n} {w}×{h}' for n, w, h, _ in b['big'][:6]))
    return ok, msgs


# ───────────── 2) 하늘 해 방향 ─────────────
def load(path, mode='RGB'):
    return np.asarray(Image.open(path).convert(mode)).astype(np.float32)


def lum(a):
    return a[..., 0] * 0.299 + a[..., 1] * 0.587 + a[..., 2] * 0.114


def sun_of(img):
    """하늘 반구 그림(가로 360°, 맨 위 = 꼭대기, 맨 아래 = 지평선)에서 해 방위·고도와 또렷함(0~1).
    밝기를 크게 키워(가장 밝은 곳만 남게) 방위를 원형 평균. 또렷함 = 평균 벡터 길이 (해가 한쪽에 몰려 있을수록 1)"""
    H, W = img.shape[:2]
    L = lum(img) / 255.0
    el = (1 - (np.arange(H) + 0.5) / H) * 90
    az = (np.arange(W) + 0.5) / W * 360
    top = np.quantile(L, 0.995)
    w = np.clip(L - np.quantile(L, 0.9), 0, None) ** 3 * (np.cos(np.radians(el))[:, None])
    s = w.sum()
    if s <= 1e-9:
        return None, None, 0.0, float(top)
    cx = (w * np.cos(np.radians(az))[None, :]).sum() / s
    cz = (w * np.sin(np.radians(az))[None, :]).sum() / s
    R = math.hypot(cx, cz)
    a = math.degrees(math.atan2(cz, cx)) % 360
    e = float((w.sum(axis=1) * el).sum() / s)
    return a, e, R, float(top)


def check_skies():
    d = os.path.join(RES, 'sky')
    out, ok = [], True
    if not os.path.isdir(d):
        return True, ['하늘 그림 없음'], []
    rows = []
    for f in sorted(os.listdir(d)):
        if not (f.startswith('sky_') and f.endswith('.jpg')):
            continue
        img = load(os.path.join(d, f))
        a, e, R, top = sun_of(img)
        t = f[4:-4]
        night = t.startswith('night')
        sharp = R >= 0.55 and not night
        diff = None if a is None else abs(((a - SUN_AZ) + 180) % 360 - 180)
        bad = sharp and diff is not None and diff > 20
        if bad:
            ok = False
        rows.append((t, a, e, R, diff, sharp, bad))
        out.append(f"  {'✗' if bad else ('·' if not sharp else '✓')} {t:22s} 해 방위 {a if a is None else round(a):>4}° 고도 {e if e is None else round(e):>3}° "
                   f"또렷함 {R:.2f}" + (f' (앱 그늘 방향과 {diff:.0f}° 차이)' if diff is not None and sharp else ''))
    return ok, out, rows


# ───────────── 3) Worlds.swift 의 장소 모습 ─────────────
def world_styles():
    s = open(os.path.join(SRC, 'Worlds.swift'), encoding='utf-8').read()
    body = s[s.index('static func style('):]
    body = body[:body.index('static func timeTint')]
    styles = {}
    for m in re.finditer(r'(case\s+"(\w+)"|default):[^\n]*\n(?:\s*//[^\n]*\n)*\s*return WorldStyle\((.*?)\)\n', body, re.S):
        place = m.group(2) or 'home'
        args = m.group(3)
        st = {}
        for k, v in re.findall(r'(\w+):\s*("[^"]*"|\[[^\]]*\]|[-\d.]+|\w+)', args):
            if v.startswith('"'):
                st[k] = v.strip('"')
            elif v.startswith('['):
                st[k] = [float(x) for x in v.strip('[]').split(',')] if v.strip('[]') else []
            else:
                try:
                    st[k] = float(v)
                except ValueError:
                    st[k] = v
        styles[place] = st
    return styles


def swift_vec(fn_src, key):
    m = re.search(r'case "' + key + r'":\s*return\s*(indoor \? \[[^\]]*\] : )?\[([^\]]*)\]', fn_src)
    if not m:
        return None
    return np.array([float(x) for x in m.group(2).split(',')])


def time_tint(time, place):
    s = open(os.path.join(SRC, 'Worlds.swift'), encoding='utf-8').read()
    fn = s[s.index('static func timeTint'):s.index('static func haze')]
    v = swift_vec(fn, time)
    return v if v is not None else np.array([1.02, 1.0, 0.96])


def haze(time):
    s = open(os.path.join(SRC, 'Worlds.swift'), encoding='utf-8').read()
    fn = s[s.index('static func haze'):s.index('static func contrast')]
    m = re.search(r'case "' + time + r'":\s*h = \[([^\]]*)\]', fn)
    if m:
        return np.array([float(x) for x in m.group(1).split(',')])
    return np.array([0.80, 0.88, 0.98])


# ───────────── 4) 실사 무늬 크기 ─────────────
def ph_dims(pid):
    try:
        req = urllib.request.Request(f'https://api.polyhaven.com/info/{pid}', headers={'User-Agent': 'AnotherSpace-build/1.0'})
        with urllib.request.urlopen(req, timeout=30) as r:
            info = json.load(r)
        d = info.get('dimensions')
        if d and len(d) >= 2:
            return d[0] / 1000.0, d[1] / 1000.0
    except Exception:
        return None
    return None


CODE_TILES = [
    ('village', 'wall', 'house_stone', 1.4, 'o1: wall, y0: -0.05, y1: hh + lift, tile: 1.4'),       # 돌담 (addBarriers)
    ('village', 'house', 'house_stone', 2.5, '("house_stone", [1, 1, 1], 2.5)'),                    # 시골집 벽 (addVillageHouses)
    ('village', 'house', 'house_stucco', 2.5, '("house_stucco", [1, 0.97, 0.92], 2.5)'),
    ('village', 'house', 'house_plaster', 2.5, '("house_plaster", [0.94, 0.97, 1], 2.5)'),
    ('village', 'house', 'brick', 1.6, '("brick", [0.85, 0.78, 0.74], 1.6)'),
    ('village', 'house', 'house_wood', 1.0, '("house_wood", [1, 1, 1], 1.0)'),
    ('village', 'plinth', 'rock', 2.4, 'h: base, yaw: yaw, tile: 2.4)'),                          # 시골집 돌 기단
    ('sea', 'post', 'bark', 0.8, 'y1: H + 0.05 + lift, tile: 0.8'),                                # 바닷가 말뚝
    ('valley', 'cliff', 'cliff', 9.0, 'SIMD2<Float>(arc / 9, H0 * f0 / 9)'),                        # 폭포 뒤 절벽
    ('valley', 'fall', 'cliff', 7.0, 'simd_dot(p - back, n0) / 7, p.y / 7)'),                     # 폭포 뒤 절벽
    ('valley', 'talus', 'rock', 3.0, 'SIMD2<Float>(i0.x, i0.z) / 3'),                               # 절벽 아래 돌무더기
]


def check_scale(styles):
    try:
        import fetch_env
    except Exception:
        return ['  (fetch_env 를 못 읽음)'], []
    uses = []
    for place, st in styles.items():
        for slot, tk in (('floor', 'floorTile'), ('wall', 'wallTile'), ('prop', 'propTile'), ('ground', 'groundTile')):
            n = st.get(slot)
            if n and n in fetch_env.TEXTURES and tk in st:
                uses.append((place, slot, n, float(st[tk])))
    # 0.5.94: 장소 설정(WorldStyle) 밖에서 코드에 글자로 적힌 깔림 크기 — (장소, 쓰는 곳, 그림, 한 장 m, 그 코드 조각).
    # 코드 조각이 RoomWorld.swift 에 없으면 '코드가 바뀜' 으로 알려 이 목록을 고치게 함
    try:
        src = open(os.path.join(ROOT, 'ios', 'AnotherSpace', 'RoomWorld.swift'), encoding='utf-8').read()
    except Exception:
        src = ''
    stale = []
    for place, slot, n, tile, snip in CODE_TILES:
        if snip in src:
            uses.append((place, slot, n, tile))
        else:
            stale.append(f'  ? {place:8s} {slot:6s} {n:12s} 코드가 바뀜 (찾는 조각: {snip}) — realism.py CODE_TILES 를 고칠 것')
    lines, rows = list(stale), []
    cache = {}
    for place, slot, n, tile in uses:
        pid = fetch_env.TEXTURES[n]
        if pid not in cache:
            cache[pid] = ph_dims(pid)
        d = cache[pid]
        if d is None:
            lines.append(f'  · {place:8s} {slot:6s} {n:12s} 한 장 {tile}m (실제 크기 모름)')
            continue
        k = tile / d[0]
        flag = '✓' if 0.7 <= k <= 1.45 else '!'
        aspect = d[0] / d[1]
        lines.append(f'  {flag} {place:8s} {slot:6s} {n:12s} 한 장 {tile}m, 사진 실제 {d[0]:.2f}×{d[1]:.2f}m → 앱이 {k:.2f}배로 보임'
                     + ('' if abs(aspect - 1) < 0.05 else f' (사진 가로세로 {aspect:.2f} — 앱은 정사각으로 깜)'))
        rows.append((place, slot, n, tile, d, k))
    return lines, rows


# ───────────── 5) 장면 미리보기 ─────────────
class Tex2:
    """밉맵을 가진 반복 무늬 (선형 밝기에서 평균 — GPU 가 sRGB 그림을 거르는 방식)"""

    def __init__(self, path, alpha=None):
        a = load(path) / 255.0
        self.levels = [a ** 2.2]
        self.alpha = None
        if alpha and os.path.exists(alpha):
            self.alpha = [load(alpha, 'L') / 255.0]
        while self.levels[-1].shape[0] > 1 and self.levels[-1].shape[1] > 1:
            p = self.levels[-1]
            h2, w2 = p.shape[0] // 2 * 2, p.shape[1] // 2 * 2
            p = p[:h2, :w2]
            self.levels.append((p[0::2, 0::2] + p[1::2, 0::2] + p[0::2, 1::2] + p[1::2, 1::2]) / 4)
            if self.alpha is not None:
                q = self.alpha[-1][:h2, :w2]
                self.alpha.append((q[0::2, 0::2] + q[1::2, 0::2] + q[0::2, 1::2] + q[1::2, 1::2]) / 4)

    def sample(self, u, v, lod, wrap_v=True):
        """u, v: 0~1 반복 좌표 (v=0 아래), lod: 밉맵 단계(실수)"""
        out = np.zeros(u.shape + (3,))
        aout = np.ones(u.shape) if self.alpha is None else np.zeros(u.shape)
        lod = np.clip(lod, 0, len(self.levels) - 1)
        lo = np.floor(lod).astype(int)
        fr = lod - lo
        for k in np.unique(lo):
            m = lo == k
            for kk, wgt in ((k, 1 - fr[m]), (min(k + 1, len(self.levels) - 1), fr[m])):
                L = self.levels[kk]
                H, W = L.shape[:2]
                x = (u[m] % 1.0) * W
                yv = (v[m] % 1.0) if wrap_v else np.clip(v[m], 0, 0.9999)
                y = (1 - yv) * H
                xi = np.clip(x.astype(int), 0, W - 1)
                yi = np.clip(y.astype(int), 0, H - 1)
                out[m] += L[yi, xi] * wgt[:, None]
                if self.alpha is not None:
                    A = self.alpha[kk]
                    aout[m] += A[yi, xi] * wgt
        return out, aout


def sky_light(name):
    p = os.path.join(RES, 'sky', 'light.json')
    if not os.path.exists(p):
        return None
    return json.load(open(p)).get(name)


def render(place, time, st, yaw_deg, W=640, H=400, hfov=90.0, room_r=4.0):
    """앱 RoomWorld 와 같은 규칙: tint = timeTint 밝기 × 하늘 빛깔(Worlds.outdoorTint), haze = 하늘 지평선 빛(Worlds.haze),
    가운데 띠 = min(tint·0.62 + haze·0.45, haze). 방은 반지름 room_r m 로 봄 (방 둘레 띠의 거리)"""
    sky_name = f'sky_{time}_clear'
    sky = Tex2(os.path.join(RES, 'sky', sky_name + '.jpg'))
    tint = time_tint(time, place)
    lt = sky_light(sky_name)
    if lt:
        a = np.array(lt['amb'])
        c = a / max(a.mean(), 1e-3)
        if time != 'night' and 'sun' in lt:
            sn = np.array(lt['sun'])
            c = (c + sn / max(sn.mean(), 1e-3)) / 2
        tint = c * tint.mean()
    eye = 1.6
    yaw = math.radians(yaw_deg)
    f = (W / 2) / math.tan(math.radians(hfov / 2))
    xs = (np.arange(W) + 0.5 - W / 2) / f
    ys = -(np.arange(H) + 0.5 - H / 2 * 0.86) / f            # 지평선을 조금 위로 (땅을 더 많이)
    X, Y = np.meshgrid(xs, ys)
    fwd = np.array([math.cos(yaw), 0, math.sin(yaw)])
    right = np.array([-math.sin(yaw), 0, math.cos(yaw)])
    d = fwd[None, None, :] + X[..., None] * right[None, None, :] + Y[..., None] * np.array([0, 1, 0])[None, None, :]
    d /= np.linalg.norm(d, axis=-1, keepdims=True)
    el = np.degrees(np.arcsin(np.clip(d[..., 1], -1, 1)))
    az = np.degrees(np.arctan2(d[..., 2], d[..., 0])) % 360
    pix = 1.0 / f                                             # 한 픽셀의 각(라디안)
    # 하늘 (반구, 아래쪽은 위쪽을 거울처럼 — 앱과 같음)
    v = np.abs(el) / 90
    lod_sky = np.log2(np.maximum(1e-6, pix / (2 * math.pi / 4096)))
    col, _ = sky.sample(az / 360, v, np.full(el.shape, lod_sky), wrap_v=False)
    # 먼 땅 (지름 1200m, 바닥 0.4m 아래, 한 빛)
    hz = np.array(lt['hor']) if lt else haze(time)
    far = np.array(st.get('groundFar', [0.2, 0.3, 0.14])) * tint
    down = d[..., 1] < 0
    t_far = (eye + 0.4) / np.maximum(1e-6, -d[..., 1])
    rh = t_far * np.sqrt(d[..., 0] ** 2 + d[..., 2] ** 2)
    m = down & (rh < 600)
    col[m] = (far ** 2.2)[None, :]
    # 가까운 땅 (무늬, 반지름 80m)
    gname = st.get('ground')
    gp = None
    for ext in ('.jpg', '.png'):
        p = os.path.join(RES, 'tex', gname + ext) if gname else None
        if p and os.path.exists(p):
            gp = p
    if gp:
        g = Tex2(gp)
        tile = float(st.get('groundTile', 2.0))
        t = (eye + 0.03) / np.maximum(1e-6, -d[..., 1])
        px, pz = t * d[..., 0], t * d[..., 2]
        rr = np.sqrt(px ** 2 + pz ** 2)
        mm = down & (rr < 80)
        # 픽셀이 땅에 닿는 길이(m) → 무늬 한 장의 몇 픽셀인지
        foot = t * pix / np.maximum(0.02, -d[..., 1])
        Wt = g.levels[0].shape[1]
        lod = np.log2(np.maximum(1e-6, foot / tile * Wt)) - 0.5      # 비스듬한 면 (이방성 8) 을 대강
        gc, _ = g.sample(px[mm] / tile, pz[mm] / tile, lod[mm])
        safe = tint * max(1.0, 0.3 / max(tint.max(), 1e-3))
        col[mm] = gc * (safe ** 2.2)[None, :]
    # 지평선 띠 (먼 실사 풍경만 — 가운데 장소의 큰 띠)
    for band in sorted(bands_of(place, room_r), key=lambda b: -b[1]):
        name, radius, height, base, layer = band
        bp = os.path.join(RES, 'tex', name + '.png')
        if not os.path.exists(bp):
            continue
        bt = Tex2(bp, os.path.join(RES, 'tex', name + '_a.png'))
        horiz = np.sqrt(d[..., 0] ** 2 + d[..., 2] ** 2)
        tb = radius / np.maximum(1e-6, horiz)
        yb = eye + tb * d[..., 1]                       # 바닥 기준 높이
        vb = (yb - base) / height
        mb = (vb >= 0) & (vb < 1)
        reps = 1.0 if asp.get(name, 4) == 0 else max(1, round(2 * math.pi * radius / (height * asp.get(name, 4))))
        lod_b = np.log2(np.maximum(1e-6, pix * radius / (2 * math.pi * radius / reps / bt.levels[0].shape[1])))
        bc, ba = bt.sample(az[mb] / 360 * reps, vb[mb], np.full(mb.sum(), lod_b), wrap_v=False)
        k = hz * 1.2 if layer == 0 else (np.minimum(tint * 0.62 + hz * 0.45, hz) if layer == 1 else tint)
        if layer == 2 and asp.get(name, 4) == 0 and time == 'night':
            k = np.minimum(k * 0.6, hz * 2)
        a = (ba >= 0.5).astype(float)[:, None]
        # 띠보다 가까운 땅이면 땅이 앞 (가까운 땅은 80m 안)
        cur = col[mb]
        nearer = (down & (np.sqrt((t_far * d[..., 0]) ** 2 + (t_far * d[..., 2]) ** 2) < radius))[mb] & (rr[mb] < 80) if gp else np.zeros(mb.sum(), bool)
        a[nearer] = 0
        col[mb] = cur * (1 - a) + bc * (k ** 2.2)[None, :] * a
    out = np.clip(col, 0, 1) ** (1 / 2.2)
    return (out * 255).astype(np.uint8)


asp = {}


def bands_of(place, room_r=4.0):
    """RoomWorld.swift Decor.of 의 지평선 띠 (relative 띠는 방 반지름 room_r 를 더함)"""
    s = open(os.path.join(SRC, 'RoomWorld.swift'), encoding='utf-8').read()
    body = s[s.index('static func of(_ place: String) -> Decor'):]
    body = body[:body.index('return d')]
    key = 'default:' if place == 'home' else f'case "{place}":'
    if key not in body:
        return []
    seg = body[body.index(key):]
    nxt = re.search(r'\n\s*(case "|default:)', seg[len(key):])
    seg = seg[:len(key) + nxt.start()] if nxt else seg
    out = []
    for m in re.finditer(r'Band\(tex: "(\w+)"[^)]*?radius: ([\d.]+)(, relative: true)?, height: ([\d.]+), base: ([-\d.]+), aspect: ([\d.]+), layer: (\d)(?:, nightOnly: true)?\)', seg):
        asp[m.group(1)] = float(m.group(6))
        if 'nightOnly: true' in m.group(0):
            continue                                   # 밤에만 쓰는 띠 (미리보기는 불 켜진 창 띠를 그리지 않음)
        r = float(m.group(2)) + (room_r if m.group(3) else 0)
        out.append((m.group(1), r, float(m.group(4)), float(m.group(5)), int(m.group(7))))
    return out


def previews(outdir, styles):
    os.makedirs(outdir, exist_ok=True)
    made = []
    places = [p for p in ('camp', 'forest', 'valley', 'sea', 'village', 'city') if p in styles]
    for time in ('morning', 'afternoon', 'dusk', 'night'):
        if not os.path.exists(os.path.join(RES, 'sky', f'sky_{time}_clear.jpg')):
            continue
        rows = []
        for p in places:
            a = render(p, time, styles[p], SUN_AZ)
            b = render(p, time, styles[p], SUN_AZ + 180)
            rows.append(np.concatenate([a, np.full((a.shape[0], 6, 3), 255, np.uint8), b], axis=1))
            rows.append(np.full((6, rows[-1].shape[1], 3), 255, np.uint8))
        sheet = np.concatenate(rows[:-1], axis=0)
        fn = f'preview_{time}.jpg'
        Image.fromarray(sheet).save(os.path.join(outdir, fn), quality=82, optimize=True)
        made.append((fn, places))
    return made


def contact_sheet(outdir, names, fn, cell=220, cols=6, folder='tex'):
    ims = []
    for n in names:
        for ext in ('.jpg', '.png'):
            p = os.path.join(RES, folder, n + ext)
            if os.path.exists(p):
                im = Image.open(p).convert('RGB')
                im.thumbnail((cell * 2, cell), Image.LANCZOS)
                ims.append((n, im))
                break
    if not ims:
        return None
    rows = (len(ims) + cols - 1) // cols
    cw = max(im.width for _, im in ims)
    sheet = Image.new('RGB', (cols * (cw + 6), rows * (cell + 6)), (255, 255, 255))
    for i, (n, im) in enumerate(ims):
        sheet.paste(im, ((i % cols) * (cw + 6), (i // cols) * (cell + 6)))
    sheet.save(os.path.join(outdir, fn), quality=80, optimize=True)
    return fn


def main():
    args = sys.argv[1:]
    out = None
    if '--out' in args:
        out = args[args.index('--out') + 1]
    rep, ok_all = [], True
    b = budget()
    ok, msgs = check_budget(b, update='--update-budget' in args)
    ok_all &= ok
    rep += ['## 성능 예산 (그림 메모리)', ''] + msgs + ['']
    ok, msgs, sky_rows = check_skies()
    ok_all &= ok
    rep += ['## 하늘의 해 방향 (앱 그늘 방향 135°와 같아야 함)', '', '✓ 맞음 · ✗ 20° 넘게 다름 · 점(·) 해가 또렷하지 않아 재기만 함', ''] + msgs + ['']
    if '--budget-only' not in args:
        styles = world_styles()
        lines, _ = check_scale(styles)
        rep += ['## 실사 무늬 크기 (Poly Haven 실제 크기 대비 앱에서 보이는 배율, 0.7~1.45 밖이면 !)', ''] + lines + ['']
        if out:
            made = previews(out, styles)
            rep += ['## 장면 미리보기 (줄마다 장소, 왼쪽 = 해 쪽, 오른쪽 = 반대쪽)', '']
            for fn, places in made:
                rep += [f'- {fn}: ' + ' · '.join(places)]
            try:
                import fetch_env
                cs = contact_sheet(out, sorted(fetch_env.TEXTURES.keys()), 'textures.jpg')
                if cs:
                    rep += [f'- {cs}: 실사 무늬 ' + ', '.join(sorted(fetch_env.TEXTURES.keys()))]
            except Exception as e:
                rep += [f'- 무늬 모음 실패: {e}']
            # 오려 낸 그림(나무·울타리·띠): 오후 하늘빛 위에 얹어 모양을 봄
            try:
                names = ['tree_pine', 'tree_broad', 'tree_twisted', 'pine_branch', 'leaf_clump', 'palm_frond',
                         'barrier_camp', 'barrier_forest', 'barrier_valley', 'barrier_sea', 'barrier_village', 'barrier_city',
                         'photo_pines', 'photo_broad', 'far_city', 'far_city_night', 'far_islands', 'pano_hills', 'pano_peaks']
                cells = []
                for n in names:
                    pth = os.path.join(RES, 'tex', n + '.png'); pa = os.path.join(RES, 'tex', n + '_a.png')
                    if not (os.path.exists(pth) and os.path.exists(pa)):
                        continue
                    im = Image.open(pth).convert('RGB'); al = Image.open(pa).convert('L').resize(im.size)
                    bg = Image.new('RGB', im.size, (24, 30, 52) if 'night' in n else (150, 182, 222))
                    bg.paste(im, (0, 0), al)
                    bg.thumbnail((600, 300), Image.LANCZOS)
                    cells.append(bg)
                if cells:
                    cols = 3
                    cw = max(c.width for c in cells); ch = max(c.height for c in cells)
                    sheet = Image.new('RGB', (cols * (cw + 6), ((len(cells) + cols - 1) // cols) * (ch + 6)), (255, 255, 255))
                    for i, c in enumerate(cells):
                        sheet.paste(c, ((i % cols) * (cw + 6), (i // cols) * (ch + 6)))
                    sheet.save(os.path.join(out, 'cutouts.jpg'), quality=80, optimize=True)
                    rep += ['- cutouts.jpg: ' + ', '.join(n for n in names if os.path.exists(os.path.join(RES, 'tex', n + '.png')))]
            except Exception as e:
                rep += [f'- 오려 낸 그림 모음 실패: {e}']
            skies = sorted(f[:-4] for f in os.listdir(os.path.join(RES, 'sky')) if f.startswith('sky_') and f.endswith('.jpg'))
            cs = contact_sheet(out, skies, 'skies.jpg', cell=120, cols=4, folder='sky')
            if cs:
                rep += [f'- {cs}: ' + ', '.join(skies)]
    text = '\n'.join(rep)
    print(text)
    if out:
        with open(os.path.join(out, 'REPORT.md'), 'w', encoding='utf-8') as f:
            f.write('# 사실감 점검 결과 (tools/check/realism.py 가 만듦 — 손으로 고치지 않음)\n\n' + text + '\n')
    if not ok_all:
        print('\n사실감·성능 점검 실패', file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()

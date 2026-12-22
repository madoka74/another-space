#!/usr/bin/env python3
"""360° 실사 사진에서 '숲 가장자리 띠'를 오려 보는 시험 (사실감 점검에서 손으로 부름).

  python3 tools/check/treeline_try.py <출력 폴더> <Poly Haven HDRI id> ...

사진마다 고도 EL_LO~EL_HI 줄을 잘라, 하늘(밝고 푸르거나 흰 곳)을 지운 띠를 만들고
<출력 폴더>/treeline_<id>.jpg 에 [원래 줄 / 오린 띠를 오후 하늘 위에 / 가림(흰 = 보임)] 을 세로로 붙여 저장.
쓸 만한 사진을 고른 뒤 make_assets.py 의 photo_treeline 이 같은 방법으로 앱 띠를 만듦."""
import os, sys
_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path = [p for p in sys.path if os.path.abspath(p or '.') != _HERE]
ROOT = os.path.abspath(os.path.join(_HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import numpy as np
from PIL import Image

EL_LO, EL_HI = -6.0, 42.0


def key_sky(a):
    """a: 0~1 RGB (위 = 높은 고도). 하늘일수록 1 인 값"""
    L = a[..., 0] * 0.299 + a[..., 1] * 0.587 + a[..., 2] * 0.114
    mx, mn = a.max(axis=2), a.min(axis=2)
    sat = (mx - mn) / np.maximum(mx, 1e-3)
    blue = a[..., 2] - a[..., 0]
    # 하늘: 밝고(위쪽 밝은 곳 기준), 푸르거나 흰빛(채도 낮음). 잎·줄기는 어둡거나 초록·갈색
    top = np.quantile(L, 0.98)
    bright = np.clip((L - top * 0.62) / (top * 0.18), 0, 1)
    hue_ok = np.clip((blue + 0.02) / 0.06, 0, 1) * 0.6 + np.clip((0.25 - sat) / 0.15, 0, 1) * 0.4
    green = np.clip((a[..., 1] - np.maximum(a[..., 0], a[..., 2]) - 0.01) / 0.04, 0, 1)
    return np.clip(bright * np.clip(hue_ok, 0, 1) * (1 - green), 0, 1)


def band(path, W=4096):
    im = Image.open(path).convert('RGB')
    W0, H0 = im.size
    y0 = int((0.5 - EL_HI / 180) * H0); y1 = int((0.5 - EL_LO / 180) * H0)
    crop = im.crop((0, y0, W0, y1))
    h = int(round(crop.height * W / W0))
    crop = crop.resize((W, h), Image.LANCZOS)
    a = np.asarray(crop).astype(np.float32) / 255
    s = key_sky(a)
    # 하늘 판정을 조금 넓혀 밝은 테두리(하늘빛 번짐)를 지움 → 잎 가장자리가 하얗게 남지 않게
    from PIL import ImageFilter
    sm = np.asarray(Image.fromarray((s * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(3))).astype(np.float32) / 255
    alpha = 1 - sm
    # 지평선 아래(고도 0° 아래)는 모두 보임 (땅)
    el = EL_HI - (np.arange(h) + 0.5) / h * (EL_HI - EL_LO)
    alpha[el < 0] = 1
    return a, alpha


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    import fetch_env
    skyp = os.path.join(ROOT, 'ios', 'AnotherSpace', 'Resources', 'sky', 'sky_afternoon_clear.jpg')
    sky = np.asarray(Image.open(skyp).convert('RGB')).astype(np.float32) / 255 if os.path.exists(skyp) else None
    for pid in sys.argv[2:]:
        p = fetch_env.sky_path(pid)
        if not fetch_env.get(fetch_env.sky_url(pid), p):
            print('못 받음', pid)
            continue
        a, al = band(p)
        h, w = al.shape
        bg = np.ones_like(a) * np.array([0.55, 0.7, 0.92])
        if sky is not None:
            sh = sky.shape[0]
            rows = int(sh * EL_HI / 90)
            s2 = np.asarray(Image.fromarray((sky[sh - rows:] * 255).astype(np.uint8)).resize((w, int(h * EL_HI / (EL_HI - EL_LO))))).astype(np.float32) / 255
            bg[:s2.shape[0]] = s2
        comp = a * al[..., None] + bg * (1 - al[..., None])
        sheet = np.concatenate([a, comp, np.repeat(al[..., None], 3, axis=2)], axis=0)
        # 가로 4096 를 두 줄로 접어 보기 쉽게
        half = w // 2
        sheet = np.concatenate([sheet[:, :half], np.ones((8, half, 3)), sheet[:, half:half * 2]], axis=0)
        Image.fromarray((np.clip(sheet, 0, 1) * 255).astype(np.uint8)).resize((half // 2, sheet.shape[0] // 2), Image.LANCZOS) \
            .save(os.path.join(out, f'treeline_{pid}.jpg'), quality=80, optimize=True)
        print('띠 시험:', pid, a.shape)


if __name__ == '__main__':
    main()

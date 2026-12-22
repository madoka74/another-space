#!/usr/bin/env python3
"""Poly Haven 실사 무늬 후보 모음 (사실감 점검에서 손으로 부름) — 바꿀 무늬를 고를 때 실제 크기와 모습을 나란히 봄.

  python3 tools/check/ph_candidates.py <출력 폴더> <분류>[:최소m-최대m] ...
  예) python3 tools/check/ph_candidates.py docs/realism grass:1-5 sand:1-5 rock:1-5

분류마다 Poly Haven 무늬 중 실제 가로 크기가 범위 안인 것을 내려받기 수가 많은 순으로 최대 24개 모아
<출력 폴더>/candidates_<분류>.jpg (작은 그림 + id·실제 크기) 와 candidates.json 을 만듦."""
import io, json, os, sys, urllib.request
from PIL import Image, ImageDraw

UA = {'User-Agent': 'AnotherSpace-build/1.0'}


def get(url, raw=False):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=40) as r:
        data = r.read()
    return data if raw else json.loads(data)


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    allj = {}
    global ALL
    ALL = get('https://api.polyhaven.com/assets?t=textures')
    for spec in sys.argv[2:]:
        cat, _, rng = spec.partition(':')
        lo, hi = (float(x) for x in (rng or '1-5').split('-'))
        rows = []
        for pid, a in ALL.items():
            if cat not in a.get('categories', []) and cat not in a.get('tags', []) and cat not in pid:
                continue
            d = a.get('dimensions')
            if not d:
                continue
            w = d[0] / 1000
            if lo <= w <= hi:
                rows.append((a.get('download_count', 0), pid, d[0] / 1000, d[1] / 1000, a.get('thumbnail_url')))
        rows.sort(reverse=True)
        rows = rows[:24]
        allj[cat] = [dict(id=p, w=w, h=h, downloads=n) for n, p, w, h, _ in rows]
        cell = 200
        cols = 6
        sheet = Image.new('RGB', (cols * (cell + 4), ((len(rows) + cols - 1) // cols) * (cell + 22)), (255, 255, 255))
        dr = ImageDraw.Draw(sheet)
        for i, (n, pid, w, h, th) in enumerate(rows):
            x, y = (i % cols) * (cell + 4), (i // cols) * (cell + 22)
            try:
                im = Image.open(io.BytesIO(get(th or f'https://cdn.polyhaven.com/asset_img/thumbs/{pid}.png?width=256&height=256', raw=True))).convert('RGB')
                im = im.resize((cell, cell), Image.LANCZOS)
                sheet.paste(im, (x, y))
            except Exception as e:
                dr.text((x + 4, y + 90), f'thumb fail {e}'[:30], fill=(200, 0, 0))
            dr.text((x + 2, y + cell + 4), f'{pid[:24]} {w:g}x{h:g}m', fill=(0, 0, 0))
        if rows:
            sheet.save(os.path.join(out, f'candidates_{cat}.jpg'), quality=82, optimize=True)
        print(cat, len(rows), [r[1] for r in rows])
    with open(os.path.join(out, 'candidates.json'), 'w') as f:
        json.dump(allj, f, indent=1)


if __name__ == '__main__':
    main()

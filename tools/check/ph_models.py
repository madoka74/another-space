#!/usr/bin/env python3
"""Poly Haven 3D 모델의 잎·가지 그림 후보 모음 (사실감 점검에서 손으로 부름).

  python3 tools/check/ph_models.py <출력 폴더> <분류> ...   예) trees plants

앱의 나무는 줄기 + 잎 판(pine_branch·leaf_clump·palm_frond, 직접 그린 그림)이라, 실사 잎 판으로 바꿀 수 있는지 보려고
분류마다 모델(내려받기 많은 순 최대 12개)의 1k 무늬 중 잎·가지로 보이는 것(diff + alpha/opacity)을 하늘빛 위에 얹어
<출력 폴더>/models_<분류>.jpg 와 models.json(모델·무늬 이름·크기) 을 만듦. 앱에는 아무것도 넣지 않음."""
import os, sys
_HERE = os.path.dirname(os.path.abspath(__file__))                  # 이 폴더의 warnings.py 가 파이썬 기본 warnings 를 가리지 않게
sys.path = [p for p in sys.path if os.path.abspath(p or '.') != _HERE]
import io, json, urllib.request
from PIL import Image, ImageDraw

UA = {'User-Agent': 'AnotherSpace-build/1.0'}
SKY = (150, 180, 214)


def get(url, raw=False):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
        data = r.read()
    return data if raw else json.loads(data)


def textures(pid):
    """1k gltf 의 무늬 파일 {경로: url}"""
    f = get(f'https://api.polyhaven.com/files/{pid}')
    g = f.get('gltf', {}).get('1k', {}).get('gltf', {})
    return {k: v['url'] for k, v in g.get('include', {}).items() if k.lower().endswith(('.jpg', '.png'))}


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    M = get('https://api.polyhaven.com/assets?t=models')
    allj = {}
    for cat in sys.argv[2:]:
        rows = sorted(((a.get('download_count', 0), pid) for pid, a in M.items()
                       if cat in a.get('categories', []) or cat in a.get('tags', [])), reverse=True)[:12]
        cells = []
        allj[cat] = []
        for _, pid in rows:
            try:
                tx = textures(pid)
            except Exception as e:
                print(pid, 'files fail', e)
                continue
            diffs = [k for k in tx if '_diff' in k.lower() or 'diffuse' in k.lower() or 'albedo' in k.lower()]
            info = dict(id=pid, maps=sorted(tx))
            for d in diffs:
                stem = d.lower().split('_diff')[0]
                alpha = next((k for k in tx if k.lower().startswith(stem) and any(s in k.lower() for s in ('alpha', 'opacity', 'mask'))), None)
                try:
                    im = Image.open(io.BytesIO(get(tx[d], raw=True)))
                    if alpha:
                        a = Image.open(io.BytesIO(get(tx[alpha], raw=True))).convert('L').resize(im.size)
                    elif im.mode in ('RGBA', 'LA'):
                        a = im.getchannel('A')
                    else:
                        a = None
                    rgb = im.convert('RGB')
                    if a is not None:
                        bg = Image.new('RGB', rgb.size, SKY)
                        bg.paste(rgb, mask=a)
                        rgb = bg
                    cells.append((f'{pid}: {os.path.basename(d)}{" +a" if a is not None else ""}', rgb.resize((300, 300), Image.LANCZOS)))
                except Exception as e:
                    print(pid, d, 'fail', e)
            allj[cat].append(info)
            print(pid, len(diffs), sorted(tx))
        if cells:
            cols = 5
            sheet = Image.new('RGB', (cols * 304, ((len(cells) + cols - 1) // cols) * 324), (255, 255, 255))
            dr = ImageDraw.Draw(sheet)
            for i, (label, im) in enumerate(cells):
                x, y = (i % cols) * 304, (i // cols) * 324
                sheet.paste(im, (x, y))
                dr.text((x + 2, y + 304), label[:48], fill=(0, 0, 0))
            sheet.save(os.path.join(out, f'models_{cat}.jpg'), quality=82, optimize=True)
    with open(os.path.join(out, 'models.json'), 'w') as f:
        json.dump(allj, f, indent=1)


if __name__ == '__main__':
    main()

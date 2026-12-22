#!/usr/bin/env python3
"""앱 코드가 이름으로 부르는 그림·소리 파일이 앱에 실제로 담기는지 (빌드 때 그림 재료를 만든 뒤에 돌림).

  python3 tools/check/res_check.py [Resources 폴더]   (기본 ios/AnotherSpace/Resources)

그림·소리를 못 찾으면 앱은 멈추지 않고 조용히 빈 색·무음으로 넘어감 → 화면만 봐서는 알기 어려워 여기서 잡음.
코드에 글자 그대로 적힌 이름만 검사함 (이름을 이어 붙여 만드는 곳은 검사 밖 — 개수만 알려 줌).
 - Tex.get/particle/inked/unlit/cutout("이름", folder: "폴더") → 폴더(기본 tex)/이름.png|jpg
 - 고양이·강아지·네온 mat("이름"), 해파리 stripMat("이름") → tex/이름
 - WorldStyle(floor:/wall:/prop:/barrier:/ground: "이름") → tex/이름
 - Bundle.main.url(forResource: "이름", withExtension: "확장자", subdirectory: "폴더")
 - Sfx.play/playHead("이름"), playLoop("이름") → sfx/이름.wav
"""
import os, re, sys, glob
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from swiftlex import tokens

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
SRC = os.path.join(ROOT, 'ios', 'AnotherSpace')

TEXCALL = {'get', 'particle', 'inked', 'unlit', 'cutout'}
LOCALMAT = {('HomeCat.swift', 'mat'), ('HomeDog.swift', 'mat'), ('Neon.swift', 'mat'), ('Jellyfish.swift', 'stripMat')}
STYLE = {'floor', 'wall', 'prop', 'barrier', 'ground'}
SFX = {'play', 'playHead'}


def call_args(toks, i):
    """toks[i] 가 여는 괄호일 때 (맨 위 깊이 인자 토큰 목록들, 끝 위치)"""
    depth, args, cur, j = 0, [], [], i
    while j < len(toks):
        t = toks[j]
        if t[0] == 'open':
            depth += 1
            if depth == 1: j += 1; continue
        elif t[0] == 'close':
            depth -= 1
            if depth == 0: break
        if depth == 1 and t[0] == 'op' and t[1] == ',':
            args.append(cur); cur = []
        else:
            cur.append(t)
        j += 1
    if cur: args.append(cur)
    return args, j


def label(arg):
    return arg[0][1] if len(arg) >= 3 and arg[0][0] == 'id' and arg[1] == ('op', ':', arg[1][2]) else None


def lit(arg):
    """인자가 글자 그대로의 문자열이면 그 값 (이어 붙이기·보간이면 None)"""
    a = arg[2:] if label(arg) else arg
    if len(a) == 1 and a[0][0] == 'str' and not a[0][1].startswith('\\('):
        return a[0][1]
    return None


def refs():
    out, dynamic = [], 0
    for p in sorted(glob.glob(os.path.join(SRC, '*.swift'))):
        fn = os.path.basename(p)
        toks = tokens(open(p, encoding='utf-8').read())
        for i, t in enumerate(toks[:-1]):
            if toks[i + 1][:2] != ('open', '('): continue
            if t[0] != 'id': continue
            name = t[1]
            prev = toks[i - 1] if i else None
            prev2 = toks[i - 2] if i > 1 else None
            on_tex = prev and prev[:2] == ('op', '.') and prev2 and prev2[:2] == ('id', 'Tex')
            on_sfx = prev and prev[:2] == ('op', '.') and prev2 and prev2[:2] == ('id', 'Sfx')
            args, _ = call_args(toks, i + 1)
            if not args: continue
            where = f'{fn}:{t[2]}'
            if (on_tex and name in TEXCALL) or ((fn, name) in LOCALMAT and not (prev and prev[:2] == ('id', 'func'))):
                v = lit(args[0])
                folder = 'tex'
                for a in args[1:]:
                    if label(a) == 'folder':
                        folder = lit(a) or '?'
                if v is None or folder == '?': dynamic += 1; continue
                if folder == 'file': continue
                out.append((folder, v, ('png', 'jpg'), where))
            elif name == 'WorldStyle':
                for a in args:
                    if label(a) in STYLE:
                        v = lit(a)
                        if v: out.append(('tex', v, ('png', 'jpg'), where))
            elif (on_sfx and name in SFX) or (fn == 'Campfire.swift' and name == 'playLoop' and not (prev and prev[:2] == ('id', 'func'))):
                v = lit(args[0])
                if v is None: dynamic += 1; continue
                out.append(('sfx', v, ('wav',), where))
            elif name == 'url' and any(label(a) == 'forResource' for a in args):
                d = {label(a): lit(a) for a in args if label(a)}
                if d.get('forResource') is None or d.get('subdirectory') is None or d.get('withExtension') is None:
                    dynamic += 1; continue
                out.append((d['subdirectory'], d['forResource'], (d['withExtension'],), where))
    # 하늘 그림: Worlds.skyName(time:weather:) 이 만드는 이름 전부 (sky_<시간>_<날씨 갈래>)
    w = open(os.path.join(SRC, 'Worlds.swift'), encoding='utf-8').read()
    body = re.search(r'static func skyName\(.*?\n    \}', w, re.S)
    times = re.findall(r'id: "([a-z]+)"', re.search(r'static let times: \[AxisItem\] = \[(.*?)\n    \]', w, re.S).group(1))
    if body:
        for cond in sorted(set(re.findall(r'cond = "([a-z]+)"', body.group(0)))):
            for t in times:
                out.append(('sky', f'sky_{t}_{cond}', ('png', 'jpg'), 'Worlds.swift skyName'))
    return out, dynamic


def main():
    res = sys.argv[1] if len(sys.argv) > 1 else os.path.join(SRC, 'Resources')
    # 앱 안 폴더 이름 → 저장소 폴더 (project.yml 과 같음)
    folders = {'tex': os.path.join(res, 'tex'), 'sky': os.path.join(res, 'sky'), 'sfx': os.path.join(res, 'sfx'),
               'model': os.path.join(res, 'model'), 'art': os.path.join(res, 'art')}
    rs, dynamic = refs()
    miss = {}
    for folder, name, exts, where in rs:
        d = folders.get(folder)
        if d is None:
            if folder in ('',): continue
            miss.setdefault((folder, name), []).append(where + ' (앱에 담는 폴더가 아님)'); continue
        if folder == 'art' and not os.path.isdir(d): continue            # 명화는 받을 수 있을 때만 (없어도 빌드함)
        if not any(os.path.exists(os.path.join(d, f'{name}.{e}')) for e in exts):
            miss.setdefault((folder, name), []).append(where)
    print(f'이름으로 부르는 그림·소리 {len(rs)}곳 ({len({(a, b) for a, b, _, _ in rs})}가지) 검사, 이름을 만들어 쓰는 곳 {dynamic}곳은 검사 밖')
    if miss:
        for (folder, name), ws in sorted(miss.items()):
            print(f'✗ {folder}/{name} 없음 — {", ".join(ws[:4])}{" …" if len(ws) > 4 else ""}')
        print(f'\n앱에 없는 파일 {len(miss)}가지 (앱은 멈추지 않고 그 그림·소리만 빠짐)')
        sys.exit(1)
    print('모두 있음')


if __name__ == '__main__':
    main()

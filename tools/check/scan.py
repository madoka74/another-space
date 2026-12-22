#!/usr/bin/env python3
"""어나더 스페이스 정적 검사 (리눅스에서도 돎 — 맥·빌드 없이).

  python3 tools/check/scan.py            → 검사, 실패하면 종료 코드 1
  python3 tools/check/scan.py --update   → 위험 표현 기준값(scan_baseline.json)을 지금 코드로 다시 씀

검사 항목
 1. 사전(dictionary) 글자 그대로 쓴 것에 같은 키가 두 번 → 앱이 그 줄에 처음 닿는 순간 멈춤(크래시)
 2. Dictionary(uniqueKeysWithValues:) — 키가 겹치면 크래시. 쓰인 곳을 기준값과 비교(새로 생기면 실패)
 3. 강제 꺼내기(!)·try!·as!·randomElement()! — 파일별 개수가 기준값보다 늘면 실패 (새 코드에 생기면 검토하게)
 4. 저장소의 JSON 파일이 모두 읽히는지
 5. 엠비언트 소리 목록(sounds/manifest.json) × 장소·날씨·시간 — 앱의 고르는 규칙(AmbientSound.swift)과 같은 순서로
    소리가 하나라도 잡히는지 표로 (정보용, 실패 아님)
"""
import json, os, re, sys, glob
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from swiftlex import tokens

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
SRC = os.path.join(ROOT, 'ios', 'AnotherSpace')
BASE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'scan_baseline.json')


def swift_files():
    return sorted(glob.glob(os.path.join(SRC, '**', '*.swift'), recursive=True))


def rel(p):
    return os.path.relpath(p, ROOT)


# ── 1. 사전 글자 그대로의 겹친 키 ──
def dict_dups(path, toks):
    errs = []
    stack = []                      # 여는 괄호 위치
    for idx, t in enumerate(toks):
        if t[0] == 'open':
            stack.append(idx)
        elif t[0] == 'close' and stack:
            s = stack.pop()
            if toks[s][1] == '[' and t[1] == ']':
                errs += _check_group(path, toks, s + 1, idx)
    return errs


def _check_group(path, toks, a, b):
    # 맨 위 깊이에서 쉼표로 나눔
    elems, depth, cur = [], 0, []
    for t in toks[a:b]:
        if t[0] == 'open': depth += 1
        elif t[0] == 'close': depth -= 1
        if depth == 0 and t == ('op', ',', t[2]):
            elems.append(cur); cur = []
        else:
            cur.append(t)
    if cur: elems.append(cur)
    keys = []
    for e in elems:
        d, colon = 0, None
        for k, t in enumerate(e):
            if t[0] == 'open': d += 1
            elif t[0] == 'close': d -= 1
            elif d == 0 and t[0] == 'op' and t[1] == '?': colon = None; break
            elif d == 0 and t[0] == 'op' and t[1] == ':' and colon is None: colon = k
        if colon is None or colon == 0: return []           # 사전이 아님 (배열·타입·삼항식)
        key = e[:colon]
        if len(key) == 1 and key[0][0] in ('str', 'num') and not key[0][1].startswith('\\('):
            keys.append((key[0][0] + ':' + key[0][1], key[0][2]))
        elif len(key) == 2 and key[0] == ('op', '.', key[0][2]) and key[1][0] == 'id':
            keys.append(('case:.' + key[1][1], key[1][2]))
        elif len(key) == 2 and key[0][0] == 'op' and key[0][1] == '-' and key[1][0] == 'num':
            keys.append(('num:-' + key[1][1], key[1][2]))
        else:
            return []                                        # 키가 글자 그대로가 아니면 이 검사 밖
    seen, errs = {}, []
    for k, ln in keys:
        if k in seen:
            errs.append(f'{rel(path)}:{ln}: 사전에 같은 키 {k.split(":", 1)[1]!r} 가 두 번 (처음 {seen[k]}줄) — 실행하면 크래시')
        else:
            seen[k] = ln
    return errs


# ── 2·3. 위험 표현 개수 ──
RISKY = {
    'force_unwrap': None,                      # 토큰으로 셈
    'try!': re.compile(r'\btry!'),
    'as!': re.compile(r'\bas!'),
    'uniqueKeysWithValues': re.compile(r'uniqueKeysWithValues'),
}


def risky_counts(path, toks, src_nocomment):
    c = {}
    # 강제 꺼내기: 식 뒤에 바로 붙은 '!' (이름·닫는 괄호 다음, 다음 토큰이 = 가 아님). != 는 다른 토큰
    n = 0
    for i in range(1, len(toks)):
        t, p = toks[i], toks[i - 1]
        if t[0] == 'op' and t[1] == '!' and (p[0] in ('id', 'str') or (p[0] == 'close' and p[1] in ')]')):
            if p[0] == 'id' and p[1] in ('try', 'as', 'return', 'in', 'if', 'guard', 'while', 'case', 'where', 'let', 'var'):
                continue
            n += 1
    c['force_unwrap'] = n
    for k, rx in RISKY.items():
        if rx is not None:
            c[k] = len(rx.findall(src_nocomment))
    return c


def strip_comments(toks):
    return ' '.join(v for k, v, _ in toks if k != 'str')


# ── 4. JSON ──
def json_errors():
    errs = []
    for p in glob.glob(os.path.join(ROOT, '**', '*.json'), recursive=True):
        if '/.git/' in p or '/node_modules/' in p: continue
        try:
            with open(p, encoding='utf-8') as f: json.load(f)
        except Exception as e:
            errs.append(f'{rel(p)}: JSON을 읽을 수 없음 — {e}')
    return errs


# ── 5. 소리 표 ──
def sound_table():
    mp = os.path.join(ROOT, 'sounds', 'manifest.json')
    if not os.path.exists(mp): return ['(sounds/manifest.json 없음 — 소리 표 건너뜀)']
    m = json.load(open(mp, encoding='utf-8'))
    src = open(os.path.join(SRC, 'Worlds.swift'), encoding='utf-8').read()
    amb = open(os.path.join(SRC, 'AmbientSound.swift'), encoding='utf-8').read()
    def ids(name):
        blk = re.search(r'static let ' + name + r': \[AxisItem\] = \[(.*?)\n    \]', src, re.S).group(1)
        return re.findall(r'id: "([a-z]+)"', blk)
    places, weathers, times = ids('places'), ids('weathers'), ids('times')
    def fb(name):
        blk = re.search(r'static let ' + name + r': \[String: \[String\]\] = \[(.*?)\]\n', amb, re.S).group(1)
        return {k: re.findall(r'"([a-z]+)"', v) for k, v in re.findall(r'"([a-z]+)": \[([^\]]*)\]', blk)}
    tfb, pfb = fb('timeFallback'), fb('placeFallback')
    beds = m.get('beds', {})
    out = ['장소 × 시간 바탕 소리 (앱과 같은 대신 쓰기 순서): ✓ 그대로 · ~ 비슷한 것으로 · ✗ 없음']
    out.append('        ' + ' '.join(f'{t[:5]:>6}' for t in times))
    missing = []
    for p in places:
        row = []
        for t in times:
            hit = None
            for pp in [p] + pfb.get(p, []):
                for tt in [t] + tfb.get(t, []):
                    if beds.get(f'{pp}.{tt}'):
                        hit = (pp, tt); break
                if hit: break
            row.append('     ✓' if hit == (p, t) else ('     ~' if hit else '     ✗'))
            if not hit: missing.append(f'{p}.{t}')
        out.append(f'{p:>8}' + ' '.join(row))
    amb_src = open(os.path.join(SRC, 'AmbientSound.swift'), encoding='utf-8').read()
    silent = set(re.findall(r'if r\.place == "([a-z]+)" \{ status = nil; pools\[r\.id\] = \[\]; return \}', amb_src))
    if silent:
        out.append('앱이 일부러 바탕 소리를 끄는 장소: ' + ', '.join(sorted(silent)) + ' (AmbientSound.swift)')
    missing = [m for m in missing if m.split('.')[0] not in silent]
    if missing:
        out.append('바탕 소리가 하나도 안 잡히는 조합: ' + ', '.join(missing))
    return out


def main():
    update = '--update' in sys.argv
    errs, counts = [], {}
    for p in swift_files():
        src = open(p, encoding='utf-8').read()
        toks = tokens(src)
        errs += dict_dups(p, toks)
        counts[rel(p)] = risky_counts(p, toks, strip_comments(toks))
    errs += json_errors()

    if update or not os.path.exists(BASE):
        json.dump(counts, open(BASE, 'w', encoding='utf-8'), ensure_ascii=False, indent=1, sort_keys=True)
        print(f'기준값을 썼어요: {rel(BASE)}')
    base = json.load(open(BASE, encoding='utf-8'))
    grew = []
    for f, c in sorted(counts.items()):
        b = base.get(f, {})
        for k, v in c.items():
            if v > b.get(k, 0):
                grew.append(f'{f}: {k} {b.get(k, 0)} → {v} (늘었음 — 새로 쓴 곳이 안전한지 보고, 괜찮으면 --update)')
    total = {k: sum(c[k] for c in counts.values()) for k in RISKY}
    print('위험 표현 합계:', ', '.join(f'{k} {v}' for k, v in total.items()))
    print()
    for line in sound_table(): print(line)
    print()
    for e in errs + grew: print('✗', e)
    if errs or grew:
        print(f'\n실패 {len(errs) + len(grew)}건'); sys.exit(1)
    print('정적 검사 통과')


if __name__ == '__main__':
    main()

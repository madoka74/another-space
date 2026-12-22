#!/usr/bin/env python3
"""xcodebuild 로그에서 앱 코드의 컴파일 경고(동시성 검사 포함)를 모아 기준값과 비교.

  python3 tools/check/warnings.py build.log [--summary 파일] [--out warnings.txt] [--update]

- 경고는 (파일, 내용) 으로 묶어 셈 (줄 번호는 코드를 고치면 바뀌니 기준에서 뺌)
- 기준값(tools/check/warn_baseline.json)보다 늘어난 경고가 있으면 실패 → 새 코드가 새 경고를 만들면 빌드 전에 잡힘
- 기준값이 없으면 지금 것을 보여 주기만 함 (처음 한 번)
- 빌드 자체가 실패(error:)하면 실패
"""
import json, os, re, sys
from collections import Counter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
BASE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'warn_baseline.json')
LINE = re.compile(r'^(?P<path>/[^:]*?/ios/AnotherSpace/(?P<file>[^:]+\.swift)):(?P<ln>\d+):(?:\d+:)? (?P<kind>warning|error): (?P<msg>.*)$')


def main():
    args = sys.argv[1:]
    log = args[0]
    def opt(name):
        return args[args.index(name) + 1] if name in args else None
    summary, out, update = opt('--summary'), opt('--out'), '--update' in args
    seen, errors, full = Counter(), [], {}
    for line in open(log, encoding='utf-8', errors='replace'):
        m = LINE.match(line.strip())
        if not m: continue
        msg = re.sub(r' \[#\w+\]$', '', m['msg'].strip())          # 끝의 [#분류] 표시 뺌
        key = m['file'] + ': ' + msg
        if m['kind'] == 'error':
            errors.append(f"{m['file']}:{m['ln']}: {m['msg']}"); continue
        loc = f"{m['file']}:{m['ln']}"
        if loc in full.setdefault(key, []): continue          # 같은 줄 같은 경고가 여러 번 찍힘 (아키텍처·단계마다)
        full[key].append(loc)
        seen[key] += 1
    succeeded = any('BUILD SUCCEEDED' in l for l in open(log, encoding='utf-8', errors='replace'))
    lines = []
    lines.append(f'### 컴파일 경고: {sum(seen.values())}개 ({len(seen)}가지)')
    cat = Counter()
    for k, n in seen.items():
        msg = k.split(': ', 1)[1]
        c = ('동시성' if re.search(r'Sendable|actor|isolat|concurren|data race|MainActor|nonisolated', msg, re.I) else
             '쓰지 않는 값' if re.search(r'never (used|mutated)|unused|was never', msg, re.I) else
             '사라질 기능' if re.search(r'deprecated', msg, re.I) else '그 밖')
        cat[c] += n
    lines.append('갈래: ' + ', '.join(f'{c} {n}' for c, n in cat.most_common()))
    base = json.load(open(BASE, encoding='utf-8')) if os.path.exists(BASE) else None
    grew = []
    if base is not None:
        for k, n in sorted(seen.items()):
            if n > base.get(k, 0):
                grew.append(f'{k}  ({base.get(k, 0)} → {n}) @ {", ".join(full[k][:5])}')
    if errors:
        lines.append('\n✗ 컴파일 오류'); lines += errors[:40]
    elif not succeeded:
        lines.append('\n✗ 빌드가 끝나지 않음 (BUILD SUCCEEDED 없음)')
    if grew:
        lines.append(f'\n✗ 기준보다 늘어난 경고 {len(grew)}가지'); lines += grew[:60]
    lines.append('\n모든 경고 (개수  파일: 내용  @ 줄):')
    for k in sorted(seen): lines.append(f'{seen[k]:4d}  {k}  @ {", ".join(full[k][:8])}')
    report = '\n'.join(lines)
    print(report)
    with open(out or os.devnull, 'w', encoding='utf-8') as f:
        for k in sorted(seen): f.write(f'{seen[k]:4d}  {k}  @ {", ".join(full[k][:8])}\n')
    if summary:
        with open(summary, 'a', encoding='utf-8') as f: f.write(report + '\n')
    if base is None:
        print('\n--- 기준값 후보 (tools/check/warn_baseline.json 으로 저장하면 됨) ---')
        print(json.dumps(dict(sorted(seen.items())), ensure_ascii=False, indent=1))
        print('--- 끝 ---')
    if update or base is None:
        json.dump(dict(sorted(seen.items())), open(BASE if update else (out or 'warnings') + '.baseline.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    if errors or not succeeded or grew:
        sys.exit(1)


if __name__ == '__main__':
    main()

"""작은 Swift 토큰 나누기 (검사 도구용). 문자열·주석을 정확히 건너뛰고 괄호 짝을 맞춤.
완전한 파서는 아님 — 문자열 안의 보간 \\( … ) 은 한 문자열 토큰으로 묶음."""
import re

TOK = re.compile(r'''
  (?P<ws>\s+)
| (?P<lc>//[^\n]*)
| (?P<num>0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)
| (?P<id>[A-Za-z_][A-Za-z0-9_]*|`[^`]+`)
| (?P<op>\.\.\.|\.\.<|->|==|!=|<=|>=|&&|\|\||\?\?|[-+*/%<>=!&|^~?:;,.@#$\\])
| (?P<br>[()\[\]{}])
''', re.X)


def tokens(src):
    """(종류, 값, 줄번호) 목록. 종류: str, num, id, op, open, close"""
    out = []
    i, n, line = 0, len(src), 1
    while i < n:
        c = src[i]
        if src.startswith('/*', i):                       # 겹칠 수 있는 블록 주석
            depth, j = 1, i + 2
            while j < n and depth:
                if src.startswith('/*', j): depth += 1; j += 2
                elif src.startswith('*/', j): depth -= 1; j += 2
                else: j += 1
            line += src.count('\n', i, j); i = j; continue
        if c == '"' or (c == '#' and re.match(r'#+"', src[i:])):
            j, val, start = _string(src, i)
            out.append(('str', val, line)); line += src.count('\n', i, j); i = j; continue
        m = TOK.match(src, i)
        if not m:
            i += 1; continue
        k = m.lastgroup; v = m.group()
        if k == 'br':
            out.append(('open' if v in '([{' else 'close', v, line))
        elif k not in ('ws', 'lc'):
            out.append((k, v, line))
        line += v.count('\n'); i = m.end()
    return out


def _string(src, i):
    """문자열 끝 위치와 (보간 없는 경우) 내용. 보간이 있으면 값 앞에 '\\(' 표시"""
    hashes = 0
    while src[i] == '#': hashes += 1; i += 1
    multi = src.startswith('"""', i)
    q = '"""' if multi else '"'
    j = i + len(q)
    close = q + '#' * hashes
    esc = '\\' + '#' * hashes
    buf = []
    interp = False
    while j < len(src):
        if src.startswith(close, j):
            j += len(close); break
        if src.startswith(esc, j):
            k = j + len(esc)
            if k < len(src) and src[k] == '(':                 # 보간: 괄호 짝 맞춰 건너뜀 (안에 문자열이 올 수 있음)
                interp = True
                depth, k = 1, k + 1
                while k < len(src) and depth:
                    if src[k] == '"':
                        k, _, _ = _string(src, k); continue
                    if src[k] == '(': depth += 1
                    elif src[k] == ')': depth -= 1
                    k += 1
                j = k; continue
            buf.append(src[j:k + 1]); j = k + 1; continue
        buf.append(src[j]); j += 1
    val = ''.join(buf)
    return j, ('\\(' + val if interp else val), None

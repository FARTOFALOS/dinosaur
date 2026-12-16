# -*- coding: utf-8 -*-
# Модель условий приёмки: verify.ps1 Test-Files (стр. 47-57) против sync.ps1 Test-Edition (стр. 150-159) @ 3b1e002.
import sys, json, hashlib, re
LAST = '## 6. Что остаётся после разговора'
def sha(b): return hashlib.sha256(b).hexdigest()
def blob(b): return hashlib.sha1(b'blob %d\0' % len(b) + b).hexdigest()
def verify_ok(v, core, con):
    try:
        c = [sha(core) == str(v.get('core_sha256') or '').lower() if v.get('core_sha256') else False,
             len(core) == int(v.get('core_bytes') or 0),
             blob(core) == v.get('core_git_blob'),
             (sha(con) == str(v.get('connect_sha256')).lower()) if v.get('connect_sha256') else False,
             blob(con) == v.get('connect_git_blob'),
             LAST in core.decode('utf-8', 'replace'),
             'commit_sha' not in v]
        return all(c)
    except Exception: return False
def sync_ok(v, core, con):
    cs = str(v.get('core_sha256') or ''); ns = str(v.get('connect_sha256') or '')
    if not re.fullmatch('[0-9a-fA-F]{64}', cs): return False
    if sha(core) != cs.lower(): return False
    if ns and sha(con) != ns.lower(): return False
    if LAST not in core.decode('utf-8', 'replace'): return False
    return True
core = open(sys.argv[1], 'rb').read(); con = open(sys.argv[2], 'rb').read(); v0 = json.loads(open(sys.argv[3], encoding='utf-8').read())
def V(**kw):
    v = dict(v0); 
    for k, x in kw.items():
        if x is None: v.pop(k, None)
        else: v[k] = x
    return v
i = core.find(LAST.encode()) + len(LAST.encode()); trunc = core[:i] + b'\n'
cases = [
 ('исходный комплект', v0, core, con),
 ('к ядру добавлен байт, манифест прежний', v0, core + b'x', con),
 ('нет connect_sha256', V(connect_sha256=None), core, con),
 ('CONNECT.md изменён, нет connect_sha256', V(connect_sha256=None), core, con + b'x'),
 ('core_bytes меньше на 1', V(core_bytes=v0['core_bytes'] - 1), core, con),
 ('ядро изменено, SHA и размер пересчитаны, git-blob старый', V(core_sha256=sha(core + b'\n'), core_bytes=len(core) + 1), core + b'\n', con),
 ('раздел 6 обрезан после заголовка, манифест пересчитан полностью', V(core_sha256=sha(trunc), core_bytes=len(trunc), core_git_blob=blob(trunc)), trunc, con),
 ('CONNECT.md изменён, connect_sha256 прежний', v0, core, con + b'x'),
 ('core_sha256 в верхнем регистре', V(core_sha256=v0['core_sha256'].upper()), core, con),
 ('нет core_sha256', V(core_sha256=None), core, con),
]
print('%-62s %-8s %-8s' % ('вариант', 'verify', 'sync'))
for name, v, c, n in cases:
    # для варианта 4 подставляем изменённый CONNECT
    print('%-62s %-8s %-8s' % (name, 'принят' if verify_ok(v, c, n) else 'отказ', 'принят' if sync_ok(v, c, n) else 'отказ'))

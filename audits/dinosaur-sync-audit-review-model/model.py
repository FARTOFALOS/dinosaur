# -*- coding: utf-8 -*-
"""
Независимая модель логики tools/sync.ps1 (Dinosaur, коммит 3b1e002) на Python.
Это НЕ прогон PowerShell: моделируются только ветвления (Invoke-Sync, Update-Targets,
Get-HookText, Invoke-Install, Invoke-Uninstall, Set-ClaudeHook, Set-CodexHook) по чтению кода.
Номера строк в комментариях — tools/sync.ps1 @ 3b1e002.
Запуск: python3 -I model.py <путь к AGENTS.md> <путь к CONNECT.md> <путь к VERSION.json>
"""
import sys, json, hashlib, copy, re

LAST = '## 6. Что остаётся после разговора'

def sha(b): return hashlib.sha256(b).hexdigest()

class Kill(BaseException):
    """Процесс убит (таймаут хука, выход из системы): дальше код не выполняется, catch не срабатывает."""

class PSError(Exception):
    pass

class World:
    def __init__(self, agents, connect, version):
        self.files = {}            # путь -> bytes
        self.remote_refs = {}      # 'main' -> commit
        self.editions = {}         # commit -> {'VERSION.json':..., 'AGENTS.md':..., 'CONNECT.md':...}
        self.offline = False
        self.t = 1_000_000         # секунды «часов»
        self.faults = set()        # точки внедрения сбоев
        self.run_value = {}        # имитация HKCU Run
        self.base = (agents, connect, version)
        self.backups = {}          # имя папки -> {'manifest':..., 'files':{id: bytes}}
        self.backup_seq = 0
        self.root = 'ROOT'
    # --- время ---
    def tick(self, s=1): self.t += s
    def now_iso(self): return 'T%d' % self.t
    # --- сбои ---
    def fault(self, point):
        if ('kill', point) in self.faults: raise Kill(point)
        if ('err', point) in self.faults: raise PSError('injected:' + point)

def make_edition(w, commit, core, version='2.0', drop_connect_sha=False, corrupt=False):
    agents, connect, vjson = w.base
    v = json.loads(vjson)
    v['version'] = version; v['core_sha256'] = sha(core); v['core_bytes'] = len(core)
    # как в run.ps1:43-53 — git-blob НЕ пересчитывается
    if drop_connect_sha: v.pop('connect_sha256', None)
    write = core + ('\nподмена\n'.encode() if corrupt else b'')
    w.editions[commit] = {'VERSION.json': json.dumps(v, ensure_ascii=False).encode(), 'AGENTS.md': write, 'CONNECT.md': connect}

# ---------------- sync.ps1 ----------------
class Sync:
    def __init__(self, w, mode='Sync', tag='', root=None, claude='CLAUDE', codex='CODEX',
                 catalog=None, no_claude_hook=False, no_codex_hook=False, no_run_key=False):
        self.w = w; self.mode = mode; self.tag = tag
        self.root = root or w.root; self.claude = claude; self.codex = codex
        self.catalog = catalog; self.no_claude_hook = no_claude_hook
        self.no_codex_hook = no_codex_hook; self.no_run_key = no_run_key
        self.meta_path = self.root + '/meta.json'
    # 88-93
    def read_json(self, p):
        b = self.w.files.get(p)
        if b is None: return None
        t = b.decode('utf-8')
        if not t.strip(): return None
        return json.loads(t)          # бросает на повреждённом JSON
    def target_path(self, name):      # 209-212
        return self.claude + '/CLAUDE.md' if name == 'claude' else self.codex + '/AGENTS.md'
    def get_meta(self):               # 166-174
        m = self.read_json(self.meta_path)
        if m is None: m = {}
        for k in ('commit','version','core_sha256','verified_at','fetched_at','last_attempt_at','last_result','original_backup'):
            m.setdefault(k, None)
        if not m.get('targets'): m['targets'] = {}
        return m
    def save_meta(self, m):           # 176
        self.w.fault('save_meta')
        self.w.files[self.meta_path] = json.dumps(m, ensure_ascii=False).encode()
    def stored_core(self, m):         # 178-184
        if not m['commit']: return None
        b = self.w.files.get('%s/store/%s/AGENTS.md' % (self.root, m['commit']))
        if b is not None and sha(b) == m['core_sha256']: return b
        return None
    def remote_commit(self):          # 128-139
        if self.w.offline: raise PSError('offline')
        c = self.w.remote_refs['main']
        if not re.fullmatch('[0-9a-f]{40}', c): raise PSError('неожиданный ответ')
        return c
    def remote_file(self, c, n):      # 141-148
        e = self.w.editions.get(c)
        if e is None or n not in e: raise PSError('нет файла ' + n)
        return e[n]
    def test_edition(self, ver, core, con):   # 150-159
        v = json.loads(ver.decode('utf-8'))
        cs = str(v.get('core_sha256') or ''); ns = str(v.get('connect_sha256') or '')
        if not re.fullmatch('[0-9a-fA-F]{64}', cs): raise PSError('VERSION.json без core_sha256')
        if sha(core) != cs.lower(): raise PSError('hash_mismatch: core')
        if ns and sha(con) != ns.lower(): raise PSError('hash_mismatch: connect')
        if LAST not in core.decode('utf-8', 'replace'): raise PSError('hash_mismatch: нет раздела 6')
        return v
    def save_edition(self, c, ver, cor, con):  # 186-192
        for n, b in (('VERSION.json', ver), ('CONNECT.md', con), ('AGENTS.md', cor)):
            self.w.files['%s/store/%s/%s' % (self.root, c, n)] = b
    def rendered(self, name, m, core):  # 214-247: заголовок зависит от этих полей
        route = ('каталог %s\n' % m.get('catalog')) if m.get('catalog') else ''
        h = ('<!-- dinosaur:managed %s/bin/sync.ps1 -->\n# Dinosaur (%s)\nИсточник FARTOFALOS/dinosaur main коммит %s версия %s sha %s загружена и сверена %s\n%s---\n\n'
             % (self.root, name, m['commit'], m['version'], m['core_sha256'], m['fetched_at'], route))
        return h.encode('utf-8') + core
    def update_targets(self, m, core, install_now):   # 255-282
        report = []
        for name in ('claude', 'codex'):
            path = self.target_path(name)
            t = m['targets'].get(name)
            if not install_now and (t is None or not t.get('installed')): continue
            if t is None: t = {}; m['targets'][name] = t
            want = self.rendered(name, m, core); wsha = sha(want)
            cur = self.w.files.get(path); cur = sha(cur) if cur is not None else None
            prev = t.get('rendered_sha')
            if cur == wsha: state = 'current'
            elif install_now and not t.get('installed'):
                self.w.fault('write:' + name); self.w.files[path] = want; state = 'written'
            elif cur is None:
                self.w.fault('write:' + name); self.w.files[path] = want; state = 'restored'
            elif prev and cur == prev:
                self.w.fault('write:' + name); self.w.files[path] = want; state = 'updated'
            else: state = 'local_edit'
            if state != 'local_edit': t['rendered_sha'] = wsha
            if state in ('written', 'restored', 'updated'):
                t['written_at'] = self.w.now_iso(); t['written_ticks'] = self.w.t
                self.w.fault('after_write:' + name)
            t['installed'] = True; t['path'] = path; t['state'] = state
            if name == 'codex' and (self.codex + '/AGENTS.override.md') in self.w.files: state += ',override_present'
            report.append('%s=%s' % (name, state))
        return report
    def invoke_sync(self):            # 286-332
        m = self.get_meta()
        if self.mode == 'Install' and self.catalog: m['catalog'] = self.catalog
        res = dict(fetch='', reason='', changed=False, old_commit=m['commit'], commit=m['commit'],
                   version=m['version'], verified_at=m['verified_at'], targets=[], copy=False, recent_write=False)
        core = self.stored_core(m)
        now0 = self.w.now_iso(); m['last_attempt_at'] = now0
        try:
            commit = self.remote_commit()
            if core is not None and commit == m['commit']:
                res['fetch'] = 'ok'
            else:
                ver = self.remote_file(commit, 'VERSION.json'); cor = self.remote_file(commit, 'AGENTS.md'); con = self.remote_file(commit, 'CONNECT.md')
                v = self.test_edition(ver, cor, con)
                self.save_edition(commit, ver, cor, con)
                m['commit'] = commit; m['version'] = str(v.get('version')); m['core_sha256'] = sha(cor); m['fetched_at'] = now0
                core = cor; res['changed'] = True; res['fetch'] = 'ok'
            m['verified_at'] = now0; m['last_result'] = 'ok'
        except PSError as e:
            msg = str(e); res['fetch'] = 'hash_mismatch' if msg.startswith('hash_mismatch') else 'error'
            res['reason'] = msg; m['last_result'] = res['fetch'] + ': ' + msg
        res['commit'] = m['commit']; res['version'] = m['version']; res['verified_at'] = m['verified_at']
        if core is not None:
            res['copy'] = True
            res['targets'] = self.update_targets(m, core, self.mode == 'Install')
            client = 'codex' if self.tag == 'dinosaur-codex' else 'claude'
            ct = m['targets'].get(client) or {}
            wt = ct.get('written_ticks')
            if wt and (self.w.t - int(wt)) < 120: res['recent_write'] = True
        self.save_meta(m)
        return res
    def hook_text(self, r):           # 339-366
        tgt = ', '.join(r['targets'])
        if not r['copy']: return 'NO_TEXT: полного проверенного текста ядра нет'
        if self.tag == 'dinosaur-codex':
            if not re.search('codex=(current|updated|written|restored)', tgt) or re.search('override_present|over_32k', tgt):
                return 'CODEX_NOT_CONFIRMED: загрузка полного текста в Codex не подтверждена (%s)' % tgt
            if r['fetch'] != 'ok': return 'COPY: нет свежей сверки … «🦕 Динозавр · копия»'
            return 'FRESH: сверено сейчас (Codex: сопоставь заголовок)'
        if 'claude=local_edit' in tgt:
            return 'LOCAL_EDIT: CLAUDE.md изменён вручную … отметку не ставить'
        if r['fetch'] == 'ok' and (r['changed'] or re.search('claude=(updated|restored|written)', tgt) or r['recent_write']):
            if r['old_commit'] and r['old_commit'] != r['commit']:
                return 'REREAD: редакция ядра сменилась только что (%s → %s)' % (r['old_commit'][:7], r['commit'][:7])
            return 'REREAD: файл CLAUDE.md записан только что'
        if r['fetch'] == 'ok': return 'FRESH: сверено сейчас — main совпадает с загруженной в эту сессию копией; «🦕 Динозавр» допустима'
        return 'COPY: сверка не удалась … В сессии ранее проверенная копия … «🦕 Динозавр · копия»'
    def run_hook(self):               # 535-541
        try:
            r = self.invoke_sync(); return self.hook_text(r)
        except PSError as e:
            return 'FAILED: механизм сверки дал сбой (%s)' % e
    # ---- установка/откат ----
    def new_backup(self, tag):        # 424-444
        self.w.backup_seq += 1
        d = '%s/backups/%03d-%s' % (self.root, self.w.backup_seq, tag)
        man = {'files': []}; files = {}
        for id_, p in (('claude_md', self.claude + '/CLAUDE.md'), ('claude_settings', self.claude + '/settings.json'),
                       ('codex_hooks', self.codex + '/hooks.json'), ('codex_agents', self.codex + '/AGENTS.md')):
            ex = p in self.w.files
            man['files'].append({'id': id_, 'path': p, 'existed': ex})
            if ex: files[id_] = self.w.files[p]
        self.w.backups[d] = {'manifest': man, 'files': files}
        return d
    def hook_cmd(self, tag='dinosaur-sync'):   # 370-373
        return 'powershell.exe -File "%s/bin/sync.ps1" -Mode Hook -Root "%s" -ClaudeHome "%s" -CodexHome "%s" -TimeoutSec 5 -Tag %s' % (self.root, self.root, self.claude, self.codex, tag)
    def set_claude_hook(self, add):   # 399-422
        p = self.claude + '/settings.json'
        s = self.read_json(p)
        if s is None:
            if not add: return 'absent'
            s = {}
        hooks = s.get('hooks')
        if hooks is None:
            if not add: return 'absent'
            hooks = {}; s['hooks'] = hooks
        ss = [g for g in (hooks.get('SessionStart') or []) if g is not None]
        mine = lambda g: any(h and 'dinosaur-sync' in str(h.get('command', '')) for h in (g.get('hooks') or []))
        others = [g for g in ss if not mine(g)]
        has = len(others) != len(ss)
        if add:
            cmd = self.hook_cmd(); entry = {'hooks': [{'type': 'command', 'command': cmd, 'timeout': 30}]}
            cur = [g for g in ss if mine(g)]
            if len(cur) == 1 and len(cur[0]['hooks']) == 1 and cur[0]['hooks'][0]['command'] == cmd: return 'present'
            hooks['SessionStart'] = others + [entry]
        else:
            if not has: return 'absent'
            if others: hooks['SessionStart'] = others
            else: hooks.pop('SessionStart', None)
            if not hooks: s.pop('hooks', None)
        self.w.files[p] = json.dumps(s, ensure_ascii=False).encode()
        return 'added' if add else 'removed'
    def codex_body(self):             # 375-386 (тело зависит от путей и от ConvertTo-Json конкретной версии PowerShell)
        return json.dumps({'description': 'Dinosaur SessionStart', 'hooks': {'SessionStart': [{'matcher': 'startup|resume|clear|compact|fork', 'hooks': [{'type': 'command', 'command': self.hook_cmd('dinosaur-codex'), 'timeout': 30}]}]}}).encode()
    def set_codex_hook(self, add):    # 375-397
        p = self.codex + '/hooks.json'; body = self.codex_body()
        if p in self.w.files:
            if self.w.files[p] != body: return 'kept_existing'
            if add: return 'present_review_with_/hooks'
            del self.w.files[p]; return 'removed'
        if not add: return 'absent'
        self.w.files[p] = body; return 'added_review_with_/hooks'
    def install(self):                # 466-495
        m = self.get_meta()
        backup = self.new_backup('install')
        r = self.invoke_sync()
        if not r['copy']: raise PSError('установка остановлена: нет проверенной копии')
        m = self.get_meta()
        if not m['original_backup']: m['original_backup'] = backup; self.save_meta(m)
        hook = 'skipped'
        if not self.no_claude_hook: hook = self.set_claude_hook(True)
        if not self.no_codex_hook: hook += ', codex=' + self.set_codex_hook(True)
        run = 'skipped'
        if not self.no_run_key:
            val = 'powershell.exe ... -Root "%s"' % self.root
            run = 'present' if self.w.run_value.get('DinosaurSync') == val else 'set'
            self.w.run_value['DinosaurSync'] = val
        return dict(sync=r, hook=hook, run=run, backup=backup)
    def uninstall(self):              # 497-523
        m = self.get_meta()
        cur = self.new_backup('uninstall')
        orig = m['original_backup']
        man = self.w.backups.get(orig, {}).get('manifest') if orig else None
        out = []
        for name, id_ in (('claude', 'claude_md'), ('codex', 'codex_agents')):
            t = m['targets'].get(name)
            if t is None or not t.get('installed'): out.append(name + '=not_installed'); continue
            path = self.target_path(name)
            cb = self.w.files.get(path); s = sha(cb) if cb is not None else None
            if s and s != t.get('rendered_sha'): out.append(name + '=kept_local_edit'); t['installed'] = False; continue
            e = None
            if man:
                lst = [f for f in man['files'] if f['id'] == id_]
                e = lst[0] if lst else None
            if e and e['existed']:
                self.w.files[path] = self.w.backups[orig]['files'][id_]; out.append(name + '=restored')
            elif s:
                del self.w.files[path]; out.append(name + '=removed')
            else: out.append(name + '=absent')
            t['installed'] = False
        if not self.no_claude_hook: out.append('hook=' + self.set_claude_hook(False))
        if not self.no_codex_hook: out.append('codex_hook=' + self.set_codex_hook(False))
        if not self.no_run_key:
            if 'DinosaurSync' in self.w.run_value: del self.w.run_value['DinosaurSync']; out.append('run=removed')
            else: out.append('run=absent')
        self.save_meta(m)
        return out
    def main(self):                   # 527-583 (без мьютекса)
        if self.mode == 'Hook': return self.run_hook()
        if self.mode == 'Install': return self.install()
        if self.mode == 'Uninstall': return self.uninstall()
        r = self.invoke_sync()
        code = 3 if r['fetch'] == 'hash_mismatch' else 2 if not r['copy'] else 1 if r['fetch'] != 'ok' else 0
        return r, code

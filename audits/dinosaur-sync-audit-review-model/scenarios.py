# -*- coding: utf-8 -*-
import sys, json, hashlib, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from model import World, Sync, make_edition, sha, Kill, PSError

agents = open(sys.argv[1], 'rb').read(); connect = open(sys.argv[2], 'rb').read(); vjson = open(sys.argv[3], 'rb').read().decode('utf-8')
C1, C2, C3, C4 = '1'*40, '2'*40, '3'*40, '4'*40
core1 = agents; core2 = agents + '\n<!-- тестовая редакция -->\n'.encode()
results = []
def check(cond, name): results.append((bool(cond), name)); print(('ok   ' if cond else 'FAIL ') + name)

def new_world():
    w = World(agents, connect, vjson)
    make_edition(w, C1, core1, '2.0'); make_edition(w, C2, core2, '2.0-test'); make_edition(w, C3, core2, '2.0-bad', corrupt=True)
    w.remote_refs['main'] = C1
    return w
def S(w, mode, **kw): w.tick(1); return Sync(w, mode, **kw).main()

print('=== A. Повтор сценария tools/tests/run.ps1 на модели (проверка верности модели) ===')
w = new_world()
old = '# старая пользовательская память\n'.encode()
w.files['CLAUDE/CLAUDE.md'] = old
w.files['CLAUDE/settings.json'] = b'{"outputStyle":"x","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo other"}]}],"Stop":[{"hooks":[{"type":"command","command":"echo stop"}]}]}}'
w.offline = True
check(S(w, 'Hook').startswith('NO_TEXT'), 't1 без копии и сети: «полного текста нет»')
try: S(w, 'Install'); ok = False
except PSError: ok = True
check(ok and w.files['CLAUDE/CLAUDE.md'] == old and 'CODEX/AGENTS.md' not in w.files, 't1 установка без копии отказывает, файлы не тронуты')
w.offline = False
S(w, 'Install')
cm = w.files['CLAUDE/CLAUDE.md']
check(cm.endswith(core1) and cm.startswith(b'<!-- dinosaur:managed'), 't2 CLAUDE.md = заголовок + ядро')
s = json.loads(w.files['CLAUDE/settings.json']); ss = s['hooks']['SessionStart']
check(s['outputStyle'] == 'x' and len(s['hooks']['Stop']) == 1 and len(ss) == 2, 't2 посторонние настройки и чужой хук сохранены')
check(S(w, 'Hook', tag='dinosaur-codex').startswith('FRESH'), 't2 хук Codex: «сверено сейчас»')
m = json.loads(w.files['ROOT/meta.json']); bk = m['original_backup']
check(w.backups[bk]['files']['claude_md'] == old, 't2 исходный CLAUDE.md в резервной копии')
h1 = sha(w.files['CLAUDE/CLAUDE.md']); h2 = sha(w.files['CODEX/AGENTS.md'])
S(w, 'Install'); r, code = S(w, 'Sync')
check(sha(w.files['CLAUDE/CLAUDE.md']) == h1 and sha(w.files['CODEX/AGENTS.md']) == h2 and code == 0 and 'claude=current' in r['targets'], 't3 идемпотентность')
check(S(w, 'Hook').startswith('REREAD'), 't4 сразу после записи хук просит перечитать')
m = json.loads(w.files['ROOT/meta.json']); m['targets']['claude']['written_ticks'] = 0; w.files['ROOT/meta.json'] = json.dumps(m).encode()
check(S(w, 'Hook').startswith('FRESH'), 't4 старая запись → «сверено сейчас»')
w.remote_refs['main'] = C2
check('сменилась' in S(w, 'Hook'), 't5 смена редакции')
check('тестовая редакция'.encode() in w.files['CLAUDE/CLAUDE.md'] and 'тестовая редакция'.encode() in w.files['CODEX/AGENTS.md'], 't5 оба файла обновлены')
w.remote_refs['main'] = C3; before = w.files['CLAUDE/CLAUDE.md']
r, code = S(w, 'Sync'); m = json.loads(w.files['ROOT/meta.json'])
check(code == 3 and w.files['CLAUDE/CLAUDE.md'] == before and m['commit'] == C2 and not any(k.startswith('ROOT/store/' + C3) for k in w.files), 't6 повреждённый хэш отвергнут')
w.offline = True
check(S(w, 'Hook').startswith('COPY') and w.files['CLAUDE/CLAUDE.md'] == before, 't7 без сети: «копия»')
r, code = S(w, 'Sync'); check(code == 1, 't7 без сети Sync: код 1')
w.offline = False
w.files['CODEX/AGENTS.md'] += '\nручная правка\n'.encode(); edited = w.files['CODEX/AGENTS.md']
w.files['CODEX/AGENTS.override.md'] = b''
w.remote_refs['main'] = C1
r, code = S(w, 'Sync')
check(w.files['CODEX/AGENTS.md'] == edited and any(t.startswith('codex=local_edit') for t in r['targets']) and any('override_present' in t for t in r['targets']), 't8 ручная правка Codex и override обнаружены')
check(S(w, 'Hook', tag='dinosaur-codex').startswith('CODEX_NOT_CONFIRMED'), 't8 хук Codex не подтверждает')
check('тестовая редакция'.encode() not in w.files['CLAUDE/CLAUDE.md'], 't8 CLAUDE.md вернулся к c1')
saved = w.files['CLAUDE/CLAUDE.md']; w.files['CLAUDE/CLAUDE.md'] = saved + '\nправка\n'.encode()
check(S(w, 'Hook').startswith('LOCAL_EDIT'), 't8 хук предупреждает о ручной правке')
w.files['CLAUDE/CLAUDE.md'] = saved
m = json.loads(w.files['ROOT/meta.json']); w.files['ROOT/store/%s/AGENTS.md' % m['commit']] += b'x'
r, code = S(w, 'Sync'); check(code == 0 and w.files['ROOT/store/%s/AGENTS.md' % C1] == core1, 't9 испорченная копия в store восстановлена')
out = S(w, 'Uninstall')
s = json.loads(w.files['CLAUDE/settings.json'])
check(w.files['CLAUDE/CLAUDE.md'] == old and w.files['CODEX/AGENTS.md'] == edited and len(s['hooks']['SessionStart']) == 1 and 'DinosaurSync' not in w.run_value and 'CODEX/hooks.json' not in w.files, 't10 первый откат')
w.files['CODEX/hooks.json'] = b'{"hooks":{"SessionStart":[]}}'; orig_hooks = w.files['CODEX/hooks.json']
codex_before_second_install = w.files['CODEX/AGENTS.md']
res = S(w, 'Install', catalog='test-owner/sample-index')
check('kept_existing' in res['hook'] and w.files['CODEX/hooks.json'] == orig_hooks, 't10 чужой hooks.json сохранён')
r, code = S(w, 'Sync'); check(code == 0 and b'test-owner/sample-index' in w.files['CLAUDE/CLAUDE.md'], 't10 адрес каталога в файлах')
out = S(w, 'Uninstall'); print('     второй откат:', out)
check(w.files['CODEX/hooks.json'] == orig_hooks, 't10 второй откат сохранил чужие хуки Codex')
print('--- Не проверяется в run.ps1, но следует из модели того же сценария:')
print('     Codex AGENTS.md до второй установки: %d байт (ручная правка пользователя)' % len(codex_before_second_install))
print('     Codex AGENTS.md после второго отката:', 'ФАЙЛ УДАЛЁН' if 'CODEX/AGENTS.md' not in w.files else ('%d байт' % len(w.files['CODEX/AGENTS.md'])))
print('     original_backup всё ещё указывает на архив первой установки:', json.loads(w.files['ROOT/meta.json'])['original_backup'])
passed = sum(1 for c, _ in results if c); print('Итог модели run.ps1: %d/%d условий совпали' % (passed, len(results)))

print('\n=== B. Два цикла A → установить → удалить → B → установить → удалить ===')
w = new_world(); w.files['CLAUDE/CLAUDE.md'] = b'A: user text'
S(w, 'Install'); S(w, 'Uninstall'); print('     после 1-го отката:', w.files['CLAUDE/CLAUDE.md'])
w.files['CLAUDE/CLAUDE.md'] = b'B: newer user text'
S(w, 'Install'); S(w, 'Uninstall'); print('     после 2-го отката:', w.files.get('CLAUDE/CLAUDE.md'), '(ожидалось B)')

print('\n=== C. Нет манифеста исходного архива ===')
w = new_world(); w.files['CLAUDE/CLAUDE.md'] = b'A: user text'
S(w, 'Install'); w.backups.clear()
print('     откат:', S(w, 'Uninstall'), '| CLAUDE.md:', w.files.get('CLAUDE/CLAUDE.md', 'НЕТ ФАЙЛА'))

print('\n=== D. Прерывание между записью CLAUDE.md и сохранением meta.json ===')
for kind in ('kill', 'err'):
    w = new_world(); S(w, 'Install')
    m = json.loads(w.files['ROOT/meta.json']); m['targets']['claude']['written_ticks'] = 0; w.files['ROOT/meta.json'] = json.dumps(m).encode()
    make_edition(w, C4, core2, '2.1'); w.remote_refs['main'] = C4
    w.faults = {(kind, 'save_meta')}
    try: msg = S(w, 'Hook')
    except Kill: msg = '(процесс убит, вывода нет)'
    w.faults = set()
    print('     [%s] запуск со сбоем:' % kind, msg)
    for i in range(3):
        w.tick(300); print('     следующий хук:', S(w, 'Hook'))
    make_edition(w, C2, core1, '2.2'); w.remote_refs['main'] = C2; w.tick(300)
    print('     ещё одна новая редакция в main:', S(w, 'Hook'), '| CLAUDE.md получил её:', w.files['CLAUDE/CLAUDE.md'].endswith(core1) and b'2.2' in w.files['CLAUDE/CLAUDE.md'])

print('\n=== E. Сбой записи Codex при первой установке, затем повторная установка и откат ===')
w = new_world(); w.files['CLAUDE/CLAUDE.md'] = b'A: user text'
w.faults = {('err', 'write:codex')}
try: S(w, 'Install')
except PSError as e: print('     1-я установка упала:', e)
w.faults = set(); w.tick(5)
S(w, 'Install'); S(w, 'Uninstall')
print('     после отката CLAUDE.md начинается с:', w.files['CLAUDE/CLAUDE.md'][:40], '(ожидалось A: user text)')

print('\n=== F. Нет сети + CLAUDE.md удалён до старта сессии ===')
w = new_world(); S(w, 'Install')
m = json.loads(w.files['ROOT/meta.json']); m['targets']['claude']['written_ticks'] = 0; w.files['ROOT/meta.json'] = json.dumps(m).encode()
del w.files['CLAUDE/CLAUDE.md']; w.offline = True
print('     хук:', S(w, 'Hook'))
print('     (сессия стартовала без CLAUDE.md; файл восстановлен хуком только сейчас)')

print('\n=== G. В main изменился только README (ядро то же) ===')
w = new_world(); S(w, 'Install')
m = json.loads(w.files['ROOT/meta.json']); m['targets']['claude']['written_ticks'] = 0; w.files['ROOT/meta.json'] = json.dumps(m).encode()
make_edition(w, C4, core1, '2.0'); w.remote_refs['main'] = C4
print('     хук:', S(w, 'Hook'))

print('\n=== H. В группе Claude SessionStart рядом с хуком Dinosaur — команда пользователя ===')
w = new_world(); S(w, 'Install')
s = json.loads(w.files['CLAUDE/settings.json'])
for g in s['hooks']['SessionStart']:
    if 'dinosaur-sync' in g['hooks'][0]['command']: g['hooks'].append({'type': 'command', 'command': 'user-own-startup-script'})
w.files['CLAUDE/settings.json'] = json.dumps(s).encode()
S(w, 'Install')
print('     после повторной установки команды:', [h['command'][:24] for g in json.loads(w.files['CLAUDE/settings.json'])['hooks']['SessionStart'] for h in g['hooks']])

print('\n=== I. Откат с другими параметрами путей: хук Codex остаётся ===')
w = new_world(); S(w, 'Install')
w.tick(1); out = Sync(w, 'Uninstall', codex='CODEX', claude='CLAUDE', root='ROOT').main()
print('     обычный откат:', out)
w = new_world(); S(w, 'Install')
w.tick(1); out = Sync(w, 'Uninstall', root='ROOT_other').main()
print('     откат с другим -Root:', out, '| hooks.json Codex остался:', 'CODEX/hooks.json' in w.files)

print('\n=== J. Хук Claude после отката, если хук остался (например, -NoClaudeHook при откате) ===')
w = new_world(); w.files['CLAUDE/CLAUDE.md'] = b'A: user text'; S(w, 'Install')
w.tick(1); Sync(w, 'Uninstall', no_claude_hook=True).main()
m = json.loads(w.files['ROOT/meta.json'])
w.tick(300); print('     хук:', S(w, 'Hook'), '| CLAUDE.md сейчас:', w.files['CLAUDE/CLAUDE.md'][:14])

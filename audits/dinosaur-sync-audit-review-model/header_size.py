# -*- coding: utf-8 -*-
# Оценка размера управляемого файла (Get-Rendered, sync.ps1:214-247) для Codex: заголовок + ядро.
import sys, re
src = open(sys.argv[1], encoding='utf-8-sig').read()
core = open(sys.argv[2], 'rb').read()
lines = src.split('\n')
# Вырезаем here-string 228-242 (1-based) и текст хуков 224/226
h = '\n'.join(lines[228:241])   # строки 229..241
hook_claude = re.search(r"'(Хук запуска сессии[^']*)'", lines[223]).group(1)
hook_codex = re.search(r"'(Сверка при входе[^']*)'", lines[225]).group(1)
route_m = re.search(r'"(- Для задачи с проектом[^"]*)`n"', lines[218]).group(1)
binp = 'X:/LocalAppData/someuser/Dinosaur/bin/sync.ps1'
def render(tool, hook, route):
    t = h
    rep = {'$bin': binp, '$tool': tool, '$Repo': 'FARTOFALOS/dinosaur', '$Ref': 'main', '$short': '3b1e002',
           '$($m.commit)': '3b1e002522c08fe4a98c57b80f0f5da0aa317409', '$($m.version)': '2.0',
           '$($m.core_sha256)': 'd60aea3c582f612eef9d360445be6b5e044cad69b0764d97c2cd794f92dddc8a',
           '$($m.fetched_at)': '2026-12-16T16:58:48Z', '$hook': hook, '${route}': route}
    for k, v in rep.items(): t = t.replace(k, v)
    return t.encode('utf-8') + b'\n' + core
for name, hook in (('Claude Code', hook_claude), ('Codex', hook_codex)):
    for route in ('', route_m.replace('$index', 'owner/catalog') + '\n'):
        b = render(name, hook, route)
        print('%-12s каталог=%-3s размер %6d байт, запас до 32768: %5d' % (name, 'да' if route else 'нет', len(b), 32768 - len(b)))

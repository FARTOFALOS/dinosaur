# Карта репозиториев

Список взят через `gh repo list FARTOFALOS` 15.12.2026; обновлён 16.12.2026 (Dinosaur: открытое ядро; каталог перенесён из закрытого `dinosaur-private` сюда, в публичный `dinosaur/catalog`). Локальные папки найдены на ноутбуке владельца (Windows) в тот же день; `%USERPROFILE%` — домашняя папка пользователя. Ветка `dev` в этот день была во всех 13 репозиториях; `docs/DECISIONS.md` был только в `dr-idr`.

| Репозиторий | Доступ | О чём | Локальная папка |
|---|---|---|---|
| [dr-idr](https://github.com/FARTOFALOS/dr-idr) | публичный | DR/IDR Lab: 20 лет истории NQ/ES/YM, рабочий экран 23.5 с кластерами по живой сессии TradingView, голос, исследования метода DR/IDR | `%USERPROFILE%\Claude\dr-idr` (рабочие копии ещё в `.worktrees\`, `.claude\worktrees\` и `%USERPROFILE%\.codex\worktrees\*\dr-idr`) |
| [volatility-indicator](https://github.com/FARTOFALOS/volatility-indicator) | приватный | Индикатор начала волатильности на NQ M1. Спецификация, архив эксперимента и дальнейшая самостоятельная разработка | клонировать по необходимости |
| [voice](https://github.com/FARTOFALOS/voice) | приватный | Голосовой журнал трейдера: речь владельца за торговый день, привязанная к рынку, позиции и действиям; здесь же выводы агентов | `D:\voice` (из неё работает служба журнала: не сбрасывать и не переключать) |
| [tv-palette](https://github.com/FARTOFALOS/tv-palette) | приватный | Тёмная палитра TradingView Desktop, версии Pine-скриптов, приёмник моста DR Lab 23.5 | `%USERPROFILE%\Claude\tv-palette` |
| [TRADING](https://github.com/FARTOFALOS/TRADING) | приватный | Скрипт `90.pine` (ICT 90-минутные циклы, SMT, узлы) и история его версий из TradingView; скрипт «Кластеры DR» | рабочая: `%USERPROFILE%\Claude\Projects\90`; старые копии от июня 2026: `%USERPROFILE%\Claude\TRADING`, `%USERPROFILE%\Documents\GitHub\TRADING`. ⚠ В настройке remote этой папки сохранён токен: адрес remote никуда не копировать и не выводить. |
| [RIZ](https://github.com/FARTOFALOS/RIZ) | приватный | Pine v6 индикатор RIZ MTF (Raid Imbalance Zones) для скальпинга NQ на минутных ТФ | не найдена на ноутбуке |
| [HEKTO](https://github.com/FARTOFALOS/HEKTO) | публичный | Система поведенческого анализа трейдера: цепочка решения от мысли о сетапе до исхода сделки. Голосовой журнал с 24.12.2026 живёт в `voice` | `%USERPROFILE%\Documents\GitHub\HEKTO` |
| [haq-stack](https://github.com/FARTOFALOS/haq-stack) | приватный | Стек спецификаций HAQ: HOS / ECF / HCR / Harness, канон под управлением ECF | `%USERPROFILE%\Claude\Adaptive Program Operating System (APOS)` |
| [g2-market-research](https://github.com/FARTOFALOS/g2-market-research) | приватный | G-2: исследование структуры рынка NQ по конституции и ECF | `D:\Claude\g2-market-research` |
| [g3-market-research](https://github.com/FARTOFALOS/g3-market-research) | публичный | G3: совместное исследование рынка вокруг RIZ на ~20 годах минутной ленты ES/NQ/YM | `D:\Claude\g3-market-research` |
| [agent-skills](https://github.com/FARTOFALOS/agent-skills) | публичный | Набор навыков (skills) для агентов и установщик `install.ps1` | `%USERPROFILE%\agent-skills` |
| [modul](https://github.com/FARTOFALOS/modul) | публичный | Модуль агентской торговли: панель защиты MNQ для NinjaTrader 8, перенос индикаторов, стек 23.5 → NinjaTrader → Rithmic; агенту только Sim101 | `%USERPROFILE%\Claude\Projects\modul` |
| [trade-pause](https://github.com/FARTOFALOS/trade-pause) | приватный | Блокировка NinjaTrader и Rithmic Trader Pro в Windows на заданное время | `%USERPROFILE%\Documents\Codex\2026-12-01\ninjatrader-rithmic-rithmic-ninjatrader\work\trade-pause-repo` |
| [advokat](https://github.com/FARTOFALOS/advokat) | приватный | Личное судебное дело оператора; персональные данные, материалы никуда не выносить | `%USERPROFILE%\Claude\Projects\<папка дела>` |
| [charging](https://github.com/FARTOFALOS/charging) | публичный | Android-приложение: следит за Wi-Fi зарядкой Tuya по LAN и поднимает тревогу, когда зарядка остановилась | `%USERPROFILE%\clean-workspace\charge-monitor` (и `%USERPROFILE%\clean-workspace\charge-pr6`, рабочая копия) |
| [dinosaur](https://github.com/FARTOFALOS/dinosaur) | публичный | Открытое ядро договорённостей (`AGENTS.md`) и механизм подключения (`CONNECT.md`, `connections/`, `tools/`) | рабочая копия `dev` — по ходу работы агента; локальная доставка ядра — `%LOCALAPPDATA%\Dinosaur` (см. `connections/claude-code.md` в корне) |
| [dinosaur-private](https://github.com/FARTOFALOS/dinosaur-private) | приватный, **архив** (только чтение) | Прежний закрытый каталог (до 16.12.2026 — `claude-rules`). С 16.12.2026 его содержимое — здесь, в `catalog/`; сам он не участвует в работе и не удалён | `%USERPROFILE%\Claude\claude-rules` — прежнее имя папки |

В публичные репозитории (`dinosaur`, `dr-idr`, `HEKTO`, `g3-market-research`, `agent-skills`, `modul`, `charging`) не коммитить: секреты и токены, данные третьих лиц, материалы судебного дела, сделки и данные рынка сверх того, что разрешает сам репозиторий. Карта проектов и их названия публичны по решению владельца (16.12.2026, `DECISIONS.md`).

Если папки нет или она устарела, клонировать заново (`gh repo clone FARTOFALOS/<имя>`) и обновить эту таблицу через PR в `dev`.

Основной входной файл и журнал решений каждого проекта — в [`ROUTING.md`](ROUTING.md).

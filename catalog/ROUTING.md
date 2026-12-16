# Маршрутизация: просьба → проект → что проверить

Обычный разговор обходится без проекта. Когда проект нужен, найди его по смыслу просьбы. Если от выбора зависит существенное действие и остаются разные толкования, спроси одним вопросом.

## Как узнать проект по просьбе

| О чём просьба | Проект |
|---|---|
| Индикатор `90.pine`, ICT 90-минутные циклы, SMT, узлы, «Кластеры DR», снимки скриптов TradingView | TRADING |
| RIZ, Raid Imbalance Zones, RIZ BLUE (Pine) | RIZ |
| Тёмная палитра TradingView, восстановление вида TV, приёмник моста 23.5 | tv-palette |
| DR/IDR Lab, экран 23.5, кластеры, голос, история NQ/ES/YM | dr-idr |
| Исследование вокруг RIZ на минутной ленте, карточки `base/`, сетапы | g3-market-research |
| G-2, конституция исследования, ECF-программа по рынку | g2-market-research |
| HAQ, HOS / ECF / HCR / Harness, канон спецификаций | haq-stack |
| Поведенческий анализ трейдера, голос, цепочка решения | HEKTO |
| Навыки (skills) для агентов, установщик | agent-skills |
| NinjaTrader, панель защиты MNQ, Sim101, перенос индикаторов, Rithmic в стеке | modul |
| Блокировка NinjaTrader / Rithmic на время | trade-pause |
| Зарядка Tuya, Android-приложение, тревога, Tesla-климат | charging |
| Личное судебное дело | advokat |
| Ядро договорённостей, подключение сред, этот каталог | dinosaur |

## Проекты: вход, журнал, ветки, особый порядок

**Охват (владелец, 16.12.2026).** Сейчас владелец работает в девяти: `dr-idr`, `charging`, `dinosaur` (с каталогом), `modul`, `agent-skills`, `advokat`, `RIZ`, `TRADING`. Остальные (`g2-market-research`, `haq-stack`, `g3-market-research`, `HEKTO`, `trade-pause`, `tv-palette`) остаются в таблице для поиска, но в них ничего не прорабатывать без отдельной просьбы.

Состояние входа — после интеграции Dinosaur 16.12.2026 (коммиты — в `DECISIONS.md`). haq-stack: правка входа прошла EXIT проекта и открыта как PR #1 в `dev` (не слита, `dev` прежний). g2-market-research: не отправлено, прогон остановлен по слову владельца; там действует прежний английский Git-блок 14.12.

| Проект | Доступ | Основной вход | Второй вход | Журнал решений | Основная ветка | Особый порядок |
|---|---|---|---|---|---|---|
| TRADING | приватный | `CLAUDE.md` (контекст `90.pine`, решения, которые нельзя ломать) | `AGENTS.md` → указатель на `CLAUDE.md` | `CHANGELOG.md` (версии); решения — разделы 4 и 10 `CLAUDE.md` | `main` | Применённая версия — в TradingView; мелкая правка могла не попасть в Git. Раздел 12 со старым порядком (push в main с токеном) отменён. |
| HEKTO | публичный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` (создан 16.12) | `main` | — |
| RIZ | приватный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` (создан 16.12) | `main` | Применённая версия — в TradingView. |
| advokat | приватный | `AGENTS.md` (роль, навигация по делу) | `CLAUDE.md` → текстовый указатель, без импорта (чтобы не менять поведение Claude Code) | `ЖУРНАЛ.md` | `main` | Материалы и персональные данные никуда не выносить. Строку в `ЖУРНАЛ.md` об интеграции агент не добавлял: это хронология дела. |
| haq-stack | приватный | `CLAUDE.md` (Executive Protocol) | `AGENTS.md` → указатель (тест `SingleNormativeSurface`) | `.executive/decision_log.md` по ECF | `main` | EXIT до push; правка входа Dinosaur прошла EXIT и открыта как PR #1 (`dinosaur/entry-2026-12-16` → `dev`), не слита. |
| g2-market-research | приватный | `CLAUDE.md` (Executive Protocol, D-xxx) | `AGENTS.md` → указатель | `.executive/decision_log.md` по ECF | `main` | То же; правка входа Dinosaur не отправлена (прогон остановлен владельцем 16.12). |
| agent-skills | публичный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` (создан 16.12) | `main` | — |
| g3-market-research | публичный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | карточки `base/`, `setups/`; реестров не заводить | `main` | Исследовательский канон не трогать. |
| dr-idr | публичный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` + узел `meaning/07-cepochka-reshenij.md` | `main` | Живая рабочая копия 23.5 на `dev`: не сбрасывать и не переключать; сборка в worktree. |
| modul | публичный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` (создан 16.12) | `main` | Агенту только Sim101. |
| charging | публичный | `AGENTS.md` | `CLAUDE.md` (уже был `@AGENTS.md`) | `docs/DECISIONS.md` (создан 16.12) | `main` | IP телефона и ключи не коммитить. |
| trade-pause | приватный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` (создан 16.12); состояние проверок — `docs/HANDOFF.md` | `main` | — |
| tv-palette | приватный | `AGENTS.md` | `CLAUDE.md` → `@AGENTS.md` | `docs/DECISIONS.md` (создан 16.12); `log.md` — журнал действий скриптов на TV | `master` | Состояние TV — `manifest.json`, `log.md`. |

## Перед изменением в любом проекте

1. Связать смысл просьбы с проектом (таблица выше).
2. Прочитать основной вход целиком и названные в нём источники.
3. Сверить свежую удалённую `dev`, незакоммиченные изменения в рабочих копиях (`REPOS.md`), открытые PR, последние решения в журнале и версию, которой владелец действительно пользуется.
4. После изменения различать: только локально / отправлено в `dev` / PR / вошло в основную ветку / применено.

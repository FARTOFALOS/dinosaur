<#
.SYNOPSIS
  Тесты Dinosaur на изолированных данных: временные папки и тестовый ключ реестра
  HKCU:\Software\DinosaurTest\Run. Настройки пользователя не затрагиваются.
#>
[CmdletBinding()]
param([string]$RepoDir = '')
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Core' -and $env:PSModulePath) {
  $env:PSModulePath = (($env:PSModulePath -split ';') | Where-Object { $_ -and ($_ -notmatch '\\PowerShell\\' -or $_ -match 'WindowsPowerShell') }) -join ';'
}
$Utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = $Utf8
if (-not $RepoDir) { $RepoDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$Sync = Join-Path $RepoDir 'tools\sync.ps1'
$Verify = Join-Path $RepoDir 'tools\verify.ps1'
$PS = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path $PS)) { $PS = (Get-Command powershell.exe).Source }

$T = Join-Path ([System.IO.Path]::GetTempPath()) ("dino-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $T | Out-Null
$TestBase = 'HKCU:\Software\DinosaurTest-' + [guid]::NewGuid().ToString('N')
$RunKey = Join-Path $TestBase 'Run'
$script:failed = 0; $script:passed = 0

function Check([bool]$Cond, [string]$Name) {
  if ($Cond) { $script:passed++; [Console]::Out.WriteLine("ok   $Name") } else { $script:failed++; [Console]::Out.WriteLine("FAIL $Name") }
}
function Sha([string]$p) {
  if (-not (Test-Path -LiteralPath $p)) { return $null }
  $h = [System.Security.Cryptography.SHA256]::Create()
  try { return (-join ($h.ComputeHash([System.IO.File]::ReadAllBytes($p)) | ForEach-Object { $_.ToString('x2') })) } finally { $h.Dispose() }
}
function ShaBytes([byte[]]$b) { $h = [System.Security.Cryptography.SHA256]::Create(); try { return (-join ($h.ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) } finally { $h.Dispose() } }
function Run-Sync([string[]]$A) {
  $ErrorActionPreference = 'Continue'
  $out = & $PS -NoProfile -NonInteractive -File $Sync @A 2>&1 | Out-String
  return @{ out = $out; code = $LASTEXITCODE }
}

# ---- подменный источник: три редакции ----
$Src = Join-Path $T 'source'
function New-Edition([string]$Commit, [byte[]]$Core, [string]$Version, [switch]$Corrupt) {
  $d = Join-Path $Src $Commit; New-Item -ItemType Directory -Force -Path $d | Out-Null
  $con = [System.IO.File]::ReadAllBytes((Join-Path $RepoDir 'CONNECT.md'))
  $v = [System.IO.File]::ReadAllText((Join-Path $RepoDir 'VERSION.json'), $Utf8) | ConvertFrom-Json
  $v.version = $Version; $v.core_sha256 = ShaBytes $Core; $v.core_bytes = $Core.Length
  [System.IO.File]::WriteAllText((Join-Path $d 'VERSION.json'), ($v | ConvertTo-Json), $Utf8)
  [System.IO.File]::WriteAllBytes((Join-Path $d 'CONNECT.md'), $con)
  $write = $Core
  if ($Corrupt) { $write = $Core + $Utf8.GetBytes("`nподмена`n") }
  [System.IO.File]::WriteAllBytes((Join-Path $d 'AGENTS.md'), $write)
}
function Set-Main([string]$Commit) { New-Item -ItemType Directory -Force -Path (Join-Path $Src 'refs') | Out-Null; [System.IO.File]::WriteAllText((Join-Path $Src 'refs\main'), $Commit) }

$core1 = [System.IO.File]::ReadAllBytes((Join-Path $RepoDir 'AGENTS.md'))
$core2 = $core1 + $Utf8.GetBytes("`n<!-- тестовая редакция -->`n")
$c1 = '1' * 40; $c2 = '2' * 40; $c3 = '3' * 40
New-Edition $c1 $core1 '2.0'
New-Edition $c2 $core2 '2.0-test'
New-Edition $c3 $core2 '2.0-bad' -Corrupt
Set-Main $c1

$Root = Join-Path $T 'root'; $CH = Join-Path $T 'claude'; $XH = Join-Path $T 'codex'
New-Item -ItemType Directory -Force -Path $CH, $XH | Out-Null
$oldClaude = "# старая пользовательская память`n"
[System.IO.File]::WriteAllText((Join-Path $CH 'CLAUDE.md'), $oldClaude, $Utf8)
$settings0 = '{"outputStyle":"x","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo other"}]}],"Stop":[{"hooks":[{"type":"command","command":"echo stop"}]}]}}'
[System.IO.File]::WriteAllText((Join-Path $CH 'settings.json'), $settings0, $Utf8)
$common = @('-Root', $Root, '-ClaudeHome', $CH, '-CodexHome', $XH, '-FixtureDir', $Src, '-RunKey', $RunKey)
$claudeMd = Join-Path $CH 'CLAUDE.md'; $codexMd = Join-Path $XH 'AGENTS.md'

try {
  # 0. Целостность репозитория
  $o = & $PS -NoProfile -NonInteractive -File $Verify -Path $RepoDir 2>&1 | Out-String
  Check ($LASTEXITCODE -eq 0) "репозиторий: хэши VERSION.json и отсутствие частных данных ($($o.Trim()))"

  # 1. Нет копии, нет сети: честный ответ, установка ничего не меняет
  $r = Run-Sync (@('-Mode', 'Hook', '-Offline') + $common)
  Check ($r.out -match 'полного проверенного текста ядра нет') 'без копии и сети хук говорит, что полного текста нет'
  $r = Run-Sync (@('-Mode', 'Install', '-Offline') + $common)
  Check ($r.code -ne 0 -and (Sha $claudeMd) -eq (ShaBytes $Utf8.GetBytes($oldClaude)) -and -not (Test-Path $codexMd)) 'установка без проверенной копии отказывается и не меняет файлы'

  # 2. Установка
  $r = Run-Sync (@('-Mode', 'Install') + $common)
  Check ($r.code -eq 0) "установка проходит ($($r.out.Trim()))"
  $L1 = [System.Text.Encoding]::GetEncoding(28591)
  Check ($L1.GetString([System.IO.File]::ReadAllBytes($claudeMd)).Contains($L1.GetString($core1) + '<!-- dinosaur:end -->')) 'блок CLAUDE.md содержит полное ядро байт в байт'
  Check ([System.IO.File]::ReadAllText($claudeMd).StartsWith('<!-- dinosaur:begin')) 'CLAUDE.md начинается с управляемого блока'
  Check ([System.IO.File]::ReadAllText($claudeMd).EndsWith("<!-- dinosaur:end -->`n" + $oldClaude)) 'прежний текст CLAUDE.md сохранён под блоком'
  Check ((Test-Path $codexMd) -and (Get-Item $codexMd).Length -lt 32768) 'Codex AGENTS.md создан и меньше 32 КиБ'
  $s = [System.IO.File]::ReadAllText((Join-Path $CH 'settings.json')) | ConvertFrom-Json
  $ss = @($s.hooks.SessionStart)
  Check ($s.outputStyle -eq 'x' -and @($s.hooks.Stop).Count -eq 1) 'посторонние настройки сохранены'
  Check ($ss.Count -eq 2 -and @($ss | Where-Object { $_.hooks[0].command -match 'dinosaur-sync' }).Count -eq 1) 'хук SessionStart добавлен, чужой хук сохранён'
  $rv = (Get-ItemProperty -Path $RunKey -Name DinosaurSync -ErrorAction SilentlyContinue).DinosaurSync
  Check ($rv -match '-Mode Sync') 'автозапуск при входе записан (тестовый ключ)'
  $codexHooks = Join-Path $XH 'hooks.json'
  $xc = [IO.File]::ReadAllText($codexHooks) | ConvertFrom-Json
  Check ($xc.hooks.SessionStart[0].hooks[0].command -match 'dinosaur-codex') 'хук Codex установлен отдельно'
  $r = Run-Sync (@('-Mode','Hook','-Tag','dinosaur-codex') + $common)
  Check ($r.out -match 'сверено сейчас' -and $r.out -match 'AGENTS.md') 'хук Codex сверяет источник и требует перечитать изменённый файл'
  $meta = [System.IO.File]::ReadAllText((Join-Path $Root 'meta.json')) | ConvertFrom-Json
  $bk = $meta.original_backup
  Check ((Sha (Join-Path $bk 'claude_md')) -eq (ShaBytes $Utf8.GetBytes($oldClaude))) 'исходный CLAUDE.md сохранён в резервной копии'
  Check (Test-Path (Join-Path $Root 'bin\sync.ps1')) 'скрипт скопирован в bin'

  # 3. Идемпотентность
  $h1 = Sha $claudeMd; $h2 = Sha $codexMd; $h3 = Sha (Join-Path $CH 'settings.json')
  $r = Run-Sync (@('-Mode', 'Install') + $common)
  $r2 = Run-Sync (@('-Mode', 'Sync') + $common)
  $s = [System.IO.File]::ReadAllText((Join-Path $CH 'settings.json')) | ConvertFrom-Json
  Check ((Sha $claudeMd) -eq $h1 -and (Sha $codexMd) -eq $h2 -and (Sha (Join-Path $CH 'settings.json')) -eq $h3 -and @($s.hooks.SessionStart).Count -eq 2) 'повторная установка и сверка ничего не меняют'
  Check ($r2.code -eq 0 -and $r2.out -match 'сверено сейчас' -and $r2.out -match 'claude=current') "сверка без изменений: «сверено сейчас» ($($r2.out.Trim()))"

  # 4. Хук: свежая запись → просьба перечитать; старая → «сверено сейчас»
  $r = Run-Sync (@('-Mode', 'Hook') + $common)
  Check ($r.out -match 'hookSpecificOutput' -and $r.out -match 'перечитай|прочитай') 'хук сразу после записи просит перечитать файл'
  $mj = [System.IO.File]::ReadAllText((Join-Path $Root 'meta.json')) | ConvertFrom-Json
  $mj.targets.claude.written_ticks = 0
  [System.IO.File]::WriteAllText((Join-Path $Root 'meta.json'), ($mj | ConvertTo-Json -Depth 10), $Utf8)
  $r = Run-Sync (@('-Mode', 'Hook') + $common)
  $j = $r.out | ConvertFrom-Json
  Check ($j.hookSpecificOutput.additionalContext -match 'сверено сейчас' -and $j.hookSpecificOutput.additionalContext -match '🦕 Динозавр') 'хук: «сверено сейчас», допустима отметка'

  # 5. Смена тестовой редакции
  Set-Main $c2
  $r = Run-Sync (@('-Mode', 'Hook') + $common)
  $j = $r.out | ConvertFrom-Json
  Check ($j.hookSpecificOutput.additionalContext -match 'сменилась') 'хук сообщает о смене редакции и просит перечитать'
  Check ([System.IO.File]::ReadAllText($claudeMd).Contains('тестовая редакция') -and [System.IO.File]::ReadAllText($codexMd).Contains('тестовая редакция')) 'оба файла получили новую редакцию'
  $meta = [System.IO.File]::ReadAllText((Join-Path $Root 'meta.json')) | ConvertFrom-Json
  Check ($meta.commit -eq $c2 -and $meta.version -eq '2.0-test') 'метаданные: новый коммит и версия'

  # 6. Повреждённый хэш
  Set-Main $c3
  $before = Sha $claudeMd
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  $meta = [System.IO.File]::ReadAllText((Join-Path $Root 'meta.json')) | ConvertFrom-Json
  Check ($r.code -eq 3 -and (Sha $claudeMd) -eq $before -and $meta.commit -eq $c2) 'повреждённый хэш отвергнут, прежняя копия сохранена'
  Check (-not (Test-Path (Join-Path $Root "store\$c3"))) 'отвергнутая редакция не сохранена'

  # 7. Без сети
  $r = Run-Sync (@('-Mode', 'Hook', '-Offline') + $common)
  $j = $r.out | ConvertFrom-Json
  Check ($j.hookSpecificOutput.additionalContext -match 'Динозавр · копия' -and (Sha $claudeMd) -eq $before) 'без сети: «копия», файлы не тронуты'
  $r = Run-Sync (@('-Mode', 'Sync', '-Offline') + $common)
  Check ($r.code -eq 1 -and $r.out -match 'сверка не удалась') 'без сети Sync честно сообщает о неудаче (код 1)'

  # 8. Текст владельца вне блока, ручная правка внутри блока и override
  [System.IO.File]::AppendAllText($claudeMd, "заметка владельца`n", $Utf8)
  Set-Main $c1
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  $ct = [System.IO.File]::ReadAllText($claudeMd)
  Check ($r.out -match 'claude=updated' -and -not $ct.Contains('тестовая редакция') -and $ct.EndsWith("заметка владельца`n")) 'новая редакция дошла, текст владельца под блоком сохранён'
  [System.IO.File]::WriteAllText($claudeMd, $ct.Substring(0, $ct.Length - "заметка владельца`n".Length), $Utf8)
  Set-Main $c2
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  $ctext = [System.IO.File]::ReadAllText($codexMd)
  [System.IO.File]::WriteAllText($codexMd, $ctext.Replace('# Пространство сотворчества', '# Пространство сотворчества (ручная правка)'), $Utf8)
  $edited = Sha $codexMd
  New-Item -ItemType File -Path (Join-Path $XH 'AGENTS.override.md') -Force | Out-Null
  Set-Main $c1
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  Check ((Sha $codexMd) -eq $edited -and $r.out -match 'codex=local_edit') 'ручная правка Codex AGENTS.md обнаружена и не перезаписана'
  Check ($r.out -match 'override_present') 'AGENTS.override.md обнаружен'
  $r = Run-Sync (@('-Mode','Hook','-Tag','dinosaur-codex') + $common)
  Check ($r.out -match 'не подтверждена' -and $r.out -notmatch 'сверено сейчас') 'при override или местной правке хук не подтверждает чтение'
  Check (-not [System.IO.File]::ReadAllText($claudeMd).Contains('тестовая редакция')) 'CLAUDE.md вернулся к редакции main'
  $content = [System.IO.File]::ReadAllText($claudeMd)
  [System.IO.File]::WriteAllText($claudeMd, $content.Replace('# Пространство сотворчества', '# Пространство сотворчества!'), $Utf8)
  $r = Run-Sync (@('-Mode', 'Hook') + $common)
  Check ($r.out -match 'изменён вручную') 'хук предупреждает о ручной правке блока CLAUDE.md'
  [System.IO.File]::WriteAllText($claudeMd, $content, $Utf8)

  # 9. Повреждение локальной копии: восстанавливается из источника
  $meta = [System.IO.File]::ReadAllText((Join-Path $Root 'meta.json')) | ConvertFrom-Json
  [System.IO.File]::AppendAllText((Join-Path $Root "store\$($meta.commit)\AGENTS.md"), 'x')
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  Check ($r.code -eq 0 -and (Sha (Join-Path $Root "store\$($meta.commit)\AGENTS.md")) -eq (ShaBytes $core1)) 'испорченная локальная копия заменена сверенной'

  # 10. Откат
  $r = Run-Sync (@('-Mode', 'Uninstall') + $common)
  $s = [System.IO.File]::ReadAllText((Join-Path $CH 'settings.json')) | ConvertFrom-Json
  Check ([System.IO.File]::ReadAllText($claudeMd) -eq $oldClaude) 'откат вернул исходный CLAUDE.md'
  Check ((Sha $codexMd) -eq $edited) 'откат не тронул вручную изменённый Codex AGENTS.md'
  Check (@($s.hooks.SessionStart).Count -eq 1 -and $s.hooks.SessionStart[0].hooks[0].command -eq 'echo other' -and $s.outputStyle -eq 'x') 'откат убрал только свой хук'
  Check (-not (Get-ItemProperty -Path $RunKey -Name DinosaurSync -ErrorAction SilentlyContinue)) 'откат убрал автозапуск'
  Check (-not (Test-Path -LiteralPath $codexHooks)) 'откат убрал управляемый hooks.json'
  [IO.File]::WriteAllText($codexHooks,'{"hooks":{"SessionStart":[]}}',$Utf8)
  $original = Sha $codexHooks
  $r = Run-Sync (@('-Mode','Install','-Catalog','test-owner/sample-index') + $common)
  Check ($r.code -eq 0 -and $r.out -match 'kept_existing' -and (Sha $codexHooks) -eq $original) 'сохранена чужая конфигурация Codex'
  $r = Run-Sync (@('-Mode','Sync') + $common)
  Check ($r.code -eq 0 -and [IO.File]::ReadAllText($claudeMd).Contains('test-owner/sample-index')) 'адрес каталога сохранён после синхронизации'
  Check ((Sha $codexMd) -eq $edited -and $r.out -match 'codex=local_edit') 'повторная установка не перезаписала правку пользователя в Codex AGENTS.md'
  $r = Run-Sync (@('-Mode','Uninstall') + $common)
  Check ($r.code -eq 0 -and (Sha $codexHooks) -eq $original) 'откат сохранил чужие хуки Codex'
  Check ([System.IO.File]::ReadAllText($claudeMd) -eq $oldClaude) 'второй откат снова вернул исходный CLAUDE.md'

  # 11. Без установки хук не подтверждает загрузку
  $r = Run-Sync (@('-Mode', 'Hook') + $common)
  Check ($r.out -match 'не подтверждена' -and $r.out -notmatch 'сверено сейчас') 'после отката хук не говорит «сверено сейчас»'

  # 12. Цикл A → установка → откат → B → установка → откат возвращает B
  $userB = "# память владельца, редакция B`n"
  [System.IO.File]::WriteAllText($claudeMd, $userB, $Utf8)
  $r = Run-Sync (@('-Mode', 'Install') + $common)
  $r = Run-Sync (@('-Mode', 'Uninstall') + $common)
  Check ([System.IO.File]::ReadAllText($claudeMd) -eq $userB) 'второй цикл установки и отката возвращает текст B, а не A'

  # 13. Файл прежнего формата (целиком управляемый) переводится в блок
  $r = Run-Sync (@('-Mode', 'Install') + $common)
  $legacy = "<!-- dinosaur:managed — прежний формат -->`n# старая копия`n"
  [System.IO.File]::WriteAllText($claudeMd, $legacy, $Utf8)
  $mj = [System.IO.File]::ReadAllText((Join-Path $Root 'meta.json')) | ConvertFrom-Json
  $mj.targets.claude.rendered_sha = ShaBytes $Utf8.GetBytes($legacy)
  [System.IO.File]::WriteAllText((Join-Path $Root 'meta.json'), ($mj | ConvertTo-Json -Depth 10), $Utf8)
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  Check ($r.out -match 'claude=updated' -and [System.IO.File]::ReadAllText($claudeMd).StartsWith('<!-- dinosaur:begin') -and -not [System.IO.File]::ReadAllText($claudeMd).Contains('старая копия')) 'файл прежнего формата заменён блоком'

  # 14. Прерванная запись при смене редакции не превращается в «ручную правку»
  $metaPath = Join-Path $Root 'meta.json'
  $saved = [System.IO.File]::ReadAllBytes($metaPath)
  Set-Main $c2
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  [System.IO.File]::WriteAllBytes($metaPath, $saved)
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  Check ($r.out -match 'claude=current' -and $r.out -notmatch 'claude=local_edit') "после сбоя до сохранения meta.json файл признан своим ($($r.out.Trim()))"
  Set-Main $c1
  $r = Run-Sync (@('-Mode', 'Sync') + $common)
  Check ($r.out -match 'claude=updated' -and -not [System.IO.File]::ReadAllText($claudeMd).Contains('тестовая редакция')) 'после сбоя следующая редакция доходит до файла'

  # 15. Новый коммит с тем же ядром
  $c4 = '4' * 40
  New-Edition $c4 $core1 '2.0'
  $mj = [System.IO.File]::ReadAllText($metaPath) | ConvertFrom-Json
  $mj.targets.claude.written_ticks = 0
  [System.IO.File]::WriteAllText($metaPath, ($mj | ConvertTo-Json -Depth 10), $Utf8)
  Set-Main $c4
  $r = Run-Sync (@('-Mode', 'Hook') + $common)
  Check ($r.out -match 'текст ядра тот же' -and $r.out -match '🦕 Динозавр') 'смена коммита без смены ядра не требует перечитывать'

  # 16. Без сети и без файла: хук просит прочитать восстановленный файл
  Remove-Item -LiteralPath $claudeMd -Force
  $r = Run-Sync (@('-Mode', 'Hook', '-Offline') + $common)
  Check ((Test-Path $claudeMd) -and $r.out -match 'прочитай файл полностью' -and $r.out -notmatch 'В сессии ранее проверенная копия') 'без сети восстановленный файл нужно прочитать до отметки'
  $r = Run-Sync (@('-Mode', 'Uninstall') + $common)
} finally {
  if ($TestBase -match '^HKCU:\\Software\\DinosaurTest-[0-9a-f]{32}$' -and (Test-Path -LiteralPath $TestBase)) { Remove-Item -LiteralPath $TestBase -Recurse -Force }
  if ((Split-Path $T -Leaf) -match '^dino-test-[a-f0-9]{8}$' -and [IO.Path]::GetFullPath($T).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()))) {
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
  }
}
[Console]::Out.WriteLine("Итог: пройдено $script:passed, не пройдено $script:failed")
if ($script:failed) { exit 1 } else { exit 0 }

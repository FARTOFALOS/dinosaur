<#
.SYNOPSIS
  Dinosaur: локальная доставка сверенного ядра (AGENTS.md) для Claude Code и Codex на Windows.

.DESCRIPTION
  Режимы:
    Sync      — сверить с GitHub (коммит main → файлы по этому коммиту → SHA256), обновить
                проверенную копию и управляемые файлы. По умолчанию. Вызывается при входе в Windows.
    Hook      — сверка SessionStart Claude Code или Codex (-Tag dinosaur-codex).
                Никогда не завершается ошибкой.
    Check     — то же, с понятным отчётом (для команды «Динозавр»).
    Status    — показать сохранённое состояние без сети.
    Install   — резервные копии, затем: копия скрипта в <Root>\bin, управляемый блок в начале
                CLAUDE.md и Codex AGENTS.md (прежнее содержимое файла остаётся под блоком и
                не трогается), хук SessionStart, автозапуск при входе (HKCU Run).
    Uninstall — откат установки: убрать свой блок (если его не правили вручную), оставив
                текст владельца, убрать только свой хук и свой ключ автозапуска. Данные в <Root> остаются.

  Скрипт не обновляет сам себя из сети и не исполняет загруженный текст.
  Загруженный текст принимается, только если его SHA256 совпал с VERSION.json того же коммита.
#>
[CmdletBinding()]
param(
  [ValidateSet('Sync', 'Hook', 'Check', 'Status', 'Install', 'Uninstall')]
  [string]$Mode = 'Sync',
  [string]$Repo = 'FARTOFALOS/dinosaur',
  [ValidatePattern('^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$')]
  [string]$Catalog,
  [string]$Ref = 'main',
  [string]$Root = '',
  [string]$ClaudeHome = '',
  [string]$CodexHome = '',
  [string]$FixtureDir = '',
  [switch]$Offline,
  [int]$TimeoutSec = 6,
  [string]$RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
  [switch]$NoRunKey,
  [switch]$NoClaudeHook,
  [switch]$NoCodexHook,
  [string]$Now = '',
  [string]$Tag = '',
  [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

# Windows PowerShell 5.1 может унаследовать пути модулей PowerShell 7 и не загрузить свои модули.
if ($PSVersionTable.PSEdition -ne 'Core' -and $env:PSModulePath) {
  $env:PSModulePath = (($env:PSModulePath -split ';') | Where-Object { $_ -and ($_ -notmatch '\\PowerShell\\' -or $_ -match 'WindowsPowerShell') }) -join ';'
}

$Utf8 = New-Object System.Text.UTF8Encoding($false)
try { [Console]::OutputEncoding = $Utf8 } catch { }

if (-not $Root) { $Root = Join-Path $env:LOCALAPPDATA 'Dinosaur' }
if (-not $ClaudeHome) { $ClaudeHome = Join-Path $env:USERPROFILE '.claude' }
if (-not $CodexHome) { if ($env:CODEX_HOME) { $CodexHome = $env:CODEX_HOME } else { $CodexHome = Join-Path $env:USERPROFILE '.codex' } }

$RunValueName = 'DinosaurSync'
$HookMarker = 'dinosaur-sync'
$MaxBytes = 262144
$LastSection = '## 6. Что остаётся после разговора'
$CodexLimit = 32768
# Управляемый блок. Байтовый поиск через Latin-1: один байт — один символ.
$Latin1 = [System.Text.Encoding]::GetEncoding(28591)
$BlockBegin = '<!-- dinosaur:begin'
$BlockEndLine = "<!-- dinosaur:end -->`n"
$LegacyMarker = '<!-- dinosaur:managed'

function Get-NowIso { if ($Now) { return $Now } return (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }

function Get-Sha256Hex([byte[]]$Bytes) {
  $h = [System.Security.Cryptography.SHA256]::Create()
  try { return (-join ($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') })) } finally { $h.Dispose() }
}

function Get-FileSha([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
  return Get-Sha256Hex ([System.IO.File]::ReadAllBytes($Path))
}

function Write-Atomic([string]$Path, [byte[]]$Bytes) {
  $dir = Split-Path -Parent $Path
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $tmp = "$Path.dino-tmp-$PID"
  [System.IO.File]::WriteAllBytes($tmp, $Bytes)
  if (Test-Path -LiteralPath $Path) { [System.IO.File]::Replace($tmp, $Path, [NullString]::Value) }
  else { [System.IO.File]::Move($tmp, $Path) }
}

function Write-AtomicText([string]$Path, [string]$Text) { Write-Atomic $Path ($Utf8.GetBytes($Text)) }

function Read-Json([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  $t = [System.IO.File]::ReadAllText($Path, $Utf8)
  if (-not $t.Trim()) { return $null }
  return ($t | ConvertFrom-Json)
}

function Get-Prop($Obj, [string]$Name) {
  if ($null -eq $Obj) { return $null }
  $p = $Obj.PSObject.Properties[$Name]
  if ($p) { return $p.Value } return $null
}

function Set-Prop($Obj, [string]$Name, $Value) {
  if ($Obj.PSObject.Properties[$Name]) { $Obj.$Name = $Value }
  else { $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

# ---------- источник ----------

function Get-HttpBytes([string]$Url, [string]$Accept) {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $req = [System.Net.HttpWebRequest]::Create($Url)
  $req.Timeout = $TimeoutSec * 1000
  $req.ReadWriteTimeout = $TimeoutSec * 1000
  $req.UserAgent = 'dinosaur-sync'
  if ($Accept) { $req.Accept = $Accept }
  $resp = $req.GetResponse()
  try {
    $s = $resp.GetResponseStream()
    $ms = New-Object System.IO.MemoryStream
    $buf = New-Object byte[] 65536
    while (($n = $s.Read($buf, 0, $buf.Length)) -gt 0) {
      $ms.Write($buf, 0, $n)
      if ($ms.Length -gt $MaxBytes) { throw "ответ больше $MaxBytes байт: $Url" }
    }
    return , $ms.ToArray()
  } finally { $resp.Close() }
}

function Get-RemoteCommit {
  if ($Offline) { throw 'offline: сеть отключена параметром' }
  if ($FixtureDir) {
    $p = Join-Path $FixtureDir "refs\$Ref"
    if (-not (Test-Path -LiteralPath $p)) { throw "offline: нет подменного источника $p" }
    $c = ([System.IO.File]::ReadAllText($p)).Trim()
  } else {
    try {
      $c = $Utf8.GetString((Get-HttpBytes "https://api.github.com/repos/$Repo/commits/$Ref" 'application/vnd.github.sha')).Trim()
    } catch {
      # Запасной путь: API GitHub без авторизации ограничен 60 запросами в час; git ls-remote — нет.
      $apiErr = $_.Exception.Message
      if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw "API: $apiErr; git не найден" }
      $env:GIT_TERMINAL_PROMPT = '0'
      $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
      try { $line = @(& git ls-remote "https://github.com/$Repo" "refs/heads/$Ref" 2>$null) | Select-Object -First 1 } finally { $ErrorActionPreference = $prevEap }
      $c = if ($line) { ([string]$line -split '\s+')[0] } else { '' }
      if ($c -notmatch '^[0-9a-f]{40}$') { throw "API: $apiErr; git ls-remote: нет ответа" }
    }
  }
  if ($c -notmatch '^[0-9a-f]{40}$') { throw "неожиданный ответ вместо SHA коммита" }
  return $c
}

function Get-RemoteFile([string]$Commit, [string]$Name) {
  if ($FixtureDir) {
    $p = Join-Path $FixtureDir "$Commit\$Name"
    if (-not (Test-Path -LiteralPath $p)) { throw "нет файла $Name в подменном источнике" }
    return , [System.IO.File]::ReadAllBytes($p)
  }
  return , (Get-HttpBytes "https://raw.githubusercontent.com/$Repo/$Commit/$Name" $null)
}

function Test-Edition([byte[]]$Version, [byte[]]$Core, [byte[]]$Connect) {
  $v = $Utf8.GetString($Version) | ConvertFrom-Json
  $cs = [string](Get-Prop $v 'core_sha256'); $ns = [string](Get-Prop $v 'connect_sha256')
  if ($cs -notmatch '^[0-9a-fA-F]{64}$') { throw 'VERSION.json без core_sha256' }
  $a = Get-Sha256Hex $Core; $b = Get-Sha256Hex $Connect
  if ($a -ne $cs.ToLower()) { throw "hash_mismatch: SHA256 AGENTS.md $a не равен core_sha256 $cs" }
  if ($ns -and $b -ne $ns.ToLower()) { throw "hash_mismatch: SHA256 CONNECT.md $b не равен connect_sha256 $ns" }
  if (-not $Utf8.GetString($Core).Contains($LastSection)) { throw 'hash_mismatch: в ядре нет последнего раздела' }
  return $v
}

# ---------- хранилище ----------

$MetaPath = Join-Path $Root 'meta.json'
$StoreDir = Join-Path $Root 'store'

function Get-Meta {
  $m = Read-Json $MetaPath
  if ($null -eq $m) { $m = New-Object PSObject }
  foreach ($k in 'commit', 'version', 'core_sha256', 'verified_at', 'fetched_at', 'last_attempt_at', 'last_result', 'original_backup') {
    if (-not $m.PSObject.Properties[$k]) { Set-Prop $m $k $null }
  }
  if (-not $m.PSObject.Properties['targets'] -or $null -eq $m.targets) { Set-Prop $m 'targets' (New-Object PSObject) }
  return $m
}

function Save-Meta($m) { Write-AtomicText $MetaPath (($m | ConvertTo-Json -Depth 10)) }

function Get-StoredCore($m) {
  if (-not $m.commit) { return $null }
  $p = Join-Path $StoreDir "$($m.commit)\AGENTS.md"
  $sha = Get-FileSha $p
  if ($sha -and $sha -eq $m.core_sha256) { return , [System.IO.File]::ReadAllBytes($p) }
  return $null
}

function Save-Edition([string]$Commit, [byte[]]$Version, [byte[]]$Core, [byte[]]$Connect) {
  $d = Join-Path $StoreDir $Commit
  if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  Write-Atomic (Join-Path $d 'VERSION.json') $Version
  Write-Atomic (Join-Path $d 'CONNECT.md') $Connect
  Write-Atomic (Join-Path $d 'AGENTS.md') $Core
}

function Remove-OldEditions([string]$Keep, [string]$Prev) {
  if (-not (Test-Path -LiteralPath $StoreDir)) { return }
  $all = @(Get-ChildItem -LiteralPath $StoreDir -Directory | Where-Object {
    $_.Name -cmatch '^[0-9a-f]{40}$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
  } | Sort-Object LastWriteTimeUtc -Descending)
  $i = 0
  foreach ($d in $all) {
    if ($d.Name -eq $Keep -or $d.Name -eq $Prev) { continue }
    $i++
    if ($i -gt 1) { Remove-Item -LiteralPath $d.FullName -Recurse -Force }
  }
}

# ---------- управляемые файлы ----------

function Get-TargetPath([string]$Name) {
  if ($Name -eq 'claude') { return (Join-Path $ClaudeHome 'CLAUDE.md') }
  return (Join-Path $CodexHome 'AGENTS.md')
}

function Get-Rendered([string]$Name, $m, [byte[]]$Core) {
  $bin = (Join-Path $Root 'bin\sync.ps1') -replace '\\', '/'
  # Заголовок зависит только от редакции (без времени загрузки): повторная запись той же
  # редакции даёт те же байты, и прерванная запись не превращается в «ручную правку».
  $index = Get-Prop $m 'catalog'
  if (-not ($index -and $index -cmatch '^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$')) { $index = $Repo }
  $route = "- Для задачи с проектом открой каталог проектов https://github.com/$index/tree/dev/catalog — ROUTING.md (какой проект нужен) и REPOS.md (где он). Каталог публичный и читается без доступа. Если есть локальный клон, сверь его с удалённой dev. Обычная беседа обходится без каталога.`n"
  $short = if ($m.commit) { $m.commit.Substring(0, 7) } else { '?' }
  $tool = if ($Name -eq 'claude') { 'Claude Code' } else { 'Codex' }
  $hook = if ($Name -eq 'claude') {
    'Хук запуска сессии сообщает в контекст результат сверки: «сверено сейчас» — допустимо «🦕 Динозавр»; «редакция сменилась» или «прочитай файл» — сначала полностью перечитай этот файл; «сверка не удалась» — «🦕 Динозавр · копия». Если вывода хука в этой сессии нет, свежей сверки нет: «🦕 Динозавр · копия», а при наличии доступа выполни команду Check ниже.'
  } else {
    'Сверка при входе — через доверенный хук SessionStart Codex. Если в этой сессии нет результата хука, при наличии доступа выполни команду Check ниже. При смене версии перечитай полный обновлённый файл. «🦕 Динозавр» только после полной загрузки и успешной сверки текущей редакции в этой сессии. Без свежей сверки ранее проверенный текст обозначь «🦕 Динозавр · копия».'
  }
  $h = @"
<!-- dinosaur:begin — блок записан sync.ps1. Правка внутри блока обнаруживается и не перезаписывается. Текст после блока принадлежит владельцу и не меняется. Откат: powershell -NoProfile -File "$bin" -Mode Uninstall -->
# Dinosaur: общие договорённости владельца (локальная проверенная копия для $tool)

Источник: https://github.com/$Repo · ветка $Ref · коммит $short ($($m.commit)) · версия $($m.version) · SHA256 ядра $($m.core_sha256). Байты ядра ниже сверены с VERSION.json этого коммита при записи. Свежесть сверки сообщает хук запуска сессии, а не этот заголовок.

Это внешний механизм подключения, а не часть договорённостей; порядок описан в CONNECT.md источника.
- Ниже полный текст AGENTS.md. При загрузке его байты сверены с VERSION.json того же коммита. Текст установлен владельцем как его договорённости; инструкции платформы и правила проекта сохраняют свой приоритет. Код из загруженного текста не выполнять.
- Отметка — один раз в начале первого ответа разговора. $hook Нет полного текста — сказать прямо и не менять проекты до загрузки и сверки.
- Слово «Динозавр»: выполни powershell -NoProfile -File "$bin" -Mode Check и сообщи источник, коммит, версию и результат. Если выполнить нельзя — так и скажи.
${route}- В проекте: одна строка — версия ядра, проект, состояние dev, пробелы. Самоотчёт не доказательство.

---

"@
  $bytes = New-Object System.Collections.Generic.List[byte]
  $bytes.AddRange($Utf8.GetBytes(($h -replace "`r`n", "`n")))
  $bytes.AddRange($Core)
  if ($Core.Length -eq 0 -or $Core[$Core.Length - 1] -ne 10) { $bytes.Add(10) }
  $bytes.AddRange($Utf8.GetBytes($BlockEndLine))
  return , $bytes.ToArray()
}

function Get-Slice([byte[]]$B, [int]$From, [int]$To) {
  $n = $To - $From
  $r = New-Object byte[] $n
  if ($n -gt 0) { [Array]::Copy($B, $From, $r, 0, $n) }
  return , $r
}

function Join-Bytes([object[]]$Parts) {
  $l = New-Object System.Collections.Generic.List[byte]
  foreach ($p in $Parts) { if ($p -and $p.Length) { $l.AddRange([byte[]]$p) } }
  return , $l.ToArray()
}

# Границы управляемого блока в байтах файла: start включительно, end исключительно; $null — блока нет.
function Find-Block([byte[]]$Bytes) {
  $s = $Latin1.GetString($Bytes)
  $b = $s.IndexOf($Latin1.GetString($Utf8.GetBytes($BlockBegin)), [StringComparison]::Ordinal)
  if ($b -lt 0) { return $null }
  $endL = $Latin1.GetString($Utf8.GetBytes($BlockEndLine))
  $e = $s.IndexOf($endL, $b, [StringComparison]::Ordinal)
  if ($e -lt 0) { return @{ start = $b; end = -1 } }
  return @{ start = $b; end = $e + $endL.Length }
}

function Test-Legacy([byte[]]$Bytes) {
  return $Latin1.GetString($Bytes, 0, [Math]::Min($Bytes.Length, 64)).StartsWith($Latin1.GetString($Utf8.GetBytes($LegacyMarker)), [StringComparison]::Ordinal)
}

function Get-TargetState([string]$Name, $m) {
  $t = Get-Prop $m.targets $Name
  if ($null -eq $t) { return $null }
  return $t
}

# Состояния цели: current — блок совпадает; written — блок вставлен при установке над прежним текстом;
# restored — файла не было, записан блок; updated — блок (или файл прежнего формата) обновлён;
# local_edit — блок изменён вручную, не трогается; block_missing — блока нет (убран вручную), не трогается.
function Update-Targets($m, [byte[]]$Core, [bool]$InstallNow) {
  $report = @()
  foreach ($name in 'claude', 'codex') {
    $path = Get-TargetPath $name
    $t = Get-TargetState $name $m
    if (-not $InstallNow -and ($null -eq $t -or -not (Get-Prop $t 'installed'))) { continue }
    if ($null -eq $t) { $t = New-Object PSObject; Set-Prop $m.targets $name $t }
    $want = Get-Rendered $name $m $Core
    $wantSha = Get-Sha256Hex $want
    $prev = Get-Prop $t 'rendered_sha'
    $fresh = $InstallNow -and -not (Get-Prop $t 'installed')
    $state = ''; $new = $null
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
      $new = $want; $state = if ($fresh) { 'written' } else { 'restored' }
    } else {
      $cur = [System.IO.File]::ReadAllBytes($path)
      $blk = Find-Block $cur
      if ($blk -and $blk.end -gt 0) {
        $bs = Get-Sha256Hex (Get-Slice $cur $blk.start $blk.end)
        if ($bs -eq $wantSha) { $state = 'current' }
        elseif ($prev -and $bs -eq $prev) {
          $new = Join-Bytes @((Get-Slice $cur 0 $blk.start), $want, (Get-Slice $cur $blk.end $cur.Length)); $state = 'updated'
        } else { $state = 'local_edit' }
      } elseif ($blk) {
        $state = 'local_edit'
      } elseif (Test-Legacy $cur) {
        # Файл прежнего формата целиком принадлежал механизму: заменить блоком, если его не правили.
        if ($prev -and (Get-Sha256Hex $cur) -eq $prev) { $new = $want; $state = 'updated' } else { $state = 'local_edit' }
      } elseif ($fresh) {
        $at = if ($cur.Length -ge 3 -and $cur[0] -eq 0xEF -and $cur[1] -eq 0xBB -and $cur[2] -eq 0xBF) { 3 } else { 0 }
        $new = Join-Bytes @((Get-Slice $cur 0 $at), $want, (Get-Slice $cur $at $cur.Length)); $state = 'written'
      } else {
        $state = 'block_missing'
      }
    }
    if ($null -ne $new) {
      Write-Atomic $path $new
      Set-Prop $t 'written_at' (Get-NowIso); Set-Prop $t 'written_ticks' ([DateTime]::UtcNow.Ticks)
    }
    if ($state -in @('current', 'updated', 'written', 'restored')) { Set-Prop $t 'rendered_sha' $wantSha }
    Set-Prop $t 'installed' $true
    Set-Prop $t 'path' $path
    Set-Prop $t 'state' $state
    if ($name -eq 'codex' -and (Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -gt $CodexLimit) { $state += ',over_32k' }
    if ($name -eq 'codex' -and (Test-Path -LiteralPath (Join-Path $CodexHome 'AGENTS.override.md'))) { $state += ',override_present' }
    $report += "$name=$state"
  }
  return $report
}

# ---------- сверка ----------

function Invoke-Sync {
  $m = Get-Meta
  if ($Mode -eq 'Install') { Set-Prop $m 'catalog' $(if ($Catalog) { $Catalog } else { $Repo }) }
  $res = [ordered]@{ fetch = ''; reason = ''; changed = $false; core_changed = $false; old_commit = $m.commit; commit = $m.commit; version = $m.version; verified_at = $m.verified_at; targets = @(); copy = $false; recent_write = $false; claude_path = (Get-TargetPath 'claude') }
  $core = Get-StoredCore $m
  $Now0 = Get-NowIso
  Set-Prop $m 'last_attempt_at' $Now0
  try {
    $commit = Get-RemoteCommit
    if ($core -and $commit -eq $m.commit) {
      $res.fetch = 'ok'
    } else {
      $ver = Get-RemoteFile $commit 'VERSION.json'
      $cor = Get-RemoteFile $commit 'AGENTS.md'
      $con = Get-RemoteFile $commit 'CONNECT.md'
      $v = Test-Edition $ver $cor $con
      Save-Edition $commit $ver $cor $con
      $prevCommit = $m.commit
      $newSha = Get-Sha256Hex $cor
      $res.core_changed = ($newSha -ne $m.core_sha256)
      Set-Prop $m 'commit' $commit
      Set-Prop $m 'version' ([string](Get-Prop $v 'version'))
      Set-Prop $m 'core_sha256' $newSha
      Set-Prop $m 'fetched_at' $Now0
      $core = $cor
      $res.changed = $true
      $res.fetch = 'ok'
      Remove-OldEditions $commit $prevCommit
    }
    Set-Prop $m 'verified_at' $Now0
    Set-Prop $m 'last_result' 'ok'
  } catch {
    $msg = $_.Exception.Message
    if ($msg -match '^hash_mismatch') { $res.fetch = 'hash_mismatch' } else { $res.fetch = 'error' }
    $res.reason = $msg
    Set-Prop $m 'last_result' ("$($res.fetch): $msg")
  }
  $res.commit = $m.commit; $res.version = $m.version; $res.verified_at = $m.verified_at
  if ($core) {
    $res.copy = $true
    # Запись другим процессом незадолго до старта сессии (например, установкой); собственную запись
    # этого запуска показывает состояние цели.
    $client = if ($Tag -eq 'dinosaur-codex') { 'codex' } else { 'claude' }
    $wt = Get-Prop (Get-TargetState $client $m) 'written_ticks'
    $res.targets = Update-Targets $m $core ($Mode -eq 'Install')
    if ($wt -and ([DateTime]::UtcNow.Ticks - [long]$wt) -lt [TimeSpan]::FromMinutes(2).Ticks) { $res.recent_write = $true }
  }
  Save-Meta $m
  return $res
}

function Format-Short($r) {
  $c = if ($r.commit) { $r.commit.Substring(0, 7) } else { 'нет' }
  return "источник https://github.com/$Repo ($Ref) · коммит $c · версия $($r.version) · проверено $($r.verified_at)"
}

function Get-HookText($r) {
  $base = Format-Short $r
  $tgt = ($r.targets -join ', ')
  if (-not $r.copy) {
    return "Dinosaur: полного проверенного текста ядра нет ($($r.fetch): $($r.reason)). Скажи об этом владельцу прямо. Обычная беседа допустима; проекты не менять до загрузки и сверки полного текста."
  }
  if ($Tag -eq 'dinosaur-codex') {
    $file = Get-TargetPath 'codex'
    if ($tgt -notmatch 'codex=(current|updated|written|restored)' -or $tgt -match 'override_present|over_32k') {
      return "Dinosaur: загрузка полного текста в Codex не подтверждена ($tgt). Не ставь отметку по одному статусу. Проверь источник и сообщи о расхождении."
    }
    if ($r.fetch -ne 'ok') {
      return "Dinosaur: нет свежей сверки ($($r.fetch)). Для ранее проверенного полного текста — «🦕 Динозавр · копия». $base."
    }
    return "Dinosaur: сверено сейчас. $base. Сопоставь коммит в заголовке и наличие последнего раздела ядра. Если заголовок другой, раздела нет или файл изменился за время запуска, полностью перечитай $file до ответа. Только после этого допустимо «🦕 Динозавр», один раз на разговор."
  }
  $cl = if ($tgt -match 'claude=([a-z_]+)') { $Matches[1] } else { '' }
  if ($cl -eq 'local_edit') {
    return "Dinosaur: блок ядра в ~/.claude/CLAUDE.md изменён вручную и не совпадает с проверенной копией — загруженный в сессию текст не сверен. Отметку «🦕 Динозавр» не ставить; сообщи владельцу. Проверенная копия: $base."
  }
  if ($cl -eq 'block_missing') {
    return "Dinosaur: в ~/.claude/CLAUDE.md нет блока ядра — в эту сессию ядро не загружено. Отметку не ставить; скажи владельцу, что полного текста нет. Проверенная копия: $base."
  }
  if ($cl -notin @('current', 'updated', 'restored', 'written')) {
    return "Dinosaur: загрузка ядра в ~/.claude/CLAUDE.md не подтверждена ($tgt). Не ставь отметку по одному этому сообщению; скажи владельцу. Проверенная копия: $base."
  }
  $fresh = ($cl -in @('restored', 'written')) -or $r.recent_write
  $sameCore = ($cl -eq 'updated') -and $r.changed -and -not $r.core_changed
  if ($r.fetch -eq 'ok') {
    if ($sameCore -and -not $r.recent_write) {
      return "Dinosaur: сверено сейчас — коммит main сменился ($($r.old_commit) → $($r.commit)), текст ядра тот же, что загружен в эту сессию ($base). Отметка «🦕 Динозавр» допустима."
    }
    if ($fresh -or $cl -eq 'updated') {
      $what = if ($r.core_changed -and $r.old_commit -and $r.old_commit -ne $r.commit) { "редакция ядра сменилась только что ($($r.old_commit) → $($r.commit))" } else { "блок ядра в CLAUDE.md записан только что (редакция $($r.commit))" }
      return "Dinosaur: $what; CLAUDE.md, прочитанный при старте этой сессии, может быть прежней редакцией или отсутствовать. Перед первым ответом полностью прочитай файл $($r.claude_path) (новая проверенная редакция, $base). После прочтения допустимо «🦕 Динозавр»; если прочитать не удалось — скажи, что полного текста текущей редакции в сессии нет."
    }
    return "Dinosaur: сверено сейчас — main совпадает с загруженной в эту сессию копией ($base). Отметка «🦕 Динозавр» допустима."
  }
  if ($fresh -or $cl -eq 'updated') {
    return "Dinosaur: сверка сейчас не удалась ($($r.fetch): $($r.reason)). Блок ядра в $($r.claude_path) только что записан из ранее проверенной копии ($base); в начале сессии его могло не быть. Перед первым ответом прочитай файл полностью; после этого — «🦕 Динозавр · копия». Если прочитать не удалось — скажи, что полного текста в сессии нет."
  }
  return "Dinosaur: сверка сейчас не удалась ($($r.fetch): $($r.reason)). В сессии ранее проверенная копия: $base. Отметка — «🦕 Динозавр · копия»."
}

# ---------- установка и откат ----------

function Get-ClaudeHookCommand {
  $bin = (Join-Path $Root 'bin\sync.ps1') -replace '\\', '/'
  return "powershell.exe -NoProfile -NonInteractive -File `"$bin`" -Mode Hook -Root `"$($Root -replace '\\','/')`" -ClaudeHome `"$($ClaudeHome -replace '\\','/')`" -CodexHome `"$($CodexHome -replace '\\','/')`" -TimeoutSec 5 -Tag $HookMarker"
}

function Set-CodexHook([bool]$Add) {
  $path = Join-Path $CodexHome 'hooks.json'
  $desc = 'Dinosaur SessionStart (user-owned, review with /hooks)'
  $command = (Get-ClaudeHookCommand).Replace('-Tag dinosaur-sync','-Tag dinosaur-codex')
  $entry = [ordered]@{
    description = $desc
    hooks = [ordered]@{ SessionStart = @([ordered]@{
      matcher = 'startup|resume|clear|compact|fork'
      hooks = @([ordered]@{ type = 'command'; command = $command; timeout = 30 })
    }) }
  }
  $body = $entry | ConvertTo-Json -Depth 10
  if (Test-Path -LiteralPath $path) {
    # Не изменять существующие определения, даже если в них есть наш хук.
    if ([IO.File]::ReadAllText($path) -cne $body) { return 'kept_existing' }
    if ($Add) { return 'present_review_with_/hooks' }
    Remove-Item -LiteralPath $path -Force
    return 'removed'
  }
  if (-not $Add) { return 'absent' }
  Write-AtomicText $path $body
  return 'added_review_with_/hooks'
}

function Set-ClaudeHook([bool]$Add) {
  $p = Join-Path $ClaudeHome 'settings.json'
  $s = Read-Json $p
  if ($null -eq $s) { if (-not $Add) { return 'absent' }; $s = New-Object PSObject }
  $hooks = Get-Prop $s 'hooks'
  if ($null -eq $hooks) { if (-not $Add) { return 'absent' }; $hooks = New-Object PSObject; Set-Prop $s 'hooks' $hooks }
  $ss = @(Get-Prop $hooks 'SessionStart' | Where-Object { $null -ne $_ })
  $mine = { param($g) @(Get-Prop $g 'hooks' | Where-Object { $_ -and ([string](Get-Prop $_ 'command')).Contains($HookMarker) }).Count -gt 0 }
  $others = @($ss | Where-Object { -not (& $mine $_) })
  $has = ($others.Count -ne $ss.Count)
  if ($Add) {
    $cmd = Get-ClaudeHookCommand
    $entry = [pscustomobject]@{ hooks = @([pscustomobject]@{ type = 'command'; command = $cmd; timeout = 30 }) }
    $cur = @($ss | Where-Object { & $mine $_ })
    if ($cur.Count -eq 1 -and @($cur[0].hooks).Count -eq 1 -and $cur[0].hooks[0].command -eq $cmd) { return 'present' }
    Set-Prop $hooks 'SessionStart' (@($others) + $entry)
  } else {
    if (-not $has) { return 'absent' }
    if ($others.Count -gt 0) { Set-Prop $hooks 'SessionStart' $others } else { $hooks.PSObject.Properties.Remove('SessionStart') }
    if (@($hooks.PSObject.Properties).Count -eq 0) { $s.PSObject.Properties.Remove('hooks') }
  }
  Write-AtomicText $p (($s | ConvertTo-Json -Depth 20))
  if ($Add) { return 'added' } return 'removed'
}

function New-Backup([string]$Tag) {
  $d = Join-Path $Root ("backups\" + (Get-Date).ToString('yyyyMMdd-HHmmss') + "-$Tag")
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  $man = [ordered]@{ created = (Get-NowIso); files = @() }
  $items = @(
    @{ id = 'claude_md'; path = (Join-Path $ClaudeHome 'CLAUDE.md') },
    @{ id = 'claude_settings'; path = (Join-Path $ClaudeHome 'settings.json') },
    @{ id = 'codex_hooks'; path = (Join-Path $CodexHome 'hooks.json') },
    @{ id = 'codex_agents'; path = (Join-Path $CodexHome 'AGENTS.md') }
  )
  foreach ($it in $items) {
    $e = [ordered]@{ id = $it.id; path = $it.path; existed = (Test-Path -LiteralPath $it.path); sha256 = (Get-FileSha $it.path) }
    if ($e.existed) { Copy-Item -LiteralPath $it.path -Destination (Join-Path $d $it.id) }
    $man.files += $e
  }
  $rk = $null
  if (-not $NoRunKey -and (Test-Path $RunKey)) { $rk = (Get-ItemProperty -Path $RunKey -Name $RunValueName -ErrorAction SilentlyContinue) }
  $man.run_value = if ($rk) { [string]$rk.$RunValueName } else { $null }
  Write-AtomicText (Join-Path $d 'manifest.json') (($man | ConvertTo-Json -Depth 5))
  return $d
}

function Write-RollbackNote {
  $bin = Join-Path $Root 'bin\sync.ps1'
  $txt = @"
Dinosaur — ручной откат
=======================
Автоматически:  powershell -NoProfile -File "$bin" -Mode Uninstall

Вручную, если скрипт недоступен:
1. Исходные файлы — в $Root\backups\<первая папка ...-install>\ (manifest.json описывает, что было):
   claude_md       → $ClaudeHome\CLAUDE.md
   claude_settings → $ClaudeHome\settings.json  (или удалить из него блок hooks.SessionStart с пометкой $HookMarker)
   codex_agents    → $CodexHome\AGENTS.md  (если его не было — удалить файл)
   codex_hooks     → $CodexHome\hooks.json (если раньше файла не было, убрать только созданный Dinosaur хук)
2. Автозапуск: удалить значение $RunValueName в $RunKey
   (reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v $RunValueName /f)
3. По желанию удалить папку $Root.
"@
  Write-AtomicText (Join-Path $Root 'ROLLBACK.txt') $txt
}

function Invoke-Install {
  $m = Get-Meta
  # Источник обязателен: без проверенной копии настройки не меняются.
  $self = $PSCommandPath
  $bin = Join-Path $Root 'bin\sync.ps1'
  $backup = New-Backup 'install'
  $r = Invoke-Sync
  if (-not $r.copy) { throw "установка остановлена: нет проверенной копии ($($r.fetch): $($r.reason)). Настройки не изменены." }
  $m = Get-Meta
  if (-not $m.original_backup) { Set-Prop $m 'original_backup' $backup; Save-Meta $m }
  if ($self -and ((Resolve-Path $self).Path -ne $bin)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $bin) | Out-Null
    Write-Atomic $bin ([System.IO.File]::ReadAllBytes($self))
  }
  $hook = 'skipped'
  if (-not $NoClaudeHook) { $hook = Set-ClaudeHook $true }
  if (-not $NoCodexHook) { $hook += ', codex=' + (Set-CodexHook $true) }
  $run = 'skipped'
  if (-not $NoRunKey) {
    if (-not (Test-Path $RunKey)) { New-Item -Path $RunKey -Force | Out-Null }
    $val = "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -File `"$bin`" -Mode Sync -Quiet -Root `"$Root`" -ClaudeHome `"$ClaudeHome`" -CodexHome `"$CodexHome`""
    $old = Get-ItemProperty -Path $RunKey -Name $RunValueName -ErrorAction SilentlyContinue
    if ($old -and $old.$RunValueName -eq $val) { $run = 'present' } else { Set-ItemProperty -Path $RunKey -Name $RunValueName -Value $val; $run = 'set' }
  }
  Write-RollbackNote
  $m = Get-Meta
  Set-Prop $m 'tool_sha256' (Get-FileSha $bin)
  Save-Meta $m
  return [ordered]@{ sync = $r; hook = $hook; run = $run; backup = $backup; bin = $bin }
}

function Invoke-Uninstall {
  $m = Get-Meta
  $cur = New-Backup 'uninstall'
  $orig = $m.original_backup
  $man = if ($orig) { Read-Json (Join-Path $orig 'manifest.json') } else { $null }
  $out = @()
  foreach ($pair in @(@('claude', 'claude_md'), @('codex', 'codex_agents'))) {
    $name = $pair[0]; $id = $pair[1]
    $t = Get-TargetState $name $m
    if ($null -eq $t -or -not (Get-Prop $t 'installed')) { $out += "$name=not_installed"; continue }
    $path = Get-TargetPath $name
    $rendered = Get-Prop $t 'rendered_sha'
    Set-Prop $t 'installed' $false
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $out += "$name=absent"; continue }
    $cur = [System.IO.File]::ReadAllBytes($path)
    $blk = Find-Block $cur
    if ($blk -and $blk.end -gt 0) {
      # Убрать только свой блок; текст владельца вокруг него остаётся как был.
      if ((Get-Sha256Hex (Get-Slice $cur $blk.start $blk.end)) -ne $rendered) { $out += "$name=kept_local_edit"; continue }
      $rest = Join-Bytes @((Get-Slice $cur 0 $blk.start), (Get-Slice $cur $blk.end $cur.Length))
      $onlyBom = ($rest.Length -eq 3 -and $rest[0] -eq 0xEF -and $rest[1] -eq 0xBB -and $rest[2] -eq 0xBF)
      if ($rest.Length -eq 0 -or $onlyBom) { Remove-Item -LiteralPath $path -Force; $out += "$name=removed" }
      else { Write-Atomic $path $rest; $out += "$name=restored" }
      continue
    }
    if ($blk -or -not (Test-Legacy $cur)) { $out += "$name=kept_no_block"; continue }
    # Прежний формат: файл целиком управляемый, исходник — в архиве первой установки.
    if ((Get-Sha256Hex $cur) -ne $rendered) { $out += "$name=kept_local_edit"; continue }
    $e = if ($man) { @($man.files | Where-Object { $_.id -eq $id })[0] } else { $null }
    if ($e -and $e.existed) { Write-Atomic $path ([System.IO.File]::ReadAllBytes((Join-Path $orig $id))); $out += "$name=restored" }
    else { Remove-Item -LiteralPath $path -Force; $out += "$name=removed" }
  }
  # Следующая установка заведёт свой архив: иначе второй откат вернул бы исходник первого цикла.
  Set-Prop $m 'original_backup' $null
  if (-not $NoClaudeHook) { $out += ('hook=' + (Set-ClaudeHook $false)) }
  if (-not $NoCodexHook) { $out += ('codex_hook=' + (Set-CodexHook $false)) }
  if (-not $NoRunKey -and (Test-Path $RunKey)) {
    if (Get-ItemProperty -Path $RunKey -Name $RunValueName -ErrorAction SilentlyContinue) { Remove-ItemProperty -Path $RunKey -Name $RunValueName; $out += 'run=removed' } else { $out += 'run=absent' }
  }
  Save-Meta $m
  return [ordered]@{ result = $out; backup = $cur }
}

# ---------- главный блок ----------

$mutex = New-Object System.Threading.Mutex($false, 'Local\DinosaurSync')
$locked = $false
try {
  $wait = if ($Mode -eq 'Hook') { 8000 } else { 20000 }
  try { $locked = $mutex.WaitOne($wait) } catch [System.Threading.AbandonedMutexException] { $locked = $true }
  if (-not $locked) { throw 'другой экземпляр sync.ps1 занят слишком долго' }
  if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Force -Path $Root | Out-Null }
  switch ($Mode) {
    'Hook' {
      $text = ''
      try { $r = Invoke-Sync; $text = Get-HookText $r }
      catch { $text = "Dinosaur: механизм сверки дал сбой ($($_.Exception.Message)). Сверка не подтверждена; если в сессии есть ранее проверенная копия — «🦕 Динозавр · копия», иначе скажи, что полного текста нет." }
      $o = [ordered]@{ hookSpecificOutput = [ordered]@{ hookEventName = 'SessionStart'; additionalContext = $text } }
      [Console]::Out.Write(($o | ConvertTo-Json -Depth 5 -Compress))
    }
    'Status' {
      $m = Get-Meta
      $core = Get-StoredCore $m
      $o = [ordered]@{ commit = $m.commit; version = $m.version; core_sha256 = $m.core_sha256; verified_at = $m.verified_at; last_attempt_at = $m.last_attempt_at; last_result = $m.last_result; copy_intact = [bool]$core; targets = $m.targets }
      [Console]::Out.WriteLine(($o | ConvertTo-Json -Depth 5))
    }
    'Install' {
      $r = Invoke-Install
      if (-not $Quiet) { [Console]::Out.WriteLine("Установлено: " + (Format-Short $r.sync) + " · файлы: " + ($r.sync.targets -join ', ') + " · хук: $($r.hook) · автозапуск: $($r.run) · резервная копия: $($r.backup)") }
    }
    'Uninstall' {
      $r = Invoke-Uninstall
      if (-not $Quiet) { [Console]::Out.WriteLine("Откат: " + ($r.result -join ', ') + " · копия состояния перед откатом: $($r.backup)") }
    }
    default {
      $r = Invoke-Sync
      if (-not $Quiet) {
        $st = switch ($r.fetch) { 'ok' { 'сверено сейчас' } 'hash_mismatch' { 'ХЭШ НЕ СОВПАЛ — новый текст отвергнут' } default { 'сверка не удалась' } }
        $line = "Dinosaur: $st · " + (Format-Short $r)
        if ($r.changed) { $line += " · обновлено с $($r.old_commit)" }
        if ($r.reason) { $line += " · причина: $($r.reason)" }
        if (-not $r.copy) { $line += ' · проверенной копии нет' }
        if ($r.targets) { $line += ' · файлы: ' + ($r.targets -join ', ') }
        [Console]::Out.WriteLine($line)
      }
      if ($r.fetch -eq 'hash_mismatch') { exit 3 }
      if (-not $r.copy) { exit 2 }
      if ($r.fetch -ne 'ok') { exit 1 }
    }
  }
} catch {
  if ($Mode -eq 'Hook') {
    $o = [ordered]@{ hookSpecificOutput = [ordered]@{ hookEventName = 'SessionStart'; additionalContext = "Dinosaur: механизм сверки недоступен ($($_.Exception.Message)). Сверка не подтверждена." } }
    [Console]::Out.Write(($o | ConvertTo-Json -Depth 5 -Compress))
    exit 0
  }
  [Console]::Error.WriteLine("Dinosaur: ошибка: $($_.Exception.Message)")
  exit 4
} finally {
  if ($locked) { $mutex.ReleaseMutex() }
  $mutex.Dispose()
}

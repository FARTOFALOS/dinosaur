<#
.SYNOPSIS
  Dinosaur: проверка редакции.
    -Path <папка>  — локальный клон: хэши из VERSION.json, состав файлов, отсутствие частных данных.
    -Online        — текущий коммит ветки на GitHub: файлы по этому коммиту, SHA256 против VERSION.json.
  Код выхода 0 — проверено; иначе — не проверено (причина в выводе).
#>
[CmdletBinding()]
param(
  [string]$Path = '',
  [switch]$Online,
  [string]$Repo = 'FARTOFALOS/dinosaur',
  [string]$Ref = 'main',
  [int]$TimeoutSec = 8
)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Core' -and $env:PSModulePath) {
  $env:PSModulePath = (($env:PSModulePath -split ';') | Where-Object { $_ -and ($_ -notmatch '\\PowerShell\\' -or $_ -match 'WindowsPowerShell') }) -join ';'
}
$Utf8 = New-Object System.Text.UTF8Encoding($false)
try { [Console]::OutputEncoding = $Utf8 } catch { }

function Get-Sha256Hex([byte[]]$Bytes) {
  $h = [System.Security.Cryptography.SHA256]::Create()
  try { return (-join ($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') })) } finally { $h.Dispose() }
}
function Get-GitBlob([byte[]]$Bytes) {
  $hdr = $Utf8.GetBytes("blob $($Bytes.Length)`0")
  $all = New-Object byte[] ($hdr.Length + $Bytes.Length)
  [Array]::Copy($hdr, $all, $hdr.Length); [Array]::Copy($Bytes, 0, $all, $hdr.Length, $Bytes.Length)
  $s = [System.Security.Cryptography.SHA1]::Create()
  try { return (-join ($s.ComputeHash($all) | ForEach-Object { $_.ToString('x2') })) } finally { $s.Dispose() }
}
function Get-HttpBytes([string]$Url, [string]$Accept) {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $req = [System.Net.HttpWebRequest]::Create($Url)
  $req.Timeout = $TimeoutSec * 1000; $req.ReadWriteTimeout = $TimeoutSec * 1000
  $req.UserAgent = 'dinosaur-verify'
  if ($Accept) { $req.Accept = $Accept }
  $resp = $req.GetResponse()
  try { $ms = New-Object System.IO.MemoryStream; $resp.GetResponseStream().CopyTo($ms); return , $ms.ToArray() } finally { $resp.Close() }
}

$fail = New-Object System.Collections.Generic.List[string]
function Assert([bool]$Cond, [string]$Msg) { if (-not $Cond) { $fail.Add($Msg) } }

function Test-Files([hashtable]$Files) {
  $v = $Utf8.GetString($Files['VERSION.json']) | ConvertFrom-Json
  $core = $Files['AGENTS.md']; $con = $Files['CONNECT.md']
  Assert ((Get-Sha256Hex $core) -eq $v.core_sha256) "SHA256 AGENTS.md не равен core_sha256"
  Assert ($core.Length -eq [int]$v.core_bytes) "размер AGENTS.md не равен core_bytes"
  Assert ((Get-GitBlob $core) -eq $v.core_git_blob) "git-blob AGENTS.md не равен core_git_blob"
  Assert ((Get-Sha256Hex $con) -eq $v.connect_sha256) "SHA256 CONNECT.md не равен connect_sha256"
  Assert ((Get-GitBlob $con) -eq $v.connect_git_blob) "git-blob CONNECT.md не равен connect_git_blob"
  Assert ($Utf8.GetString($core).Contains('## 6. Что остаётся после разговора')) "в ядре нет последнего раздела"
  Assert (-not ($v.PSObject.Properties.Name -contains 'commit_sha')) "VERSION.json не должен хранить SHA своего коммита"
  return $v
}

if (-not $Online -and -not $Path) { $Path = (Split-Path -Parent $PSScriptRoot) }

if ($Path) {
  $req = @('AGENTS.md', 'README.md', 'CONNECT.md', 'VERIFY.md', 'VERSION.json', 'tools/sync.ps1', 'tools/verify.ps1', 'tools/tests/run.ps1') +
    (@('duet', 'dot', 'claude-code', 'codex', 'claude-chat', 'chatgpt', 'codex-cloud', 'universal', 'claude') | ForEach-Object { "connections/$_.md" })
  foreach ($f in $req) { Assert (Test-Path -LiteralPath (Join-Path $Path $f)) "нет файла $f" }
  $files = @{}
  foreach ($f in 'AGENTS.md', 'CONNECT.md', 'VERSION.json') { $files[$f] = [System.IO.File]::ReadAllBytes((Join-Path $Path $f)) }
  $v = Test-Files $files
  # Частные данные не публикуются: адреса машин, токены, почта.
  $patterns = @('[A-Za-z]:\\Users\\[A-Za-z]', 'ghp_[A-Za-z0-9]{20,}', 'github_pat_[A-Za-z0-9_]{20,}', 'gho_[A-Za-z0-9]{20,}', '[A-Za-z0-9._%+-]+@(gmail|yahoo|outlook|hotmail|ukr)\.', 'BEGIN [A-Z ]*PRIVATE KEY')
  Get-ChildItem -LiteralPath $Path -Recurse -File | Where-Object { $_.FullName -notmatch '\\\.git\\' } | ForEach-Object {
    $t = [System.IO.File]::ReadAllText($_.FullName)
    foreach ($p in $patterns) { if ($t -match $p) { $fail.Add("возможные частные данные ($p) в $($_.Name)") } }
  }
  if ($fail.Count) { $fail | ForEach-Object { [Console]::Out.WriteLine("НЕ ПРОВЕРЕНО: $_") }; exit 1 }
  [Console]::Out.WriteLine("Проверено локально: версия $($v.version), SHA256 ядра $($v.core_sha256)")
}

if ($Online) {
  try {
    $commit = $Utf8.GetString((Get-HttpBytes "https://api.github.com/repos/$Repo/commits/$Ref" 'application/vnd.github.sha')).Trim()
    if ($commit -notmatch '^[0-9a-f]{40}$') { throw 'неожиданный ответ вместо SHA коммита' }
    $files = @{}
    foreach ($f in 'VERSION.json', 'AGENTS.md', 'CONNECT.md') { $files[$f] = Get-HttpBytes "https://raw.githubusercontent.com/$Repo/$commit/$f" $null }
    $v = Test-Files $files
  } catch { $fail.Add("сверка с GitHub не удалась: $($_.Exception.Message)") }
  if ($fail.Count) { $fail | ForEach-Object { [Console]::Out.WriteLine("НЕ ПРОВЕРЕНО: $_") }; exit 1 }
  [Console]::Out.WriteLine("Сверено с GitHub: https://github.com/$Repo ($Ref) · коммит $commit · версия $($v.version) · SHA256 ядра $($v.core_sha256) · $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))")
}

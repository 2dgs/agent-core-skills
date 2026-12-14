<#
.SYNOPSIS
Управление задачами проекта (coordination\TASKS.md).

.DESCRIPTION
Один детерминированный инструмент вместо ручного редактирования файла. Поля статуса меняет только
этот скрипт: иначе TASKS.md рассинхронизируется с блокировками в coordination\.locks.

.EXAMPLE
scripts\task.ps1
Список открытых задач (первые 20).

.EXAMPLE
scripts\task.ps1 -List -Status all -Top 50
Все задачи.

.EXAMPLE
scripts\task.ps1 -Show T-002
Задача, кто её держит, есть ли handoff-файлы.

.EXAMPLE
scripts\task.ps1 -Reserve T-002 -Agent PC-01
Забронировать задачу. Занятую другим агентом взять нельзя.

.EXAMPLE
scripts\task.ps1 -Release T-002
Освободить задачу (снять бронь, статус open).

.EXAMPLE
scripts\task.ps1 -Done T-002 -Summary "Очередь реализована; сборка 0 ошибок; сценарий 13 пройден"
Завершить задачу (снять бронь, статус done).

.EXAMPLE
scripts\task.ps1 -Reopen T-002 -Summary "нужно переделать"
Вернуть выполненную задачу в open.

.EXAMPLE
scripts\task.ps1 -Block T-002 / -Unblock T-002
Заблокировать / снять блокировку.

.EXAMPLE
scripts\task.ps1 -New -Title "..." -Area agent -Priority high -Depends T-001,T-003
Создать задачу.

.NOTES
Имя агента по умолчанию — имя компьютера (на разных машинах оно разное).
Код выхода: 0 — успех, 1 — отказ (занято, зависимости не выполнены, не владелец), 2 — ошибка.
#>
param(
    # Команду можно задать либо -Command Reserve -Id T-001, либо короткой формой -Reserve T-001
    # (короткие switch-параметры ниже — документированный в примерах выше стиль).
    # $Command — только именованный; $Id — позиционный (0), чтобы работало "-Reserve T-001".
    [string]$Command = '',
    [Parameter(Position = 0)]
    [string]$Id = '',
    [string]$Agent = $env:COMPUTERNAME,
    [string]$Title = '',
    # Набор областей задаёт сам проект (строка area в легенде TASKS.md) — здесь только обязательность.
    [string]$Area = '',
    [ValidateSet('critical', 'high', 'medium', 'low')]
    [string]$Priority = 'medium',
    # Массив приходит при вызове из PowerShell (-Depends T-001,T-003), строка с запятыми — через -File.
    [string[]]$Depends = @(),
    [string]$Summary = '',
    [string]$Notes = '',
    [ValidateSet('open', 'in-progress', 'done', 'blocked', 'all')]
    [string]$Status = 'open',
    [int]$Top = 20,
    [switch]$Force,
    [switch]$List,
    [switch]$Show,
    [switch]$Reserve,
    [switch]$Release,
    [switch]$Done,
    [switch]$Reopen,
    [switch]$Block,
    [switch]$Unblock,
    [switch]$New
)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$root = Split-Path -Parent $PSScriptRoot
$file = Join-Path $root 'coordination\TASKS.md'
$lockDir = Join-Path $root 'coordination\.locks'
$handoffDir = Join-Path $root 'coordination\handoffs'
$utf8 = New-Object Text.UTF8Encoding($false)
$today = (Get-Date).ToString('yyyy-MM-dd')

function Fail([string]$msg, [int]$code = 1) {
    [Console]::Error.WriteLine("ОШИБКА: $msg")
    exit $code
}

function One-Line([string]$s) { return (($s -replace '[\r\n]+', ' ').Trim()) }

# Разрешение команды: switch-форма имеет приоритет; смешивать две разные команды нельзя.
$cmdSet = @()
foreach ($c in 'List', 'Show', 'Reserve', 'Release', 'Done', 'Reopen', 'Block', 'Unblock', 'New') {
    if (Get-Variable -Name $c -ValueOnly -Scope Local) { $cmdSet += $c }
}
if ($cmdSet.Count -gt 1) { Fail "Указаны несколько команд ($($cmdSet -join ', ')). Нужна одна." 2 }
if ($cmdSet.Count -eq 1) {
    if ($Command -and $Command -ne $cmdSet[0]) { Fail "Конфликт: -Command $Command и -$($cmdSet[0])" 2 }
    $Command = $cmdSet[0]
}
if (-not $Command) { $Command = 'List' }

# Задача начинается строкой "### T-NNN" и заканчивается перед следующей такой строкой.
$TaskRx = New-Object regex('(?m)^### (T-\d{3})[ \t]*\r?$')

function Get-TaskIndex([string]$text) {
    $idx = @{}
    $ms = $TaskRx.Matches($text)
    for ($i = 0; $i -lt $ms.Count; $i++) {
        $start = $ms[$i].Index
        $end = if ($i + 1 -lt $ms.Count) { $ms[$i + 1].Index } else { $text.Length }
        $idx[$ms[$i].Groups[1].Value] = @{ Start = $start; End = $end }
    }
    return $idx
}

function Get-Block([string]$text, [string]$taskId) {
    $idx = Get-TaskIndex $text
    if (-not $idx.ContainsKey($taskId)) { Fail "задача $taskId не найдена в coordination\TASKS.md" 2 }
    $e = $idx[$taskId]
    return $text.Substring($e.Start, $e.End - $e.Start)
}

function Get-Field([string]$block, [string]$name) {
    $m = [regex]::Match($block, '(?m)^- ' + [regex]::Escape($name) + ': (.*)$')
    if (-not $m.Success) { return $null }
    return $m.Groups[1].Value.TrimEnd([char]13)
}

function Set-Field([string]$block, [string]$name, [string]$value) {
    # Значение всегда в одну строку: перенос строки сломал бы разбор.
    $value = One-Line $value
    # Склейка строками, а не шаблоном замены regex: в шаблоне "$1" и "$&" внутри значения
    # (например, в Summary) превратились бы в куски старой строки.
    $line = "- ${name}: $value"
    $rx = New-Object regex('(?m)^- ' + [regex]::Escape($name) + ': ([^\r\n]*)(\r?\n|$)')
    $m = $rx.Match($block)
    if ($m.Success) {
        return $block.Substring(0, $m.Index) + $line + $m.Groups[2].Value + $block.Substring($m.Index + $m.Length)
    }
    # Поля в записи нет — добавляем его сразу после заголовка.
    $head = New-Object regex('(?m)^(### T-\d{3}[ \t]*)(\r?\n)')
    $hm = $head.Match($block)
    if (-not $hm.Success) { Fail "повреждена запись задачи: нет заголовка" 2 }
    return $block.Insert($hm.Index + $hm.Length, $line + $hm.Groups[2].Value)
}

function Save-Block([string]$text, [string]$taskId, [string]$block) {
    $idx = Get-TaskIndex $text
    $e = $idx[$taskId]
    return $text.Substring(0, $e.Start) + $block + $text.Substring($e.End)
}

function Save-Text([string]$text) { [IO.File]::WriteAllText($file, $text, $utf8) }

# ───────────────────────── блокировки ─────────────────────────

function Get-LockPath([string]$taskId) { return (Join-Path $lockDir "$taskId.lock") }

function Get-LockOwner([string]$taskId) {
    $p = Get-LockPath $taskId
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    return (Get-Content -LiteralPath $p -TotalCount 1 -Encoding UTF8)
}

function Add-Lock([string]$taskId) {
    New-Item -ItemType Directory -Force -Path $lockDir | Out-Null
    $p = Get-LockPath $taskId
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss') + ' UTC'
    $body = @($Agent, $stamp, $env:COMPUTERNAME) -join "`n"
    # CreateNew — атомарно: если файл уже есть, второй агент получит отказ, а не перезапишет чужую бронь.
    $bytes = $utf8.GetBytes($body + "`n")
    $fs = [IO.File]::Open($p, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Close() }
}

function Remove-Lock([string]$taskId) {
    $p = Get-LockPath $taskId
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
}

# ───────────────────────── проверки ─────────────────────────

function Assert-Id {
    if ($Id -notmatch '^T-\d{3}$') { Fail "укажите идентификатор задачи: -Id T-NNN" 2 }
}

function Assert-Owner([string]$block) {
    $owner = Get-Field $block 'owner'
    $lockOwner = Get-LockOwner $Id
    $lockFile = Get-LockPath $Id
    $lockIsMine = (-not (Test-Path -LiteralPath $lockFile)) -or ($lockOwner -eq $Agent)
    if ($owner -eq $Agent -and $lockIsMine) { return }
    if ($Force) {
        [Console]::Error.WriteLine("ВНИМАНИЕ: -Force — действие над задачей $Id, которую держит '$owner' (бронь: '$lockOwner').")
        return
    }
    Fail "задача $Id держит '$owner' (бронь: '$lockOwner'), а вы — '$Agent'. Освободить может владелец либо -Force."
}

function Test-Dependencies([string]$text, [string]$block) {
    $deps = Get-Field $block 'depends'
    if ([string]::IsNullOrWhiteSpace($deps) -or $deps -eq '-') { return }
    $idx = Get-TaskIndex $text
    foreach ($d in ($deps -split ',')) {
        $d = $d.Trim()
        if ($d -eq '') { continue }
        if (-not $idx.ContainsKey($d)) { Fail "задача $Id ссылается на несуществующую зависимость $d" 2 }
        $st = Get-Field (Get-Block $text $d) 'status'
        if ($st -ne 'done') { Fail "задача ${Id}: сначала должна быть выполнена зависимость $d (сейчас '$st')" }
    }
}

# ───────────────────────── команды ─────────────────────────

function Invoke-List {
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $rank = @{ critical = 0; high = 1; medium = 2; low = 3 }
    $rows = @()
    foreach ($k in ((Get-TaskIndex $text).Keys | Sort-Object)) {
        $b = Get-Block $text $k
        $st = Get-Field $b 'status'
        if ($Status -ne 'all' -and $st -ne $Status) { continue }
        $pr = Get-Field $b 'priority'
        $rows += [pscustomobject]@{
            Rank = $(if ($rank.ContainsKey($pr)) { $rank[$pr] } else { 9 })
            Id = $k; St = $st; Pri = $pr; Area = (Get-Field $b 'area'); Owner = (Get-Field $b 'owner'); Title = (Get-Field $b 'title')
        }
    }
    $rows = @($rows | Sort-Object Rank, Id)
    if ($rows.Count -eq 0) { Write-Host "Задач со статусом '$Status' нет."; return }
    $total = $rows.Count
    if ($total -gt $Top) { $rows = @($rows | Select-Object -First $Top) }
    foreach ($r in $rows) {
        $t = $r.Title
        if ($t.Length -gt 80) { $t = $t.Substring(0, 77) + '...' }
        Write-Host ("{0,-7} {1,-11} {2,-8} {3,-6} {4,-12} {5}" -f $r.Id, $r.St, $r.Pri, $r.Area, $r.Owner, $t)
    }
    Write-Host ""
    Write-Host ("Показано {0} из {1} (статус: {2}). Подробности: -Show <Id>" -f $rows.Count, $total, $Status)
}

function Invoke-Show {
    Assert-Id
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    Write-Host ((Get-Block $text $Id).TrimEnd())
    $lockOwner = Get-LockOwner $Id
    Write-Host ""
    if ($lockOwner) { Write-Host "Бронь: coordination\.locks\$Id.lock — '$lockOwner'." }
    else { Write-Host "Брони нет." }
    $handoffs = @()
    if (Test-Path -LiteralPath $handoffDir) {
        $handoffs = @(Get-ChildItem -LiteralPath $handoffDir -Filter "$Id-*.md" | Sort-Object LastWriteTime)
    }
    if ($handoffs.Count -gt 0) {
        Write-Host "Handoff-файлы (незавершённая работа):"
        foreach ($h in $handoffs) { Write-Host ("  coordination\handoffs\" + $h.Name) }
    }
}

function Invoke-Reserve {
    Assert-Id
    if ([string]::IsNullOrWhiteSpace($Agent)) { Fail "укажите -Agent" 2 }
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $b = Get-Block $text $Id
    $st = Get-Field $b 'status'
    $owner = Get-Field $b 'owner'
    if ($st -eq 'done') { Fail "задача $Id уже выполнена" }
    if ($st -eq 'blocked') { Fail "задача $Id заблокирована (причина — в notes)" }
    if ($st -eq 'in-progress' -and $owner -ne $Agent) {
        Fail "задача $Id занята агентом '$owner'. Возьмите другую (-List)."
    }
    Test-Dependencies $text $b
    $lockOwner = Get-LockOwner $Id
    if ($lockOwner -and $lockOwner -ne $Agent) { Fail "задача $Id забронирована агентом '$lockOwner'. Возьмите другую (-List)." }
    try {
        if ($null -eq $lockOwner) { Add-Lock $Id }
    } catch { Fail "не удалось забронировать $Id (.locks\$Id.lock уже существует)" }
    $b = Set-Field $b 'status' 'in-progress'
    $b = Set-Field $b 'owner' $Agent
    $b = Set-Field $b 'updated' $today
    Save-Text (Save-Block $text $Id $b)
    Write-Host "Задача $Id закреплена за '$Agent'. Ветка: $Id-<короткое-имя>. По готовности: -Done $Id -Summary `"...`"."
}

function Invoke-Release {
    Assert-Id
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $b = Get-Block $text $Id
    Assert-Owner $b
    Remove-Lock $Id
    $b = Set-Field $b 'status' 'open'
    $b = Set-Field $b 'owner' '-'
    $b = Set-Field $b 'updated' $today
    Save-Text (Save-Block $text $Id $b)
    Write-Host "Задача $Id освобождена (open). Незавершённую работу опишите в coordination\handoffs\$Id-$Agent.md."
}

function Invoke-Done {
    Assert-Id
    if ([string]::IsNullOrWhiteSpace($Summary)) { Fail "укажите -Summary: что сделано и чем проверено" }
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $b = Get-Block $text $Id
    if ((Get-Field $b 'status') -eq 'done') { Write-Host "Задача $Id уже выполнена."; return }
    Assert-Owner $b
    Remove-Lock $Id
    $b = Set-Field $b 'status' 'done'
    $b = Set-Field $b 'result' $Summary
    $b = Set-Field $b 'updated' $today
    Save-Text (Save-Block $text $Id $b)
    Write-Host "Задача $Id завершена (done)."
}

function Invoke-Reopen {
    Assert-Id
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $b = Get-Block $text $Id
    if ((Get-Field $b 'status') -ne 'done') { Fail "задача $Id не в статусе done" }
    $b = Set-Field $b 'status' 'open'
    $b = Set-Field $b 'owner' '-'
    $b = Set-Field $b 'updated' $today
    if ($Summary) {
        $notes = Get-Field $b 'notes'
        $b = Set-Field $b 'notes' ("$notes [открыта повторно ${today}, ${Agent}: $Summary]")
    }
    Save-Text (Save-Block $text $Id $b)
    Write-Host "Задача $Id снова открыта (open)."
}

function Invoke-Block {
    Assert-Id
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $b = Get-Block $text $Id
    Assert-Owner $b
    $b = Set-Field $b 'status' 'blocked'
    $b = Set-Field $b 'updated' $today
    if ($Summary) { $b = Set-Field $b 'notes' ((Get-Field $b 'notes') + " [блок ${today}, ${Agent}: $Summary]") }
    Save-Text (Save-Block $text $Id $b)
    Write-Host "Задача $Id заблокирована. Причина — в notes; бронь сохранена."
}

function Invoke-Unblock {
    Assert-Id
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $b = Get-Block $text $Id
    Assert-Owner $b
    $lockOwner = Get-LockOwner $Id
    $b = Set-Field $b 'status' $(if ($lockOwner -eq $Agent) { 'in-progress' } else { 'open' })
    $b = Set-Field $b 'updated' $today
    Save-Text (Save-Block $text $Id $b)
    Write-Host "Задача $Id разблокирована ($((Get-Field $b 'status')))."
}

function Invoke-New {
    if ([string]::IsNullOrWhiteSpace($Title)) { Fail "укажите -Title" 2 }
    if ([string]::IsNullOrWhiteSpace($Area)) { Fail "укажите -Area (область задачи; набор областей — в легенде coordination\TASKS.md)" 2 }
    $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $idx = Get-TaskIndex $text
    $max = 0
    foreach ($k in $idx.Keys) { $n = [int]$k.Substring(2); if ($n -gt $max) { $max = $n } }
    $newId = 'T-{0:d3}' -f ($max + 1)
    $dep = '-'
    $list = @($Depends | ForEach-Object { "$_" -split '[,\s]+' } |
        Where-Object { $_.Trim() } | ForEach-Object { $_.Trim().ToUpper() })
    foreach ($d in $list) { if (-not $idx.ContainsKey($d)) { Fail "зависимость $d не существует" 2 } }
    if ($list.Count -gt 0) { $dep = ($list | Select-Object -Unique) -join ', ' }
    if ([string]::IsNullOrWhiteSpace($Notes)) { $Notes = '-' }
    $lines = @(
        "### $newId",
        "- status: open",
        "- area: $(One-Line $Area)",
        "- priority: $Priority",
        "- owner: -",
        "- updated: $today",
        "- depends: $dep",
        "- title: $(One-Line $Title)",
        "- result: -",
        "- notes: $(One-Line $Notes)"
    )
    # Концы строк — как в самом файле: иначе на CRLF-файле новая запись получит LF и окончания смешаются.
    $eol = if ($text -match "`r`n") { "`r`n" } else { "`n" }
    $block = ($lines -join $eol) + $eol
    Save-Text ($text.TrimEnd() + $eol + $eol + $block)
    Write-Host "Создана задача ${newId}: $(One-Line $Title)"
}

switch ($Command) {
    'List'     { Invoke-List }
    'Show'     { Invoke-Show }
    'Reserve'  { Invoke-Reserve }
    'Release'  { Invoke-Release }
    'Done'     { Invoke-Done }
    'Reopen'   { Invoke-Reopen }
    'Block'    { Invoke-Block }
    'Unblock'  { Invoke-Unblock }
    'New'      { Invoke-New }
    # Без default опечатка в -Command уходила бы молча, с кодом 0.
    default    { Fail "неизвестная команда '$Command'. Доступны: List, Show, Reserve, Release, Done, Reopen, Block, Unblock, New." 2 }
}

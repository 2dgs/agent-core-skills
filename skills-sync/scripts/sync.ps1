# skills-sync: compare skill copies with the source repo and optionally repair them.
#   sync.ps1                         report only
#   sync.ps1 -Fix                    overwrite DRIFT / create MISSING copies from the repo
#   -Repo <path>                     source of truth (a clone of the skills repo). Default: the repo
#                                    this script belongs to; if the script is a copy - ~/.zcode/skills
#   -Targets "C:\proj","D:\x"        project roots to scan (.zcode\skills, .agents\skills);
#                                    the user-level ~/.agents/skills is always scanned
# EXTRA files (present in a copy, absent in the repo) are reported but never touched.
[CmdletBinding()]
param(
    [string]$Repo = '',
    [switch]$Fix,
    [string[]]$Targets = @()
)

$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine("ERROR: $msg")
    exit 2
}

function Get-SkillDirs([string]$root) {
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return @() }
    return @(Get-ChildItem -LiteralPath $root -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md')
    })
}

# 1) Source of truth. A copy of this skill must not take its own folder for the source,
#    so the default is the repo the script sits in, or the user-level clone.
if (-not $Repo) {
    $own = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $user = Join-Path $env:USERPROFILE '.zcode\skills'
    foreach ($c in $own, $user) {
        if ((Test-Path -LiteralPath (Join-Path $c '.git')) -and (Get-SkillDirs $c).Count -gt 0) { $Repo = $c; break }
    }
    if (-not $Repo) { Fail "skills repo not found. Pass -Repo <path to its clone>." }
}
if (-not (Test-Path -LiteralPath $Repo -PathType Container)) { Fail "repo folder not found: $Repo" }
$repoSkills = Get-SkillDirs $Repo
if ($repoSkills.Count -eq 0) { Fail "no skills (<name>\SKILL.md) in repo: $Repo" }
Write-Host "source repo: $Repo"

# 2) Is the source clone itself current? Both directions of "skills did not get updated":
#    it lagged behind GitHub, or its changes never left this machine.
if (Test-Path -LiteralPath (Join-Path $Repo '.git')) {
    $env:GIT_TERMINAL_PROMPT = '0'      # never wait for a prompt: the script is run by agents
    $env:GCM_INTERACTIVE = 'never'
    $ErrorActionPreference = 'Continue'
    git -C $Repo fetch --quiet 2>$null
    $fetched = ($LASTEXITCODE -eq 0)
    $behind = git -C $Repo rev-list --count 'HEAD..@{u}' 2>$null
    $hasUpstream = ($LASTEXITCODE -eq 0)
    $ahead = git -C $Repo rev-list --count '@{u}..HEAD' 2>$null
    $dirty = @(git -C $Repo status --porcelain 2>$null).Count
    $ErrorActionPreference = 'Stop'
    if (-not $fetched) { Write-Host "WARN: git fetch failed (offline?); cannot tell if the repo is current" }
    if (-not $hasUpstream) { Write-Host "WARN: no upstream branch; cannot tell if the repo is current" }
    if ($fetched -and $hasUpstream) {
        if ([int]$behind -gt 0) { Write-Host "REPO BEHIND its upstream by $behind commit(s). Run: git -C `"$Repo`" pull --ff-only" }
        if ([int]$ahead -gt 0) { Write-Host "REPO AHEAD of its upstream by $ahead commit(s): push them, or they exist only on this machine" }
        if ([int]$behind -eq 0 -and [int]$ahead -eq 0) { Write-Host "repo up to date with its upstream" }
    }
    if ($dirty -gt 0) { Write-Host "REPO HAS LOCAL CHANGES in $dirty file(s): they exist only in this clone until committed and pushed" }
}

# 3) Copies to check
$copyRoots = @()
$userAgents = Join-Path $env:USERPROFILE '.agents\skills'
if (Test-Path -LiteralPath $userAgents) { $copyRoots += $userAgents }
foreach ($t in $Targets) {
    if (-not (Test-Path -LiteralPath $t)) { Write-Host "WARN: target not found: $t"; continue }
    foreach ($sub in '.zcode\skills', '.agents\skills') {
        $p = Join-Path $t $sub
        if (Test-Path -LiteralPath $p) { $copyRoots += $p }
    }
}

# 4) Compare. Relative paths are built from the directory object itself, not by trimming a
#    string prefix: the same folder can come as a short (8.3) or long path.
$managed = @{}
$repoHashes = @{}
foreach ($d in $repoSkills) {
    $managed[$d.Name] = $true
    foreach ($f in (Get-ChildItem -LiteralPath $d.FullName -Recurse -File)) {
        $rel = $d.Name + '/' + $f.FullName.Substring($d.FullName.Length + 1).Replace('\', '/')
        $repoHashes[$rel] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
    }
}

$drift = 0; $extra = 0
foreach ($copyRoot in $copyRoots) {
    Write-Host ""
    Write-Host "== COPY: $copyRoot"
    foreach ($rel in ($repoHashes.Keys | Sort-Object)) {
        $copyPath = Join-Path $copyRoot ($rel.Replace('/', '\'))
        $repoPath = Join-Path $Repo ($rel.Replace('/', '\'))
        if (-not (Test-Path -LiteralPath $copyPath)) {
            Write-Host "  MISSING  $rel"
            $drift++
            if ($Fix) {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $copyPath) | Out-Null
                Copy-Item -LiteralPath $repoPath -Destination $copyPath -Force
                Write-Host "    -> fixed (copied from repo)"
            }
        }
        elseif ((Get-FileHash -LiteralPath $copyPath -Algorithm SHA256).Hash -ne $repoHashes[$rel]) {
            Write-Host "  DRIFT    $rel"
            $drift++
            if ($Fix) {
                Copy-Item -LiteralPath $repoPath -Destination $copyPath -Force
                Write-Host "    -> fixed (overwritten from repo)"
            }
        }
    }

    # Files the repo does not know about - inside managed skills only. Scanned after MISSING are
    # restored, so a skill recognized late (its SKILL.md was missing) is still checked.
    $foreign = @()
    foreach ($d in (Get-SkillDirs $copyRoot)) {
        if (-not $managed.ContainsKey($d.Name)) { $foreign += $d.Name; continue }
        foreach ($f in (Get-ChildItem -LiteralPath $d.FullName -Recurse -File)) {
            $rel = $d.Name + '/' + $f.FullName.Substring($d.FullName.Length + 1).Replace('\', '/')
            if (-not $repoHashes.ContainsKey($rel)) {
                Write-Host "  EXTRA    $rel (not in the repo; local change? ask user)"
                $drift++; $extra++
            }
        }
    }
    if ($foreign.Count -gt 0) { Write-Host "  (not managed by this repo, ignored: $($foreign -join ', '))" }
}

Write-Host ""
if ($copyRoots.Count -eq 0) {
    Write-Host "no copies found (checked ~/.agents/skills and -Targets). Nothing to sync."
}
elseif ($drift -eq 0) { Write-Host "OK: all copies match the repo" }
elseif ($Fix) { Write-Host "done: fixes applied; $extra EXTRA file(s) not touched" }
else { Write-Host "drift found: $drift file(s). Run with -Fix to overwrite copies from the repo (EXTRA files are never touched)." }

# skills-sync: compare skill copies against the repo (source of truth) and optionally fix them.
# Usage:
#   sync.ps1 -Check                    report drift only (user-level copies)
#   sync.ps1 -Check -Targets "C:\proj" scan project roots too (.zcode\skills, .agents\skills)
#   sync.ps1 -Fix                      overwrite drifted/missing copies with repo versions
param(
    [switch]$Check,
    [switch]$Fix,
    [string[]]$Targets = @()
)

$ErrorActionPreference = 'Stop'

# Repo root = parent of this skill's folder (script is at <repo>\skills-sync\scripts\)
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$repoSkills = Get-ChildItem -Path $repo -Directory | Where-Object {
    Test-Path (Join-Path $_.FullName -ChildPath 'SKILL.md')
}
if (-not $repoSkills) {
    Write-Error "No skills found in repo: $repo"
}

# 1) Repo freshness: is the clone behind origin?
# git пишет прогресс в stderr; с ErrorActionPreference=Stop это становится исключением,
# поэтому здесь EAP временно понижаем.
$ErrorActionPreference = 'Continue'
git -C $repo fetch --quiet 2>$null
if ($LASTEXITCODE -eq 0) {
    $hasOrigin = git -C $repo rev-parse --verify --quiet origin/main
    if (-not $hasOrigin) {
        Write-Host "WARN: no origin/main configured; repo freshness unknown"
    } else {
        $behind = git -C $repo rev-list --count HEAD..origin/main 2>$null
        if ([int]$behind -gt 0) {
            Write-Host "REPO BEHIND origin/main by $behind commit(s). Run: git -C `"$repo`" pull --ff-only"
        } else {
            Write-Host "repo up to date with origin/main"
        }
    }
} else {
    Write-Host "WARN: git fetch failed (not a git repo or no network); repo freshness unknown"
}
$ErrorActionPreference = 'Stop'

# 2) Copy locations to check
$copyRoots = @()
$userAgents = Join-Path $env:USERPROFILE '.agents\skills'
if (Test-Path $userAgents) { $copyRoots += $userAgents }
foreach ($t in $Targets) {
    foreach ($sub in '.zcode\skills', '.agents\skills') {
        $p = Join-Path $t $sub
        if (Test-Path $p) { $copyRoots += $p }
    }
}
if ($copyRoots.Count -eq 0) {
    Write-Host "no copies found (checked ~/.agents/skills and -Targets). Nothing to sync."
    exit 0
}

# Repo file -> sha256 map (paths relative to repo root, forward slashes)
$repoHashes = @{}
foreach ($skillDir in $repoSkills) {
    Get-ChildItem -Path $skillDir.FullName -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($repo.Length + 1).Replace('\', '/')
        $repoHashes[$rel] = (Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash
    }
}

$drift = 0

foreach ($copyRoot in $copyRoots) {
    Write-Host ""
    Write-Host "== COPY: $copyRoot =="

    $copyFiles = Get-ChildItem -Path $copyRoot -Recurse -File |
        ForEach-Object { $_.FullName.Substring($copyRoot.Length + 1).Replace('\', '/') }

    foreach ($rel in ($repoHashes.Keys | Sort-Object)) {
        $copyPath = Join-Path $copyRoot ($rel.Replace('/', '\'))
        $repoPath = Join-Path $repo ($rel.Replace('/', '\'))
        if (-not (Test-Path $copyPath)) {
            Write-Host "  MISSING  $rel"
            $drift++
            if ($Fix) {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $copyPath) | Out-Null
                Copy-Item -Path $repoPath -Destination $copyPath -Force
                Write-Host "    -> fixed (copied from repo)"
            }
            continue
        }
        $copyHash = (Get-FileHash -Path $copyPath -Algorithm SHA256).Hash
        if ($copyHash -ne $repoHashes[$rel]) {
            Write-Host "  DRIFT    $rel"
            $drift++
            if ($Fix) {
                Copy-Item -Path $repoPath -Destination $copyPath -Force
                Write-Host "    -> fixed (overwritten from repo)"
            }
        }
    }

    # files present in copy but absent in repo (possible local work - never touched)
    foreach ($rel in $copyFiles) {
        if (-not $repoHashes.ContainsKey($rel)) {
            Write-Host "  EXTRA    $rel (not in repo; local change? ask user)"
            $drift++
        }
    }
}

Write-Host ""
if ($drift -eq 0) {
    Write-Host "OK: all copies match the repo"
} elseif ($Fix) {
    Write-Host "done: fixes applied (review EXTRA entries above - they were NOT touched)"
} else {
    Write-Host "drift found: $drift file(s). Run with -Fix to overwrite copies from repo (EXTRA files are never touched)."
}

#!/usr/bin/env bash
# skills-sync harness: the behaviour sync.ps1 must have. USERPROFILE is redirected to a sandbox,
# so the real ~/.zcode/skills and ~/.agents/skills are never touched.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT"
A="${SKILLS_TEST_WORK:-/tmp/skills-tests}/sync"
pass=0; fail=0
has()    { grep -q -- "$2" "$A/out.log" && { pass=$((pass+1)); echo "PASS        $1"; } || { fail=$((fail+1)); echo "FAIL        $1 — no output matching [$2]"; }; }
hasnot() { grep -q -- "$2" "$A/out.log" && { fail=$((fail+1)); echo "FAIL        $1 — output must NOT match [$2]"; } || { pass=$((pass+1)); echo "PASS        $1"; }; }
ok()     { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "PASS        $1"; else fail=$((fail+1)); echo "FAIL        $1 (got [$3], want [$2])"; fi; }
run() { local script="$1"; shift
  USERPROFILE="$(cygpath -w "$A/home")" powershell -NoProfile -File "$(cygpath -w "$script")" "$@" > "$A/out.log" 2>&1
  echo "---- exit=$?  $(basename "$(dirname "$(dirname "$script")")")/…/sync.ps1 $*"
  sed 's/^/      /' "$A/out.log" | cut -c1-170; return 0; }

# Overlay the working tree of $SRC onto a clone, so the harness tests uncommitted edits too.
snapshot() { local dest="$1"; for d in "$SRC"/*/; do cp -r "$d" "$dest/"; done; }
# Guards against testing a stale script: the version under test must be the working-tree one.
guard() { cmp -s "$SRC/skills-sync/scripts/sync.ps1" "$1/skills-sync/scripts/sync.ps1" || { echo "HARNESS ERROR: $1 holds a stale sync.ps1"; exit 9; }; }

rm -rf "$A"; mkdir -p "$A/home" "$A/proj/.zcode/skills" "$A/t1/.agents/skills"
git clone -q "$SRC" "$A/home/.zcode/skills" && snapshot "$A/home/.zcode/skills" && guard "$A/home/.zcode/skills"
cp -r "$A/home/.zcode/skills/skills-sync" "$A/proj/.zcode/skills/"
echo "# local edit in a project copy" >> "$A/proj/.zcode/skills/skills-sync/SKILL.md"
HOME_CLONE="$(cygpath -w "$A/home/.zcode/skills")"
PROJ="$(cygpath -w "$A/proj")"; T1="$(cygpath -w "$A/t1")"

echo "##### S1  script run from a project copy: the source is the user-level clone, the copy itself is checked"
run "$A/proj/.zcode/skills/skills-sync/scripts/sync.ps1" -Targets "$PROJ"
has    "S1a stale copy reported"                    "DRIFT    skills-sync/SKILL.md"
has    "S1b upstream state reported (clone is current)" "up to date"
hasnot "S1c no false OK"                            "OK: all copies match"
run "$A/proj/.zcode/skills/skills-sync/scripts/sync.ps1" -Fix -Targets "$PROJ"
has "S1d fix reported"                              "fixed (overwritten from repo)"
cmp -s "$A/proj/.zcode/skills/skills-sync/SKILL.md" "$A/home/.zcode/skills/skills-sync/SKILL.md"; ok "S1e -Fix restored the copy" 0 $?
run "$A/proj/.zcode/skills/skills-sync/scripts/sync.ps1" -Targets "$PROJ"
has    "S1f clean after fix"                        "OK: all copies match"

echo "##### S2  upstream branch is not 'main'"
git init -q --bare -b master "$A/bare.git"
# The source repo may be on a task branch (work happens in task branches), so the harness
# takes whatever branch the clone checked out instead of assuming 'main'.
git clone -q "$SRC" "$A/m" && snapshot "$A/m" && guard "$A/m" && git -C "$A/m" commit -qam "snapshot of working tree" \
  && git -C "$A/m" remote set-url origin "$(cygpath -w "$A/bare.git")" \
  && MB="$(git -C "$A/m" rev-parse --abbrev-ref HEAD)" && git -C "$A/m" push -q -u origin "${MB}:master"
run "$A/m/skills-sync/scripts/sync.ps1"
has    "S2a current on a non-main upstream"         "up to date"
hasnot "S2b no false warning"                       "WARN"
echo x >> "$A/m/skills-sync/SKILL.md"; git -C "$A/m" commit -qam "newer commit"; git -C "$A/m" push -q origin "${MB}:master"; git -C "$A/m" reset -q --hard HEAD~1
run "$A/m/skills-sync/scripts/sync.ps1"
has "S2c behind is detected on a non-main upstream" "REPO BEHIND its upstream by 1"

echo "##### S3  changes that exist only in the local clone (the 'GitHub never gets them' case)"
echo y >> "$A/m/skills-sync/SKILL.md"; git -C "$A/m" commit -qam "unpushed"; echo z >> "$A/m/skills-sync/SKILL.md"
run "$A/m/skills-sync/scripts/sync.ps1"
has "S3a unpushed commits reported"                 "AHEAD"
has "S3b uncommitted changes reported"              "LOCAL CHANGES"

echo "##### S4  a foreign skill in the copy root is ignored; EXTRA inside a managed skill is kept"
mkdir -p "$A/t1/.agents/skills/my-own-skill" "$A/t1/.agents/skills/ponytail"
echo "# mine" > "$A/t1/.agents/skills/my-own-skill/SKILL.md"; echo x > "$A/t1/.agents/skills/my-own-skill/extra.txt"
echo "local notes" > "$A/t1/.agents/skills/ponytail/local-notes.md"
run "$A/home/.zcode/skills/skills-sync/scripts/sync.ps1" -Repo "$HOME_CLONE" -Fix -Targets "$T1"
has    "S4a missing skills copied"                  "MISSING  ub-mode/SKILL.md"
hasnot "S4b foreign skill files are not EXTRA"      "my-own-skill/extra.txt"
has    "S4c foreign skill named once as ignored"    "ignored: my-own-skill"
has    "S4d local file in a managed skill reported" "EXTRA    ponytail/local-notes.md"
ok "S4e -Fix never deletes EXTRA files" 0 $([ -f "$A/t1/.agents/skills/ponytail/local-notes.md" ]; echo $?)
run "$A/home/.zcode/skills/skills-sync/scripts/sync.ps1" -Repo "$HOME_CLONE" -Targets "$T1"
has "S4f only the EXTRA is left as drift"           "drift found: 1 file(s)"

echo "##### S5  bad input must not pass silently"
run "$A/home/.zcode/skills/skills-sync/scripts/sync.ps1" -Repo "$(cygpath -w "$A")"
has "S5a not a skills repo -> clear error"          "ERROR"
run "$A/home/.zcode/skills/skills-sync/scripts/sync.ps1" -Targets "$T1"
hasnot "S5b default source found (own repo), no error" "ERROR"
run "$A/home/.zcode/skills/skills-sync/scripts/sync.ps1" -Chek
hasnot "S5c unknown parameter is not silently ignored" "up to date"

echo
echo "RESULT: pass=$pass fail=$fail"
[ "$fail" = 0 ]

#!/usr/bin/env bash
# Regression test for project-agent-workflow/references/commands.md: every command line of the cheat
# sheet is extracted from the file and run, in order, through Git Bash (the shell a ZCode agent uses
# on this machine) inside a throwaway project with a real local remote.
#   - cmdlet lines are run the way commands.md tells an agent to run them in bash: powershell -Command
#   - gh lines need GitHub and are skipped
#   - exit 1 + "ОШИБКА:" from task.ps1 is the script's deliberate refusal (artificial sandbox state), not a doc bug
# All harness files live outside the project, so `git add -A` in the commands never picks them up.
# Exit code of this harness: 0 when nothing is BROKEN.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT"
DOC="$SRC/project-agent-workflow/references/commands.md"
P="${SKILLS_TEST_WORK:-/tmp/skills-tests}/docproj"
OUT="${SKILLS_TEST_WORK:-/tmp/skills-tests}/doc.out"
pass=0; fail=0; skip=0

rm -rf "$P" "$P-remote.git"
mkdir -p "$P/scripts" "$P/coordination/handoffs" "$P/coordination/messages/PC-01/archive" "$P/coordination/agents"
cp "$SRC/project-agent-setup/scripts/task.ps1" "$P/scripts/"
cp "$SRC/project-agent-setup/assets/TASKS.md.template" "$P/coordination/TASKS.md"
cp "$SRC/project-agent-setup/assets/handoff-TEMPLATE.md" "$P/coordination/handoffs/_TEMPLATE.md"
cp "$SRC/project-agent-setup/assets/message-TEMPLATE.md" "$P/coordination/messages/_TEMPLATE.md"
echo "state" > "$P/coordination/STATE.md"
echo "msg"  > "$P/coordination/messages/PC-01/2026-12-05_X_тема.md"
git init -q --bare -b main "$P-remote.git"
( cd "$P" && git -c core.autocrlf=false init -q -b main . && git add -A && git commit -q -m init \
  && git remote add origin "$(cygpath -w "$P-remote.git")" && git push -q -u origin main ) || { echo "HARNESS ERROR: sandbox setup failed"; exit 9; }
cd "$P" || exit 9
git config core.autocrlf false
TASK="powershell -NoProfile -File scripts/task.ps1"

pre() { case "$1" in
  "## Работа") echo change > feature.txt ;;
  "## Передача работы (handoff)") $TASK -Reopen T-002 >/dev/null 2>&1; $TASK -Reserve T-002 >/dev/null 2>&1 ;;
  "## Синхронизация при расхождении") git add coordination >/dev/null 2>&1; git commit -qm "coord: state" >/dev/null 2>&1 ;;
esac; }

sub() { local s="$1"
  s="${s//T-005-<ветка из handoff>/T-002-outbox}"; s="${s//T-005-<агент>.md/T-002-<агент>.md}"; s="${s//T-005/T-002}"
  s="${s//<ИМЯ>/PC-01}"; s="${s//<КОМУ>/PC-02}"; s="${s//<ОТ>/PC-01}"; s="${s//<агент>/PC-01}"
  printf '%s' "$s"; }

run() { local raw="$1" line cmd
  line="$(sub "$(printf '%s' "$raw" | sed 's/^[[:space:]]*//')")"
  if [ -z "$line" ]; then return; fi
  case "$line" in
    '#'*) return ;;
    gh\ *) skip=$((skip+1)); printf 'SKIP      %s\n' "$line"; return ;;
  esac
  # a trailing comment may carry an example ("# или -Block …"); the command itself is still checkable
  case "$line" in *'…'*) line="$(printf '%s' "${line%%\#*}" | sed 's/[[:space:]]*$//')" ;; esac
  case "$line" in *'<'*|*'…'*) skip=$((skip+1)); printf 'SKIP      %s   (placeholder left)\n' "$line"; return ;; esac
  case "$line" in
    Get-Content*|Get-ChildItem*|Copy-Item*|New-Item*|Move-Item*) cmd=(powershell -NoProfile -Command "$line") ;;
    *) cmd=(bash -c "$line") ;;
  esac
  "${cmd[@]}" > "$OUT" 2>&1; local code=$?
  if [ "$code" = 0 ]; then pass=$((pass+1)); printf 'OK        %s\n' "$line"
  elif [ "$code" = 1 ] && grep -q '^ОШИБКА:' "$OUT"; then pass=$((pass+1)); printf 'OK-state  %s   (task.ps1 refusal: %s)\n' "$line" "$(head -1 "$OUT" | cut -c1-70)"
  else fail=$((fail+1)); printf 'BROKEN    %s\n          | exit=%s: %s\n' "$line" "$code" "$(grep -v '^\s*$' "$OUT" | head -2 | tr '\n' ' ' | cut -c1-170)"; fi
}

echo "push.autoSetupRemote (global): [$(git config --global --get push.autoSetupRemote)]"
while IFS= read -r raw; do
  case "$raw" in '## '*) pre "$raw"; echo; echo "$raw" ;; esac
  run "$raw"
done < <(awk '/^```powershell/{on=1; next} /^```/{on=0} on' "$DOC")

echo
echo "RESULT: ok=$pass broken=$fail skipped=$skip"
[ "$fail" = 0 ]

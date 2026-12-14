#!/usr/bin/env bash
# Regression runs for the skills repo. Everything runs in sandboxes under the temp folder:
# the real ~/.zcode/skills and real projects are never touched. Needs Git Bash and PowerShell;
# check.py also needs Python 3.  Exit code 0 = all green.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
rc=0

run() { echo; echo "################ $1"; shift; "$@" || { rc=1; echo "!!!! FAILED: $1"; }; }

run "static audit"            python -I "$HERE/check.py" "$ROOT"
run "task.ps1 matrix"         bash "$HERE/t_task.sh"
run "commands.md in Git Bash" bash "$HERE/t_doccmds.sh"
run "sync.ps1"                bash "$HERE/t_sync.sh"

echo
if [ "$rc" = 0 ]; then echo "ALL GREEN"; else echo "SOMETHING FAILED (see !!!! above)"; fi
exit "$rc"

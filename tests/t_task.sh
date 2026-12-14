#!/usr/bin/env bash
# Audit harness for task.ps1, run through Git Bash (the shell ZCode agents use on this machine).
# Each case checks the exit code; state checks read TASKS.md afterwards.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT"
SB="${SKILLS_TEST_WORK:-/tmp/skills-tests}/task"
T="$SB/coordination/TASKS.md"
pass=0; fail=0

setup() {
  rm -rf "$SB"; mkdir -p "$SB/scripts" "$SB/coordination"
  cp "$SRC/project-agent-setup/scripts/task.ps1" "$SB/scripts/"
  cp "$SRC/project-agent-setup/assets/TASKS.md.template" "$T"
}
ck() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "PASS        $1 = [$3]"; else fail=$((fail+1)); echo "FAIL        $1: got [$3], want [$2]"; fi; }
fld() { awk -v id="### $1" -v name="$2" '$0==id{on=1;next} on&&/^### /{exit} on&&index($0,"- " name ": ")==1{print substr($0,length(name)+5); exit}' "$T"; }
lock() { [ -f "$SB/coordination/.locks/$1.lock" ] && echo yes || echo no; }
# t <label> <expected exit> <args...>
t() { local label="$1" want="$2"; shift 2
  powershell -NoProfile -File "$(cygpath -w "$SB/scripts/task.ps1")" "$@" > "$SB/out.log" 2>&1
  local got=$?
  if [ "$got" = "$want" ]; then pass=$((pass+1)); echo "PASS  exit=$got  $label"; else fail=$((fail+1)); echo "FAIL  exit=$got (want $want)  $label"; fi
  head -1 "$SB/out.log" | sed 's/^/          | /'
}

setup
echo "##### 1. lifecycle"
t "A1  -List"                      0 -List
t "A2  -Reserve T-001 by A1"       0 -Reserve T-001 -Agent A1
ck "A2  status"          in-progress "$(fld T-001 status)"
ck "A2  owner"           A1         "$(fld T-001 owner)"
ck "A2  lock exists"     yes        "$(lock T-001)"
t "A3  -Reserve T-001 by A2 (busy)" 1 -Reserve T-001 -Agent A2
t "A4  -Show T-001"                0 -Show T-001
ck "A4  lock owner shown" "Бронь" "$(grep -o 'Бронь' "$SB/out.log" | head -1)"
t "A5  -Block"                     0 -Block T-001 -Agent A1 -Summary "жду ответа"
ck "A5  status"          blocked    "$(fld T-001 status)"
t "A5b -Reserve while blocked"     1 -Reserve T-001 -Agent A1
t "A6  -Unblock"                   0 -Unblock T-001 -Agent A1
ck "A6  status"          in-progress "$(fld T-001 status)"
t "A7  -Done (cyrillic summary)"   0 -Done T-001 -Agent A1 -Summary "сделано; проверено сборкой"
ck "A7  status"          done       "$(fld T-001 status)"
ck "A7  result"          "сделано; проверено сборкой" "$(fld T-001 result)"
ck "A7  lock removed"    no         "$(lock T-001)"
t "A8  -Done again (idempotent)"   0 -Done T-001 -Agent A1 -Summary "again"
t "A8b -Release done task by other" 1 -Release T-001 -Agent A2
t "A9  -Reopen by A2"              0 -Reopen T-001 -Agent A2 -Summary "нужно переделать"
ck "A9  status"          open       "$(fld T-001 status)"
ck "A9  notes has reopen note" "yes" "$(grep -q 'открыта повторно' <<<"$(fld T-001 notes)" && echo yes || echo no)"

echo "##### 2. dependencies"
t "A10 -New T-003 (depends T-001)" 0 -New -Title "Третья задача" -Area docs -Priority high -Depends T-001 -Notes "заметка"
ck "A10 created"         "### T-003" "$(grep '^### T-003' "$T")"
ck "A10 depends"         T-001      "$(fld T-003 depends)"
ck "A10 title"           "Третья задача" "$(fld T-003 title)"
t "A11 -Reserve T-003, dep open"   1 -Reserve T-003 -Agent A1
t "A11b -Reserve T-001"            0 -Reserve T-001 -Agent A1
t "A11c -Done T-001"               0 -Done T-001 -Agent A1 -Summary "ок"
t "A13 -Reserve T-003, dep done"   0 -Reserve T-003 -Agent A1
t "A13b -Reserve again, same agent (idempotent)" 0 -Reserve T-003 -Agent A1
ck "A13b status"        in-progress "$(fld T-003 status)"

echo "##### 3. ownership"
t "A14  -Release by other agent"   1 -Release T-003 -Agent A2
t "A14b -Release -Force"           0 -Release T-003 -Agent A2 -Force
ck "A14b status"         open       "$(fld T-003 status)"
ck "A14b owner"          -          "$(fld T-003 owner)"

echo "##### 4. input validation"
t "A15 -Command Reserv (typo)"     2 -Command Reserv -Id T-001
t "A16a -Show T-1 (bad id format)" 2 -Show T-1
t "A16b -Show (no id)"             2 -Show
t "A16c -Show T-999 (unknown id)"  2 -Show T-999
t "A20a -New without -Area"        2 -New -Title "x"
t "A20b -New without -Title"       2 -New -Area docs
t "A20c -New with unknown dep"     2 -New -Title "x" -Area docs -Depends T-777
t "A21 -List -Show (two commands)" 2 -List -Show
t "A22b -Command List -Show (conflict)" 2 -Command List -Show

echo "##### 5. text handling"
t "A17a -Reserve T-003"            0 -Reserve T-003 -Agent A1
t "A17b -Done, summary contains \$1 and \$&" 0 -Done T-003 -Agent A1 -Summary 'итого $1 и $&'
ck "A17b result stored verbatim" 'итого $1 и $&' "$(fld T-003 result)"
t "A19 -New -Depends T-001,T-003 (comma, via bash)" 0 -New -Title "x" -Area docs -Depends T-001,T-003
ck "A19 depends stored"  "T-001, T-003" "$(fld T-004 depends)"

echo "##### 6. listing"
t "A18a -List -Status all -Top 50" 0 -List -Status all -Top 50
ck "A18a all tasks listed" 4 "$(grep -c '^T-0' "$SB/out.log")"
t "A18b -List -Status in-progress" 0 -List -Status in-progress
t "A22 -Command Reserve -Id T-002 (old form)" 0 -Command Reserve -Id T-002 -Agent A1
t "A23 -Done a task that was never reserved" 1 -Done T-004 -Agent A1 -Summary "x"

echo "##### 7. same script invoked from PowerShell directly (as in the .EXAMPLE block)"
W=$(cygpath -w "$SB/scripts/task.ps1")
powershell -NoProfile -Command "& '$W' -New -Title 'ps-direct' -Area docs -Depends T-001,T-003; exit \$LASTEXITCODE" > "$SB/out.log" 2>&1
if [ $? = 0 ]; then pass=$((pass+1)); echo "PASS  exit=0  A24 -Depends T-001,T-003 unquoted, from PowerShell"; else fail=$((fail+1)); echo "FAIL  exit=$? (want 0)  A24 -Depends T-001,T-003 unquoted, from PowerShell"; fi
head -1 "$SB/out.log" | sed 's/^/          | /'
[ "$(fld T-005 depends)" = "T-001, T-003" ] && { pass=$((pass+1)); echo "PASS        A24 depends = [T-001, T-003]"; } || { fail=$((fail+1)); echo "FAIL        A24 depends: got [$(fld T-005 depends)], want [T-001, T-003]"; }

echo "##### 8. CRLF TASKS.md (project cloned with autocrlf=true)"
setup; sed -i 's/$/\r/' "$T"
t "A20 -Reserve T-001 on CRLF file" 0 -Reserve T-001 -Agent A1
echo "          after -Reserve: $(file -b "$T" | sed 's/.*text//')"
ck "A20 line endings stay uniform" "" "$(file -b "$T" | grep -o 'CRLF, LF')"

echo "##### 9. detail: A24 full error, and -New on a CRLF file"
powershell -NoProfile -Command "& '$W' -New -Title 'ps-direct' -Area docs -Depends T-001,T-003; exit \$LASTEXITCODE" > "$SB/out.log" 2>&1
echo "  A24 exit=$?"; sed 's/^/    /' "$SB/out.log" | cut -c1-230 | head -6
t "A25 -New on CRLF file" 0 -New -Title "новая" -Area docs
echo "          after -New: $(file -b "$T" | sed 's/.*text//')"
ck "A25 line endings stay uniform after -New" "" "$(file -b "$T" | grep -o 'CRLF, LF')"

echo
echo "RESULT: pass=$pass fail=$fail"
[ "$fail" = 0 ]

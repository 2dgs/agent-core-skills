"""Static audit of a skills repo.  Usage: python -I check.py <repo_root>

Checks what a validator would check: frontmatter, documented script parameters against the script,
files and numbered sections referenced by the docs, template placeholders, leftovers from other
projects. Exit code: 0 = no problems, 1 = problems found.
"""
import re
import sys
import pathlib

root = pathlib.Path(sys.argv[1])
problems = []


def note(msg):
    problems.append(msg)
    print("  !! " + msg)


def split_frontmatter(text):
    if not text.startswith("---"):
        raise ValueError("no frontmatter")
    end = text.find("\n---", 3)
    if end < 0:
        raise ValueError("unterminated frontmatter")
    meta, order = {}, []
    for line in text[3:end].strip("\n").splitlines():
        m = re.match(r"^([A-Za-z][\w-]*):\s*(.*)$", line)
        if not m:
            raise ValueError("bad frontmatter line: %r" % line)
        meta[m.group(1)] = m.group(2)
        order.append(m.group(1))
    body = text[text.find("\n", end + 1) + 1:]
    return meta, order, body


print("== 1. SKILL.md frontmatter ==")
skill_dirs = sorted(p.parent for p in root.glob("*/SKILL.md"))
for d in skill_dirs:
    text = (d / "SKILL.md").read_text(encoding="utf-8-sig")
    try:
        meta, order, body = split_frontmatter(text)
    except ValueError as e:
        note(f"{d.name}/SKILL.md: {e}")
        continue
    name = meta.get("name", "")
    desc = meta.get("description", "")
    if name != d.name:
        note(f"{d.name}: name '{name}' != dir name")
    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or not 1 <= len(name) <= 64:
        note(f"{d.name}: name is not lowercase kebab-case of 1..64 chars")
    if not (desc.startswith('"') and desc.endswith('"') and len(desc) > 2):
        note(f"{d.name}: description missing or not a quoted string")
    extra = [k for k in order if k not in ("name", "description")]
    lines = body.count("\n")
    if lines >= 500:
        note(f"{d.name}: body has {lines} lines (target < 500)")
    print(f"  {d.name:24s} lines={lines:3d}  description={len(desc):4d} chars  other keys={extra}")

print("\n== 2. parameters documented for task.ps1 vs. declared in the script ==")
ps = (root / "project-agent-setup/scripts/task.ps1").read_text(encoding="utf-8-sig")
declared = set(re.findall(r"^\s*\[(?:string|int|switch)(?:\[\])?\]\$(\w+)", ps, flags=re.M))
print("  declared:", ", ".join(sorted(declared)))
cmd_re = re.compile(r"(?:task\.ps1|\{\{TASK_SCRIPT\}\})([^\n`|)]*)")
docs = sorted(root.rglob("*.md")) + sorted(root.rglob("*.template"))
for f in docs:
    for line in f.read_text(encoding="utf-8-sig").splitlines():
        if "Get-Help" in line:
            continue  # Get-Help <script> -Full: the parameter belongs to Get-Help, not to the script
        for m in cmd_re.finditer(line):
            for tok in re.findall(r"(?<![\w-])-[A-Z]\w+", m.group(1)):
                if tok[1:] not in declared:
                    note(f"{f.relative_to(root)}: documents unknown parameter '{tok}' for task.ps1")

print("\n== 3. bundled files referenced from SKILL.md ==")
ref_re = re.compile(r"(?<![\w/\\])(assets|scripts|references)[\\/]([\w.\-]+)")
for d in skill_dirs:
    text = (d / "SKILL.md").read_text(encoding="utf-8-sig")
    # assets/scripts/references belong to the skill itself only when the skill has that folder;
    # otherwise the doc is talking about another skill or the target project (not checked here).
    refs = sorted({f"{a}/{b}" for a, b in ref_re.findall(text) if (d / a).exists()})
    missing = [r for r in refs if not (d / r).exists()]
    print(f"  {d.name}: {len(refs)} refs checked" + (f"  missing: {missing}" if missing else ""))
    for r in missing:
        note(f"{d.name}/SKILL.md references missing file {r}")

print("\n== 4. leftovers from other projects (informational: examples may be legitimate) ==")
for tok in ("AppUpdate", "T-020", "zcode-skills", "dotnet"):
    hits = []
    for f in docs:
        if ".git" in f.parts or f.name == "VERSIONS.md":
            continue  # the changelog legitimately names what was removed
        for i, line in enumerate(f.read_text(encoding="utf-8-sig").splitlines(), 1):
            if tok in line:
                hits.append(f"{f.relative_to(root)}:{i}")
    print(f"  {tok:13s} {len(hits):2d} hit(s)")
    if tok == "T-020":
        for h in hits:
            note(f"hard-coded task id of the original project: {h}")

print("\n== 5. template placeholders ==")
all_ph = {}
assets = root / "project-agent-setup/assets"
for f in sorted(assets.glob("*")):
    for p in set(re.findall(r"\{\{([A-Z_0-9]+)\}\}", f.read_text(encoding="utf-8-sig"))):
        all_ph.setdefault(p, []).append(f.name)
print(f"  distinct placeholders: {len(all_ph)} in {len(list(assets.glob('*')))} files")
setup_text = (root / "project-agent-setup/SKILL.md").read_text(encoding="utf-8-sig")
if not re.search(r"\{\{.*осталось|осталось.*\{\{|grep.*\{\{", setup_text):
    note("project-agent-setup/SKILL.md does not tell to verify that no {{placeholder}} is left in the project")

print("\n== 6. numbered sections referenced by the docs ==")


def sections(path):
    return sorted(int(x) for x in re.findall(r"^## (\d+)\.", path.read_text(encoding="utf-8-sig"), flags=re.M))


agents = assets / "AGENTS.md.template"
proto = assets / "coordination-protocol.md.template"
print("  AGENTS.md.template:", sections(agents), " coordination-protocol:", sections(proto))
for f in docs:
    if ".git" in f.parts:
        continue
    text = f.read_text(encoding="utf-8-sig")
    for m in re.finditer(r"AGENTS\.md`?\s*§(\d+)(?:\s*п\.\d+)?", text):
        if int(m.group(1)) not in sections(agents):
            note(f"{f.relative_to(root)}: references AGENTS.md §{m.group(1)}, which does not exist in the template")
        if re.search(r"п\.\d+", m.group(0)):
            note(f"{f.relative_to(root)}: hard-codes an item number inside AGENTS.md §{m.group(1)} — that section is filled per project")
    for m in re.finditer(r"coordination-protocol\.md`?\s*§(\d+)", text):
        if int(m.group(1)) not in sections(proto):
            note(f"{f.relative_to(root)}: references coordination-protocol.md §{m.group(1)}, which does not exist")

print("\n== 7. README / VERSIONS agree with the skill directories? ==")
names = {d.name for d in skill_dirs}
readme = (root / "README.md").read_text(encoding="utf-8-sig")
versions = (root / "VERSIONS.md").read_text(encoding="utf-8-sig")
row = r"^\| `?([a-z0-9]+(?:-[a-z0-9]+)*)`? \|"
for label, text in (("README", readme), ("VERSIONS", versions)):
    listed = set(re.findall(row, text, flags=re.M))
    if listed != names:
        note(f"{label} skill set differs from directories: only-in-{label}={sorted(listed - names)} only-on-disk={sorted(names - listed)}")
for d in skill_dirs:
    v_rows = re.findall(r"^\| `?" + re.escape(d.name) + r"`? \| (\d+\.\d+) \|", versions, flags=re.M)
    r_row = re.search(r"^\| `?" + re.escape(d.name) + r"`? \|.*\| (\d+\.\d+) \|\s*$", readme, flags=re.M)
    if not v_rows or not r_row:
        note(f"{d.name}: missing in VERSIONS.md or README.md")
    elif v_rows[-1] != r_row.group(1):
        note(f"{d.name}: latest version {v_rows[-1]} in VERSIONS.md vs {r_row.group(1)} in README")

print("\n== RESULT ==")
print("\n".join("  - " + p for p in problems) if problems else "  no static problems found")
sys.exit(1 if problems else 0)

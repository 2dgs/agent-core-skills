# Команды — шпаргалка

Все команды — из корня проекта. `T-002` и `T-002-outbox` заменяйте на свои.

Пути — через `/`: они одинаково работают в PowerShell и в Git Bash (оболочка агента ZCode).
Строки с cmdlet (`Get-Content`, `Get-ChildItem`, `Copy-Item`, `New-Item`, `Move-Item`) — это PowerShell:
в bash выполни их как `powershell -Command "<строка>"` или замени на `cat` / `ls` / `cp` / `mkdir -p` / `mv`.
Файлы читай инструментом чтения: без shell и без проблем с кодировкой кириллицы.

## Начало сессии

```powershell
git status -sb
git fetch --all --prune
git switch main
git pull --ff-only
Get-Content coordination/STATE.md -Encoding UTF8
powershell -File scripts/task.ps1 -List -Status in-progress
powershell -File scripts/task.ps1 -List
Get-ChildItem coordination/messages/<ИМЯ> -ErrorAction SilentlyContinue
```

## Задача и ветка

```powershell
powershell -File scripts/task.ps1 -Show T-002
powershell -File scripts/task.ps1 -Reserve T-002

# новой задачи нет — создать
powershell -File scripts/task.ps1 -New -Title "…" -Area agent -Priority high -Depends T-001 -Notes "…"

# бронь сразу показать другой машине: координация идёт в main, поэтому до ветки
git add coordination/TASKS.md
git commit -m "coord: T-002 — взял в работу"
git push
git switch -c T-002-outbox
```

## Работа

```powershell
git status --short                 # что изменено
git diff                           # что именно
git add -A
git commit -m "T-002: что сделано" -m "Проверено: dotnet build — 0 ошибок, 3 предупреждения (базовая линия)"
git push -u origin T-002-outbox
```

## Pull request и слияние

```powershell
gh pr create --fill
gh pr list --assignee @me
gh pr checks                       # если в репозитории есть проверки
gh pr merge T-002-outbox --merge --delete-branch
```

Если рабочий каталог процесса отличается от папки проекта (запуск команд через другую оболочку/агента),
`gh pr create --fill` не найдёт ветку — укажите всё явно:

```powershell
gh pr create --repo <логин>/<репозиторий> --head T-002-outbox --base main --title "T-002: …" --body "…"
```

Текст PR (заголовок = заголовок задачи, тело):

```markdown
Задача T-002.

## Что сделано
- …

## Чем проверено
- `dotnet build AppUpdate.sln -c Release` — 0 ошибок, 3 предупреждения (базовая линия)
- …

## Не проверено
- …

## Риски
- …
```

Только координация — без PR:

```powershell
git switch main
git pull --ff-only
git merge --no-ff T-002-outbox -m "T-002: слито"
git push
```

## Закрытие задачи

```powershell
git switch main
git pull --ff-only
powershell -File scripts/task.ps1 -Done T-002 -Summary "что сделано; чем проверено"
git add coordination/TASKS.md
git commit -m "T-002: задача закрыта"
git push
```

## Передача работы (handoff)

```powershell
Copy-Item coordination/handoffs/_TEMPLATE.md coordination/handoffs/T-002-<агент>.md
# заполнить файл
powershell -File scripts/task.ps1 -Release T-002        # или -Block T-002 -Summary "жду …"
git push -u origin T-002-outbox
git switch main
git pull --ff-only
git merge --no-ff T-002-outbox -m "T-002: промежуточное состояние (handoff)"
git add coordination
git commit -m "coord: T-002 — handoff"
git push
```

## Продолжить чужую работу

```powershell
powershell -File scripts/task.ps1 -Show T-005
Get-Content coordination/handoffs/T-005-<агент>.md -Encoding UTF8
git fetch --all
git switch T-005-<ветка из handoff>
powershell -File scripts/task.ps1 -Reserve T-005
```

## Синхронизация при расхождении

```powershell
git pull --rebase origin main                      # своя ветка отстаёт от main
git pull --rebase origin T-002-outbox              # ветку успели изменить сверху
git log --oneline --graph -10 --all                # кто что отправил
```

## Почта

```powershell
New-Item -ItemType Directory -Force coordination/messages/<КОМУ>/archive
Copy-Item coordination/messages/_TEMPLATE.md coordination/messages/<КОМУ>/2026-12-06_<ОТ>_тема.md
Move-Item coordination/messages/<ИМЯ>/2026-12-05_X_тема.md coordination/messages/<ИМЯ>/archive/
```

# Команды — шпаргалка

Все команды — из корня проекта. `12` и `12-outbox` заменяйте на свой номер issue и ветку.
Механика gh — скиллы плагина github: `github:issue` (создание/просмотр/labels), `github:pr` (PR),
`github:setup` (преflight gh); здесь — только порядок и правила проекта.

Пути — через `/`: они одинаково работают в PowerShell и в Git Bash (оболочка агента ZCode).
Строки с cmdlet (`Get-Content`, `Get-ChildItem`, `Copy-Item`, `New-Item`, `Move-Item`) в bash выполни
как `powershell -Command "<строка>"` или замени на `cat` / `ls` / `cp`.
Файлы читай инструментом чтения: без shell и без проблем с кодировкой кириллицы.

## Начало сессии

```powershell
git status -sb
git fetch --all --prune
git switch main
git pull --ff-only
gh issue list --assignee @me --state open                    # мои незакрытые
gh issue list --state open --search "no:assignee" -L 20     # свободные
ls coordination/messages/<ИМЯ>                              # входящие сообщения
```

## Задача и ветка

```powershell
gh issue view 12                       # описание, Depends:, кто держит (комментарии)
gh issue edit 12 --add-assignee @me   # бронь = assignee
gh issue comment 12 --body "reserve: <ИМЯ-агента>, ветка 12-outbox"   # кто именно держит
git switch -c 12-outbox

# нужной задачи нет — создать; метки — один раз на репозиторий: gh label create area:agent --color 5319e7
gh issue create --title "…" --label area:agent --label "priority: high" --body "Depends: #7. Что и зачем."

# зависимость: каждый Depends: #N из тела должен быть закрыт
gh issue view 7 --json state -q .state
```

У машин общий GitHub-аккаунт: исключительность даёт assignee, «кто» — reserve-комментарий.
Чужой reserve-комментарий в timeline раньше твоего — уступи и возьми другое.

## Работа

```powershell
git status --short                 # что изменено
git diff                           # что именно
git add -A
git commit -m "#12: что сделано" -m "Проверено: dotnet build — 0 ошибок, 3 предупреждения (базовая линия)"
git push -u origin 12-outbox
```

## Pull request и слияние

```powershell
gh pr create --fill --body "Задача #12.## Что сделано … ## Чем проверено …"
gh pr list --assignee @me
gh pr checks                       # если в репозитории есть проверки
gh pr merge 12-outbox --merge --delete-branch
```

Слияние — с сохранением коммитов (`--merge`), не сквошем: история по задачам нужна для разбора
«кто когда что изменил». Тело PR:

```markdown
Задача #12.

## Что сделано
- …

## Чем проверено
- `<команда>` — <результат>

## Не проверено
- …

## Риски
- …
```

## Закрытие задачи

```powershell
git switch main
git pull --ff-only
gh issue close 12 --comment "Что сделано; чем проверено: <команда> — <результат>"
```

Зависимые задачи разблокировались — комментарий в их issue.

## Передача работы (handoff)

```powershell
Copy-Item coordination/handoffs/_TEMPLATE.md coordination/handoffs/12-<агент>.md
# заполнить файл
gh issue edit 12 --remove-assignee @me          # или: gh issue edit 12 --add-label blocked
git push -u origin 12-outbox
git switch main
git pull --ff-only
git merge --no-ff 12-outbox -m "#12: промежуточное состояние (handoff)"
git add coordination
git commit -m "coord: #12 — handoff"
git push
```

## Продолжить чужую работу

```powershell
gh issue view 12
Get-Content coordination/handoffs/12-<агент>.md -Encoding UTF8
git fetch --all
git switch 12-outbox          # ветка из handoff
gh issue edit 12 --add-assignee @me
gh issue comment 12 --body "reserve: <ИМЯ-агента>, продолжаю с handoff"
```

Закончив, удалить устаревший handoff.

## Синхронизация при расхождении

```powershell
git pull --rebase origin main                      # своя ветка отстаёт от main
git pull --rebase origin 12-outbox                 # ветку успели изменить сверху
git log --oneline --graph -10 --all                # кто что отправил
```

## Почта

```powershell
New-Item -ItemType Directory -Force coordination/messages/<КОМУ>/archive
Copy-Item coordination/messages/_TEMPLATE.md coordination/messages/<КОМУ>/2026-12-06_<ОТ>_тема.md
Move-Item coordination/messages/<ИМЯ>/2026-12-05_X_тема.md coordination/messages/<ИМЯ>/archive/
```

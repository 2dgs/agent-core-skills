# Настройка новой машины

Порядок для машины, на которой ещё не работали с проектом. Что нужно от человека: разрешение установить
ПО и вход в его аккаунт GitHub (выполняет сам, в браузере).

## 1. Инструменты

```powershell
winget install --id Git.Git -e --source winget
winget install --id GitHub.cli -e --source winget
```

После установки открыть новое окно терминала (иначе `git` и `gh` не найдутся) и проверить: `git --version`,
`gh --version`.

Автор коммитов (одна настройка на репозиторий; почту и имя спрашиваете у человека):

```powershell
git config user.name "<имя>"
git config user.email "<почта>"
```

## 2. Вход в GitHub — делает человек

```powershell
gh auth login          # GitHub.com → HTTPS → Login with a web browser
gh auth status
```

## 3. Получить проект

```powershell
cd <папка-для-проекта>
git clone https://github.com/<логин>/<репозиторий>.git <имя-папки>
cd <имя-папки>
git config core.autocrlf false      # не менять концы строк: скрипты PowerShell чувствительны к BOM/кодировке
```

## 4. Добрать то, чего нет в клоне

В клоне только исходники, скрипты, документация и координация. Чего нет и как получить — таблица
«Расположение данных» в `coordination/STATE.md` (обычно: сборка командой из `AGENTS.md` §1; демо-данные —
скриптом подготовки; реальное состояние сервера на машину разработки не переносится).

## 5. Представиться проекту

```powershell
Copy-Item coordination\agents\_TEMPLATE.md coordination\agents\<ИМЯ>.md
```

Заполнить карточку: hostname, инструменты, что есть на машине, зоны задач, ограничения. Закоммитить в `main`
(`coord: карточка агента <ИМЯ>`) и отправить — так первая машина узнает о второй.

## 6. Проверить, что всё работает

```powershell
dotnet build <решение> -c Release          # или команда сборки из AGENTS.md
powershell -File scripts\task.ps1 -List
git log --oneline -5
```

Готово, если: в `main` тот же HEAD-коммит, что и на первой машине, `task.ps1 -List` показывает те же открытые
задачи, сборка даёт базовую линию из `AGENTS.md`. Службы и серверы проекта на новой машине запускать только
после того, как по карточкам других машин и списку `in-progress` ясно, что они не работают на той же машине.

## 7. Скиллы на новой машине

Скиллы лежат в отдельном репозитории (`zcode-skills`) и ставятся клоном в штатную папку ZCode для
пользовательских скиллов `%USERPROFILE%\.zcode\skills` (ZCode читает также `.agents\skills`, но `.zcode` имеет приоритет):

```powershell
git clone https://github.com/<логин>/zcode-skills.git "$env:USERPROFILE\.zcode\skills"
```

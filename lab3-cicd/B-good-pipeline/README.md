# Часть B. Хороший пайплайн

## Что делали

Переписали `bad-pipeline.yml`, заменив все 6 bad practices на правильные и добавив недостающие стадии (`scan`, `push`, `check`).

Файлы:
- `.github/workflows/good-pipeline.yml` — рабочий workflow;
- `.github/workflows/rollback.yml` — ручной откат (часть со звёздочкой);
- `lab3-cicd/B-good-pipeline/good-pipeline.yml` и `rollback.yml` — копии для отчёта.

Триггеры: пуш в `lab3-cicd` (кроме правок отчётов, `bad-pipeline.yml` и `lab3-cicd/**`), плюс `workflow_dispatch` с параметром `dockerfile` (для демо «жирный → slim»).

## Таблица bad → good

| # | Bad (часть A) | Good (часть B) | Где в `good-pipeline.yml` |
|---|---------------|----------------|----------------------------|
| 1 | `uses: actions/checkout@main` — плавающая ветка | Все экшены на фиксированной версии: `@v4`, `@v5`, `@v6`, `trivy-action@0.28.0` | все `uses:` |
| 2 | `DB_PASSWORD: demo-bad-pass-777` в yaml + `echo` в лог | Секреты через `${{ secrets.DB_PASSWORD }}` / `secrets.DB_USER` / `secrets.DB_NAME`; пароль не печатается | `deploy.env`, `rollback` |
| 3 | Нет кеша: pip и Docker-слои качаются/собираются каждый раз | `cache: pip` у `setup-python`; `cache-from: type=gha` + `cache-to: type=gha,mode=max` у `build-push-action` | `lint-test`, `build` |
| 4 | Нет сканирования образа — CVE уезжают дальше | `trivy-action` с `exit-code: '1'` и `severity: CRITICAL`; скан — обязательная стадия между `build` и `push` | `scan` |
| 5 | Тег `app:latest` — по нему нельзя откатиться | Тег `${{ github.sha }}` (+ `latest` для удобства); `latest` двигается, SHA — остаётся навсегда | `build.tags`, `push` |
| 6 | `if: always()` на деплое — деплой при красных тестах | `needs: [lint-test → build → scan → push → deploy → check]` + `if: success()` на деплое | `deploy.if`, все `needs:` |

### Дополнительные good practices (сверх исправления bad)

| Практика | Где |
|----------|-----|
| `permissions: contents: read` по умолчанию, `packages: write` — только на `push` | `permissions` на уровне workflow и job `push` |
| `concurrency` + `cancel-in-progress` — нет параллельных деплоев | `concurrency` |
| `workflow_dispatch` с параметром `dockerfile` — для демо Trivy | `on.workflow_dispatch.inputs` |
| `paths-ignore` — не гоняем пайплайн на правки отчётов | `on.push.paths-ignore` |
| Образ сохраняется в artifact между `build` → `scan` → `push` — не пересобирается три раза | `actions/upload-artifact` / `download-artifact` |
| `ignore-unfixed: true` — не падаем на CVE без фикса | `scan.with.ignore-unfixed` |
| Healthcheck с retry и логами при падении | `check` |

## Секреты, которые нужно добавить

`Settings → Secrets and variables → Actions → New repository secret`:

| Имя | Значение |
|-----|----------|
| `DB_PASSWORD` | реальный пароль БД (например `mood_password`) |
| `DB_USER` | имя пользователя БД (например `mood`) |
| `DB_NAME` | имя БД (например `mood_db`) |

`GITHUB_TOKEN` — встроенный, добавлять не нужно. На `push` джобе выдаётся `packages: write`, этого хватает для GHCR.

## Self-hosted runner

`Settings → Actions → Runners → New self-hosted runner → macOS`. Скопировать команды, выполнить на маке. После регистрации раннер появится со статусом `Idle`. Метки `[self-hosted]` хватает — в workflow `runs-on: [self-hosted]`.

## Демо

См. `DEMO.md` — пошаговые сценарии для трёх обязательных пунктов и отката.

# Лабораторная работа 3 — CI/CD (часть B, хороший пайплайн)

**Команда:** Рекиш Олег, Нарайкин Василий, Курбанова Зарина, Газизова Карина

**Репозиторий:** https://github.com/karka-g/having-fun

**Ветка:** `lab3-cicd`

---

## 1. Что делали

Переписали «плохой» пайплайн из части A: убрали все 6 bad practices и добавили недостающие стадии.

Пайплайн собирает образ бэкенда из Лабы 2 (`lab2-docker/B-good/Dockerfile`), сканирует его на CRITICAL CVE, пушит в GitHub Container Registry, деплоит через `docker compose` на self-hosted runner и проверяет, что сервис реально отвечает на `/health`.

## 2. Стадии пайплайна

| Job | Что делает | Ключевые практики |
| --- | --- | --- |
| `lint-test` | ставит зависимости, гоняет `ruff` и `pytest` | кеш pip, фикс. версии экшенов |
| `build` | `docker build` из `lab2-docker/B-good/Dockerfile` | Docker layer cache (`type=gha`) |
| `scan` | Trivy по образу, падает на CRITICAL | `exit-code: 1`, `severity: CRITICAL`, `ignore-unfixed: true` |
| `push` | пуш в GHCR с тегом SHA и `latest` | `secrets.GITHUB_TOKEN`, `permissions: packages: write` |
| `deploy` | `docker compose up -d` на self-hosted runner | секреты через `secrets.*`, `if: success()` |
| `check` | `curl http://localhost:5000/health` с retry | финальная проверка живого сервиса |

## 3. Таблица bad → good

| # | Bad (часть A) | Good (часть B) | Где в `good-pipeline.yml` |
| --- | --- | --- | --- |
| 1 | `actions/checkout@main` — плавающая ветка | Все экшены на фиксированной версии: `@v4`, `@v5`, `@v6`, `trivy-action@0.28.0` | все `uses:` |
| 2 | `DB_PASSWORD: demo-bad-pass-777` в yaml + `echo` в лог | Секреты через `${{ secrets.DB_PASSWORD }}` / `secrets.DB_USER` / `secrets.DB_NAME`; пароль не печатается | `deploy.env` |
| 3 | Нет кеша: pip и Docker-слои качаются/собираются каждый раз | `cache: pip` у `setup-python`; `cache-from: type=gha` + `cache-to: type=gha,mode=max` у `build-push-action` | `lint-test`, `build` |
| 4 | Нет сканирования образа — CVE уезжают дальше | `trivy-action` с `exit-code: '1'` и `severity: CRITICAL`; скан — обязательная стадия между `build` и `push` | `scan` |
| 5 | Тег `app:latest` — по нему нельзя откатиться | Тег `${{ github.sha }}` (+ `latest` для удобства); `latest` двигается, SHA остаётся навсегда | `build.tags`, `push` |
| 6 | `if: always()` на деплое — деплой при красных тестах | `needs: [lint-test → build → scan → push → deploy → check]` + `if: success()` на деплое | `deploy.if`, все `needs:` |

### Дополнительные good practices (сверх исправления bad)

| Практика | Где |
| --- | --- |
| `permissions: contents: read` по умолчанию, `packages: write` — только на `push` | `permissions` на уровне workflow и job `push` |
| `concurrency` + `cancel-in-progress` — нет параллельных деплоев | `concurrency` |
| `workflow_dispatch` с параметром `dockerfile` — для демо Trivy | `on.workflow_dispatch.inputs` |
| `paths-ignore` — не гоняем пайплайн на правки отчётов | `on.push.paths-ignore` |
| Образ сохраняется в artifact между `build` → `scan` → `push` — не пересобирается три раза | `actions/upload-artifact` / `download-artifact` |
| `ignore-unfixed: true` — не падаем на CVE без фикса | `scan.with.ignore-unfixed` |
| Healthcheck с retry и логами при падении | `check` |

## 4. Секреты и runner

`Settings → Secrets and variables → Actions → New repository secret`:

| Имя | Значение |
| --- | --- |
| `DB_PASSWORD` | пароль БД (`mood_password`) |
| `DB_USER` | пользователь БД (`mood`) |
| `DB_NAME` | имя БД (`mood_db`) |

`GITHUB_TOKEN` — встроенный, добавлять не нужно. На job `push` выдаётся `packages: write`, этого хватает для GHCR.

Self-hosted runner зарегистрирован на маке (`Settings → Actions → Runners`). Метки — стандартные, `runs-on: [self-hosted]`.

![B-01](screenshots/B-01-good-yaml.png)
_Рисунок B-01. Содержимое `good-pipeline.yml`: фиксированные версии экшенов, `permissions`, `concurrency`, комментарии `# GOOD: ...`._

![B-10](screenshots/B-10-secrets.png)
_Рисунок B-02. Секреты БД хранятся в GitHub Secrets (`DB_PASSWORD`, `DB_USER`, `DB_NAME`), в yaml пароля нет — в отличие от `bad-pipeline.yml`._

![B-11](screenshots/B-11-runner.png)
_Рисунок B-03. Self-hosted runner зарегистрирован и `Idle` — на нём выполняются стадии `deploy` и `check`._

---

## 5. Демо 1. Пайплайн ловит плохой код

**Цель:** показать, что красный `lint-test` блокирует `build`/`scan`/`push`/`deploy` — плохой код не доезжает до прода.

**Что сделали:**
1. Убедились, что пайплайн на `lab3-cicd` зелёный.
2. В `backend/tests/test_smoke.py` заменили `assert 2 + 2 == 4` на `assert 2 + 2 == 5`.
3. Закоммитили и запушили: `git commit -am "demo: break test" && git push`.
4. Открыли `Actions → Good Pipeline → новый прогон`.

**Результат:** `lint-test` красный. `build`, `scan`, `push`, `deploy`, `check` не запустились — деплой заблокирован.

![B-03](screenshots/B-03-red-run.png)
_Рисунок B-04. Пайплайн ловит плохой код: `lint-test` красный, стадии `build`–`check` не запустились (деплой заблокирован)._

![B-04](screenshots/B-04-pytest-fail.png)
_Рисунок B-05. Лог шага `Test (pytest)`: `AssertionError: assert 2 + 2 == 5`, тест `test_smoke` упал — именно это остановило пайплайн._

После демо тест починили обратно, закоммитили, запушили.

---

## 6. Демо 2. Security-gate (Trivy)

**Цель:** показать, что `scan` реально падает на CRITICAL CVE и зеленеет после перехода на slim-базу.

### 6.1. До (жирный образ)

Запустили пайплайн вручную с `lab2-docker/A-bad/Dockerfile`:
`scan` покраснел. В логе Trivy — таблица с CRITICAL/HIGH.

![B-05](screenshots/B-05-scan-red.png)
_Рисунок B-06. Security-gate сработал: `scan` красный на образе из `A-bad` (`python:latest`), Trivy нашёл CRITICAL CVE — пайплайн остановлен до `push`._

### 6.2. После (slim)

Запустили пайплайн с `lab2-docker/B-good/Dockerfile` (по умолчанию). `scan` зелёный.

![B-06](screenshots/B-06-scan-green.png)
_Рисунок B-07. После перехода на `python:3.12-slim-bookworm` скан зелёный: `Total: 0 (CRITICAL: 0)`._

### 6.3. Таблица «до / после»

| | CRITICAL | HIGH | Что чинили |
| --- | --- | --- | --- |
| До (`A-bad`, `python:latest`) | 0 | 5 | «жирная» база Debian full |
| После (`B-good`, `python:3.12-slim-bookworm`) | 0 | - | slim-база + `--no-cache-dir` |

CVE, которые закрыть не удалось (если есть HIGH без фикса upstream), не валят пайплайн — в `scan` стоит `ignore-unfixed: true`. Это сознательная политика: падаем только на CRITICAL, у которых есть фикс.

---

## 7. Демо 3. Хороший код доезжает сам

**Цель:** показать зелёный прогон целиком и живой задеплоенный сервис.

После починки теста и перехода на slim-базу — пуш в `lab3-cicd`. Все джобы зелёные.

![B-02](screenshots/B-02-green-run.png)
_Рисунок B-08. Зелёный прогон `good-pipeline`: все стадии от `lint-test` до `check` прошли, сервис задеплоен._

Финальная стадия `check` печатает ответ `/health`:

![B-07](screenshots/B-07-check-log.png)
_Рисунок B-09. Финальная стадия `check`: `curl /health` вернул `{"status":"ok"}`, лог `✅ Service is alive` — сервис реально живой после деплоя._

Локальное подтверждение на self-hosted runner:

![B-08](screenshots/B-08-local-curl.png)
_Рисунок B-10. Локальная проверка на self-hosted runner: `curl /health` → 200 OK, контейнер `lab2-backend` — `Up (healthy)`._

### 7.1. Кеш

Два прогона подряд без изменений кода. В логе `build` слои установки зависимостей помечены `CACHED`, время `build` во втором прогоне — секунды вместо минут.

![B-09](screenshots/B-09-build-cached.png)
_Рисунок B-11. Кеш работает: повторный прогон `build` взял слои из `type=gha` (`CACHED`), сборка заняла секунды вместо минут._

---

## 8. Что поняли

- Хороший пайплайн — это не только «собирает», но и «блокирует». Все 6 bad practices из части A давали пайплайн, который деплоит непроверенный код, светит пароль в логах и не воспроизводится. В части B каждая из них заменена на правильную.
- `needs:` + `if: success()` на деплое — минимальное, что закрывает путь плохому коду в прод: упал `lint-test` или `scan` → `deploy` не запускается.
- Trivy с `exit-code: '1'` на `CRITICAL` — рабочий security-gate. Переход с `python:latest` на `python:3.12-slim-bookworm` реально убирает CRITICAL CVE.
- Тег `${{ github.sha }}` (а не только `latest`) — это то, что потом позволяет откатиться одной джобой (см. отчёт со звёздочкой).

---

## 9. Как повторить

```bash
git clone -b lab3-cicd https://github.com/karka-g/having-fun.git
cd having-fun

# положить .dockerignore в корень (как в lab2) — иначе docker build -f его не увидит
cp lab2-docker/B-good/.dockerignore .dockerignore

# тест для pytest
mkdir -p backend/tests && touch backend/tests/__init__.py
echo 'def test_smoke(): assert 2 + 2 == 4' > backend/tests/test_smoke.py

# в GitHub: Settings → Secrets → добавить DB_PASSWORD, DB_USER, DB_NAME
# в GitHub: Settings → Actions → Runners → New self-hosted runner → macOS, выполнить команды

git push origin lab3-cicd
# Actions → Good Pipeline → дождаться зелёного прогона
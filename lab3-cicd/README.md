# Лабораторная работа 3 - CI/CD

**Команда:** Рекиш Олег, Нарайкин Василий, Курбанова Зарина, Газизова Карина
**Репозиторий:** https://github.com/karka-g/having-fun
**Ветка:** `lab3-cicd`
**CI-система:** GitHub Actions

Смысл CI/CD в том, чтобы плохой код не доехал до прода, а хороший доехал сам. Мы показываем это на нашем сервисе «Трекер настроения» (FastAPI + PostgreSQL, Лаба 0), упакованном в Docker в Лабе 2.

| Часть | Что сделано | Подробно |
| --- | --- | --- |
| A | «Плохой» пайплайн с 6 bad practices | [A-bad-pipeline/README.md](A-bad-pipeline/README.md) |
| B | «Хороший» пайплайн: lint/test → build → scan → push → deploy → check | [B-good-pipeline/README.md](B-good-pipeline/README.md) |
| C | Security-gate Trivy (до/после) и self-hosted runner | [C-security/README.md](C-security/README.md) |
| D | Демо красного/зелёного прогона, curl живого сервиса, этот отчёт | [D-demo/README.md](D-demo/README.md) |

Рабочие файлы пайплайнов: [`.github/workflows/bad-pipeline.yml`](../.github/workflows/bad-pipeline.yml), [`.github/workflows/good-pipeline.yml`](../.github/workflows/good-pipeline.yml).

---

## 1. Плохой пайплайн (часть A)

Сознательно плохой workflow: работает, но содержит 6 bad practices, каждая помечена в yaml комментарием `# BAD: ...`.

| # | Bad practice | Почему плохо |
| --- | --- | --- |
| 1 | `actions/checkout@main` | плавающая ветка: чужой коммит в экшен может сломать или скомпрометировать пайплайн |
| 2 | `DB_PASSWORD: demo-bad-pass-777` в yaml + `echo` в лог | пароль в истории git и в логах прогона (та самая история про Васю) |
| 3 | нет кеша pip и Docker-слоёв | каждый прогон качает и собирает всё с нуля |
| 4 | нет сканирования образа | образ с CRITICAL CVE беспрепятственно уезжает дальше |
| 5 | тег `app:latest` | непонятно, какой коммит внутри, откатиться некуда |
| 6 | `if: always()` на деплое | деплой идёт даже при упавших тестах |

![A-01](A-bad-pipeline/screenshots/A-01-bad-run.png)
_Рисунок 1. Плохой пайплайн: `test` красный, но `build` и `deploy` всё равно выполнились._

![A-02](A-bad-pipeline/screenshots/A-02-bad-log-password.png)
_Рисунок 2. Лог плохого пайплайна: пароль виден открытым текстом в блоке `env:`._

---

## 2. Хороший пайплайн (часть B)

| Job | Что делает | Ключевые практики |
| --- | --- | --- |
| `lint-test` | `ruff` + `pytest` | кеш pip (`setup-python` → `cache: pip`) |
| `build` | `docker build` из `lab2-docker/B-good/Dockerfile` | Docker layer cache `type=gha`, образ передаётся дальше артефактом |
| `scan` | Trivy по собранному образу | `exit-code: 1`, `severity: CRITICAL`, `ignore-unfixed: true` |
| `push` | пуш в GHCR, тег `${{ github.sha }}` + `latest` | `secrets.GITHUB_TOKEN`, `packages: write` только на этой job |
| `deploy` | `docker compose up -d --wait` на self-hosted runner | секреты из `secrets.*`, `if: success()` |
| `check` | `curl /health` с ретраями | финальное доказательство, что сервис жив |

### Bad → Good

| # | Было (A) | Стало (B) |
| --- | --- | --- |
| 1 | `actions/checkout@main` | экшены на фиксированных версиях: `checkout@v4`, `setup-python@v5`, `build-push-action@v6` и т.д. |
| 2 | пароль в yaml | `${{ secrets.DB_PASSWORD }}`, `DB_USER`, `DB_NAME` из GitHub Secrets |
| 3 | нет кеша | `cache: pip` + `cache-from/cache-to: type=gha` |
| 4 | нет скана | обязательная стадия `scan` (Trivy) между `build` и `push` |
| 5 | `app:latest` | тег по SHA коммита, по нему можно откатиться |
| 6 | `if: always()` | цепочка `needs:` + `if: success()` на `deploy` |

Дополнительно: `permissions: contents: read` по умолчанию, `concurrency` (нет параллельных деплоев), `paths-ignore` для отчётов, `workflow_dispatch` с выбором Dockerfile для демо Trivy.

![B-01](B-good-pipeline/screenshots/B-01-good-yaml.png)
_Рисунок 3. `good-pipeline.yml` с комментариями `# GOOD: ...`._

![B-10](B-good-pipeline/screenshots/B-10-secrets.png)
_Рисунок 4. Секреты БД хранятся в GitHub Secrets, в yaml пароля нет._

![B-09](B-good-pipeline/screenshots/B-09-build-cached.png)
_Рисунок 5. Кеш работает: при повторном прогоне слои помечены `CACHED`, сборка занимает секунды._

---

## 3. Security-gate: Trivy (часть C)

Стадия `scan` настроена падать на уязвимостях уровня CRITICAL. Чтобы проверить, что gate реально работает, собрали образ того же приложения на «жирной» устаревшей базе.

![B-05](B-good-pipeline/screenshots/B-05-scan-red.png)
_Рисунок 6. Пайплайн краснеет на `scan` из-за CVE, образ не пушится и не деплоится._

![B-06](B-good-pipeline/screenshots/B-06-scan-green.png)
_Рисунок 7. После перехода на `python:3.12-slim-bookworm` скан зелёный._

### До / после

Локальный скан Trivy (полный, без `--ignore-unfixed`, файлы [trivy-before.txt](C-security/trivy-before.txt) / [trivy-after.txt](C-security/trivy-after.txt)):

| Образ | База | CRITICAL | HIGH | Всего |
| --- | --- | --- | --- | --- |
| `having-fun-backend:fat` | `python:3.7` (Debian 12.1, EOL Python) | **254** | **3115** | 3369 |
| `having-fun-backend:good` | `python:3.12-slim-bookworm` (Debian 12.15) | **0** | **0** | 0 |

![C-03a](C-security/screenshots/C-03a-trivy-before-os.jpg)
![C-04](C-security/screenshots/C-04-trivy-after.jpg)
_Рисунки 8–9. Trivy до и после смены базового образа._

**Что чинили:**
- заменили устаревший полный образ `python:3.7` на актуальный `python:3.12-slim-bookworm`: в slim-образе нет компиляторов, заголовков и сотен системных пакетов, а значит нет и их CVE;
- свежая точечная версия Debian 12 содержит уже исправленные пакеты;
- зависимости ставятся с `--no-cache-dir`, обновлён `pip`;
- размер образа уменьшился с 1.49 ГБ до 242 МБ.

**Что не закрыли и почему.** В CI-скане стоит `ignore-unfixed: true`: если у CVE пока нет исправленной версии пакета в Debian, обновить его просто не на что. Такие уязвимости не валят пайплайн, иначе он был бы красным без возможности это исправить. Падаем только на CRITICAL, у которых фикс существует.

> Почему цифры у B и C отличаются. В части B демо-образ для CI был собран из `lab2-docker/A-bad/Dockerfile` (`python:latest`) со сканом `ignore-unfixed` (0 CRITICAL / 5 HIGH). В части C локально сканировался `python:3.7` без фильтра (254 / 3115). Оба скана показывают одно и то же: свежая slim-база даёт 0 CRITICAL.

---

## 4. Self-hosted runner (часть C)

Облачные раннеры `ubuntu-latest` не имеют доступа к нашим машинам, поэтому стадии `deploy` и `check` выполняются на self-hosted runner (`runs-on: [self-hosted]`). Runner зарегистрирован через `Settings → Actions → Runners → New self-hosted runner`.

![C-05](C-security/screenshots/C-05-runner-listening.jpg)
_Рисунок 10. Runner подключён к GitHub: `Listening for Jobs`._

![B-11](B-good-pipeline/screenshots/B-11-runner.png)
_Рисунок 11. Runner в статусе `Idle` в настройках репозитория._

---

## 5. Демо: плохой код не доезжает до прода (часть D)

В `backend/tests/test_smoke.py` намеренно сломали тест (`assert 1 == 2`) и запушили в `lab3-cicd` (коммит `c2e2f59`, [прогон #26](https://github.com/karka-g/having-fun/actions/runs/47896422677)).

**Результат:** `lint-test` красный. `build`, `scan`, `push`, `deploy` и `check` не запустились, деплоя не было.

![D-01](D-demo/screenshots/D-01-red-run.png)
_Рисунок 12. Красный прогон: плохой код заблокирован на первой стадии._

---

## 6. Демо: хороший код доезжает сам (часть D)

Исправили тест и запушили. Пайплайн прошёл все стадии без ручных действий: образ собран, просканирован, запушен в GHCR, задеплоен `docker compose up` на self-hosted runner, а финальная стадия `check` сделала `curl`.

![B-02](B-good-pipeline/screenshots/B-02-green-run.png)
_Рисунок 13. Зелёный прогон: все 6 стадий прошли (прогон из части B)._

Вывод живого задеплоенного сервиса:

```
$ curl -i http://localhost:5001/health
HTTP/1.1 200 OK
content-type: application/json

{"status":"ok"}
```

![B-08](B-good-pipeline/screenshots/B-08-local-curl.png)
_Рисунок 14. `curl /health` задеплоенного сервиса на машине с self-hosted runner → `200 OK`._

---

## 7. Итоговая таблица «до / после»

| Этап | Плохой пайплайн (A) | Хороший пайплайн (B–D) |
| --- | --- | --- |
| Версии экшенов | `@main`, плавающие | фиксированные `@v4`/`@v5`/`@v6` |
| Секреты | пароль в yaml и в логе | GitHub Secrets, в логе `***` |
| Проверка кода | тест падает, но ничего не блокирует | `ruff` + `pytest` блокируют всё дальше |
| Сборка | без кеша, каждый раз с нуля | pip-кеш + Docker layer cache, повторная сборка за секунды |
| Тег образа | `app:latest` | SHA коммита (+ `latest`), можно откатиться |
| Скан образа | отсутствует | Trivy, падает на CRITICAL: 254 → 0 |
| Базовый образ | `python:3.7`, 1.49 ГБ | `python:3.12-slim-bookworm`, 242 МБ |
| Публикация | нет | GHCR, токен с минимальными правами |
| Деплой | `if: always()`, даже при красных тестах | `if: success()`, только после всех проверок |
| Проверка после деплоя | нет | `curl /health` → `200 {"status":"ok"}` |
| Плохой коммит | доезжает до «прода» | блокируется на `lint-test` (рис. 12) |
| Хороший коммит | - | доезжает сам до живого сервиса (рис. 13–14) |

---

## 8. Выводы

- Каждая bad practice из части A по отдельности выглядит безобидно, но вместе они дают пайплайн, который деплоит непроверенный код и светит пароли.
- Цепочка `needs:` + `if: success()` - минимум, который не пускает плохой код в прод: упал тест или скан, значит деплоя нет.
- Trivy с `exit-code: 1` на CRITICAL - рабочий security-gate. Основной источник CVE - устаревший и «толстый» базовый образ; переход на свежий slim убрал все CRITICAL.
- Тег по SHA коммита превращает деплой в воспроизводимый и откатываемый процесс.
- Self-hosted runner нужен, чтобы облачный CI мог деплоить на нашу машину; после этого хороший код доезжает до живого сервиса без единого ручного действия.

# Часть D. Демо «красного» и «зелёного» прогона

Цель части - показать главное, ради чего нужен CI/CD: **плохой код не доезжает до прода, а хороший доезжает сам**. Работаем с `good-pipeline.yml` (часть B) в ветке `lab3-cicd`.

Пайплайн: `lint-test` → `build` → `scan` → `push` → `deploy` → `check`. Все стадии связаны через `needs:`, а `deploy` дополнительно стоит под `if: success()`. Значит, если упала любая стадия, всё после неё не запускается.

---

## 1. Красный прогон: пайплайн ловит плохой код

### Что сделали

В `backend/tests/test_smoke.py` намеренно сломали тест:

```python
def test_smoke():
    assert 1 == 2  # DEMO: намеренно падающий тест
```

```bash
git checkout lab3-cicd
git pull
git commit -am "demo(D): break test on purpose"
git push origin lab3-cicd
```

Файл `backend/tests/test_smoke.py` не попадает в `paths-ignore`, поэтому пуш запускает `Good Pipeline`.

### Результат

Прогон [#26](https://github.com/karka-g/having-fun/actions/runs/47896422677), коммит `c2e2f59`:

- `lint-test` — **красный**, шаг `Test (pytest)` падает с `AssertionError`.
- `build`, `scan`, `push`, `deploy`, `check` — **не запустились** (skipped).
- Новый образ не собран и не запушен. На сервере остался работать предыдущий контейнер, деплоя не было.

![D-01](screenshots/D-01-red-run.png)
_Рисунок D-01. Красный прогон: `lint-test` упал на тесте, стадии `build`–`check` пропущены, деплой заблокирован._

---

## 2. Зелёный прогон: хороший код доезжает сам

### Что сделали

Починили тест обратно и запушили:

```python
def test_smoke():
    assert 2 + 2 == 4
```

```bash
git commit -am "demo(D): fix test"
git push origin lab3-cicd
```

После пуша (коммит `eb048d1`) `lint-test`, `build`, `scan` и `push` прошли: исправленный код снова собирается, сканируется и публикуется. Стадии `deploy` и `check` выполняются на self-hosted runner, поэтому деплой зависит от того, подключён ли runner в момент прогона.

### Результат зелёного прогона

Полный зелёный прогон до живого сервиса команда зафиксировала в части B (прогон #12, коммит `990789b`, runner подключён). Скриншоты ниже взяты из части B. Все шесть стадий зелёные:

1. `lint-test` — ruff и pytest прошли;
2. `build` — образ собран из `lab2-docker/B-good/Dockerfile`, слои взяты из кеша `type=gha`;
3. `scan` — Trivy: 0 CRITICAL, gate пройден;
4. `push` — образ запушен в GHCR с тегом SHA коммита и `latest`;
5. `deploy` — `docker compose up -d --wait` на self-hosted runner;
6. `check` — `curl http://localhost:5001/health` вернул `{"status":"ok"}`.

![B-02](../B-good-pipeline/screenshots/B-02-green-run.png)
_Рисунок D-02 (скриншот из части B). Зелёный прогон: все стадии от `lint-test` до `check` прошли, сервис задеплоен автоматически._

---

## 3. Доказательство живого сервиса

На машине с self-hosted runner после деплоя:

```bash
curl -i http://localhost:5001/health
docker ps --filter name=backend
```

Ожидаемый ответ:

```
HTTP/1.1 200 OK
content-type: application/json

{"status":"ok"}
```

> Порт 5001. В `good-pipeline.yml` бэкенд публикуется как `5001:5000`: внутри контейнера сервис слушает 5000, а снаружи 5001 (чтобы не конфликтовать с другими процессами на машине раннера).

![B-08](../B-good-pipeline/screenshots/B-08-local-curl.png)
_Рисунок D-03 (скриншот из части B). `curl /health` задеплоенного сервиса на машине с self-hosted runner → `200 OK`; контейнер бэкенда в статусе `Up (healthy)`._

---

## 4. Вывод

| Ситуация | Что сделал пайплайн | Деплой |
| --- | --- | --- |
| Коммит с падающим тестом | остановился на `lint-test` | **нет**, прод не тронут |
| Коммит с исправлением | прошёл все 6 стадий | **да**, автоматически, проверен `curl` |

Связка `needs:` + `if: success()` гарантирует, что в прод попадает только код, прошедший тесты и security-скан. Человеку не нужно ничего запускать руками: достаточно запушить исправление.

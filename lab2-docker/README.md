# =========================================================================
# Стадии: lint-test → build → scan (Trivy, gate на CRITICAL) → push (GHCR)
#         → deploy (self-hosted, docker compose) → check (curl /health).
# Все bad practices из bad-pipeline.yml исправлены — см. README.md.
# ==========================================================================
name: Good Pipeline (CI/CD)

on:
  push:
    branches: [lab3-cicd]
    # GOOD: не гоняем пайплайн на правки отчётов, bad-pipeline и самого README
    paths-ignore:
      - '.github/workflows/bad-pipeline.yml'
      - 'lab3-cicd/**'
      - '**/*.md'
  workflow_dispatch:
    inputs:
      dockerfile:
        description: 'Путь к Dockerfile (для демо «жирный → CVE → фикс»)'
        required: false
        default: 'lab2-docker/B-good/Dockerfile'

# GOOD: минимум прав на весь workflow; packages:write выдаём только job push
permissions:
  contents: read

# GOOD: отменяем устаревшие прогоны — не жжём минуты и не деплоим дважды
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true

env:
  # Образ бэкенда в GHCR (путь внутри вашего пакета)
  IMAGE_NAME: ghcr.io/karka-g/having-fun/backend
  # GOOD: тег = SHA коммита — по нему можно откатиться
  IMAGE_TAG: ${{ github.sha }}
  # Путь к хорошему Dockerfile из lab2
  DOCKERFILE: ${{ github.event.inputs.dockerfile || 'lab2-docker/B-good/Dockerfile' }}
  # Compose-файл из lab2
  COMPOSE_FILE: lab2-docker/C-compose/docker-compose.yml

jobs:
  # ----------------------------------------------------------------------
  # 1. LINT + TEST
  # ----------------------------------------------------------------------
  lint-test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4                    # GOOD: фикс. версия
      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"
          cache: pip                                 # GOOD: кеш pip
          cache-dependency-path: backend/requirements.txt

      - name: Install deps
        run: |
          python -m pip install --upgrade pip
          pip install -r backend/requirements.txt
          pip install pytest ruff

      - name: Lint (ruff)
        # GOOD: только серьёзные ошибки (синтаксис, undefined names, unused imports),
        # чтобы не переделывать чужой код ради лабы
        run: ruff check backend/ --select E9,F63,F7,F82,F401,F811,F821,F841

      - name: Test (pytest)
        run: pytest backend/tests -q --disable-warnings --maxfail=1

  # ----------------------------------------------------------------------
  # 2. BUILD (с кешем слоёв GHA)
  # ----------------------------------------------------------------------
  build:
    needs: lint-test
    runs-on: ubuntu-latest
    outputs:
      image-ref: ${{ env.IMAGE_NAME }}:${{ env.IMAGE_TAG }}
    steps:
      - uses: actions/checkout@v4
      - uses: docker/setup-buildx-action@v3

      - name: Build image
        uses: docker/build-push-action@v6
        with:
          context: .
          file: ${{ env.DOCKERFILE }}
          push: false
          load: true
          tags: ${{ env.IMAGE_NAME }}:${{ env.IMAGE_TAG }}
          cache-from: type=gha                   # GOOD: кеш слоёв Docker
          cache-to: type=gha,mode=max

      - name: Save image to artifact
        run: docker save "${{ env.IMAGE_NAME }}:${{ env.IMAGE_TAG }}" -o /tmp/image.tar
      - uses: actions/upload-artifact@v4
        with:
          name: docker-image
          path: /tmp/image.tar
          retention-days: 1

  # ----------------------------------------------------------------------
  # 3. SCAN (Trivy, security gate)
  # ----------------------------------------------------------------------
  scan:
    needs: build
    runs-on: ubuntu-latest
    steps:
      - uses: actions/download-artifact@v4
        with:
          name: docker-image
          path: /tmp
      - run: docker load -i /tmp/image.tar

      # GOOD: exit-code: 1 + severity: CRITICAL — падаем на CRITICAL CVE
      # GOOD: версия trivy-action зафиксирована на релизе (не master)
      - name: Trivy scan
        uses: aquasecurity/trivy-action@0.28.0
        with:
          image-ref: ${{ env.IMAGE_NAME }}:${{ env.IMAGE_TAG }}
          format: table
          exit-code: "1"
          severity: CRITICAL
          ignore-unfixed: true

  # ----------------------------------------------------------------------
  # 4. PUSH (только после успешного скана)
  # ----------------------------------------------------------------------
  push:
    needs: [build, scan]
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write                          # GOOD: минимум прав для GHCR
    steps:
      - uses: actions/download-artifact@v4
        with:
          name: docker-image
          path: /tmp
      - run: docker load -i /tmp/image.tar

      - uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }} # GOOD: секрет, не хардкод

      # GOOD: пушим SHA-тег (для отката) и latest (для удобства)
      - name: Push image
        run: |
          docker push "${{ env.IMAGE_NAME }}:${{ env.IMAGE_TAG }}"
          docker push "${{ env.IMAGE_NAME }}:latest"

  # ----------------------------------------------------------------------
  # 5. DEPLOY (self-hosted runner, docker compose)
  # ----------------------------------------------------------------------
  deploy:
    needs: push
    runs-on: [self-hosted]                     # GOOD: деплой на своём раннере
    if: github.ref == 'refs/heads/lab3-cicd' && success()  # GOOD: не деплоим при падении
    environment:
      name: production
      url: http://localhost:5000
    steps:
      - uses: actions/checkout@v4

      - name: Deploy with docker compose
        env:
          # GOOD: секреты БД — из GitHub Secrets, не из yaml
          DB_PASSWORD: ${{ secrets.DB_PASSWORD }}
          DB_USER: ${{ secrets.DB_USER }}
          DB_NAME: ${{ secrets.DB_NAME }}
          BACKEND_IMAGE: ${{ needs.build.outputs.image-ref }}
        run: |
          # логин в GHCR для pull
          echo "${{ secrets.GITHUB_TOKEN }}" | docker login ghcr.io -u ${{ github.actor }} --password-stdin

          # override: заставляем compose использовать готовый образ из registry,
          # а не собирать заново (в compose у backend стоит build:).
          # Публикуем порт 5000, чтобы check мог стучаться напрямую.
          cat > docker-compose.ci.yml <<'EOF'
          services:
            backend:
              image: ${BACKEND_IMAGE}
              ports:
                - "5000:5000"
          EOF

          # .env для compose (подхватится автоматически)
          cat > .env <<EOF
          BACKEND_IMAGE=${BACKEND_IMAGE}
          DB_PASSWORD=${DB_PASSWORD}
          DB_USER=${DB_USER}
          DB_NAME=${DB_NAME}
          EOF

          docker compose -f "$COMPOSE_FILE" -f docker-compose.ci.yml pull backend
          docker compose -f "$COMPOSE_FILE" -f docker-compose.ci.yml up -d --remove-orphans

  # ----------------------------------------------------------------------
  # 6. CHECK (живой сервис)
  # ----------------------------------------------------------------------
  check:
    needs: deploy
    runs-on: [self-hosted]
    steps:
      - name: Health check
        run: |
          for i in {1..12}; do
            if curl -fsS http://localhost:5000/health; then
              echo "✅ Service is alive"
              exit 0
            fi
            echo "Waiting for service... ($i/12)"
            sleep 5
          done
          echo "❌ Service did not become healthy"
          docker compose -f "$COMPOSE_FILE" logs --tail=100
          exit 1
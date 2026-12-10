#!/usr/bin/env bash
set -euo pipefail

IMAGE="ghcr.io/karka-g/having-fun/backend"
TAG="broken-demo-$(date +%Y%m%d-%H%M%S)"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

echo "==> Building broken image: $IMAGE:$TAG"
docker build -f lab3-cicd/star/Dockerfile.broken -t "$IMAGE:$TAG" "$ROOT"

echo "==> Pushing $IMAGE:$TAG"
docker push "$IMAGE:$TAG"

echo "$TAG" > lab3-cicd/star/.broken-tag
echo "==> Done. Broken tag: $TAG"
echo "    Запусти deploy.yml с image_tag=$TAG"
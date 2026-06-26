#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE_NAME="${IMAGE_NAME:-airflow-on-eks:local}"
AIRFLOW_VERSION="${AIRFLOW_VERSION:-3.2.2}"

cd "${ROOT_DIR}"

docker build \
  -f docker/Dockerfile \
  --build-arg "AIRFLOW_VERSION=${AIRFLOW_VERSION}" \
  -t "${IMAGE_NAME}" \
  .

echo "Built ${IMAGE_NAME}"

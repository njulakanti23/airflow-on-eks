#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

RELEASE="${HELM_RELEASE:-airflow}"
NAMESPACE="${HELM_NAMESPACE:-airflow}"
VALUES_FILE="${VALUES_FILE:-helm/airflow-eks/values.yaml}"
CHART_PATH="helm/airflow-eks"

: "${ECR_REPOSITORY:?Set ECR_REPOSITORY (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com/airflow-on-eks)}"
: "${IMAGE_TAG:?Set IMAGE_TAG (e.g. latest or git sha)}"
: "${RDS_HOST:?Set RDS_HOST}"
: "${RDS_PASSWORD:?Set RDS_PASSWORD}"
: "${FERNET_KEY:?Set FERNET_KEY}"
: "${IRSA_ROLE_ARN:?Set IRSA_ROLE_ARN}"

helm repo add apache-airflow https://airflow.apache.org 2>/dev/null || true
helm repo update
helm dependency update "${CHART_PATH}"

helm upgrade --install "${RELEASE}" "${CHART_PATH}" \
  --namespace "${NAMESPACE}" \
  --create-namespace \
  --atomic \
  --timeout 15m \
  -f helm/airflow-eks/values.yaml \
  -f "${VALUES_FILE}" \
  --set "airflow.images.airflow.repository=${ECR_REPOSITORY}" \
  --set "airflow.images.airflow.tag=${IMAGE_TAG}" \
  --set "airflow.data.metadataConnection.host=${RDS_HOST}" \
  --set "airflow.data.metadataConnection.pass=${RDS_PASSWORD}" \
  --set "airflow.fernetKey=${FERNET_KEY}" \
  --set "airflow.serviceAccount.annotations.eks\.amazonaws\.com/role-arn=${IRSA_ROLE_ARN}"

echo "Deployed ${RELEASE} to namespace ${NAMESPACE}"

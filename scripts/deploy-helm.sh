#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

RELEASE="${HELM_RELEASE:-airflow}"
NAMESPACE="${HELM_NAMESPACE:-airflow}"
VALUES_FILE="${VALUES_FILE:-helm/airflow-eks/values.yaml}"
CHART_PATH="helm/airflow-eks"

: "${ECR_REPOSITORY:?Set ECR_REPOSITORY}"
: "${IMAGE_TAG:?Set IMAGE_TAG}"
: "${IRSA_ROLE_ARN:?Set IRSA_ROLE_ARN}"

helm repo add apache-airflow https://airflow.apache.org 2>/dev/null || true
helm repo update
helm dependency update "${CHART_PATH}"

HELM_SET_ARGS=(
  --set "airflow.images.airflow.repository=${ECR_REPOSITORY}"
  --set "airflow.images.airflow.tag=${IMAGE_TAG}"
)

# Airflow chart 1.22+ creates per-component service accounts (not a single global SA).
AIRFLOW_IRSA_ANNOTATION_PATHS=(
  "airflow.apiServer.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.scheduler.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.dagProcessor.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.triggerer.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.workers.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.workers.kubernetes.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.migrateDatabaseJob.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
  "airflow.createUserJob.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
)
for irsa_path in "${AIRFLOW_IRSA_ANNOTATION_PATHS[@]}"; do
  HELM_SET_ARGS+=(--set "${irsa_path}=${IRSA_ROLE_ARN}")
done

if [[ "${USE_SECRETS_MANAGER:-true}" == "true" ]]; then
  AWS_REGION="${AWS_REGION:-us-east-1}"

  if [[ -n "${SECRETS_BACKEND_KWARGS:-}" ]]; then
    BACKEND_KWARGS="${SECRETS_BACKEND_KWARGS}"
  elif [[ -n "${AIRFLOW_SECRETS_PREFIX:-}" ]]; then
    # On EKS with IRSA, omit role_arn — pods already get credentials via the service account.
    # role_arn is only needed for local docker-compose (~/.aws credentials → AssumeRole).
    if [[ "${USE_ROLE_ARN_IN_BACKEND_KWARGS:-false}" == "true" ]]; then
      BACKEND_KWARGS="$(jq -nc \
        --arg cp "${AIRFLOW_SECRETS_PREFIX}/connections" \
        --arg vp "${AIRFLOW_SECRETS_PREFIX}/variables" \
        --arg cfg "${AIRFLOW_SECRETS_PREFIX}/config" \
        --arg region "${AWS_REGION}" \
        --arg role_arn "${IRSA_ROLE_ARN}" \
        '{connections_prefix: $cp, variables_prefix: $vp, config_prefix: $cfg, region_name: $region, role_arn: $role_arn}')"
    else
      BACKEND_KWARGS="$(jq -nc \
        --arg cp "${AIRFLOW_SECRETS_PREFIX}/connections" \
        --arg vp "${AIRFLOW_SECRETS_PREFIX}/variables" \
        --arg cfg "${AIRFLOW_SECRETS_PREFIX}/config" \
        --arg region "${AWS_REGION}" \
        '{connections_prefix: $cp, variables_prefix: $vp, config_prefix: $cfg, region_name: $region}')"
    fi
  else
    echo "Set AIRFLOW_SECRETS_PREFIX or SECRETS_BACKEND_KWARGS (terraform output airflow_secrets_backend_kwargs)" >&2
    exit 1
  fi

  HELM_SET_ARGS+=(
    --set "secretsManager.enabled=true"
  )
  BACKEND_KWARGS_VALUES="$(mktemp)"
  cat > "${BACKEND_KWARGS_VALUES}" <<EOF
airflow:
  config:
    secrets:
      backend_kwargs: '${BACKEND_KWARGS}'
EOF
  HELM_VALUES_EXTRA=(-f "${BACKEND_KWARGS_VALUES}")
else
  HELM_VALUES_EXTRA=()
  : "${RDS_HOST:?Set RDS_HOST}"
  : "${RDS_PASSWORD:?Set RDS_PASSWORD}"
  : "${FERNET_KEY:?Set FERNET_KEY}"
  HELM_SET_ARGS+=(
    --set "secretsManager.enabled=false"
    --set "airflow.config.secrets.backend="
    --set "airflow.data.metadataConnection.host=${RDS_HOST}"
    --set "airflow.data.metadataConnection.pass=${RDS_PASSWORD}"
    --set "airflow.fernetKey=${FERNET_KEY}"
  )
fi

helm upgrade --install "${RELEASE}" "${CHART_PATH}" \
  --namespace "${NAMESPACE}" \
  --create-namespace \
  --timeout 25m \
  -f helm/airflow-eks/values.yaml \
  -f "${VALUES_FILE}" \
  "${HELM_VALUES_EXTRA[@]}" \
  "${HELM_SET_ARGS[@]}"

echo "Deployed ${RELEASE} to namespace ${NAMESPACE}"

if [[ "${USE_SECRETS_MANAGER:-true}" == "true" ]]; then
  echo "Airflow SecretsManagerBackend enabled — pods fetch secrets from AWS at runtime."
fi

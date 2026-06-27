#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

RELEASE="${SPARK_HELM_RELEASE:-spark-operator}"
NAMESPACE="${SPARK_OPERATOR_NAMESPACE:-spark-operator}"
VALUES_FILE="${SPARK_VALUES_FILE:-helm/spark-operator/values.yaml}"
CHART_PATH="helm/spark-operator"
SPARK_JOBS_NAMESPACE="${SPARK_NAMESPACE:-spark}"

: "${SPARK_IRSA_ROLE_ARN:?Set SPARK_IRSA_ROLE_ARN (terraform output spark_irsa_role_arn)}"

helm repo add spark-operator https://kubeflow.github.io/spark-operator 2>/dev/null || true
helm repo update spark-operator
helm dependency update "${CHART_PATH}"

# Job namespaces must exist before the operator chart creates RBAC/SAs there.
for ns in "${SPARK_JOBS_NAMESPACE}" "${AIRFLOW_NAMESPACE:-airflow}"; do
  kubectl get namespace "${ns}" >/dev/null 2>&1 || kubectl create namespace "${ns}"
done

HELM_SET_ARGS=(
  --set "spark-operator.spark.serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn=${SPARK_IRSA_ROLE_ARN}"
)

helm upgrade --install "${RELEASE}" "${CHART_PATH}" \
  --namespace "${NAMESPACE}" \
  --create-namespace \
  --timeout 15m \
  --wait \
  -f "${CHART_PATH}/values.yaml" \
  -f "${VALUES_FILE}" \
  "${HELM_SET_ARGS[@]}"

echo "Deployed ${RELEASE} to namespace ${NAMESPACE}"
echo "Spark job namespaces: ${SPARK_JOBS_NAMESPACE}, ${AIRFLOW_NAMESPACE:-airflow}"
echo "Verify: kubectl get pods -n ${NAMESPACE}"

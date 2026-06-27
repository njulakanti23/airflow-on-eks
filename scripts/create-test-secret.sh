#!/usr/bin/env bash
# Create a test variable secret in AWS Secrets Manager for local DAG testing.
set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
SECRET_PREFIX="${AIRFLOW_SECRETS_PREFIX:-airflow-on-eks/dev}"
SECRET_ID="${SECRET_PREFIX}/variables/sm_test_message"
SECRET_VALUE="${1:-Hello from AWS Secrets Manager! Local test at $(date -u +%Y-%m-%dT%H:%M:%SZ)}"

if aws secretsmanager describe-secret --secret-id "${SECRET_ID}" --region "${AWS_REGION}" >/dev/null 2>&1; then
  echo "Updating existing secret: ${SECRET_ID}"
  aws secretsmanager put-secret-value \
    --secret-id "${SECRET_ID}" \
    --secret-string "${SECRET_VALUE}" \
    --region "${AWS_REGION}"
else
  echo "Creating secret: ${SECRET_ID}"
  aws secretsmanager create-secret \
    --name "${SECRET_ID}" \
    --description "Test variable for Airflow test_secrets_manager DAG" \
    --secret-string "${SECRET_VALUE}" \
    --region "${AWS_REGION}"
fi

echo "Done. Secret ready for DAG test_secrets_manager:"
echo "  ${SECRET_ID}"

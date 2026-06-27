#!/usr/bin/env bash
# Verify Airflow config secrets exist in AWS Secrets Manager.
set -euo pipefail

PREFIX="${AIRFLOW_SECRETS_PREFIX:?Set AIRFLOW_SECRETS_PREFIX (terraform output airflow_secrets_prefix)}"

echo "Checking config secrets under prefix: ${PREFIX}/config/"
for key in sql_alchemy_conn fernet_key jwt_secret; do
  secret_id="${PREFIX}/config/${key}"
  if aws secretsmanager describe-secret --secret-id "${secret_id}" >/dev/null 2>&1; then
    echo "  ✓ ${secret_id}"
  else
    echo "  ✗ ${secret_id} — not found"
    exit 1
  fi
done

echo ""
echo "SecretsManagerBackend paths (connections/variables use same prefix):"
echo "  config:       ${PREFIX}/config/{sql_alchemy_conn,fernet_key,jwt_secret}"
echo "  connections:  ${PREFIX}/connections/{conn_id}"
echo "  variables:    ${PREFIX}/variables/{var_key}"

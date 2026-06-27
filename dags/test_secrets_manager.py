"""Test DAG for AWS Secrets Manager — direct API and Airflow secrets backend."""

from __future__ import annotations

import datetime
import json
import os
from typing import Any

from airflow.configuration import conf
from airflow.decorators import dag, task
from airflow.models.param import Param
from airflow.operators.python import get_current_context
from airflow.providers.amazon.aws.hooks.secrets_manager import SecretsManagerHook


def _mask(value: str, visible: int = 4) -> str:
    if len(value) <= visible:
        return "***"
    return f"{value[:visible]}...({len(value)} chars)"


def _secrets_backend_kwargs() -> dict[str, Any]:
    """Read SecretsManagerBackend kwargs (JSON + per-key env vars from Airflow 3)."""
    raw = conf.get("secrets", "backend_kwargs", fallback="{}")
    kwargs = json.loads(raw) if raw else {}
    # docker-compose sets AIRFLOW__SECRETS__BACKEND_KWARG__ROLE_ARN per-key
    role_arn = os.environ.get("AIRFLOW__SECRETS__BACKEND_KWARG__ROLE_ARN") or kwargs.get("role_arn")
    if role_arn:
        kwargs["role_arn"] = role_arn
    return kwargs


@dag(
    dag_id="test_secrets_manager",
    start_date=datetime.datetime(2025, 1, 1, tzinfo=datetime.timezone.utc),
    schedule=None,
    catchup=False,
    tags=["tutorial", "secrets-manager", "local-dev"],
    params={
        "secret_id": Param(
            default="airflow-on-eks/dev/variables/sm_test_message",
            type="string",
            description="AWS Secrets Manager secret id or name",
        ),
        "aws_region": Param(
            default="us-east-1",
            type="string",
            description="AWS region for Secrets Manager",
        ),
    },
    doc_md="""
    ## Test AWS Secrets Manager

    Uses `role_arn` from `[secrets] backend_kwargs` (IRSA role on EKS).
    No long-lived AWS access keys in production pods.

    **Local:** `export AIRFLOW_SECRETS_ROLE_ARN=$(terraform output -raw airflow_irsa_role_arn)`
    then `docker compose up -d --force-recreate`
    """,
)
def test_secrets_manager():
    @task
    def fetch_secret_direct() -> dict[str, Any]:
        params = get_current_context()["params"]
        secret_id = params["secret_id"]
        aws_region = params["aws_region"]
        backend_kwargs = _secrets_backend_kwargs()
        role_arn = backend_kwargs.get("role_arn")

        hook_kwargs: dict[str, Any] = {"region_name": aws_region}
        if role_arn:
            hook_kwargs["extra"] = {"role_arn": role_arn}

        hook = SecretsManagerHook(**hook_kwargs)
        raw = hook.get_secret(secret_id)

        try:
            parsed = json.loads(raw)
            secret_type = "json"
            preview = {k: _mask(str(v)) for k, v in parsed.items()}
        except json.JSONDecodeError:
            secret_type = "string"
            preview = _mask(raw)

        auth = f"role_arn={role_arn}" if role_arn else "default credential chain"
        print(f"Fetched secret '{secret_id}' (type={secret_type}, auth={auth})")
        print(f"Preview (masked): {preview}")

        return {
            "secret_id": secret_id,
            "secret_type": secret_type,
            "preview": preview,
            "length": len(raw),
            "role_arn": role_arn,
        }

    @task
    def fetch_variable_via_backend() -> dict[str, Any]:
        from airflow.sdk import Variable

        var_key = "sm_test_message"
        backend_kwargs = _secrets_backend_kwargs()
        try:
            value = Variable.get(var_key)
            print(
                f"Variable.get('{var_key}') OK via SecretsManagerBackend "
                f"(role_arn={backend_kwargs.get('role_arn', 'none')})"
            )
            return {
                "backend_enabled": True,
                "variable_key": var_key,
                "preview": _mask(value),
                "length": len(value),
                "role_arn": backend_kwargs.get("role_arn"),
            }
        except KeyError:
            print(f"Variable '{var_key}' not found — run ./scripts/create-test-secret.sh")
            return {"backend_enabled": False, "variable_key": var_key}

    @task
    def build_summary(direct: dict[str, Any], backend: dict[str, Any]) -> str:
        lines = [
            "=== Secrets Manager test summary ===",
            f"Direct fetch: {direct['secret_id']} ({direct['secret_type']}, {direct['length']} bytes)",
            f"IAM role_arn: {direct.get('role_arn') or 'not set'}",
            f"Backend fetch: enabled={backend.get('backend_enabled')}, key={backend.get('variable_key')}",
        ]
        message = "\n".join(lines)
        print(message)
        return message

    direct_result = fetch_secret_direct()
    backend_result = fetch_variable_via_backend()
    build_summary(direct=direct_result, backend=backend_result)


test_secrets_manager()

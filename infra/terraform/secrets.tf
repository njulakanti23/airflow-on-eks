# Airflow secrets in AWS Secrets Manager — one secret per key, following
# SecretsManagerBackend path conventions:
#   {config_prefix}/{config_key}   e.g. airflow-on-eks/dev/config/sql_alchemy_conn
#   {connections_prefix}/{conn_id}
#   {variables_prefix}/{var_key}
#
# Airflow reads these at runtime via [secrets] backend in airflow.cfg.

resource "random_id" "airflow_fernet_key" {
  byte_length = 32
}

resource "random_password" "airflow_jwt_secret" {
  length  = 64
  special = false
}

locals {
  airflow_secret_prefix = "${var.project_name}/${var.environment}"

  # Keys match Airflow get_config() lookups (see *_secret options in Helm values).
  airflow_config_secrets = {
    sql_alchemy_conn = "postgresql://${aws_db_instance.airflow.username}:${random_password.db.result}@${aws_db_instance.airflow.address}:${aws_db_instance.airflow.port}/${aws_db_instance.airflow.db_name}?sslmode=require"
    fernet_key       = random_id.airflow_fernet_key.b64_std
    jwt_secret       = random_password.airflow_jwt_secret.result
  }
}

resource "aws_secretsmanager_secret" "config" {
  for_each = local.airflow_config_secrets

  name                    = "${local.airflow_secret_prefix}/config/${each.key}"
  description             = "Airflow config '${each.key}' for ${var.project_name}/${var.environment}"
  recovery_window_in_days = var.secrets_recovery_window_days

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "config" {
  for_each = local.airflow_config_secrets

  secret_id     = aws_secretsmanager_secret.config[each.key].id
  secret_string = each.value
}

resource "aws_iam_policy" "airflow_secrets_read" {
  name_prefix = "${var.project_name}-secrets-read-"
  description = "Allow Airflow pods (via IRSA) to read Secrets Manager secrets"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret"
        ]
        Resource = "arn:aws:secretsmanager:${var.aws_region}:${data.aws_caller_identity.current.account_id}:secret:${local.airflow_secret_prefix}/*"
      }
    ]
  })

  tags = var.tags
}

locals {
  # Helm release name defaults to "airflow" (scripts/deploy-helm.sh); chart 1.22+ uses one SA per component.
  airflow_irsa_service_accounts = [
    for suffix in [
      "api-server",
      "scheduler",
      "dag-processor",
      "triggerer",
      "worker",
      "worker-kubernetes",
      "migrate-database-job",
      "create-user-job",
    ] : "${var.airflow_namespace}:${var.airflow_helm_release}-${suffix}"
  ]
}

# IRSA role for Airflow service accounts (S3 logs, Secrets Manager, etc.)
module "airflow_irsa" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.0"

  role_name_prefix = "${var.project_name}-airflow-"

  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = local.airflow_irsa_service_accounts
    }
  }

  role_policy_arns = {
    s3_logs  = aws_iam_policy.airflow_s3_logs.arn
    secrets  = aws_iam_policy.airflow_secrets_read.arn
  }

  tags = var.tags
}

resource "aws_iam_policy" "airflow_s3_logs" {
  name_prefix = "${var.project_name}-s3-logs-"
  description = "Allow Airflow to write task logs to S3"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetObject",
          "s3:ListBucket",
          "s3:DeleteObject"
        ]
        Resource = [
          aws_s3_bucket.airflow_logs.arn,
          "${aws_s3_bucket.airflow_logs.arn}/*"
        ]
      }
    ]
  })

  tags = var.tags
}

resource "aws_s3_bucket" "airflow_logs" {
  bucket_prefix = "${var.project_name}-logs-"
  force_destroy = var.environment != "prod"
  tags          = var.tags
}

resource "aws_s3_bucket_versioning" "airflow_logs" {
  bucket = aws_s3_bucket.airflow_logs.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "airflow_logs" {
  bucket = aws_s3_bucket.airflow_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "airflow_logs" {
  bucket = aws_s3_bucket.airflow_logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Allows SecretsManagerBackend role_arn in backend_kwargs to AssumeRole (same IRSA role)
resource "aws_iam_role_policy" "airflow_assume_self" {
  name_prefix = "${var.project_name}-assume-self-"
  role        = module.airflow_irsa.iam_role_name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = module.airflow_irsa.iam_role_arn
      }
    ]
  })
}

# Kubernetes namespace for Airflow
resource "kubernetes_namespace_v1" "airflow" {
  metadata {
    name = var.airflow_namespace
    labels = {
      name = var.airflow_namespace
    }
  }
}

locals {
  spark_job_service_accounts = [
    for ns in [var.spark_namespace, var.airflow_namespace] :
    "${ns}:${var.spark_helm_release}-spark"
  ]
}

resource "kubernetes_namespace_v1" "spark" {
  metadata {
    name = var.spark_namespace
    labels = {
      name = var.spark_namespace
    }
  }
}

resource "aws_s3_bucket" "spark_data" {
  bucket_prefix = "${var.project_name}-spark-"
  force_destroy = var.environment != "prod"
  tags          = var.tags
}

resource "aws_s3_bucket_versioning" "spark_data" {
  bucket = aws_s3_bucket.spark_data.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "spark_data" {
  bucket = aws_s3_bucket.spark_data.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "spark_data" {
  bucket = aws_s3_bucket.spark_data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_iam_policy" "spark_s3" {
  name_prefix = "${var.project_name}-spark-s3-"
  description = "Allow Spark driver/executor pods (via IRSA) to read/write S3 data"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListBucket",
          "s3:GetBucketLocation"
        ]
        Resource = [
          aws_s3_bucket.spark_data.arn,
          "${aws_s3_bucket.spark_data.arn}/*"
        ]
      }
    ]
  })

  tags = var.tags
}

module "spark_irsa" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.0"

  role_name_prefix = "${var.project_name}-spark-"

  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = local.spark_job_service_accounts
    }
  }

  role_policy_arns = {
    s3 = aws_iam_policy.spark_s3.arn
  }

  tags = var.tags
}

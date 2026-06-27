output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  value     = module.eks.cluster_certificate_authority_data
  sensitive = true
}

output "ecr_repository_url" {
  value = aws_ecr_repository.airflow.repository_url
}

output "rds_endpoint" {
  value = aws_db_instance.airflow.address
}

output "rds_port" {
  value = aws_db_instance.airflow.port
}

output "rds_database_name" {
  value = aws_db_instance.airflow.db_name
}

output "rds_username" {
  value = aws_db_instance.airflow.username
}

output "rds_password" {
  value     = random_password.db.result
  sensitive = true
}

output "airflow_irsa_role_arn" {
  value = module.airflow_irsa.iam_role_arn
}

output "airflow_logs_bucket" {
  value = aws_s3_bucket.airflow_logs.bucket
}

output "configure_kubectl" {
  value = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}

output "airflow_secrets_prefix" {
  description = "AWS Secrets Manager path prefix for Airflow (config/connections/variables)"
  value       = "${var.project_name}/${var.environment}"
}

output "airflow_secrets_backend_kwargs" {
  description = "JSON backend_kwargs for Airflow SecretsManagerBackend (includes IRSA role_arn)"
  value = jsonencode({
    connections_prefix = "${var.project_name}/${var.environment}/connections"
    variables_prefix = "${var.project_name}/${var.environment}/variables"
    config_prefix    = "${var.project_name}/${var.environment}/config"
    region_name      = var.aws_region
    role_arn         = module.airflow_irsa.iam_role_arn
  })
}

output "spark_irsa_role_arn" {
  description = "IRSA role ARN for Spark driver/executor pods (spark-operator-spark service account)"
  value       = module.spark_irsa.iam_role_arn
}

output "spark_data_bucket" {
  description = "S3 bucket for Spark pipelines (warehouse, checkpoints, S3KeySensor paths)"
  value       = aws_s3_bucket.spark_data.bucket
}

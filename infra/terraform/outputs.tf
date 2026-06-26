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

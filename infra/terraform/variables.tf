variable "project_name" {
  description = "Project name used for resource naming"
  type        = string
  default     = "airflow-on-eks"
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name (dev, staging, prod)"
  type        = string
  default     = "dev"
}

variable "cluster_version" {
  description = "EKS Kubernetes version (1.33+ recommended; 1.31 is extended support on EKS)"
  type        = string
  default     = "1.33"
}

variable "node_instance_types" {
  description = "EC2 instance types for the Airflow node group (use t3.micro/t3.small for Free Tier accounts)"
  type        = list(string)
  default     = ["t3.small"]
}

variable "node_desired_size" {
  type    = number
  default = 1
}

variable "node_min_size" {
  type    = number
  default = 1
}

variable "node_max_size" {
  type    = number
  default = 5
}

variable "db_instance_class" {
  description = "RDS instance class (use db.t3.micro for Free Tier accounts)"
  type        = string
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20
}

variable "db_username" {
  type    = string
  default = "airflow"
}

variable "db_name" {
  type    = string
  default = "airflow"
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "tags" {
  type = map(string)
  default = {
    Project   = "airflow-on-eks"
    ManagedBy = "terraform"
  }
}

variable "airflow_namespace" {
  type    = string
  default = "airflow"
}

variable "airflow_helm_release" {
  description = "Helm release name; Airflow chart prefixes component service accounts with this value"
  type        = string
  default     = "airflow"
}

variable "spark_namespace" {
  description = "Namespace for SparkApplication workloads"
  type        = string
  default     = "spark"
}

variable "spark_helm_release" {
  description = "Helm release name for Spark Operator; prefixes the Spark job service account"
  type        = string
  default     = "spark-operator"
}

variable "ecr_image_tag_mutability" {
  type    = string
  default = "MUTABLE"
}

variable "enable_ebs_csi_addon" {
  description = "Install EBS CSI driver addon (disable for minimal Free Tier dev; disable Airflow log PVCs in Helm)"
  type        = bool
  default     = true
}

variable "secrets_recovery_window_days" {
  description = "Secrets Manager recovery window on delete (0 = immediate; use 7+ in prod)"
  type        = number
  default     = 0
}


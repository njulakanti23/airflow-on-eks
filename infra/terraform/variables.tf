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
  description = "EKS Kubernetes version (Airflow 3 Helm chart requires 1.30+)"
  type        = string
  default     = "1.31"
}

variable "node_instance_types" {
  description = "EC2 instance types for the Airflow node group"
  type        = list(string)
  default     = ["m6i.large"]
}

variable "node_desired_size" {
  type    = number
  default = 2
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
  type    = string
  default = "db.t4g.medium"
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

variable "ecr_image_tag_mutability" {
  type    = string
  default = "MUTABLE"
}

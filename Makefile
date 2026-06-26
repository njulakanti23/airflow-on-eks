.PHONY: help local-up local-down build deploy-infra deploy-airflow lint

help:
	@echo "Targets:"
	@echo "  make local-up       Start Airflow locally with Docker Compose"
	@echo "  make local-down     Stop local Airflow stack"
	@echo "  make build          Build custom Airflow Docker image"
	@echo "  make deploy-infra   Apply Terraform (EKS, RDS, ECR)"
	@echo "  make deploy-airflow Deploy Helm chart to EKS"
	@echo "  make lint           Run DAG lint and Helm validation"

local-up:
	./scripts/local-setup.sh

local-down:
	docker compose down

build:
	./scripts/build-image.sh

deploy-infra:
	cd infra/terraform && terraform init && terraform apply

deploy-airflow:
	./scripts/deploy-helm.sh

lint:
	ruff check dags/ || pip install ruff && ruff check dags/
	helm repo add apache-airflow https://airflow.apache.org 2>/dev/null || true
	helm repo update
	helm dependency update helm/airflow-eks
	helm lint helm/airflow-eks

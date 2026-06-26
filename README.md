# Airflow 3 on Amazon EKS — Production Tutorial

End-to-end reference for running **Apache Airflow 3** locally with Docker Compose and deploying to **Amazon EKS** with Helm, Terraform, and GitHub Actions.

## Architecture

```mermaid
flowchart TB
  subgraph local [Local Development]
    DC[Docker Compose]
    DC --> API[API Server]
    DC --> SCH[Scheduler]
    DC --> DP[DAG Processor]
    DC --> PG[(PostgreSQL)]
    DC --> RD[(Redis)]
  end

  subgraph aws [AWS Production]
    GHA[GitHub Actions] --> ECR[ECR]
    GHA --> EKS[EKS Cluster]
    ECR --> EKS
    EKS --> API2[Airflow API Server]
    EKS --> SCH2[Scheduler]
    EKS --> DP2[DAG Processor]
    EKS --> TR[Triggerer]
    EKS --> TK[Task Pods - KubernetesExecutor]
    RDS[(RDS PostgreSQL)] --> EKS
    S3[(S3 Logs)] --> EKS
    ALB[ALB Ingress] --> API2
  end
```

| Component | Local | EKS Production |
|-----------|-------|----------------|
| Airflow version | 3.2.2 | 3.2.2 |
| Executor | CeleryExecutor | KubernetesExecutor |
| Metadata DB | In-cluster Postgres | Amazon RDS PostgreSQL 16 |
| Message broker | Redis | N/A (K8s native) |
| DAG delivery | Volume mount | Baked into image (or git-sync) |
| Image | Local build | Amazon ECR |
| Ingress | localhost:8080 | AWS ALB + HTTPS |

## Repository layout

```
.
├── docker/                  # Custom Airflow image
├── dags/                    # Example DAGs
├── docker-compose.yaml      # Local dev stack (Airflow 3)
├── helm/airflow-eks/        # Wrapper Helm chart (official chart dependency)
├── infra/terraform/         # EKS, RDS, ECR, IRSA, S3
├── scripts/                 # Helper scripts
└── .github/workflows/       # CI, build/push, deploy
```

## Prerequisites

- Docker Desktop / Docker Engine 24+
- AWS CLI v2, Terraform >= 1.5, kubectl, Helm >= 3.16
- An AWS account with permissions to create EKS, RDS, ECR, VPC
- EKS cluster Kubernetes **1.30+** (required by Airflow 3 Helm chart)

## Part 1 — Run locally with Docker Compose

Airflow 3 splits the old webserver into an **API server**, standalone **DAG processor**, and **triggerer**. This repo mirrors that layout.

```bash
# 1. Configure environment
cp .env.example .env

# 2. Start everything (builds image, runs migrations, creates admin user)
make local-up
# or: ./scripts/local-setup.sh

# 3. Open the UI
open http://localhost:8080   # user: airflow / password: airflow
```

Trigger the sample DAG `example_eks_tutorial` to verify the stack.

```bash
# Stop
make local-down

# Debug shell
docker compose --profile debug run --rm airflow-cli bash
```

## Part 2 — Provision AWS infrastructure

Terraform creates:

- VPC with public/private subnets and NAT
- EKS 1.31 cluster with managed node group
- RDS PostgreSQL 16 (encrypted, in private subnets)
- ECR repository for the custom Airflow image
- IRSA role for the Airflow service account (S3 log access)
- S3 bucket for remote task logs
- `gp3` StorageClass via EBS CSI driver

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars for your account/region

terraform init
terraform plan
terraform apply
```

Save outputs — you will need them for Helm and GitHub secrets:

```bash
terraform output -json | jq '{
  cluster: .cluster_name.value,
  ecr: .ecr_repository_url.value,
  rds_host: .rds_endpoint.value,
  irsa: .airflow_irsa_role_arn.value,
  logs_bucket: .airflow_logs_bucket.value
}'
```

Configure kubectl:

```bash
$(terraform output -raw configure_kubectl)
kubectl get nodes
```

### Install AWS Load Balancer Controller

Required for the ALB Ingress in Helm values:

```bash
# See: https://docs.aws.amazon.com/eks/latest/userguide/aws-load-balancer-controller.html
helm repo add eks https://aws.github.io/eks-charts
helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=$(terraform output -raw cluster_name) \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller
```

## Part 3 — Build and push the Docker image

The image extends `apache/airflow:3.2.2` with providers and bakes in DAGs.

```bash
# Local build
make build

# Push to ECR (after terraform apply)
AWS_ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
AWS_REGION=us-east-1
ECR="${AWS_ACCOUNT}.dkr.ecr.${AWS_REGION}.amazonaws.com/airflow-on-eks"

aws ecr get-login-password --region "${AWS_REGION}" | \
  docker login --username AWS --password-stdin "${AWS_ACCOUNT}.dkr.ecr.${AWS_REGION}.amazonaws.com"

docker tag airflow-on-eks:local "${ECR}:latest"
docker push "${ECR}:latest"
```

## Part 4 — Deploy Airflow to EKS with Helm

This repo wraps the [official Apache Airflow Helm chart](https://airflow.apache.org/docs/helm-chart/stable/) (v1.22.0) with production-oriented defaults for Airflow 3:

- `apiServer` instead of deprecated `webserver`
- Standalone `dagProcessor`
- `KubernetesExecutor` (each task = one pod)
- External RDS, no bundled Postgres/Redis
- IRSA annotations on the service account
- ALB Ingress for the API server

```bash
export ECR_REPOSITORY="$(terraform output -raw ecr_repository_url)"
export IMAGE_TAG=latest
export RDS_HOST="$(terraform output -raw rds_endpoint)"
export RDS_PASSWORD="$(terraform output -raw rds_password)"
export FERNET_KEY="$(openssl rand -base64 32)"
export IRSA_ROLE_ARN="$(terraform output -raw airflow_irsa_role_arn)"

./scripts/deploy-helm.sh
```

Verify:

```bash
kubectl get pods -n airflow
kubectl get ingress -n airflow
```

Port-forward for quick access (before DNS/TLS is configured):

```bash
kubectl port-forward svc/airflow-api-server 8080:8080 -n airflow
```

## Part 5 — GitHub Actions CI/CD

Three workflows automate the pipeline:

| Workflow | Trigger | Purpose |
|----------|---------|---------|
| `ci.yaml` | PR / push to main | Lint DAGs, validate Helm & Terraform, build image |
| `build-and-push.yaml` | Push to main (docker/dags changes) | Build & push image to ECR |
| `deploy-eks.yaml` | After successful build, or manual | Helm deploy to EKS |

### GitHub secrets and variables

Configure in **Settings → Secrets and variables → Actions**:

| Name | Description |
|------|-------------|
| `AWS_ROLE_ARN` | IAM role ARN for OIDC (see below) |
| `RDS_HOST` | RDS endpoint from Terraform |
| `RDS_PASSWORD` | RDS password from Terraform |
| `AIRFLOW_FERNET_KEY` | Fernet key (`openssl rand -base64 32`) |
| `AIRFLOW_IRSA_ROLE_ARN` | IRSA role ARN from Terraform |

| Variable | Description |
|----------|-------------|
| `AIRFLOW_INGRESS_HOST` | DNS name for ALB ingress (e.g. `airflow.example.com`) |

### AWS OIDC for GitHub Actions (no long-lived keys)

Create an IAM OIDC identity provider for `token.actions.githubusercontent.com`, then an IAM role trusted by your repo:

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {
      "Federated": "arn:aws:iam::ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
    },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
      },
      "StringLike": {
        "token.actions.githubusercontent.com:sub": "repo:YOUR_ORG/airflow-on-eks:*"
      }
    }
  }]
}
```

Attach policies: `AmazonEC2ContainerRegistryPowerUser`, EKS cluster access, and any deploy permissions your pipeline needs.

## Airflow 3 specifics

This tutorial targets Airflow 3 breaking changes:

1. **API server** — UI and REST API are served by `api-server`, not `webserver`
2. **DAG processor** — runs as its own deployment (`dagProcessor.enabled: true`)
3. **JWT auth** — workers/triggerers authenticate to the API server via JWT (`AIRFLOW__API_AUTH__JWT_SECRET`)
4. **Execution API** — scheduler/workers call `AIRFLOW__CORE__EXECUTION_API_SERVER_URL`
5. **FAB auth manager** — default auth via `apache-airflow-providers-fab`

See the [official upgrade guide](https://airflow.apache.org/docs/helm-chart/stable/upgrading-to-airflow-3.html).

## Production checklist

Before going live:

- [ ] Replace default passwords and generate real Fernet/JWT secrets
- [ ] Enable RDS deletion protection and multi-AZ for prod
- [ ] Configure ACM certificate on ALB ingress
- [ ] Enable S3 remote logging (`AIRFLOW__LOGGING__REMOTE_LOGGING=True`)
- [ ] Set up monitoring (Prometheus/StatsD, CloudWatch)
- [ ] Configure git-sync or CI-driven DAG deploys instead of baking DAGs into images
- [ ] Store secrets in AWS Secrets Manager / External Secrets Operator
- [ ] Enable Terraform remote state (S3 + DynamoDB lock)
- [ ] Review pod resource limits and cluster autoscaling

## Troubleshooting

**Migration job fails** — Check RDS security group allows EKS nodes on port 5432. Verify `metadataConnection` host/sslmode.

**Task pods stuck pending** — KubernetesExecutor needs RBAC (`rbac.create: true`). Check scheduler logs and service account.

**API server unhealthy** — Airflow 3 health endpoint is `/api/v2/monitor/health`.

**Local compose OOM** — Airflow 3 needs ~4 GB RAM. Increase Docker Desktop memory.

## References

- [Airflow 3 Helm chart](https://airflow.apache.org/docs/helm-chart/stable/)
- [Airflow 3 Docker Compose](https://airflow.apache.org/docs/apache-airflow/stable/howto/docker-compose/index.html)
- [Upgrading to Airflow 3](https://airflow.apache.org/docs/apache-airflow/stable/installation/upgrading_to_airflow3.html)
- [EKS best practices](https://aws.github.io/aws-eks-best-practices/)

## License

Apache License 2.0 — see component licenses for Airflow, Terraform modules, and Helm charts.

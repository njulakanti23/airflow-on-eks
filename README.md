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
- EKS 1.33 cluster with managed node group (avoid 1.31 — extended support pricing)
- RDS PostgreSQL 16 (encrypted, in private subnets)
- **AWS Secrets Manager** secrets (DB, Fernet, JWT) read by Airflow at runtime
- IRSA on the Airflow service account for S3 logs + Secrets Manager access
- ECR repository for the custom Airflow image
- `gp3` StorageClass via EBS CSI driver (optional; set `enable_ebs_csi_addon = false` on Free Tier)

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# Free Tier / new AWS account plan:
# cp terraform.tfvars.free-tier.example terraform.tfvars

terraform init
terraform plan
terraform apply
```

### Free Tier accounts

AWS **Free Tier / new account plan** only allows Free-Tier-eligible instance types. The defaults in `terraform.tfvars.example` use `t3.small` and `db.t3.micro`; if apply fails with `FreeTierRestrictionError` or `not eligible for Free Tier`, use `terraform.tfvars.free-tier.example` instead (`t3.micro` nodes, `enable_ebs_csi_addon = false`).

**Costs still apply:** EKS control plane (~$0.10/hr) and NAT gateway are not covered by EC2/RDS Free Tier.

**Recovering from a failed apply** (failed node group, degraded EBS CSI addon):

```bash
cd infra/terraform

# 1. Fix terraform.tfvars (Free Tier example above), then refresh state
terraform refresh

# 2. If a node group is stuck in CREATE_FAILED, delete it so Terraform can recreate
aws eks delete-nodegroup \
  --cluster-name airflow-on-eks-dev \
  --nodegroup-name $(aws eks list-nodegroups --cluster-name airflow-on-eks-dev --query 'nodegroups[0]' --output text) \
  --region us-east-1

# 3. If EBS CSI addon exists but is DEGRADED and you disabled it in tfvars
aws eks delete-addon --cluster-name airflow-on-eks-dev --addon-name aws-ebs-csi-driver --region us-east-1

terraform apply
```

Save outputs — you will need them for Helm and GitHub secrets:

```bash
terraform output -json | jq '{
  cluster: .cluster_name.value,
  ecr: .ecr_repository_url.value,
  secrets_prefix: .airflow_secrets_prefix.value,
  backend_kwargs: .airflow_secrets_backend_kwargs.value,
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
- **Native Airflow `SecretsManagerBackend`** — no External Secrets Operator required
- IRSA on the Airflow service account (reads Secrets Manager via boto3)
- ALB Ingress for the API server

### How secrets work

Airflow is configured with the official [AWS Secrets Manager backend](https://airflow.apache.org/docs/apache-airflow-providers-amazon/stable/secrets-backends/aws-secrets-manager.html):

```ini
[secrets]
backend = airflow.providers.amazon.aws.secrets.secrets_manager.SecretsManagerBackend
backend_kwargs = {
  "connections_prefix": "airflow-on-eks/dev/connections",
  "variables_prefix": "airflow-on-eks/dev/variables",
  "config_prefix": "airflow-on-eks/dev/config",
  "region_name": "us-east-1"
}
```

Sensitive config values point at keys in that prefix:

| airflow.cfg | Secret Manager path |
|-------------|---------------------|
| `[database] sql_alchemy_conn_secret = sql_alchemy_conn` | `airflow-on-eks/dev/config/sql_alchemy_conn` |
| `[core] fernet_key_secret = fernet_key` | `airflow-on-eks/dev/config/fernet_key` |
| `[api_auth] jwt_secret_secret = jwt_secret` | `airflow-on-eks/dev/config/jwt_secret` |

```
Terraform → AWS Secrets Manager → Airflow SecretsManagerBackend (IRSA) → scheduler / api-server / workers
```

Deploy — **no passwords on the command line**:

```bash
export ECR_REPOSITORY="$(terraform output -raw ecr_repository_url)"
export IMAGE_TAG=latest
export IRSA_ROLE_ARN="$(terraform output -raw airflow_irsa_role_arn)"
export AIRFLOW_SECRETS_PREFIX="$(terraform output -raw airflow_secrets_prefix)"
export AWS_REGION=us-east-1

./scripts/deploy-helm.sh
```

Verify secrets exist in AWS:

```bash
export AIRFLOW_SECRETS_PREFIX="$(terraform output -raw airflow_secrets_prefix)"
./scripts/verify-secrets.sh
```

### Add connections or variables

Store a connection (JSON):

```bash
aws secretsmanager create-secret \
  --name "airflow-on-eks/dev/connections/my_postgres" \
  --secret-string '{"conn_type":"postgres","login":"user","password":"pass","host":"db.example.com","port":5432,"schema":"public"}'
```

Store a variable (plain string):

```bash
aws secretsmanager create-secret \
  --name "airflow-on-eks/dev/variables/my_api_key" \
  --secret-string "super-secret-value"
```

Airflow resolves `Connection.get('my_postgres')` and `Variable.get('my_api_key')` from Secrets Manager automatically.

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
| `AIRFLOW_SECRETS_BACKEND_KWARGS` | Terraform `airflow_secrets_backend_kwargs` (JSON string) |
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
- [ ] Enable Terraform remote state (S3 + DynamoDB lock)
- [ ] Review pod resource limits and cluster autoscaling

## Troubleshooting

**Secrets Manager access denied** — Confirm the Airflow service account has IRSA annotation and IAM policy allows `secretsmanager:GetSecretValue` on `airflow-on-eks/dev/*`. Test from a pod: `aws secretsmanager get-secret-value --secret-id airflow-on-eks/dev/config/fernet_key`.

**Migration job fails** — Ensure `airflow-on-eks/dev/config/sql_alchemy_conn` exists and the migration job pod uses the `airflow` service account with IRSA.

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

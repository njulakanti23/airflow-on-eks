#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

if [[ ! -f .env ]]; then
  cp .env.example .env
  echo "Created .env from .env.example — update FERNET_KEY before production use."
fi

# Generate Fernet key if placeholder (openssl is available on macOS/Linux by default)
if grep -q "CHANGE_ME_GENERATE_FERNET_KEY" .env; then
  FERNET_KEY="$(openssl rand -base64 32)"
  if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' "s|FERNET_KEY=.*|FERNET_KEY=${FERNET_KEY}|" .env
  else
    sed -i "s|FERNET_KEY=.*|FERNET_KEY=${FERNET_KEY}|" .env
  fi
  echo "Generated FERNET_KEY in .env"
fi

# Generate API secret key if placeholder (required for Airflow 3 login / CSRF)
if grep -q "CHANGE_ME_GENERATE_API_SECRET_KEY" .env 2>/dev/null || ! grep -q "^AIRFLOW__API__SECRET_KEY=" .env 2>/dev/null; then
  API_SECRET_KEY="$(openssl rand -hex 32)"
  if grep -q "^AIRFLOW__API__SECRET_KEY=" .env 2>/dev/null; then
    if [[ "$(uname)" == "Darwin" ]]; then
      sed -i '' "s|AIRFLOW__API__SECRET_KEY=.*|AIRFLOW__API__SECRET_KEY=${API_SECRET_KEY}|" .env
    else
      sed -i "s|AIRFLOW__API__SECRET_KEY=.*|AIRFLOW__API__SECRET_KEY=${API_SECRET_KEY}|" .env
    fi
  else
    echo "AIRFLOW__API__SECRET_KEY=${API_SECRET_KEY}" >> .env
  fi
  echo "Generated AIRFLOW__API__SECRET_KEY in .env"
elif ! grep -q "AIRFLOW__API__SECRET_KEY" .env; then
  API_SECRET_KEY="$(openssl rand -hex 32)"
  echo "AIRFLOW__API__SECRET_KEY=${API_SECRET_KEY}" >> .env
  echo "Generated AIRFLOW__API__SECRET_KEY in .env"
fi

mkdir -p logs dags plugins config

echo "Building Airflow image..."
docker compose build

echo "Starting Airflow (this may take a few minutes on first run)..."
docker compose up -d

echo ""
echo "Airflow UI: http://localhost:8080"
echo "Login: airflow / airflow"
echo ""
echo "Follow logs: docker compose logs -f"

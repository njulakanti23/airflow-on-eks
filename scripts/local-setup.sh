#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

if [[ ! -f .env ]]; then
  cp .env.example .env
  echo "Created .env from .env.example — update FERNET_KEY before production use."
fi

# Generate Fernet key if placeholder
if grep -q "CHANGE_ME_GENERATE_FERNET_KEY" .env; then
  if command -v python3 >/dev/null 2>&1; then
    FERNET_KEY="$(python3 -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())")"
    if [[ "$(uname)" == "Darwin" ]]; then
      sed -i '' "s|FERNET_KEY=.*|FERNET_KEY=${FERNET_KEY}|" .env
    else
      sed -i "s|FERNET_KEY=.*|FERNET_KEY=${FERNET_KEY}|" .env
    fi
    echo "Generated FERNET_KEY in .env"
  fi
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

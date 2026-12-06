#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

PULL=false
RESET=false
AUTO_YES=false

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Deploy the idp-stack (Keycloak + PostgreSQL) using Docker Compose.

Options:
  --pull       Pull latest container images before starting
  --reset      Stop containers and remove volumes (wipes DB) before deploying
  -y, --yes    Skip confirmation prompts (for use with --reset)
  -h, --help   Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pull)
      PULL=true
      shift
      ;;
    --reset)
      RESET=true
      shift
      ;;
    -y|--yes)
      AUTO_YES=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# 1. Check prerequisites
if ! command -v docker >/dev/null 2>&1; then
  echo "Error: 'docker' is not installed or not in PATH." >&2
  exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "Error: 'docker compose' plugin is not available." >&2
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "Error: Cannot connect to the Docker daemon. Is Docker running?" >&2
  exit 1
fi

# 2. Ensure .env exists
if [[ ! -f ".env" ]]; then
  echo "Error: .env file not found in $SCRIPT_DIR" >&2
  echo "Create it first with: cp .env.example .env" >&2
  echo "Then set KEYCLOAK_ADMIN_PASSWORD and POSTGRES_PASSWORD before deploying." >&2
  exit 1
fi

# 3. Load .env values for validation
set -a
# shellcheck disable=SC1091
source ".env"
set +a

KC_START_MODE="${KC_START_MODE:-start-dev}"
KEYCLOAK_PORT="${KEYCLOAK_PORT:-8080}"
KEYCLOAK_MGMT_PORT="${KEYCLOAK_MGMT_PORT:-9000}"

# Guard against placeholder passwords
has_default_passwords=false
if [[ "${KEYCLOAK_ADMIN_PASSWORD:-}" == "change_me_local" || "${POSTGRES_PASSWORD:-}" == "change_me_db" ]]; then
  has_default_passwords=true
fi

if [[ "$has_default_passwords" == true ]]; then
  if [[ "$KC_START_MODE" == "start" ]]; then
    echo "Error: Default placeholder passwords detected in .env while KC_START_MODE=start." >&2
    echo "Update KEYCLOAK_ADMIN_PASSWORD and POSTGRES_PASSWORD in .env before deploying." >&2
    exit 1
  else
    echo "Warning: Default placeholder passwords are still set in .env."
  fi
fi

# 4. Validate Compose configuration
echo "Validating docker-compose.yml..."
docker compose config --quiet

# 5. Optional reset (wipes volumes)
if [[ "$RESET" == true ]]; then
  if [[ "$AUTO_YES" != true ]]; then
    read -r -p "This will delete the postgres_data volume and all Keycloak data. Continue? [y/N] " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
      echo "Aborted."
      exit 0
    fi
  fi
  echo "Stopping stack and removing volumes..."
  docker compose down -v
fi

# 6. Optional image pull
if [[ "$PULL" == true ]]; then
  echo "Pulling latest images..."
  docker compose pull
fi

# 7. Start stack and wait for health checks
echo "Starting idp-stack (mode: ${KC_START_MODE})..."
docker compose up -d --wait

# 8. Show status & verify readiness
echo ""
docker compose ps

if command -v curl >/dev/null 2>&1; then
  echo ""
  echo "Checking readiness at http://localhost:${KEYCLOAK_MGMT_PORT}/health/ready ..."
  curl -fsS "http://localhost:${KEYCLOAK_MGMT_PORT}/health/ready"
  echo ""
fi

echo ""
echo "Deployment complete."
if [[ "${KC_HOSTNAME:-localhost}" == http://* || "${KC_HOSTNAME:-localhost}" == https://* ]]; then
  echo "Keycloak URL: ${KC_HOSTNAME}"
else
  echo "Keycloak Admin Console: http://localhost:${KEYCLOAK_PORT}"
fi

#!/usr/bin/env bash
set -euo pipefail

export DOTNET_ROOT="$HOME/.dotnet"
export PATH="$DOTNET_ROOT:$PATH"

if ! command -v dotnet >/dev/null 2>&1 || ! dotnet --list-sdks | grep -Eq '^10\.'; then
  echo "=== INSTALL .NET 10 SDK ==="
  mkdir -p "$DOTNET_ROOT"
  curl -fsSL --retry 3 --retry-delay 2 https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh
  bash /tmp/dotnet-install.sh --channel 10.0 --install-dir "$DOTNET_ROOT"
fi

dotnet --version | grep -Eq '^10\.'
dotnet --list-sdks

echo "=== RESTORE ==="
dotnet restore BackendLoyalty.sln

echo "=== RELEASE BUILD ==="
dotnet build BackendLoyalty.sln --configuration Release --no-restore

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  echo "=== START EPHEMERAL POSTGRESQL 17 ==="
  docker rm -f loyalty-ci-postgres >/dev/null 2>&1 || true
  docker run -d --name loyalty-ci-postgres \
    -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=postgres \
    -p 5432:5432 postgres:17
  trap 'docker rm -f loyalty-ci-postgres >/dev/null 2>&1 || true' EXIT
  ready=0
  for attempt in $(seq 1 40); do
    if docker exec loyalty-ci-postgres pg_isready -U postgres -d postgres >/dev/null 2>&1; then
      ready=1
      break
    fi
    sleep 1
  done
  if [ "$ready" -ne 1 ]; then
    docker logs loyalty-ci-postgres
    exit 1
  fi
  export LOYALTY_TEST_POSTGRES="Host=127.0.0.1;Port=5432;Database=postgres;Username=postgres;Password=postgres"
  echo "=== REWARD REDEMPTION POSTGRES INTEGRATION TESTS ==="
  dotnet test tests/BackendLoyalty.IntegrationTests/BackendLoyalty.IntegrationTests.csproj \
    --configuration Release --no-build --logger "console;verbosity=normal"
else
  echo "SKIP: PostgreSQL integration tests need a Docker daemon; Release build remains hosted and off the VPS."
fi

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  echo "=== DOCKER IMAGE BUILD (NO PUSH) ==="
  docker build -t backend-loyalty:ci .
fi

echo "=== LOYALTY BACKEND HOSTED CI PASSED ==="

#!/bin/bash
# Pull the latest code and (re)deploy the Docker Compose stack.
# Called by bootstrap.sh and by Jenkins:  sudo /usr/local/bin/deploy-sintu.sh
set -euo pipefail
APP_DIR=/opt/sintu-decorators
cd "$APP_DIR"

if [ "${1:-}" != "--no-pull" ]; then
  git fetch --quiet origin
  git reset --hard "origin/$(git rev-parse --abbrev-ref HEAD)"   # .env is untracked and kept
fi

docker compose up -d --build --remove-orphans

echo "Waiting for the backend and MongoDB replica set..."
for i in $(seq 1 60); do
  if docker exec sintu_backend node -e "fetch('http://localhost:5000/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" 2>/dev/null; then break; fi
  sleep 5
done

# Create indexes and seed demo data + admin (seed skips if data already exists).
docker exec sintu_backend npx prisma db push --skip-generate --accept-data-loss || true
docker exec sintu_backend npx ts-node --transpile-only \
  -O '{"module":"commonjs","moduleResolution":"node"}' prisma/seed.ts || true

docker image prune -f >/dev/null 2>&1 || true
docker compose ps
echo "Deployment finished."

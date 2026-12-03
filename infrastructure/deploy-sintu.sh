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

# Prometheus login (built-in basic auth) so it can be opened from any network.
command -v htpasswd >/dev/null || { apt-get update -y >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get install -y apache2-utils >/dev/null; }
if ! grep -q '^PROMETHEUS_ADMIN_PASSWORD=' .env; then
  echo "PROMETHEUS_ADMIN_PASSWORD=$(openssl rand -hex 8)" >> .env
fi
PROM_PW=$(grep '^PROMETHEUS_ADMIN_PASSWORD=' .env | cut -d= -f2-)
printf '%s' "$PROM_PW" > monitoring/.prometheus_password
chmod 644 monitoring/.prometheus_password
cat > monitoring/prometheus-web.yml <<WEB
basic_auth_users:
  admin: $(htpasswd -nbB -C 10 admin "$PROM_PW" | cut -d: -f2-)
WEB
if [ -f /root/sintu-credentials.txt ] && ! grep -q '^Prometheus' /root/sintu-credentials.txt; then
  echo "Prometheus    : admin / ${PROM_PW}" >> /root/sintu-credentials.txt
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

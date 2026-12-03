#!/bin/bash
# =============================================================================
# Sintu Decorators - EC2 bootstrap (Ubuntu 24.04)
# Installs Docker, Jenkins (+Trivy), Prometheus, Node Exporter, Grafana and
# starts the application. Safe to run again: every step is idempotent.
#
# Nothing here depends on the public IP: containers talk by service name,
# Jenkins reaches the host on the Docker bridge gateway (172.17.0.1), the
# frontend calls the API on the relative path /api, and every container uses
# restart policies so the stack comes back by itself after stop/start.
# =============================================================================
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive

APP_DIR=/opt/sintu-decorators
GIT_BRANCH="${GIT_BRANCH:-main}"
JENKINS_HOME_DIR=/var/lib/jenkins_home
CRED_FILE=/root/sintu-credentials.txt

rand() { openssl rand -hex 48 | cut -c1-"${1:-24}"; }

# ---------- 1. Swap (t3.small has 2 GB RAM; builds + Jenkins need more) -----
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 4G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# ---------- 2. Docker Engine + Compose plugin ---------------------------------
if ! command -v docker >/dev/null; then
  apt-get update -y
  apt-get install -y ca-certificates curl gnupg git openssl
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  . /etc/os-release
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
systemctl enable --now docker
usermod -aG docker ubuntu || true

# ---------- 3. Application secrets (.env, generated once, never in Git) -------
cd "$APP_DIR"
if [ ! -f .env ]; then
  MONGO_PW=$(rand 24); JWT=$(rand 64); ADMIN_PW=$(rand 16); GRAFANA_PW=$(rand 16)
  cat > .env <<ENV
MONGO_INITDB_ROOT_USERNAME=sintu_admin
MONGO_INITDB_ROOT_PASSWORD=${MONGO_PW}
MONGO_INITDB_DATABASE=sintu_decorators
PORT=5000
NODE_ENV=production
JWT_SECRET=${JWT}
ADMIN_EMAIL=admin@sintudecorators.com
ADMIN_PASSWORD=${ADMIN_PW}
OPENAI_API_KEY=
GEMINI_API_KEY=
GRAFANA_ADMIN_PASSWORD=${GRAFANA_PW}
ENV
  chmod 600 .env
fi

# ---------- 4. Grafana dashboard for EC2 host metrics (Node Exporter Full) ---
DASH=monitoring/grafana/dashboards/node-exporter-full.json
if [ ! -s "$DASH" ]; then
  curl -fsSL https://grafana.com/api/dashboards/1860/revisions/latest/download -o "$DASH" \
    && sed -i 's/\${DS_PROMETHEUS}/prometheus/gI' "$DASH" || rm -f "$DASH"
fi

# ---------- 5. Deploy user + deploy script used by the Jenkins pipeline -------
id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash deploy
install -m 0755 "$APP_DIR/infrastructure/deploy-sintu.sh" /usr/local/bin/deploy-sintu.sh
echo 'deploy ALL=(root) NOPASSWD: /usr/local/bin/deploy-sintu.sh' > /etc/sudoers.d/sintu-deploy
chmod 440 /etc/sudoers.d/sintu-deploy
git config --system --add safe.directory "$APP_DIR"

# ---------- 6. Start the application + monitoring stack -----------------------
/usr/local/bin/deploy-sintu.sh --no-pull

# ---------- 7. Jenkins (container) with Trivy, plugins and the pipeline job ---
mkdir -p "$JENKINS_HOME_DIR/.ssh"
if [ ! -f "$JENKINS_HOME_DIR/.ssh/sintu_deploy_key" ]; then
  ssh-keygen -t ed25519 -N '' -C jenkins-deploy -f "$JENKINS_HOME_DIR/.ssh/sintu_deploy_key"
fi
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
cp "$JENKINS_HOME_DIR/.ssh/sintu_deploy_key.pub" /home/deploy/.ssh/authorized_keys
chown deploy:deploy /home/deploy/.ssh/authorized_keys; chmod 600 /home/deploy/.ssh/authorized_keys
# Host key of the Docker bridge gateway (172.17.0.1) - private address, never changes.
ssh-keyscan -H 172.17.0.1 > "$JENKINS_HOME_DIR/.ssh/known_hosts" 2>/dev/null || true
chown -R 1000:1000 "$JENKINS_HOME_DIR"; chmod 700 "$JENKINS_HOME_DIR/.ssh"

if [ ! -f /root/.jenkins_admin_pw ]; then rand 16 > /root/.jenkins_admin_pw; chmod 600 /root/.jenkins_admin_pw; fi
docker build -t sintu-jenkins "$APP_DIR/infrastructure/jenkins"
if ! docker ps -a --format '{{.Names}}' | grep -qx jenkins; then
  docker run -d --name jenkins --restart unless-stopped \
    -p 8080:8080 \
    -v "$JENKINS_HOME_DIR":/var/jenkins_home \
    -e JENKINS_ADMIN_PASSWORD="$(cat /root/.jenkins_admin_pw)" \
    -e GIT_REPO_URL="$(git -C "$APP_DIR" remote get-url origin)" \
    -e GIT_BRANCH="$GIT_BRANCH" \
    sintu-jenkins
fi

# ---------- 8. Write the login details for the owner -------------------------
set +x
. "$APP_DIR/.env"
cat > "$CRED_FILE" <<CRED
Sintu Decorators - generated logins (root only: sudo cat $CRED_FILE)
Website admin : ${ADMIN_EMAIL} / ${ADMIN_PASSWORD}
Jenkins       : admin / $(cat /root/.jenkins_admin_pw)
Grafana       : admin / ${GRAFANA_ADMIN_PASSWORD}
Prometheus    : admin / ${PROMETHEUS_ADMIN_PASSWORD}
CRED
chmod 600 "$CRED_FILE"
echo "BOOTSTRAP COMPLETE - logins in $CRED_FILE"

#!/usr/bin/env bash
# oracle_setup.sh - installs Docker, downloads AquaVision from GitHub, and runs it behind HTTPS (Caddy).
# Run on your Oracle Ubuntu server (not on your laptop):   bash oracle_setup.sh
# Before running: point your domain (e.g. aquavision.duckdns.org) at this server's public IP.
set -euo pipefail

echo "== AquaVision server setup =="
read -rp "GitHub repo URL (e.g. https://github.com/you/aquavision.git): " REPO
read -rp "Domain name that points at this server (e.g. aquavision.duckdns.org): " DOMAIN
read -rsp "Admin key (press Enter to generate a random one): " KEY; echo
if [ -z "$KEY" ]; then KEY="$(openssl rand -hex 24)"; GENERATED=1; else GENERATED=0; fi

echo "== 1/6 System packages =="
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y git git-lfs curl openssl netfilter-persistent iptables-persistent

echo "== 2/6 Firewall (Oracle's Ubuntu image blocks web traffic by default) =="
for port in 80 443; do
  sudo iptables -C INPUT -p tcp --dport "$port" -m conntrack --ctstate NEW -j ACCEPT 2>/dev/null \
    || sudo iptables -I INPUT -p tcp --dport "$port" -m conntrack --ctstate NEW -j ACCEPT
done
sudo netfilter-persistent save

echo "== 3/6 Docker =="
if ! command -v docker >/dev/null 2>&1; then curl -fsSL https://get.docker.com | sudo sh; fi
sudo usermod -aG docker "$USER" || true

echo "== 4/6 Download the app (a private repo will ask for your GitHub username and a token) =="
git lfs install
if [ -d aquavision/.git ]; then
  (cd aquavision && git pull && git lfs pull)
else
  git clone "$REPO" aquavision
  (cd aquavision && git lfs pull)
fi
cd aquavision
for f in models/classifier.onnx models/detector.onnx; do
  size=$(stat -c%s "$f" 2>/dev/null || echo 0)
  if [ "$size" -lt 1000000 ]; then echo "ERROR: $f is only $size bytes - the Git LFS download failed. Run 'git lfs pull' and check your GitHub token/quota."; exit 1; fi
done

echo "== 5/6 Configuration =="
umask 077
printf 'DOMAIN=%s\nADMIN_KEY=%s\n' "$DOMAIN" "$KEY" > .env
umask 022
cat > docker-compose.yml <<'EOF'
services:
  app:
    build: .
    restart: unless-stopped
    environment:
      - PUBLIC_MODE=1
      - ADMIN_KEY=${ADMIN_KEY}
      - PORT=8000
  caddy:
    image: caddy:2
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    environment:
      - DOMAIN=${DOMAIN}
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    depends_on:
      - app
volumes:
  caddy_data:
  caddy_config:
EOF
cat > Caddyfile <<'EOF'
{$DOMAIN} {
	encode gzip
	request_body {
		max_size 20MB
	}
	reverse_proxy app:8000
}
EOF

MYIP="$(curl -s https://ifconfig.me || true)"
DNSIP="$(getent hosts "$DOMAIN" | awk '{print $1}' | head -n1 || true)"
if [ -n "$MYIP" ] && [ "$MYIP" != "$DNSIP" ]; then
  echo "WARNING: $DOMAIN resolves to '${DNSIP:-nothing}' but this server's IP is $MYIP."
  echo "         HTTPS will not work until the domain points here. You can fix the DNS record and re-run this script."
fi

echo "== 6/6 Build and start (the first build takes several minutes) =="
sudo docker compose up -d --build
echo
echo "Done. Open https://$DOMAIN in a minute or two (the HTTPS certificate is requested on first visit)."
if [ "$GENERATED" = 1 ]; then echo "Your admin key (save it now, it is not shown again): $KEY"; fi
echo "Logs:    sudo docker compose logs -f app      (run inside the aquavision folder)"
echo "Update:  cd aquavision && git pull && git lfs pull && sudo docker compose up -d --build"

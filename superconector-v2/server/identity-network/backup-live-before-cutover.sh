#!/usr/bin/env bash
# Snapshot before any shared-Traefik migration. Does NOT change running services.
set -Eeuo pipefail
umask 077
test "$(id -u)" -eq 0 || { echo 'STOP: run as root'; exit 1; }
compose=/opt/n8n-traefik/docker-compose.yml
proxy=/opt/super-v2-identity/identity-proxy.conf
test -f "$compose" && test -f "$proxy" || { echo 'STOP: source files missing'; exit 1; }
docker compose -f "$compose" config -q || { echo 'STOP: live Compose invalid'; exit 1; }
docker inspect traefik >/dev/null || { echo 'STOP: traefik missing'; exit 1; }
dest=$(mktemp -d /root/super-v2-identity-backup-XXXXXXXX)
chmod 700 "$dest"
cp -a -- "$compose" "$dest/docker-compose.yml"
cp -a -- "$proxy" "$dest/identity-proxy.conf"
# Record integrity without displaying secret-bearing file contents.
(
  cd "$dest"
  sha256sum docker-compose.yml identity-proxy.conf > SHA256SUMS
  sha256sum -c SHA256SUMS >/dev/null
)
docker inspect -f 'traefik container={{.Name}} image={{.Image}} status={{.State.Status}}' traefik > "$dest/traefik-baseline.txt"
docker inspect -f '{{range $name,$value := .NetworkSettings.Networks}}{{println $name $value.IPAddress $value.Gateway}}{{end}}' traefik >> "$dest/traefik-baseline.txt"
chmod 600 "$dest/"*
echo "PASS: backup copied and checksums verified"
echo "Backup directory (restricted): $dest"
echo "STOP: this script did not change networks, Compose, proxy, containers or routes"

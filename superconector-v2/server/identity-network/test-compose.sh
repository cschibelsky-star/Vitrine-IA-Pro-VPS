#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"
project=super-v2-identity-compose-probe
net=${project}_identity
export IDENTITY_TRAEFIK_IMAGE=$(docker inspect -f '{{.Image}}' traefik)
export IDENTITY_NGINX_IMAGE=$(docker image inspect -f '{{.Id}}' nginx:stable-alpine)
dc(){ docker compose -p "$project" -f compose.candidate.yml "$@"; }
if [ -n "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ] || docker network inspect "$net" >/dev/null 2>&1; then
  echo "STOP: existing candidate resources"; exit 1
fi
python3 - <<'PY'
import ipaddress,json,subprocess
target=ipaddress.ip_network("10.253.242.0/28")
ids=subprocess.check_output(["docker","network","ls","-q"],text=True).split()
nets=json.loads(subprocess.check_output(["docker","network","inspect",*ids]))
ranges=[c["Subnet"] for n in nets for c in ((n.get("IPAM") or {}).get("Config") or []) if c.get("Subnet")]
ranges += [r["dst"] for r in json.loads(subprocess.check_output(["ip","-j","-4","route","show","table","all"])) if r.get("dst") not in (None,"default")]
for s in ranges:
    n=ipaddress.ip_network(s,strict=False)
    if n.version==4 and n.prefixlen and n.overlaps(target): raise SystemExit("STOP: conflict "+s)
PY

if ss -H -ltn '( sport = :18883 )' | grep -q .; then echo "STOP: test port occupied"; exit 1; fi
dc config -q
echo "PASS: Compose config"
finish(){
  rc=$?
  trap - EXIT
  if [ "$rc" -ne 0 ]; then dc ps -a || true; dc logs --tail 30 proxy traefik || true; fi
  if ! dc down; then echo "FAIL: candidate cleanup"; exit 1; fi
  if [ -n "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ] || docker network inspect "$net" >/dev/null 2>&1; then echo "FAIL: residual candidate resources"; exit 1; fi
  echo "PASS: candidate cleanup"
  exit "$rc"
}
trap finish EXIT
# Create bridge before starting host-mode listener.
dc create traefik
dc up -d --no-deps proxy
dc exec -T proxy nginx -t
dc up -d --no-deps traefik
probe(){
  local url=$1 expected=$2 output
  output=$(dc run --rm --no-deps -T client -c 'wget -S -O /dev/null -T 3 "$1" 2>&1 || true' sh "$url")
  if printf '%s\n' "$output" | grep -Eq "HTTP/[0-9.]+ ${expected}([[:space:]]|$)"; then return 0; fi
  printf '%s\n' "$output" >&2
  return 1
}
route(){
  local i
  for i in $(seq 1 15); do
    if probe http://10.253.242.2:8080/ 200; then echo "PASS: routed HTTP 200"; return; fi
    sleep 1
  done
  return 1
}
route
probe http://10.253.242.1:18883/ 403
echo "PASS: direct source HTTP 403"
before=$(dc ps -q traefik)
dc up -d --no-deps --force-recreate traefik
after=$(dc ps -q traefik)
test -n "$before" && test -n "$after" && test "$before" != "$after"
test "$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$after")" = 10.253.242.2
route
echo "PASS: Compose recreation with reserved IP"
echo "Synthetic Compose only; no live routing, TLS, OAuth or production rollback validated."

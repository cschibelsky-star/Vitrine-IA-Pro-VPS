#!/usr/bin/env bash
set -Eeuo pipefail
# No Docker socket, public listener, live identity service or shared networks.
net=super-v2-identity-host-probe
tr=super-v2-host-probe-traefik
ng=super-v2-host-probe-nginx
cl=super-v2-host-probe-client
image=$(docker inspect -f '{{.Image}}' traefik)
ngimage=$(docker image inspect -f '{{.Id}}' nginx:stable-alpine)
for c in "$tr" "$ng" "$cl"; do
  if docker container inspect "$c" >/dev/null 2>&1; then echo "STOP: existing $c"; exit 1; fi
done
if docker network inspect "$net" >/dev/null 2>&1; then echo "STOP: existing network"; exit 1; fi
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
tmp=$(mktemp -d)
made=0
cleanup(){
  for c in "$cl" "$tr" "$ng"; do
    if [ "$(docker inspect -f '{{index .Config.Labels "vitrine.probe"}}' "$c" 2>/dev/null || true)" = identity-host ]; then docker rm -f "$c" >/dev/null || true; fi
  done
  if [ "$made" = 1 ]; then docker network rm "$net" >/dev/null || true; fi
  rm -rf "$tmp"
}
finish(){
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "=== ISOLATED FAILURE DIAGNOSTICS ==="
    docker ps -a --filter label=vitrine.probe=identity-host --format '{{.Names}} | {{.Status}}' || true
    for service in "$tr" "$ng"; do
      echo "--- $service ---"
      docker logs --tail 35 "$service" 2>&1 || true
    done
  fi
  cleanup
}
trap finish EXIT
cat >"$tmp/default.conf" <<'EOF'
server {
  listen 10.253.242.1:18883;
  location / {
    allow 10.253.242.2;
    deny all;
    root /usr/share/nginx/html;
    index index.html;
  }
}
EOF
cat >"$tmp/dynamic.yml" <<'EOF'
http:
  routers:
    identity-test:
      rule: "PathPrefix(`/`)"
      entryPoints: [probe]
      service: identity-test
  services:
    identity-test:
      loadBalancer:
        servers:
          - url: "http://10.253.242.1:18883"
EOF
chmod 644 "$tmp/"*
docker network create --internal --subnet 10.253.242.0/28 --gateway 10.253.242.1 "$net" >/dev/null
made=1
if ss -H -ltn "( sport = :18883 )" | grep -q .; then echo "STOP: test port occupied"; exit 1; fi
docker run -d --pull never --name "$ng" --label vitrine.probe=identity-host --label traefik.enable=false --network host -v "$tmp/default.conf:/etc/nginx/conf.d/default.conf:ro" "$ngimage" >/dev/null
docker exec "$ng" nginx -t
start_traefik(){
  docker run -d --pull never --name "$tr" --label vitrine.probe=identity-host --label traefik.enable=false --network "$net" --ip 10.253.242.2 -v "$tmp/dynamic.yml:/probe.yml:ro" "$image" --entrypoints.probe.address=:8080 --providers.file.filename=/probe.yml --providers.file.watch=false --global.checknewversion=false --log.level=DEBUG >/dev/null
}
probe(){
  local url=$1 expected=$2 output
  output=$(docker run --rm --pull never --name "$cl" --label vitrine.probe=identity-host --label traefik.enable=false --network "$net" --ip 10.253.242.4 --entrypoint sh "$ngimage" -c 'wget -S -O /dev/null -T 3 "$1" 2>&1 || true' sh "$url")
  if printf '%s\n' "$output" | grep -Eq "HTTP/[0-9.]+ ${expected}([[:space:]]|$)"; then return 0; fi
  printf 'Probe %s expected %s: %s\n' "$url" "$expected" "$output" >&2
  return 1
}
check_route(){
  for i in $(seq 1 15); do
    if [ "$(docker inspect -f '{{.State.Running}}' "$tr" 2>/dev/null || true)" != true ]; then echo "FAIL: Traefik stopped"; return 1; fi
    if probe http://10.253.242.2:8080/ 200; then echo "PASS: Traefik -> Nginx HTTP 200"; return 0; fi
    sleep 1
  done
  echo "FAIL: routed request"; return 1
}
start_traefik
check_route
probe http://10.253.242.1:18883/ 403
echo "PASS: direct untrusted source HTTP 403"
docker rm -f "$tr" >/dev/null
start_traefik
check_route
echo "PASS: recreated Traefik retains reserved IP and routing"
echo "Synthetic host-mode test only; TLS, OAuth and live Compose still pending."

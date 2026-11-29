#!/usr/bin/env bash
# Isolated synthetic network probe; no live OAuth, no shared Traefik changes.
set -Eeuo pipefail
net=super-v2-identity-probe
subnet=10.253.242.0/28
proxy=super-v2-identity-probe-nginx
allowed=super-v2-identity-probe-allowed
denied=super-v2-identity-probe-denied
image=nginx:stable-alpine
for c in "$proxy" "$allowed" "$denied"; do
  if docker container inspect "$c" >/dev/null 2>&1; then echo "STOP: existing container $c"; exit 1; fi
done
if docker network inspect "$net" >/dev/null 2>&1; then echo "STOP: existing network"; exit 1; fi
docker image inspect "$image" >/dev/null
# Check Docker subnets and explicit kernel routes (ignore default route).
python3 - "$subnet" <<'PY'
import ipaddress, json, subprocess, sys
candidate=ipaddress.ip_network(sys.argv[1])
ids=subprocess.check_output(["docker","network","ls","-q"],text=True).split()
nets=json.loads(subprocess.check_output(["docker","network","inspect",*ids]))
ranges=[c["Subnet"] for n in nets for c in ((n.get("IPAM") or {}).get("Config") or []) if c.get("Subnet")]
routes=json.loads(subprocess.check_output(["ip","-j","-4","route","show","table","all"]))
ranges.extend(r["dst"] for r in routes if r.get("dst") not in (None,"default"))
for s in ranges:
    n=ipaddress.ip_network(s,strict=False)
    if n.version==4 and n.prefixlen and n.overlaps(candidate):
        sys.exit("STOP: overlapping route or network: "+s)
PY
tmp=$(mktemp -d)
created_net=0
cleanup(){
  for c in "$allowed" "$denied" "$proxy"; do
    if [ "$(docker inspect -f '{{index .Config.Labels "vitrine.probe"}}' "$c" 2>/dev/null || true)" = identity-isolated ]; then docker rm -f "$c" >/dev/null || true; fi
  done
  if [ "$created_net" = 1 ]; then docker network rm "$net" >/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
cat >"$tmp/default.conf" <<'NGINX'
server {
    listen 8080;
    location / {
        allow 10.253.242.2;
        deny all;
        root /usr/share/nginx/html;
        index index.html;
    }
}
NGINX
chmod 644 "$tmp/default.conf"
docker network create --internal --subnet "$subnet" --gateway 10.253.242.1 "$net" >/dev/null
created_net=1
docker run -d --pull never --name "$proxy" --label vitrine.probe=identity-isolated --label traefik.enable=false --network "$net" --ip 10.253.242.3 -v "$tmp/default.conf:/etc/nginx/conf.d/default.conf:ro" "$image" >/dev/null
docker exec "$proxy" nginx -t
probe(){
  local name=$1 ip=$2 expected=$3 output
  output=$(docker run --rm --pull never --name "$name" --label vitrine.probe=identity-isolated --label traefik.enable=false --network "$net" --ip "$ip" --entrypoint sh "$image" -c 'wget -S -O /dev/null -T 5 http://10.253.242.3:8080/ 2>&1 || true')
  printf '%s\n' "$output" | grep -Eq "HTTP/[0-9.]+ ${expected}([[:space:]]|$)"
  echo "PASS: $name HTTP $expected"
}
# Wait for the synthetic server to accept connections.
for i in $(seq 1 15); do
  if docker exec "$proxy" sh -c 'wget -S -O /dev/null -T 1 http://127.0.0.1:8080/ 2>&1 || true' | grep -q 'HTTP/'; then break; fi
  sleep 1
done
probe "$allowed" 10.253.242.2 200
probe "$denied" 10.253.242.4 403
probe "$allowed" 10.253.242.2 200
echo "PASS: allowed source recreated with reserved address"
echo "Synthetic test only; no real OAuth, refresh, host-mode routing or deployment validated."

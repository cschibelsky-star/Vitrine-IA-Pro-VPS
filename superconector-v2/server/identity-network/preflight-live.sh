#!/usr/bin/env bash
# Read-only live preflight; never prints Compose contents, labels or credentials.
set -Eeuo pipefail
compose=/opt/n8n-traefik/docker-compose.yml
proxy=/opt/super-v2-identity/identity-proxy.conf
test -f "$compose" && test -f "$proxy"
printf '=== Compose syntax ===\n'
docker compose -f "$compose" config -q
echo "PASS: current Compose parses"
printf '=== Traefik service and network ===\n'
docker inspect -f 'service={{index .Config.Labels "com.docker.compose.service"}} project={{index .Config.Labels "com.docker.compose.project"}} image={{.Image}}' traefik
docker inspect -f '{{range $n,$v := .NetworkSettings.Networks}}{{println $n $v.IPAddress $v.Gateway}}{{end}}' traefik
printf '=== Identity proxy bind and ACL ===\n'
awk '/^[[:space:]]*(listen|allow|deny)[[:space:]]/{print}' "$proxy"
printf '=== Network conflict check ===\n'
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
print("PASS: proposed subnet free")
PY
printf '=== Baseline TLS and HTTP ===\n'
check(){ local actual; actual=$(curl --connect-timeout 5 --max-time 15 -sS -o /dev/null -w '%{http_code}' "$1"); printf '%s expected=%s actual=%s\n' "$1" "$2" "$actual"; test "$actual" = "$2"; }
check https://identity.hml.vitrineiapro.com.br/realms/vitrine-super-v2/.well-known/openid-configuration 200
check https://super-v2.hml.vitrineiapro.com.br/mcp 401
printf '=== inotify limits (read only) ===\n'
sysctl fs.inotify.max_user_instances fs.inotify.max_user_watches fs.file-max
printf '=== Running containers baseline ===\n'
docker ps --format '{{.Names}} | {{.Status}}'
echo "PASS: read-only preflight; no backups, changes or cutover performed"

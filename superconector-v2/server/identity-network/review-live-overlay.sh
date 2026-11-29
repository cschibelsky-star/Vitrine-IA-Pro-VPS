#!/usr/bin/env bash
# Read-only review of a proposed overlay against the actual live Compose.
set -Eeuo pipefail
base=/opt/n8n-traefik/docker-compose.yml
overlay="$(cd "$(dirname "$0")" && pwd)/compose.live-overlay.review.yml"
backup=/root/super-v2-identity-backup-ig5VbZWH/docker-compose.yml
test -f "$base" && test -f "$overlay" && test -f "$backup" || { echo "STOP: source, overlay or restricted backup missing"; exit 1; }
if ! cmp -s "$base" "$backup"; then echo "STOP: live Compose differs from verified backup"; exit 1; fi
python3 - "$base" "$overlay" <<'PY'
import copy,ipaddress,json,subprocess,sys
base,overlay=sys.argv[1:]
def config(*paths):
    result=subprocess.run(["docker","compose",*(v for p in paths for v in ("-f",p)),"config","--format","json"],text=True,capture_output=True)
    if result.returncode:
        raise SystemExit("STOP: Compose configuration did not validate (details suppressed to protect secrets)")
    return json.loads(result.stdout)
old=config(base)
new=config(base,overlay)
if set(old["services"]) != set(new["services"]):
    raise SystemExit("STOP: changed service inventory")
if "traefik" not in old["services"]:
    raise SystemExit("STOP: Traefik not found")
oldnet=old["services"]["traefik"].get("networks",{})
newnet=new["services"]["traefik"].get("networks",{})
if not isinstance(oldnet,dict) or not isinstance(newnet,dict):
    raise SystemExit("STOP: unexpected Traefik networks representation")
if "identity_private" in old["networks"] or "identity_private" in oldnet:
    raise SystemExit("STOP: candidate network name already in use")
if newnet.get("identity_private",{}).get("ipv4_address")!="10.253.242.2":
    raise SystemExit("STOP: reserved IP differs")
for name,value in oldnet.items():
    if newnet.get(name)!=value:
        raise SystemExit("STOP: old Traefik network configuration changed")
new_network=new["networks"].get("identity_private")
if not new_network or new_network.get("name")!="super-v2-identity-private" or not new_network.get("internal"):
    raise SystemExit("STOP: proposed network invalid")
ipams=(new_network.get("ipam") or {}).get("config") or []
if len(ipams)!=1 or ipams[0].get("subnet")!="10.253.242.0/28" or ipams[0].get("gateway")!="10.253.242.1":
    raise SystemExit("STOP: gateway or subnet differs")
# Differences outside exactly one new Traefik attachment and one network declaration are forbidden.
normalized=copy.deepcopy(new)
del normalized["networks"]["identity_private"]
del normalized["services"]["traefik"]["networks"]["identity_private"]
if normalized!=old:
    raise SystemExit("STOP: other resolved Compose fields changed")
ids=subprocess.check_output(["docker","network","ls","-q"],text=True).split()
nets=json.loads(subprocess.check_output(["docker","network","inspect",*ids],text=True)) if ids else []
target=ipaddress.ip_network("10.253.242.0/28")
for n in nets:
    for c in ((n.get("IPAM") or {}).get("Config") or []):
        if c.get("Subnet") and ipaddress.ip_network(c["Subnet"],strict=False).overlaps(target):
            raise SystemExit("STOP: proposed subnet is already allocated")
routes=json.loads(subprocess.check_output(["ip","-j","-4","route","show","table","all"],text=True))
for r in routes:
    s=r.get("dst")
    if s and s!="default" and ipaddress.ip_network(s,strict=False).overlaps(target):
        raise SystemExit("STOP: proposed subnet overlaps host route")
print("PASS: existing Compose matches restricted backup")
print("PASS: same service inventory and all other fields unchanged")
print("PASS: existing Traefik network retained")
print("PASS: only new dedicated network and reserved address added")
print("PASS: subnet unused")
print("NO DEPLOY: no live files, services or networks changed")
PY

#!/usr/bin/env bash
# Prepare a restricted, additive Nginx allowlist candidate. Never reload live proxy.
set -Eeuo pipefail
umask 077
live=/opt/super-v2-identity/identity-proxy.conf
backup=/root/super-v2-identity-backup-ig5VbZWH/identity-proxy.conf
test "$(id -u)" -eq 0 || { echo 'STOP: root required'; exit 1; }
test -f "$live" && test -f "$backup" || { echo 'STOP: source or verified backup missing'; exit 1; }
cmp -s "$live" "$backup" || { echo 'STOP: proxy changed since backup; new review required'; exit 1; }
dest=$(mktemp -d /root/super-v2-nginx-candidate-XXXXXXXX)
chmod 700 "$dest"
python3 - "$live" "$dest/identity-proxy.candidate.conf" <<'PY'
import pathlib,re,sys
src=pathlib.Path(sys.argv[1]).read_bytes()
if b'\r' in src:
    raise SystemExit('STOP: unexpected newline format')
text=src.decode('utf-8')
anchor=re.compile(r'(?m)^(?P<indent>[ \t]*)allow[ \t]+172\.24\.0\.36[ \t]*;[ \t]*(?:\#.*)?$')
found=list(anchor.finditer(text))
if len(found)!=1:
    raise SystemExit('STOP: expected exactly one existing 172.24.0.36 ACL')
if re.search(r'(?m)^\s*allow\s+10\.253\.242\.2\s*;',text):
    raise SystemExit('STOP: reserved allowlist already exists')
m=found[0]
# Preserve the existing line byte-for-byte, inserting only the reserved source afterward.
candidate=text[:m.end()]+('\n'+m.group('indent')+'allow 10.253.242.2;')+text[m.end():]
assert candidate.replace('\n'+m.group('indent')+'allow 10.253.242.2;', '',1)==text
if not re.search(r'(?m)^\s*deny\s+all\s*;',text):
    raise SystemExit('STOP: existing deny-all missing')
pathlib.Path(sys.argv[2]).write_bytes(candidate.encode('utf-8'))
print('PASS: exactly one additive allowlist entry; original ACL preserved')
PY
# Never disclose the source configuration. Test candidate in a disposable container,
# with the exact image ID of the currently running proxy.
image=$(docker inspect -f '{{.Image}}' super-v2-identity-proxy)
test -n "$image" || { echo 'STOP: proxy image unknown'; exit 1; }
if docker run --rm --pull never --network none --entrypoint nginx \
  -v "$dest/identity-proxy.candidate.conf:/etc/nginx/conf.d/default.conf:ro" \
  "$image" -t >"$dest/nginx-test.log" 2>&1; then
  echo 'PASS: isolated nginx -t with candidate'
else
  echo 'STOP: isolated nginx -t did not pass; inspect the restricted log locally (do not paste secrets)'
  echo "Restricted log: $dest/nginx-test.log"
  exit 1
fi
sha256sum "$dest/identity-proxy.candidate.conf" > "$dest/candidate.sha256"
chmod 600 "$dest/"*
echo "Candidate location (restricted): $dest"
echo 'NO APPLY: live proxy, Traefik, routes, networks and containers were not changed'

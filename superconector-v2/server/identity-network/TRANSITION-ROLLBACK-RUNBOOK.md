# Super V2 identity: controlled transition / rollback (HML only)

Status: **staged, NOT authorized for cutover**. This is a runbook, not an approved patch to the shared Compose.
Live observations 2026-11-29:
- shared Traefik container `traefik`, Compose project `n8n-traefik`
- attached to `n8n-traefik_app_network`, address 172.24.0.36, gateway 172.24.0.1
- identity proxy (host mode) listens 172.24.0.1:8883
- proxy ACL currently permits 172.24.0.3 and 172.24.0.36, then denies all
- OIDC discovery 200, unauthenticated MCP 401
- candidate subnet 10.253.242.0/28 was free, synthetic host-mode/Compose probes passed
- `fs.inotify.max_user_instances=128`; do not assume 128 is sufficient or insufficient without a separate count
- these checks are a point-in-time baseline, NOT proof of refresh-token renewal or zero-downtime migration

## Safety gates

1. Restrict scope to HML. Confirm shared Traefik blast radius: it also routes unrelated Vitrine services. No automatic network recreation, `compose down`, `docker network prune`, merge, deploy, or Keycloak change under this runbook.
2. Require explicit separate authorization for editing live files and for controlled recreation/restart of shared Traefik. Produce a precise diff against **actual** `/opt/n8n-traefik/docker-compose.yml` before seeking that authorization. Do not infer its contents from the synthetic candidate.
3. Before diff/cutover, run `preflight-live.sh` and `backup-live-before-cutover.sh`; verify snapshot path, SHA256SUMS and restore permissions. The backup is local root-only; do not upload a possibly secret-containing Compose to public GitHub.
4. Discover the exact Traefik Compose service, existing external/internal network definitions, bind mounts, and current published endpoints locally, without printing environment variables or secrets. Confirm the deployment process will not recreate unrelated services.
5. The proposed new bridge `10.253.242.0/28` must remain dedicated. Reserve .1 gateway and .2 shared Traefik. Preserve existing network attachment. Do not import the synthetic nginx proxy service into live Compose: the live proxy already runs in host mode.
6. Stage the proxy listener on the new gateway and accept .2 **in addition** to the existing ACL during overlap; do not remove 172.24.0.36 before real routed health, login, renewal and rollback tests.
7. A dedicated network attachment to shared Traefik does not by itself prove stability of the existing route; verify no route changes for other domains and services. The ingress IP, DNS, TLS, Keycloak issuer, OAuth client, resource audience and callback URL must remain unchanged.
8. No logs or output containing access tokens, authorization codes, cookies, client secrets, or raw OIDC requests. Report HTTP status codes and redacted error classes only.

## Candidate architecture (NOT an applied patch)

- Existing shared network: `n8n-traefik_app_network` (retain).
- New dedicated bridge: `super-v2-identity-private`, `10.253.242.0/28`, gateway `10.253.242.1`.
- Traefik on new bridge: `10.253.242.2`.
- Host proxy: continue existing `172.24.0.1:8883` during overlap; new listener/binding and ACL to be derived from live Nginx config and validated before enabling.
- Update only the live Traefik Compose service and identity proxy after reviewing minimal diff. Whether the new network is external or Compose-managed is **undecided** until its ownership and reconciliation plan are approved.
- `compose.candidate.yml` is a synthetic proof fixture, **not** a drop-in replacement for `/opt/n8n-traefik/docker-compose.yml`.

## Strict rollback acceptance

Before a live change, generate the exact reverse diff and restoration sequence from the restricted snapshot; prove `docker compose config -q` with the restored file, `nginx -t` for the restored proxy configuration, and a rehearsed rollback on a separate equivalent environment. Backup alone is **not** an automated or tested rollback.

If a live change fails or causes regressions, stop the migration and restore the last-known-good files from the restricted snapshot using the reviewed plan. Do not delete the candidate bridge until Traefik is confirmed detached and original network attachment restored. Do not restart unrelated Docker projects. Verify the original OIDC discovery HTTP 200, MCP unauthenticated HTTP 401, and functional OAuth login and token refresh before declaring recovery.

## Functional acceptance after approved transition

- Shared Traefik retains every preexisting route, TLS certificate behavior, and old network; assess representative service routes from the baseline inventory.
- Identity OIDC discovery 200 over HTTPS, no unauthorized exposure of the internal proxy, no 403 to legitimate OAuth callback.
- MCP unauthenticated 401 and authenticated read-only candidate_status/catalog success.
- Real login authorization-code flow and later refresh-token renewal succeed; do not infer these from discovery 200 or MCP 401.
- Recreate only the approved Traefik service and verify its static dedicated IPv4 and all above checks.
- Audit logs for route/ACL problems without exposing sensitive values.
- Any stop criterion means NO GO or rollback, not silent continuation.

## Current evidence and next gate

Synthetic bridge, host-mode proxy and Compose probes passed including IP retention and test cleanup. Read-only live preflight passed. A root-only snapshot script is versioned but has **not been executed** here. The live Compose contents and exact safe minimal diff are not yet reviewed; production/HML shared Traefik must remain untouched pending separate approval.

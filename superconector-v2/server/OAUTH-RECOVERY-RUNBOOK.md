# Super V2 HML — OAuth recovery and hardening

## Incident 2026-11-29
Operator reported HTTP 403 on OAuth reconnect. SSH transcript shows the identity Nginx proxy allowlist retained an old Traefik address; operator added the current verified Traefik address, preserved deny all, backed up the configuration, validated nginx -t and reloaded only the identity proxy. Discovery returned 200, unauthenticated MCP returned 401. Operator reported connected; candidate_status and hml_project_catalog returned ok=true after recovery. This supports the IP drift hypothesis; historical 403 counts do not establish post-reload failures. No refresh-token or restart persistence test has been completed.

## Scope and safety
Live identity proxy configuration is host-managed outside this repository and has not been reconciled. Do not treat this document as deployed configuration. Do not restart shared Traefik, remove old containers, widen the allowlist, expose Keycloak directly, or change OAuth client/session lifetimes without a separately approved implementation and rollback. Never record credentials, JWTs, authorization URLs or raw access logs.

## Target design (proposal, not implemented)
Use a dedicated private network and a reserved Traefik address, with explicit IPAM and routing, subject to inventory of existing networks, host-mode proxy reachability and source address verification. Preserve exact-source filtering, TLS, PKCE, issuer, audience and resource validation. Evaluate alternatives if the shared Traefik cannot be safely connected without service impact. Keep current working path until isolated tests succeed. Remove stale allowlist entries only after verifying active source and rollback. Inventory duplicate MCP and Keycloak containers, listeners, volumes and routes before any consolidation; do not delete them during incident recovery.

## Acceptance gates
1. Inventory live configuration, network topology, routes, source IP, persistence and deployment owner; redact sensitive values. Reconcile sanitized configuration and deployment procedure with Git.
2. In isolated HML candidate, test allowed proxy source and denied untrusted source; discovery 200 and unauthenticated MCP 401; fresh OAuth authorization and read-only tool call succeed.
3. Verify actual refresh after access token expiration without manual reauthorization; do not inspect token contents or change expiry to conceal failures.
4. Recreate only isolated candidate containers and verify stable source, discovery, MCP, refresh and existing sessions. No shared Traefik restart or production test without separate approval.
5. Establish rollback to exact backed-up configuration, validate nginx syntax before reload, and verify endpoints and tool call after rollback. Record evidence, timestamps and Git revision.
6. Review and approve deployment separately. Monitor sanitized HTTP status counts and authentication errors. Mark recovery complete only for verified scope; mark prevention pending until all tests pass.

## Current state
Incident connectivity recovered based on operator report and successful read-only MCP calls. Permanent network hardening, renewal validation, restart persistence, live configuration reconciliation and consolidation remain pending. No runtime change is authorized by this document.

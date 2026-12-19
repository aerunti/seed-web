# Changelog

## Unreleased

- Added the SeedWeb LLM skill `seed_web.md` (canonical `seed-apps/seed-web/seed_web.md`, copied to the devtime spec dirs and required in `ENVIRONMENT.md`): imports/links, `web_framework` API cheat sheet, minimal CLI pattern, template/auth/persistence pointers, and Seed runtime pitfalls (`stderr`, `Map` 8192 cap, `text_lines`, `args()`, native linkage). Re-ran the Seed devtime wall clock with the skill in a fresh isolated session: 1m35s (94.9 s), 22/22 + perf 144 ms, 1 build attempt, 0 compile errors, build cold/warm 241/236 ms, 217 implementation LOC, 12 own tests (78 lines), README 59 lines; 62.8% faster than the 4m15s Seed+SeedWeb run without the skill and within the same-host Rust/C/Go cluster (1m27s–1m36s). Record: `seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB-SKILL.md`; artifacts: `seed-bench/devtime/runs/2026-12-16-seedweb-skill/`; A8 operator acceptance remains open.

- Re-ran only the Seed wall-clock devtime session after revising the guidance to require `seed-web` in the Seed implementation (fresh isolated session, same host/model as the 2026-12-16 Rust/C/Go rows; record `seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB.md`, artifacts `seed-bench/devtime/runs/2026-12-16-seedweb/`): 4m15s (255.5 s), 22/22 + perf 88 ms with 1 build attempt and 0 compile errors; build cold/warm 244/240 ms; 315 implementation LOC; 19 own tests (158 lines); README 54 lines; imports `seed_web/web_framework/src/web_framework.sd` and uses `web_framework_parse_positive_integer` for `--top`. Against the same-host Rust/C/Go rows (1m27s–1m36s), Seed took ~2.8× their mean (~178% longer). Record: `seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB.md`; A8 operator acceptance remains open.

- Ran a new wall-clock development-time comparison (2026-12-16) with four fresh isolated sessions per language under `PROTOCOL.md` (fresh context, identical frozen spec, random order rust/seed/c/go, external clock; host Void Linux 24 vCPU, gcc 14.2.1, go 1.27.4, rustc 1.100.1, seedc `019b1757`/`seed-libs` `e9403482`, model DeepSeek V4.1 Flash 1214): all four passed 22/22 + perf with 1 build attempt and 0 compile errors; wall time Rust 1m33s / C 1m27s / Go 1m36s / Seed 2m24s (~57% above the other three's mean), Seed fastest build 34/32 ms cold/warm and slowest 100k run 142 ms. Record: `seed-bench/devtime/results/2026-12-16/COMPARISON.md`; artifacts: `seed-bench/devtime/runs/2026-12-16/`; A8 approval/operator acceptance remains open.

- Added `tools/upgrade-llm-check.sd` and validated local install upgrade plus the generated `docs/LLM_WORKFLOW.md` change workflow: release 1 data/backup, release 2 forward migration with checksum preservation, symlink switch, preserved session/demand, new permissioned summary route, diff review (only app source files, no secrets/binaries/vendored edits), `tools/build.sd`, and `seed_web_test.sd` check/compile/run. Evidence `build/upgrade-llm-latest.txt`. Added `docs/APPROVALS.md` registering the remaining product approvals, external security audit, MySQL TLS platform dependency, isolated devtime sessions, and target-environment operational validation.

- Added disposable PostgreSQL migration-ledger verification (`tools/pg-migrations-check.sd` + `seed-libs/postgres/tests/migrations_live_test.sd`): for both wire and libpq drivers, old ledgers without a checksum column upgrade in place preserving legacy rows, modified applied SQL is rejected with the checksum mismatch error, and a failing migration rolls back DDL plus ledger row before a corrected retry applies. Evidence `build/pg-migrations-latest.txt`.
- Extended `tools/proxy-suite.sd` login scenario with spoofed `X-Forwarded-Host`/`X-Forwarded-Proto` headers and assertions for a relative `Location: /` redirect and `Secure` session cookie on all four proxies; refreshed the matrix after auth-server changes (400/400 ok per proxy, p95 9-11 ms). Refreshed `tools/load-test.sd` and `tools/deploy-validation.sd` evidence as well.

- Added dual-stack direct auth-server listener mode (`HTTP_LISTEN_IPV6=dual`, binds both `127.0.0.1` and `::1` in one process) with reusable `net_wait_dual_readable` poll helper in `seed-libs/net`, and extended `tools/ipv6-listener-check.sd` to verify dual-mode binding and signed-in IPv4/IPv6 logins (303/200 each); single mode error message updated to accept `false`, `true`, `dual`.
- Added concurrent PostgreSQL JWKS refresh-claim verification (`tools/pg-jwks-concurrency-check.sd`, worker in `seed-libs/web_auth_oidc/tests/oidc_jwks_claim_worker.sd`): 8-worker claim waves elect one fresh winner, zero inside cooldown, one after cooldown, zero in the next cooldown; rotated-kid calls fail closed 8/8 inside the cooldown; one winner refreshes key2 after cooldown while 7 stale callers stay fail-closed; expired cache with provider unreachable returns 0. Evidence `build/jwks-concurrency-latest.txt`.

- Added `tools/generated-oidc-check.sd` and verified a fresh generated project (`new-project.sd gen_oidc`, generated migrate/bootstrap/link-identity wrappers, generated `tools/auth-server.sd` behind its generated `deploy/proxy/nginx.conf`) against the local OIDC fixture and PostgreSQL: linked-account SSO (302/302/303 Secure cookie/200 home), state replay refusal (400), and unlinked-identity denial (403, no session cookie, guest home 200). Evidence `build/generated-oidc-latest.txt`.

- Added optional direct IPv6 loopback listener for the auth server (`HTTP_LISTEN_IPV6=true`, binds `::1` instead of `127.0.0.1`; tenth CLI argument; config/wrapper/generator updated) and IPv4/IPv6 peer detection (`net_linux_peer_ipv6` + `net` helper); `tools/ipv6-listener-check.sd` verifies trusted IPv6 peer `::1` with no-XFF 503, forwarded-client 303, home 200 and IPv4 closed.
- Added end-to-end SSO/OIDC-through-proxy validation (`tools/oidc-proxy-check.sd`, fixture `/authorize` with PKCE/state/nonce redirect): all four proxies return start 302, authorize 302, callback 303 with Secure session cookie, signed-in home 200, and replay callback 400; evidence `build/oidc-proxy-latest.txt`.

- Added framework streaming response APIs (`web_framework_response_stream_head`, `web_framework_stream_write`, `web_framework_stream_end`) with validated chunked headers, 64 KiB chunk cap, total body limit, and write timeout, plus an authenticated chunked CSV export route `GET /demandas/export` (paged 20-row queries, incremental column writes to bound task memory).
- Added `tools/http-hardening-check.sd` and evidence `build/http-hardening-latest.txt`: non-default 4096 B header / 2048 B body / 600 ms read / 5000 ms write limits; invalid config refused; oversized header and body return 400; slow client closed at 600 ms; authenticated export streams 1,505,505 bytes over 301 lines with `Transfer-Encoding: chunked` and no `Content-Length`; server remains live. Revalidated generated deployment and proxy matrix.

- Added explicit `TRUSTED_PROXIES` (comma-separated canonical IPv4/IPv6 peers, up to 8; legacy `TRUSTED_PROXY_IPV4` fallback) with safe multi-hop `X-Forwarded-For` parsing: only listed direct peers are trusted and listed proxy hops are stripped right-to-left to the first canonical IPv4/IPv6 client. Updated the auth server, generated wrapper/config template and validation (`identity-config.sd` rejects conflicts, invalid entries and >8 peers).
- Added a proxy-chain scenario to `tools/proxy-suite.sd`: edge nginx TLS receiving an IPv6 `::1` client -> inner nginx (`proxy_bind`, appending XFF) -> auth server with `TRUSTED_PROXIES=127.0.0.1,127.0.0.2`; IPv6 CSRF login returns 303 and the proxy matrix remains green. Revalidated the generated deployment path after the config/wrapper changes.

- Extended `tools/proxy-suite.sd` with IPv6 client login via `::1` and backend-down/recovery scenarios for usher, nginx, Apache httpd, and Caddy. The auth server accepts canonical IPv6 forwarded client addresses and the PostgreSQL login-limit client-key validator allows IPv6 colons; nginx/Apache reference configs gained IPv6 loopback listeners, and the generated config templates were aligned. The final matrix passes 400/400 per proxy with 0 errors and p95 8 ms.
- Added `tools/pg-concurrency-check.sd` and `web_auth_persist_concurrency_test.sd`: 300 concurrent account deactivate/reactivate toggles and 300 session creations on PostgreSQL yielded created=27, denied=273, active_sessions=0 after deactivation, total_sessions=27, and no unexpected errors.
- Added framework benchmark registry (`docs/BENCHMARKS.md`), package publication/migration docs (`docs/PUBLISHING.md`, `docs/MIGRATION.md`), and refreshed the `seedweb-0.1.0` offline bundle after the current changes.

- Added versioned package publication and verification (`tools/publish-bundle.sd`): produces `seedweb-<version>.tar.gz` with 24 packages, registry index with versions/digests, checksums, migration/publication/benchmark docs, and structured benchmark evidence; validates a clean consumer via `seed_project pkg resolve/install/verify/check/build` plus runtime output, and confirms tampering fails `pkg verify`. Added `docs/PUBLISHING.md`, `docs/MIGRATION.md`, and `docs/BENCHMARKS.md` (framework benchmark registry); published and validated `seedweb-0.1.0` (`build/publish-latest.txt`).

- Re-ran the devtime harness on the current tree after the scaffold/template/dispatch work: updated `seed-bench/devtime/seed_devtime.sd` to the current `process.sd` API and recorded measurements in `seed-bench/devtime/results/RERUN-2026-12-16.md`. All four implementations pass 22/22 + perf (C 7 ms, Go 13 ms, Rust 12 ms, Seed 234 ms); Seed builds in 25 ms cold / 2 ms warm. Wall-clock comparison remains the 2026-12-05 record pending fresh isolated executor sessions.

- Added `tools/deploy-validation.sd` and validated the generated deployment path end to end: clean project generation, `tools/build.sd`, `tools/migrate.sd`, `tools/auth-bootstrap.sd`, `tools/auth-server.sd` health/readiness/login, graceful SIGTERM shutdown, PostgreSQL backup/restore into a recovery database, and restart against the restored database. It also documents the `HOME`/rootless-Podman caveat (use `PGPASSFILE`, not `HOME`, for service `.pgpass`) and the listener `TIME_WAIT` bind retry.

- Added a disposable local OIDC provider fixture (`tools/oidc_fixture.sd`: local CA HTTPS server, discovery, JWKS, RS256 token endpoint with PKCE verification and key rotation) and an end-to-end test over the neutral persist adapters (`web_auth_oidc_persist_jwks_cached` plus external-identity link/lookup in `web_auth_persist`). The suite covers discovery, state replay refusal, PKCE exchange, unlinked-identity denial, linked-account session issuance, and unknown-kid cooldown/refresh/expiry with key rotation, passing live on SQLite, MySQL, and PostgreSQL through `tools/db-integration.sd all`.

- Added the full reverse-proxy scenario and load suite (`tools/proxy-suite.sd` plus `tools/proxy_probe.sd`): health, login/CSRF with Secure cookies and logout, 64 KiB body and oversized-header limits, reload with an in-flight request, and TLS load through usher, nginx, Apache httpd, and Caddy. The matrix passes 400/400 requests per proxy with 0 errors and p95 8-9 ms; app peak RSS 27-28 MiB.
- Updated reference and generated proxy configs with aligned body limits (`max_body`/`LimitRequestBody`/`request_body`), fixed Apache forwarding (`ProxyAddHeaders Off` with one overwritten loopback `X-Forwarded-For`), and isolated Caddy's admin listener on localhost:2021 so reloads cannot touch another local Caddy instance.

- Added `web_auth_persist_user_set_active`: transactional local-account activation/deactivation that revokes the account's sessions, rejects missing accounts, and keeps revoked sessions revoked after reactivation; suite passes live on SQLite, MySQL, and PostgreSQL.
- Added `web_modules_persist`: neutral dependency-ordered module migration lifecycle over the persist ledger (sequential registration validation, unenabled-module refusal, idempotent reapply, tamper rejection), verified live on SQLite, MySQL, and PostgreSQL.

- Added session rotation and sliding expiry to `web_auth_persist`: `web_auth_persist_session_rotate` revokes the old token and issues a new session/CSRF pair for the same active user in one transaction (only one concurrent rotation wins), and `web_auth_persist_session_slide` extends an active session's expiry without ever shortening it or reviving revoked/expired/inactive sessions. Tests pass live on SQLite, MySQL, and PostgreSQL through `tools/db-integration.sd all`.

- Extended `web_auth_persist` with the RBAC consumers (roles, permission grants, user assignments, sorted permission resolution) and the OIDC persistence consumers (one-time state transactions and the shared JWKS cache with cooldown claims and superseded-claim rejection), using portable upserts per backend. The suite passes live on SQLite, MySQL, and PostgreSQL through `tools/db-integration.sd all`; the module-migration consumer remains to be ported.
- Fixed the multi-database harness so each backend container is removed after its section; a leftover PostgreSQL container previously let the MySQL section run PostgreSQL scenarios against stale state.

- Added `web_auth_persist` in `seed-libs/web_auth`: local user creation and authentication plus the session/CSRF lifecycle over the neutral persist contract (portable schema, versioned migration, locked session creation, revocation, cleanup). Suite passes live on SQLite, MySQL, and PostgreSQL through `tools/db-integration.sd all`; the PostgreSQL adapters remain the production path.

- Added server-side prepared statements to `seed-libs/mysql` (`mysql_run_prepared`: COM_STMT_PREPARE/EXECUTE/CLOSE with binary parameters; text-protocol fallback for result sets and floats) and `db_run_prepared` to the persist contract, with driver tests for quoted text, blob, NULL, negative integers, fallback SELECT, and errors; live suites pass on SQLite, MySQL, and PostgreSQL.

- Added bounded connection leases and statement deadlines to `seed-libs/persist`: `DbPool` acquire/release with capacity and rejection counters, `db_pool_run`, `db_pool_run_timeout`, and `db_statement_timeout` (socket deadline plus PostgreSQL `statement_timeout`; SQLite is an embedded no-op), with contract tests passing on SQLite, MySQL, and PostgreSQL. Idle sockets cannot be cached until the language can move a file handle out of a resource or list.

- The project generator now emits `deploy/proxy/` configurations for usher, nginx, Apache httpd, and Caddy (TLS on 8443 to the loopback app) and its package list matches the consolidated seed-libs layout; a generated project was verified migrated against PostgreSQL and served through all four proxies. seed-lang's per-dependency payload cap rose from 256 KiB to 1 MiB so dependencies such as seed-libs/http can be resolved.

- Added `tools/load-test.sd` (with the Seed load client `tools/load_client.sd`): it starts the auth server against a disposable Podman PostgreSQL container and records p50/p95/p99, RSS, error rate, a `wrk` cross-check, slow-client and excess-concurrency behavior, and graceful SIGTERM shutdown with an in-flight request. Last run: 3200/3200 requests ok, p95 11 ms, peak RSS 17 MiB, in-flight request answered 200 during shutdown.
- Fixed shutdown handling in the auth server and Codekeep: `net_accept_wait_signal` reports the stop event as `Err(-1)` (the compiler maps its private sentinel), so the previous `-1000001` comparison treated SIGTERM as a fatal accept error.

- Added `web_framework_middleware_run` (standard request-id/locale/route-authorization pipeline, unknown stages fail closed) and `web_framework_test_context` for socket-free route tests; the hello example now uses the shared pipeline.
- Added `web_framework_response_security_headers` (nosniff, frame denial, referrer policy, conservative CSP, HSTS on secure deployments) and applied it in the hello example.
- Added `tools/scaffold-module.sd`, which generates a CRUD module (migration, repository, validation, routes, permissions, navigation, templates, test); the generated `notes` example compiles and its test passes.
- Added `tools/db-backup-drill.sd`: PostgreSQL/MySQL/SQLite dump-restore drills with exact-content verification and tamper detection (all green).

- Added a CRUD module example (`examples/crud/module.sd`) exercising versioned migrations, the neutral persist contract, structured validation errors, permission-gated routes, paginated repository reads, and escaped template rendering, with test coverage in `tests/crud_example_test.sd`.
- Added repository/pagination helpers to `seed-libs/persist` (`db_row_int`, `db_row_text`, `db_row_text_nullable`, `db_page_offset`, `db_paginate_sql`, `db_query_page`) and shared C-runtime wrappers in `seed-libs/db` to avoid duplicate extern declarations when drivers are imported together.
- Vendored `sqlite`, `mysql`, and `persist` into SeedWeb and refreshed the vendor snapshot from the current `seed-libs` tree.

- Implemented the first gap-plan phases: `seed-libs/web_template` gained `{{#if}}/{{else}}`, `{{#each}}`, and `{{> partial}}` directives with escaping preserved; `seed-libs/web_framework` gained form/JSON field helpers, validation error documents, bounded multipart extraction, and dispatch-completeness checks; the hello example now renders through templates and verifies dispatch at startup.
- Added the neutral `seed-libs/persist` persistence contract (PostgreSQL/MySQL/SQLite dispatch, `?` placeholder normalization, transactions, SHA-256 migration ledger) with a common contract suite, registered in `seed-libs/catalog.json` and `tests/units.txt`.
- Added `tools/db-integration.sd` (disposable Podman PostgreSQL/MySQL plus local SQLite; all live) and `proxy/` reference configurations with `tools/proxy-smoke.sd` passing through usher, nginx, Apache httpd, and Caddy.
- Adopted the MIT License (`LICENSE`, README, and docs) and recorded ADR-0014.
- Saved the framework gap-closure plan in PRD/SPECS/ROADMAP: phases for baseline validation, development core, neutral persistence with PostgreSQL/MySQL/SQLite tests in Podman, automated reverse-proxy compatibility for usher/nginx/Apache/Caddy, identity completeness, and maturity; recorded ADR-0015 for database and proxy compatibility targets.
- Added proposed ADR-0013 for system-scoped approval of new-system demands; requester self-approval and single-owner recovery remain product decisions.
- Clarified the auth boundary: optional OIDC sign-in uses OAuth 2.0 authorization-code/PKCE; generic delegated OAuth 2.0 API access and LDAP/AD/SAML remain customer-driven extensions.
- Added proposed ADR-0012 for a separate Codekeep global account-administrator grant, bootstrap assignment, last-admin protection, and auditable account status changes; approval remains open.
- Aligned ADR-0003 and ADR-0005 with the implemented module registry and i18n behavior, preserving the open product approval for locale precedence. Corrected the PRD to reflect the implemented per-account locale preference and settings page; formal approval of locale precedence remains open. Updated the specification status to reflect the MVP implementation and outstanding release validation.
- Rejected informational 1xx codes as final responses and enforced bodyless framing for 204, 205, and 304; omitted Content-Length for 204 and 304 and retained zero length for 205. Applied the shared HTTP control-byte rules to Content-Type for normal and streaming responses.
- Hardened shared HTTP response header validation: names must follow the HTTP token grammar, values reject control bytes other than horizontal tab, and the response builder permits repeated Set-Cookie while rejecting other duplicate application headers.
- Hardened shared HTTP query and form decoding: malformed percent escapes and duplicate decoded keys now fail closed, and output values are assigned only on one valid match. Added framework helpers that validate a media type case-insensitively from the full header block; SeedWeb and Codekeep reject missing or duplicate Content-Type fields.
- Added an independent `seed-libs/web_modules_postgres_libpq/examples/migrate_modules.sd` consumer for dependency-ordered, versioned migrations; synchronized it into the SeedWeb snapshot.
- Added an independent `seed-libs/web_auth_oidc_config/examples/load_config.sd` consumer for optional OIDC configuration and provider discovery; synchronized it into the SeedWeb snapshot.
- Added an independent `seed-libs/web_auth_oidc/examples/authorization_request.sd` consumer for state, nonce, PKCE S256, and authorization URL construction; synchronized it into the SeedWeb snapshot.
- Added a standalone `seed-libs/web_auth/examples/local_auth_tokens.sd` consumer for opaque token digests, secure cookies, Bearer parsing, and CSRF primitives; synchronized it into the SeedWeb snapshot.
- Added an independent Seed consumer example to `seed-libs/web_framework` for named routes, RBAC denial, and explicit handler-key dispatch; synchronized the package into the SeedWeb snapshot.
- Added a package consumption guide covering path dependencies, reproducible vendored snapshots, and current distribution limits.

- Added reusable account activation/deactivation to both PostgreSQL auth adapters. Status changes revoke browser sessions transactionally, and session creation locks the account row to avoid racing a deactivation.

- Added an explicit migration command and generated tools/migrate.sd so operators can apply schema changes before switching a release; startup retains the idempotent migration check.

- Added SHA-256 fingerprints to reusable PostgreSQL migration ledgers. Applied SQL edits now fail closed; old ledger rows remain readable as explicitly unverified legacy records, and schema updates use new forward migrations.

- Added a localized Codekeep demand-history page linked from each kanban card. The page shows chronological events, actors, UTC timestamps, state changes, and notes, with system-scoped authorization.
- Added a generated-starter operator utility for explicit Entra tid/oid or generic OIDC iss/sub linking to a selected active local account, with no email-based linking during login.

- Added `seed-libs/web_auth_oidc_postgres_libpq` to share PostgreSQL-backed JWKS lookup, atomic refresh claims, unknown-kid refresh, and fail-closed expiry between Codekeep and generated starters.
- Added a framework-independent `seed-libs/web_template` consumer example showing escaped rendering of dynamic values from trusted template source; synchronized it into the SeedWeb vendor snapshot.
- Implemented the Codekeep pilot's first incremental policy change: moving a closed demand back to an active state requires a non-blank justification, recorded in history and surfaced in localized UI, API errors, and OpenAPI.
- Added a framework-independent `seed-libs/web_auth_postgres_libpq` consumer example covering migration, account creation, authentication, RBAC, revocable sessions, CSRF validation, and logout; synchronized it into the SeedWeb vendor snapshot.
- Fixed the Codekeep locale catalogs so English and pt-BR have matching unique keys, including the missing Portuguese no-access message.
- Replaced the generated starter's sequential listener with a bounded eight-worker pool; each worker owns its PostgreSQL connection and sets a 10-second statement timeout. Runtime load and shutdown checks remain open.
- Implemented the generated demand module with a dependency-ordered PostgreSQL migration, parameterized list/create operations, CSRF validation, and separate read/create permissions.
- Added a first-module tutorial and included it in generated projects.
- Added a draft Linux deployment, upgrade, backup, and restore guide to the project and generated starters.
- Fixed generated auth-server and bootstrap wrapper execute permissions.

- Fixed route matching so colon-prefixed request segments are treated as values rather than reparsed as route parameters.
- Updated the project generator to include and compile the named route/query validation example in new projects.
- Added overflow-safe positive signed 64-bit integer validation helpers for path and query parameters.
- Exposed duplicate-aware query parameter decoding through WebRequestContext, returning distinct found, absent, and invalid/duplicate states.
- Added named one-segment route parameters to web_framework, including context extraction, static-route precedence, and conflict rejection for equally specific patterns.
- WebModuleRegistry now revalidates route metadata and permission labels, rejects duplicate routes and menu entries, and confines navigation entries to their owning module's GET routes.

- Integrated WebRequestContext into the generated server request flow for request ID, resolved handler, status, and authenticated internal user identity.
- Added SIGINT/SIGTERM handling to the generated starter: it stops accepting requests and completes the current request within configured deadlines.
- Added configurable header/body limits and read/write deadlines to the generated starter; config validation and seed-libs/http enforce supported bounds.
- Refactored the generated starter into identity, operations, and demands application modules registered through WebModuleRegistry, including owned permissions, dependency validation, and permission-filtered navigation.
- Added optional OIDC authorization-code login to the generated starter using HTTPS discovery, PKCE, one-time database-backed state, JWKS and ID-token validation, and revocable SeedWeb sessions. OIDC identities must be pre-linked to active accounts; sign-in never matches by email or grants roles.
- Added an OIDC provider configuration template, generated-project wrapper support, and operator guidance for enabling OIDC and linking verified identity keys by mode.
- Fixed Codekeep vendoring of multiline libc FFI declarations so CRT extraction preserves complete declarations and generated crt.sd signatures.
- Added a bounded Codekeep worker pool (maximum eight concurrent requests), removed shared mutable PostgreSQL connection-error state, and wired SIGINT/SIGTERM to stop accepts and join active workers. The service compiles; runtime concurrency and shutdown verification remain on the release checklist.
- Extracted Codekeep OIDC configuration parsing and provider discovery into the reusable seed-libs/web_auth_oidc_config package; added it as an optional SeedWeb dependency.
- Migrated the project generator and scaffold build commands to Seed's compiled seeddeps and seed_project tools; generated projects now include the route and authorization example test.
- Added tools/new-project.sd to create a runnable localized starter, resolve and verify the vendored dependency snapshot, and compile its authenticated initial binary plus the first-account bootstrap utility. The server uses libpq .pgpass for database credentials and reads the initial password from stdin.

- Added a reusable JSON request-log formatter and integrated 256-bit request IDs, X-Request-ID response headers, and credential-free completion logs into the hello consumer, generated auth starter, and Codekeep.
- Integrated local login, PostgreSQL sessions, CSRF validation, and RBAC into the generated starter's default routes. Generated projects include strict identity configuration and bootstrap/server wrappers; database passwords stay in .pgpass and the initial user password is read from stdin.

- Added localized Codekeep system-membership assignment UI and session/CSRF-protected API. Assignments are system-scoped, audited, use internal profile IDs, and preserve at least one owner.
- Documented the current lock/vendor snapshot model and a proposed experimental-to-stable compatibility policy; approval is still pending.

- Packaged compact JWS helpers as seed-libs/jwt and added reusable RS256 OIDC ID-token verification in seed-libs/web_auth_oidc, with issuer/audience/nonce/time checks and bounded JWKS selection.
- Added reusable OIDC state/nonce/PKCE S256 generation and HTTPS authorization URL construction; applications still persist and consume callback state atomically.
- Added HTTPS provider discovery, JWKS retrieval, and PKCE code exchange; discovery redirects stay same-origin and token endpoint redirects are rejected.

- Added migration 3 and reusable provider-neutral external identity link/lookup APIs in `seed-libs/web_auth_postgres` and `web_auth_postgres_libpq`; caller verification is required and links do not provision accounts or grant roles.

- Added bounded safe JSON validation/parsing and strict Bearer header extraction in reusable `seed-libs/json` and `seed-libs/web_auth` packages.
- Added a reusable request context, validated HTTP response builder, and ordered named middleware chain with rejection short-circuiting in `seed-libs/web_framework`.
- Updated the hello server to use the middleware and handler composition API.
- Fixed SeedWeb package naming and invalid reusable-library manifests so `seeddeps resolve`, install, and verify work from the project.

### Added

- `seed-libs/web_template` provides escaped HTML interpolation by default; the auth login form uses it for the CSRF field.
- `seed-libs/web_modules_postgres` registers module-owned PostgreSQL migrations and applies them in dependency order through the transactional version ledger.
- Auth example applies persistent per-source login throttling, supports a configured trusted IPv4 reverse proxy, and exposes liveness/readiness health endpoints.
- Codekeep now has initial identity, systems-catalog, and demands data modules using dependency-ordered migrations, resource-scoped authorization, and transactional new-system requests.

- Vendor the reusable web_auth_postgres package from seed-libs, with user authentication, revocable hashed sessions, CSRF checks, RBAC persistence, and idempotent schema creation.

- Reusable `seed-libs/web_framework` package with method, path, handler key, and permission metadata.
- Linux `seed-libs/password` and `seed-libs/web_auth` packages for Argon2id passwords, opaque session/CSRF tokens, token digests, and cookie values.
- Exact route lookup and query-aware path extraction.
- Route resolution that distinguishes not-found from forbidden requests.
- Fail-closed authorization, dependency-ordered module activation, and quality-aware locale selection through `seed-libs/i18n`.
- HTTP hello consumer example using `seed-libs/web_framework`, `seed-libs/http`, `seed-libs/net`, and `seed-libs/i18n`.
- Vendor helper that records source repository revisions, package digests, and upstream licenses.

### Updated

- README now distinguishes implemented APIs from planned framework capabilities.
- Roadmap reflects the first runnable HTTP slice.

### Added

- Added module-owned permission and navigation registration to `seed-libs/web_framework`; navigation entries must match registered routes and their permission metadata.
- Extended the module registry with stable menu ordering by configured position, preserving registration order for ties.
- Codekeep browser pilot now supports role-aware demand creation and state transitions on its CSRF-protected kanban page.

- Added `WebModuleRegistry` to compose the module graph, permission ownership, routes, and navigation; validation returns dependency startup order for migrations and application startup.

- Codekeep now uses `WebModuleRegistry` for startup validation, named route dispatch, migration ordering, and permission-filtered module navigation.

- Added the Codekeep browser flow for atomic new-system proposals. The app checks the source system's `system.propose` role in the same transaction that creates the catalog entry and initial demand.

- Centralized current Codekeep browser copy and validation messages in pt-BR and English catalogs consumed through `seed-libs/i18n`.

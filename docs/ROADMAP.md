# Roadmap

The roadmap is provisional. PRD.md defines product goals; mark work complete only
after implementation and verification. Open approvals, external audit, and
external validation gates are registered in `docs/APPROVALS.md`.

## Foundation — in progress

- [x] Draft PRD from the initial Codekeep description.
- [x] Set Linux x86-64 as the initial target.
- [x] Set seed-libs as the first home for reusable capabilities.
- [x] Select demand management as the first business module.
- [x] Decide that creating a system demand also creates its catalog entry.
- [x] Record local authentication and optional external identity adapters.
- [x] Implement exact route registration, lookup, and permission enforcement in `seed-libs/web_framework`.
- [x] Add named one-segment route parameters, context extraction, static-route precedence, and equal-specificity conflict rejection in `seed-libs/web_framework`.
- [x] Expose duplicate-aware query parameter decoding through the request context using the existing HTTP parser.
- [x] Reject malformed percent escapes in security-sensitive query and form decoding; share one strict parser and case-insensitive media-type comparison across SeedWeb and Codekeep.
- [x] Add overflow-safe positive 64-bit integer validation for named path and unique query parameters.
- [x] Implement request path extraction and module dependency validation in `seed-libs/web_framework`.
- [x] Compose the seed-libs package with `seed-libs/http` in a runnable consumer example.
- [x] Add an independent framework-package example for route registration, parameter capture, permission denial, and named handler dispatch.
- [x] Add an experimental one-command project scaffold that vendors the current snapshot, resolves/verifies dependencies, and compiles a localized starter.
- [x] Include and compile the named route/query validation example in every generated starter.
- [x] Apply generated business-module migrations in validated dependency order and provide a persisted demand list/create example with session, CSRF, and RBAC checks.
- [x] Add a bounded eight-worker generated-starter pool with one PostgreSQL connection per request and a per-statement timeout; runtime load and shutdown verification remain open.
- [x] Use the local-auth server as the generated project's default, with PostgreSQL sessions, CSRF, and RBAC; use libpq .pgpass for database credentials and stdin for the bootstrap user's password.
- [x] Include a representative route and authorization test example in each generated project.
- [x] Generate a strict local identity configuration and bootstrap/server wrappers with each starter.
- [x] Integrate local login, PostgreSQL sessions, CSRF validation, and RBAC into the generated starter's default routes.
- [x] Compose the generated starter routes through WebModuleRegistry with application-owned identity, operations, and demands modules, permission ownership, dependencies, and filtered navigation.
- [x] Integrate WebRequestContext into generated request handling for request IDs, authenticated identity, resolved handlers, and route status.
- [x] Expose configurable HTTP header/body limits and read/write timeouts in generated projects, bounded by the compiled HTTP library maxima.
- [x] Add signal-driven graceful shutdown to the generated starter; runtime shutdown verification remains on the release checklist.
- [x] Add optional OIDC login and provider configuration to the generated starter; accept only pre-linked Entra tid/oid or generic iss/sub identities, without email matching.
- [x] Add a generated-starter operator CLI to link a trusted Entra tid/oid or generic OIDC iss/sub tuple to an explicitly selected active local account; keep login free of email-based linking.
- [x] Add tests for route validation, query strings, authorization, and modules.
- [x] Record the current package snapshot model and draft experimental/stable compatibility stages in docs/VERSIONING.md.
- [x] Document current library consumption through workspace path dependencies and reproducible vendored snapshots.
- [ ] Approve the public packaging/versioning and compatibility policy.
- [x] Implement reusable local-auth, PostgreSQL session/RBAC, i18n, and framework packages in seed-libs; vendor the packages into SeedWeb.
- [x] Add an independent `web_auth` consumer example for token digests, secure cookies, Bearer parsing, and CSRF token generation.
- [x] Add reusable PostgreSQL auth APIs to activate/deactivate accounts transactionally and revoke sessions; serialize new session creation against status changes.
- [x] Verify account status changes revoke sessions and serialize against
      concurrent session creation with PostgreSQL (`tools/pg-concurrency-check.sd`:
      300 toggles and 300 creation attempts in parallel processes; `created=27
      denied=273`, `active_sessions=0` after final deactivation, `total=27`,
      no unexpected errors; evidence `build/pg-concurrency-latest.txt`).
- [x] Include a framework-independent authentication-library consumer example in `seed-libs/web_auth_postgres_libpq` and the SeedWeb vendor snapshot; statically compile both copies.
- [x] Add versioned, provider-neutral external identity links in reusable PostgreSQL auth adapters; map only verified provider/issuer/subject tuples to existing active accounts.
- [x] Package reusable compact JWT verification as seed-libs/jwt and add RS256 OIDC ID-token validation in seed-libs/web_auth_oidc.
- [x] Add OIDC login transaction values, state-hash validation, PKCE S256 challenge generation, and HTTPS authorization URL construction to seed-libs/web_auth_oidc.
- [x] Add an independent OIDC library consumer example for transaction creation and authorization URL construction.

## Framework gap-closure plan (2026-12)

This plan closes the limitations identified in the framework review. Each
phase is gated by automated tests and the local lab gates; a phase does not
advance while its metrics regress. Non-goals: an ActiveRecord-style ORM, a
universal admin replacement, a third-party plugin/SPA ecosystem, and
LDAP/SAML/generic OAuth adapters without a concrete customer requirement.

### Phase 0 — Trustworthy baseline (blocking)

- [x] Adopt the MIT License for SeedWeb (`LICENSE`, README, and docs).
- [ ] Approve the compatibility stages in `docs/VERSIONING.md` and replace
      manual vendor snapshots with reproducible package resolution/lock/digest.
- [x] Add a Podman test harness for PostgreSQL and MySQL/MariaDB (disposable
      rootless containers, isolated ports, health checks, guaranteed cleanup)
      plus local SQLite; run the driver and `persist` contract suites on all
      three backends (`tools/db-integration.sd all` green).
- [x] Add a reproducible framework load harness (`tools/load-test.sd` with
      the Seed client `tools/load_client.sd`): p95 latency, RSS, error rate,
      slow clients, excess concurrency, and graceful SIGTERM shutdown with an
      in-flight request. Last run: 3200/3200 ok, p95 11 ms, peak RSS 17 MiB,
      in-flight request answered 200 during shutdown, clean exit. It also
      found and fixed a real shutdown bug (the accept stop code is `Err(-1)`,
      not the raw `-1000001` sentinel) in the auth server and Codekeep.
- [x] Validate backup and restore against disposable PostgreSQL, MySQL/MariaDB,
      and SQLite instances (`tools/db-backup-drill.sd all` green: dump, restore,
      exact-content verification, and tamper detection for PostgreSQL and
      SQLite). Migration apply/reapply/tamper is covered by the `persist`
      contract suite.
- [x] Validate the generated deployment path end to end
      (`tools/deploy-validation.sd` green): a clean `new-project.sd` project
      ran `tools/build.sd`, `tools/migrate.sd` (11 tables), and
      `tools/auth-bootstrap.sd` against disposable Podman PostgreSQL, served
      `/health/live`, `/health/ready`, and `/login` as 200 through
      `tools/auth-server.sd`, shut down cleanly on SIGTERM, backed up with
      `pg_dump`, restored into a recovery database preserving the account and
      6-entry migration ledger, and restarted against the restored database
      with all three routes 200 and another clean shutdown.
- [x] Add PostgreSQL-backed integration tests for account status/session
      revocation and OIDC/JWKS expiry, unknown-kid refresh, replay refusal, and
      fail-closed behavior: `tools/db-integration.sd all` runs the OIDC e2e
      across SQLite/MySQL/PostgreSQL, `tools/pg-concurrency-check.sd` verifies
      deactivation/session races, and `tools/pg-jwks-concurrency-check.sd`
      races 8 workers per claim wave against PostgreSQL plus the rotating-key
      fixture: fresh claim winners=1, cooldown=0, post-cooldown=1,
      recooldown=0; rotated-kid calls fail closed 8/8 inside the cooldown; one
      winner refreshes and stores key2 after the cooldown while 7 stale callers
      stay fail-closed; an expired cache with the provider down returns 0.
      Evidence `build/jwks-concurrency-latest.txt`.

### Phase 1 — Development core

- [x] Validate dispatch completeness with
      `web_framework_dispatch_complete` / `web_framework_routes_dispatch_complete`:
      every registered handler must have a dispatch case and dispatch entries
      must be non-empty and unique, checked at startup (used by the hello
      example). Code-generated dispatch tables remain future work.
- [x] Add JSON/form body parsing helpers with explicit limits
      (`web_framework_request_form_parameter`, `web_framework_json_field_*`),
      structured validation errors (`web_framework_validation_errors_json`
      with required/positive-integer/max-length accumulator validators).
- [x] Add bounded multipart field extraction
      (`web_framework_multipart_field`, duplicate names fail closed).
- [x] Extend `seed-libs/web_template` with `{{#if}}/{{else}}`,
      `{{#each}}` over indexed context entries, and `{{> partial}}` includes
      via `web_template_render_with_partials`, keeping default HTML escaping
      and rejecting missing/ambiguous context. Layout inheritance beyond
      includes remains future work.
- [x] Add a framework test harness: `web_framework_middleware_run` executes the
      standard request-id/locale/route-authorization pipeline (unknown stages
      fail closed) and `web_framework_test_context` builds a resolved request
      context for tests without a socket.
- [x] Rewrite the hello example to render through `web_template` and check
      dispatch completeness at startup, without manual HTML concatenation.
- [x] Add a CRUD module example (`examples/crud/module.sd`) using
      validation and templates with route/permission/input test coverage
      (`tests/crud_example_test.sd`), migrating and querying through the
      neutral persist contract.

### Phase 2 — Data productivity and multi-database support

- [x] Define a neutral persistence contract in `seed-libs/persist`
      (`DbHandle` + caller-owned socket, `db_exec`/`db_query`/`db_run`
      dispatch, `?` placeholders rewritten to `$1..$n` on PostgreSQL,
      transactions, SHA-256 migration ledger) with adapters for PostgreSQL,
      MySQL/MariaDB, and SQLite; PostgreSQL remains the primary target.
      Connection pooling and a repository/query-builder layer remain open.
- [x] Add bounded connection pooling and per-statement deadlines to the
      neutral contract (`DbPool` leases with capacity/rejection counters,
      `db_pool_run`, `db_pool_run_timeout`, `db_statement_timeout`), verified
      on SQLite, MySQL, and PostgreSQL by the contract suite. The pool cannot
      cache idle sockets until the language can move a file handle out of a
      resource or list; SQLite WAL/`busy_timeout` single-writer semantics are
      documented.
- [x] Add server-side prepared statements to MySQL (`mysql_run_prepared`:
      COM_STMT_PREPARE/EXECUTE/CLOSE with binary parameters for integer, text,
      blob, and NULL values; falls back to the text protocol for result-set or
      float-parameter statements) and expose the native prepared path as
      `db_run_prepared` in the persist contract. Driver tests cover quoted
      text, blob, NULL, negative integers, fallback SELECT, and errors; the
      contract passes live on SQLite, MySQL, and PostgreSQL through
      `tools/db-integration.sd all`.
- [ ] Close the MySQL TLS gap. TLS is currently
      blocked by the language subset: a TLS session is `bytes` state that must
      outlive each call, but bytes can only be passed by `ref` from a local
      variable and bytes ref parameters/fields cannot be reassigned, so the
      session cannot be threaded through the packet layer (documented in
      `seed-libs/mysql/src/mysql.sd`). A viable path is one function that owns
      the session locally for the whole exchange; server-side prepared
      statements remain expressible and are the next piece.
- [x] Port the local-user, session, and CSRF consumers to the neutral
      contract (`seed-libs/web_auth/src/web_auth_persist.sd`: portable schema,
      versioned migration, Argon2id user creation, case-insensitive login,
      locked session creation, lookup/revocation/cleanup) while keeping the
      PostgreSQL adapters. The suite passes live on SQLite, MySQL, and
      PostgreSQL through `tools/db-integration.sd all`.
- [x] Port the RBAC (roles, grants, assignments, permission resolution) and
      OIDC state/JWKS cache consumers to the neutral adapters
      (`web_auth_persist`: portable upserts per backend, one-time state
      consumption, cooldown-bounded JWKS refresh claims with superseded-claim
      rejection), verified live on SQLite, MySQL, and PostgreSQL.
- [x] Port the module migration consumer to the neutral adapter
      (`web_modules_persist`: sequential registration validation, dependency
      order, tamper rejection through the shared fingerprint ledger) while
      preserving the PostgreSQL adapters; suite passes live on SQLite, MySQL,
      and PostgreSQL.
- [x] Add lightweight repository helpers over parameterized SQL
      (`db_row_int`/`db_row_text`/`db_row_text_nullable` row mapping,
      `db_page_offset`/`db_paginate_sql`/`db_query_page` pagination) while
      keeping SHA-256 migration fingerprints across backends. Filter builders,
      composed-transaction helpers, and connection pooling remain open.
- [x] Add a CRUD module scaffold (`tools/scaffold-module.sd <name>`)
      generating migration, repository, validation, routes, permissions,
      navigation, template rendering, and a test; the generated `notes`
      example compiles and its test passes (SQLite contract; PostgreSQL/MySQL
      go through the same `persist` calls verified by the contract suite).
      It refuses invalid names and existing files.
- [x] Re-run the reproducible development-time measurements on the current
      tree after the scaffold/template/dispatch work and record them in
      `seed-bench/devtime/results/RERUN-2026-12-16.md` and
      `seed-lang/docs/BENCHMARKS.md`: all four implementations pass 22/22 and
      perf (C 7 ms, Go 13 ms, Rust 12 ms, Seed 234 ms), with current
      cold/warm builds and acceptance timings; `seed_devtime.sd` was brought up
      to the current `process.sd` API. The 2026-12-05 wall-clock comparison is
      unchanged because a new wall-time record requires fresh isolated
      executor sessions per language under `PROTOCOL.md`.
- [ ] Run fresh isolated executor sessions for a new wall-clock development-time
      comparison (external protocol step; n=1 per language, same prompt).
      Rerun executed 2026-12-16 with four fresh isolated sessions (all 22/22 +
      perf; Rust 1m33s, C 1m27s, Go 1m36s, Seed 2m24s; record
      `seed-bench/devtime/results/2026-12-16/COMPARISON.md`, artifacts
      `seed-bench/devtime/runs/2026-12-16/`). After the SeedWeb-required
      guidance revision, Seed was re-run alone in a fresh isolated session on
      the same host: 4m15s (255,5 s), 22/22, perf 88 ms, cold/warm 244/240 ms,
      using `web_framework_parse_positive_integer` from
      `seed_web/web_framework/src/web_framework.sd`; record
      `seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB.md`, artifacts
      `seed-bench/devtime/runs/2026-12-16-seedweb/`. With the SeedWeb skill
      `seed_web.md` (`spec/seed_web.md`) required in the session, another fresh
      Seed run delivered 22/22 + perf in 1m35s (94,9 s), 62,8% faster than
      4m15s and within the same-host Rust/C/Go cluster (1m27s–1m36s): record
      `seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB-SKILL.md`, artifacts
      `seed-bench/devtime/runs/2026-12-16-seedweb-skill/`. Benchmark-operator
      acceptance (A8 in `docs/APPROVALS.md`) remains open.

### Phase 3 — Runtime and reverse-proxy compatibility

- [x] Version reference configurations for usher, nginx, Apache httpd, and
      Caddy under `proxy/` (TLS termination to loopback HTTP/1.1, overwritten
      forwarding headers) and add an automated smoke suite
      (`tools/proxy-smoke.sd all` green): home page and guest RBAC denial
      verified through all four proxies.
- [x] Add the full proxy scenario suite (`tools/proxy-suite.sd` with
      `tools/proxy_probe.sd`): health live/ready, login/CSRF flow (Secure
      cookie, wrong CSRF 403, valid login 303 to `/demandas`, logout clears
      session), oversized header/body limits (64 KiB body limit in usher,
      nginx, Apache, and Caddy configs), reload while an in-flight request has
      partial headers (200 response, proxy keeps serving), and TLS load through
      all four proxies. Last matrix: 400/400 ok, bad=0, err=0, p95 8-9 ms,
      app peak RSS 27-28 MiB, user 14 MiB in `build/proxy-matrix-latest.txt`.
      The suite fixed Apache forwarding (`ProxyAddHeaders Off` plus a single
      overwritten loopback `X-Forwarded-For`) and isolated Caddy's admin
      listener to port 2021. IPv6 client login via `::1` and backend-down/recovery
      scenarios now run for all four proxies (usher via an IPv6 `::1` listener;
      nginx/Apache via IPv6 loopback listeners; Caddy already dual-stack):
      IPv6 CSRF login returns 303, a dead backend returns 502/503/502/502 and
      recovery after reload returns 200. The 2026-12-16 matrix passes 400/400
      per proxy with 0 errors and p95 8 ms.
- [x] Fix shared forwarding-host/scheme/CSRF/redirect behavior found by the
      proxy suite in framework/library code rather than per-proxy workarounds:
      review confirmed login/logout/CSRF and relative same-origin redirects are
      shared auth-server/framework behavior; the proxy suite now also sends
      spoofed `X-Forwarded-Host`/`X-Forwarded-Proto` on login and requires a
      relative `Location: /` plus a `Secure` session cookie on all four
      proxies. Full matrix re-run 400/400 ok each proxy, 0 errors, p95 9-11 ms,
      backend-down 502/503/502/502 recovery 200, chain login 303; evidence
      `build/proxy-matrix-latest.txt`. No application-side per-proxy workaround
      remains (reference configs only overwrite forwarding headers).
- [x] Add explicit trusted-proxy peer configuration and multi-proxy chain
      handling (`TRUSTED_PROXIES` comma-separated canonical IPv4/IPv6 list, max
      8, duplicate/empty/invalid refusal; legacy `TRUSTED_PROXY_IPV4` remains a
      single-peer fallback; generator/example/wrapper updated). The auth server
      trusts forwarding headers only from a listed direct peer and walks
      `X-Forwarded-For` right-to-left stripping listed trusted hops to the first
      canonical IPv4/IPv6 client (single-hop loopback stays accepted). Suite
      adds an edge nginx TLS (`::1` client) -> inner nginx (`proxy_bind`,
      appending XFF) -> app chain with `TRUSTED_PROXIES=127.0.0.1,127.0.0.2`:
      IPv6 CSRF login returns 303 and the full matrix still passes 400/400 per
      proxy with 0 errors and p95 8-9 ms. The app also has an optional direct
      listener modes (`HTTP_LISTEN_IPV6=false` IPv4 loopback only, `true`
      IPv6 loopback only, `dual` both `127.0.0.1` and `::1` in one process
      through a dual-listener poll/accept helper); `tools/ipv6-listener-check.sd`
      verifies IPv6-only bind `[::1]` with trusted peer `::1` (no XFF 503,
      forwarded client 303, home 200, IPv4 closed) and dual mode binding
      `127.0.0.1` + `[::1]` with signed-in IPv4 303/200 and IPv6 303/200;
      evidence `build/ipv6-listener-latest.txt`.
- [x] Harden runtime HTTP behavior: framework streaming API
      (`web_framework_response_stream_head`, `web_framework_stream_write` with
      64 KiB chunk / total-limit / timeout checks, `web_framework_stream_end`)
      and authenticated `/demandas/export` chunked CSV stream; configurable
      limits/timeouts verified by `tools/http-hardening-check.sd` with
      non-default 4096-byte header, 2048-byte body, 600 ms read and 5000 ms
      write limits (invalid limits refused; oversized header/body 400; slow
      client closed at 600 ms; streamed 1,505,505 bytes / 301 lines with
      `Transfer-Encoding: chunked`, no `Content-Length`, live_after=200).
      Evidence `build/http-hardening-latest.txt`; deploy and proxy matrix
      revalidated after the change.
- [x] Add secure default response headers
      (`web_framework_response_security_headers`: nosniff, frame denial,
      referrer policy, conservative CSP, HSTS only on secure deployments) and
      use them in the hello example. Keep the application loopback-only behind
      the proxy.
- [x] Emit deployment configurations for all four proxies from the project
      generator (`deploy/proxy/{usher.conf,nginx.conf,httpd.conf,Caddyfile}` plus
      a README), with usher as reference and nginx/Apache/Caddy interchangeable.
      Verified end to end: a generated project (`demo_app`) ran against
      PostgreSQL, migrated, served `/login` and `/health/live` as 200 through
      usher, nginx, Apache httpd, and Caddy on TLS. Fixing the generator also
      aligned its stale package list with the consolidated seed-libs layout and
      raised seed-lang's per-dependency payload cap (256 KiB -> 1 MiB), which
      had refused every project depending on seed-libs/http (~416 KiB).
- [x] Run the load suite through the proxy matrix and record p95, RSS, and
      error rates (`tools/proxy-suite.sd all`, `build/proxy-matrix-latest.txt`:
      all four proxies 400/400 ok, 0 bad/err, p95 8-9 ms, app peak RSS
      27-28 MiB). Defer WebSocket support unless a concrete business case
      requires it.

### Phase 4 — Identity and product completeness

- [ ] Approve or revise ADR-0012 and ADR-0013, then implement localized,
      CSRF-protected account administration with audit history and
      last-administrator protection.
- [x] Verify OIDC/SSO through the real HTTP auth server behind usher, nginx,
      Apache httpd, and Caddy using the local HTTPS fixture
      (`tools/oidc-proxy-check.sd` + fixture `/authorize`): per proxy OIDC
      start 302 -> provider authorize 302 -> callback via proxy 303 with
      Secure session cookie -> signed-in home 200 (logout form) -> replayed
      callback state 400; evidence `build/oidc-proxy-latest.txt`. The fixture
      path uses PKCE/state/nonce, local CA trust via `SSL_CERT_FILE`, and
      linked `issuer_subject` account session issuance.
- [x] Verify OIDC end to end against a disposable local HTTPS provider
      fixture and SQLite, MySQL/MariaDB, and PostgreSQL
      (`tools/oidc_fixture.sd` + `web_auth_oidc/tests/oidc_persist_e2e_test.sd`
      via `tools/db-integration.sd all`): discovery over a local CA, PKCE code
      exchange, one-time state replay refusal, unlinked-identity denial,
      linked-account session issuance, and JWKS unknown-kid cooldown, refresh,
      and expiry with key rotation. All three backends pass.
- [x] Add session rotation and sliding expiry to the neutral adapter
      (`web_auth_persist_session_rotate`: transactional revoke-old + issue-new
      session/CSRF token, single-winner under concurrent use;
      `web_auth_persist_session_slide`: extends expiry to now + ttl without
      shortening and never revives revoked/expired/inactive sessions). Covered
      live on SQLite, MySQL, and PostgreSQL. Status-change revocation and the
      neutral account-activation consumer remain open.
- [x] Add the neutral account status-change consumer
      (`web_auth_persist_user_set_active`: transactional activation and
      deactivation revoking sessions, repeated deactivation handled, missing
      account rejected), verified live on SQLite, MySQL, and PostgreSQL; keep
      LDAP/SAML/generic OAuth deferred until demanded.

### Phase 5 — Maturity and ecosystem

- [x] Publish versioned package resolution/verification and migration guides
      for compatible releases: `tools/publish-bundle.sd` produces an immutable
      (by default) `seedweb-<version>.tar.gz` with `packages/` for all 24
      dependency packages, `index.json` (name/version/digest), `checksums.sha256`,
      docs (`PUBLISHING.md`, `MIGRATION.md`, `BENCHMARKS.md`, `CHANGELOG.md`),
      and benchmark evidence. It verifies archive/file checksums, builds a clean
      consumer project via `seed_project pkg resolve/install/verify/check/build`
      and runs it, then requires `pkg verify` to reject a tampered package file.
      Current experimental bundle `seedweb-0.1.0` (24 packages, sha256
      `f981f237...4fbb4`) validated with `build/publish-latest.txt`. Public
      registry upload and stable policy approval remain release-gate work.
- [x] Publish framework benchmarks (devtime, load, latency) with the database
      and proxy matrices as lab regression evidence: `docs/BENCHMARKS.md` is the
      registry (devtime reproducible rerun, direct load, proxy matrix, database
      contract/OIDC/backup matrix, PostgreSQL concurrency check, deploy
      validation) and `benchmarks.json` + raw `evidence/` are included in the
      published bundle. Wall-clock devtime rerun (2026-12-16) is recorded
      above; benchmark-operator acceptance remains pending.
- [ ] Complete an external security audit and release gates before 0.2, 0.5,
      and 1.0 tags on clean trees with MIT license, changelog, and release
      notes.

## Next — build the Codekeep pilot

- [x] Add reusable module migration registration and startup application in dependency order through seed-libs/web_modules_postgres; verify with dependent PostgreSQL schemas.
- [x] Add a standalone libpq module-migration consumer example with foreign-key dependencies.
- [x] Fingerprint newly applied SQL migrations in both reusable PostgreSQL drivers; refuse edits under applied versions and upgrade older ledgers while preserving their legacy rows.
- [x] Verify checksum mismatch rejection, old-ledger upgrades, and migration rollback against a disposable PostgreSQL instance (`tools/pg-migrations-check.sd`, `seed-libs/postgres/tests/migrations_live_test.sd`): both the wire `pg_migrations_apply` and libpq `pgf_migrations_apply` drivers upgrade an old ledger without the checksum column in place, preserve legacy rows with empty checksums and continue with the next migration; modified applied SQL is refused with the checksum mismatch error on both; a failing statement rolls back DDL and its ledger row (to_regclass NULL, 0 ledger rows) and corrected retries apply on both. Evidence `build/pg-migrations-latest.txt`.
- [x] Add WebModuleRegistry to seed-libs/web_framework for dependency graph, module-owned permissions, routes, and navigation; startup validation rechecks route metadata, permission labels and ownership, rejects duplicates, and produces dependency order; sort menu entries and filter them by user grants.
- [x] Integrate the registry into Codekeep startup, route dispatch, module-owned route declarations, migration ordering, and permission-filtered page navigation.
- [x] Add reusable HTML template interpolation with escaping by default in seed-libs/web_template.
- [x] Include a framework-independent `web_template` consumer example in seed-libs and the SeedWeb vendor snapshot; statically compile both copies.
- [x] Add request/response and named-handler composition that fits Seed's function model; verify via unit tests and the live hello HTTP example.
- [x] Add reusable Argon2id password, token, cookie, and CSRF-token helpers in `seed-libs/password` and `seed-libs/web_auth`.
- [x] Implement reusable PostgreSQL user, revocable session, and RBAC persistence in seed-libs/web_auth_postgres; keep OIDC/Entra ID optional.
- [x] Demonstrate login/logout, cookie parsing, per-request session enforcement, CSRF validation, and RBAC in examples/auth_server.
- [x] Add persistent per-source login throttling and trusted-proxy IPv4 handling.
- [x] Add public liveness and PostgreSQL readiness endpoints with failure-state integration coverage.
- [x] Extract an ordered named middleware API with request-scoped context and rejection short-circuiting; authentication, CSRF, authorization, and response behavior remain app-owned middleware functions.
- [x] Integrate `Accept-Language` selection and JSON message lookup from `seed-libs/i18n`.
- [x] Define paired `pt-BR`/`en` Codekeep catalogs for current browser flows and resolve messages through `seed-libs/i18n` using `Accept-Language`.
- [x] Propose account locale precedence (supported account preference, Accept-Language, application fallback) and add reusable i18n/framework APIs plus an independent library example.
- [x] Add per-account locale preference persistence and a localized settings page using the proposed precedence: account preference, Accept-Language, then pt-BR.
- [ ] Confirm the locale-precedence proposal as a product decision.
- [x] Ensure the Codekeep pt-BR and English catalogs have the same unique keys and cover all messages used by current browser flows.
- [ ] Translate future account-administration and approval workflows as those features are implemented.
- [x] Implement the Codekeep initial PostgreSQL data slice: internal identity mapping, systems catalog, per-system roles, demands, atomic new-system intake, and audit history.
- [x] Implement the PRD example change in the Codekeep pilot: reopening a closed demand requires a justification; wire the domain rule through the localized UI, agent API, and OpenAPI contract.
- [x] Validate response header names and values before serialization; support multiple Set-Cookie fields while rejecting other duplicate application headers.
- [x] Add a Codekeep loopback HTTP service with liveness/readiness and scoped system-proposal, demand-create, paginated-list, and state-transition routes; the proposal atomically creates the catalog item and first demand; verify malformed JSON, duplicate query/header rejection, database outage, audit history, and persistence in isolated PostgreSQL integration.
- [x] Add a transactional, one-time Codekeep CLI bootstrap for the first owner, catalog system, and separately scoped agent tokens; verify empty-database creation, refusal to initialize a populated database, and token usability through the HTTP integration.
- [x] Add system-scoped agent-token administration: paginated metadata listing, one-time credential creation, and revocation; verify permission isolation, cross-system rejection, and revoked-token denial in HTTP integration.
- [x] Add a session-protected Codekeep kanban board across the signed-in user’s catalog systems, with localized status labels, role-aware demand-create/state-transition forms, atomic new-system proposals that add the catalog record, and a per-demand chronological audit-history page protected by system-scoped access checks. Validate CSRF, resource RBAC, and stale-state rejection through HTTP/PostgreSQL integration.
- [ ] Complete the remaining Codekeep product work: account administration, approval policy, and production schema evolution; keep authorization changes gated by approved ADR-0012 and ADR-0013.
- [x] Extract strict provider configuration loading and HTTPS discovery into reusable seed-libs/web_auth_oidc_config; Codekeep consumes the package and SeedWeb vendors it as an optional dependency.
- [x] Add an independent configuration-library consumer example for disabled and enabled OIDC modes.
- [x] Add configured HTTPS discovery/JWKS fetch and PKCE authorization-code exchange in web_auth_oidc; reject token-endpoint redirects.
- [x] Add reusable PostgreSQL storage for OIDC login transactions in both PostgreSQL adapters, hashing state at consumption and atomically accepting it once.
- [x] Wire the Codekeep OIDC callback to durable state consumption and verified profile provisioning, keyed by Entra tid/oid or generic OIDC iss/sub.
- [x] Provision a Codekeep profile on first verified OIDC login without linking by email or granting roles.
- [x] Add Codekeep system-membership assignment through a localized UI and session/CSRF-protected API; enforce system-scoped management, audit changes, and preserve at least one owner.
- [ ] Add account administration after the product owner approves or revises ADR-0012; keep the global grant separate from system roles and localize the workflow.
- [x] Add reusable OIDC/PostgreSQL JWKS cache orchestration in seed-libs with a 15-minute TTL, a 60-second atomic refresh cooldown, unknown-kid refresh, and fail-closed expiry; compile both Codekeep and generated-starter integrations.
- [x] Verify JWKS expiry, unknown-kid refresh cooldown, concurrent refresh claims, and fail-closed behavior against PostgreSQL and a rotating-key OIDC fixture (`tools/oidc_fixture.sd` key rotation + `tools/pg-jwks-concurrency-check.sd`): fresh/cooldown/post-cooldown waves elect 1/0/1/0 winners; 8 concurrent rotated-kid calls fail closed inside the cooldown; one winner refreshes and stores key2 after the cooldown while 7 stale calls stay fail-closed; expired cache with provider unreachable returns rc=0. Evidence `build/jwks-concurrency-latest.txt`.
- [ ] Confirm Entra ID/OIDC configuration with the customer's IT team.
- [x] Set explicit Codekeep parser and socket limits: 16 KiB headers, 64 KiB body, 5-second read deadline, and 30-second write deadline.
- [x] Wire SIGINT/SIGTERM into Codekeep and wait for active bounded-pool workers before exit; compile the service with a maximum of eight workers.
- [x] Integrate request IDs and structured completion logs into Codekeep through the shared web_framework formatter.
- [x] Add cryptographic request IDs, X-Request-ID responses, and JSON request-completion logs to the hello consumer, generated auth starter, and Codekeep through the reusable formatter.
- [x] Exercise generated-starter OIDC against a disposable local HTTPS provider
      fixture and PostgreSQL behind its generated nginx proxy config
      (`tools/generated-oidc-check.sd`): fresh `new-project.sd` project run
      through generated migrate/bootstrap/link-identity wrappers and
      `tools/auth-server.sd`; linked account gave start 302 -> authorize 302 ->
      callback 303 with a Secure session cookie -> signed-in home 200 (logout
      form), replayed state gave 400, and unlinked identity callback gave 403
      with denial body, no session cookie, and guest home 200. Evidence
      `build/generated-oidc-latest.txt`.
- [x] Draft the Linux deployment, upgrade, backup, and restore guide for the generated starter; runtime and recovery validation remain open.
- [x] Add a generated-starter migrate command and wrapper for pre-deployment schema application; keep startup migration checks idempotent.
- [x] Add a first-module tutorial covering registry ownership, migrations, route dispatch, and authorization.
- [x] Validate local install upgrade and the LLM-assisted change workflow in a generated project (`tools/upgrade-llm-check.sd`): release 1 built, migrated, bootstrapped, created demand data, stopped, and backed up (`pg_dump` non-empty); release 2 added a documented forward migration (`demand-priority`) and summary route, ran the LLM_WORKFLOW review steps (CODEMAP/LLM_WORKFLOW present; diff limited to `src/main.sd` and `src/modules/demands.sd`; no secrets/binaries/vendored edits), `tools/build.sd` package verify/check/build, and `seed_web_test.sd` `--check`/compile/run; explicit `tools/migrate.sd` preserved the version 1 checksum, added version 2 checksummed row and `priority` column with default 0, kept users=1/demands=1; `current` symlink switched to release 2, health both 200, the release 1 session cookie kept working (200), pre-upgrade demand remained listed, guest summary returned 401, signed-in summary returned `{"count":1}` before and `{"count":2}` after a new post-upgrade demand write, and SIGTERM shutdown was clean; acceptance remains a human diff review. Evidence `build/upgrade-llm-latest.txt`.
- [x] Verify graceful shutdown and bounded concurrency locally at runtime: `tools/load-test.sd` 3200/3200 ok, p95 13 ms, peak RSS 13 MiB, slow-client fast request 200, excess-concurrency answered, SIGTERM in-flight request 200 with clean exit (`build/load-latest.txt`); `tools/deploy-validation.sd` build/migrate/bootstrap/health/login/clean shutdown/backup-restore/restart all green (`build/deploy-validation-latest.txt`); `tools/pg-concurrency-check.sd` account status/session race green (`build/pg-concurrency-latest.txt`).
- [ ] Validate production-scale load and target-environment operations (production hardware/proxy/DNS/TLS, systemd confinement, target-distribution install/upgrade, backup retention, restore timing, rollback plan) with the deployment/infrastructure owner; tracked as gate A9 in `docs/APPROVALS.md`.

## Later — production and enterprise evolution

Prioritize audit export, managed identity provisioning, compatibility guarantees,
operational support, replicas, and multi-organization hosting as customer needs
and isolation requirements become clear. Add LDAP/Active Directory, SAML, and a
generic OAuth 2.0 delegated API client only when a customer use case requires them;
the current optional OIDC adapter covers sign-in through OAuth 2.0 authorization
code and PKCE.

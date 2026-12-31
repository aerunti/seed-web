# Technical Specification

> Status: MVP implementation in progress. Core libraries, generated starter, and Codekeep pilot are implemented; runtime and release validation and product decisions remain open. See the implemented and planned boundaries below.

## Target and distribution

SeedWeb is an application framework library built on Seed and `seed-libs`,
outside the language core. Linux x86-64 is the initial target. SeedWeb is
licensed under the MIT License (`LICENSE`); external `seed-libs` packages retain
their upstream notices. The first runnable example composes SeedWeb route APIs
with `seed-libs/http` and `seed-libs/net`. `seed.toml` pins `seed-libs` as a
git dependency (`v0.1.1`); `seed pkg resolve` fetches `src/deps/seedlibs` and
`seed.lock` records the resolved file hashes.

## Implemented core

The reusable `seed-libs/web_framework` package provides exact route
registration, duplicate/method/path validation, route lookup, query-free path
extraction, permission checks, dependency validation, dependency graph registration and topological startup order, and locale/message helpers. `seed-libs/web_auth` provides local
password hashing, opaque random token generation, token digest comparison, strict opaque-token cookie extraction,
session-cookie construction, and CSRF-token generation. `seed-libs/password`
uses pure-Seed Argon2id and kernel `getrandom` salts. SeedWeb
consumes it through `src/seed_web.sd`. Route metadata is represented as parallel string
lists because the current compiler does not support lists of owning structs
with string fields. Application code owns handlers and dispatches by stable
handler keys. Route resolution validates that the method, path, handler, and permission
collections remain aligned. It returns a route index, `-1` for malformed or
missing route metadata, or `-2` for denied access.

Routes may declare one-segment parameters using :name. The matcher extracts
those values into WebRequestContext; values remain percent-encoded. A received segment beginning with a colon is data and is not reparsed as a pattern. Static
routes outrank parameterized routes, while overlapping patterns with equal
specificity are rejected at registration. Query parameters remain separate and can be read with duplicate detection: the context helper returns 1 for one value, 0 when absent, and -1 for duplicates or invalid input. Positive-integer helpers validate path and query values as decimal signed 64-bit identifiers, rejecting zero and overflow.


Generated projects expose an explicit migrate command that applies the same
identity and module migrations as startup, allowing operators to run schema
changes from the candidate release before switching the service. Startup retains
an idempotent check. The project generator emits config/identity.env with strict local-auth settings, an optional OIDC configuration template, bootstrap/server wrappers for the PostgreSQL auth reference, an application code map, and an LLM-assisted change workflow. The generated starter declares identity, operations, and demands application modules through WebModuleRegistry. Each module owns its routes and permissions; the registry validates dependencies and filters navigation. The local-auth server implementation supplies the default handlers, including login, session lookup, CSRF validation, and RBAC. When configured, OIDC discovery and authorization-code login use the reusable provider, PKCE, atomic state, JWKS, and ID-token verification packages. A pre-linked active internal account is required: `tenant_object` maps Entra `tid`/`oid`, and `issuer_subject` maps generic OIDC `iss`/`sub`. The starter never links by email or grants permissions on sign-in. Local login remains available. Database passwords remain in .pgpass.

Streaming responses use `web_framework_response_stream_head` (validated
chunked head), `web_framework_stream_write` (64 KiB chunk cap, total limit,
write timeout) and `web_framework_stream_end`; the reference auth server's
authenticated `GET /demandas/export` streams chunked CSV in bounded database
pages and column writes to keep task-arena memory bounded. Configurable
header/body/read/write limits are exercised by `tools/http-hardening-check.sd`.

The hello example reads HTTP requests using seed-libs/http, resolves a route,
selects pt-BR or en using seed-libs/i18n, and writes an HTTP response. It
demonstrates public and protected routes, creates a 256-bit request ID for each connection, returns it in X-Request-ID, and logs method, named route, and status without request data. The separate examples/auth_server
composes web_auth_postgres with HTTP login/logout handlers, strict opaque-token
cookie parsing, per-request session lookup, CSRF checks, RBAC route checks,
persistent per-source login throttling, trusted-proxy IPv4 handling, 256-bit random request IDs returned in X-Request-ID, and JSON completion logs containing method, registered route key, and status. If cryptographic request-ID generation fails, the worker closes the connection without emitting a response that lacks its ID. The logs omit raw request paths, query strings, bodies, and credentials. Its
bootstrap utility provisions an account with a password read from stdin, and a
separate operator CLI links an explicitly selected active account using the
configured identity mode: Entra `tenant_object` maps `tid`/`oid`, and generic
`issuer_subject` maps `iss`/`sub`. Login never associates accounts by email. The
new `seed-libs/web_modules_postgres` package registers module-owned SQL migrations
and applies them using the topological module order, stopping startup on error.

## Planned modules

Module dependencies are registered and validated in `seed-libs/web_framework`.
Module-owned PostgreSQL migrations are separately registered through
`seed-libs/web_modules_postgres` and applied in the validated topological order.
The framework now registers module-owned permission keys and navigation links.
Navigation registration requires an enabled owner module, a GET route owned by
that same module, and the same permission as that route. Startup validation also rechecks route metadata and rejects duplicate routes or menu entries, invalid permission labels, and malformed ownership. Menu ordering is stable by configured position, and visibility checks the caller's grants.
Applications compose these declarations through `WebModuleRegistry`; migration
registration remains a companion API that uses the same module names and returned
startup order. The generated auth starter validates the registry, retains its
module order, and applies the demand module's versioned migration after identity
schema setup. Codekeep integrates this registry into startup validation, route
dispatch, migration ordering, and permission-filtered navigation. Modules interact through documented public functions and
contracts.
The initial composition is within one process and executable; dynamic loading
and independent module deployment are out of scope.

## Identity, security, and i18n

Reusable password, token, PostgreSQL user/session persistence, RBAC, and
provider-neutral external identity mappings and an OIDC ID-token verifier are
implemented. Migration version 3 links a provider/issuer/subject tuple to an
existing active internal user; it never treats email as a stable identity key
and does not grant roles. The reusable web_auth_oidc_config package loads strict local OIDC configuration, validates issuer and identity mapping mode, and performs provider discovery; Codekeep consumes the same package. The reusable web_auth_oidc package verifies RS256
signatures from a configured JWKS and checks exact issuer, audience, nonce,
subject, azp, and bounded time claims. It rejects unsupported JOSE headers,
ambiguous signing keys, private JWK parameters, and multi-audience tokens.
Claim validation follows OpenID Connect Core section 3.1.3.7. The verifier is
a reusable primitive, not a complete relying-party implementation. The auth example demonstrates local login/logout,
per-request session enforcement, CSRF validation, persistent per-source login
throttling, and trusted-proxy IPv4 handling. Authentication and CSRF middleware
remain application-owned functions dispatched through the named middleware API.
The framework registers module-owned permission keys; resource-level policy and
stable identity-provider mapping remain application concerns. The Codekeep pilot
implements per-system resource checks. External identity adapters remain optional. The shared persistence API maps a
verified principal to an internal account. web_auth_oidc fetches configured metadata/JWKS over HTTPS, verifies ID tokens,
builds authorization URLs, and exchanges authorization codes with PKCE using
an explicitly advertised client authentication method (Basic, POST, or public).
The PostgreSQL auth adapters persist the state digest, nonce, PKCE verifier,
redirect URI, and expiry, and atomically consume each unexpired state once.
The Codekeep pilot wires these primitives into an optional authorization-code
callback, verifies the returned ID token, provisions a profile on first login,
and starts a normal application session. The generated SeedWeb starter also
supports optional OIDC login, but requires an administrator-created mapping to
an existing active account and does not provision or link accounts automatically. Entra identities are keyed by verified tenant and object IDs (tid/oid); generic
OIDC uses exact issuer and subject (iss/sub). Email claims are profile data only
and no role is granted by login.
First-time account profile provisioning is implemented with a random unusable local
credential and no role grants. Codekeep now offers system-membership assignment
through a localized page and a session/CSRF-protected API; each assignment checks
the requested system, records history, and preserves at least one owner. The reusable PostgreSQL auth adapters now expose transactional account
activation/deactivation that revokes existing sessions; callers still own
authorization, audit history, and last-administrator policy. Codekeep has not
integrated a user-facing account-administration workflow. The reusable `web_auth_oidc_postgres_libpq` package
coordinates the PostgreSQL cache with configured JWKS retrieval: exact issuer and
URI keying, a 15-minute expiry, a 60-second atomic refresh cooldown, unknown-kid
refresh, and fail-closed behavior for expired entries. Applications still perform
full token verification after a cache hit. Entra ID through OIDC is the Codekeep integration
hypothesis. The OIDC package uses OAuth 2.0 authorization-code/PKCE for sign-in, but the framework does not yet ship a generic delegated OAuth 2.0 client for downstream APIs. LDAP/Active Directory, SAML, and delegated OAuth 2.0 can be added as optional adapters when a customer use case requires them. CSRF tokens are stored as digests bound to
server-side sessions.

The reusable `seed-libs/web_template` package renders trusted source templates
and HTML-escapes every `{{key}}` substitution. Missing and ambiguous context
keys fail rendering without returning partial HTML. Applications must still
validate URL schemes and other context-specific values; the package has no raw
interpolation API and is not a full context-aware template engine. Production
session operations, a stable template API, and generic request middleware remain
future work.

SeedWeb consumes quality-aware Accept-Language selection and flat JSON message
lookup from seed-libs/i18n. The proposed precedence is a supported account
preference, then Accept-Language, then an application-selected fallback.
i18n_pick_preferred and web_framework_request_set_locale_preferred expose
this contract; unsupported stored values are ignored. Codekeep persists the
per-account preference in its identity module and exposes an authenticated,
CSRF-protected settings page. The catalogs provide English and Brazilian
Portuguese (pt-BR), with pt-BR as the application fallback. Catalog
conventions and date/number formatting remain open. Code documentation and
identifiers remain in English.

## Data and operations

The Codekeep pilot is expected to use PostgreSQL through `seed-libs`. The reusable pg_migrations library provides versioned PostgreSQL migrations;
web_modules_postgres registers module migrations and applies them in dependency
order. The shared ledger fingerprints each new migration's ordered SQL with
SHA-256, rejects changed SQL under an applied version, and upgrades older
ledgers while leaving prior rows marked as legacy (checksum empty). Schema
changes to deployed data must therefore use a new forward migration. Codekeep
now has initial identity, systems, and demands schemas in
`seed-apps/codekeep/src/modules`, with a separate libpq migration adapter that
respects `.pgpass`. The Codekeep pilot has HTTP routes, board queries, a scoped agent API, and
session-protected demand management. Each demand card links to a chronological
audit-history page that includes the event, actor, UTC time, state transition,
and optional note; the page checks access to the requested system. Approval
policy and production schema evolution remain open.
Parameterized queries and module-owned transactions are used in the Codekeep data slice. The auth reference exposes liveness and PostgreSQL readiness checks. The generated auth starter configures request limits through identity.env: 16 KiB headers, 64 KiB bodies, 5-second reads, and 30-second writes by default, adjustable up to the limits compiled into seed-libs/http. The shared response builder validates HTTP header names and values, including Content-Type, permits multiple Set-Cookie fields, and rejects other duplicate application headers. It rejects informational 1xx statuses as final application responses and bodies for 204, 205, and 304; the low-level serializer omits Content-Length for 204 and 304 and uses zero for 205. It serves up to eight requests concurrently, with one PostgreSQL connection per worker and a 10-second statement timeout. SIGINT/SIGTERM stops new accepts and joins active workers. Codekeep currently limits headers to 16 KiB, bodies to 64 KiB, request reads to 5 seconds, and writes to 30 seconds; its listener uses a bounded pool of up to eight Seed tasks, with one request per worker and request-local authentication configuration. SIGINT/SIGTERM stops new accepts and joins active workers. Compilation is verified; release-level concurrency and shutdown behavior still need runtime validation. Request IDs and structured logs are implemented in both the generated auth starter and Codekeep. Codekeep concurrency and shutdown behavior still need runtime validation; backup/restore and production load validation remain open. The reference deployment is expected to run behind a
TLS proxy.

## Planned multi-database support

The current implementation ships PostgreSQL persistence through
`seed-libs/web_auth_postgres`, `seed-libs/web_modules_postgres`,
`seed-libs/pg_migrations`, and their libpq variants. The target is a common
persistence contract with adapters for PostgreSQL, MySQL/MariaDB, and SQLite:

- Each adapter provides parameterized execution, transactions, bounded
  connection pooling, statement timeouts, migrations with the existing
  SHA-256 fingerprint ledger, and row mapping for the framework's repository
  helpers. Application modules write against the common contract; backend SQL
  stays inside the adapter unless a module explicitly opts into a
  backend-specific capability.
- PostgreSQL remains the primary production target and the reference for
  concurrency and transaction behavior. Features that depend on PostgreSQL
  (for example advisory locks or backend-specific DDL) are outside the common
  contract and must fail closed with an explicit unsupported-backend error on
  other adapters.
- MySQL/MariaDB support requires closing the known gaps in `seed-libs/mysql`
  (TLS, prepared statements, and bounded connection handling) and validating
  authentication/session serialization under InnoDB row locking. IPv4-literal
  resolution and connection configuration remain explicit.
- SQLite is an embedded target for single-writer deployments and local
  operation. The contract documents WAL mode, `busy_timeout`, and single-writer
  transaction semantics; it does not promise PostgreSQL/MySQL concurrency
  behavior. SQLite migrations use the same versioned ledger and fingerprint
  rules.
- Integration tests run PostgreSQL and MySQL/MariaDB in disposable rootless
  Podman containers with isolated ports, health checks, and guaranteed cleanup;
  SQLite tests run against local file or in-memory databases without a
  container. The same contract suite must pass on all three backends.
- Existing PostgreSQL-specific auth, OIDC state/JWKS cache, and module
  migration packages remain the current implementation until neutral adapters
  are extracted into `seed-libs` first; SeedWeb consumes those packages rather
  than duplicating persistence code.

Status: the neutral `seed-libs/persist` contract is implemented and its
contract suite passes against SQLite, MySQL/MariaDB, and PostgreSQL live
backends (`tools/db-integration.sd all`). Auth/session/OIDC adapters exist
over both the neutral persist contract and the PostgreSQL-specific packages;
the reference auth server uses PostgreSQL libpq. The generated CRUD scaffold
exists; deployment remains single-node loopback behind a reverse proxy.

## Reverse-proxy compatibility

SeedWeb applications are HTTP/1.1 loopback services terminated by a
TLS-capable reverse proxy. The implementation supports an explicit
comma-separated `TRUSTED_PROXIES` list of canonical IPv4/IPv6 direct peers
with multi-hop `X-Forwarded-For` client extraction; optional direct IPv6
(`HTTP_LISTEN_IPV6=true`) and dual-stack (`dual`) loopback listeners are
supported. The compatibility matrix covers **usher**, **nginx**, **Apache
httpd**, and **Caddy**:

- Versioned reference proxy configurations live in the repository for all four
  proxies. They terminate TLS, forward to loopback HTTP/1.1, preserve canonical
  original host and scheme, and overwrite client-supplied forwarding headers
  instead of appending to them. Header, body, and timeout limits at the proxy
  must be at least as restrictive as the application configuration.
- An automated proxy compatibility suite runs the same scenarios against each
  proxy: local login/logout with CSRF, cookie `Secure` and host/scheme
  handling, RBAC and health endpoints (`/health/live`, `/health/ready`),
  redirects, request IDs, oversized headers/bodies, backend error handling,
  keep-alive, and proxy reload/drain without dropping in-flight requests.
- Trusted-proxy configuration is an explicit comma-separated list of canonical
  IPv4/IPv6 direct peers (`TRUSTED_PROXIES`, max 8; legacy single
  `TRUSTED_PROXY_IPV4` maps to it when unset). Untrusted direct peers never set
  forwarding headers. For a configured trusted direct peer, `X-Forwarded-For`
  is parsed as a canonical IPv4/IPv6 chain: single-hop entries are the client,
  and multi-hop entries strip right-to-left trusted-proxy hops to the first
  non-trusted client address. The proxy suite verifies an edge nginx TLS ->
  inner nginx -> app chain with an IPv6 `::1` client. The application's default
  direct listener is IPv4 loopback; `HTTP_LISTEN_IPV6=true` binds the direct
  IPv6 loopback listener on `::1` only, and `HTTP_LISTEN_IPV6=dual` binds both
  `127.0.0.1` and `::1` in one process via a dual-listener poll/accept helper.
  `tools/ipv6-listener-check.sd` verifies IPv6-only binding with a trusted
  `::1` peer rule and dual mode serving signed-in login on both loopbacks.
- The project generator emits deployment configuration for the supported
  proxies, with usher as the reference edge and nginx/Apache/Caddy as
  interchangeable reverse proxies. Configuration compatibility issues found by
  the suite are fixed in the shared framework/library code, not documented as
  per-proxy workarounds.

Status: reference configurations for all four proxies live under `proxy/`
and the project generator emits matching `deploy/proxy/` files.
`tools/proxy-smoke.sd` verifies the home page and guest RBAC denial, and
`tools/proxy-suite.sd` runs health, login/CSRF, IPv6 client via `::1`, limits,
reload-with-in-flight, TLS load, backend-down/recovery, and an edge->inner
proxy chain through all four proxies; `tools/oidc-proxy-check.sd` runs the full
OIDC authorization-code login flow through the real auth server behind all four
proxies; `tools/pg-jwks-concurrency-check.sd` verifies concurrent PostgreSQL
JWKS refresh claims with the rotating-key fixture. Dual-stack direct
listening is available through `HTTP_LISTEN_IPV6=dual`.

## Compatibility

The initial deployment targets one organization per installation. Public
compatibility promises for module contracts, APIs, migrations, and releases must
be set before a stable release. Multi-organization hosting, replicas, and
enterprise identity provisioning require explicit security and operational
design.

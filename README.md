# SeedWeb

SeedWeb is a modular web framework for [Seed](https://seed-lang.com), aimed at
small teams maintaining internal systems. It is pure Seed: the app compiles to
a native Linux binary and composes reusable `seed-libs` packages (HTTP, net,
SQL, crypto, auth, templates, i18n).

Status: **experimental** (`0.1.0`, Linux x86-64 initial target, no stable API
promise). The pilot application is Codekeep (demand/system catalog).

## Features

- **Explicit routing/dispatch.** Exact and named-segment routes, static-route
  precedence, request-scoped context (request ID, path, locale, identity,
  resolved handler). Named handlers are plain Seed functions (no reflection,
  no function values).
- **Fail-closed security defaults.** Strict percent/form decoding, validated
  headers/media types, RBAC permission checks, CSRF validation, credential-free
  JSON request logs, trusted-proxy allowlist (`TRUSTED_PROXIES`, canonical
  IPv4/IPv6, max 8), and no account linking/role grant by email.
- **Local auth.** Argon2id password hashing, opaque revocable sessions, secure
  cookies, CSRF tokens, persistent source-IP throttling (`web_auth`).
- **OIDC/SSO (optional).** Strict config/discovery, PKCE S256 + state/nonce,
  RS256 ID-token verification, atomic JWKS refresh with cooldown/fail-closed
  expiry, transactional state consumption, explicit identity-link CLI
  (Entra `tenant_object` or generic `issuer_subject`) (`web_auth_oidc*`).
- **Neutral SQL persistence.** Same `persist` contract over SQLite,
  PostgreSQL, and MySQL/MariaDB; parameterized SQL, row mapping, pagination
  helpers, versioned SHA-256 migration ledger (`pg_migrations` / `persist`).
  No ORM.
- **Modules.** Dependency-validated module/route/permission/navigation registry
  with topological startup order (`web_framework` / `web_modules_*`).
- **Server-rendered UI.** Escaped HTML templates (`web_template`) and locale
  negotiation with account-preference fallback (`i18n`).
- **Operations.** Loopback HTTP/1.1 app behind TLS reverse proxy, health/
  readiness, graceful SIGTERM drain, generated starter (`tools/new-project.sd`)
  with migration/bootstrap/server wrappers, reference configs for usher, nginx,
  Apache httpd, and Caddy.
- **Evidence.** Automated load/proxy/DB/OIDC/backup/hardening/concurrency/
  deploy/upgrade checks with raw artifacts under `build/` (see
  [`docs/BENCHMARKS.md`](docs/BENCHMARKS.md)).

## How it compares

Factual scope comparison (not a throughput ranking). SeedWeb has no published
cross-framework benchmark against other web frameworks.

| Area | SeedWeb | Typical full-stack frameworks (Django/Rails/Laravel/Spring/Phoenix/Express) |
|---|---|---|
| Runtime | Pure Seed, compiled native binary, no VM/GC runtime | Managed/runtime ecosystems (Python/Ruby/PHP/JVM/BEAM/Node) |
| Target fit | Small-team internal systems, explicit modules | General-purpose products, broad app shapes |
| Dispatch | Named handlers, explicit registration, no reflection/function values | Controller/handler conventions, often dynamic dispatch/middleware stacks |
| Data | Neutral SQL contract (SQLite/PG/MySQL), parameterized SQL, migration ledger; no ORM | Usually ORM/query builder + migrations; SQL optional |
| Auth | Local Argon2id sessions + CSRF + RBAC; optional OIDC with explicit identity linking | Mature built-in/auth-plugin ecosystems; features vary |
| Security posture | Fail-closed parsing/validation, trusted-proxy allowlist, credential-free logs | Varies; secure defaults depend on framework/config |
| Reverse proxy | Reference configs + automated matrix for usher/nginx/Apache/Caddy | Commonly deployed behind proxies; project-specific validation |
| UI | Escaped server templates + i18n | Full templating/component/frontend ecosystems |
| Ecosystem | Experimental, Linux x86-64 first, small API surface | Mature, multi-platform, large package/plugin ecosystems |
| Measured (this host) | Direct load 3200/3200 ok p95 13 ms RSS 13 MiB; proxy matrix 400/400 per proxy p95 9–11 ms (2026-12-16) | No comparable SeedWeb-published cross-framework run |

Use SeedWeb when you want a small, auditable Seed-native stack with explicit
control. Use a mature framework when you need a large ecosystem, ORM/admin,
multi-platform support, or production track record beyond SeedWeb's current
evidence.

## Build and run the example

From the SeedWeb project root on Linux:

```sh
/opt/sandbox/seed-lang/.build/seeddeps resolve .
/opt/sandbox/seed-lang/.build/seeddeps install .
/opt/sandbox/seed-lang/.build/seeddeps verify .
/opt/sandbox/seed-lang/.build/seedc --check tests/seed_web_test.sd
/opt/sandbox/seed-lang/.build/seedc tests/seed_web_test.sd /tmp/seed-web-tests
chmod +x /tmp/seed-web-tests
/tmp/seed-web-tests
/opt/sandbox/seed-lang/.build/seedc examples/hello/main.sd /tmp/seed-web-hello
chmod +x /tmp/seed-web-hello
/tmp/seed-web-hello 8080
```

The example binds only to `127.0.0.1` and serves at most ten requests. `/` is
public; `GET /demandas` requires `demand.read` and `POST /demandas` requires
`demand.create` plus a valid session CSRF token. It returns `X-Request-ID` and
writes credential-free JSON completion logs. Build the local-auth helper
example with `seedc examples/auth/main.sd /tmp/seed-web-auth-example`.

`seed.toml` declares `seed-libs` as a pinned git dependency (`v0.1.1`);
`seeddeps resolve` (or `seed pkg resolve`) fetches it into `src/deps/seedlibs`
and `seed.lock` pins the tree. `src/deps/` is ignored by git; `seed.lock` is
committed. The project uses current `.build/` Seed binaries (`seed_project`,
`seeddeps`, `seedc`). The local-auth path uses pure-Seed Argon2id and kernel
`getrandom`; no system cryptography library is required. Runtime PostgreSQL
examples still require `libpq.so.5`.

## Create a project

The generator needs the Seed compiler and project tools (`make toolchain
seed-tools` in a Seed checkout). It creates a runnable starter pinned to
`seed-libs v0.1.1`, resolves/verifies its lockfile, and compiles the starter and
bootstrap utility:

```sh
tools/new-project.sd ../my_seed_app my_seed_app
cd ../my_seed_app
# Configure config/identity.env and the service account .pgpass file first.
read -s SEEDWEB_BOOTSTRAP_PASSWORD
printf '%s' "$SEEDWEB_BOOTSTRAP_PASSWORD" | tools/auth-bootstrap.sd admin@example.test Admin
unset SEEDWEB_BOOTSTRAP_PASSWORD
tools/auth-server.sd
```

The generated starter uses local login, revocable PostgreSQL sessions, CSRF
validation, and RBAC. It binds to loopback; DB credentials come from `.pgpass`,
not identity settings. OIDC login requires an administrator-linked verified
issuer/subject (never email, never grants roles). Production process supervision
remains open.

## Documentation

- [`seed_web.md`](seed_web.md) — LLM skill: imports, API cheat sheet and Seed runtime pitfalls.
- [`docs/BENCHMARKS.md`](docs/BENCHMARKS.md) — load/proxy/DB/OIDC/devtime evidence.
- [`docs/SPECS.md`](docs/SPECS.md) — technical specification.
- [`docs/PRD.md`](docs/PRD.md) — product requirements.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — roadmap and status.
- [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md) — Linux deployment/backup/restore (draft).
- [`docs/FIRST_MODULE.md`](docs/FIRST_MODULE.md) — first-module tutorial.
- [`docs/PACKAGES.md`](docs/PACKAGES.md), [`docs/PUBLISHING.md`](docs/PUBLISHING.md), [`docs/MIGRATION.md`](docs/MIGRATION.md), [`docs/VERSIONING.md`](docs/VERSIONING.md), [`docs/RELEASE.md`](docs/RELEASE.md), [`docs/DECISIONS.md`](docs/DECISIONS.md), [`docs/DOCS.md`](docs/DOCS.md).

## License

MIT (`LICENSE`). External `seed-libs` packages retain their upstream license.

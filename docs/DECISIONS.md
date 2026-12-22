# Architecture Decisions

Accepted decisions are recorded here. Proposals remain marked as proposals. Supersede accepted decisions with a new entry instead of rewriting history.

## ADR-0001 — Linux x86-64 as the initial target

- Status: accepted direction
- Context: the pilot needs a reference platform for implementation, deployment, and validation.
- Decision: Linux x86-64 is the initial SeedWeb target.
- Consequences: the first guide, demonstration, and performance measurements use Linux x86-64.

## ADR-0002 — Publish reusable capabilities in seed-libs first

- Status: accepted
- Context: general-purpose libraries can serve Seed applications beyond this framework.
- Decision: implement and publish reusable capabilities in seed-libs before integrating them into SeedWeb.
- Consequences: SeedWeb composes existing packages and focuses on application conventions, modules, and developer tooling.

## ADR-0003 — Explicit module composition

- Status: accepted for the MVP implementation
- Context: Codekeep grows from identity and access control into demand management and a systems catalog.
- Decision: modules declare dependencies, routes, permissions, navigation, and migrations. SeedWeb validates module metadata and dependency order during application startup.
- Consequences: applications remain inspectable and testable. The Codekeep pilot composes application-owned modules in one process; dynamic loading and independent module deployment remain out of scope.

## ADR-0004 — Local authentication and optional identity providers

- Status: accepted direction
- Context: installations have different identity systems, and a framework should be usable without a corporate directory.
- Decision: provide local authentication and RBAC as the basic path. External SSO and federation adapters are optional. The Codekeep pilot validates Entra ID through OIDC.
- Consequences: application identity and authorization remain independent of the login provider. LDAP/Active Directory, SAML, and other adapters are demand-driven.

## ADR-0005 — Internationalization in the framework

- Status: accepted direction
- Context: SeedWeb applications need to serve users in their preferred language.
- Decision: provide an i18n capability in the framework. Code documentation, technical comments, and identifiers use English. Codekeep is localized into Portuguese.
- Consequences: message catalogs, locale selection, and fallback are implemented for the Codekeep pilot. Account preference takes precedence over Accept-Language and the application fallback in the current implementation; product approval of that precedence is pending. Locale-aware date and number formatting remain open.

## ADR-0006 — Demand-first Codekeep pilot

- Status: accepted direction
- Context: the pilot tracks requests across multiple systems and needs a real incremental workflow.
- Decision: the first business module manages demands. A demand to create a system also creates its catalog entry.
- Consequences: the pilot must define authorization, approval, and failure behavior across the demand and catalog modules.

## ADR-0007 — Explicit handler keys in the reusable route table

- Status: accepted for the initial implementation
- Context: Seed currently does not provide function values, and its compiler
  cannot store owning string fields in lists of structs.
- Decision: `seed-libs/web_framework` stores aligned method, path, handler-key,
  and permission lists. It resolves a request to a stable handler key index;
  the application invokes its named handler. Route resolution fails closed
  when the metadata lists are misaligned.
- Consequences: the framework stays within the current Seed subset. A future
  compiler feature can enable a richer route representation without changing
  the application-owned handler contract.

## ADR-0008 — Local passwords and opaque sessions use native libsodium

- Status: superseded by ADR-0016
- Context: local authentication needs a password hash and an operating-system
  source of random bytes; Seed's fast hashes are not password hash functions.
- Decision: `seed-libs/password` uses libsodium Argon2id with t=2, m=19456 KiB,
  and p=1. `seed-libs/web_auth` issues opaque 256-bit tokens, exposes only a
  SHA-256 digest for storage, compares digests in constant time, and builds
  HttpOnly/SameSite cookies with a caller-controlled Secure flag.
- Consequences: Linux deployments using local auth must install the matching
  `libsodium.so.23` runtime. Apps persist token digests and expiry/revocation
  state server-side; the framework does not persist raw tokens. The helpers do
  not implement login throttling, login routes, or session database adapters.


## ADR-0009 — Module migrations follow dependency order

- Status: accepted for the MVP implementation
- Context: module dependencies define startup order, and each module owns its schema changes.
- Decision: modules register trusted SQL migrations with sequential local versions. SeedWeb passes its validated topological module order to `seed-libs/web_modules_postgres`, which applies each migration transactionally through `seed-libs/pg_migrations`. A failure aborts application startup.
- Consequences: module migrations use explicit flat-list metadata until Seed supports the needed owning-struct collections. Cross-module foreign keys must point from later dependents to already-created dependencies. New ledger entries fingerprint ordered SQL with SHA-256; an applied version is immutable and schema changes use a forward migration. Legacy rows without fingerprints remain accepted.


## ADR-0010 — Escape dynamic HTML template values by default

- Status: accepted for the MVP
- Context: Seed does not yet have a safe HTML type or callback-based template engine, while Codekeep needs server-rendered forms.
- Decision: use `seed-libs/web_template` with trusted source templates and `{{key}}` placeholders. Every dynamic substitution escapes HTML metacharacters; the initial API has no raw interpolation.
- Consequences: applications validate URL schemes and other context-specific values separately. This primitive does not make untrusted template source safe or provide a full context-aware template language.

## ADR-0011 — Experimental package versioning and proposed compatibility stages

- Status: proposed; product-owner approval pending
- Context: the SeedWeb composite package currently declares version 0.1.0 and
  assembles separately versioned seed-libs packages. The lockfile and vendor
  digest file pin a build, but do not constitute a public compatibility promise.
- Proposal: keep all packages experimental before 1.0, version the root package
  and reusable packages independently, and require lock/vendor updates together.
  If a 1.0 policy is accepted, use SemVer for public Seed APIs and module
  contracts, version REST APIs separately, and document forward-only migration
  upgrade paths. Do not promise automatic downgrade; use backup restoration as
  the recovery path. Security fixes may change behavior in any release.
- Consequences: see docs/VERSIONING.md. Do not publish or claim a stable
  compatibility guarantee until this proposal is approved and the release gates
  pass.


## ADR-0012 — Proposed Codekeep account administration boundary

- Status: proposed; product-owner approval pending
- Context: the reusable PostgreSQL auth adapters can activate or deactivate an account and revoke its sessions, but Codekeep has no account-administration UI. A system owner is scoped to one system and must not gain organization-wide identity powers implicitly.
- Proposal: introduce a distinct Codekeep global account-administrator grant. The one-time bootstrap flow assigns it to the initial bootstrap identity. Only an active global account administrator may list provisioned profiles or activate/deactivate accounts. The service must preserve at least one active global administrator and record each status change in identity history. System roles remain scoped to their systems.
- Consequences: first-login profile provisioning grants no global role. External login does not assign the global administrator grant. Account administration UI and API must be localized and CSRF-protected. A separate, audited operator command is required to transfer or recover the global grant.
- Open: approve or revise the grant source, bootstrap behavior, recovery process, and audit detail before implementation.


## ADR-0013 — Proposed approval of new Codekeep systems

- Status: proposed; product-owner approval pending
- Context: a `system.propose` action from an existing system atomically creates a `proposed` catalog record, an owner membership, an initial demand, and history. Proposal permission is currently limited to owners and managers of the source system; there is no approval transition yet.
- Proposal: only an owner of the source system may approve or reject the new-system demand. Approval activates the proposed catalog item; rejection preserves the catalog record and demand as rejected historical data. The system and demand transitions, actor, and timestamp are recorded atomically. No global account role is implied.
- Consequences: managers may request a system but cannot approve one. Existing system-scoped authorization remains the boundary. The approval UI and API must enforce the same rule and use localized messages.
- Open: decide whether the proposer may approve their own request and how a system with only one owner avoids an approval deadlock. Confirm whether approval authority should instead be a Codekeep-wide role or an installation setting.

## ADR-0014 — MIT license

- Status: accepted
- Context: SeedWeb is an experimental framework that needs a clear permissive license before external consumers can evaluate or depend on it.
- Decision: license SeedWeb under the MIT License, with the root `LICENSE` file, README, and project documentation naming MIT. Vendored `seed-libs` packages retain their upstream license notices.
- Consequences: applications may use, modify, and redistribute SeedWeb under MIT terms. Release gates verify that the license and third-party notices remain present.

## ADR-0015 — Database and reverse-proxy compatibility targets

- Status: accepted direction
- Context: the pilot uses PostgreSQL, while internal teams may standardize on MySQL/MariaDB or SQLite; SeedWeb deployments may sit behind usher, nginx, Apache httpd, or Caddy for TLS termination.
- Decision: keep PostgreSQL as the primary production target and add MySQL/MariaDB and SQLite through one neutral persistence contract with a common test suite. Test PostgreSQL and MySQL/MariaDB in disposable Podman containers and SQLite as an embedded backend. Validate proxy behavior automatically for usher, nginx, Apache httpd, and Caddy, with versioned reference configurations and the project generator emitting deployment configuration for all four.
- Consequences: backend-specific features stay outside the common contract and must fail closed on unsupported adapters; SQLite's single-writer semantics are documented explicitly. Proxy compatibility issues are fixed in shared framework/library code, and the current PostgreSQL-only implementation and direct loopback setup remain in place until their neutral/proxy suites pass.

## ADR-0016 — Local passwords use pure-Seed Argon2id

- Status: accepted; supersedes the libsodium runtime choice in ADR-0008
- Context: external cryptography runtimes complicate builds and differ by SONAME across hosts; the kernel already provides `getrandom` and anonymous `mmap`. The local-auth dependency on libsodium was the only one in seed-libs/password.
- Decision: `seed-libs/crypto` implements BLAKE2b and Argon2id v1.3 in pure Seed; `seed-libs/password` maps the Argon2id matrix per call with anonymous mmap, gets salts from `getrandom`, keeps the same `$argon2id$v=19$...` encoded format, and drops `libsodium` from `system_requires`. `seed-libs/web_auth` keeps the same opaque 256-bit tokens, SHA-256 digest storage, constant-time comparison, and cookie helpers using kernel randomness.
- Consequences: local-auth consumers need no system crypto library, and existing libsodium-produced hashes verify unchanged. Pure-Seed hashing is slower than C libsodium, so deployments should measure the work factor on their hardware. The Argon2id memory matrix is not charged to the task arena and is released before the call returns.

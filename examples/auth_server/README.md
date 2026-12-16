# PostgreSQL authentication example

This example composes web_framework, web_auth, and web_auth_postgres_libpq from
seed-libs. It demonstrates local login, persistent revocable sessions, RBAC
route checks, logout, CSRF validation, persistent login throttling, and
readiness/liveness checks. Its demand module applies its own versioned schema,
provides an authenticated Portuguese list/create page, and separates demand.read
from demand.create. Creation uses parameterized SQL, the signed-in internal user
ID, a validated session CSRF token, and a 240-byte title/5000-byte
description limit. This small organization-wide demo is not the Codekeep
system-scoped demand model. Optional OpenID Connect login is available through
the reusable discovery, PKCE, state storage, token verification, and identity
mapping packages. The UI is in Brazilian Portuguese; source
identifiers and code documentation are English.

The PostgreSQL adapter uses libpq and reads credentials from the service
account's .pgpass file. It does not accept the database password as a process
argument. Create a database role and a .pgpass entry owned by the service
account, with mode 0600. For example:

    127.0.0.1:5432:seedweb:seedweb_app:REPLACE_WITH_SECRET

Build from the SeedWeb project root:

    /opt/sandbox/seed-lang/.build/seedc examples/auth_server/bootstrap.sd /tmp/auth-bootstrap
    /opt/sandbox/seed-lang/.build/seedc examples/auth_server/main.sd /tmp/auth-server
    chmod +x /tmp/auth-bootstrap /tmp/auth-server

Set a connection string without a password. libpq obtains the password from
.pgpass:

    PG_CONNINFO='host=127.0.0.1 port=5432 dbname=seedweb user=seedweb_app sslmode=disable connect_timeout=3'

The bootstrap utility reads the initial user's password from stdin, hashes it
with Argon2id, creates one account, and grants demand.read and demand.create
through the demands role. The user password is not passed as an argument:

    read -s SEEDWEB_BOOTSTRAP_PASSWORD
    printf '%s\n' "$SEEDWEB_BOOTSTRAP_PASSWORD" | /tmp/auth-bootstrap "$PG_CONNINFO" admin@example.test Admin
    unset SEEDWEB_BOOTSTRAP_PASSWORD

Start the server with OIDC disabled:

    /tmp/auth-server 8080 "$PG_CONNINFO" false "" "" 16384 65536 5000 30000

For optional OIDC, copy config/oidc.env.example to a private configuration file
and set its provider metadata URL, exact issuer, client registration, tenant,
and HTTPS callback URI. Keep client_secret private with mode 0600. The redirect
URI must be registered exactly with the provider. Set COOKIE_SECURE=true behind
a TLS proxy, then pass the OIDC configuration path followed by the HTTP
limits:

    /tmp/auth-server 8080 "$PG_CONNINFO" true 127.0.0.1 config/oidc.env 16384 65536 5000 30000

The identity configuration supports HTTP_MAX_HEADER_BYTES (default 16384,
compiled maximum 65536), HTTP_MAX_BODY_BYTES (default 65536, maximum 1048576),
HTTP_REQUEST_TIMEOUT_MS (default 5000), and HTTP_WRITE_TIMEOUT_MS (default
30000). The application validates these values and the HTTP package enforces
them while reading and writing. Keep limits aligned with or below the TLS
reverse proxy's limits.

The database schema migration includes one-time OIDC transactions. Before a
person can sign in, an administrator must link the verified provider identity
to an existing active SeedWeb account using provider_key=oidc, the exact issuer,
and the exact subject. Sign-in never matches by email, creates accounts, or
grants permissions. Local login remains available.

A trusted database administrator can create a mapping only after independently
verifying the issuer and subject for the intended account. This sample uses
psql variables and only selects an existing active user:

    psql "$PG_CONNINFO" -v email='admin@example.test' -v issuer='https://login.microsoftonline.com/TENANT_ID/v2.0' -v subject='VERIFIED_SUBJECT' <<'SQL'
    INSERT INTO seedweb_external_identities (provider_key, issuer, subject, user_id, created_at)
    SELECT 'oidc', :'issuer', :'subject', id,
           floor(extract(epoch from clock_timestamp()))::bigint
      FROM seedweb_users
     WHERE lower(email) = lower(:'email') AND is_active = 1
    ON CONFLICT (provider_key, issuer, subject) DO NOTHING;
    SQL

Check that exactly one mapping exists for the issuer and subject before asking
the person to sign in. Do not use an email claim from an unverified token to
choose an account.

The listener binds to 127.0.0.1, runs up to eight request workers, and runs until
SIGINT or SIGTERM. Each worker handles one request with its own PostgreSQL
connection; SQL statements time out after 10 seconds. Shutdown stops accepting
new requests and joins active workers. Runtime shutdown timing is not yet verified. It exposes public
JSON probes at /health/live (process liveness, independent of PostgreSQL)
and /health/ready (a SELECT 1 readiness check). A readiness failure returns
503; liveness remains 200 so a database outage does not trigger a restart loop.
For a TLS reverse proxy, set COOKIE_SECURE (the third argument) to true and pass
its explicit trusted proxy list as TRUSTED_PROXIES (the fourth argument):

    /tmp/auth-server 8080 "$PG_CONNINFO" true 127.0.0.1 "" 16384 65536 5000 30000

The proxy must overwrite X-Forwarded-For with one canonical client IPv4 value.
The server uses that list only when the TCP peer matches one of the configured trusted proxies;
otherwise it keys attempts by the direct peer and ignores forwarding headers. The fourth argument is a comma-separated list of canonical IPv4/IPv6 peers (up to 8); the legacy TRUSTED_PROXY_IPV4 config key still maps to a single peer when TRUSTED_PROXIES is empty. Leave TRUSTED_PROXIES empty
for direct clients. Missing, repeated, or invalid forwarded addresses from a
trusted proxy fail closed. Login throttling allows five failed attempts per
source address per 15-minute window and returns 429 with Retry-After after the
limit.

This remains a reference example with bounded concurrency; load and shutdown
behavior are not production-validated. It does not provide TLS termination,
account recovery, or production process supervision.


## Database migrations

The generated project provides tools/migrate.sh for an explicit, idempotent migration run before starting a release or upgrading. The helper reads PG_CONNINFO from config/identity.env and uses the service account's .pgpass; it accepts no database password argument. Take a backup and review the migration changes first.

Applied migration SQL is immutable: the runner stores a SHA-256 fingerprint and refuses changed source under an existing version. Add a new forward migration for schema changes. The server repeats the migration check at startup.

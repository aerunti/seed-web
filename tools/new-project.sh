#!/usr/bin/env bash
# Create and compile a small runnable SeedWeb project from the current vendored snapshot.
set -euo pipefail

usage() {
  echo "usage: new-project.sh DESTINATION [project_name]" >&2
  exit 2
}
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_LANG="${SEED_LANG:-/opt/sandbox/seed-lang}"
SEEDDEPS="$SEED_LANG/.build/seeddeps"
SEEDPROJECT="$SEED_LANG/.build/seed_project"
SEEDC="$SEED_LANG/.build/seedc"
DEST_INPUT="$1"
PROJECT_NAME="${2:-$(basename "$DEST_INPUT")}"

[[ "$PROJECT_NAME" =~ ^[a-z][a-z0-9_]{0,62}$ ]] || {
  echo "new-project: project_name must match [a-z][a-z0-9_]{0,62}" >&2
  exit 2
}
[ -x "$SEEDDEPS" ] || {
  echo "new-project: seeddeps binary not found under $SEED_LANG; build it with make in seed-lang" >&2; exit 1;
}
[ -x "$SEEDPROJECT" ] || {
  echo "new-project: seed_project binary not found under $SEED_LANG; build it with make in seed-lang" >&2; exit 1;
}
[ -x "$SEEDC" ] || {
  echo "new-project: seedc not found under $SEED_LANG" >&2; exit 1;
}

mkdir -p "$(dirname "$DEST_INPUT")"
DEST_PARENT="$(cd "$(dirname "$DEST_INPUT")" && pwd)"
DEST="$DEST_PARENT/$(basename "$DEST_INPUT")"
[ ! -e "$DEST" ] || {
  echo "new-project: destination already exists: $DEST" >&2
  exit 1
}

# Packages are whole seed-libs packages: files such as postgres_ffi,
# pg_migrations, web_auth_postgres or web_modules_postgres_libpq live inside
# postgres, web_auth or web_framework and are reached through those packages.
PACKAGES=(asn1 bignum crypto db datetime fs http i18n io json jwt net password
  postgres rsa text web_auth web_auth_oidc web_auth_oidc_config web_framework
  web_template)
for name in "${PACKAGES[@]}"; do
  marker="$ROOT/src/$name/.seed-vendored"
  [ -f "$marker" ] && [ "$(cat "$marker")" = "seed-libs-package: $name" ] || {
    echo "new-project: verified vendor package missing: $ROOT/src/$name" >&2
    exit 1
  }
done
[ -f "$ROOT/src/seed_web.sd" ] || {
  echo "new-project: SeedWeb imports not found" >&2; exit 1;
}
[ -f "$ROOT/examples/auth_server/main.sd" ] || {
  echo "new-project: local-auth example not found" >&2; exit 1;
}
[ -f "$ROOT/examples/route_params/main.sd" ] || {
  echo "new-project: route parameter example not found" >&2; exit 1;
}
[ -f "$ROOT/examples/auth_server/link_identity.sd" ] || {
  echo "new-project: OIDC identity-link utility not found" >&2; exit 1;
}
[ -f "$ROOT/tools/migrate.sh" ] || {
  echo "new-project: schema migration wrapper not found" >&2; exit 1;
}

mkdir "$DEST"
mkdir -p "$DEST/src/modules" "$DEST/docs" "$DEST/tests" "$DEST/tools" "$DEST/build" "$DEST/examples" "$DEST/config"
cp -a "$ROOT/src/modules/." "$DEST/src/modules/"
cp -a "$ROOT/examples/auth_server" "$DEST/examples/auth_server"
cp -a "$ROOT/examples/route_params" "$DEST/examples/route_params"
cp "$ROOT/config/identity.env.example" "$DEST/config/identity.env"
cp "$ROOT/config/oidc.env.example" "$DEST/config/oidc.env.example"
cp "$ROOT/tools/identity-config.sh" "$DEST/tools/identity-config.sh"
cp "$ROOT/tools/auth-bootstrap.sh" "$DEST/tools/auth-bootstrap.sh"
cp "$ROOT/tools/auth-link-identity.sh" "$DEST/tools/auth-link-identity.sh"
sed "s/@PROJECT_NAME@/$PROJECT_NAME/g" "$ROOT/tools/auth-server.sh" > "$DEST/tools/auth-server.sh"
sed "s/@PROJECT_NAME@/$PROJECT_NAME/g" "$ROOT/tools/migrate.sh" > "$DEST/tools/migrate.sh"
chmod +x "$DEST/tools/auth-server.sh" "$DEST/tools/auth-bootstrap.sh" "$DEST/tools/auth-link-identity.sh" "$DEST/tools/migrate.sh"
cp "$ROOT/src/seed_web.sd" "$DEST/src/seed_web.sd"
cp "$ROOT/VENDORED" "$DEST/VENDORED"
cp "$ROOT/tests/seed_web_test.sd" "$DEST/tests/seed_web_test.sd"
for name in "${PACKAGES[@]}"; do
  cp -a "$ROOT/src/$name" "$DEST/src/$name"
done
sed 's#../../src/##g' "$ROOT/examples/auth_server/main.sd" > "$DEST/src/main.sd"

cat > "$DEST/seed.toml" <<MANIFEST
[package]
name = "$PROJECT_NAME"
version = "0.1.0"
kind = "bin"

[dependencies]
asn1 = "src/asn1"
bignum = "src/bignum"
crypto = "src/crypto"
db = "src/db"
datetime = "src/datetime"
fs = "src/fs"
http = "src/http"
i18n = "src/i18n"
io = "src/io"
json = "src/json"
jwt = "src/jwt"
net = "src/net"
password = "src/password"
postgres = "src/postgres"
rsa = "src/rsa"
text = "src/text"
web_auth = "src/web_auth"
web_auth_oidc = "src/web_auth_oidc"
web_auth_oidc_config = "src/web_auth_oidc_config"
web_framework = "src/web_framework"
web_template = "src/web_template"
MANIFEST

cat > "$DEST/.gitignore" <<'IGNORE'
/build/
/.seed/
/config/identity.env
/config/oidc.env
IGNORE

cat > "$DEST/README.md" <<'README'
# @PROJECT_NAME@

A runnable SeedWeb starter generated from the current experimental package
snapshot. Its default server uses local login, revocable PostgreSQL sessions,
CSRF validation, and RBAC. The server binds to loopback and serves up to eight
concurrent requests using a separate PostgreSQL connection per request. Runtime
load and shutdown behavior still need validation before production use.

## Build and run

The generator resolves and installs the locked local dependencies, verifies
them, and builds the authenticated starter and bootstrap utility. The
scaffold includes tests/seed_web_test.sd as a focused framework example and examples/route_params for path/query validation. To rebuild:

```sh
SEED_LANG="${SEED_LANG:-/opt/sandbox/seed-lang}"
SEEDC="$SEED_LANG/.build/seedc"
SEEDDEPS="$SEED_LANG/.build/seeddeps"
SEEDPROJECT="$SEED_LANG/.build/seed_project"
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" pkg verify .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" check .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" build .
"$SEEDC" examples/auth_server/bootstrap.sd "build/auth-bootstrap"
"$SEEDC" examples/auth_server/link_identity.sd "build/auth-link-identity"
"$SEEDC" examples/route_params/main.sd "build/route-params"
chmod +x "build/@PROJECT_NAME@" build/auth-bootstrap build/auth-link-identity build/route-params
```

Run build/route-params to see named path capture, static-route priority,
duplicate-query rejection, and positive integer validation in the request context.

Edit config/identity.env and configure the service account .pgpass file. Run
tools/migrate.sh to apply the identity and module schemas before starting the
service. For production upgrades, take a database backup and review migration
changes before running the command. Then provision the first account with
tools/auth-bootstrap.sh EMAIL DISPLAY_NAME and provide its initial password on
stdin. To enable OIDC for that account, run tools/auth-link-identity.sh EMAIL
IDENTITY_MODE KEY1 KEY2 using the same mode as config/oidc.env. For
tenant_object, pass tid and oid; for issuer_subject, pass iss and sub. This is an
explicit operator action; login never links accounts by email. Then run
tools/auth-server.sh. Open the configured local address and sign in. GET /demandas requires demand.read; POST
/demandas requires demand.create and a valid session CSRF token. The server
applies identity and dependency-ordered module migrations at startup and binds
to loopback.

## Project map

- src/main.sd opens the database, applies identity migrations, validates
  configuration, accepts requests, and dispatches stable handler keys.
- src/modules/identity.sd registers local and optional OIDC routes.
- src/modules/operations.sd owns liveness/readiness routes.
- src/modules/demands.sd owns persisted demand list/create routes, a versioned migration, and demand.read/demand.create permissions.
- src/seed_web.sd exposes the framework-facing package imports.
- src/web_framework and the other src packages are the exact vendored snapshot
  recorded in VENDORED and seed.lock.
- docs/ is for product and implementation notes.
- docs/DEPLOYMENT.md gives Linux service, proxy, upgrade, backup, and restore guidance; validate it for your environment.
- docs/FIRST_MODULE.md walks through adding a permissioned module with a migration and route handler.
- docs/CODEMAP.md maps route keys, handlers, modules, and vendored packages.
- docs/LLM_WORKFLOW.md gives a reviewable workflow for LLM-assisted changes.
- tests/seed_web_test.sd demonstrates route validation, query-string handling, authorization, and module dependency checks.
- examples/route_params/main.sd demonstrates named path capture, static-route priority, duplicate-query rejection, and positive integer validation.

To add a route, update the owning file under src/modules: declare its
dependency, permission, route, and navigation entry in WebModuleRegistry. Add
the stable handler branch and any data operation to src/main.sd or an
application module. Keep authorization in the server handler path; hiding a
link or form is not access control.

The generated default routes use local identity, sessions, CSRF and RBAC.
Request header, body, read-timeout, and write-timeout limits are configurable in
config/identity.env; defaults are 16 KiB, 64 KiB, 5 seconds, and 30 seconds.
Optional OIDC login is enabled with config/oidc.env and OIDC_CONFIG_FILE in
config/identity.env. It accepts only pre-linked identities for active accounts:
Entra tenant_object uses tid/oid, while issuer_subject uses iss/sub. Login never
matches by email or grants roles. Database
credentials remain in .pgpass; the initial user password is read from stdin.
Production process supervision remains open.
README
sed -i "s/@PROJECT_NAME@/$PROJECT_NAME/g" "$DEST/README.md"

cp "$ROOT/docs/DEPLOYMENT.md" "$DEST/docs/DEPLOYMENT.md"
cp "$ROOT/docs/FIRST_MODULE.md" "$DEST/docs/FIRST_MODULE.md"

cat > "$DEST/docs/README.md" <<'DOCS'
# Application documentation

Record product decisions, module boundaries, data ownership, and deployment
notes here. Keep generated package API details linked to the matching package
version and seed.lock.
DOCS

cat > "$DEST/docs/CODEMAP.md" <<'CODEMAP'
# Code map

This guide describes the generated application. Start at src/main.sd and follow
the route key to its named handler before changing request behavior.

## Application files

- src/main.sd opens the database, applies identity and module migrations,
  validates configuration, accepts connections, and dispatches named handler
  keys. tools/migrate.sh invokes the same migration sequence before deployment.
- src/modules/identity.sd registers local login/logout and optional OIDC routes.
- src/modules/operations.sd owns liveness and readiness routes.
- src/modules/demands.sd owns persisted demand list/create routes, its versioned migration, and demand.read/demand.create permissions.
- examples/auth_server/main.sd contains the reference handlers and request flow.
- examples/route_params/main.sd demonstrates named route parameters and safe query validation.
- src/seed_web.sd is the application-facing import facade for the current
  framework and library snapshot.
- tests/seed_web_test.sd demonstrates route metadata, query-path handling,
  authorization, and module dependency checks.
- config/identity.env selects local settings and may point to config/oidc.env
  for optional OIDC login. The example OIDC file is safe to copy; keep the real
  file private.
- tools/auth-bootstrap.sh creates the first local account through the compiled
  bootstrap utility; tools/auth-link-identity.sh explicitly links OIDC tid/oid or
  iss/sub to a selected active account. tools/migrate.sh applies database
  migrations explicitly before deployment. tools/auth-server.sh loads
  configuration and starts the service. tools/build.sh verifies dependencies and
  builds the server, bootstrap, identity-link, and route example utilities.

## Request flow

1. auth_server_routes_init composes the identity, operations, and demand
   modules into WebModuleRegistry and validates dependencies, route ownership,
   permission ownership, and navigation.
2. main opens PostgreSQL, applies identity migrations, validates module
   dependencies, applies module migrations in dependency order, then accepts
   requests into a pool of up to eight workers. SIGINT/SIGTERM stops accepts and
   joins active workers. Each worker owns its PostgreSQL connection.
3. handle creates WebRequestContext with the request ID, validates session and
   CSRF state, attaches the internal user identity, resolves the request through
   WebModuleRegistry, then dispatches by the resolved handler key.
4. web_auth_postgres_libpq owns session, role, and identity persistence;
   web_auth_oidc_postgres_libpq owns the shared JWKS cache/refresh flow, while
   web_auth and web_auth_oidc own reusable token and protocol verification.

The generated starter includes a small organization-wide demand list/create
example with its own migration. It is not the Codekeep product model: the system
catalog, resource-scoped roles, workflow, and audit history remain in Codekeep.
Add application data and operations as explicit modules with owned migrations,
permissions, routes, and handlers.

## Dependency ownership

Packages under src/<package> are vendored snapshots from seed-libs and are
recorded in seed.lock and VENDORED. Do not make application-only edits inside
those copies. Put reusable library changes in seed-libs first, then refresh the
snapshot with the SeedWeb vendor workflow. Application modules under src/modules own their routes, permissions, and
navigation declarations. Keep application handlers and persistence behavior
in application source rather than vendored libraries.
CODEMAP

cat > "$DEST/docs/LLM_WORKFLOW.md" <<'LLM'
# LLM-assisted change workflow

Use an LLM to help make a small, reviewable change. Keep the developer
responsible for requirements, security decisions, and accepting the diff.

1. Read docs/CODEMAP.md and the relevant module README before asking for a
   change. Identify the route key, handler, permission, persistence function,
   and migration that own the behavior.
2. State the expected behavior and rejection cases. For authentication or
   authorization changes, trace both the browser route and any corresponding
   API route. Never treat hidden controls as access control.
3. Ask for the smallest change that preserves existing contracts. Keep
   business logic in application modules. Put reusable Seed capabilities in
   seed-libs first and vendor the reviewed package snapshot.
4. Inspect every changed file and the complete diff. Confirm the change does
   not include secrets, generated binaries, unrelated formatting, or weakened
   authorization. Check that migration changes preserve existing data.
5. Verify the dependency lock and compile the project:
   
       tools/build.sh

6. Run the relevant application tests and review their output before accepting
   the change. For the framework example:

       SEEDC=/opt/sandbox/seed-lang/.build/seedc
       "$SEEDC" --check tests/seed_web_test.sd
       "$SEEDC" tests/seed_web_test.sd build/seed-web-test
       build/seed-web-test

   Add integration coverage when a change affects real HTTP or PostgreSQL
   behavior.
7. Summarize behavior changed, files touched, verification performed, and
   remaining risks in the commit or review description.

Do not ask an agent to approve or merge its own changes. Review the final diff
and make the acceptance decision yourself.
LLM
cat > "$DEST/tests/README.md" <<'TESTS'
# Application tests

seed_web_test.sd demonstrates route validation, query-string handling,
authorization, and module dependency checks. Extend it with application-specific
cases and disposable HTTP or database integration coverage as needed.
TESTS

cat > "$DEST/tools/build.sh" <<'BUILD'
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_LANG="${SEED_LANG:-/opt/sandbox/seed-lang}"
SEEDDEPS="$SEED_LANG/.build/seeddeps"
SEEDPROJECT="$SEED_LANG/.build/seed_project"
SEEDC="$SEED_LANG/.build/seedc"
cd "$ROOT"
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" pkg verify .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" check .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" build .
"$SEEDC" examples/auth_server/bootstrap.sd "build/auth-bootstrap"
"$SEEDC" examples/auth_server/link_identity.sd "build/auth-link-identity"
"$SEEDC" examples/route_params/main.sd "build/route-params"
chmod +x "build/@PROJECT_NAME@" build/auth-bootstrap build/auth-link-identity build/route-params
BUILD
sed -i "s/@PROJECT_NAME@/$PROJECT_NAME/g" "$DEST/tools/build.sh"
chmod +x "$DEST/tools/build.sh"

APP_PORT="$(sed -n 's/^HTTP_PORT=//p' "$DEST/config/identity.env" | head -1)"
APP_PORT="${APP_PORT:-8081}"
mkdir -p "$DEST/deploy/proxy"
cat > "$DEST/deploy/proxy/usher.conf" <<USHER
# SeedWeb usher edge: TLS on 8443, application on 127.0.0.1:${APP_PORT}.
# usher's pure-Seed TLS signer requires an ECDSA P-256 certificate/key pair.
version 2
max_body 65536
listen_addr 127.0.0.1
route / 127.0.0.1 ${APP_PORT}
listen_tls 8443 /etc/seedweb/tls/cert.pem /etc/seedweb/tls/key.pem
USHER
cat > "$DEST/deploy/proxy/nginx.conf" <<NGINX
# SeedWeb nginx edge: TLS on 8443, application on 127.0.0.1:${APP_PORT}.
# Forwarding headers are overwritten (never appended from client input).
worker_processes 1;
pid /tmp/seedweb-nginx.pid;
events { worker_connections 1024; }
http {
  access_log off;
  error_log /dev/stderr warn;
  server {
    listen 8443 ssl;
    listen [::]:8443 ssl;
    server_name localhost;
    ssl_certificate /etc/seedweb/tls/cert.pem;
    ssl_certificate_key /etc/seedweb/tls/key.pem;
    ssl_protocols TLSv1.3;
    client_max_body_size 64k;
    location / {
      proxy_pass http://127.0.0.1:${APP_PORT};
      proxy_http_version 1.1;
      proxy_set_header Host \$host;
      proxy_set_header X-Real-IP \$remote_addr;
      proxy_set_header X-Forwarded-For \$remote_addr;
      proxy_set_header X-Forwarded-Proto \$scheme;
    }
  }
}
NGINX
cat > "$DEST/deploy/proxy/httpd.conf" <<HTTPD
# SeedWeb Apache httpd edge: TLS on 8443, application on 127.0.0.1:${APP_PORT}.
# Adjust ServerRoot/LoadModule paths to the distribution's httpd layout.
ServerRoot /usr/local/apache2
Listen 8443
LoadModule mpm_event_module modules/mod_mpm_event.so
LoadModule authz_core_module modules/mod_authz_core.so
LoadModule unixd_module modules/mod_unixd.so
LoadModule proxy_module modules/mod_proxy.so
LoadModule proxy_http_module modules/mod_proxy_http.so
LoadModule headers_module modules/mod_headers.so
LoadModule socache_shmcb_module modules/mod_socache_shmcb.so
LoadModule ssl_module modules/mod_ssl.so
ServerName localhost
PidFile /tmp/seedweb-httpd.pid
ErrorLog /dev/stderr
LogLevel warn
Mutex default:/tmp
SSLSessionCache "shmcb:logs/ssl_scache(512000)"
SSLSessionCacheTimeout 300

<VirtualHost *:8443>
  ServerName localhost
  SSLEngine on
  SSLCertificateFile /etc/seedweb/tls/cert.pem
  SSLCertificateKeyFile /etc/seedweb/tls/key.pem
  SSLProtocol -all +TLSv1.3
  LimitRequestBody 65536
  ProxyAddHeaders Off
  ProxyPreserveHost On
  ProxyPass / http://127.0.0.1:${APP_PORT}/
  ProxyPassReverse / http://127.0.0.1:${APP_PORT}/
  # Overwrite forwarding headers instead of appending client-supplied ones.
  RequestHeader set X-Forwarded-Proto "https"
  # Loopback reference proxy: overwrite with the local proxy address.
  RequestHeader set X-Forwarded-For "127.0.0.1"
  RequestHeader set X-Forwarded-Host "%{HTTP_HOST}e"
</VirtualHost>
HTTPD
cat > "$DEST/deploy/proxy/Caddyfile" <<CADDY
# SeedWeb Caddy edge: TLS on 8443, application on 127.0.0.1:${APP_PORT}.
# Replace the certificate paths with your own (or use automatic HTTPS with a
# public domain). http_port stays unprivileged for rootless operation.
{
	admin localhost:2021
	http_port 8080
	https_port 8443
}
localhost:8443 {
	tls /etc/seedweb/tls/cert.pem /etc/seedweb/tls/key.pem
	request_body {
		max_size 64KB
	}
	reverse_proxy 127.0.0.1:${APP_PORT}
}
CADDY
cat > "$DEST/deploy/proxy/README.md" <<'PROXYDOC'
# Reverse proxy deployment

Reference TLS-terminating reverse proxy configurations for the generated
SeedWeb starter. Each terminates TLS on port 8443 (unprivileged; change to 443
if you can bind it) and forwards HTTP/1.1 to the application on
127.0.0.1:8081. Replace `/etc/seedweb/tls/cert.pem` and `key.pem` with your
certificate paths: usher's pure-Seed TLS signer requires an ECDSA P-256 pair.

Keep the application on loopback. When the proxy runs on the same host, set
`TRUSTED_PROXIES=127.0.0.1` and `COOKIE_SECURE=true` in config/identity.env
so the application trusts forwarded client addresses only from the proxy and
marks session cookies Secure. Proxy header, body and timeout limits must be at
least as restrictive as the application's configured limits.

Files: `usher.conf`, `nginx.conf`, `httpd.conf`, `Caddyfile`.
PROXYDOC

cd "$DEST"
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" pkg resolve .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" pkg install .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" pkg verify .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" check .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" build .
"$SEEDC" examples/auth_server/bootstrap.sd build/auth-bootstrap
"$SEEDC" examples/auth_server/link_identity.sd build/auth-link-identity
"$SEEDC" examples/route_params/main.sd build/route-params
chmod +x "build/$PROJECT_NAME" build/auth-bootstrap build/auth-link-identity build/route-params
echo "new-project: created $DEST"
echo "new-project: run $DEST/tools/auth-server.sh after configuring PostgreSQL"
echo "new-project: initial account helper is $DEST/tools/auth-bootstrap.sh"
echo "new-project: OIDC account-link helper is $DEST/tools/auth-link-identity.sh"
echo "new-project: schema migration helper is $DEST/tools/migrate.sh"

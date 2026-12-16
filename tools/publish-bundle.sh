#!/usr/bin/env bash
# Build and verify a versioned offline SeedWeb package bundle.
#
# Usage: bash tools/publish-bundle.sh [VERSION] [OUT_DIR]
#
# Produces OUT_DIR/seedweb-VERSION.tar.gz and its .sha256 sidecar containing
# packages/ (vendored seed-libs dependency closure), index.json, benchmarks.json,
# checksums.sha256, docs (PUBLISHING/MIGRATION/BENCHMARKS/CHANGELOG), LICENSE,
# and evidence/ (latest load/proxy/deploy/devtime benchmark records).
#
# The script then extracts the archive, verifies checksums, creates a clean
# consumer project against the extracted packages, runs seed_project
# pkg resolve/install/verify/check/build and the binary, and finally tampers
# with a package file to require pkg verify to reject the change.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WS="$(cd "$ROOT/../.." && pwd)"
SEED_LANG="${SEED_LANG:-$WS/seed-lang}"
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
SEEDDEPS="${SEEDDEPS:-$SEED_LANG/.build/seeddeps}"
SEEDPROJECT="${SEEDPROJECT:-$SEED_LANG/.build/seed_project}"
export SEED_ROOT="${SEED_ROOT:-$SEED_LANG}"
export SEED_LANG

VERSION="${1:-}"
OUT_INPUT="${2:-$ROOT/build/releases}"
mkdir -p "$OUT_INPUT"
OUT="$(cd "$OUT_INPUT" && pwd)"
if [ -z "$VERSION" ]; then
  VERSION="$(python3 - "$ROOT/seed.toml" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r'(?ms)^\[package\].*?^version\s*=\s*"([^"]+)"', text)
if not m:
    raise SystemExit("publish: seed.toml has no package version")
print(m.group(1))
PY
)"
fi
python3 - "$VERSION" <<'PY'
import re, sys
v = sys.argv[1]
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9.-]+)?", v):
    raise SystemExit("publish: version must be MAJOR.MINOR.PATCH[-prerelease]")
PY

TARBALL="$OUT/seedweb-$VERSION.tar.gz"
if [ -e "$TARBALL" ] && [ "${SEEDWEB_PUBLISH_OVERWRITE:-0}" != "1" ]; then
  echo "publish: refusing to overwrite existing $TARBALL (set SEEDWEB_PUBLISH_OVERWRITE=1)" >&2
  exit 1
fi
for tool in "$SEEDC" "$SEEDDEPS" "$SEEDPROJECT"; do
  [ -x "$tool" ] || { echo "publish: required Seed tool missing: $tool" >&2; exit 1; }
done

WORK="$(mktemp -d /tmp/opencode/seedweb-publish.XXXXXX)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

STAGE="$WORK/seedweb-$VERSION"
mkdir -p "$STAGE/packages" "$STAGE/docs" "$STAGE/evidence"

# --- package closure, index metadata, and package digests ------------------
PACKAGE_COUNT="$(python3 - "$ROOT" "$STAGE" "$VERSION" <<'PY'
import hashlib, json, os, re, shutil, sys
root, stage, version = sys.argv[1:4]
text = open(os.path.join(root, "seed.toml")).read()
in_deps = False
deps = []
for line in text.splitlines():
    s = line.strip()
    if s == "[dependencies]":
        in_deps = True
        continue
    if in_deps and s.startswith("["):
        break
    if not in_deps:
        continue
    m = re.match(r'([a-z0-9_]+)\s*=\s*"([^"]+)"', s)
    if m:
        name, rel = m.groups()
        src = os.path.join(root, rel)
        if not os.path.isfile(os.path.join(src, "seed.toml")):
            raise SystemExit(f"publish: dependency {name} has no seed.toml at {rel}")
        deps.append((name, src))
if not deps:
    raise SystemExit("publish: no dependencies found in seed.toml")

def package_field(pkg_toml, field):
    m = re.search(r'(?ms)^\[package\].*?^' + field + r'\s*=\s*"([^"]+)"',
                  pkg_toml)
    return m.group(1) if m else ""

def dir_digest(path):
    h = hashlib.sha256()
    files = []
    for dp, _, fns in os.walk(path):
        for fn in fns:
            full = os.path.join(dp, fn)
            if os.path.islink(full):
                raise SystemExit("publish: symlink in package: " + full)
            rel = os.path.relpath(full, path).replace(os.sep, "/")
            files.append((rel, full))
    for rel, full in sorted(files):
        h.update(rel.encode("utf-8") + b"\0")
        with open(full, "rb") as fh:
            h.update(fh.read())
    return h.hexdigest()

entries = []
for name, src in deps:
    dest = os.path.join(stage, "packages", name)
    shutil.copytree(src, dest,
                    ignore=shutil.ignore_patterns(".seed-vendored"))
    pkg_toml = open(os.path.join(dest, "seed.toml")).read()
    pname = package_field(pkg_toml, "name")
    pversion = package_field(pkg_toml, "version")
    if pname != name:
        raise SystemExit(f"publish: package name mismatch for {name}: {pname}")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9.-]+)?", pversion):
        raise SystemExit(f"publish: invalid version for {name}: {pversion}")
    entries.append({
        "name": name,
        "version": pversion,
        "path": "packages/" + name,
        "digest": dir_digest(dest),
    })
index = {
    "format": 1,
    "release": "seedweb",
    "version": version,
    "experimental": True,
    "license": "MIT",
    "compatibility_policy": "docs/VERSIONING.md (proposal pending approval)",
    "packages": entries,
}
with open(os.path.join(stage, "index.json"), "w") as fh:
    json.dump(index, fh, indent=2, sort_keys=True)
    fh.write("\n")
print(len(entries))
PY
)"

cp "$ROOT/docs/PUBLISHING.md" "$STAGE/docs/PUBLISHING.md"
cp "$ROOT/docs/MIGRATION.md" "$STAGE/docs/MIGRATION.md"
cp "$ROOT/docs/BENCHMARKS.md" "$STAGE/docs/BENCHMARKS.md"
cp "$ROOT/docs/CHANGELOG.md" "$STAGE/docs/CHANGELOG.md"
cp "$ROOT/docs/APPROVALS.md" "$STAGE/docs/APPROVALS.md"
cp "$ROOT/LICENSE" "$STAGE/LICENSE"

# --- benchmark evidence (required for publication) -------------------------
for name in load-latest proxy-matrix-latest deploy-validation-latest pg-concurrency-latest pg-migrations-latest upgrade-llm-latest http-hardening-latest oidc-proxy-latest ipv6-listener-latest generated-oidc-latest jwks-concurrency-latest; do
  [ -f "$ROOT/build/$name.txt" ] || {
    echo "publish: missing benchmark evidence build/$name.txt;" \
         "run the corresponding tool first" >&2
    exit 1
  }
  cp "$ROOT/build/$name.txt" "$STAGE/evidence/$name.txt"
done
DEVTIME_RECORD="$WS/seed-bench/devtime/results/RERUN-2026-12-16.md"
[ -f "$DEVTIME_RECORD" ] || {
  echo "publish: missing devtime record $DEVTIME_RECORD" >&2
  exit 1
}
cp "$DEVTIME_RECORD" "$STAGE/evidence/devtime-rerun.md"

python3 - "$STAGE" "$VERSION" <<'PY'
import json, os, re, sys
stage, version = sys.argv[1], sys.argv[2]

def tokens(text):
    return dict(re.findall(r'([A-Za-z0-9_]+)=([^\s]+)', text))

load_text = open(os.path.join(stage, "evidence", "load-latest.txt")).read()
concurrency_text = open(os.path.join(stage, "evidence",
                                       "pg-concurrency-latest.txt")).read()
hardening_text = open(os.path.join(stage, "evidence",
                                   "http-hardening-latest.txt")).read()
oidc_proxy_text = open(os.path.join(stage, "evidence",
                                    "oidc-proxy-latest.txt")).read()
ipv6_listener_text = open(os.path.join(stage, "evidence",
                                       "ipv6-listener-latest.txt")).read()
generated_oidc_text = open(os.path.join(stage, "evidence",
                                        "generated-oidc-latest.txt")).read()
jwks_concurrency_text = open(os.path.join(stage, "evidence",
                                          "jwks-concurrency-latest.txt")).read()
pg_migrations_text = open(os.path.join(stage, "evidence",
                                        "pg-migrations-latest.txt")).read()
upgrade_llm_text = open(os.path.join(stage, "evidence",
                                      "upgrade-llm-latest.txt")).read()
proxy_lines = []
for line in open(os.path.join(stage, "evidence",
                               "proxy-matrix-latest.txt")):
    line = line.strip()
    if line.startswith("proxy="):
        proxy_lines.append(tokens(line))
deploy_text = open(os.path.join(stage, "evidence",
                               "deploy-validation-latest.txt")).read()
deploy = {}
for line in deploy_text.splitlines():
    if "=" in line:
        k, v = line.split("=", 1)
        deploy[k.strip()] = v.strip()
bench = {
    "format": 1,
    "release": "seedweb",
    "version": version,
    "evidence": {
        "devtime_rerun": "evidence/devtime-rerun.md",
        "load": "evidence/load-latest.txt",
        "proxy_matrix": "evidence/proxy-matrix-latest.txt",
        "deploy_validation": "evidence/deploy-validation-latest.txt",
        "pg_concurrency": "evidence/pg-concurrency-latest.txt",
        "http_hardening": "evidence/http-hardening-latest.txt",
        "oidc_proxy": "evidence/oidc-proxy-latest.txt",
        "ipv6_listener": "evidence/ipv6-listener-latest.txt",
        "generated_oidc": "evidence/generated-oidc-latest.txt",
        "jwks_concurrency": "evidence/jwks-concurrency-latest.txt",
        "pg_migrations": "evidence/pg-migrations-latest.txt",
        "upgrade_llm": "evidence/upgrade-llm-latest.txt",
    },
    "load": tokens(load_text),
    "proxy_matrix": proxy_lines,
    "deploy_validation": deploy,
    "pg_concurrency": tokens(concurrency_text),
    "http_hardening": tokens(hardening_text),
    "oidc_proxy": oidc_proxy_text.strip().splitlines(),
    "ipv6_listener": tokens(ipv6_listener_text),
    "generated_oidc": generated_oidc_text.strip().splitlines(),
    "jwks_concurrency": jwks_concurrency_text.strip().splitlines(),
    "pg_migrations": pg_migrations_text.strip().splitlines(),
    "upgrade_llm": upgrade_llm_text.strip().splitlines(),
    "devtime_note": "Reproducible measurements rerun 2026-12-16; "
                    "wall-clock comparison remains 2026-12-05 pending "
                    "fresh isolated executor sessions per PROTOCOL.md",
}
with open(os.path.join(stage, "benchmarks.json"), "w") as fh:
    json.dump(bench, fh, indent=2, sort_keys=True)
    fh.write("\n")

# File-level checksums for the entire bundle (checksums.sha256 excluded).
import hashlib
rows = []
for dp, _, fns in os.walk(stage):
    for fn in fns:
        full = os.path.join(dp, fn)
        rel = os.path.relpath(full, stage).replace(os.sep, "/")
        if rel == "checksums.sha256":
            continue
        h = hashlib.sha256()
        with open(full, "rb") as fh:
            for chunk in iter(lambda: fh.read(65536), b""):
                h.update(chunk)
        rows.append((h.hexdigest(), rel))
with open(os.path.join(stage, "checksums.sha256"), "w") as fh:
    for digest, rel in sorted(rows, key=lambda r: r[1]):
        fh.write(f"{digest}  {rel}\n")
PY

# --- reproducible tarball + checksum sidecar ------------------------------
tar --sort=name --mtime='UTC 2020-01-01' --owner=0 --group=0 --numeric-owner \
  -czf "$TARBALL" -C "$WORK" "seedweb-$VERSION"
( cd "$OUT" && sha256sum "$(basename "$TARBALL")" \
  > "$(basename "$TARBALL").sha256" )

# --- verify extraction and build a clean consumer --------------------------
VERIFY="$WORK/verify"
CONSUMER="$WORK/consumer"
mkdir -p "$VERIFY" "$CONSUMER/src"
( cd "$OUT" && sha256sum -c "$(basename "$TARBALL").sha256" >/dev/null )
tar -xzf "$TARBALL" -C "$VERIFY"
( cd "$VERIFY/seedweb-$VERSION" && sha256sum -c checksums.sha256 >/dev/null )

python3 - "$VERIFY/seedweb-$VERSION" "$CONSUMER" <<'PY'
import json, os, shutil, sys
bundle, consumer = sys.argv[1:3]
index = json.load(open(os.path.join(bundle, "index.json")))
lines = ["[package]", 'name = "consumer_app"', 'version = "0.1.0"',
         'kind = "bin"', "", "[dependencies]"]
for pkg in index["packages"]:
    src = os.path.join(bundle, pkg["path"])
    dest = os.path.join(consumer, "src", pkg["name"])
    shutil.copytree(src, dest)
    lines.append('%s = "src/%s"' % (pkg["name"], pkg["name"]))
with open(os.path.join(consumer, "seed.toml"), "w") as fh:
    fh.write("\n".join(lines) + "\n")
PY

cat > "$CONSUMER/src/main.sd" <<'CONSUMER_MAIN'
import "web_framework/src/web_framework.sd";
import "web_template/src/web_template.sd";
import "persist/src/persist.sd";

fn main() {
  let methods = List[string]();
  let paths = List[string]();
  let handlers = List[string]();
  let permissions = List[string]();
  if !web_framework_route_add(ref methods, ref paths, ref handlers,
      ref permissions, "GET", "/items/:id", "items.show", "items.read") {
    die("consumer route registration failed");
  }
  let guest = List[string]();
  if web_framework_route_resolve(methods, paths, handlers, permissions, "GET",
      "/items/7", guest) != -2 {
    die("consumer RBAC denial failed");
  }
  let reader = List[string]();
  push(ref reader, "items.read");
  if web_framework_route_resolve(methods, paths, handlers, permissions, "GET",
      "/items/7", reader) != 0 {
    die("consumer route resolution failed");
  }
  let keys = List[string]();
  let values = List[string]();
  push(ref keys, "title"); push(ref values, "<Published>");
  push(ref keys, "show"); push(ref values, "1");
  let rendered = "";
  if !web_template_render("{{#if show}}Hello {{title}}{{/if}}", keys, values,
      ref rendered) {
    die("consumer template render failed");
  }
  if rendered != "Hello &lt;Published&gt;" {
    die("consumer template output mismatch: " + rendered);
  }
  let error = "";
  let handle = db_open_sqlite(":memory:", ref error);
  if db_backend_name(handle.backend) != "sqlite" {
    die("consumer persist open failed: " + error);
  }
  let socket = db_dummy_socket();
  let created = db_exec(ref handle, ref socket,
      "create table consumer_items (id integer primary key)");
  if !db_result_ok(ref created) { die("consumer persist exec failed"); }
  let closed = db_close(ref handle, socket);
  if !closed { die("consumer persist close failed"); }
  print("consumer ok");
}
CONSUMER_MAIN

(
  cd "$CONSUMER"
  export SEEDC SEEDDEPS SEEDPROJECT
  "$SEEDPROJECT" pkg resolve . >/dev/null
  "$SEEDPROJECT" pkg install . >/dev/null
  "$SEEDPROJECT" pkg verify . >/dev/null
  "$SEEDPROJECT" check . >/dev/null
  "$SEEDPROJECT" build . >/dev/null
)
BIN="$CONSUMER/build/consumer_app"
[ -x "$BIN" ] || {
  echo "publish: consumer build did not produce build/consumer_app" >&2
  exit 1
}
OUTPUT="$("$BIN")"
[ "$OUTPUT" = "consumer ok" ] || {
  echo "publish: consumer output mismatch: $OUTPUT" >&2
  exit 1
}

# Tamper with a published package file; the consumer lock must reject it.
printf '\n// tampered after publish\n' >> \
  "$CONSUMER/src/web_template/src/web_template.sd"
if ( cd "$CONSUMER" && "$SEEDPROJECT" pkg verify . >/dev/null 2>&1 ); then
  echo "publish: tampered package content was accepted by pkg verify" >&2
  exit 1
fi
echo "publish: tamper detection ok"

TAR_SHA="$(cut -d' ' -f1 "$TARBALL.sha256")"
{
  echo "publish-bundle $(date -Is)"
  echo "version=$VERSION"
  echo "artifact=$TARBALL"
  echo "sha256=$TAR_SHA"
  echo "packages=$PACKAGE_COUNT"
  echo "checksums=verified"
  echo "consumer=resolve/install/verify/check/build/runtime ok"
  echo "tamper_detection=rejected"
  echo "benchmarks=devtime,load,proxy_matrix,deploy_validation,pg_concurrency,pg_migrations,upgrade_llm,http_hardening,oidc_proxy,ipv6_listener,generated_oidc,jwks_concurrency"
} | tee "$ROOT/build/publish-latest.txt"
echo "publish: ok ($VERSION) -> $TARBALL"

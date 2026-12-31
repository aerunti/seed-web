# Versioned package publication

> Status: experimental offline bundles. `tools/publish-bundle.sd` still targets
> the pre-pin vendored `src/<name>` layout and has not been ported to the
> pinned `seed-libs` git dependency (`seed.toml`/`seed.lock`/`src/deps/`). The compatibility policy in
> `VERSIONING.md` is still a proposal awaiting product-owner approval; these
> bundles are **not** a stable public-release promise. Do not publish them to a
> public registry or tag a stable release until the release gates and external
> audit are complete.

## Producing a bundle

```sh
seed tools/publish-bundle.sd [VERSION] [OUT_DIR]
```

`VERSION` defaults to the version declared in `seed.toml` (currently `0.1.0`).
`OUT_DIR` defaults to `build/releases`. The command:

1. Reads the package dependencies declared in `seed.toml` and copies each
   vendored package from `src/<name>` into `packages/<name>` of a staging
   directory, checking that every dependency has its own `seed.toml`.
2. Adds `index.json` (release name/version, experimental flag, and one entry per
   package with name, package version, path, and a deterministic directory
   digest), `benchmarks.json` (structured summary of the benchmark evidence),
   `docs/` (`PUBLISHING.md`, `MIGRATION.md`, `BENCHMARKS.md`, `CHANGELOG.md`),
   `LICENSE`, and `evidence/` with the raw latest load/proxy/deploy/devtime
   records.
3. Writes `checksums.sha256` for every file in the bundle (excluding the
   checksum file itself), creates `seedweb-<VERSION>.tar.gz` with normalized
   archive metadata, and writes its `.sha256` sidecar.
4. Extracts the tarball into a temporary verification directory, runs
   `sha256sum -c` against both the archive sidecar and `checksums.sha256`, and
   builds a fresh consumer project that copies the published packages into its
   `vendor/` directory, resolves/installs/verifies the lockfile with
   `seed_project pkg`, compiles, runs, and checks its output.
5. Tampers with one published package file in the temporary copy and requires
   `seed_project pkg verify` to fail, proving the lock detects changed package
   content.

Publication refuses to overwrite an existing `seedweb-<VERSION>.tar.gz` unless
`SEEDWEB_PUBLISH_OVERWRITE=1` is set, so a version artifact is immutable by
default.

## Consumer resolution and verification

Extract the bundle where the application can read it (for example a local
artifact directory), copy or mount the package directories under the
application (`vendor/<name>` in the example below), and list them in
`seed.toml`:

```toml
[package]
name = "my_app"
version = "0.1.0"
kind = "bin"

[dependencies]
http = "vendor/http"
web_framework = "vendor/web_framework"
web_template = "vendor/web_template"
```

Then resolve, install, verify, check, and build with the Seed project tools:

```sh
SEEDC=... SEEDDEPS=... SEEDPROJECT=... "$SEEDPROJECT" pkg resolve .
"$SEEDPROJECT" pkg install .
"$SEEDPROJECT" pkg verify .
"$SEEDPROJECT" check .
"$SEEDPROJECT" build .
```

`seed.lock` records package versions and file digests from the resolved
packages; keep it with the application. `pkg verify` refuses content that no
longer matches the lock. `sha256sum -c checksums.sha256` inside the extracted
bundle independently verifies the whole release. Package dependencies are
path-based in the current toolchain: a version is selected by choosing the
bundle artifact (and recorded in `index.json` / `seed.lock`), not by a network
resolver. A public registry client is future work; upload is an explicit manual
artifact-publication step after approval.

## Bundle layout

```
seedweb-<VERSION>/
  index.json             release metadata + package paths/versions/digests
  benchmarks.json        structured benchmark summary
  checksums.sha256       sha256sum-compatible file checksums
  docs/                  PUBLISHING, MIGRATION, BENCHMARKS, CHANGELOG
  evidence/              raw latest load/proxy/concurrency/migrations/upgrade-llm/hardening/oidc/jwks/ipv6/generated/deploy/devtime records
  LICENSE
  packages/<name>/       vendored package directories (each with seed.toml)
```

The package directory digest is SHA-256 over the sorted `relative-path + '\0' +
file-content` stream for every regular file in the package; `checksums.sha256`
lists every bundle file individually. The tarball sidecar is
`seedweb-<VERSION>.tar.gz.sha256`.

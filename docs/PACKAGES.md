# Consuming SeedWeb packages

SeedWeb capabilities are Seed libraries. Applications can depend on only the
packages they use; the project scaffold is optional and is not required at
runtime.

## Development from a shared workspace

When an application and the Seed libraries are checked out side by side, list
the package directories as path dependencies in the application's `seed.toml`.
For a minimal HTTP application using routing and localization:

```toml
[package]
name = "my_app"
version = "0.1.0"
kind = "bin"

[dependencies]
http = "../seed-libs/http"
i18n = "../seed-libs/i18n"
web_framework = "../seed-libs/web_framework"
```

For example, the application source can import the package modules directly:

```seed
import "http/src/http.sd";
import "i18n/src/i18n.sd";
import "web_framework/src/web_framework.sd";
```

This keeps the application dependent on the public package APIs rather than on
the SeedWeb scaffold. Add persistence, authentication, templates, or OIDC
packages only when the application needs them. Package READMEs describe each
API and its dependencies.

Resolve and verify dependencies with the Seed project tools before compiling:

```sh
seeddeps resolve .
seeddeps install .
seeddeps verify .
seedc src/main.sd build/my_app
```

A path dependency requires the referenced checkout to be present at build time.
The generated lockfile records resolved dependency content for verification;
keep it with the application.

## Reproducible application dependencies

SeedWeb declares `seed-libs` as a pinned git dependency in `seed.toml`:

```toml
[dependencies.seedlibs]
git = "https://github.com/aerunti/seed-libs"
tag = "v0.1.1"
```

`seed pkg resolve` fetches it into `src/deps/seedlibs` and writes every file
hash to `seed.lock`; `install`, `verify` and builds never touch the network.
Commit `seed.toml` and `seed.lock`, and ignore `src/deps/` and `.seed/`.
Updating the dependency means changing `tag`/`rev`, re-running `seed pkg
resolve`/`seed pkg install`, reviewing the lock diff and rebuilding. A lockfile
proves which source was used; it does not imply a compatibility guarantee.

## Current distribution status

The reusable packages live in `seed-libs` and are consumed as the pinned git
dependency above (or local path dependencies during development). Independent consumer examples
in these packages demonstrate their public APIs without depending on the SeedWeb
scaffold:

- `seed-libs/web_framework/examples/route_dispatch.sd`
- `seed-libs/web_auth/examples/local_auth_tokens.sd`
- `seed-libs/web_auth_oidc/examples/authorization_request.sd`
- `seed-libs/web_auth_oidc_config/examples/load_config.sd`
- `seed-libs/web_modules_postgres_libpq/examples/migrate_modules.sd`

Versioned offline bundles can be produced and verified with
`tools/publish-bundle.sd` (see `PUBLISHING.md`): the artifact contains the
dependency package closure, `index.json` with versions and digests,
`checksums.sha256`, migration/publication/benchmark docs, and evidence; a clean
consumer project is built against the extracted bundle during verification.
There is no public network package registry or approved stable compatibility
policy yet — the proposal in `VERSIONING.md` remains under review, and the
current experimental `0.1.0` bundles are not a stable API promise.

The SeedWeb composite package and `tools/new-project.sd` are conveniences for
starting an application. Existing applications can use individual
`seed-libs` packages without adopting that scaffold.

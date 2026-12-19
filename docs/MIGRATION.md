# Migration guide

> Status: 0.x experimental. Before 1.0, no source, module-contract,
> database-migration, or REST compatibility is guaranteed between versions; a
> breaking change must update the changelog, technical specification, migration
> notes, and pilot impact together. The compatibility policy in `VERSIONING.md`
> remains a proposal.

## Upgrading to a published 0.1.0 bundle

1. **Back up first.** Keep the current release binary, configuration, database
   backup, and `.pgpass`/secrets. Database migrations only move forward;
   restoring a backup is the rollback path when a forward migration cannot be
   undone. Validate restore drills with `tools/db-backup-drill.sd all`.
2. **Verify the artifact.** Check `seedweb-<VERSION>.tar.gz.sha256`, extract
   the bundle, and run `sha256sum -c checksums.sha256` inside it. Compare its
   `index.json` package versions with the versions currently used by the
   application.
3. **Resolve in a clean consumer.** Copy the new `packages/<name>` directories
   into the application's dependency paths (or replace the vendored snapshot),
   run `seed_project pkg resolve .` and `pkg install .`, review the `seed.lock`
   diff, then run `pkg verify .`. Never hand-edit `seed.lock`; keep it with
   the application. The publication script validates this flow on a fresh
   consumer and confirms tampering fails verification.
4. **Review behavior changes.** Read `CHANGELOG.md`, this guide, and
   `docs/SPECS.md`. Check middleware/dispatch contracts, template syntax
   (`{{#if}}`, `{{#each}}`, partials), response security headers, input helpers,
   and the persist contract (pooling, statement timeouts, prepared statements).
5. **Apply schema migrations explicitly.** Run the generated `tools/migrate.sd`
   from the candidate release after the backup. Applied migration SQL is
   immutable (SHA-256 fingerprints reject edits); create a new forward migration
   instead of changing an applied one. Never point an older binary at a newer
   schema without verifying compatibility or restoring the backup.
6. **Re-check deployment configuration.** Proxy reference configs now include
   aligned 64 KiB body limits (`max_body`, `LimitRequestBody`, `request_body`),
   Apache single overwritten `X-Forwarded-For` with `ProxyAddHeaders Off`, and a
   dedicated Caddy admin listener (`localhost:2021`). Update deployment configs
   from the bundle examples and rerun `tools/proxy-suite.sd all` and
   `tools/load-test.sd` for the target host.
7. **Smoke test and roll back on failure.** Verify `/health/live`,
   `/health/ready`, login/logout with CSRF, and the primary business route. If
   rollback is needed, restore the previous binary/configuration and, if the
   schema changed incompatibly, restore the database backup to a recovery
   target following the approved recovery plan.

## Compatibility stages

- **0.x (current):** experimental; breaking changes allowed with changelog,
  specification, and migration notes updated together. Keep route/API versioning
  separate; existing `/api/v1` endpoints must not silently change shape.
- **From 1.0, if `VERSIONING.md` is approved:** Semantic Versioning for published
  packages and public module contracts; REST APIs versioned separately with
  deprecation before removal; database migrations forward-only with documented
  source-to-target upgrade paths and backup-based recovery; security fixes may
  change behavior and must document impact and mitigation.
- **Database/proxy support migration:** PostgreSQL remains the primary
  production target; neutral persist adapters cover MySQL/MariaDB and SQLite
  with documented limits (MySQL DDL implicit commit, SQLite single-writer
  `WAL`/`busy_timeout`). Mobile/removed proxy directives require configuration
  validation against `tools/proxy-suite.sd`. Older tables/rows lacking
  fingerprints remain legacy until migrated by a new forward migration.

## Rollback notes

Binary rollback alone does not reverse a migration. Restore the previous
binary only when it is compatible with the current schema; otherwise restore the
database backup to a separate recovery database, verify it with the restored
application release, and switch through a reviewed maintenance procedure.

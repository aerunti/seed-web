# Release Checklist

SeedWeb has an experimental implementation and a proposed policy in VERSIONING.md; product-owner approval and release validation are still pending. The project is not ready for a framework release.

## Code and quality

- [ ] Reviewed commit and clean working tree.
- [ ] seed check, seed build, and seed test pass on a clean Linux x86-64 checkout.
- [ ] Integration and e2e tests pass with documented service versions.
- [ ] Dependencies reviewed and lockfile intentionally updated.

## Documentation and compatibility

- [ ] README, PRD, specification, roadmap, and decisions describe the release.
- [ ] Changelog contains a dated version section.
- [x] Proposed migration and compatibility policy documented in VERSIONING.md.
- [ ] Product owner approves the policy and the supported upgrade path is verified.
- [ ] Deployment, update, backup, and restore guides verified. A draft is available in `DEPLOYMENT.md`; runtime and recovery validation remain open.
- [ ] English code documentation and Portuguese Codekeep localization checked.

## Security and operations

- [ ] No secrets in source or release artifacts.
- [ ] Authentication, authorization, CSRF, and resource limits verified.
- [ ] Logs, health checks, and graceful shutdown verified.
- [ ] Rollback plan and owner identified.

## Publication

- [ ] Version reviewed on a clean commit.
- [ ] Linux artifact and checksums published where applicable; use
      `tools/publish-bundle.sd` for the experimental offline package bundle and
      include `docs/PUBLISHING.md`, `docs/MIGRATION.md`, and
      `docs/BENCHMARKS.md`.
- [ ] Post-publication smoke check completed.

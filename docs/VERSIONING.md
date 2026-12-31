# Package and compatibility policy

> Status: proposal for product-owner review. No stable compatibility promise has
> been approved, and SeedWeb is not ready for publication.

## Current package state

The root manifest declares the composite library package as seed_web version
0.1.0. This is an experimental package identifier, not a released artifact or
a stability guarantee. The implementation is assembled from separately versioned
packages in seed-libs.

seed.lock records exact dependency versions and file digests for reproducible
resolution. seed.toml pins seed-libs as a git dependency (tag or rev); seed pkg
resolve fetches it into src/deps/seedlibs and seed.lock pins every file hash.
For a reproducible checkout, commit seed.toml and seed.lock (not src/deps/),
update them together, then run dependency verification and a clean build. A
package version alone does not identify the source without the matching lock.

`tools/publish-bundle.sd` freezes the current dependency closure into an
experimental offline bundle (`seedweb-<version>.tar.gz` + `.sha256`): `index.json`
records each package version and directory digest, `checksums.sha256` covers
every bundle file, and `tools/publish-bundle.sd` builds and runs a clean subject
consumer plus verifies tamper rejection. Bundle verification still requires
explicit path dependencies in the consumer; a network registry/resolver and
stable compatibility guarantee are not implemented and remain gated by policy
approval and release/audit gates.

## Proposed compatibility stages

### Before 1.0

- Keep SeedWeb and its framework packages marked experimental.
- No source, module-contract, database-migration, or REST compatibility is
  guaranteed between 0.x versions.
- A breaking change may be made when the pilot needs it, but the changelog,
  technical specification, migration notes, and Codekeep impact must be updated
  in the same change.
- Keep route/API versioning separate from package versioning. Existing
  /api/v1 endpoints must not silently change shape within the pilot.

### From 1.0, if this proposal is accepted

- Use Semantic Versioning for published SeedWeb packages and public module
  contracts: patch releases fix defects without intentional API breaks; minor
  releases add backwards-compatible capabilities; major releases may remove or
  change public APIs and module contracts.
- Treat REST APIs as separately versioned contracts. Deprecate before removal
  within a major API version; publish breaking API changes under a new version.
- Database migration versions only move forward. A release documents the
  supported source-to-target upgrade path and any required operator action.
  Automatic schema downgrade is not promised. Restoring a backup is the
  recovery path when an upgrade must be rolled back.
- Security fixes may change behavior in any release and must explain the impact
  and mitigation in release notes.
- Publish a compatibility note and tested upgrade path for every stable release.

## Release gates

Before publishing 1.0, obtain product-owner approval for this policy and
complete the release checklist. Demonstrate an upgrade from the preceding
Codekeep schema with populated users, systems, memberships, and demands; verify
that permissions and audit history survive. Demonstrate backup and restore on
the documented Linux x86-64 environment. Verify from a clean checkout using the
committed seed.lock and pinned seed-libs tag/rev.


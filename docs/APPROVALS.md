# Open approvals, external audit, and external validation

This register lists every remaining roadmap item that cannot be closed by
local code/tests alone. None of these items is approved or accepted until the
responsible owner records the decision or external result. Do not create
release tags or publish releases while the approval/audit gates below are open.

| # | Required action | Owner / responsible party | Blocks ROADMAP item(s) | Acceptance evidence needed |
|---|---|---|---|---|
| A1 | Approve or revise the public packaging/versioning and compatibility policy, including compatibility stages in `VERSIONING.md` and replacement of manual vendor snapshots with reproducible package resolution/lock/digest. | Product owner | "Approve the public packaging/versioning and compatibility policy"; "Approve the compatibility stages in `docs/VERSIONING.md`..." | Recorded approval, updated policy documents, and policy-gate validation |
| A2 | Approve or revise ADR-0012 (separate Codekeep global account-administrator grant, bootstrap assignment, last-admin protection, auditable account status changes). | Product owner | "Approve or revise ADR-0012 and ADR-0013..."; "Complete the remaining Codekeep product work..."; "Add account administration..."; "Translate future account-administration and approval workflows..." | Recorded ADR decision and localized/CSRF-protected administration implementation with tests |
| A3 | Approve or revise ADR-0013 (new-system approval authority, proposer self-approval, single-owner deadlock). | Product owner | Same Codekeep product items as A2 | Recorded ADR decision and approval workflow implementation with tests |
| A4 | Confirm or reject the locale-precedence proposal (account preference, then `Accept-Language`, then `pt-BR`). | Product owner | "Confirm the locale-precedence proposal as a product decision." | Recorded product decision; translate future administration/approval workflows afterward |
| A5 | Confirm the production Entra ID/OIDC integration details with the customer's IT team (tenant, issuer, client registration, redirect URI, claims/signing, network/TLS, support owner). | Customer IT team and product owner | "Confirm Entra ID/OIDC configuration with the customer's IT team." | Written tenant/client configuration review and successful cross-organization login acceptance |
| A6 | Commission and complete an independent external security audit and release gates before any 0.2, 0.5, or 1.0 release; review clean-tree, MIT license, changelog, release notes, and audit findings. | Independent security auditor and product owner | "Complete an external security audit and release gates before 0.2, 0.5, and 1.0..." | Audit report, remediation review, and signed release-gate approval |
| A7 | Decide and implement the Seed language/runtime capability needed to thread a TLS session through MySQL packet exchange (one function owning the session locally), then add MySQL TLS tests. | Seed language/compiler owner and framework maintainer | "Close the MySQL TLS gap..." | Language change (or approved alternative), MySQL TLS connection/integration tests, and updated docs |
| A8 | Run fresh isolated executor sessions per language for a new wall-clock development-time comparison under `PROTOCOL.md` (n=1 per language, same prompt). | Benchmark operator (external isolated executors) | "Run fresh isolated executor sessions for a new wall-clock development-time comparison..." | New isolated session transcripts and updated wall-clock record |
| A9 | Validate production-scale load and target-environment operations: production hardware/proxy/TLS/DNS, systemd confinement, install/upgrade on the target distribution, backup retention, restore timing, and rollback plan. | Deployment/infrastructure owner and product owner | Remaining production load/operational validation item | Target-host load results, operational runbook sign-off, restore/rollback drill records |

## Completed local evidence supporting the remaining operational item

- Install upgrade and LLM-assisted workflow validation are complete locally:
  `tools/upgrade-llm-check.sd` records `build/upgrade-llm-latest.txt` (release 1
  data + backup, release 2 forward migration, checksum preservation, symlink
  switch, preserved session/demand, new route authorization, diff review,
  `tools/build.sd`, and `seed_web_test.sd`).
- Runtime/deploy local evidence: `build/load-latest.txt`,
  `build/deploy-validation-latest.txt`, `build/proxy-matrix-latest.txt`,
  `build/pg-concurrency-latest.txt`, and `build/pg-migrations-latest.txt`.
- A8 evidence prepared (not yet signed off): 2026-12-16 wall-clock rerun with
  four fresh isolated sessions per language, all 22/22 + perf, record
  `seed-bench/devtime/results/2026-12-16/COMPARISON.md`, artifacts
  `seed-bench/devtime/runs/2026-12-16/`; plus a Seed-only rerun under the
  SeedWeb-required guidance (`seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB.md`,
  `runs/2026-12-16-seedweb/`); and a Seed-only rerun with the SeedWeb skill
  `seed_web.md` (`seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB-SKILL.md`,
  `runs/2026-12-16-seedweb-skill/`); benchmark-operator acceptance remains
  pending.

## Rules

- The product owner owns A1-A4 and the product side of A5/A6/A9.
- The external security auditor owns A6; the customer IT team owns A5.
- The Seed language/compiler owner owns A7; the benchmark operator owns A8;
  the deployment/infrastructure owner owns A9.
- A checklist item closes only after its acceptance evidence is recorded in the
  repository; assistive agents may prepare evidence but do not approve or merge
  their own changes.

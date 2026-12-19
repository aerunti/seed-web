# SeedWeb benchmark registry

This is the framework-level benchmark record published with the SeedWeb
packages. Runtime language comparisons live in `seed-lang/docs/BENCHMARKS.md`;
development-time protocol limits live in `seed-lang/tests/devtime/PROTOCOL.md`.
All figures below are from this host unless stated otherwise and are regression
evidence, not universal capacity claims. Each suite gates error rates and/or
acceptance so a failing run stops the pipeline.

## Reproducible development-time measurements (2026-12-16)

Command:

```sh
make -C seed-lang bench-devtime-all
for lang in c go rust seed; do
  (cd seed-lang && SEED_ROOT="$PWD" SEED_LIBS=../seed-libs \
    .build/seed_devtime measure "$lang")
done
```

| Target | Acceptance | Perf 100k | Build cold / warm | Acceptance time | Source LOC | README lines |
|---|---:|---:|---:|---:|---:|---:|
| C | 22/22 | PASS 7 ms | 122 / 116 ms | 179 ms | 447 | 58 |
| Go | 22/22 | PASS 13 ms | 2298 / 42 ms | 197 ms | 645 (2 files) | 57 |
| Rust | 22/22 | PASS 12 ms | 242 / 240 ms | 173 ms | 290 | 54 |
| Seed | 22/22 | PASS 234 ms | 25 / 2 ms | 165 ms | 481 | 67 |

The reproducible rerun record is
`../../seed-bench/devtime/results/RERUN-2026-12-16.md`. A fresh wall-clock
rerun was executed on 2026-12-16 with four new isolated sessions (fresh
subagent context per language, same frozen spec, random order rust, seed, c,
go, external shell clock; host Void Linux 24 vCPU, 31 GiB RAM; DeepSeek V4.1
Flash 1214; gcc 14.2.1, go 1.27.4, rustc 1.100.1, seedc `019b1757`,
`seed-libs` `e9403482`): all four passed 22/22 and perf, with 1 build attempt
and 0 compile errors.

| Wall-clock rerun 2026-12-16 | Rust | C | Go | Seed |
|---|---:|---:|---:|---:|
| **wall time to delivery** | 1m33s (92.6 s) | **1m27s** (86.8 s) | 1m36s (95.9 s) | **2m24s** (144.3 s) |
| cold / warm build | 226 / 205 ms | 128 / 123 ms | 3.73 s / 43 ms | 34 / 32 ms |
| acceptance suite (22) | 264 ms | 273 ms | 302 ms | 258 ms |
| 100k-line run | 9 ms | **7 ms** | 14 ms | 142 ms |
| implementation LOC | 161 | 263 | 252 | 336 |
| own tests / lines | 12 / 36 | 9 / 56 | 7 / 167 | 7 / 63 |
| README lines | 44 | 47 | 60 | 50 |

Seed took ~57% longer than the mean of the other three despite the fastest
build; its SELFREPORT cites library/API friction (`Map` without `for (k,v)`,
no native sort, stderr via `unsafe`/`syscall`), not compile errors. The
2026-12-05 record (C 5m54s, Go 5m43s, Rust 5m17s, Seed 10m05s) remains a
historical baseline, not directly comparable in absolute time because host,
model build and harness differ. Full record and artifacts:
`../../seed-bench/devtime/results/2026-12-16/COMPARISON.md` and
`../../seed-bench/devtime/runs/2026-12-16/`. Caveats: n=1 per language; LLM
time is not human time; "no network" was instruction (not OS-blocked); Rust's
session included a harness-permission workaround from session setup (fixed
before the other sessions).

Update (same host/date): the guidance was revised to require `seed-web` in the
Seed devtime implementation, and Seed was re-run alone in a fresh isolated
session: 4m15s (255.5 s), 22/22, perf 88 ms, cold/warm build 244/240 ms, 315
implementation LOC, 19 own tests (158 lines), README 54 lines; it imports
`seed_web/web_framework/src/web_framework.sd` and calls
`web_framework_parse_positive_integer` for `--top`. Against the same-host
Rust/C/Go rows (1m27s–1m36s), Seed took ~2.8× their mean (~178% longer),
versus 2m24s before the SeedWeb requirement; the earlier Seed row remains
pre-guidance history. Record:
`../../seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB.md`; artifacts:
`../../seed-bench/devtime/runs/2026-12-16-seedweb/`.

Update 2: a fresh Seed session followed the SeedWeb skill
`spec/seed_web.md` (`seed-apps/seed-web/seed_web.md`). It delivered 22/22 +
perf in **1m35s (94.9 s)**, 62.8% faster than the 4m15s Seed+SeedWeb run and
inside the same-host Rust/C/Go cluster (1m27s–1m36s; ~3.4% above their mean).
Build cold/warm 241/236 ms, perf 144 ms, 217 implementation LOC, 12 own tests
(78 lines), README 59 lines. It used `web_framework_parse_positive_integer`
for `--top` and chose sorting (`sort_strings` + `sort_keys_by_count`). n=1 and
a simultaneous implementation-strategy change; record:
`../../seed-bench/devtime/results/2026-12-16/SEED-SEEDWEB-SKILL.md`;
artifacts: `../../seed-bench/devtime/runs/2026-12-16-seedweb-skill/`.

## Framework load — direct loopback

Command: `seed tools/load-test.sd` (8 clients × 400 requests, reference auth
server on PostgreSQL in Podman). Last run: 2026-12-16 (refreshed after listener refactor).

| Metric | Value |
|---|---:|
| Samples / ok / bad / err | 3200 / 3200 / 0 / 0 |
| Latency p50 / p95 / p99 | 11 / 13 / 14 ms |
| App RSS before / after / peak | 9 / 13 / 13 MiB |
| Slow-client fast request | 200 |
| Graceful SIGTERM shutdown with in-flight request | ok (clean exit) |

Gates: p95 ≤ 50 ms, peak RSS ≤ 512 MiB, errors ≤ 1%. Raw evidence:
`build/load-latest.txt`.

## Reverse-proxy matrix

Command: `seed tools/proxy-suite.sd all` (auth server + PostgreSQL in Podman;
health, login/CSRF with Secure cookies and logout, IPv6 client login via `::1`,
oversized header/body limits, reload with an in-flight partial request, TLS
load, backend-down/recovery reload through each proxy, and an edge->inner nginx
chain test with `TRUSTED_PROXIES=127.0.0.1,127.0.0.2`; login also sends
spoofed `X-Forwarded-Host`/`X-Forwarded-Proto` and requires relative
`Location: /` plus a `Secure` session cookie). Last run: 2026-12-16 (refreshed
after auth-server changes).

| Proxy | Samples / ok / bad / err | p50 / p95 / p99 | App peak RSS |
|---|---:|---:|---:|
| usher | 400 / 400 / 0 / 0 | 7 / 9 / 10 ms | 27 MiB |
| nginx | 400 / 400 / 0 / 0 | 8 / 10 / 10 ms | 27 MiB |
| Apache httpd | 400 / 400 / 0 / 0 | 7 / 11 / 15 ms | 27 MiB |
| Caddy | 400 / 400 / 0 / 0 | 8 / 10 / 11 ms | 28 MiB |

Gates: error rate ≤ 1%, p95 ≤ 1000 ms; oversized body rejected (413/400 or
connection close); reload in-flight request answered 200; IPv6 login 303;
dead backend returns 502/503/502/502 and recovers to 200 after reload; chain
`proxy-chain=edge->inner client=::1 login=303 ok`. Raw evidence:
`build/proxy-matrix-latest.txt`.

## Database contract, OIDC, and backup matrix

Command: `seed tools/db-integration.sd all` (SQLite embedded, PostgreSQL and
MySQL/MariaDB in disposable rootless Podman containers; driver suites,
`persist` contract including pool/prepared path, `web_auth_persist`,
`web_modules_persist`, and end-to-end OIDC against the local HTTPS provider
fixture). Status: **ok across SQLite, PostgreSQL, and MySQL**. Backup/restore
drill `seed tools/db-backup-drill.sd all` (dump, restore, exact content, tamper
detection) is **ok** on all three. Raw records are recreated by those commands
and summarized in `docs/ROADMAP.md` and `docs/CHANGELOG.md`.

## OIDC/SSO through the real auth server and proxy matrix

Command: `seed tools/oidc-proxy-check.sd` (local HTTPS OIDC fixture with PKCE,
state/nonce and authorization-code endpoint; fresh auth server per proxy).
Last run: 2026-12-16 — for nginx, usher, Apache httpd, and Caddy:
`oidc_start=302 authorize=302 callback=303 home=200 replay=400`; the callback
sets a Secure session cookie and replaying its state is refused. Raw evidence:
`build/oidc-proxy-latest.txt`. Generated-starter OIDC check
(`seed tools/generated-oidc-check.sd`): linked 302/302/303/200 with Secure
cookie, replay 400, unlinked 403 with no session; raw evidence
`build/generated-oidc-latest.txt`. Concurrent JWKS refresh-claim check
(`seed tools/pg-jwks-concurrency-check.sd 8`): fresh/cooldown/post-cooldown/
recooldown claim waves won 1/0/1/0; rotated-kid calls failed closed 8/8
inside cooldown; after cooldown one winner claimed at 3060 and stored key2
while 7 concurrent stale callers stayed fail-closed; expired cache with the
provider down returned rc=0; raw evidence
`build/jwks-concurrency-latest.txt`. Direct loopback listener check
(`seed tools/ipv6-listener-check.sd`): IPv6-only `listen_addr=[::1]:18296`,
peer `::1`, no-XFF 503, forwarded login 303, home 200, IPv4 closed; `dual`
bound `127.0.0.1:18296,[::1]:18296` with IPv4 login 303/200 and IPv6 login
303/200; raw evidence `build/ipv6-listener-latest.txt`.

## HTTP hardening: limits, slow client, large streamed response

Command: `seed tools/http-hardening-check.sd` (auth server with non-default
4096 B header, 2048 B body, 600 ms read, 5000 ms write limits). Last run:
2026-12-16 — invalid limits refused; oversized header/body rejected with 400;
slow client closed after 600 ms; authenticated streamed `/demandas/export`
returned 1,505,505 bytes / 301 lines with `Transfer-Encoding: chunked`, no
`Content-Length`, and server remained live. Raw evidence:
`build/http-hardening-latest.txt`.

## PostgreSQL migration ledger verification

Command: `seed tools/pg-migrations-check.sd` (disposable Podman PostgreSQL,
both wire and libpq drivers). Last run: 2026-12-16 — old ledgers without the
checksum column upgraded in place preserving legacy rows and accepted a
follow-up migration; tampered applied SQL was rejected on both drivers;
failing migrations rolled back DDL and ledger rows (`to_regclass` NULL,
0 ledger rows) and corrected retries applied. Raw evidence:
`build/pg-migrations-latest.txt`.

## PostgreSQL account status × session creation concurrency

Command: `seed tools/pg-concurrency-check.sd 300` (two parallel Seed processes
against Podman PostgreSQL; one flips the account deactivate/reactivate, the
other attempts session creation). Last run: 2026-12-16 — `toggled=300`,
`created=27`, `denied=273`, `active_sessions=0` after final deactivation,
`total_sessions=27`, `unexpected_errors=0`. Raw evidence:
`build/pg-concurrency-latest.txt`.

## Install upgrade and LLM-assisted change workflow

Command: `seed tools/upgrade-llm-check.sd` (disposable Podman PostgreSQL,
two generated project releases, and a small application change validated per
`docs/LLM_WORKFLOW.md`). Last run: 2026-12-16 — release 1 created user/demand
data and backed up with `pg_dump` (19,968 bytes); release 2 added forward
migration `demand-priority`, preserved the version 1 checksum and data
(users=1, demands=1), migrated explicitly, switched the `current` symlink,
kept the old session cookie valid (200), served summary as guest 401 then
signed-in `{"count":1}` / `{"count":2}`, and shut down cleanly. Diff review
covered only `src/main.sd` and `src/modules/demands.sd` with no secrets,
binaries, or vendored edits; `tools/build.sd` and `seed_web_test.sd`
check/compile/run passed. Human diff acceptance remains required. Raw
evidence: `build/upgrade-llm-latest.txt`.

## Generated deployment path

Command: `seed tools/deploy-validation.sd` (clean `new-project.sd` project,
`build.sd`, `migrate.sd`, `auth-bootstrap.sd`, `auth-server.sd`,
health/readiness/login, SIGTERM shutdown, PostgreSQL `pg_dump`/`pg_restore`
recovery database, and restart against the restored database). Last run:
2026-12-16 — primary and recovery routes 200, recovery preserved 1 account and
6 migration ledger rows, both shutdowns clean. Raw evidence:
`build/deploy-validation-latest.txt`.

## How to re-run for a release

1. Run the five commands above from `seed-apps/seed-web` on an idle host with
   `SEED_ROOT`/`SEED_LANG` pointing at the release toolchain.
2. Confirm the gates pass and refresh `build/*-latest.txt` plus the devtime
   record.
3. Run `seed tools/publish-bundle.sd <version> <out-dir>`; the bundle copies the
   docs, raw evidence, and a structured `benchmarks.json`, and verifies a fresh
   consumer project against the produced artifact.

# Local-auth helper example

This standalone Seed program composes `seed-libs/web_auth` and its
`seed-libs/password` dependency. It demonstrates password hashing and
verification, opaque session token issuance, digest-only storage, cookie
construction, and CSRF token generation.

It uses a demo password and in-memory values only. A real application must
store only the session digest with user id, expiry, and revocation state in its
database; load and revoke sessions per request; validate CSRF tokens on
state-changing routes; and rate-limit login attempts.

Build after resolving the pinned dependencies from the SeedWeb root (`seed pkg resolve && seed pkg install`):

```sh
/opt/sandbox/seed-lang/.build/seedc examples/auth/main.sd /tmp/seed-web-auth-example
chmod +x /tmp/seed-web-auth-example
/tmp/seed-web-auth-example
```

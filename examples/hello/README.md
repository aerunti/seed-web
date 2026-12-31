# SeedWeb Hello

This runnable example composes the SeedWeb route and authorization library with
`seed-libs/http`. It demonstrates request-scoped context, ordered middleware
dispatch using named app functions, exact route resolution to handlers,
short-circuit authorization, and a validated response serializer. It binds to
loopback and serves ten requests so it can be run without leaving a background
service behind. The `/demandas` route demonstrates
a protected route: anonymous requests receive HTTP 403 until an identity module
supplies `demand.read` to the request context.

From the SeedWeb project root on Linux:

```sh
seed pkg resolve && seed pkg install
/opt/sandbox/seed-lang/.build/seedc examples/hello/main.sd /tmp/seedweb-hello
chmod +x /tmp/seedweb-hello
/tmp/seedweb-hello 8080
```

In another terminal, request `http://127.0.0.1:8080/` or
`http://127.0.0.1:8080/demandas`. The latter is intentionally denied to the
anonymous identity.

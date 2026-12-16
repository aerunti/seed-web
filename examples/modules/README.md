# Module graph example

This example uses `WebModuleRegistry` to register the demands module before
identity, while declaring that demands requires identity. It adds the demands
permission, module-owned routes, and navigation links to one registry, then
validates the complete graph before use. Unknown dependencies, permission
ownership errors, route conflicts, and navigation mismatches are rejected.
Guests see only the public Login entry; users with `demands.read` also see
Demands. The example demonstrates explicit module metadata and menu filtering;
applications still use named functions to dispatch handlers and register
module migrations with `web_modules_postgres` using the returned startup order.

Compile from the SeedWeb project root on Linux:

    /opt/sandbox/seed-lang/.build/seedc examples/modules/main.sd /tmp/seedweb-modules
    chmod +x /tmp/seedweb-modules
    /tmp/seedweb-modules

The example also registers a permission key owned by `demands` and navigation
entries owned by `identity` and `demands`. Each link must match a route and its
permission. Menu indices are ordered by configured position, then filtered by
the current user's grants: guests see only Login; demand readers also see
Demands. The public API uses parallel typed lists because the current Seed
compiler does not support this owned metadata shape. Applications should build
the registry once during startup and keep route tables immutable while serving
requests.

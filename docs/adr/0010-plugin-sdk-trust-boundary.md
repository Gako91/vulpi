# ADR-0010: Plugin SDK, Lifecycle, and Trust Boundary

- **Status:** Accepted
- **Date:** 2026-12-12

## Context

Vulpi ships official non-reserved plugins (`fs`, `storage`, `http`, `log`,
`osinfo`, `i18n`, `localhost`, `oauth`, `power`, `connectivity`, `printing`,
`process_info`) and needs a unified V Plugin SDK contract for initialization,
dependency ordering, capability scoping, IPC command registration, testing, and
trust enforcement.

At the same time, Vulpi's security model (`ADR-0004`) is deny-by-default: a
plugin must never silently inherit capabilities it did not declare, and
untrusted plugins must never execute arbitrary in-process V code without
explicit sandboxing.

## Decision

1. **Canonical `plugins.Plugin` Interface (`plugins/plugins.v`):**
   - Every managed plugin implements:
     - `manifest() Manifest`
     - `init(mut ctx PluginContext) !`
     - `register_commands(mut router ipc.Router) !`
     - `shutdown() !`
2. **Capability-Scoped `PluginContext`:**
   - `PluginHost` computes `scope_permissions_for_manifest(manifest, host_perms)`
     before constructing `PluginContext`.
   - Any host `allow` rule for an undeclared capability is stripped (`*`
     expands only to capabilities declared in `manifest.capabilities`), while
     all host `deny` rules are preserved.
   - `PluginContext.require(cap)` checks both
     `manifest.require_capability(cap)` and `ctx.perms.check(...)`.
3. **Trust-Model Enforcement (`TrustPolicy`):**
   - In-process V plugins MUST declare `trusted: true` in their `Manifest`.
   - Under the default `TrustPolicy.strict_trusted`, any plugin with
     `trusted: false` fails closed at registration time
     (`PluginHost.register`).
   - Untrusted plugins with `sandboxed: true` are admitted only when a host
     explicitly configures `TrustPolicy.allow_sandboxed` to delegate them into
     an isolated execution boundary.
4. **Dependency-Ordered Lifecycle & Rollback:**
   - `PluginHost.resolve_load_order()` performs deterministic topological
     sorting over `Manifest.dependencies`, rejecting missing dependencies,
     self-dependencies, and cycles.
   - `PluginHost.init()` initializes plugins in dependency order and rolls
     back (shuts down already-initialized plugins in reverse order) if any
     `init` fails.
   - `PluginHost.shutdown()` shuts down plugins in reverse initialization
     order.
5. **`PluginTestHarness`:**
   - `PluginTestHarness` wires `PluginHost`, `ipc.Router`, and
     `capabilities.PermissionSet` so plugin authors can verify grant/deny
     behavior and lifecycle hooks deterministically without a live GUI window.

## Consequences

- Official and third-party V plugins share one lifecycle, dependency, and
  testing contract.
- Untrusted code cannot slip into the main application process by accident
  because `trusted` defaults to `false` and `PluginHost` fails closed.
- Reserved native capabilities owned by `@medvednikov` remain cleanly
  separated and untouched.

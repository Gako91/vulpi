# ADR-0004 Capabilities and IPC

Status: Accepted. Deny-by-default per window/command/origin, deny overrides
allow, expiry, path traversal denied. IPC `Router` fails closed on unknown
command, correlation by `id`.

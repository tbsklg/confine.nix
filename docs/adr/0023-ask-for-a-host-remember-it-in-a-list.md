# 23. Ask for a host; Always Allow is a line in network.allow

Date: 2026-11-30
Status: Accepted

## Context

With [22](0022-the-proxy-allows-only-listed-hosts.md), a host the env doesn't list is refused, and allowing it means reading the log, editing `confine.toml` and running `confine apply`. Seatbelt can't change a running profile, but the list lives in the proxy, outside the sandbox.

## Decision

When the program asks for an unlisted host on port 443 and confine was started from a terminal, a macOS dialog asks: Deny (the default), Allow Once or Always Allow. No answer in 60 seconds denies. Allow Once lasts the session, like `pfctl -T add`; Always Allow appends the host to `~/.confine/envs/<name>/network.allow`, like a pf table file, which the launcher reads at each start. One dialog is open at a time, and each host is asked about once per session. Without a terminal or a window server, confine refuses at once.

## Consequences

- A missing host is one click away, and works in the running session.
- `confine.toml` stays yours: confine only appends to its own list, and the program can't reach it.
- A program can ask for a misleading host, so the dialog shows the exact name, Deny is the default, and a denied host isn't asked about again.
- Rejected: editing `confine.toml`, a file you write; reading `network.allow` at `confine apply`, which would ask again until you apply; asking without a terminal, which would block scripts and CI; a switch to turn asking off.

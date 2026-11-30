# 22. The proxy allows only listed hosts

Date: 2026-11-30
Status: Accepted

Supersedes [17](0017-the-proxy-only-logs.md).

## Context

The proxy showed where the program connected, but the preset let it connect to any host on port 443, directly or through the proxy. Seatbelt can't filter by host name: `remote tcp` takes only `*` or `localhost` and a port.

## Decision

The sandbox may reach only the proxy, the gateway and the broker; every other IP connection is denied. The proxy relays a `CONNECT` only to a listed host on port 443 and answers `403` otherwise, logging the host. The list is the preset's `hosts` and `[network] allow` in `confine.toml`. An entry is a host, or with a leading dot a domain and its subdomains, as in `no_proxy`. There is no block list and no switch.

## Consequences

- The program reaches only the hosts the env names, and a refused host is in the log, ready to add.
- A program that ignores `HTTPS_PROXY` can't connect at all, and `env -u HTTPS_PROXY` no longer works around the proxy.
- A preset lists the hosts its program needs, so a typical env needs no `[network]`.
- Rejected: wildcards like `*.example.com`, which add syntax for what a leading dot already says; a block list, for the reasons in [12](0012-no-deny-list-adapters-are-marked-open.md); an off switch, which would make the safe path optional.

# 21. Man pages are built from the Markdown reference

Date: 2026-11-30
Status: Accepted

## Context

A command-line tool is expected to answer `man`, offline, as OpenBSD's and Apple's do. confine's reference was only Markdown, read on GitHub or the Pages site.

## Decision

The installed `confine` package includes `confine(1)`, `confine-client(1)` and `confine.toml(5)`, which pandoc builds from `docs/confine.md`, `docs/confine-client.md` and `docs/confine.toml.md`. The Markdown stays the one source.

## Consequences

- The reference reads the same on the web and in the terminal, and a doc change needs no second edit.
- Links become plain text, and a wide table can be wider than the terminal.
- Rejected: writing mdoc by hand, as OpenBSD does, because two sources drift apart.

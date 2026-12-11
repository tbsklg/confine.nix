# confine docs

[![tests](https://github.com/tbsklg/confine.nix/actions/workflows/sandbox.yml/badge.svg)](https://github.com/tbsklg/confine.nix/actions/workflows/sandbox.yml) [![version](https://img.shields.io/github/v/tag/tbsklg/confine.nix?sort=semver&label=version)](https://tbsklg.github.io/confine.nix/release-notes/)

confine runs a command-line program on macOS with only the access you grant it. What's new: [release notes](release-notes/README.md).

```
~/.confine/envs/<name>/confine.toml
   │ confine init
   ▼
confine-<name> ── starts gateway and broker, then the command
   │
   ▼
┌─ Seatbelt sandbox ───────────┐       outside, with your credentials
│                              │
│  program                     │── HTTP, no key ──▶ gateway ── adds key ──▶ API
│                              │── CONNECT ───────▶ proxy ──── allows ────▶ listed hosts
│  confine-client              │── JSON-RPC ──────▶ broker ─── runs ──────▶ glab, aws
│  project directory           │
│                              │
└──────────────────────────────┘
```

## Get started

[Set up an env](setup.md): install Nix and confine, create an env, run a command in it. Then change it, update it, or give a project its own.

## Guides

- [Reach an API](api.md): let a coding agent use a model API without seeing its key.
- [Give the program a tool](tools.md): run `glab`, `aws` or your own commands outside the sandbox.
- [Open a path](paths.md): let the program write a build cache or read a path outside the project.
- [Security limits](security.md): what the sandbox doesn't protect against.
- [Troubleshooting](troubleshooting.md)

## Reference

- [confine.toml](confine.toml.md), [confine](confine.md), [confine-client](confine-client.md), also as `man confine`
- [Debug log](logging.md)
- [confine in Nix](nix.md) and its [options](options.md): presets, gateways and adapters of your own

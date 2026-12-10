# confine.nix

[![tests](https://github.com/tbsklg/confine.nix/actions/workflows/sandbox.yml/badge.svg)](https://github.com/tbsklg/confine.nix/actions/workflows/sandbox.yml) [![version](https://img.shields.io/github/v/tag/tbsklg/confine.nix?sort=semver&label=version)](https://tbsklg.github.io/confine.nix/release-notes/)

Run a command-line program on macOS with only the access you grant it.

```sh
$ confine-blog ls ~/.ssh
ls: cannot open directory '/Users/you/.ssh': Operation not permitted
$ confine-blog touch notes.txt
```

- It reads and writes the project. Dot paths like `.git` are read-only.
- It connects only to the hosts you allow.
- API keys and tool logins stay outside the sandbox.

Apple Silicon only. Not a complete isolation boundary: see [Security limits](docs/README.md#security-limits).

## Install

You need [Nix](https://nixos.org/download) with flakes.

```sh
nix profile add github:tbsklg/confine.nix/stable
confine init blog
cd ~/code/blog && confine-blog
```

## Commands

| Command | Description |
|---|---|
| `confine init <name>` | Create an env in `~/.confine/envs/<name>/` |
| `confine apply <name>` | Install the env as its `confine.toml` says |
| `confine update <name>` | Pull newer confine and ports |
| `confine-<name> [command]` | Run a command in the sandbox |

## Documentation

- [Using confine](docs/README.md)
- [confine.toml](docs/confine.toml.md), [confine](docs/confine.md), [confine-client](docs/confine-client.md), also as `man confine`
- [Release notes](docs/release-notes/README.md), [Architecture decisions](docs/adr/README.md), [Development](docs/development.md)

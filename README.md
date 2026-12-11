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

Apple Silicon only. Not a complete isolation boundary: see [Security limits](docs/security.md).

## How confine works

- **Everything is denied unless a rule allows it.** A preset names what one program needs; there is no mode without one.
- **An env is a Nix build.** The program runs only what the env's closure contains, and the sandbox is built outside what it confines.
- **Credentials stay outside.** A gateway adds an API key, a broker runs your tools with your login, and secrets travel through pipes, never the environment.
- **The network is closed.** The program connects only through confine's proxy, only to the hosts you allow.
- **One command per env, no questions.** `confine-<name>` is the whole interface; `confine.toml` is the only thing you edit.
- **confine is mechanism, [confine-ports](https://github.com/tbsklg/confine-ports) is policy.** Presets, gateways and adapters live there.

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

- [confine docs](docs/README.md): setup, guides and reference
- [Release notes](docs/release-notes/README.md)
- [Hacking on confine](HACKING.md), [TODO](TODO.md)

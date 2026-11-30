# confine.nix

[![tests](https://github.com/tbsklg/confine.nix/actions/workflows/sandbox.yml/badge.svg)](https://github.com/tbsklg/confine.nix/actions/workflows/sandbox.yml) [![version](https://img.shields.io/github/v/tag/tbsklg/confine.nix?sort=semver&label=version)](https://tbsklg.github.io/confine.nix/release-notes/)

Run a command-line program on macOS with only the access you grant it.

```sh
$ confine-blog ls ~/.ssh
ls: cannot open directory '/Users/you/.ssh': Operation not permitted
$ confine-blog touch notes.txt  # the project is open to it
```

By default it can read and write the project, except dot paths like `.git`, and nothing else in your home. You grant more in `confine.toml`: packages, paths, the API it may reach. A Seatbelt profile denies everything else, and API keys and tool logins stay outside the sandbox. Apple Silicon only. Not a complete isolation boundary: see [Security limits](docs/README.md#security-limits).

## Install

You need [Nix](https://nixos.org/download) with flakes.

```sh
nix profile add github:tbsklg/confine.nix/stable    # older Nix: nix profile install
confine init blog
cd ~/code/blog && confine-blog
```

## Grant access

```toml
packages = ["gnumake"]     # in ~/.confine/envs/blog/confine.toml
```

Then `confine apply blog`. For a coding agent, see [Reach an API](docs/README.md#reach-an-api).

## Documentation

- [Using confine](docs/README.md): set up, reach an API, give the program tools, update, security limits, troubleshooting
- Reference, also as `man confine`: [confine.toml](docs/confine.toml.md), [confine](docs/confine.md), [confine-client](docs/confine-client.md), [debug log](docs/logging.md)
- [confine in Nix](docs/nix.md): your own presets, gateways and catalogs
- [Release notes](docs/release-notes/README.md)
- [Architecture decisions](docs/adr/README.md)
- [Development](docs/development.md)

Presets, gateways and adapters come from [confine-ports](https://github.com/tbsklg/confine-ports).

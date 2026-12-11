# Set up an env

## Install

Install Nix and enable flakes:

```sh
sh <(curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install)
mkdir -p ~/.config/nix && echo "experimental-features = nix-command flakes" >> ~/.config/nix/nix.conf
```

Install confine, then create the env:

```sh
nix profile add github:tbsklg/confine.nix/stable    # older Nix: nix profile install
confine init
```

`confine init [name]` creates `~/.confine/envs/<name>/` (default `dev`) from the template, builds its schema and installs `confine-<name>`. It refuses an env that exists, and if a step fails it removes what it created.

You edit `confine.toml`; `flake.nix` stays as it is. The sandbox can't read or write anything in `~/.confine`, so the program can't see or change its own config. The schema gives completion and checks in editors that read the `#:schema` line. If you keep the directory in git, `git add` new files: a flake in git only sees tracked files.

## Run

```sh
cd your-project
confine-dev make test
```

Without a command, `confine-dev` opens a shell in the sandbox. The template uses the `shell` preset: bash and coreutils, and what you add to `packages`. For a coding agent, use its preset, e.g. `claude` or `opencode`, and a gateway for its API; see [Reach an API](api.md) and [confine.toml](confine.toml.md#examples).

## Change and update

```sh
confine apply [name]     # after editing confine.toml; until then the installed env runs unchanged
confine update [name]    # newer confine and ports; see the release notes it links
confine update --check   # what's newer, changes nothing; put it in cron to be reminded
```

`update` refuses while `confine.toml` has changes that aren't applied, so a policy change never comes in with an update.

To follow unreleased changes, use `github:tbsklg/confine.nix` instead of `github:tbsklg/confine.nix/stable` in the env's `flake.nix`, then `confine apply`; and when installing confine.

> [!TIP]
> `nix run ~/.confine/envs/dev` builds and runs the env as it is right now, without installing. Use it only to try out a change.

## One env per project

If a project needs its own toolchain, give it its own env with the tools in `packages`:

```sh
confine init your-project
# set packages in ~/.confine/envs/your-project/confine.toml, then confine apply your-project
cd ~/code/your-project && confine-your-project make test
```

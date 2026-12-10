# 24. The dev shell you start from may run

Date: 2026-12-05
Status: Accepted

Supersedes [3](0003-an-env-is-a-nix-derivation.md).

## Context

With [3](0003-an-env-is-a-nix-derivation.md), only the env's closure may run, so a project's toolchain has to be listed again in `packages`, though the project already declares it in `flake.nix` or devenv. The two lists drift, and one env per project is the price. Evaluating the project's dev shell would run the repo's Nix code as you and let it choose its own sandbox, which [14](0014-the-sandbox-is-built-outside-what-it-confines.md) rules out. But you already evaluated it yourself, when you entered the shell: its programs are on `PATH`, built, in the store.

## Decision

An env is a Nix derivation built by `mkSandboxEnv`, and its closure may run. With `devShell = true` in `confine.toml`, the launcher also takes the entries of the current `PATH` that lie in `/nix/store`, asks `/nix/var/nix/profiles/default/bin/nix-store --query --requisites` for their closure, and lets the program run and read it. Those entries follow the env's `bin` on the sandbox `PATH`, in their order, and a command not in the env is looked up there. confine evaluates nothing; it takes what the shell already built. Other entries of `PATH`, and symlinks into the store such as `.devenv/profile`, are left out. If the dev shell holds an adapter's tool, confine refuses to start. `devenv.nix`, `devenv.yaml`, `devenv.lock` and `shell.nix` in the project are read-only, like `flake.nix`.

## Consequences

- A project declares its toolchain once. One env, e.g. `confine-dev`, serves every project, and `packages` is for what the program itself needs.
- What runs is fixed when the program starts, not when the env is built: it depends on the shell you start it from. `confine-dev --confine-config` doesn't show it; the debug log names how many store paths came from the dev shell.
- The program can't widen it within a session, nor change the dev shell's declaration for the next one. A project can still choose its toolchain, so a cloned repo you enter with direnv adds its programs to the sandbox. That's the trust you gave it by entering the shell, and `devShell` is off unless you turn it on, in `~/.confine`, out of the project's reach.
- Only `PATH` comes from the dev shell. Other variables it sets, like `PKG_CONFIG_PATH`, don't reach the program unless the preset passes them.
- Starting takes a `nix-store` query, and the closure of a full stdenv is large. Both are read-only.
- `nix-store` is run by its fixed path: `PATH` may name a directory in the project, and the query runs outside the sandbox.
- Rejected: evaluating the project's flake or devenv, which runs its code as you, outside the sandbox; allowing all of `/nix/store`, which allows everything you ever built; following symlinks into the store, which the program could plant in the project for the next session; turning it on by default, which would let any directory you start from choose what runs.

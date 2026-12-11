# Hacking on confine

```sh
nix develop -c zig build test   # while working on confine
nix flake check                 # the same tests, built and run by Nix
```

`confine.toml` is read in two layers. `nix/resolve.nix` is pure: it takes the parsed TOML and the catalog and decides everything; `nix/resolve-test.nix` tests it without files, nixpkgs or a build. `nix/config.nix` is the shell: it reads the file, imports nixpkgs and calls `mkSandboxEnv`.

`tests/run-probe.sh` runs the sandbox probe on this machine.

To try a local checkout in your env, override its `confine` input:

```sh
cd your-project
nix run --override-input confine path:$HOME/code/confine ~/.confine/envs/dev
```

Use `path:`, not a plain path: a plain path is read as a git repo and leaves out untracked files. `path:` copies the whole directory into the store, so delete `.zig-cache` first.

## Docs

A change ships with its docs, in the same commit: the page of what it changes, and an entry in the next version's [release notes](docs/release-notes/README.md), under Deprecations if users have to act. Its commit message says why, and which options were rejected.

`docs/` is for users: [README](docs/README.md) is the landing page, guides are one task each, and the reference pages are `confine.md`, `confine-client.md` and `confine.toml.md`. Reference pages keep the same sections, in this order: synopsis, description, environment, files, exit status, examples, see also, caveats; leave out what doesn't apply. The build turns them into man pages, so each starts with its title, a blank line and a one-line summary, the man page's NAME. Mark what came after 0.1.0 with "Since <version>."

Use GitHub callouts (`> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`) only for what a reader must not miss.

`docs/options.md` is generated with `nix build .#options-doc`. The launch sequence is in [runtime-flow.puml](docs/runtime-flow.puml). Planned work is in [TODO.md](TODO.md).

## Release

Envs and installs follow `stable`, so they see only releases.

1. In a PR: set the version in `build.zig.zon`, date its release notes and drop "(unreleased)" from their index.
2. Merge it, then tag the merged commit on main and move `stable` to it:

```sh
git switch main && git pull
git tag <version>
git push origin <version> <version>:refs/heads/stable
```

3. Check: `nix eval --raw github:tbsklg/confine.nix/stable#lib.version` prints the version.

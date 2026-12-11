# AGENTS.md

confine runs a command-line program under a macOS Seatbelt sandbox, built with Nix. Start with the [README](README.md) and the [docs](docs/README.md).

## Build and test

```sh
nix develop -c zig build test   # Zig 0.17, from the dev shell
nix flake check                 # the same tests and the Nix checks, built by Nix
```

More in [HACKING.md](HACKING.md).

## Before you change something

- **Read `git log` of what you change.** Commit messages say why confine works the way it does; don't undo a decision by accident.
- **Design question?** Ask how OpenBSD would provide it (`pkg_add`, plain sane defaults, never touching the user's config, no magic) and how Apple would (the product's name is the command, defaults instead of questions, one obvious path). Then decide.

## A change ships with its docs, in the same commit

- The reference page of what it changes, in `docs/`.
- An entry in the next version's [release notes](docs/release-notes/README.md) if a user would notice it: one line, under New Features, Resolved Issues, Known Issues or Deprecations.

There is no changelog: what changed is in the release notes, why is in the commit message, with the options you rejected.

# Open a path

With the presets from confine-ports, the program can read the whole project and write it, except dot paths like `.git`, `.envrc` or `.vscode`, which your tools run on their own. To open one, e.g. a build cache, or a path outside the project:

```toml
[filesystem]
allowWrite = [".zig-cache"]
allowRead = ["~/notes"]
```

> [!WARNING]
> `allowWrite = [".git"]` lets the program commit, but also opens `.git/config` and `.git/hooks`, which git runs as you.

> [!WARNING]
> `allowRead` for `~` or `~/.config` hands the program the credentials your tools keep there.

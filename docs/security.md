# Security limits

> [!IMPORTANT]
> confine is not a complete isolation boundary. These are the ways the program can still reach beyond what you meant to grant.

- **The sandbox is only as safe as its config.** The installed env is read-only, but its `confine.toml` is not. In `~/.confine/envs/` the program can't reach it. Elsewhere, keep it where the program can't write; confine write-protects `flake.nix`, `flake.lock` and `confine.toml` only in the project. Review changes before upgrading, and run the installed `confine-<name>`.
- **Environment variables are readable.** On macOS, any process can read the environment and arguments of every other process of the same user. Don't export secrets in the shell that starts confine; use `--confine-secret`.
- **Open adapters can print their credential:** `glab config get token`, `aws configure export-credentials`. Narrow adapters can't.
- **Tools keep credentials in your home:** glab in `~/.config/glab-cli`, aws in `~/.aws`. The sandbox can't read them; an `allowRead` for `~` or `~/.config` would hand them to the program.
- **Tools run in the project directory.** The program can write there, and a tool outside the sandbox may read config from it: e.g. a planted git repo with `core.fsmonitor` runs a command as you when an adapter calls `git`.
- **The proxy allows hosts, not content.** It relays only to the hosts the preset and `[network]` allow and logs each tunnel; HTTPS stays encrypted end to end, so an allowed host can receive anything the program sends.
- **The program shares your terminal.** confine doesn't start it in a separate session, so a preset that allows `file-ioctl` may let it type into your shell.

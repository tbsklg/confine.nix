# confine

Set up envs and run programs in their sandbox.

## Synopsis

```
confine init [name]
confine apply [name]
confine update [--check] [name]
confine-<name> [command [args …]]
confine-<name> --confine-config
confine-<name> --confine-secret <service>
confine --env <drv> [command [args …]]
confine config --env <drv>
confine secret set <service>
```

## Description

`confine` manages the envs in `~/.confine/envs/`. `name` defaults to `dev`.

- `init`: Create `~/.confine/envs/<name>/` from the template, build its schema and install `confine-<name>`. Refuses an env that exists; if a step fails, removes what it created. Since 0.2.0.
- `apply`: Install the env as its `confine.toml` says now. Until then, `confine-<name>` runs the env as it was installed. Since 0.3.0.
- `update`: Pull newer confine and ports into the env, install it, and print what changed. Refuses while `confine.toml` has changes that aren't applied. Since 0.3.0.
- `update --check`: Print what's newer. Changes nothing. Since 0.3.0.

`confine-<name>` is the launcher of an installed env. It starts the env's gateway, broker and proxy outside the sandbox, then runs `command` with `args` in the current directory under a Seatbelt profile. `command` is a program of the env. Without it, confine runs an interactive shell; nothing starts on its own.

Inside the sandbox, the program:

- reads and writes what the preset and `[filesystem]` allow
- can't write `flake.nix`, `flake.lock` or `confine.toml` in the current directory
- can't read `~/.confine` or the keychains
- runs only programs from the env
- reaches an API through the gateway and your tools through the broker, with [confine-client](confine-client.md)
- connects only through confine's proxy, only to the hosts the preset, `[network]` and `network.allow` allow, on port 443

When the program asks for another host and confine was started from a terminal, a dialog asks you: Deny, Allow Once for this session, or Always Allow, which adds the host to `network.allow`. No answer in 60 seconds denies. Each host is asked about once per session. Without a terminal, confine refuses at once. Since 0.4.0.

Everything no rule allows is denied.

- `--confine-config`: Print the env's config, the methods the program sees, and the Seatbelt profile. Starts nothing.
- `--confine-secret <service>`: Ask for a secret without echo and store it as `<service>` in confine's keychain.

`confine --env`, `confine config --env` and `confine secret set` do the same as the launcher, `--confine-config` and `--confine-secret`, for an env `drv` built with `confine.lib.mkSandboxEnv`, its `env` attribute. `confine-<name>` runs `confine --env` with its env, so you rarely need these.

## Environment

Set in the sandbox:

- `HTTPS_PROXY`, `https_proxy`: `http://127.0.0.1:<port>`, confine's proxy. It relays `CONNECT` tunnels to allowed hosts, the way HTTPS goes through a proxy, refuses the others with `403`, and logs each one.
- `NO_PROXY`, `no_proxy`: `127.0.0.1,localhost`, so the gateway is reached directly.

## Files

- `~/.confine/confine.keychain-db`: confine's keychain, for gateway and adapter secrets. Create it once with `security create-keychain ~/.confine/confine.keychain-db` and `security set-keychain-settings ~/.confine/confine.keychain-db`.
- `~/.confine/envs/<name>/`: The env's `flake.nix`, `flake.lock`, `confine.toml` and schema. Neither readable nor writable from the sandbox.
- `~/.confine/envs/<name>/network.allow`: Hosts you allowed always, one per line, as in `[network] allow`. Read at each start; delete a line to take it back. Since 0.4.0.
- `~/.confine/run/<pid>/`: The session's private directory: the broker socket and the pipes secrets travel through. Removed at exit.

## Exit status

`confine`: 0 on success, 1 on failure.

`confine-<name>`: The program's exit status, or 128 plus the signal that ended it. 127 if the command can't be run, 1 if confine itself fails.

## Examples

```sh
confine init blog
confine apply blog                   # after editing its confine.toml
confine update --check blog
cd ~/code/blog
confine-blog                         # a shell
confine-blog make test
confine-blog --confine-secret anthropic-api-key
```

## See also

[confine.toml](confine.toml.md), [confine-client](confine-client.md), [debug log](logging.md)

## Caveats

On macOS, any process can read the environment and arguments of every other process of the same user. Don't export secrets in the shell that starts confine; use `--confine-secret`.

The env is only as safe as the `confine.toml` it was built from. In `~/.confine/envs/<name>/` the program can't reach it; elsewhere, keep it where the program can't write.

A program that ignores `HTTPS_PROXY` can't connect. Most HTTP clients read it; some, like Node's built-in `fetch`, need a flag or an agent.

The socket path `~/.confine/run/<pid>/broker.sock` must fit in 104 bytes; with a very long `$HOME`, confine fails with `NameTooLong`.

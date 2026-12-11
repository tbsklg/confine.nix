# Troubleshooting

| Symptom | Fix |
|---|---|
| `confine.toml: …` at build | The key it names is wrong; the schema shows it in your editor too |
| `Operation not permitted` | Look up the blocked operation in the [debug log](logging.md) |
| git: `unable to access '~/.config/git/config'` | The config is a symlink, e.g. from home-manager. Add its target to `allowRead` |
| `NameTooLong` at start | `$HOME` is too long: `~/.confine/run/<pid>/broker.sock` must fit in 104 bytes |
| Info lines on stderr at start | The gateway starting, e.g. `aws-sigv4-proxy`. Harmless |
| A tool can't connect | The [proxy log](logging.md#where-the-program-connects) shows `403` with the host; allow it in the dialog or add it to `[network] allow`. Nothing in the log: the tool ignores `HTTPS_PROXY`; see its docs for a proxy setting |
| A host was allowed by mistake | Delete its line from `~/.confine/envs/<name>/network.allow` |
| A problem with one program | See its preset's README in [confine-ports](https://github.com/tbsklg/confine-ports) |

# Give the program a tool

An adapter runs a tool outside the sandbox, with the tool's own login, e.g. `glab auth login`. The program calls it with [confine-client](confine-client.md).

## A narrow adapter

Define one that can do only what you list:

```toml
[define.adapters.issues]
package = "glab"
setEnv.GITLAB_HOST = "gitlab.example.com"

[[define.adapters.issues.capabilities]]
name = "list"
description = "List open issues of a project"
params = [{ name = "repo", description = "group/name" }]
argv = ["issue", "list", "--repo", "{repo}"]
```

The program then runs `confine-client call issues.list '{"repo":"group/name"}'`. All fields are in [confine.toml](confine.toml.md).

## An open adapter

Or use an open one from confine-ports, which passes any arguments to the tool:

```toml
[adapters.gitlab]
host = "gitlab.example.com"

[adapters.aws]
profiles = ["acme-dev"]
```

> [!WARNING]
> An open adapter lets the program do whatever your login can, including printing its credential. Use it only with a login you would hand the program directly.

## Tools to avoid

Avoid tools that read the project, like `git` or `make`: the program can write there, and the tool would run what the project configures, outside the sandbox.

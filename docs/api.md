# Reach an API

A gateway lets the program reach one API without seeing its key: it adds the credential outside the sandbox. confine-ports has gateways for model APIs:

| In `confine.toml` | Backend | Needs |
|---|---|---|
| `[gateway.anthropicOauth]` | Claude subscription | your Claude login |
| `[gateway.anthropic]` | Anthropic API | the key in confine's keychain as `anthropic-api-key` |
| `[gateway.bedrock]` with `profile` and `region` | Amazon Bedrock | `aws sso login --profile <profile>` |
| `[gateway.openai]` | OpenAI or compatible | the key in confine's keychain as `openai-api-key` |

Optional arguments are in each gateway's README in [confine-ports](https://github.com/tbsklg/confine-ports).

To store a key, create confine's keychain once, then store it; confine asks for it without echo:

```sh
security create-keychain ~/.confine/confine.keychain-db
security set-keychain-settings ~/.confine/confine.keychain-db
confine-dev --confine-secret anthropic-api-key
```

> [!WARNING]
> Don't export a key in the shell that starts confine: on macOS, any process of yours can read another's environment. Use `--confine-secret`.

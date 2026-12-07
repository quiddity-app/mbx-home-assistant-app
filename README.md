# Mr Boxington cache for Home Assistant

A [Home Assistant](https://www.home-assistant.io) app that runs
[mbx-cache](https://github.com/jdx/mr-boxington-cache), the self-hostable remote
build cache for [Mr Boxington](https://mr-boxington.jdx.dev/) (`mbx`) and
[mise](https://github.com/jdx/mise)'s task cache.

- **Self-contained.** It runs its own PostgreSQL for metadata and keeps blobs on
  disk, so it needs nothing else. An external database can be used instead.
- **Token access**, per namespace, with optional anonymous reads.
- Runs on `amd64` and `aarch64`.

## Installing

In Home Assistant, open **Settings → Apps → App store**, choose **Repositories**
from the menu and add:

```text
https://github.com/quiddity-app/mbx-home-assistant-app
```

Then install **Mr Boxington cache**, add a token and start it. Setup is in
[the app's documentation](mbx-cache/DOCS.md).

## Working on it

See [AGENTS.md](AGENTS.md). With [mise](https://mise.jdx.dev), `mise run check`
does what CI does.

## Licence

Apache 2.0. mbx-cache itself is MIT licensed.

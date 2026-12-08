# Mr Boxington cache for Home Assistant

[Home Assistant](https://www.home-assistant.io) apps for build caches. This
repository has two.

## Mr Boxington cache

Runs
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

## Maven cache

A caching proxy for Maven repositories (Maven Central, the Gradle plugin portal
and Google's by default), so that builds elsewhere, such as GitHub Actions
runners on your tailnet, fetch each artefact from your network after the first
time. It is nginx's proxy cache: no database and nothing to administer, bounded
by size and age, and it serves what it has when an upstream is down. Install
**Maven cache** from the same repository; setup is in
[the app's documentation](maven-cache/DOCS.md).

## Working on it

See [AGENTS.md](AGENTS.md). With [mise](https://mise.jdx.dev), `mise run check`
does what CI does.

## Licence

Apache 2.0. mbx-cache itself is MIT licensed.

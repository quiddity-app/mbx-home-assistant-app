# Working on the Home Assistant apps in this repository

Notes for anyone (person or agent) changing this repository. It holds two Home
Assistant apps (what used to be called an add-on): `mbx-cache`, which runs
[mbx-cache](https://github.com/jdx/mr-boxington-cache), the reference build-cache
server for [mbx](https://mr-boxington.jdx.dev/) and mise's task cache, and
`maven-cache`, a caching proxy for Maven repositories. The layout and conventions
follow the
[Quiddity app](https://github.com/quiddity-app/quiddity-home-assistant-app).

## Git

- **One commit per pull request**, each building and passing on its own.
  Fix-ups are squashed into the commit they fix.
- **Rebase, never merge**, and rebase-merge PRs. Push with `--force-with-lease`.
- Commit messages say why, not just what, in plain prose.

## Writing

British English, in code, comments, docs and commit messages.

## What is where

- `mbx-cache/` and `maven-cache/` are the apps, and the only things Home
  Assistant reads: each has a `config.yaml` (its manifest), `Dockerfile`,
  `rootfs/` and the pages the Supervisor shows.
- `scripts/smoke-test.sh` and `scripts/smoke-test-maven.sh` run each image against
  a stand-in for the Supervisor; `scripts/check-version.sh` checks each version
  has a changelog entry.
- `build.yml` runs the tests on ARM and, on main, calls `publish.yml` for each
  app to publish its image.

## Things that aren't obvious

These are about the Mr Boxington cache unless they say otherwise; the Maven
cache's are in their own section below.

- **The cache is built from a commit, not a release.** Upstream's tags predate
  its rename and its crate is 0.0.1, so `MBX_CACHE_REF` in the Dockerfile pins a
  commit, from the source archive GitHub serves for it. The app's `version` is its
  own, and **an image's tag is never reused**, so moving the commit means a new
  version and a `CHANGELOG.md` entry; `check-version.sh` insists on the entry.
  Once upstream tags releases, this should follow them, as the Quiddity app does.
- **Metadata needs PostgreSQL.** Upstream's only other metadata store is in
  memory, which forgets every blob's registration on restart. So the image
  carries PostgreSQL (pinned to a major version, since a data directory can't be
  read by another), run as an s6 service on a unix socket only. `database_url`
  swaps it for an external one. Upgrading the major version needs `pg_upgrade`,
  which nobody has written.
- **A cache isn't backed up.** Blobs and the database are excluded: they're large
  and can be rebuilt. A restore keeps the options and starts empty (with an external
  `database_url`, that database keeps its metadata while the blobs aren't
  restored: its rows then claim blobs that are gone, so clients can skip
  uploads they should make. Use a database made for the cache, and drop and recreate it after a restore).
- **Upstream has no eviction or size limit** for filesystem storage, so the
  `eviction` service enforces `max_size_gib` and `retention_days` itself, by write
  time (all a filesystem keeps reliably), and sweeps the metadata of what it
  removed with upstream's own `--sweep-metadata-older-than-days`, one day longer
  so a row seldom goes before its blob. It can, since blobs are shared by digest
  and another namespace re-uploading one renews the file and not the first
  namespace's row. Either way the cost is a cache miss. The sweep is age-based and
  only runs with `retention_days` above 0, so a size limit alone leaves the
  metadata rows of what it removed, which are small.
- **Tailscale is embedded, in userspace networking.** An app has no TUN device,
  so `tailscaled` runs with `--tun=userspace-networking` and `tailscale serve`
  hands TLS on 443 (or, with `tailscale_https` off, port 8080) to the cache; nothing else is routed. Its state
  is in `/data/tailscale`, excluded from backups so a restore never duplicates a
  node. mbx refuses to send a token over plain HTTP except to loopback, so HTTPS is the default. No key means the service idles. Nobody has joined a real tailnet with it
  yet.
- **The app is on the host's network**, so that tailscaled can reach the router's
  UPnP/NAT-PMP/PCP and a runner behind a hard NAT can connect directly rather than
  by DERP. Hence no `ports` (they'd be ignored), a fixed `tailscale_port` (41642,
  not 41641, which the official Tailscale app uses; userspace networking means
  no `tailscale0` or state shared with it either), and `ingress_port: 0` so the
  Supervisor picks a free port, which `status/run` reads with
  `bashio::addon.ingress_port` (the smoke test's stand-in answers it).
  The cache binds loopback unless `listen_on_network` (so no `watchdog`, which
  connects from outside; the `liveness` service polls `/v1/status` and restarts the
  cache with `s6-svc`, and halts the app if that fails: a kill reaches `finish` as 256, which
  it treats as deliberate), and `tailscale/run` serves only once `/v1/status`
  answers, since 8080 on loopback is the host's. PostgreSQL stays on its unix socket. None of it has run on a real host yet.
- **Stopping PostgreSQL** uses SIGINT (`down-signal`), which is its fast
  shutdown; SIGTERM waits for clients, and the cache holds connections open.
- **Builds are musl** (`rust:alpine`), to run on the base's Alpine. It's compiled
  in the image build, so a first build is slow, and CI is the only place it has
  been tried: nobody has run `docker` against this yet.
- **No `image` means building on the device.** To try the Dockerfile in a real
  Supervisor (the devcontainer's tasks), remove `image` from `config.yaml`
  first, or it pulls the published one; don't commit that. `mise run check` also
  needs `pre-commit` installed.
- Scripts under `rootfs` run under bashio and have no extension, so the
  pre-commit hook for shellcheck matches them by path.

## Testing

`scripts/smoke-test.sh` (`mise run test`) stands in for the Supervisor, as the
Quiddity app's does, and checks access control, an upload, and that it survives
a restart. **`test` is a required check**, so don't put a `paths` filter on
`pull_request` in `build.yml`. The first publish makes private packages, which
Home Assistant can't pull: make the package `image` names public, once.

`mise run check` is what CI runs.

## The Maven cache

- **It is nginx's `proxy_cache`, and nothing else.** Chosen over Reposilite
  (whose mirrors have a quota that refuses writes and no eviction, and a JVM),
  Nexus and Artifactory (heavy to configure) and Varnish (no TLS to the upstream).
  `max_size` evicts least recently used and `inactive` drops unused files, so,
  unlike the Mr Boxington cache, nothing prunes it. `max_size` is soft.
- **The configuration is written at start** by `services.d/nginx/run` from the
  `repositories` option (a name and an upstream URL each; `/name/` is proxied to
  the upstream's base path). Files that change (`maven-metadata.xml`, anything in
  a `-SNAPSHOT/`) get `metadata_ttl_minutes`; the rest `retention_days`, since a
  release never changes. The upstream is a variable in `proxy_pass`, so nginx
  resolves it per request and starts without the network, which needs the
  `resolver` the script takes from `/etc/resolv.conf`. Upstream cache headers
  are ignored, and stale files are served when the upstream fails.
- **`/all/` is the group**, a chain of internal locations `/_g/<m|r>/<n>/` (the
  same changing/unchanging split), each proxying to repository n with
  `proxy_intercept_errors` and `error_page 404 =` the next, the path carried in
  `$group_path` (a variable survives the internal redirect). Only 404 falls
  through. Every step's cache key is `<name>:$uri`, the same as the repository's
  own location, so a 404 is remembered per repository, never for the group, and
  group and direct requests share files. Its metadata is the first repository's,
  not a merge. A repository can't be called `all`.
- **No authentication and no upstream credentials**: the artefacts are public,
  and the tailnet is the boundary. `limit_except GET HEAD` makes it read-only.
  A private upstream would need credentials added to the location.
- **Ports share a host with the Mr Boxington cache**, both being on the host's
  network: nginx on 8081 (loopback unless `listen_on_network`), Tailscale's UDP on
  41643 (41642 is the Mr Boxington cache's, 41641 Tailscale's own app), and
  `ingress_port: 0`. No `watchdog`, as nothing from outside can reach loopback;
  if nginx stops, `finish` stops the app.
- **There are no hit or miss counts on the status page**: nginx has none to ask
  for without a log to parse. `log_requests` writes them to the app's log.
- **Only the nginx configuration has been run for real**, with nginx and a local
  upstream, not the image, the Supervisor or Tailscale (as for the other app).

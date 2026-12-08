# Mr Boxington cache

This runs the reference cache server for [Mr Boxington](https://mr-boxington.jdx.dev/)
(`mbx`) and mise's task cache. It listens on port 8080 of your Home Assistant
host if **Listen on the network** is on (the app is on the host's network, so
the port must be free there), and otherwise on loopback only. It keeps its
metadata in a PostgreSQL that the app runs itself and its blobs on disk, both in
the app's data.

## Letting clients in

Nothing can connect until you configure access, under **Tokens**:

```yaml
tokens:
  - token: a-long-random-secret
    read: ["acme/*"]
    write: ["acme/backend"]
```

A namespace is an exact name, `*`, or a prefix ending in `/*`. For a read-only
cache that anyone on the network can use, put namespaces in **Anonymous read
namespaces**; writing still needs a token. **Allow anonymous access** lets
anyone read and write everything, and is only for a network you trust. It only
applies while no token is configured: once there is one, anonymous clients can
write nothing and read only the anonymous read namespaces.

## Connecting mbx

```toml
# <config directory>/mbx/config.toml
[remote]
url = "https://cache.example.com"
namespace = "acme/backend"
mode = "read-write"
```

and set `MBX_REMOTE_TOKEN` to the token. mbx won't send a token over plain HTTP
to anything but loopback, and the cache itself speaks plain HTTP on port 8080, so
reach it over HTTPS: through a reverse proxy that does TLS, or over the tailnet
below. The upstream [documentation](https://mr-boxington.jdx.dev/cache-server)
covers the protocol and client setup.

## Reaching it from GitHub Actions: Tailscale

The app can join a tailnet as a node of its own, so a runner that joins the same
tailnet reaches the cache without it being exposed to the internet. Make an auth
key in the Tailscale admin console (reusable and tagged, with an ACL that lets
your runners reach the tag), and put it in **Tailscale auth key**. The node is
called `mbx-cache` unless you change **Tailscale hostname**.

On the runner, join with an ephemeral key, for example with
`tailscale/github-action`, and point mbx at `https://mbx-cache.<tailnet>.ts.net`.
That needs HTTPS certificates switched on for the tailnet (once, in its DNS
settings), which is why **Serve HTTPS on the tailnet** is on by default: mbx
won't send a token over plain HTTP. Turn it off for plain TCP on port 8080, for
a client that sends no token. The tokens still apply: the tailnet is a second lock, not a replacement. The node runs in
userspace networking, so it serves the cache and nothing else, and reaches
nothing of your home network. Its identity lives in the app's data and is not
backed up, so a restored app joins as a new node.

### Making the connection direct

A runner is usually behind a NAT that gives it a different public address for
every destination, so it can only reach the app directly if the app is at an
address that stays put. Otherwise Tailscale falls back to a relay (DERP), and a
build cache over a relay can be slower than no cache. So the app runs on the
host's network, which lets the node ask your router to forward a UDP port
(UPnP, NAT-PMP or PCP, all of which tailscaled tries), and listens on a fixed
one: **Tailscale UDP port**, 41642 by default. It isn't 41641, which Tailscale's
own app uses, so both can run on one host; this node is in userspace networking
and doesn't touch that one's `tailscale0` or its state.

If the router doesn't forward it by itself, forward that UDP port to your Home
Assistant host by hand (or allow it through the firewall, if the host has a
public address). The port must be free on the host. The status panel's Tailscale
section lists the port, and whether each active peer is **direct** or **relayed**.

To check from a runner, after joining the tailnet:

```sh
tailscale ping --until-direct --timeout=30s mbx-cache
tailscale status | grep mbx-cache   # "direct <ip>:<port>" or "relay <region>"
tailscale netcheck                  # "PortMapping" and "MappingVariesByDestIP"
```

`tailscale ping` shows `via DERP(...)` at first, and `via <ip>:<port>` once a
direct path is found, which can take a few seconds. A runner that stays on
`DERP` after 30 seconds can't reach the port: check the forward, and that no
firewall blocks UDP. `netcheck` on the runner shows whether *its* side is hard
NAT (`MappingVariesByDestIP: true`), which is the case this is for.

Being on the host's network also means port 8080 is the host's. By default the
cache listens on loopback only, which is all the tailnet needs (the node serves
it from there, and only once the cache answers). Turn on **Listen on the
network** for clients that connect to the host directly, and then use **Tokens**
and a firewall if the network isn't one you trust. The port must be free either
way. With the option off Home Assistant's watchdog can't reach the cache, so the
app checks on it itself: if `/v1/status` goes a minute without answering, it
restarts the cache, and if that doesn't help, stops the app.

## Storage and limits

Upstream never removes anything from disk and has no size limit of its own, so
the app does. **Maximum size** (20 GiB by default) and **Keep blobs for** (30
days) are checked hourly: blobs written longer ago than the age go, then the
oldest until the total is within the size. Either can be 0 to switch it off.
A blob is aged by when it was written, not when it was last used, so a busy
cache churns at the limit. It is a soft limit: blobs written in the last ten
minutes are left alone, so a burst of uploads can take the cache over it until
the next pass, and the disk needs room for that. Taking a blob away costs the client a rebuild and
nothing worse. The size counts blobs only: the database is small beside them.

## Status

The app has a panel in Home Assistant's sidebar (it can be switched off in the
app's settings, under **Show in sidebar**). It shows whether the cache and its
database are answering (an external database is not checked), the blobs' size against **Maximum size**, how many task
results were found or missed, blobs served and uploaded since the app started,
and the state of the Tailscale node. Only Home Assistant's ingress can reach it.
Add `?format=json` to the panel's address for the same facts as JSON.

For graphs and automations, the cache publishes Prometheus metrics at
`http://<host>:8080/metrics`, with **Listen on the network** on (the counts are `mbx_cache_action_hits_total` and
friends), which Prometheus, or Home Assistant's `rest` sensor, can read. They
need no token.

## Backups

Blobs are in `/data/blobs` and metadata in a PostgreSQL in `/data/postgres`.
Neither is in Home Assistant's backups (the app excludes both), because a cache
can be rebuilt and is large: a restored app starts with an empty cache and the
same options. The
database is not upgraded across PostgreSQL major versions by the app, so a
future major version will come with its own note.

An external database should be one made for the cache. After restoring a backup,
drop and recreate it: it still lists blobs that are gone, so clients would skip
uploads they need to make.

To use your own PostgreSQL instead, set **External database URL**. The app's own
is then not started, and its data is left alone. Blobs are still on disk here,
so only run one cache against a database that way.

## Not included

Upstream also supports S3, Azure, GCS and OIDC. The app is for a single node
with local storage and tokens. OIDC and the cloud stores can be added if you
need them.

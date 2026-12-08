# Maven cache

A caching proxy for Maven repositories. A build asks it for an artefact; it
fetches the artefact from Maven Central (or another repository you list) the
first time, and serves it from disk after that. It is nginx's proxy cache, so
there is nothing to administer: no users, no database, no repository manager.

## Repositories

Each repository is a name and the upstream's address, under **Repositories**. It
is served at `/<name>/`. The defaults are:

| Path              | Upstream                                       |
| ----------------- | ---------------------------------------------- |
| `/central/`       | `https://repo.maven.apache.org/maven2`         |
| `/gradle-plugins/`| `https://plugins.gradle.org/m2`                |
| `/google/`        | `https://dl.google.com/dl/android/maven2`      |

### One address for all of them

`/all/` is every repository at once: a request is tried against each repository
in the order of the list, and answered by the first that has the file. A build
is then configured with a single repository, `https://<host>/all/`, and not one
for each upstream, so put the repository most builds need first. Only "not
found" moves on to the next: an error from a repository is passed on, and the
cache's own copy of a file is used when there is one. A repository's own path
still works, and shares the cache with the group, so a file is held once. The
group's `maven-metadata.xml` is the first repository's alone, not a merge of
them, so use separate paths where a library's versions are split between
repositories. `all` can't be the name of a repository.

Anyone who can reach the cache can read all of them, and can't write to any: it
holds public artefacts, so the network is what keeps it private (below). There
are no credentials for an upstream, so it can't cache a private repository.

## Using it

With Gradle, in `settings.gradle.kts`, one repository for everything:

```kotlin
pluginManagement {
  repositories {
    maven("https://maven-cache.<tailnet>.ts.net/all/")
  }
}
dependencyResolutionManagement {
  repositories {
    maven("https://maven-cache.<tailnet>.ts.net/all/")
  }
}
```

With Maven, a mirror in `settings.xml`:

```xml
<mirror>
  <id>cache</id>
  <mirrorOf>*</mirrorOf>
  <url>https://maven-cache.<tailnet>.ts.net/all/</url>
</mirror>
```

Both refuse plain HTTP for anything but loopback, which is why the tailnet's
HTTPS is on by default.

## Reaching it from GitHub Actions: Tailscale

The app can join a tailnet as a node of its own, so a runner that joins the same
tailnet reaches the cache without it being exposed to the internet. Make an auth
key in the Tailscale admin console (reusable and tagged, with an ACL that lets
your runners reach the tag), and put it in **Tailscale auth key**. The node is
called `maven-cache` unless you change **Tailscale hostname**. On the runner,
join with an ephemeral key, for example with `tailscale/github-action`. HTTPS
certificates must be switched on for the tailnet (once, in its DNS settings).

The node runs in userspace networking, so it serves the cache and nothing else,
and reaches nothing of your home network. Its identity lives in the app's data
and is not backed up, so a restored app joins as a new node.

### Making the connection direct

A runner is usually behind a NAT that gives it a different public address for
every destination, so it can only reach the app directly if the app is at an
address that stays put. Otherwise Tailscale falls back to a relay (DERP), which
is slow for a lot of artefacts. So the app is on the host's network, which lets
the node ask your router to forward a UDP port (UPnP, NAT-PMP or PCP), and
listens on a fixed one: **Tailscale UDP port**, 41643 by default. It isn't 41641
(Tailscale's own app) or 41642 (the Mr Boxington cache), so all can share a host.

If the router doesn't forward it by itself, forward that UDP port to your Home
Assistant host by hand. On a runner, `tailscale ping --until-direct
--timeout=30s maven-cache` shows whether the connection becomes direct.

Being on the host's network also means port 8081 is the host's. By default the
cache listens on loopback only, which is all the tailnet needs. Turn on **Listen
on the network** for clients on your own network: there is no authentication, so
only on a network you trust.

## Storage and limits

The cache is bounded by nginx itself. **Maximum size** (20 GiB by default) is a
limit on disk, and when it is reached the files used least recently are
removed. It is soft: nginx trims a little after the limit is passed. **Keep
unused files for** (30 days) removes what nobody has asked for in that time.

A release's files never change, so they are served from disk for as long as they
are kept, without asking the upstream. The files that do change, the lists of a
library's versions (`maven-metadata.xml`) and anything in a `-SNAPSHOT`, are
reused for **Version lists and snapshots** (10 minutes) and then fetched again.
A missing file is remembered for a minute. If the upstream is down or failing,
the cache answers from what it has, however old, so a build doesn't fail for an
outage that doesn't concern it.

## Status

The app has a panel in Home Assistant's sidebar (it can be switched off in the
app's settings, under **Show in sidebar**). It shows whether nginx is answering,
the repositories, the cache's size against **Maximum size**, and the state of the
Tailscale node. Only Home Assistant's ingress can reach it. Add `?format=json` to
the panel's address for the same facts as JSON. **Log every request** writes a
line per request to the app's log, saying whether it was a `HIT` or a `MISS`.

## Backups

The cache is in `/data/cache`, and is not in Home Assistant's backups (the app
excludes it), because it can be fetched again and is large: a restored app starts
with an empty cache and the same options.

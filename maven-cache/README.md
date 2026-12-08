# Maven cache

A caching proxy for Maven repositories, so that builds elsewhere (GitHub Actions
runners, over Tailscale) fetch artefacts from your home network once and not from
Maven Central every time. It is nginx's proxy cache: read-only, bounded by size
and age, and it serves what it has when the upstream is down.

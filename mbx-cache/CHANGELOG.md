# Changelog

## 0.2.0

- The app now runs on the host's network, so the Tailscale node can ask the
  router to forward its UDP port (UPnP, NAT-PMP, PCP) and be reached directly by
  a peer behind a hard NAT, such as a GitHub Actions runner, instead of through
  a relay. The node listens on a fixed, configurable UDP port (41642 by default,
  so as not to meet Tailscale's own app on 41641), and the status panel shows
  whether each peer is direct or relayed.
- The cache listens on the host's loopback only unless **Listen on the network** is
  turned on, and the Tailscale node serves it only once it answers. The
  Supervisor's watchdog is gone, since it can't reach a loopback listener, so
  the app restarts a cache that stops answering `/v1/status` itself.
- Because the host's ports are now the app's, **there is no `ports` setting**:
  the cache stays on 8080, and ingress's port is chosen by the Supervisor.

## 0.1.0

- A status panel in Home Assistant's sidebar: whether the cache and its database
  answer, the size of the cache against its limit, how many task results and
  blobs have been served, and the state of the Tailscale node.

## 0.0.1

- First release: mbx-cache at the pinned commit, with its own PostgreSQL,
  filesystem blob storage with a size and age limit, and token or anonymous
  access, and an embedded Tailscale node that can put it on a tailnet.

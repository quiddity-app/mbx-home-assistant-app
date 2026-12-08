# Changelog

## 0.1.0

- A status panel in Home Assistant's sidebar: whether the cache and its database
  answer, the size of the cache against its limit, how many task results and
  blobs have been served, and the state of the Tailscale node.

## 0.0.1

- First release: mbx-cache at the pinned commit, with its own PostgreSQL,
  filesystem blob storage with a size and age limit, and token or anonymous
  access, and an embedded Tailscale node that can put it on a tailnet.

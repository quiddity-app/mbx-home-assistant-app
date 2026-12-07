#!/usr/bin/env bash
# Checks that a version of the app has a changelog entry, and that the commit
# the cache is built from is a full one. A version's image is built once and
# never replaced, so changing the commit under an old version would publish
# nothing: the version must move with it, and say why.
set -euo pipefail

cd "$(dirname "$0")/../mbx-cache"

version=$(sed -n 's/^version: "\(.*\)"$/\1/p' config.yaml)
ref=$(sed -n 's/^ARG MBX_CACHE_REF=//p' Dockerfile)
[[ -n "${version}" ]] || { echo "no version in config.yaml" >&2; exit 1; }
[[ "${ref}" =~ ^[0-9a-f]{40}$ ]] || { echo "MBX_CACHE_REF isn't a full commit: '${ref}'" >&2; exit 1; }
grep -qx "## ${version}" CHANGELOG.md || { echo "CHANGELOG.md has no '## ${version}'" >&2; exit 1; }
echo "ok: ${version} is built from ${ref}"

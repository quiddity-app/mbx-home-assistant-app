#!/usr/bin/env bash
# Checks that a version of each app has a changelog entry, and that the commit
# the Mr Boxington cache is built from is a full one. A version's image is built once and
# never replaced, so changing the commit under an old version would publish
# nothing: the version must move with it, and say why.
set -euo pipefail

cd "$(dirname "$0")/.."

for app in mbx-cache maven-cache; do
  version=$(sed -n 's/^version: "\(.*\)"$/\1/p' "${app}/config.yaml")
  [[ -n "${version}" ]] || { echo "no version in ${app}/config.yaml" >&2; exit 1; }
  grep -qx "## ${version}" "${app}/CHANGELOG.md" || { echo "${app}/CHANGELOG.md has no '## ${version}'" >&2; exit 1; }
  echo "ok: ${app} ${version}"
done

ref=$(sed -n 's/^ARG MBX_CACHE_REF=//p' mbx-cache/Dockerfile)
[[ "${ref}" =~ ^[0-9a-f]{40}$ ]] || { echo "MBX_CACHE_REF isn't a full commit: '${ref}'" >&2; exit 1; }
echo "ok: the Mr Boxington cache is built from ${ref}"

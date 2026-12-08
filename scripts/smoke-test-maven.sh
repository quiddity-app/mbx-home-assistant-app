#!/usr/bin/env bash
# Runs the Maven cache's image the way Home Assistant does, against a stand-in for
# the Supervisor and another for a Maven repository, and checks what a person
# relies on: a file is fetched once and then served from disk (even after the
# upstream loses it, and after a restart), the cache can't be written to, and the
# app stops cleanly.
#
# Usage: scripts/smoke-test-maven.sh IMAGE
#
# Both stand-ins are the image's own httpd. The Supervisor answers the two things
# bashio asks it for: the app's options, and its information (the ingress port).
set -euo pipefail

image=${1:?usage: smoke-test-maven.sh IMAGE}
run=$$
network="maven-cache-test-$run"
declare -a volumes=()
declare -a containers=()

cleanup() {
  docker rm --force "${containers[@]}" > /dev/null 2>&1 || true
  docker volume rm --force "${volumes[@]}" > /dev/null 2>&1 || true
  docker network rm "${network}" > /dev/null 2>&1 || true
  rm -rf "${scratch:-}"
}
trap cleanup EXIT
scratch=$(mktemp -d)
# The stand-ins' files are written by the host and read by httpd in a container.
chmod 755 "${scratch}"

fail() {
  echo "FAIL: $*" >&2
  for container in "${containers[@]}"; do
    echo "--- logs of ${container}" >&2
    docker logs "${container}" >&2 2>&1 || true
  done
  exit 1
}

docker network create "${network}" > /dev/null

# The Supervisor, answering for the app's options and information.
mkdir -p "${scratch}/supervisor/addons/self/options"
printf '{"result": "ok", "data": {"ingress_port": 8099, "version": "test"}}\n' \
  > "${scratch}/supervisor/addons/self/info"
docker run --detach --name "supervisor-${run}" --network "${network}" \
  --network-alias supervisor --volume "${scratch}/supervisor:/www:ro" \
  --entrypoint httpd "${image}" -f -p 80 -h /www > /dev/null
containers+=("supervisor-${run}")

# A repository, with one release, and the list of its versions.
artefact=org/example/lib/1.0/lib-1.0.jar
mkdir -p "${scratch}/repository/maven2/org/example/lib/1.0"
printf 'a jar, more or less' > "${scratch}/repository/maven2/${artefact}"
printf '<metadata/>' > "${scratch}/repository/maven2/org/example/lib/maven-metadata.xml"
mkdir -p "${scratch}/repository/second/org/example/other/2.0"
printf 'another jar' > "${scratch}/repository/second/org/example/other/2.0/other-2.0.jar"
docker run --detach --name "repository-${run}" --network "${network}" \
  --network-alias repository --volume "${scratch}/repository:/www:ro" \
  --entrypoint httpd "${image}" -f -p 80 -h /www > /dev/null
containers+=("repository-${run}")

options() {
  printf '{"result": "ok", "data": %s}\n' "$1" > "${scratch}/supervisor/addons/self/options/config"
}

start() {
  local name=$1 data=$2
  docker run --detach --name "${name}" --network "${network}" \
    --env SUPERVISOR_TOKEN=test --volume "${data}:/data" "${image}" > /dev/null
  containers+=("${name}")
}

# The log is read whole first: grep -q stops at the first match, and docker logs
# then fails, which pipefail would count against the match.
logged() {
  local logs
  logs=$(docker logs "$1" 2>&1)
  grep -q -- "$2" <<< "${logs}"
}

wait_for() {
  local name=$1 pattern=$2
  for _ in $(seq 1 60); do
    if logged "${name}" "${pattern}"; then
      return 0
    fi
    sleep 1
  done
  fail "${name} never logged '${pattern}'"
}

# The status code of a request made from inside the container: `code NAME PATH
# [curl options]`.
code() {
  local name=$1 path=$2
  shift 2
  docker exec "${name}" curl --silent --output /dev/null --write-out '%{http_code}' \
    "$@" "http://127.0.0.1:8081${path}" || true
}

# The cache's verdict on a request (HIT, MISS...), from its response header.
verdict() {
  local name=$1 path=$2
  docker exec "${name}" curl --silent --output /dev/null --dump-header - \
    "http://127.0.0.1:8081${path}" | tr -d '\r' | awk -F': ' 'tolower($1) == "x-cache-status" { print $2 }'
}

wait_up() {
  for _ in $(seq 1 60); do
    if [[ $(code "$1" /_health) == 200 ]]; then
      return 0
    fi
    sleep 1
  done
  fail "$1 never answered /_health"
}

# Stops the app, as Home Assistant does, and checks it went quietly.
stop() {
  docker stop --time 30 "$1" > /dev/null
  if logged "$1" "stopped with status"; then
    fail "$1 didn't stop cleanly"
  fi
  # Docker's SIGKILL after the timeout still makes `docker stop` succeed.
  if [[ $(docker inspect --format '{{.State.ExitCode}}' "$1") == 137 ]]; then
    fail "$1 was killed after its stop timeout"
  fi
}

data="maven-cache-test-$run-data"
docker volume create "${data}" > /dev/null
volumes+=("${data}")

echo "== No repositories: the app says so, and stops"
options '{"repositories": [], "listen_on_network": false, "max_size_gib": 1, "retention_days": 1, "metadata_ttl_minutes": 10, "log_requests": false, "tailscale_auth_key": "", "tailscale_hostname": "maven-cache", "tailscale_https": true, "tailscale_port": 41643}'
start empty "${data}"
wait_for empty "No repositories are configured"
docker rm --force empty > /dev/null

echo "== A repository: fetched once, then served from disk"
options '{"repositories": [{"name": "test", "url": "http://repository/maven2"}, {"name": "second", "url": "http://repository/second"}], "listen_on_network": false, "max_size_gib": 1, "retention_days": 1, "metadata_ttl_minutes": 10, "log_requests": false, "tailscale_auth_key": "", "tailscale_hostname": "maven-cache", "tailscale_https": true, "tailscale_port": 41643}'
start serving "${data}"
wait_for serving "not on a tailnet"
wait_up serving
[[ $(verdict serving "/test/${artefact}") == MISS ]] || fail "the first request wasn't a miss"
[[ $(verdict serving "/test/${artefact}") == HIT ]] || fail "the second request wasn't a hit"
body=$(docker exec serving curl --silent --fail "http://127.0.0.1:8081/test/${artefact}")
[[ "${body}" == "a jar, more or less" ]] || fail "the artefact's content is wrong: '${body}'"
[[ $(code serving "/test/org/example/lib/maven-metadata.xml") == 200 ]] || fail "the version list can't be fetched"
[[ $(code serving "/test/org/example/missing/1.0/missing-1.0.jar") == 404 ]] || fail "a missing artefact isn't a 404"
[[ $(code serving "/nothing/${artefact}") == 404 ]] || fail "an unknown repository isn't a 404"

echo "== The group: one address that asks each repository in turn"
other=org/example/other/2.0/other-2.0.jar
[[ $(verdict serving "/all/${artefact}") == HIT ]] || fail "the group didn't share the first repository's cache"
[[ $(verdict serving "/all/${other}") == MISS ]] || fail "the group's first request for a file of the second repository wasn't a miss"
body=$(docker exec serving curl --silent --fail "http://127.0.0.1:8081/all/${other}")
[[ "${body}" == "another jar" ]] || fail "the group didn't fall through to the second repository: '${body}'"
[[ $(verdict serving "/second/${other}") == HIT ]] || fail "the second repository's own path didn't share the group's cache"
[[ $(code serving "/all/org/example/missing/1.0/missing-1.0.jar") == 404 ]] || fail "a file neither repository has isn't a 404 from the group"

echo "== Read-only"
[[ $(code serving "/test/${artefact}" --request PUT --data x) == 403 ]] || fail "a write wasn't refused"
[[ $(code serving "/test/${artefact}" --request DELETE) == 403 ]] || fail "a delete wasn't refused"
[[ $(code serving "/all/${artefact}" --request PUT --data x) == 403 ]] || fail "a write to the group wasn't refused"

echo "== The upstream loses the file: the cache still has it"
rm "${scratch}/repository/maven2/${artefact}"
[[ $(verdict serving "/test/${artefact}") == HIT ]] || fail "a file the upstream lost wasn't served from disk"

# The status page answers from inside the app (ingress is what reaches it from
# outside), and reports what the app has just done.
status=
for _ in $(seq 1 30); do
  status=$(docker exec serving curl --silent --fail "http://127.0.0.1:8099/cgi-bin/status?format=json") && break
  sleep 1
done
[[ -n "${status}" ]] || fail "the status page didn't answer"
jq --exit-status '.healthy == true and .storage.files >= 1 and .repositories[0].name == "test"' <<< "${status}" > /dev/null \
  || fail "the status page is wrong: ${status}"
page=$(docker exec serving curl --silent --fail "http://127.0.0.1:8099/cgi-bin/status") \
  || fail "the status page's HTML didn't answer"
grep -q "Maven cache" <<< "${page}" || fail "the status page's HTML didn't render"
root=$(docker exec serving curl --silent --fail "http://127.0.0.1:8099/") \
  || fail "the status page's root didn't answer"
grep -q 'url=cgi-bin/status' <<< "${root}" || fail "the status page's root doesn't lead to it"
stop serving

echo "== After a restart: the cache is still there"
start again "${data}"
wait_up again
[[ $(verdict again "/test/${artefact}") == HIT ]] || fail "the file didn't survive a restart"
stop again

echo "passed"

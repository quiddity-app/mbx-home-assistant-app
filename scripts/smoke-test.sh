#!/usr/bin/env bash
# Runs the app's image the way Home Assistant does, against a stand-in for the
# Supervisor, and checks what a person relies on: the cache refuses anyone
# without a token, takes a blob from one with it, still has the blob after a
# restart (so the database is durable), and stops cleanly.
#
# Usage: scripts/smoke-test.sh IMAGE
#
# The stand-in is the image's own httpd serving the one answer that bashio asks
# the Supervisor for, the app's options, since `bashio::config` doesn't read
# /data/options.json.
set -euo pipefail

image=${1:?usage: smoke-test.sh IMAGE}
run=$$
network="mbx-cache-test-$run"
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

fail() {
  echo "FAIL: $*" >&2
  for container in "${containers[@]}"; do
    echo "--- logs of ${container}" >&2
    docker logs "${container}" >&2 2>&1 || true
  done
  exit 1
}

docker network create "${network}" > /dev/null

# The Supervisor, answering for the app's options.
mkdir -p "${scratch}/www/addons/self/options"
# Ingress's port is the Supervisor's to choose (`ingress_port: 0`), so the app
# asks for it; the stand-in gives one.
printf '{"result": "ok", "data": {"ingress_port": 8099, "version": "test"}}\n' \
  > "${scratch}/www/addons/self/info"
docker run --detach --name "supervisor-${run}" --network "${network}" \
  --network-alias supervisor --volume "${scratch}/www:/www:ro" \
  --entrypoint httpd "${image}" -f -p 80 -h /www > /dev/null
containers+=("supervisor-${run}")

options() {
  printf '{"result": "ok", "data": %s}\n' "$1" > "${scratch}/www/addons/self/options/config"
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
  for _ in $(seq 1 90); do
    if logged "${name}" "${pattern}"; then
      return 0
    fi
    sleep 1
  done
  fail "${name} never logged '${pattern}'"
}

# Waits for the cache to answer, which is after its database is up.
wait_up() {
  for _ in $(seq 1 90); do
    if [[ $(code "$1" /v1/status) == 200 ]]; then
      return 0
    fi
    sleep 1
  done
  fail "$1 never answered /v1/status"
}

# The status code of a request made from inside the container: `code NAME PATH
# [curl options]`.
code() {
  local name=$1 path=$2
  shift 2
  docker exec "${name}" curl --silent --output /dev/null --write-out '%{http_code}' \
    --header "Mbx-Cache-Protocol: 1" "$@" "http://127.0.0.1:8080${path}" || true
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

data="mbx-cache-test-$run-data"
docker volume create "${data}" > /dev/null
volumes+=("${data}")

blob="hello from the smoke test"
hash=$(printf '%s' "${blob}" | sha256sum | cut -d' ' -f1)
size=${#blob}
path="/v1/blobs/sha256/${hash}/${size}"
auth=(--header "Authorization: Bearer secret" --header "Mbx-Cache-Namespace: acme/app")

echo "== No tokens: the app says so"
options '{"tokens": [], "allow_anonymous": false, "anonymous_read_namespaces": [], "database_url": "", "max_size_gib": 1, "retention_days": 1, "tailscale_auth_key": "", "tailscale_hostname": "mbx-cache", "listen_on_network": false, "tailscale_https": true, "tailscale_port": 41642, "log_level": "info"}'
start bare "${data}"
wait_for bare "No tokens are configured"
wait_for bare "not on a tailnet"
wait_up bare
stop bare

echo "== A token: refused without it, accepted with it"
options '{"tokens": [{"token": "secret", "read": ["acme/*"], "write": ["acme/app"]}], "allow_anonymous": false, "anonymous_read_namespaces": [], "database_url": "", "max_size_gib": 1, "retention_days": 1, "tailscale_auth_key": "", "tailscale_hostname": "mbx-cache", "listen_on_network": false, "tailscale_https": true, "tailscale_port": 41642, "log_level": "info"}'
start serving "${data}"
wait_up serving
[[ $(code serving "${path}" --request PUT --data "${blob}" --header "Mbx-Cache-Namespace: acme/app") == 401 ]] \
  || fail "an upload without a token wasn't refused"
[[ $(code serving "${path}" --request PUT --data "${blob}" --header "Authorization: Bearer secret" \
  --header "Mbx-Cache-Namespace: other/app") == 403 ]] || fail "an upload to a namespace the token can't write wasn't refused"
[[ $(code serving "${path}" --request PUT --data "${blob}" --header "If-None-Match: *" "${auth[@]}") == 201 ]] || fail "an upload with the token failed"
[[ $(code serving "${path}" "${auth[@]}") == 200 ]] || fail "the blob can't be read back"

# The status page answers from inside the app (ingress is what reaches it from
# outside), and reports what the app has just done.
# It starts alongside the cache and not after it, so it gets its own wait.
status=
for _ in $(seq 1 30); do
  status=$(docker exec serving curl --silent --fail "http://127.0.0.1:8099/cgi-bin/status?format=json") && break
  sleep 1
done
[[ -n "${status}" ]] || fail "the status page didn't answer"
jq --exit-status '.healthy == true and .database == "up" and .storage.blobs >= 1' <<< "${status}" > /dev/null \
  || fail "the status page is wrong: ${status}"
page=$(docker exec serving curl --silent --fail "http://127.0.0.1:8099/cgi-bin/status") \
  || fail "the status page's HTML didn't answer"
grep -q "Mr Boxington cache" <<< "${page}" \
  || fail "the status page's HTML didn't render"
# Ingress opens the root, which hands on to the page by a relative address.
root=$(docker exec serving curl --silent --fail "http://127.0.0.1:8099/") \
  || fail "the status page's root didn't answer"
grep -q 'url=cgi-bin/status' <<< "${root}" \
  || fail "the status page's root doesn't lead to it"
stop serving

echo "== After a restart: the blob is still there, so the database is durable"
start again "${data}"
wait_up again
[[ $(code again "${path}" "${auth[@]}") == 200 ]] || fail "the blob didn't survive a restart"
stop again

echo "passed"

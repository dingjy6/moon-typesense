#!/usr/bin/env bash
# Use an ephemeral Linux container. No credentials or host data are mounted.
set -euo pipefail
cd "$(dirname "$0")/.."
export TYPESENSE_API_KEY=only-for-this-disposable-instance
container=$(docker run --rm -d -p 127.0.0.1:18108:8108 \
  --tmpfs /data typesense/typesense:30.2 \
  --data-dir=/data --api-key="$TYPESENSE_API_KEY" --enable-cors=false)
cleanup() {
  docker stop "$container" >/dev/null || true
}
trap cleanup EXIT
for ((i=0; i<60; i++)); do
  if curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:18108/health | grep -Eq '"ok":[[:space:]]*true'; then
    moon run cmd/demo
    exit 0
  fi
  sleep 1
done
docker logs "$container" >&2
echo "Typesense did not become healthy" >&2
exit 1

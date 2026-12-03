#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
arch="$(uname -m)"
case "$arch" in x86_64|aarch64) ;; *) echo "Unsupported architecture: $arch" >&2; exit 1 ;; esac
key="$(just bst -o arch "$arch" show --deps none --format '%{full-key}' fsdk-containers.bst:oci/printing-runtime-layer.bst | tail -n 1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ "$key" =~ ^[0-9a-f]{64}$ ]] || { echo "Invalid runtime layer key: $key" >&2; exit 1; }
repo=ghcr.io/projectbluefin/printing-runtime-layer
# A new fsdk-containers ref can reach the merge queue before its
# printing-runtime-layer.yml run has pushed the layer (about 10 minutes), so
# wait a bounded time for the tag to appear instead of failing on the first miss.
wait_s="${RUNTIME_PARENT_WAIT:-1800}"
poll_s="${RUNTIME_PARENT_POLL:-60}"
deadline=$((SECONDS + wait_s))
until digest="$(skopeo inspect --format '{{.Digest}}' "docker://${repo}:${arch}-${key}")"; do
  if (( SECONDS + poll_s >= deadline )); then
    echo "Runtime layer ${repo}:${arch}-${key} is not published after ${wait_s}s" >&2
    exit 1
  fi
  echo "Runtime layer ${repo}:${arch}-${key} is not published yet; retrying in ${poll_s}s" >&2
  sleep "$poll_s"
done
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "Invalid runtime layer digest: $digest" >&2; exit 1; }
ref="${repo}@${digest}"
cosign verify \
  --certificate-identity https://github.com/projectbluefin/fsdk-containers/.github/workflows/printing-runtime-layer.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com "$ref" >/dev/null
tmp="$(mktemp -d "${PWD}/.runtime-parent.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
skopeo copy --preserve-digests "docker://${ref}" "oci:${tmp}:layer"
touch "$tmp/.gitkeep"
rm -rf runtime-parent
mv "$tmp" runtime-parent

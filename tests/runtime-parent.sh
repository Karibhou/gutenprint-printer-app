#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/project/scripts" "$tmp/project/runtime-parent" "$tmp/bin"
cp "$root/scripts/fetch-runtime-parent.sh" "$tmp/project/scripts/"
printf 'old\n' > "$tmp/project/runtime-parent/old"
export LOG="$tmp/log"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/uname" <<'EOF'
#!/bin/sh
echo x86_64
EOF
cat > "$tmp/bin/just" <<'EOF'
#!/bin/sh
printf '%064d\n' 1
EOF
cat > "$tmp/bin/skopeo" <<'EOF'
#!/bin/bash
printf 'skopeo %s\n' "$*" >> "$LOG"
if [[ "$1" == inspect ]]; then
  missing="$(cat "$MISSING")"
  if (( missing > 0 )); then
    echo "$((missing - 1))" > "$MISSING"
    echo 'manifest unknown' >&2
    exit 1
  fi
  printf 'sha256:%064d\n' 2
else
  mkdir -p "${4#oci:}"
fi
EOF
cat > "$tmp/bin/cosign" <<'EOF'
#!/bin/sh
printf 'cosign %s\n' "$*" >> "$LOG"
[ "${FAIL_VERIFY:-0}" = 0 ]
EOF
chmod +x "$tmp/bin/"*
repo=ghcr.io/projectbluefin/printing-runtime-layer
digest="sha256:$(printf '%064d' 2)"
export MISSING="$tmp/missing"
echo 0 > "$MISSING"
export FAIL_VERIFY=1
if bash "$tmp/project/scripts/fetch-runtime-parent.sh"; then
  echo 'unverified parent accepted' >&2; exit 1
fi
[[ -f "$tmp/project/runtime-parent/old" ]]
if grep -q '^skopeo copy ' "$LOG"; then
  echo 'unverified parent was downloaded' >&2; exit 1
fi
# The layer for the pinned key never appears: give up within the bounded
# wait and keep the previous parent.
echo 1000 > "$MISSING"
: > "$LOG"
if RUNTIME_PARENT_WAIT=0 RUNTIME_PARENT_POLL=0 bash "$tmp/project/scripts/fetch-runtime-parent.sh"; then
  echo 'unpublished parent accepted' >&2; exit 1
fi
[[ -f "$tmp/project/runtime-parent/old" ]]
if grep -q '^skopeo copy \|^cosign ' "$LOG"; then
  echo 'unpublished parent was verified or downloaded' >&2; exit 1
fi
# The layer is published while the merge queue is already building: keep
# polling until it appears, then verify and copy it.
echo 2 > "$MISSING"
: > "$LOG"
export FAIL_VERIFY=0
RUNTIME_PARENT_WAIT=60 RUNTIME_PARENT_POLL=0 bash "$tmp/project/scripts/fetch-runtime-parent.sh"
[[ "$(grep -c '^skopeo inspect ' "$LOG")" == 3 ]]
[[ ! -e "$tmp/project/runtime-parent/old" ]]
grep -F -- "--certificate-identity https://github.com/projectbluefin/fsdk-containers/.github/workflows/printing-runtime-layer.yml@refs/heads/main" "$LOG" >/dev/null
grep -F -- "skopeo copy --preserve-digests docker://${repo}@${digest} " "$LOG" >/dev/null

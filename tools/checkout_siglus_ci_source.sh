#!/usr/bin/env bash
# Materialize only public source from the audited Siglus checkout. The upstream
# gitlink also contains game screenshots and an unused binary font. Do not copy
# those into a clean-room job just because Git can fetch the commit.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
rel=third_party/siglus_rs
url=https://github.com/SMlc666/siglus_rs.git
expected=d9454dc6f58e1ca821a1e7fa64b01571147a704a
overlay="$root/native/cores/siglus/patches/d9454dc-source.patch"
if [[ "$(git config --file .gitmodules --get 'submodule.third_party/siglus_rs.url')" != "$url" ]]; then
    echo "The Siglus source repository changed; review it before updating the checkout rule." >&2
    exit 2
fi
read -r mode kind revision name < <(git ls-tree HEAD -- "$rel")
if [[ "$mode" != 160000 || "$kind" != commit || "$revision" != "$expected" || "$name" != "$rel" ]]; then
    echo "Expected exactly one pinned Siglus gitlink." >&2
    exit 2
fi
if [[ -L third_party || -L "$rel" ]]; then
    echo "Refusing a linked Siglus source location." >&2
    exit 2
fi
if [[ -e "$rel/.git" || -L "$rel/.git" ]]; then
    if [[ -L "$rel/.git" || "$(git -C "$rel" rev-parse HEAD)" != "$revision" ]]; then
        echo "Existing Siglus source is not the reviewed gitlink; use a fresh checkout." >&2
        exit 2
    fi
else
    mkdir -p -- "$rel"
    if ! first="$(find -P "$rel" -mindepth 1 -maxdepth 1 -print -quit)" || [[ -n "$first" ]]; then
        echo "Refusing to overwrite a non-empty Siglus source directory." >&2
        exit 2
    fi
    git init --quiet "$rel"
    git -C "$rel" remote add origin "$url"
    git -C "$rel" config remote.origin.promisor true
    git -C "$rel" config remote.origin.partialclonefilter blob:none
    git -C "$rel" sparse-checkout set --no-cone --stdin <<'PATHS'
/*
!/images/
!/manual/
!/platform/*
/platform/switch/
!/platform/switch/*
/platform/switch/runtime/
!/platform/switch/runtime/*
/platform/switch/runtime/Makefile
/platform/vita/
!/platform/vita/*
/platform/vita/player/
!/platform/vita/player/*
/platform/vita/player/Cargo.toml
!/icon/
!/crates/uk2/assets/shinonome_jis16.bin
PATHS
    git -C "$rel" -c protocol.allow=never -c protocol.https.allow=always \
        fetch --quiet --no-tags --depth=1 --filter=blob:none origin "$revision"
    git -C "$rel" -c protocol.allow=never -c protocol.https.allow=always \
        checkout --quiet --detach "$revision"
fi
test -f "$rel/crates/engine-detect/Cargo.toml"
test -f "$rel/crates/siglus_scene_vm/Cargo.toml"
# A future Gitlink can add assets under another name/location. Always check
# the actual worktree; sparse paths alone are not proof of a clean checkout.
bash tools/asset_free_ci_guard.sh
if ! git -C "$rel" diff --quiet "$revision" --; then
    echo "Refusing to change a locally modified Siglus checkout." >&2
    exit 2
fi
# Keep shared source changes reviewable in this PR; do not push a mutated
# vendor fork or follow a moving branch just to test the production library.
git -C "$rel" apply --check --whitespace=error "$overlay"
git -C "$rel" apply --whitespace=error "$overlay"
bash tools/asset_free_ci_guard.sh
printf 'SIGLUS_SOURCE_ONLY=%s OVERLAY=APPLIED\n' "$revision"

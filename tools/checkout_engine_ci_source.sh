#!/usr/bin/env bash
# Materialize audited public engine source from exact reviewed gitlinks.
# Source path profiles deliberately exclude upstream screenshots, game files
# and unused binaries. Never fetch the full worktree just because Git can.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
engine="${1:-}"
if (($# != 1)); then
    echo "Usage: checkout_engine_ci_source.sh siglus|ethornell" >&2
    exit 2
fi
case "$engine" in
    siglus)
        rel=third_party/siglus_rs
        url=https://github.com/SMlc666/siglus_rs.git
        ;;
    ethornell)
        rel=third_party/ethornell-rs
        url=https://github.com/SMlc666/ethornell-rs.git
        ;;
    *)
        echo "Unknown reviewed engine source profile: $engine" >&2
        exit 2
        ;;
esac
if [[ "$(git config --blob HEAD:.gitmodules --get "submodule.$rel.url")" != "$url" ]]; then
    echo "The $engine source repository changed; review it before updating the checkout rule." >&2
    exit 2
fi
# The reviewed gitlink is the only pin. Read it from HEAD, not the shell
# environment or .git/config, and accept only a full commit object ID.
if ! read -r mode kind revision name < <(git ls-tree HEAD -- "$rel") ||
   [[ "$mode" != 160000 || "$kind" != commit || "$name" != "$rel" ||
      ! "$revision" =~ ^[0-9a-f]{40}$ || "$revision" == 0000000000000000000000000000000000000000 ]]; then
    echo "Expected exactly one full $engine gitlink in HEAD." >&2
    exit 2
fi
if [[ -L third_party || -L "$rel" ]]; then
    echo "Refusing a linked $engine source location." >&2
    exit 2
fi
if [[ -e "$rel/.git" || -L "$rel/.git" ]]; then
    if [[ -L "$rel/.git" ]]; then
        echo "Refusing a linked $engine Git location." >&2
        exit 2
    fi
else
    mkdir -p -- "$rel"
    if ! first="$(find -P "$rel" -mindepth 1 -maxdepth 1 -print -quit)" || [[ -n "$first" ]]; then
        echo "Refusing to overwrite a non-empty $engine source directory." >&2
        exit 2
    fi
    git init --quiet "$rel"
    git -C "$rel" remote add origin "$url"
    git -C "$rel" config remote.origin.promisor true
    git -C "$rel" config remote.origin.partialclonefilter blob:none
    case "$engine" in
        siglus)
            git -C "$rel" sparse-checkout set --no-cone --stdin <<'PATHS'
/*
!/images/
!/manual/
!/platform/
!/icon/
!/crates/siglus_scene_vm/assets/Icon.png
!/crates/uk2/assets/shinonome_jis16.bin
PATHS
            ;;
        ethornell)
            # Only the upstream public synthetic sine test and technical audit
            # table are needed outside normal source/manifests.
            git -C "$rel" sparse-checkout set --no-cone --stdin <<'PATHS'
/Cargo.toml
/Cargo.lock
/LICENSE
/.cargo/config.toml
/crates/*/Cargo.toml
/crates/*/build.rs
/crates/*/src/
/crates/ethornell-vm/EMBEDDING.md
/crates/ethornell-vm/examples/embedded.rs
/crates/ethornell-vm/tests/embedded.rs
/crates/ethornell-vm/testdata/sine-440hz-10007-frames.ogg
/src/adr/wave-master-265-5-abi-audit.csv
PATHS
            ;;
    esac
    git -C "$rel" -c protocol.allow=never -c protocol.https.allow=always \
        fetch --quiet --no-tags --depth=1 --filter=blob:none origin "$revision"
    git -C "$rel" -c protocol.allow=never -c protocol.https.allow=always \
        checkout --quiet --detach "$revision"
fi
if [[ "$(git -C "$rel" rev-parse --verify 'HEAD^{commit}')" != "$revision" ]]; then
    echo "$engine source is not the reviewed gitlink; use a fresh checkout." >&2
    exit 2
fi
test -f "$rel/Cargo.toml"
case "$engine" in
    siglus)
        test -f "$rel/crates/engine-detect/Cargo.toml"
        test -f "$rel/crates/siglus_scene_vm/Cargo.toml"
        ;;
    ethornell)
        test -f "$rel/crates/ethornell-vm/Cargo.toml"
        test -f "$rel/crates/ethornell-vm/tests/embedded.rs"
        ;;
esac
if ! git -C "$rel" diff --quiet "$revision" --; then
    echo "Refusing a locally modified $engine checkout." >&2
    exit 2
fi
# A future Gitlink can add assets under another name/location. Always check
# the actual worktree; sparse paths alone are not proof of a clean checkout.
bash tools/asset_free_ci_guard.sh
printf '%s_SOURCE_ONLY=%s\n' "${engine^^}" "$revision"

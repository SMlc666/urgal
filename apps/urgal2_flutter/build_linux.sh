#!/usr/bin/env bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
shell="$root/apps/urgal2_flutter"
# Release acceptance uses the exact official archive and its framework commit.
: "${FLUTTER_SDK_ARCHIVE:?Specify the locally verified Flutter SDK archive path}"
[[ "$(sha256sum < "$FLUTTER_SDK_ARCHIVE" | cut -d' ' -f1)" == 42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468 ]]
flutter --version --machine | python3 -c 'import json,sys; x=json.load(sys.stdin); assert (x["frameworkVersion"],x["dartSdkVersion"],x["frameworkRevision"])==("3.50.4","3.14.4","fd84ba6db81a704a5cc59ea539c3ecc244c930b3"), x.get("frameworkRevision")'
# Require the actual reviewed SDK/package lock; never quietly resolve a release.
git -C "$root" ls-files --error-unmatch apps/urgal2_flutter/pubspec.lock >/dev/null
git -C "$root" diff --quiet HEAD -- apps/urgal2_flutter/pubspec.lock
test -s "$shell/pubspec.lock"
mkdir -p "$shell/build"
stage="$(mktemp -d -- "$shell/build/linux.XXXXXXXX")"
flutter create --no-pub --platforms=linux --org org.urgal --project-name=urgal2_shell "$stage"
cp -- "$shell/pubspec.yaml" "$stage/pubspec.yaml"
cp -- "$shell/pubspec.lock" "$stage/pubspec.lock"
# The stock template includes flutter_lints, not part of our reviewed closure.
rm -f -- "$stage/analysis_options.yaml"
cp -- "$shell/lib/"*.dart "$stage/lib/"
# Remove only the stock generated placeholder test, not user/project files.
rm -f -- "$stage/test/widget_test.dart"
cp -- "$shell/test/"*.dart "$stage/test/"
(
  cd "$stage"
  flutter pub get --enforce-lockfile
  flutter analyze --no-pub
  flutter test --no-pub --reporter expanded --timeout 30s | tee "$stage/flutter-tests.txt"
  grep -E '^[0-9]+:[0-9]+ \+16: All tests passed!$' "$stage/flutter-tests.txt"
  flutter build linux --release --no-pub
)
export CARGO_TARGET_DIR="$stage/native-target"
native_manifest="$root/native/runtime2/Cargo.toml"
features=desktop-window,siglus-upstream-fixture,ethornell-upstream
# Reuse the locked public upstream generated fixture, not a forked or game
# file. Metadata resolves the exact Cargo checkout; verify its source bytes.
metadata="$stage/native-metadata.json"
cargo +1.101.0 metadata --manifest-path "$native_manifest" --locked --features "$features" --format-version=1 --filter-platform x86_64-unknown-linux-gnu > "$metadata"
export SIGLUS_FIXTURE_MODULE="$stage/siglus-generated-module.rs"
python3 -B - "$metadata" "$SIGLUS_FIXTURE_MODULE" <<'PY_FIXTURE'
from hashlib import sha256
import json,sys
from pathlib import Path
rev="31dde36981d5ba94080603394c7d4df0d159e91e"
packages=json.loads(Path(sys.argv[1]).read_text())["packages"]
selected=[p for p in packages if p["name"]=="siglus_scene_vm" and p["source"]==f"git+https://github.com/xmoezzz/siglus_rs?rev={rev}#{rev}"]
assert len(selected)==1,"unexpected locked Siglus source"
fixture=(Path(selected[0]["manifest_path"]).parent/"tests/support/scene_fixture.rs").resolve(strict=True)
assert sha256(fixture.read_bytes()).hexdigest()=="9868ea9edd73240aea8e4e5d6aa15ab58a524c146aab5e7d854bf46db23230d5","unexpected generated fixture source"
Path(sys.argv[2]).write_text(f'#[path = {json.dumps(str(fixture),ensure_ascii=False)}]\nmod scene_fixture;\n')
PY_FIXTURE
cargo +1.101.0 clippy --manifest-path "$native_manifest" --locked --release --all-targets --features "$features" -- -D warnings
cargo +1.101.0 build --manifest-path "$native_manifest" --locked --release --features "$features"
bundle="$stage/build/linux/x64/release/bundle"
test -x "$bundle/urgal2_shell"
install -D -m 0755 "$CARGO_TARGET_DIR/release/urgal-native-runtime" "$bundle/libexec/urgal-native-runtime"
printf 'Urgal Linux generated demo bundle: %s\n' "$bundle"

#!/usr/bin/env bash
# A strict generated-only hosted lane. Caller performs typed route/admission.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
shell="$root/apps/urgal2_flutter"
[[ "${RUNNER_OS:-}" == Linux && -d "${RUNNER_TEMP:?}" ]]
# No eviction of other jobs/caches; a genuine low-space runner fails early.
for filesystem in "$RUNNER_TEMP" "$shell"; do
  [[ "$(df -Pk "$filesystem" | awk 'NR==2 {print $4}')" -ge 10485760 ]]
done
(
  cd "$shell"
  python3 -B -m unittest -v test_live_shell_x11
)
work="$(mktemp -d -- "$RUNNER_TEMP/urgal2-flutter.XXXXXXXX")"
archive="$work/flutter_linux_3.50.4-stable.tar.xz"
url='https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.4-stable.tar.xz'
curl --fail --silent --show-error --location --max-time 700 "$url" -o "$archive"
echo "42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468  $archive" | sha256sum -c --strict
tar -xJf "$archive" -C "$work"
export PATH="$work/flutter/bin:$PATH" FLUTTER_SDK_ARCHIVE="$archive"
export FLUTTER_SUPPRESS_ANALYTICS=true CI=true PUB_CACHE="$work/pub-cache"
# No user data or SDK compiled artifacts in source. The build uses its exact
# real lock, tests/analyzer, official Linux template and locked Rust player.
bash "$shell/build_linux.sh" | tee "$work/build.txt"
mapfile -t bundles < <(sed -n 's/^Urgal Linux generated demo bundle: //p' "$work/build.txt")
[[ ${#bundles[@]} == 1 && "${bundles[0]}" == "$shell/build/"*'/bundle' ]]
bundle="${bundles[0]}"
test -x "$bundle/urgal2_shell" && test -x "$bundle/libexec/urgal-native-runtime"
shopt -s nullglob
icds=(/usr/share/vulkan/icd.d/lvp_icd*.json)
[[ ${#icds[@]} == 1 && -s "${icds[0]}" ]]
for backend in vulkan gl; do
  if [[ "$backend" == vulkan ]]; then
    export VK_DRIVER_FILES="${icds[0]}" VK_ICD_FILENAMES="${icds[0]}"
  else
    unset VK_DRIVER_FILES VK_ICD_FILENAMES
  fi
  # No desktop/session of the runner user is reused. The separate process
  # receives normal X11 keyboard/window events; only generated pixels sampled.
  URGAL2_GENERATED_XVFB=1 WGPU_BACKEND="$backend" EGL_PLATFORM=x11 LIBGL_ALWAYS_SOFTWARE=1 \
    timeout --kill-after=5s 240s xvfb-run -a --server-args='-screen 0 1024x768x24 -nolisten tcp' \
    python3 -B "$shell/live_shell_x11.py" "$bundle" "$backend" | tee "$work/$backend.txt"
  grep -Fx "urgal2 shell PASS configured_backend=$backend starts=2 input_flips=2 shell_close=1 native_close=1 reopened_count=2" "$work/$backend.txt"
  grep -Fx "urgal2 direct shells PASS configured_backend=$backend siglus=2 ethornell=2 shell_close=2 native_close=2 reopened_counts=2,2,2" "$work/$backend.txt"
  grep -Fx "urgal2 Entis shell PASS configured_backend=$backend starts=2 full_frames=6 pixels_checked=460800 shell_close=1 native_close=1 reopened_count=2 inactive_history=unchanged selection_refused=2" "$work/$backend.txt"
done

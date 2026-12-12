#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

if [[ $# != 2 ]]; then
  echo "Usage: $0 PINNED_ARC_UNPACKER NEW_OUTPUT_DIR" >&2
  exit 2
fi
project="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
vendor="$(cd -- "$1" && pwd -P)"
out="$(realpath -m -- "$2")"
if [[ -e "$out" || "$out/" == "$project/"* ]]; then
  echo "Choose a new output directory outside godot_port." >&2
  exit 2
fi
for tool in g++ gcc gcov cmake ctest python3; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
mkdir -p -- "$out"/{build,gcov}
cmake -S "$project/tools/codec" -B "$out/build" \
  -DAU_SOURCE_DIR="$vendor" -DYZK_BUILD_GDEXTENSION=OFF \
  -DYZK_CODEC_CORE_TESTS=ON -DCMAKE_BUILD_TYPE=Debug \
  -DCMAKE_C_COMPILER="$(command -v gcc)" -DCMAKE_CXX_COMPILER="$(command -v g++)" \
  -DCMAKE_CXX_FLAGS=--coverage -DCMAKE_EXE_LINKER_FLAGS=--coverage
cmake --build "$out/build" --target codec_core_check_targets --parallel "${YOSUGA_BUILD_JOBS:-2}"

# This allowlist uses fixed or writer-generated *valid* inputs. It is a
# measurable regression suite, not a fuzzer or a malformed-media harness.
(
  cd "$out/build"
  ctest --output-on-failure --timeout 90 -R \
    '^codec_(public_consumer|shading_parity|positive_decode|valid_corpus_properties)$'
)

object_root="$out/build/CMakeFiles/yzk_codec_core_objects.dir/core"
find "$object_root" -name '*.gcno' -print0 | while IFS= read -r -d '' object; do
  (cd "$out/gcov" && gcov --json-format --branch-probabilities --preserve-paths "$object" >> "$out/gcov.log")
done
python3 - "$project/tools/codec/core" "$out" <<'PY'
import gzip
import json
from pathlib import Path
import sys

source, output = map(Path, sys.argv[1:])
per_file = {}
for report in sorted((output / "gcov").glob("*.gcov.json.gz")):
    with gzip.open(report, "rt", encoding="utf-8") as f:
        data = json.load(f)
    for entry in data["files"]:
        raw_path = Path(entry["file"])
        code = (raw_path if raw_path.is_absolute() else Path(data["current_working_directory"]) / raw_path).resolve()
        if not code.is_relative_to(source) or code.suffix != ".cc":
            continue
        name = str(code.relative_to(source))
        if name.startswith("tests/") or name.startswith("vendor/"):
            continue
        lines, branches = per_file.setdefault(name, ({}, {}))
        for line in entry["lines"]:
            number = int(line["line_number"])
            lines[number] = lines.get(number, False) or bool(line["count"])
            for idx, branch in enumerate(line.get("branches", [])):
                key = (number, idx)
                branches[key] = branches.get(key, False) or bool(branch["count"])
summary = {name: {"lines_executed": sum(lines.values()), "lines": len(lines),
                  "branches_taken": sum(branches.values()), "branches": len(branches)}
           for name, (lines, branches) in sorted(per_file.items())}
if not summary or not any(x["lines_executed"] for x in summary.values()):
    raise SystemExit("No native core execution evidence found")
report = {"scope": "standalone core, positive tests only, excludes vendor and test files",
          "files": summary}
path = output / "positive-coverage.json"
path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
print(path)
PY

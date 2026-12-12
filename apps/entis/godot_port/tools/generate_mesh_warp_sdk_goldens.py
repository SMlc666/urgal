#!/usr/bin/env python3
"""Emit synthetic pose hashes from user-local, fingerprinted EntisGLS3 SDK files.

No SDK code is redistributed. The caller supplies the GLS3 directory in the
official EntisGLS4.07.03 package; the private temporary compiler inputs are removed.
Stdout contains only digests of our synthetic point coordinates.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

IMPLEMENTATION = "05fd919f6841a1821d4757b510aa8fb4416df8ae60554a352ec52e3ab103a511"
VECTOR_HEADER = "87bfec856563b42d8aff38d28bfc7f553145f629cd228090849619952d20b4f1"
COUNTS = (1, 2, 3, 4, 7, 17, 31, 32)
POINTS = 12


def checked(path: Path, digest: str) -> str:
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"unexpected SDK version for {path.name}")
    return data.decode("cp932")


def braces(source: str, start: str) -> str:
    first = source.index("{", source.index(start))
    depth = 0
    for i in range(first, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if depth == 0:
                return source[first : i + 1]
    raise ValueError("unterminated SDK snippet")


def coordinate(frame, point, axis):
    return (((frame * 32771 + point * 823 + axis * 79 + 314159) % 65521)
            - 32760) * 1.001 / 131.0


def fixture(sdk: Path, cxx: str):
    source = checked(sdk / "GLS3/Source/glssupsprite.cpp", IMPLEMENTATION)
    header = checked(sdk / "EGL/Include/egl2d.h", VECTOR_HEADER)
    vector = braces(header, "struct\tE3D_VECTOR_2D")
    method = source[source.index("void ECSSuperSprite::SetDegreeOnMeshWarp") :]
    interpolation = braces(method, "if ( m_nMeshListSize >= 2 )")
    scaffold = """
#include <cstdio>
#include <cstring>

using REAL32 = float;
struct E3D_VECTOR_2D %s;

int main() {
    const long nMeshSize = %d;
    E3D_VECTOR_2D source[nMeshSize * 32], pose[nMeshSize];
    int m_nMeshListSize;
    while (std::fread(&m_nMeshListSize, sizeof(int), 1, stdin) == 1) {
        const size_t count = m_nMeshListSize * nMeshSize;
        if (std::fread(source, sizeof(source[0]), count, stdin) != count)
            return 1;
        E3D_VECTOR_2D *m_pMesh = pose, *m_pMeshList = source;
        for (unsigned int nDegree = 0; nDegree < 256; ++nDegree) {
            long i;
            std::memcpy(pose, source, sizeof(pose));
            if (m_nMeshListSize >= 2) %s
            if (std::fwrite(pose, sizeof(pose[0]), nMeshSize, stdout) != nMeshSize)
                return 1;
        }
    }
}
"""
    # Compatibility detail: in this legitimate comparison domain 0..255
    # the SDK never selects a missing successor. 256 is tested separately
    # in the port (deterministic last pose, not attributed to SDK execution).
    interpolation = re.sub(r"::eslMoveMemory(?=\s*\()", "std::memcpy", interpolation)
    with tempfile.TemporaryDirectory(prefix="mesh-warp-sdk-") as temp:
        test = Path(temp)
        local_source = test / "reference.cc"
        local_binary = test / "reference"
        local_source.write_text(scaffold % (vector, POINTS, interpolation), encoding="utf-8")
        subprocess.run([cxx, "-std=c++17", "-O2", "-fno-fast-math",
                        "-ffp-contract=off", "-Wall", "-Wextra",
                        str(local_source), "-o", str(local_binary)], check=True)
        args = b"".join(
            struct.pack("<i", count) + b"".join(
                struct.pack("<f", coordinate(frame, point, axis))
                for frame in range(count) for point in range(POINTS) for axis in range(2)
            )
            for count in COUNTS
        )
        result = subprocess.run([str(local_binary)], input=args, capture_output=True, check=True).stdout
    stride = 256 * POINTS * 2 * 4
    if len(result) != stride * len(COUNTS):
        raise ValueError("reference emitted wrong number of binary32 coordinates")
    return {str(count): hashlib.sha256(result[i*stride:(i+1)*stride]).hexdigest()
            for i, count in enumerate(COUNTS)}


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("sdk_entisgls3_root", type=Path)
    cli.add_argument("--cxx", default="c++")
    options = cli.parse_args()
    if sys.byteorder != "little":
        cli.error("this witness format requires a little-endian compiler target")
    print(json.dumps(fixture(options.sdk_entisgls3_root, options.cxx), indent=2))

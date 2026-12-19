# Prepare an existing Colab CPU runtime for Symphonic Rain

This stages a private Ubuntu Noble x86-64 worker. It does not allocate a session,
sign in, change a payment or GPU setting, launch Wine/Godot, start a display or
audio server, play the game, mount Drive, or touch saves. Use one retained
session and wait for the current runtime owner to finish setup before running this.
These are runtime-side commands; do not run `--apply` on a workstation.

Copy only `tools/deploy_urgal_colab.py` into the already selected user's private
`/content` directory using your approved source-file route. `doctor` is read-only:

```sh
colab exec --session SESSION --timeout 80 'python3 -B /content/deploy_urgal_colab.py'
colab exec --session SESSION --timeout 80 'python3 -B /content/deploy_urgal_colab.py --step wine32'
```

Proceed only if `noble-colab-x86_64=yes` and the boot ID is the one reported in
the intended session. A matching boot ID does not replace verifying the CLI's
session name. The guard also requires a real root-owned /content that is not
group/other-writable. It is a local sanity check, not Colab attestation.
Repeated options are rejected. To apply exactly one stage:

```sh
colab exec --session SESSION --timeout 80 'python3 -B /content/deploy_urgal_colab.py --step arch --apply --expect-boot-id BOOT_ID'
```

Repeat that command manually for `index`, `wine32`, `support`, `locale`,
`godot-fetch`, `godot-unpack`, `game-fetch`, then `game-unpack`. Use
--seconds 70 if needed while keeping the outer CLI budget higher. This is a
cooperative checkpoint, not an up-to-the-millisecond filesystem/network limit.
No automatic
retry or chained install. Exit 0 means done or independently verified already
present; 75 means a resumable range, time budget, or cooperating installer lock;
1 means stop and inspect. A failed/timed-out package command can leave native
dpkg work; do not repeat an install while a package process has its lock, and
inspect `dpkg --audit` before further package work. Do not infer a live runtime
from a local completion marker.

APT is scoped to a private signed Ubuntu Noble source list, uses fixed system
executables, and does not inherit ambient package config, URL or token variables.
Wine32 and its
wrapper are pinned to Noble `9.0~repack-4build3`; normal Noble support packages
use versions available in the signed indexes, validated by dpkg and recorded
locally. `locale` generates `ja_JP.UTF-8` only when not present. `godot-fetch` and
`godot-unpack` use the pinned [official Godot 4.7-stable](https://github.com/godotengine/godot-builds/releases/expanded_assets/4.7-stable)
ZIP and separately pin its ELF. A verified owner-only Godot binary already in the
canonical private location is reused without another ZIP copy.

Both game steps require `--game-manifest /absolute/private/approved-release.json`.
Keep that small, mode-0600 JSON on the already selected runtime, separate from the
deployment source and any download link. Its schema is `urgal-sr-zip-v1`. The
required keys are `schema`, `archive_bytes`, `entries`, `expanded_bytes`,
`archive_sha256`, and `executable_sha256`. Record exact sizes/count and lowercase
SHA-256 pins from an independently authorized original distribution. Do not create
pins from a download you are trying to authenticate. For an existing deployment,
the prior explicit reference pins remain recoverable via
`git show 07b753d:tools/deploy_urgal_colab.py`. Other installer stages and doctor
do not read or require the manifest.

For the original distribution, prefer the same existing authorized local ZIP
for both game stages: add `--local-zip /absolute/private/path.zip`. This validates
the pinned file in place and copies neither the ZIP nor its parent data. If a
direct authorized source must be fetched, provide `URGAL_SR_ZIP_URL` by a private
runtime environment input, not a pasted command line, source, config, or log.
For this remote-only stage also give its separately approved public origin,
for example `--trusted-origin https://assets.example.net`. That option carries
only an origin, never a path or signed query. If no trusted origin is supplied
or it does not exactly match the URL's origin, no remote request is made.
Only the exact pinned HTTPS file is accepted, with at most 128 MiB per invocation.
A direct host that does not support the exact requested ranges, or responds with
an auth/confirmation page, is blocked. The private source may stay on the same
trusted HTTPS origin only (standard port, strict ASCII DNS labels and alphabetic
public suffix; no IP literals, legacy numeric aliases, IDNA or local-only names);
use the final trusted direct path or prefer a local verified ZIP. Only the fixed
official Godot asset may cross to GitHub's known release-asset CDN path. Hash
verification is not authority to request a new host. DNS is trusted for the
operator-chosen host; this is not a general URL proxy or a DNS-rebinding defense.
The script never requests or stores authentication credentials.

One shared extraction is published at
`/content/urgal-sr-private/material/シンフォニック＝レイン/SR`. Installer entries
are not deployed; slash tricks, links, non-whitelisted entries and case aliases are
refused. The full archive hash is pinned and verification and extraction use the
same no-follow descriptor with identity rechecks. Reused members are compared to
the exact archive member digest and SR.exe has an independent pin. Completed members
are reused on retry; files interrupted mid-extraction are restaged. Final artifact
and tree publication requires Linux atomic no-replace rename in the same
filesystem; unsupported filesystems stop rather than fall back to overwrite.
The deployment lock protects cooperating invocations in the owned staging tree.
Neither locking nor the checks claim safety against an uncooperative root writer
or power-loss durability. The private log records step names/status only under `.urgal-deploy-v1`. The owner-only directory permissions
are not a security barrier against another root process in the runtime.

Offline test command from repository root: `python3 -B -m unittest discover -s tools -p test_deploy_urgal_colab.py`.
Before routine use, independently verify the hands-off CLI workflow on the intended
retained worker: doctor sentinel, signed apt source access, idempotent package
probes, actual HTTP Range response (if needed), and shared path adoption. This
tool's automated tests use fake packages/download/storage. A separately authorized
operator verified x11-utils and standard authenticated xvfb-run at both 16- and
24-bit color on the intended Colab CPU, including rejection of an unauthenticated
client; this script does not start Xvfb. No claim the new script ran there, configured
Wine prefixes, launched a game, or reproduced Windows timing.

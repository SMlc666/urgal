# Local authored Godot process seed transport

This test performs one transfer at the real app's already-settled,
unclicked A01 PC1162 source. It reuses the existing authored software
fixture's route **up to** the source, including that fixture's prior
modeled Godot events. It does not run the five-edge continuation or
deliver any input after the source.

The parent starts the exact supplied Godot 4.7 binary as a dedicated
headless child with inherited anonymous pipes and an isolated private
profile. It verifies the process, the actual previous file generation
from the legacy writer, and the internal Godot Window and VM identities.
The strict request carries a fresh parent challenge, the same nonce,
process, old generation and receiver identities. The child's bounded
byte read is native-free using stock [Godot OS byte
stdin](https://github.com/godotengine/godot/blob/4.7-stable/doc/classes/OS.xml#L3505-L3522).
The headless authored fixture has already stopped player processing at
this wait; the parent watchdog bounds the remaining pipe wait. Do not
reuse the blocking main-thread read in a live graphical worker.

The child adopts its existing private file through the fenced writer
transfer, independently checks a new same-source composed software
frame and rechecks the queued old callback. Its reply is *provisional*:
the parent independently verifies the same stream's fresh generation,
then closes stdin. The child rejects any trailing byte, even after a
provisional reply. Only the final receipt, revocation packet and clean
exit complete the test. A stale generation or wrong receiver cannot
publish a newer seed; a trailing byte cannot turn a provisional reply
into success. The launcher prints fixed labels only.

Run in the already isolated and imported checkout using the existing
authorized authored NoSync source; no download or other runtime is
used:

~~~
/usr/bin/python3 -B tools/sr_runtime_observer/check_a01_godot_seed_process.py --self-test
/usr/bin/python3 -B tools/sr_runtime_observer/check_a01_godot_seed_process.py \
  --godot /path/to/pinned-godot --game /path/to/authorized-nosync-source
~~~

Repeat with each `--case wrong-receiver`, `--case stale-generation`
and `--case trailing` for the separate deliberate controls. The launcher
builds a stripped child environment and only uses private files.
Receipt deadlines are fixture bounds, not player latency measurements.
This rehearses an actual Godot process and its headless composed frame,
not X11 or physical presentation. An actual live Godot XID/pixel bracket,
trusted after-close control with asynchronous IO, original parity,
and any protected caller remain NOT_RUN.

# Original-only, single-download opening diagnostics

When both the larger-window and low-volume WGL diagnostics are useful,
choose `original-diagnostic-matrix` in the owner-approved manual opening
workflow. The existing `drive_source` still selects exactly one approved
source. Both arms use the same archive pinned by SHA-256, with no additional
Drive download or reusable cache. The existing downloader keeps its own
bounded retry policy for a single fetch.

The two arms are sequential: `windowed_large` first, then `present_core`.
The parent checks the archive pin during each fresh extraction, then runs
the existing worker with a separate temporary home, extraction, report,
X11 display and Wine prefix. The first temporary arm is removed before the
second extraction begins. Each worker has a 170-second run deadline plus
the existing 35-second cleanup grace. A missing or invalid receipt after a
normal worker exit does not erase the other arm. An abnormal exit (including
a timeout or unexpected result code) leaves independent fixture cleanup
unverified, so the next arm reports `prior_arm_cleanup_unverified` instead
of launching another fixture. Source verification failures prevent starting a
worker against failed bytes.

Read the two independently validated `OPENING_MATRIX_ARM=… CURSOR=…
SUMMARY=…` log cells. The respective standalone diagnostic receipt schema
still determines whether a worker's detail can be published. There are no
new writable GitHub permissions, screenshots, artifacts, Godot builds, or
paired comparison in this mode. The expected workflow result remains
`ORIGINAL_PAIR=NOT_RUN`; it is not a parity verdict.

Use the standalone modes when only one measurement is needed. Other
workflow modes, download pins, and evidence publishing are unchanged.

Even a normal worker exit is insufficient if the parent supervisor
adopted a fixture child. Only a kernel confirmation that there are no
children permits the next arm; a live or waitable adopted child leaves
the remaining arm `NOT_RUN`. The parent does not signal unknown groups.

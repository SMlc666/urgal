#!/usr/bin/env bash
# Mock controls have no files, tools or processes to kill.
set -euo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/cold-lifecycle.sh"
work=not_an_actual_directory
receipt='SYNTH_WINE_NOBLE_COLD=LOADED marker=exact adjacent=rejected'

cold_prefix_scope() { return "$scope"; }
cold_server_wait() { if [[ "$1" == 10 ]]; then return "$wait_first"; else return "$wait_retry"; fi; }
cold_server_stop() { echo mock_stop; return 1; }
cold_scratch_remove() { return "$remove"; }

check() {
    local expected_status="$1" primary="$2" expected_server="$3" scratch="$4"
    shift 4
    local actual_status=0 transcript
    transcript="$(cold_finalize "$rc")" || actual_status=$?
    [[ "$actual_status" == "$expected_status" ]]
    grep -Fxq "SYNTH_WINE_NOBLE_COLD_STAGE=$primary" <<<"$transcript"
    grep -Fxq "SYNTH_WINE_NOBLE_COLD_SERVER=$expected_server" <<<"$transcript"
    grep -Fxq "SYNTH_WINE_NOBLE_COLD_SCRATCH=$scratch" <<<"$transcript"
    if [[ "$expected_status" == 0 && "$primary" == VERIFIED:marker_receipt ]]; then
        grep -Fxq "$receipt" <<<"$transcript"
    else
        ! grep -Fxq "$receipt" <<<"$transcript"
    fi
    if [[ "${1:-}" == stopped ]]; then
        grep -Fxq mock_stop <<<"$transcript"
    else
        ! grep -Fxq mock_stop <<<"$transcript"
    fi
}

rc=0 phase=receipt cold_result=marker_receipt scope=0 wait_first=0 wait_retry=0 remove=0
check 0 VERIFIED:marker_receipt VERIFIED:wait VERIFIED:removed
rc=1 phase=pe_marker cold_result= wait_first=134
check 1 REFUSED:pe_marker REFUSED:wait_signal NOT_RUN:retained
rc=1 phase=wine_exec cold_result= wait_first=127
check 1 REFUSED:wine_exec REFUSED:wait_exec NOT_RUN:retained
rc=1 phase=pe_adjacent cold_result= wait_first=0
check 1 REFUSED:pe_adjacent VERIFIED:wait VERIFIED:removed
rc=0 phase=receipt cold_result=marker_receipt wait_first=124
check 1 VERIFIED:marker_receipt REFUSED:wait_timeout_recovered VERIFIED:removed stopped
wait_retry=1
check 1 VERIFIED:marker_receipt REFUSED:wait_timeout_unresolved NOT_RUN:retained stopped
wait_first=1
check 1 VERIFIED:marker_receipt REFUSED:wait_exit NOT_RUN:retained
wait_first=0 remove=1
check 1 VERIFIED:marker_receipt VERIFIED:wait REFUSED:remove
scope=2 remove=0
check 1 VERIFIED:marker_receipt REFUSED:prefix_scope NOT_RUN:retained
scope=1
check 1 VERIFIED:marker_receipt REFUSED:missing_prefix VERIFIED:removed
rc=0 cold_result=preflight
check 0 VERIFIED:preflight NOT_RUN:no_prefix VERIFIED:removed
rc=1 phase=display_start cold_result=
check 1 REFUSED:display_start NOT_RUN:no_prefix VERIFIED:removed
printf 'SYNTH_WINE_NOBLE_COLD_LIFECYCLE=CONTROLS_PASS\n'

# State and receipt logic for the fixed generated Wine child.
# Caller binds scope, wait, stop and remove to its own private work/prefix.
cold_finalize() {
    local original_rc="$1" final_rc=0 check_rc=0 safe_remove=1 reason
    if ((original_rc == 0)) && [[ "$cold_result" == preflight || "$cold_result" == marker_receipt ]]; then
        echo "SYNTH_WINE_NOBLE_COLD_STAGE=VERIFIED:$cold_result"
    else
        echo "SYNTH_WINE_NOBLE_COLD_STAGE=REFUSED:$phase"
        final_rc=1
    fi

    cold_prefix_scope || check_rc=$?
    if ((check_rc == 0)); then
        cold_server_wait 10 || check_rc=$?
        case "$check_rc" in
        0) echo 'SYNTH_WINE_NOBLE_COLD_SERVER=VERIFIED:wait';;
        124)
            # Only a timed-out wait can justify scoped stop, not a missing
            # invocation, invalid namespace, or innocent absence of a server.
            cold_server_stop || :
            if cold_server_wait 6; then
                echo 'SYNTH_WINE_NOBLE_COLD_SERVER=REFUSED:wait_timeout_recovered'
            else
                echo 'SYNTH_WINE_NOBLE_COLD_SERVER=REFUSED:wait_timeout_unresolved'
                safe_remove=0
            fi
            final_rc=1
            ;;
        *)
            case "$check_rc" in
            126|127) reason=wait_exec;;
            *) if ((check_rc > 128)); then reason=wait_signal; else reason=wait_exit; fi;;
            esac
            echo "SYNTH_WINE_NOBLE_COLD_SERVER=REFUSED:$reason"
            safe_remove=0
            final_rc=1
            ;;
        esac
    elif ((check_rc == 1)); then
        if [[ "$cold_result" == marker_receipt ]]; then
            echo 'SYNTH_WINE_NOBLE_COLD_SERVER=REFUSED:missing_prefix'
            final_rc=1
        else
            echo 'SYNTH_WINE_NOBLE_COLD_SERVER=NOT_RUN:no_prefix'
        fi
    else
        echo 'SYNTH_WINE_NOBLE_COLD_SERVER=REFUSED:prefix_scope'
        safe_remove=0
        final_rc=1
    fi

    if [[ -z "$work" ]]; then
        echo 'SYNTH_WINE_NOBLE_COLD_SCRATCH=NOT_RUN:not_created'
    elif ((safe_remove == 0)); then
        echo 'SYNTH_WINE_NOBLE_COLD_SCRATCH=NOT_RUN:retained'
    elif cold_scratch_remove; then
        echo 'SYNTH_WINE_NOBLE_COLD_SCRATCH=VERIFIED:removed'
    else
        echo 'SYNTH_WINE_NOBLE_COLD_SCRATCH=REFUSED:remove'
        final_rc=1
    fi
    if ((final_rc == 0)) && [[ "$cold_result" == marker_receipt ]]; then
        echo "$receipt"
    fi
    return "$final_rc"
}

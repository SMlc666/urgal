"""Fabricated Wine 9 grammar controls; no processes, pixels, or data files."""

from check_wine_gdi import require
from wine_gdi_relay import FixtureRelay

A, B, OWNER, HWNDA, HWNDB = 0x80002, 0x80003, 0xab, 0x10001, 0x10002
BIND = b"1.001:00ab:00cc:trace:x11drv:X11DRV_ExtEscape SET_DRAWABLE hdc 0x2010 drawable %x dc_rect (0,0)-(160,120)\n"
CALL = (b"1.002:00ab:00cc:Call GDI32.BitBlt("
        b"00002010,0000003c,00000028,00000020,00000020,%08x,00000000,00000000,00cc0020)"
        b" ret=00401234\n")
RET = b"1.003:00ab:00cc:Ret  GDI32.BitBlt() retval=%08x ret=00401234\n"
OK, BAD, MISSING = "VERIFIED", "GRAMMAR_OR_RECEIPT_MISMATCH", "NOT_RUN_RECEIPT_MISSING"


def run():
    t = FixtureRelay()
    for xid, want in ((A, True), (B, True), (A, False)):
        t.begin(OWNER, HWNDA if xid == A else HWNDB, xid, want)
        block = BIND % xid + CALL % (0x3050 if want else 0) + RET % int(want)
        for at in range(0, len(block), 23):
            t.feed(block[at:at+23])
        require(t.status() == OK, "paused_relay_receipt")

    bind, call, ret = BIND % A, CALL % 0x3050, RET % 1
    vectors = (
        (BIND % B + call + ret, BAD),
        (bind + call + ret.replace(b"00401234", b"00401235"), BAD),
        (bind + call + (RET % 0), BAD),
        (bind + call + ret.replace(b"00cc:", b"00dd:"), BAD),
        (bind + call + ret.replace(b"00ab:", b"00ad:"), MISSING),
        (bind + ret, BAD),
        (bind + ret + call, BAD),
        (bind + call + ret[:-1], MISSING),
        (bind + call + ret + call + ret, BAD),
        (bind + call + BIND % B + ret, BAD),
        (bind + (BIND % B).replace(b"00cc:", b"00dd:") + call + ret, BAD),
        (bind + call.replace(b"00000020,00000020", b"00000020,00000022") + ret, BAD),
        (bind + CALL % 0 + ret, BAD),
        (bind + call + ret.replace(b"retval=", b"unexpected="), BAD),
        (bind + call + ret.replace(b"Ret  ", b"Ret\n "), MISSING),
        (bind + call + ret.replace(b"Ret  ", b"Ret "), BAD),
        (bind + bind.replace(b" drawable ", b" unsupported ") + call + ret, BAD),
        (b"#\n" * 10000 + bind + call + ret, "NOT_RUN_TRACE_LIMIT"),
    )
    for block, expected in vectors:
        t = FixtureRelay()
        t.begin(OWNER, HWNDA, A, True)
        t.feed(block)
        require(t.status() == expected, "negative_relay_control")

    # Even a complete-looking binding that began outside this phase cannot
    # be used as that phase's fresh receipt.
    t = FixtureRelay()
    t.feed(bind[:24])
    t.begin(OWNER, HWNDA, A, True)
    t.feed(bind[24:] + call + ret)
    require(t.status() == BAD, "pre_phase_bind_accepted")
    # The Wine DC cache can reuse a physical binding. It requires a current
    # independently traced GetDCEx to the matching window in that case.
    getdc = (b"1.004:00ab:00cc:trace:win:NtUserGetDCEx (0x10001,(nil),0x0): "
             b"returning 0x2010\n")
    for acquisition, rebound, result in (
            (getdc, b"", OK),
            (b"", b"", BAD),
            (getdc.replace(b"10001", b"10002"), b"", BAD),
            (getdc + getdc.replace(b"10001", b"10002"), b"", BAD),
            (getdc.replace(b"00cc:", b"00dd:"), b"", BAD),
            (getdc, BIND % B, BAD)):
        t = FixtureRelay()
        t.feed(bind)
        t.begin(OWNER, HWNDA, A, True)
        t.feed(acquisition + rebound + call + ret)
        require(t.status() == result, "cached_relay_lease")
    t = FixtureRelay()
    t.begin(OWNER, HWNDA, A, True)
    t.feed(bind + call + ret)
    require(t.status() == OK, "first_phase_control")
    t.begin(OWNER, HWNDB, B, True)
    t.feed(bind + call + ret)
    require(t.status() == BAD, "prior_phase_replayed")
    t = FixtureRelay()
    for dc in range(65):
        t.feed(bind.replace(b"0x2010", f"0x{dc + 1:x}".encode()))
    t.begin(OWNER, HWNDA, A, True)
    require(t.status() == "NOT_RUN_TRACE_LIMIT", "historic_binding_limit")
    stretch = CALL.replace(b"BitBlt", b"StretchBlt").replace(
        b",00cc0020)", b",00000010,00000010,00cc0020)")
    stretch_ret = RET.replace(b"BitBlt", b"StretchBlt")
    for xid, ok in ((A, True), (B, True), (A, False)):
        fixture = FixtureRelay(stretch=True)
        fixture.begin(OWNER, HWNDA if xid == A else HWNDB, xid, ok)
        fixture.feed(BIND % xid + stretch % (0x3050 if ok else 0) + stretch_ret % int(ok))
        require(fixture.status() == OK, "stretch_fresh_receipt")
    for block, status in (
        (bind + call + ret, MISSING),  # plain BitBlt is a different entry
        ((BIND % B) + stretch % 0x3050 + stretch_ret % 1, BAD),
        (bind + stretch.replace(b"00000010,00000010", b"00000011,00000010") % 0x3050 + stretch_ret % 1, BAD),
        (bind + stretch % 0x3050 + (stretch_ret % 1).replace(b"00cc:", b"00dd:"), BAD),
        (bind + stretch % 0x3050 + stretch_ret % 0, BAD),
    ):
        fixture = FixtureRelay(stretch=True)
        fixture.begin(OWNER, HWNDA, A, True)
        fixture.feed(block)
        require(fixture.status() == status, "stretch_negative_control")
    print("SYNTH_GDI_STRETCH_PARSER=VERIFIED")
    print("SYNTH_GDI_RELAY_PARSER=VERIFIED")


if __name__ == "__main__":
    run()

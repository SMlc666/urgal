'use strict';
// Optional diagnostic for one ordinary title gesture on an owned exact SR.
// No input API here. A native chain is not a Win32 sender attribution.
function hySrTitlePointer() {
    const CONTROLS = ['start', 'free_play'], CLICK = 0x443070;
    let candidate = null, sequence = 0, issued = 0, ticket = null, busy = false, opened = null;
    let phase = 'offer', receipt = false, ready = false, closedArmRequested = false;
    let clickListener, audit = null, hoverAudit = null, armReason = 'not_attempted', armSnapshot = null, waiting = null;
    let captureAudit = null, pressLoss = 'none', closedHoverRequested = false, closedCaptureRequested = false;
    const CAPTURE_ROLES = ['root', 'panel', 'menu', 'start', 'free_play'];
    const CAPTURE_CHECKPOINTS = [1, 2, 4, 8, 16, 32, 64, 128, 255];

    // Scalar observations from the first good RPC offer onward. No new
    // memory reads, clocks, or entitlement to use an older offer.
    const inc = n => Math.min(n + 1, 255);
    const bump = (table, reason) => { if (audit) table[reason] = inc(table[reason] || 0); };
    const problem = value => typeof value === 'string' ? value : 'generation_changed';

    function finishClosed(request, result) {
        if (waiting !== request) return;
        waiting = null;
        clearTimeout(request.timer);
        request.resolve(result);
    }
    function lost(reason) {
        if (audit && phase === 'offer' && candidate && audit.first_loss === 'none')
            audit.first_loss = reason;
        if (waiting && (waiting.kind === 'offer' || waiting.kind === 'arm') && waiting.id !== null)
            finishClosed(waiting, {status: 'changed'});
    }
    function publishOffer(polled) {
        if (!audit) audit = {polls: 0, resamples: 0, reoffered: 0, first_loss: 'none',
            poll_blocks: {}, pump_blocks: {}};
        else if (polled) audit.reoffered = inc(audit.reoffered);
        issued = candidate.id;
        return {id: issued, controls: CONTROLS.slice()};
    }
    function awaitClosed(id, timeoutMs, window = null) {
        if (waiting || phase !== 'offer' || !Number.isInteger(timeoutMs) || timeoutMs < 1
            || timeoutMs > (window === null ? 230000 : 1500)
            || (id !== null && (!Number.isInteger(id) || id < 1 || id > 0xfffffffe)))
            return {status: 'unavailable'};
        if (id !== null && (!candidate || candidate.id !== id || issued !== id))
            return {status: 'changed'};
        if (window !== null) closedArmRequested = true;
        return waitForClose(id, timeoutMs, window === null ? 'offer' : 'arm', window);
    }
    function waitForClose(id, timeoutMs, kind, window = null) {
        return new Promise(resolve => {
            const request = {id, kind, window, previousOpen: opened, resolve, timer: null,
                started: kind === 'offer' ? null : Date.now(), timeoutMs};
            waiting = request;
            request.timer = setTimeout(() => {
                if (kind === 'hover') finishHover(request, 'deadline');
                else if (kind === 'capture') finishCapture(request, 'deadline');
                else finishClosed(request, {status: 'timeout'});
            }, timeoutMs);
        });
    }
    function closedExpired(request) {
        // The timer callback can lag behind this pump. The host retains a
        // separate monotonic deadline that alone can authorize later input.
        const elapsed = Date.now() - request.started;
        return elapsed < 0 || elapsed >= request.timeoutMs;
    }
    function badPump(reason) {
        if (audit && phase === 'offer') bump(audit.pump_blocks, reason);
        lost(reason);
    }
    function badPoll(reason) {
        if (audit) bump(audit.poll_blocks, reason);
        return null;
    }

    const good = (a, b) => a && b && typeof a !== 'string' && typeof b !== 'string'
        && sameFields(a.witness, b.witness);
    const sample = (s, held = false, detail = false) => readTitleCensus(s.owner, s.hyp, s.thread, held, detail);
    function cursorAt(s) {
        const shift = (u32(s.hyp + 0x328) | 0) >= 4 ? 15 : 0;
        return s.point[0] === (u32(s.hyp + 0x32c) | 0) + shift
            && s.point[1] === (u32(s.hyp + 0x330) | 0) + shift;
    }
    const windowStillOwns = s => u32(s.hyp + 0x14c) === ticket.window;
    // +58 links only the most recent real HitTest result; need a fresh
    // pump after arm and another current read at the actual admission.
    const hover = s => cursorAt(s) && s.path.slice(0, -1).every((p,i) => u32(p + 0x58) === s.path[i+1]);
    // 4D87BE sets the actual button's down flag; array/capture links alone
    // are not a press. readTitleCensus also requires an exact capture shape.
    function down(s, note = null) {
        if (!cursorAt(s)) {
            if (note) note('cursor_mismatch');
            return false;
        }
        if (u8(s.path[3] + 0x51) !== 1) {
            if (note) note('pressed_flag_missing');
            return false;
        }
        return true;
    }
    function stable(s, held, readExtra = () => true, note = null) {
        if (!note) return good(s, sample(s, held)) && readExtra(s)
            && good(s, sample(s, held)) && readExtra(s);
        const same = () => {
            const seen = sample(s, held, true);
            if (good(s, seen)) return true;
            note(problem(seen));
            return false;
        };
        return same() && readExtra(s) && same() && readExtra(s);
    }
    function heldProblem(s, checkWindow) {
        let reason = 'scope_or_read_refused';
        const note = value => { reason = value; };
        const ok = stable(s, true, current => {
            if (checkWindow && !windowStillOwns(current)) {
                note('native_window_mismatch');
                return false;
            }
            return down(current, note);
        }, note);
        return ok ? null : reason;
    }
    const isCaptureShape = value => value === 'chain' || value === 'flat';

    function closedCaptureState(s, thread, expected = null, idle = true) {
        let shape = expected;
        for (let i = 0; i < 2; i++) {
            let reason = 'scope_or_read_refused';
            const note = value => { reason = value; };
            if (!boundWorker(s, thread, note)) return reason;
            if (idle && u32(s.hyp + 0x388) !== 0) return 'input_not_idle';
            const current = readTitleCensus(s.owner, s.hyp, thread, true, true, null, true);
            if (!good(s, current)) return problem(current);
            if (!isCaptureShape(current.captureShape) || (shape !== null && current.captureShape !== shape))
                return 'capture_shape_changed';
            if (!down(current, note)) return reason;
            shape = current.captureShape;
        }
        return shape;
    }

    function recordCapture(reason, s, thread, before) {
        const previous = captureAudit.closes;
        captureAudit.closes = inc(previous);
        if (reason === null) captureAudit.matches = inc(captureAudit.matches);
        captureAudit.sample = reason ?? 'matched';
        if (closedHoverRequested && before !== captureAudit.priorOpen
            && reason === 'capture_route_mismatch' && captureAudit.closes !== previous
            && CAPTURE_CHECKPOINTS.includes(captureAudit.closes)) noteCaptureMismatch(s, thread);
    }

    function captureReply(reason, watch, current = null) {
        return {admitted: reason === 'admitted', reason,
            closes: watch ? captureAudit.closes : 0, matches: watch ? captureAudit.matches : 0,
            sample: watch ? captureAudit.sample : 'none', loss: watch ? pressLoss : 'none', current,
            ...(watch && captureAudit.route !== null ? {route: captureAudit.route} : {})};
    }

    function finishCapture(request, reason, shape = null) {
        finishClosed(request, {id: request.id, ...captureReply(reason, true), shape});
    }

    function observeCaptureMismatch(s, thread) {
        // Independently bind the same live tree twice without requiring
        // its capture links to match. This result is never used by up().
        const sample = () => {
            if (!boundWorker(s, thread)) return null;
            const links = [];
            const observed = readTitleCensus(s.owner, s.hyp, thread, true, false, links);
            if (!good(s, observed) || links.length !== CAPTURE_ROLES.length) return null;
            const flag = u8(s.path[3] + 0x51);
            if (flag !== 0 && flag !== 1) return null;
            // Already typed and proved members by the full census. Only
            // compare capture values to these, never follow a link value.
            const members = observed.witness.slice(3, 8);  // Root/Panel/Menu/Start/FreePlay.
            let cursor = null;
            try { cursor = cursorAt(observed); } catch (_) { /* independent corroboration */ }
            return {links, flag, members, cursor};
        };
        try {
            const a = sample(), b = sample();
            if (!a || !b || a.flag !== b.flag || !sameFields(a.links, b.links) || !boundWorker(s, thread))
                return null;
            const expected = [s.path[1], s.path[2], s.path[3], 0, 0];
            const first = a.links.findIndex((link, i) => link !== expected[i]);
            if (first < 0) return null;  // The strict reducer's mismatch was not reproduced.
            const layout = a.links.every(link => link === 0) ? 'all_empty'
                : a.links.some((link, i) => link !== 0 && link !== expected[i]) ? 'other_link' : 'partial';
            const targets = a.links.map(value =>
                value === 0 ? 'empty' : CAPTURE_ROLES[a.members.indexOf(value)] ?? 'unidentified');
            const cursor = a.cursor === b.cursor && a.cursor !== null
                ? (a.cursor ? 'target' : 'elsewhere') : 'unverified';
            return {link: CAPTURE_ROLES[first], mismatch: a.links[first] === 0 ? 'empty' : 'other',
                layout, pressed: a.flag === 1, targets, cursor};
        } catch (_) { return null; }  // Observations cannot revoke the real ticket.
    }

    function noteCaptureMismatch(s, thread) {
        const before = captureAudit.route;
        if (before?.status === 'ambiguous') return;
        const attempts = (before?.attempts ?? 0) + 1;
        const got = observeCaptureMismatch(s, thread);
        if (got && (!before || (before.status === 'consistent'
            && sameFields(got.targets, before.targets)
            && Object.keys(got).every(key => key === 'targets' || key === 'cursor' || got[key] === before[key])))) {
            const cursor = !before || before.cursor === got.cursor ? got.cursor : 'unverified';
            captureAudit.route = {status: 'consistent', attempts, ...got, cursor};
        }
        else if (!got && (!before || before.status === 'unverified'))
            captureAudit.route = {status: 'unverified', attempts};
        else captureAudit.route = {status: 'ambiguous', attempts};
    }

    function offerProblem(s) {
        if (!audit) return stable(s, false) ? null : 'generation_changed';
        for (let i = 0; i < 2; i++) {
            const seen = sample(s, false);
            if (!good(s, seen)) return problem(seen);
        }
        return null;
    }
    function boundWorker(s, thread, note = null) {
        if (s.thread !== thread || u32(s.owner + 8) !== thread
            || boundGlobal(OWNER_SLOT, OWNER_GLOBAL) !== s.owner
            || boundGlobal(HYP_SLOT, HYP_GLOBAL) !== s.hyp) return false;
        if (windowStillOwns(s)) return true;
        if (note) note('native_window_mismatch');
        return false;
    }
    function selectorReady(s, thread) {
        if (!boundWorker(s, thread) || u8(s.owner + 0x0c) !== 0 || u8(s.owner + 0x34) !== 0
            || ![2, 4].includes(u8(s.hyp + 0x2d8)) || u32(s.hyp + 0x388) !== 0) return null;
        const form = boundGlobal(0x5dc76c, 0x58c624), root = u32(s.hyp + 0x4d8);
        if (!typed(form, 0x58cbac, 0x85) || u8(form + 0x70) !== 1
            || !typed(root, PANEL_TYPE, 0x78) || !active(root) || u32(root + 0x54) !== 0) return null;
        const panel = u32(form + 0x50);
        if (panel === root || !typed(panel, PANEL_TYPE, 0x110) || u32(panel + 0x2c) !== root
            || !active(panel) || u32(panel + 0x54) !== 0 || u8(panel + 0x26) !== 1
            || u32(panel + 0x108) !== 0x449390 || u32(panel + 0x10c) !== form) return null;
        const begin = u32(root + 0x34), end = u32(root + 0x38), len = end - begin;
        if (len <= 0 || len > 256 || len % 4 !== 0 || !data(begin, len)) return null;
        // Same native top keyboard route (4D66D0), no Play, preview or chart requirement.
        const seen = new Set();
        let activeChild = 0;
        for (let p = end - 4; p >= begin; p -= 4) {
            const child = u32(p);
            if (child === root || seen.has(child) || !data(child, 0x30)
                || u32(child + 0x2c) !== root) return null;
            seen.add(child);
            if (!activeChild && active(child)) activeChild = child;
        }
        return activeChild === panel ? [form, root, panel, begin, end] : null;
    }

    function reject(reason = 'read_unavailable') {
        if (closedArmRequested && phase === 'press' && pressLoss === 'none')
            pressLoss = reason === 'read_unavailable' ? 'scope_or_read_refused' : reason;
        lost(reason);
        if (waiting?.kind === 'hover') finishHover(waiting, 'scope_lost');
        if (waiting?.kind === 'capture') finishCapture(waiting, 'scope_lost');
        if (ticket) phase = 'unverified';
        candidate = opened = null;
    }
    function enterPump() {
        if (busy) {
            badPump('reentrant_pump');
            reject('reentrant_pump');  // No callback can borrow an outer/reentrant pump.
        }
        busy = true;
    }
    function enter(owner, hyp, thread) {
        if (phase === 'offer' || phase === 'hover')
            return opened = {offer: readTitleCensus(owner, hyp, thread)};
        if (!ticket || phase === 'unverified' || ready) return null;
        const s = ticket.sample;
        let loss = 'worker_scope';
        const inPress = phase === 'press';
        const note = inPress && closedArmRequested ? value => { loss = value; } : null;
        if (owner !== s.owner || hyp !== s.hyp || thread !== s.thread || !boundWorker(s, thread, note)) {
            reject(inPress ? loss : undefined);
            return null;
        }
        if (inPress) return opened = {};
        if (phase === 'selector') return opened = {selector: selectorReady(s, thread)};
        // 416DAA -> 4D8800 drains the actual type-2 release and resolves
        // capture. Credit just the one same-target record in this pump.
        const count = u32(hyp + 0x388);
        if (!count) return null;
        const front = u32(hyp + 0x360);
        const exactRelease = () => data(front, 24) && u8(front) === 2
            && (u32(front + 4) | 0) === s.point[0] && (u32(front + 8) | 0) === s.point[1];
        if (count !== 1 || !exactRelease()
            || (closedCaptureRequested ? !isCaptureShape(ticket.releaseShape)
                || closedCaptureState(s, thread, ticket.releaseShape, false) !== ticket.releaseShape
                || u32(hyp + 0x388) !== count || u32(hyp + 0x360) !== front || !exactRelease()
                : !stable(s, true, down))) {
            reject();
            return null;
        }
        return opened = {release: true, callbacks: 0, closed: false};
    }
    function leave(before, thread, refusal = 'unclosed_bracket') {
        busy = false;
        if (!before || before !== opened) {
            // A wrong wrapper may not keep an old offer alive. An expected
            // release with no queued record is simply not evidence yet.
            if (phase === 'offer') {
                badPump(refusal);
                candidate = null;
            }
            if (phase === 'hover') reject();
            return;
        }
        opened = null;
        try {
            const s = ticket?.sample;
            if (phase === 'offer' || phase === 'hover') {
                const a = before.offer;
                const reason = !a || typeof a === 'string' ? problem(a)
                    : phase === 'offer' ? offerProblem(a) : stable(a, false) ? null : 'generation_changed';
                if (reason !== null) {
                    badPump(reason);
                    candidate = null;
                    if (ticket) {
                        ticket.hovered = false;
                        if (a !== 'input_not_idle') reject();
                    }
                    return;
                }
                if (ticket) {
                    if (!good(s, a)) reject();
                    else {
                        ticket.hovered = hover(a);
                        const request = waiting?.kind === 'hover' ? waiting : null;
                        // This is the old hover sample, but only a bracket
                        // begun after the one-shot request can authorize it.
                        if (!request || request.previousOpen !== before) {
                            if (hoverAudit) {
                                hoverAudit.closes = inc(hoverAudit.closes);
                                if (ticket.hovered) hoverAudit.matches = inc(hoverAudit.matches);
                            }
                            if (request) {
                                if (closedExpired(request)) finishHover(request, 'deadline');
                                else if (a.thread !== thread) finishHover(request, 'scope_lost');
                                else if (ticket.hovered) finishHover(request, admitPress(request.id, request));
                            }
                        }
                    }
                } else {
                    if (audit) audit.resamples = inc(audit.resamples);
                    if (!candidate || !good(a, candidate.sample)) {
                        lost('generation_changed');
                        if (sequence < 0xfffffffe) candidate = {id: ++sequence, sample: a};
                        else candidate = null;
                    }
                    // Only a new authenticated close can answer. Do not
                    // serve a cached offer or the already open invocation.
                    const request = waiting;
                    if (request && candidate && request.previousOpen !== before) {
                        if (request.id !== null && request.id !== candidate.id)
                            finishClosed(request, {status: 'changed'});
                        else if (request.window === null)
                            finishClosed(request, {status: 'ok', offer: publishOffer(false)});
                        else finishArm(request, a, thread);
                    }
                }
            } else if (phase === 'press') {
                // This is an observed native press, not a credited release.
                if (closedCaptureRequested) {
                    const request = waiting?.kind === 'capture' ? waiting : null;
                    if (!request || request.previousOpen === before) return;
                    if (closedExpired(request)) return finishCapture(request, 'deadline');
                    if (request.id !== ticket.id || thread !== s.thread)
                        return finishCapture(request, 'scope_lost');
                    const outcome = closedCaptureState(s, thread);
                    if (closedExpired(request)) return finishCapture(request, 'deadline');
                    if (waiting !== request || busy || opened || phase !== 'press') return;
                    const shape = isCaptureShape(outcome) ? outcome : null;
                    recordCapture(shape === null ? outcome : null, s, thread, before);
                    if (shape !== null) {
                        ticket.releaseShape = shape;
                        phase = 'release';
                        finishCapture(request, 'admitted', shape);
                    }
                } else if (!captureAudit) ticket.pressed = stable(s, true, down);
                else {
                    const reason = heldProblem(s, false);
                    ticket.pressed = reason === null;
                    recordCapture(reason, s, thread, before);
                }
            } else if (phase === 'release' && before.release) {
                if (before.callbacks !== 1 || !before.closed || u32(s.hyp + 0x388) !== 0
                    || !boundWorker(s, thread)) reject();
                else { receipt = true; phase = 'selector'; }
            } else if (phase === 'selector' && before.selector) {
                const after = selectorReady(s, thread);
                ready = after !== null && sameFields(before.selector, after);
            }
        } catch (_) { badPump('read_unavailable'); reject(); }
    }
    function armRefused(reason, snapshot = null) {
        armReason = reason;
        armSnapshot = snapshot;
        return null;
    }
    function installClick() {
        armReason = 'click_range_exception';
        const range = Process.findRangeByAddress(ptr(CLICK));
        if (!range) return 'click_range_missing';
        if (range.protection !== 'r-x') return 'click_protection';
        armReason = 'click_attach_exception';
        clickListener = Interceptor.attach(ptr(CLICK), {
            onEnter() {
                try {
                    const b = opened, s = ticket?.sample;
                    if (phase !== 'release' || !b?.release || !boundWorker(s, this.threadId)
                        || this.context.eax.toUInt32() !== s.title || ++b.callbacks !== 1) {
                        reject();
                        return;
                    }
                    this.titleRelease = b;
                } catch (_) { reject(); }
            },
            onLeave() {
                if (this.titleRelease && this.titleRelease === opened) opened.closed = true;
            }
        });
        armReason = 'click_flush_exception';
        Interceptor.flush();
        return clickListener ? null : 'click_attach_unavailable';
    }

    const requestValid = (action, window) => action === 'free_play'
        && Number.isInteger(window) && window >= 1 && window <= 0xffffffff;

    function armAt(s, id, window, request = null) {
        armReason = 'native_window_read_error';
        if (u32(s.hyp + 0x14c) !== window) return armRefused('native_window_mismatch');
        if (request && closedExpired(request)) return 'timeout';
        const click = installClick();
        if (click !== null) return armRefused(click);
        if (request) {
            if (closedExpired(request)) return 'timeout';
            if (waiting !== request || busy || opened || phase !== 'offer'
                || candidate?.id !== id || issued !== id) return armRefused('generation_mismatch');
            // Attach/flush can be slow; do not commit a ticket for an owner,
            // HWND or path that changed after the qualified close.
            armReason = 'snapshot_read_error';
            const last = sample(s);
            if (!good(s, last)) return armRefused('snapshot_refused', problem(last));
            armReason = 'native_window_read_error';
            if (u32(s.hyp + 0x14c) !== window) return armRefused('native_window_mismatch');
            if (closedExpired(request)) return 'timeout';
        }
        candidate = null;
        ticket = {id, window, sample: s, hovered: false, pressed: false};
        phase = 'hover';
        armReason = 'armed';
        armSnapshot = null;
        return s.point.slice();
    }

    function finishArm(request, s, thread) {
        if (closedExpired(request)) return finishClosed(request, {status: 'timeout'});
        if (issued !== request.id || s.thread !== thread)
            return finishClosed(request, {status: 'changed'});
        let point;
        try { point = armAt(s, request.id, request.window, request); }
        catch (_) { point = armRefused(armReason); }
        // A refused arm does not produce a point or a hover/press ticket.
        if (point === 'timeout' || point === null)
            finishClosed(request, {status: point === 'timeout' ? 'timeout' : 'refused'});
        else finishClosed(request, {status: 'armed', id: request.id, point});
    }

    function hoverReply(reason, stats = null) {
        return {admitted: reason === 'admitted', reason,
            closes: stats?.closes ?? 0, matches: stats?.matches ?? 0};
    }
    function finishHover(request, reason) {
        finishClosed(request, {id: request.id, ...hoverReply(reason, hoverAudit)});
    }
    function admitPress(id, request = null) {
        if (busy) return 'pump_busy';
        if (phase !== 'hover') return 'not_hover_phase';
        if (ticket.id !== id) return 'generation_mismatch';
        if (!ticket.hovered) return 'no_latched_hover';
        try {
            const s = ticket.sample;
            if (!windowStillOwns(s)) return 'native_window_mismatch';
            if (!stable(s, false, cur => windowStillOwns(cur) && hover(cur))) return 'live_sample_refused';
            if (request) {
                if (waiting !== request || busy || opened || phase !== 'hover' || ticket.id !== id)
                    return 'scope_lost';
                if (closedExpired(request)) return 'deadline';
            }
            phase = 'press';
            return 'admitted';
        } catch (_) {
            if (request) finishHover(request, 'read_unavailable');
            reject();
            return 'read_unavailable';
        }
    }

    return {enterPump, enter, leave, reject,
        awaitClosedOffer(id, timeoutMs) { return awaitClosed(id, timeoutMs); },
        awaitClosedArm(id, action, window, timeoutMs) {
            if (closedArmRequested || id === null || !requestValid(action, window))
                return {status: 'unavailable'};
            return awaitClosed(id, timeoutMs, window);
        },
        offer() {
            if (audit) audit.polls = inc(audit.polls);
            if (busy) return badPoll('pump_busy');
            if (phase !== 'offer') return badPoll('not_offering');
            if (!candidate) return badPoll('no_candidate');
            try {
                const reason = offerProblem(candidate.sample);
                if (reason !== null) {
                    reject(reason);
                    return badPoll('sample_refused');
                }
                return publishOffer(true);
            } catch (_) { reject(); return badPoll('read_unavailable'); }
        },
        offerAudit() { return audit; },
        armAudit() { return {reason: armReason, snapshot: armSnapshot, offer_audit: audit}; },
        arm(id, action, window) {
            // Legacy immediate arm is not a fallback for an authored request.
            if (waiting || closedArmRequested) return null;
            if (busy) return armRefused('pump_busy');
            if (phase !== 'offer') return armRefused('not_offering');
            if (!candidate) return armRefused('no_candidate');
            if (id !== issued || id !== candidate.id) return armRefused('generation_mismatch');
            if (!requestValid(action, window)) return armRefused('invalid_request');
            const s = candidate.sample;
            try {
                armReason = 'snapshot_read_error';
                const snapshot = offerProblem(s);
                if (snapshot !== null) return armRefused('snapshot_refused', snapshot);
                return armAt(s, id, window);
            } catch (_) { reject(); return armRefused(armReason); }
        },
        awaitClosedDown(id, timeoutMs) {
            if (waiting || closedHoverRequested || !closedArmRequested || !Number.isInteger(timeoutMs)
                || timeoutMs < 1 || timeoutMs > 1500) return {id, ...hoverReply('unavailable')};
            if (phase !== 'hover') return {id, ...hoverReply('not_hover_phase')};
            if (ticket.id !== id) return {id, ...hoverReply('generation_mismatch')};
            closedHoverRequested = true;
            // Win32 has observed and rechecked arrival before this RPC.
            hoverAudit = {closes: 0, matches: 0};
            return waitForClose(id, timeoutMs, 'hover');
        },
        down(id, diagnose = false) {
            // An older synchronous/latched admission is not a fallback.
            if (closedHoverRequested) return diagnose === true ? hoverReply('unavailable') : false;
            const watch = diagnose === true && closedArmRequested && ticket?.id === id;
            if (watch && !hoverAudit) hoverAudit = {closes: 0, matches: 0};
            const reason = admitPress(id);
            return diagnose === true ? hoverReply(reason, watch ? hoverAudit : null) : reason === 'admitted';
        },
        awaitClosedUp(id, timeoutMs) {
            const nope = reason => ({id, ...captureReply(reason, false), shape: null});
            if (!closedHoverRequested || waiting || closedCaptureRequested || !Number.isInteger(timeoutMs)
                || timeoutMs < 1 || timeoutMs > 1500) return nope('unavailable');
            if (phase !== 'press') return nope('not_press_phase');
            if (ticket.id !== id) return nope('generation_mismatch');
            // The existing host sends this only after a successful DOWN
            // submission. An already-open bracket cannot authorize UP.
            closedCaptureRequested = true;
            captureAudit = {closes: 0, matches: 0, sample: 'none', priorOpen: opened, route: null};
            return waitForClose(id, timeoutMs, 'capture');
        },
        up(id, diagnose = false) {
            // A synchronous/latched result is no fallback for the authored request.
            if (closedCaptureRequested)
                return diagnose === true ? captureReply('unavailable', false) : false;
            // Older held closes cannot inflate this legacy diagnostic.
            const watch = diagnose === true && closedArmRequested && ticket?.id === id;
            if (watch && !captureAudit)
                captureAudit = {closes: 0, matches: 0, sample: 'none', priorOpen: opened, route: null};
            const reply = (reason, current = null) => diagnose === true
                ? captureReply(reason, watch, current) : reason === 'admitted';
            if (busy) return reply('pump_busy');
            if (phase !== 'press') return reply('not_press_phase');
            if (ticket.id !== id) return reply('generation_mismatch');
            if (!ticket.pressed) return reply('no_latched_capture');
            try {
                const s = ticket.sample;
                if (!windowStillOwns(s)) return reply('native_window_mismatch');
                if (u32(s.hyp + 0x388) !== 0) return reply('queue_not_idle');
                if (watch) {
                    const reason = heldProblem(s, true);
                    if (reason !== null) return reply('live_sample_refused', reason);
                } else if (!stable(s, true, cur => windowStillOwns(cur) && down(cur)))
                    return reply('live_sample_refused');
                phase = 'release';
                return reply('admitted');
            } catch (_) { reject(); return reply('read_unavailable'); }
        },
        result() { return {observed: receipt, selector_ready: ready, refused: phase === 'unverified'}; }
    };
}

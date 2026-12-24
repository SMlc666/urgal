'use strict';
// Optional diagnostic for one ordinary title gesture on an owned exact SR.
// No input API here. A native chain is not a Win32 sender attribution.
function hySrTitlePointer(playOffer = null, publishPlay = null) {
    const CONTROLS = ['start', 'free_play'], CLICK = 0x443070;
    let candidate = null, sequence = 0, issued = 0, ticket = null, busy = false, opened = null;
    let phase = 'offer', receipt = false, ready = false, closedArmRequested = false;
    let clickListener, audit = null, hoverAudit = null, armReason = 'not_attempted', armSnapshot = null, waiting = null;
    let captureAudit = null, pressLoss = 'none', closedHoverRequested = false, closedCaptureRequested = false;
    let releaseAudit = null, auditPump = null;
    let nativeOnly = null, nativeSelectorPump = null;
    let selectorProof = null, selectorRenewal = null, playRequested = false;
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
    function selectorReady(s, thread, note = null, allowPending = false) {
        const no = reason => { if (note) note(reason); return null; };
        if (!boundWorker(s, thread) || u8(s.owner + 0x0c) !== 0 || u8(s.owner + 0x34) !== 0)
            return no('worker_scope');
        if (![2, 4].includes(u8(s.hyp + 0x2d8)) || (!allowPending && u32(s.hyp + 0x388) !== 0))
            return no('not_idle');
        const form = boundGlobal(0x5dc76c, 0x58c624), root = u32(s.hyp + 0x4d8);
        if (!typed(form, 0x58cbac, 0x85) || u8(form + 0x70) !== 1
            || !typed(root, PANEL_TYPE, 0x78) || !active(root) || u32(root + 0x54) !== 0)
            return no('form_or_root');
        const panel = u32(form + 0x50);
        if (panel === root || !typed(panel, PANEL_TYPE, 0x110) || u32(panel + 0x2c) !== root
            || !active(panel) || u32(panel + 0x54) !== 0 || u8(panel + 0x26) !== 1
            || u32(panel + 0x108) !== 0x449390 || u32(panel + 0x10c) !== form)
            return no('panel_binding');
        const begin = u32(root + 0x34), end = u32(root + 0x38), len = end - begin;
        if (len <= 0 || len > 256 || len % 4 !== 0 || !data(begin, len)) return no('child_vector');
        // Same native top keyboard route (4D66D0), no Play, preview or chart requirement.
        const seen = new Set();
        let activeChild = 0;
        for (let p = end - 4; p >= begin; p -= 4) {
            const child = u32(p);
            if (child === root || seen.has(child) || !data(child, 0x30)
                || u32(child + 0x2c) !== root) return no('child_vector');
            seen.add(child);
            if (!activeChild && active(child)) activeChild = child;
        }
        return activeChild === panel ? [form, root, panel, begin, end] : no('active_child');
    }

    // Separate QA observation of a callback in an originally empty pump.
    // It never creates opened/receipt/ready or changes the release refusal.
    function closeEmptyCallback(b, thread) {
        if (!b.bound || b.nativeCallback !== 'returned' || phase !== 'unverified') return;
        const s = ticket.sample;
        try {
            if (boundWorker(s, thread) && u32(s.hyp + 0x388) === 0 && boundWorker(s, thread))
                nativeOnly = {callback: 'same_empty_pump_returned', selector: 'pending', host_attributed: false};
        } catch (_) { /* no native observation on unreadable close */ }
    }

    function enterNativeSelector(owner, hyp, thread) {
        if (nativeOnly?.selector !== 'pending') return null;
        const s = ticket.sample;
        try {
            if (owner !== s.owner || hyp !== s.hyp || !boundWorker(s, thread))
                nativeOnly.selector = 'unverified';
            else {
                const selector = selectorReady(s, thread);
                if (selector) return nativeSelectorPump = {selector};
            }
        } catch (_) { nativeOnly.selector = 'unverified'; }
        return null;
    }

    function closeNativeSelector(b, thread) {
        nativeSelectorPump = null;
        if (nativeOnly.selector !== 'pending') return;
        try {
            const after = selectorReady(ticket.sample, thread);
            nativeOnly.selector = after && sameFields(b.selector, after) ? 'ready' : 'unverified';
            if (nativeOnly.selector === 'ready') selectorProof = after;
        } catch (_) { nativeOnly.selector = 'unverified'; }
    }

    // Reuse the same native pump and exact independently observed selector
    // binding. This fresh endpoint observation is never input attribution.
    function retireSelectorProof() {
        selectorProof = selectorRenewal = null;
        if (['selector', 'play'].includes(waiting?.kind)) finishClosed(waiting, {status: 'changed'});
    }
    function enterSelectorRenewal(owner, hyp, thread) {
        const request = waiting, s = ticket.sample;
        if (!['selector', 'play'].includes(request?.kind) || !selectorProof) return null;
        if (closedExpired(request)) return finishClosed(request, {status: 'timeout'});
        if (owner !== s.owner || hyp !== s.hyp || !boundWorker(s, thread))
            return retireSelectorProof();
        const selector = selectorReady(s, thread);
        if (!selector) return null;
        if (!sameFields(selectorProof, selector)) return retireSelectorProof();
        const play = request.kind === 'play' ? playOffer(s, thread, selector) : null;
        if (request.kind === 'play' && !play) return finishClosed(request, {status: 'unavailable'});
        return selectorRenewal = {request, selector, play};
    }
    function closeSelectorRenewal(before, thread) {
        selectorRenewal = null;
        const {request, selector, play} = before;
        if (waiting !== request) return;
        if (closedExpired(request)) return finishClosed(request, {status: 'timeout'});
        const after = selectorReady(ticket.sample, thread);
        if (!after || !sameFields(selectorProof, after) || !sameFields(selector, after))
            return retireSelectorProof();
        if (request.kind === 'play') {
            const current = playOffer(ticket.sample, thread, after);
            if (!current || !sameFields(play.witness, current.witness) || !sameFields(play.point, current.point)
                || play.hovered !== current.hovered)
                return finishClosed(request, {status: 'unavailable'});
            const target = publishPlay(current, ticket.sample, thread, after);
            return finishClosed(request, target ? {status: 'ready', id: ticket.id,
                selection: 'SR01', ...target} : {status: 'unavailable'});
        }
        finishClosed(request, {status: 'ready', id: ticket.id});
    }

    function reject(reason = 'read_unavailable') {
        retireSelectorProof();
        if (nativeOnly?.selector === 'pending') nativeOnly.selector = 'unverified';
        if (releaseAudit) {
            // Never overwrite the first release refusal with a later hook or cleanup.
            if (phase === 'release') releaseAudit.release = reason;
            if (phase === 'selector' && !ready) releaseAudit.selector = 'refused_' + reason;
        }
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
            if (auditPump) auditPump.bound = false;
            badPump('reentrant_pump');
            reject('reentrant_pump');  // No callback can borrow an outer/reentrant pump.
        }
        busy = true;
    }
    function enter(owner, hyp, thread) {
        if (phase === 'offer' || phase === 'hover')
            return opened = {offer: readTitleCensus(owner, hyp, thread)};
        if (!ticket) return null;
        if (ready || nativeOnly?.selector === 'ready') return enterSelectorRenewal(owner, hyp, thread);
        if (phase === 'unverified') return enterNativeSelector(owner, hyp, thread);
        const s = ticket.sample;
        const inPress = phase === 'press', inSelector = phase === 'selector';
        // This marker only brackets diagnostics. An entry that fails the
        // existing release witness never becomes opened and grants nothing.
        const watch = releaseAudit && phase === 'release' ? (auditPump = {}) : null;
        const no = reason => { reject(reason); return watch; };
        let loss = 'worker_scope';
        const note = (inPress && closedArmRequested) || releaseAudit ? value => { loss = value; } : null;
        let fault = 'read_unavailable';
        try {
            if (owner !== s.owner || hyp !== s.hyp || thread !== s.thread || !boundWorker(s, thread, note))
                return no(inPress || releaseAudit ? loss : undefined);
            if (inPress) return opened = {};
            if (inSelector) {
                const selector = selectorReady(s, thread, releaseAudit
                    ? reason => { releaseAudit.selector = 'entry_' + reason; } : null);
                if (selector && releaseAudit) releaseAudit.selector = 'entry_verified';
                return opened = {selector};
            }
            if (watch) watch.bound = true;
            // 416DAA -> 4D8800, before the pump drains the native queue.
            const count = u32(hyp + 0x388);
            if (!count) {
                if (watch) {
                    watch.empty = true;
                    // Check the same admitted hold at E1, without crediting
                    // an UP or altering the existing sampled-empty outcome.
                    try {
                        watch.emptyHeld = isCaptureShape(ticket.releaseShape)
                            && closedCaptureState(s, thread, ticket.releaseShape) === ticket.releaseShape
                            && u32(hyp + 0x388) === 0;
                    } catch (_) { /* diagnostics only */ }
                }
                return watch;
            }
            const front = u32(hyp + 0x360);
            const queueProblem = () => !data(front, 24) ? 'queue_slot'
                : u8(front) !== 2 ? 'queue_type'
                : (u32(front + 4) | 0) !== s.point[0] || (u32(front + 8) | 0) !== s.point[1]
                    ? 'queue_point' : null;
            if (count !== 1) return no('queue_count');
            const why = queueProblem();
            if (why !== null) return no(why);
            if (closedCaptureRequested) {
                if (!isCaptureShape(ticket.releaseShape)) return no('capture_shape_changed');
                fault = 'held_read_unavailable';
                const held = closedCaptureState(s, thread, ticket.releaseShape, false);
                if (held !== ticket.releaseShape) return no('held_' + held);
                fault = 'read_unavailable';
                if (u32(hyp + 0x388) !== count || u32(hyp + 0x360) !== front || queueProblem() !== null)
                    return no('queue_changed');
                releaseAudit.release = 'entry_verified';
            } else if (!stable(s, true, down)) return no();
            return opened = Object.assign(watch ?? {}, {release: true, callbacks: 0, closed: false});
        } catch (error) {
            if (!watch) throw error;
            return no(fault);
        }
    }
    function leave(before, thread, refusal = 'unclosed_bracket') {
        busy = false;
        if (before && before === auditPump) {
            auditPump = null;
            if (before.empty) {
                releaseAudit.empty_closes = inc(releaseAudit.empty_closes);
                closeEmptyCallback(before, thread);
            }
        }
        if (before && before === nativeSelectorPump) return closeNativeSelector(before, thread);
        if (before && before === selectorRenewal) {
            try { return closeSelectorRenewal(before, thread); }
            catch (_) { return retireSelectorProof(); }
        }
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
                        releaseAudit = {release: 'waiting', callback: 'none', selector: 'not_attempted',
                            empty_closes: 0};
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
                if (before.callbacks !== 1) reject('callback_missing');
                else if (!before.closed) reject('callback_unclosed');
                else if (u32(s.hyp + 0x388) !== 0) reject('queue_undrained');
                else if (!boundWorker(s, thread)) reject('close_scope');
                else {
                    if (releaseAudit) {
                        releaseAudit.release = 'observed';
                        releaseAudit.selector = 'waiting';
                    }
                    receipt = true;
                    phase = 'selector';
                }
            } else if (phase === 'selector' && before.selector) {
                const after = selectorReady(s, thread, releaseAudit
                    ? reason => { releaseAudit.selector = 'close_' + reason; } : null);
                ready = after !== null && sameFields(before.selector, after);
                if (ready) selectorProof = after;
                if (after && releaseAudit) releaseAudit.selector = ready ? 'ready' : 'close_binding_changed';
            }
        } catch (_) { badPump('read_unavailable'); reject(); }
    }
    function armRefused(reason, snapshot = null) {
        armReason = reason;
        armSnapshot = snapshot;
        return null;
    }
    function liveClickBinding(s, call) {
        // Dispatch may clear capture and the pressed byte before OnClick.
        // Recheck just the live semantic binding, not the previous hold.
        const [, , menu, button] = s.path;
        return call.context.eax.toUInt32() === s.title
            && boundGlobal(TITLE_SLOT, TITLE_GLOBAL) === s.title && typed(s.title, TITLE_TYPE, 0xb0)
            && u32(s.title + 0x54) === menu && u32(s.title + 0x68) === button
            && typed(button, BUTTON_TYPE, 0xb8) && u32(button + 0x2c) === menu
            && u32(button + 0xb0) === CLICK && u32(button + 0xb4) === s.title;
    }
    function noteOutsideCallback(s, call) {
        // The site can run even when no queued release was verified at
        // entry. Log only this hook's entry, not an accepted action.
        if (!releaseAudit || releaseAudit.callback !== 'none' || (phase !== 'release' && !auditPump)) return;
        if (!auditPump?.bound) releaseAudit.callback = 'outside_unbound';
        else {
            try {
                releaseAudit.callback = !boundWorker(s, call.threadId) ? 'outside_scope'
                    : !liveClickBinding(s, call) ? 'outside_receiver' : 'outside_scoped';
            } catch (_) { releaseAudit.callback = 'outside_unreadable'; }
        }
    }

    function enterEmptyCallback(s, call) {
        const b = auditPump;
        if (!b?.emptyHeld || !b.bound) return;
        if (phase !== 'release' || b.nativeCallback || releaseAudit.callback !== 'outside_scoped') {
            b.nativeCallback = 'unverified';
            return;
        }
        try {
            // Keep the exact live Title receiver witnessed at this pump;
            // do not attribute the callback to any particular UP record.
            if (!liveClickBinding(s, call)) return;
            b.nativeCallback = 'entered';
            call.emptyTitleCallback = b;
        } catch (_) { /* diagnostics only */ }
    }

    function leaveEmptyCallback(call) {
        const b = call.emptyTitleCallback;
        if (!b || b !== auditPump || !b.bound || b.nativeCallback !== 'entered') return;
        try {
            b.nativeCallback = boundWorker(ticket.sample, call.threadId) ? 'returned' : 'unverified';
        } catch (_) { b.nativeCallback = 'unverified'; }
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
                    if (phase !== 'release' || !b?.release) {
                        noteOutsideCallback(s, this);
                        enterEmptyCallback(s, this);
                        return reject(releaseAudit ? 'callback_outside' : undefined);
                    }
                    if (!boundWorker(s, this.threadId)) return reject('callback_scope');
                    if (!liveClickBinding(s, this)) return reject('callback_receiver');
                    if (++b.callbacks !== 1) return reject('callback_duplicate');
                    if (releaseAudit) releaseAudit.callback = 'entered';
                    this.titleRelease = b;
                } catch (_) { reject(); }
            },
            onLeave() {
                leaveEmptyCallback(this);
                if (this.titleRelease && this.titleRelease === opened) {
                    opened.closed = true;
                    if (releaseAudit) releaseAudit.callback = 'returned';
                }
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
        awaitClosedSelector(id, timeoutMs) {
            if (!closedArmRequested || waiting || !selectorProof || ticket?.id !== id
                || !Number.isInteger(timeoutMs) || timeoutMs < 1 || timeoutMs > 1500)
                return {status: 'unavailable'};
            return waitForClose(id, timeoutMs, 'selector');
        },
        awaitClosedPlay(id, timeoutMs) {
            if (typeof playOffer !== 'function' || typeof publishPlay !== 'function' || playRequested
                || !closedArmRequested || waiting || !selectorProof || ticket?.id !== id
                || !Number.isInteger(timeoutMs) || timeoutMs < 1 || timeoutMs > 1500)
                return {status: 'unavailable'};
            playRequested = true;
            return waitForClose(id, timeoutMs, 'play');
        },
        selectorCurrent(proof, idle = false) {
            // Current worker/window and form identity, not a second offer.
            // Pending mouse motion may be observed, but cannot admit a click.
            try {
                return !!selectorProof && sameFields(selectorProof, proof)
                    && sameFields(selectorProof, selectorReady(ticket.sample, ticket.sample.thread, null, !idle));
            } catch (_) { return false; }
        },
        result() {
            const refused = phase === 'unverified';
            return {observed: receipt, selector_ready: ready, refused,
                ...(releaseAudit === null ? {} : {audit: {id: ticket.id, ...releaseAudit,
                    // Retain an already-refused bracket only for its
                    // diagnostic close, within the existing host budget.
                    close_pending: refused && auditPump !== null,
                    ...(nativeOnly === null ? {} : {native_only: {...nativeOnly}})}})};
        }
    };
}

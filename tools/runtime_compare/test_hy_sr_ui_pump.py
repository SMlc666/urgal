import json
import shutil
import struct
import subprocess
from threading import Event
import unittest
from unittest.mock import Mock, patch

import capture_hy_inline as capture
from native import hy_sr_ui_pump as pump, hy_sr_title_pointer as pointer, windows_game_input
from test_windows_game_input import WindowFixture

BASE, PUMP, WRAPPER, TITLE_RETURN = 0x400000, 0x4167E4, 0x41F123, 0x41FED0
STACK, OWNER, HYP, TITLE, ROOT, PANEL, START, MENU = range(0x700000, 0x708000, 0x1000)
FRAME = STACK + 0x34
HYP_GLOBAL, OWNER_GLOBAL, TITLE_GLOBAL = 0x58155C, 0x583954, 0x58A080
PAYLOAD = {"schema": 1, "event": pump.RAW_EVENT, "fields": {"surface": "title", "start_ready": True}}

# Exercise the production callback against generated Gum register/memory doubles.
_FIXTURE = r"""
const fs = require('fs'), vm = require('vm');
const sample = JSON.parse(fs.readFileSync(0, 'utf8'));
const cells = new Map(), out = {sites:[], messages:[]}, audioHooks = new Map();
let tear, hook, click, controlClick, controlMove, storyRelease, vmDispatch, motionUpdate, timerId=0, clock=10000;
const controlPointers={};
const rhythmHooks=new Map(), naturalHooks=new Map();
let composePatched=false;
const dragHooks={};
if (sample.traceReads) out.reads=[];
const timers = new Map(), canvasHooks=new Map();
function load(rows) {
    for (const [at, bytes] of rows) bytes.forEach((b, i) => cells.set(at+i, b));
}
function ptr(at) {
    function read(n) {
        if (out.reads) out.reads.push([at,n]);
        if (tear && tear.at === at && --tear.n === 0) {
            load(tear.rows);
            clock += tear.advance || 0;
        }
        const bytes = Array.from({length:n}, (_,i)=>cells.get(at+i));
        if (bytes.some(b=>b===undefined)) throw Error('private error sentinel');
        return Buffer.from(bytes);
    }
    return {toUInt32:()=>at, readU8:()=>read(1).readUInt8(),
        readU32:()=>read(4).readUInt32LE(), readS32:()=>read(4).readInt32LE(), readByteArray:read};
}
const path = 'C:\\Fixtures\\SR.exe';
const scope = {ptr, send: p=>out.messages.push(p), rpc:{}, Date:{now:()=>clock},
    setTimeout: fn=>{timers.set(++timerId,fn); return timerId;}, clearTimeout: id=>timers.delete(id),
    Interceptor:{attach(at, callbacks){
        const site=at.toUInt32();
        out.sites.push(site);
        if ([0x43e6c4,0x4db194,0x43f17c].includes(site) && sample.rhythmView && !controlClick) {
            if (sample.rhythmFault==='attach_throw' && site===0x4db194) throw Error('private optional rhythm attach');
            if (sample.rhythmFault==='attach_null' && site===0x43f17c) return null;
            rhythmHooks.set(site,callbacks);
            return {detach(){
                if(sample.rhythmFault==='detach_throw' && site===0x43e6c4) throw Error('private optional rhythm detach');
                rhythmHooks.delete(site);
            }};
        } else if (sample.naturalOccurrence&&[0x441200,0x4410e8,0x4414eb].includes(site)) {
            if (sample.naturalFault==='attach'&&site===0x4410e8)return null;
            naturalHooks.set(site,callbacks);
            return {detach(){naturalHooks.delete(site);}};
        } else if ([0x419280,0x4173b4,0x4b1d6c,0x4b1df8,0x4b2d24,0x4b2e80,0x4b1438,0x4b144e].includes(site)) {
            if (sample.audioAttach==='missing' && site===0x4173b4) return null;
            if (sample.audioAttach==='throw' && site===0x4173b4) throw Error('private audio attach');
            audioHooks.set(site,callbacks);
            return {detach(){audioHooks.delete(site);(out.audioDetached??=[]).push(site);}};
        } else if (sample.clockPaint&&[0x419eac,0x4cd314,0x4abda8,0x4aea48,0x4db194,0x4da13c].includes(site)) {
            if (sample.canvasAttach?.[0]===site) {
                if (sample.canvasAttach[1]==='throw') throw Error('private canvas attach error');
                if (sample.canvasAttach[1]==='missing') return null;
            }
            canvasHooks.set(site,callbacks);
            return {detach:()=>{
                if (sample.canvasDetachThrows)throw Error('private canvas detach error');
                canvasHooks.delete(site);
            }};
        } else if (site===0x4359b8) {
            if(sample.motionFault==='attach_throw') throw Error('private motion attach');
            if(sample.motionFault==='attach_null') return null;
            motionUpdate=callbacks;
            return {detach(){if(sample.motionFault==='detach_throw')throw Error('private motion detach');motionUpdate=null;}};
        } else if (site===0x436acc) {
            storyRelease=callbacks;
        } else if (site===0x424b14) {
            vmDispatch=callbacks;
        } else if (site===0x4d82e4) {
            controlMove=callbacks;
        } else if (site===0x4d8408 || site===0x4d8800) {
            const kind=site===0x4d8408?'down':'up';
            if (sample.pointerAttach===kind+'_throw') throw Error('private pointer attach fault');
            if (sample.pointerAttach===kind+'_missing') return null;
            controlPointers[kind]=callbacks;
            return {detach(){delete controlPointers[kind];(out.pointerDetached??=[]).push(kind);}};
        } else if ([0x4d4bf0,0x4d4bc0,0x4d4c28].includes(site)) {
            if (sample.dragAttach==='missing' && site===0x4d4bc0) return null;
            if (sample.dragAttach==='throw' && site===0x4d4bc0) throw Error('private drag attach');
            dragHooks[site]=callbacks;
            return {detach(){delete dragHooks[site];(out.dragDetached??=[]).push(site);}};
        } else if (site===0x4d4b20) {
            controlClick=callbacks;
        } else if (site===0x443070) {
            if (sample.clickAttach === 'throw') throw Error('private attach error');
            if (sample.clickAttach === 'missing') return null;
            click=callbacks;
            load(sample.clickAttachRows || []);
            clock += sample.clickAttachMs || 0;
        } else {
            if (sample.pumpAttachThrows) throw Error('private pump attach error');
            hook=callbacks;
        }
        return {detach:()=>audioHooks.delete(site)};
    },flush(){
        if (!controlClick && ((sample.dragFlush && Object.keys(dragHooks).length) || (sample.audioFlush && audioHooks.size)))
            throw Error('private optional media flush');
        if(motionUpdate && ['flush_throw','detach_throw'].includes(sample.motionFault))throw Error('private motion flush');
        if(naturalHooks.size&&sample.naturalFault==='flush')throw Error('private natural flush');
        if (sample.rhythmView && !controlClick && rhythmHooks.size && ['flush_throw','detach_throw'].includes(sample.rhythmFault))
            throw Error('private optional rhythm flush');
        if ((sample.pumpFlushThrows && hook) || (sample.clickFlush && click)
            || (sample.pointerFlush && Object.keys(controlPointers).length && !hook)
            || (sample.canvasFlushThrows && canvasHooks.size)) throw Error('private flush error');
        // Actual pinned Frida's x86 inline trampoline rewrites the target
        // entry on activation; the test harness must not keep a magic
        // pristine prologue for a second independent observer.
        if(sample.patchCompose&&!composePatched&&(rhythmHooks.has(0x4db194)||canvasHooks.has(0x4db194))) {
            composePatched=true;load([[0x4db194,[0xe9,0x12,0x34,0x56,0x78]]]);
        }
    }},
    Process:{platform:sample.platform,arch:sample.arch,
             findRangeByAddress:()=>{
                 if (sample.clickRange === 'throw') throw Error('private range error');
                 if (sample.clickRange === 'missing') return null;
                 return {protection:sample.clickRange || 'r-x'};
             },
             mainModule:{base:ptr(sample.base ?? 0x400000),size:sample.size,path}}};
load(sample.init);
const source = fs.readFileSync(process.argv[1], 'utf8');
const probe = () => fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_freeplay_probe.js'),'utf8');
vm.runInNewContext((sample.pairedInstall && !sample.missingProbe ? probe() + '\n' : '') + source
    + (sample.pointer && !sample.missingPointer ? '\n' + fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_title_pointer.js'),'utf8') : '')
    + (sample.retainedNatural ? '\n' + probe() : '')
    + (sample.controls ? '\n' + fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_control_catalog.js'),'utf8') : '')
    + (sample.audioStarts && !sample.missingAudioTransport ? '\n' + fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_audio_transport.js'),'utf8') : '')
    + (sample.controlProjection ? '\n' + fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_semantic_profile.js'),'utf8') : '')
    + (sample.rhythmView||sample.clockPaint ? '\n'+fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_rhythm_view.js'),'utf8') : '')
    + (sample.story ? ['hy_sr_story_wait.js','hy_sr_dispatch.js'].map(name=>'\n'+fs.readFileSync(
        process.argv[1].replace('hy_sr_ui_pump.js',name),'utf8')).join('') : '')
    + (sample.motion ? '\n'+fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_motion.js'),'utf8') : '')
    + (sample.clockPaint ? '\n'+fs.readFileSync(process.argv[1].replace('hy_sr_ui_pump.js','hy_sr_canvas.js'),'utf8') : ''), scope);
if (sample.missingSelectorKey) vm.runInNewContext('hySrSelectorKeyWitness = undefined', scope);
const executable = sample.wrongPath ? 'C:\\Other\\SR.exe' : '\\\\?\\'+path;
try {
    const args = sample.rpcArgs !== undefined ? [executable, ...sample.rpcArgs]
        : sample.pairedInstall ? [executable, sample.navTag ?? 'SR01', sample.useSpace ?? false, true, false, false]
        : sample.pointer ? [executable, sample.retainedNatural ? 'SR01' : null, false,
            sample.retainedNatural === true, sample.passive === true, true]
        : sample.passive ? [executable, sample.navigation ?? null, false, false, true, false]
        : [executable, null, false, false, false, false];
    // Frida 17.25.2 GumJS message-dispatcher calls exports with ...args,
    // data; the no-binary Python request supplies null as the trailing arg.
    out.ready = sample.controls ? scope.rpc.exports.installControls(executable, sample.controlDrag===true, sample.audioStarts===true, sample.audioRoles===true, sample.audioBgmCurrent===true, null)
        : scope.rpc.exports.install(...args, null);
} catch (err) {
    if (!sample.installDiagnostic) throw err;
    out.ready = false;
}
if (sample.installDiagnostic) out.installStatus = scope.rpc.exports.installStatus();
if (out.ready && sample.motion) out.motionReady = scope.rpc.exports.enableControlMotion();
if (sample.pointer || sample.controls) out.returns = [];
function invoke(request) {
    load(request.rows || []);
    const result = scope.rpc.exports[request.rpc](...request.args);
    const index = out.returns.length;
    if (result && typeof result.then === 'function') {
        out.returns.push('pending');
        result.then(value=>{out.returns[index]=value;});
    } else out.returns.push(result);
}
let pendingAudioRequest=null, pendingCurrentStatus=null;
function audioCall(event) {
    load(event.before || []);
    const invoke=(site,eax,edx,ecx,ret)=>{
        const h=audioHooks.get(site), inv={context:{eax:ptr(eax),edx:ptr(edx),ecx:ptr(ecx),esp:ptr(0x700000)},
            returnAddress:ptr(ret),threadId:event.thread ?? 17};
        h.onEnter.call(inv);return [h,inv];
    };
    const leave=([h,inv],val)=>h.onLeave.call(inv,ptr(val));
    if (event.beginCurrentStatus===true) {
        if (pendingCurrentStatus) throw Error('duplicate generated pending status');
        pendingCurrentStatus=invoke(0x4b1438,0x784000,0,0,0x4179a7);return;
    }
    if (event.currentStatus) {
        const status=event.finishCurrentStatus===true ? pendingCurrentStatus
            : invoke(0x4b1438,0x784000,0,0,0x4179a7);
        if (!status) throw Error('no generated pending status');
        if (event.finishCurrentStatus===true) pendingCurrentStatus=null;
        load(event.between || []);
        load([[0x6ffffc,[event.currentStatus.bits??1,0,0,0]]]);
        const h=audioHooks.get(0x4b144e);
        h.onEnter.call({context:{eax:ptr(event.currentStatus.hr??0),esp:ptr(event.currentStatus.badFrame?0x700000:0x6ffffc)},
            threadId:event.thread??17});
        load(event.afterResult || []);
        leave(status,event.currentStatus.retval??1);
        return;
    }
    if (event.currentStop===true) {
        // Existing optional Stop entry revokes the retained current slot.
        invoke(0x4b2e80,0x784000,0,0,0x4179a7);return;
    }
    if (event.finishRequest===true) {
        if (!pendingAudioRequest) throw Error('no generated outstanding request');
        leave(pendingAudioRequest,1);pendingAudioRequest=null;return;
    }
    if (['voice','se'].includes(event.channel)) {
        // Common actual normal Play entry/return, with no guessed request or source.
        const voice=event.channel==='voice';
        const play=invoke(voice?0x4b2d24:0x4b1d6c,voice?0x790000:0x791000,0,0,0x430000);
        load(event.between || []);
        if (event.unclosed!==true) leave(play,event.retval ?? 1);
        return;
    }
    const b=event.channel==='bgm', key=0x781004;
    const request=invoke(b?0x4173b4:0x419280,0x702000,b?0:key,b?14:0,b?0x4177be:0x442e71);
    if (event.deferRequest===true) {
        if (pendingAudioRequest) throw Error('duplicate generated outstanding request');
        pendingAudioRequest=request;return;
    }
    if (event.requestOnly!==true) {
        const play=invoke(b?0x4b2d24:0x4b1d6c,b?0x784000:0x783000,0,0,b?0x4174df:0x4193c6);
        load(event.between || []);
        if (event.unclosed!==true) leave(play,event.retval ?? 1);
    }
    leave(request,1);
}
async function runCalls() {
if (out.ready) for (const call of sample.calls) {
    if (call.rpc) { invoke(call); continue; }
    if (call.advance !== undefined) { clock += call.advance; continue; }
    if (call.expire) {
        for (const timer of [...timers.values()]) timer();
        continue;
    }
    if (call.checkpoint) {
        await Promise.resolve();
        out.returns.push({pending:timers.size, replies:out.returns.slice()});
        continue;
    }
    load(call.rows);
    tear = call.tear;
    const invocation = {returnAddress:ptr(call.caller), context:
        Object.fromEntries(Object.entries(call.context).map(([reg, at])=>[reg, ptr(at)])),
        threadId:call.thread};
    hook.onEnter.call(invocation);
    for (const request of call.during || []) invoke(request);
    if (call.click) for (const button of call.click) {
        load(button.before || []);
        const invocation = {context:{eax:ptr(button.receiver)},threadId:button.thread};
        click.onEnter.call(invocation);
        load(button.between || []);
        if (!button.unclosed) click.onLeave.call(invocation);
    }
    for (const event of call.audioBefore || []) audioCall(event);
    function storyEvents(callbacks, occurrences) {
        for (const event of occurrences || []) {
            load(event.before || []);
            const invocation={context:{eax:ptr(event.receiver),esp:ptr(event.esp || 0)},
                returnAddress:ptr(event.caller),threadId:event.thread};
            callbacks.onEnter.call(invocation);
            load(event.between || []);
            if (!event.unclosed) callbacks.onLeave.call(invocation);
        }
    }
    function dragEvent(event) {
        load(event.before || []);
        clock += event.advance || 0; // Test-only elapsed time between root and leaf.
        const callbacks=dragHooks[event.site], invocation={context:{eax:ptr(event.sender),esp:ptr(event.esp),
            edx:ptr(event.edx),ecx:ptr(event.ecx)},returnAddress:ptr(event.caller),threadId:event.thread};
        callbacks.onEnter.call(invocation);
        load(event.between || []);
        // Model Gum's actual listener ordering: an onLeave hook rewrites
        // its entry return slot before the nested original callback runs.
        storyEvents(storyRelease,event.storyReleases);
        load(event.afterStory || []);
        if (!event.unclosed) {
            if (event.closeThread!==undefined) invocation.threadId=event.closeThread;
            callbacks.onLeave.call(invocation);
        }
    }
    for (const move of call.controlMoves || []) {
        load(move.before || []);
        const y=Buffer.alloc(4);y.writeInt32LE(move.y);
        load([[move.esp+4,[...y]]]);
        const invocation={context:{eax:ptr(move.root),ecx:ptr(move.x),esp:ptr(move.esp)},
            threadId:move.thread,returnAddress:ptr(move.caller)};
        controlMove.onEnter.call(invocation);
        load(move.between || []);
        for (const event of move.drags || []) dragEvent(event);
        if (!move.unclosed) {
            if (move.closeThread !== undefined) invocation.threadId=move.closeThread;
            controlMove.onLeave.call(invocation,ptr(move.consumed===false?0:1));
        }
    }
    function controlClickEvent(control) {
        load(control.before || []);
        const invocation = {context:{eax:ptr(control.sender),esp:ptr(control.esp)},
            threadId:control.thread, returnAddress:ptr(control.caller)};
        controlClick.onEnter.call(invocation);
        load(control.between || []);
        if (!control.unclosed) controlClick.onLeave.call(invocation);
    }
    for (const edge of call.controlEdges || []) {
        load(edge.before || []);
        const xy=Buffer.alloc(8);xy.writeInt32LE(edge.y,0);xy.writeInt32LE(edge.x,4);
        load([[edge.esp+4,[...xy]]]);
        const callback=controlPointers[edge.kind], invocation={
            context:{eax:ptr(edge.root),edx:ptr(edge.button),esp:ptr(edge.esp)},
            threadId:edge.thread,returnAddress:ptr(edge.caller)};
        callback.onEnter.call(invocation);
        load(edge.between || []);
        for (const control of edge.clicks || []) controlClickEvent(control);
        for (const event of edge.drags || []) dragEvent(event);
        if (!edge.unclosed) {
            if (edge.closeThread !== undefined) invocation.threadId=edge.closeThread;
            callback.onLeave.call(invocation,ptr(edge.consumed===false?0:1));
        }
    }
    for (const control of call.controlClicks || []) controlClickEvent(control);
    for (const event of call.drags || []) dragEvent(event);
    for (const [callbacks, occurrences] of [[storyRelease,call.storyReleases],[vmDispatch,call.dispatches]])
        storyEvents(callbacks,occurrences);
    for (const event of call.audioAfter || []) audioCall(event);
    for (const event of call.motionUpdates || []) {
        load(event.before || []);
        const invocation={context:{eax:ptr(event.receiver),edx:ptr(event.ticks)},
            returnAddress:ptr(event.caller),threadId:event.thread};
        motionUpdate.onEnter.call(invocation);
        load(event.between || []);
        if (!event.unclosed) motionUpdate.onLeave.call(invocation);
    }
    if (call.rhythmPaint) {
        // The same generated native callbacks used by the independently
        // closed rhythm fixture; no chart/audio data and no fake paint result.
        const invoke=(site,registers,caller,thread=17)=>{
            const h=rhythmHooks.get(site), inv={context:Object.fromEntries(
                Object.entries(registers).map(([k,v])=>[k,ptr(v)])),returnAddress:ptr(caller),threadId:thread};
            h.onEnter.call(inv);return (value=1)=>h.onLeave.call(inv,ptr(value));
        };
        const update=invoke(0x43e6c4,{eax:0x760000,edx:3},0x41b6ab,call.rhythmPaint==='foreign_update'?18:17);
        if (call.naturalEvent && naturalHooks.size) {
            const n=call.naturalEvent, u=0x760000, sp=0x76c000, fp=sp-4;
            const invokeNatural=(site,registers,caller,thread=17)=>{
                const h=naturalHooks.get(site), inv={context:Object.fromEntries(
                    Object.entries(registers).map(([k,v])=>[k,ptr(v)])), returnAddress:ptr(caller),threadId:thread};
                h.onEnter.call(inv);
                return ()=>h.onLeave?.call(inv,ptr(1));
            };
            const perform=invokeNatural(0x441200,{eax:u,edx:3,esp:sp},0x43e9c8,n==='foreign_perform'?18:17);
            const score=invokeNatural(0x4410e8,{eax:n==='wrong_owner'?0x76d000:u,edx:n==='wrong_tier'?1:0,ebx:u,ebp:fp},
                    n==='wrong_caller'?0x441920:0x4414c8);
            load([[u+0x2018,[n==='wrong_score'?1:0,0,0,0]],[u+0x201c,[0,0,0,0]]]);
            if(n!=='score_unclosed')score();
            load([[u+0x2014,[n==='wrong_gauge'?20:n==='queued'?18:19,0,0,0]],
                  [u+0x200,[n==='wrong_clef'?2:(n==='wrong_gauge'||n==='unknown_clef')?9:0,0,0,0]]]);
            if(n!=='no_post')invokeNatural(0x4414eb,{ebx:u,ebp:fp},0)();
            if(n==='multiple')invokeNatural(0x4410e8,{eax:u,edx:0,ebx:u,ebp:fp},0x4414c8)();
            if(n!=='perform_unclosed')perform();
        }
        update();
        const compose=invoke(0x4db194,{eax:0x704000,edx:0x768000,ebp:0x76a100},0x41a223);
        invoke(0x43f17c,{eax:0x760000,edx:0x767000,ecx:0x768000,esp:0x76b100},0x4d4dfa)();
        compose(call.rhythmPaint==='failed_compose'?0:1);
    }
    const canvasCalls=new Map();
    for(const event of call.canvasEvents || []) {
        load(event.rows || []);
        const h=canvasHooks.get(event.site)||(event.site===0x4db194?rhythmHooks.get(event.site):null);
        if(!h&&sample.patchCompose)continue; // optional absent hook is not invoked in a real process
        if(!h)throw Error('missing generated canvas callback');
        if(event.kind==='enter'){
            const c={context:Object.fromEntries(Object.entries(event.regs||{}).map(([k,v])=>[k,ptr(v)])),
                returnAddress:ptr(event.caller),threadId:event.thread??17};
            canvasCalls.set(event.name,c);h.onEnter.call(c);
        }else{
            const c=canvasCalls.get(event.name);h.onLeave?.call(c,ptr(event.value??1));
            canvasCalls.delete(event.name);
        }
    }
    for (const request of call.afterClick || []) invoke(request);
    load(call.between || []);
    if (call.reenter) hook.onEnter.call({...invocation, returnAddress:ptr(call.caller+3)});
    if (!call.unclosed) {
        if (call.closeThread !== undefined) invocation.threadId = call.closeThread;
        hook.onLeave.call(invocation);
    }
}
out.progress = scope.rpc.exports.progress();
if (sample.passive) out.census = scope.rpc.exports.titleCensusProgress();
await Promise.resolve();
console.log(JSON.stringify(out));
}
runCalls().catch(err=>{console.error(err); process.exitCode=1;});
"""


def u32(value):
    return list(struct.pack("<I", value))


def memory():
    return [
        (PUMP, list(bytes.fromhex("558bec83c4d8535657"))),
        (WRAPPER - 5, list(bytes.fromhex("e8c176ffff"))),
        (TITLE_RETURN - 5, list(bytes.fromhex("e810f2ffff"))),
        (FRAME + 4, u32(TITLE_RETURN)), (FRAME - 0x28, u32(OWNER)),
        (0x5DC740, u32(HYP_GLOBAL)), (HYP_GLOBAL, u32(HYP)),
        (0x5DC744, u32(OWNER_GLOBAL)), (OWNER_GLOBAL, u32(OWNER)), (OWNER, u32(0x584824)),
        (0x5DC75C, u32(TITLE_GLOBAL)), (TITLE_GLOBAL, u32(TITLE)),
        (OWNER + 0x0C, [0]), (OWNER + 0x34, [0]), (OWNER + 0x39, [0]),
        (HYP + 0x4D8, u32(ROOT)), (TITLE, u32(0x58A4E4)), (TITLE + 0xA4, [1]),
        (TITLE + 0x50, u32(PANEL)), (TITLE + 0x54, u32(MENU)),
        (TITLE + 0x58, u32(START)), (TITLE + 0xAC, u32(START)),
        (PANEL, u32(0x5C9D20)), (PANEL + 0x24, [1, 1]), (PANEL + 0x2C, u32(ROOT)),
        (MENU, u32(0x5C9D20)), (MENU + 0x24, [1, 1]), (MENU + 0x2C, u32(PANEL)),
        (START, u32(0x5C9E94)), (START + 0x24, [1, 1]), (START + 0x2C, u32(MENU)),
    ]


def call(*rows, caller=WRAPPER, tear=None, **registers):
    return dict(caller=caller, rows=rows, tear=tear,
                context=dict({"esp": STACK, "ebp": FRAME, "eax": HYP, "ebx": OWNER, "edx": OWNER},
                             **registers))


def run(*calls, rows=(), **settings):
    spec = dict(dict(init=memory() + list(rows), calls=calls, platform="windows", arch="ia32",
                     size=0x251000, wrongPath=False), **settings)
    p = subprocess.run(["node", "-e", _FIXTURE, str(pump.SCRIPT)], input=json.dumps(spec),
                       text=True, capture_output=True, check=True)
    return json.loads(p.stdout)


class HyUIPumpWireTests(unittest.TestCase):
    def test_wire(self):
        self.assertEqual(pump.decode_message({"type": "send", "payload": PAYLOAD}, None, 47),
                         dict(event=pump.RAW_EVENT, t_us=47, fields=PAYLOAD["fields"]))

    def test_install_failure_admits_only_fixed_native_stages(self):
        api = Mock()
        for stage in pump.INSTALL_STAGES:
            api.install_status.return_value = stage
            self.assertIn(pump.install_failure(api), pump.INSTALL_REFUSALS)
            self.assertEqual(pump.install_failure(api), "site_ui_" + stage + "_unavailable")
        for wrong in ("ready", "not_installed", "private path or bytes", True, None, []):
            api.install_status.return_value = wrong
            self.assertEqual(pump.install_failure(api), "site_ui_unavailable")
        api.install_status.side_effect = RuntimeError("private sentinel")
        self.assertEqual(pump.install_failure(api), "site_ui_unavailable")


    def test_only_positive_typed_payload_and_no_raw_fields(self):
        for fields in (dict(PAYLOAD["fields"], start_ready=1), dict(PAYLOAD["fields"], start_ready=False),
                       dict(PAYLOAD["fields"], surface="story"), dict(PAYLOAD["fields"], owner=OWNER)):
            with self.subTest(fields=fields), self.assertRaises(pump.DispatchUnavailable):
                pump.decode_message({"type": "send", "payload": dict(PAYLOAD, fields=fields)}, None, 0)
        for received, data, clock in ((PAYLOAD, b"", 0), (PAYLOAD, None, True),
                                      (dict(PAYLOAD, schema=True), None, 0)):
            with self.assertRaises(pump.DispatchUnavailable):
                pump.decode_message({"type": "send", "payload": received}, data, clock)
        with self.assertRaisesRegex(pump.DispatchUnavailable, "^inline_context_unavailable$"):
            pump.decode_message({"type": "send", "payload": "context_unavailable"}, None, 0)


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class HyUIPumpHookTests(unittest.TestCase):
    def test_one_shared_pump_hook_and_one_admission_despite_idle_repetitions(self):
        self.assertEqual(run(*([call()] * 30)), dict(ready=True, sites=[PUMP], messages=[PAYLOAD], progress="ready"))

    def test_wrong_build_platform_path_or_landmark(self):
        for settings in (dict(arch="x64"), dict(platform="linux"), dict(wrongPath=True), dict(size=0),
                         dict(rows=[(PUMP, [0xCC])]), dict(rows=[(WRAPPER - 5, [0xCC])])):
            with self.subTest(settings=settings):
                self.assertEqual(run(call(), **settings), dict(ready=False, sites=[], messages=[], progress="no_pump"))


    def test_frida_rpc_default_modes_and_absent_chart_are_not_confused_with_binary_null(self):
        for flags, settings, expected in (
                (["SR01", False, True], dict(pairedInstall=True), "mode_scope"),
                (["SR01", False, True, False, False], dict(pairedInstall=True), "ready"),
                ([None, False, False, True], dict(passive=True), "mode_scope"),
                ([None, False, False, True, False], dict(passive=True), "ready"),
                ([None, False, False, False, False], {}, "ready"),
                (["SR01", False, True, None, False], dict(pairedInstall=True), "mode_scope"),
                (["SR01", False, True, False, None], dict(pairedInstall=True), "mode_scope"),
                (["SR01", False, None, False, False], dict(pairedInstall=True), "mode_scope"),
                ([None, None, False, False, False], {}, "mode_scope"),
                ([None, False, True, False, False], {}, "mode_scope"),
                ([None, True, False, False, False], {}, "mode_scope")):
            with self.subTest(flags=flags):
                row = run(installDiagnostic=True, rpcArgs=flags, **settings)
                ready = expected == "ready"
                self.assertEqual((row["ready"],row["sites"],row["installStatus"]),
                                 (ready,[PUMP] if ready else [],expected))

    def test_actual_paired_source_install_distinguishes_refused_guard_and_attach(self):
        good = run(installDiagnostic=True, pairedInstall=True)
        self.assertEqual((good["ready"], good["sites"], good["installStatus"]), (True,[PUMP],"ready"))
        # Compare the exact retained six-argument source configuration too.
        retained = run(installDiagnostic=True, pointer=True, retainedNatural=True)
        self.assertEqual((retained["ready"], retained["sites"], retained["installStatus"]), (True,[PUMP],"ready"))
        for expected, settings, attempted in (
                ("module_scope", dict(arch="x64"), []),
                ("module_scope", dict(platform="linux"), []),
                ("module_scope", dict(size=0), []),
                ("module_scope", dict(base=0x500000), []),
                ("path_scope", dict(wrongPath=True), []),
                ("pump_site", dict(rows=[(PUMP,[0xCC])]), []),
                ("wrapper_site", dict(rows=[(WRAPPER-5,[0xCC])]), []),
                ("free_play_probe", dict(missingProbe=True), []),
                ("navigation_scope", dict(navTag="bad"), []),
                ("mode_scope", dict(navTag="SR02"), []),
                ("mode_scope", dict(useSpace=True), []),
                ("selector_key_probe", dict(useSpace=True, missingSelectorKey=True), []),
                ("pump_attach", dict(pumpAttachThrows=True), [PUMP]),
                ("flush", dict(pumpFlushThrows=True), [PUMP])):
            with self.subTest(expected=expected, settings=settings):
                row = run(installDiagnostic=True, pairedInstall=True, **settings)
                self.assertEqual(row, dict(ready=False, sites=attempted, messages=[],
                                           progress="no_pump", installStatus=expected))
        pointer_missing = run(installDiagnostic=True, pointer=True, missingPointer=True)
        self.assertEqual((pointer_missing["ready"],pointer_missing["sites"],pointer_missing["installStatus"]),
                         (False,[],"title_pointer_probe"))

    def test_common_pump_other_contexts_and_bad_owner_never_admit(self):
        for bad in (call(caller=WRAPPER - 3), call(edx=ROOT), call(ebx=ROOT), call(eax=ROOT),
                    call(edx=1, ebx=1),
                    call((0x5DC740, u32(OWNER))), call((OWNER_GLOBAL, u32(ROOT))),
                    call((OWNER, u32(0x584800))), call((OWNER + 0x0C, [1])),
                    call((OWNER + 0x34, [1])), call((OWNER + 0x39, [1]))):
            with self.subTest(call=bad):
                self.assertEqual(run(bad)["messages"], [])

    def test_progress_is_bounded_monotone_and_never_admits_on_partial_proof(self):
        arguments = [
            (), (call(caller=WRAPPER - 5),), (call(edx=ROOT),),
            (call((OWNER_GLOBAL, u32(ROOT))),),
            (call((TITLE + 0xA4, [0])),), (call((PANEL + 0x24, [0])),),
            (call((MENU + 0x25, [0])),), (call((START + 0x25, [0])),),
            (call(tear=dict(at=HYP_GLOBAL, n=2, rows=[(OWNER + 0x34, [1])])),),
            (call(),),
        ]
        stages = (
            "no_pump", "pump_seen", "common_wait", "wait_context",
            "owner_verified", "title_verified", "panel_verified", "menu_verified", "start_verified", "ready",
        )
        self.assertEqual(pump.PROGRESS, frozenset(stages))
        for calls, stage in zip(arguments, stages, strict=True):
            with self.subTest(stage=stage):
                observed = run(*calls)
                self.assertEqual(observed["progress"], stage)
                self.assertEqual(observed["messages"], [PAYLOAD] if stage == "ready" else [])
        self.assertEqual(run(call((START + 0x25, [0])), call(caller=WRAPPER - 5))["progress"],
                         "menu_verified")

    def test_active_surface_follows_state_not_parent_frame(self):
        def frame(*state):
            return call((FRAME + 4, u32(0x41FF2C)), (FRAME - 0x28, u32(ROOT)), *state,
                        ebp=0, esp=0)
        self.assertEqual(run(frame())["messages"], [PAYLOAD])
        # A stale title object behind a different active surface may still be
        # allocated. Detached or hidden components must not authorize a click.
        for state in ((PANEL + 0x2C, u32(0)), (PANEL + 0x25, [0]), (OWNER + 0x39, [1])):
            with self.subTest(state=state):
                self.assertEqual(run(frame(state))["messages"], [])

    def test_title_uses_the_authored_nested_parent_chain(self):
        self.assertEqual(run(call())["messages"], [PAYLOAD])
        for state in ((START + 0x2C, u32(PANEL)), (MENU + 0x2C, u32(ROOT)),
                      (TITLE + 0x54, u32(PANEL)), (MENU + 0x24, [0])):
            with self.subTest(state=state):
                self.assertEqual(run(call(state))["messages"], [])

    def test_fake_or_unavailable_start_is_not_ready(self):
        for bad in ((START, u32(0x5C9D20)), (TITLE + 0xA4, [0]), (TITLE + 0xAC, u32(ROOT)),
                    (START + 0x24, [0]), (START + 0x25, [0]), (PANEL + 0x25, [0]),
                    (START + 0x2C, u32(ROOT)), (PANEL + 0x2C, u32(OWNER)),
                    (0x5DC75C, u32(OWNER))):
            with self.subTest(row=bad):
                self.assertEqual(run(call(bad))["messages"], [])

    def test_torn_readiness_snapshot_does_not_admit_then_valid_wait_can_emit(self):
        for broken in ((OWNER_GLOBAL, u32(ROOT)), (OWNER + 0x34, [1]),
                       (START + 0x25, [0]), (TITLE + 0x58, u32(ROOT))):
            # Tear at the beginning of the second sample, after the first fully passed.
            unstable = call(tear=dict(at=HYP_GLOBAL, n=2, rows=[broken]))
            with self.subTest(broken=broken):
                self.assertEqual(run(unstable)["messages"], [])
                self.assertEqual(run(unstable, call(*memory()), call())["messages"], [PAYLOAD])

    def test_read_fault_emits_fixed_unavailable_only_once_no_raw_error(self):
        bad = call((TITLE_GLOBAL, u32(ROOT)))
        self.assertEqual(run(bad, bad, call(*memory()))["messages"], ["context_unavailable"])


FREE, ALT_FREE, RANK, ROOT_MEMBERS, PANEL_MEMBERS, MENU_MEMBERS = range(0x709000, 0x70F000, 0x1000)
CENSUS_PAYLOAD = {"schema": 1, "event": pump.CENSUS_EVENT,
                  "fields": {"surface": "title", "controls": ["start", "free_play"]}}
CANDIDATES = {"status": "candidate_pair", "controls": ["start", "free_play"]}


def component(p, type_, parent, bounds, callback=None, children=None):
    rows = [(p, u32(type_)), (p + 0x24, [1, 1, 0, 1]), (p + 0x2C, u32(parent)),
            (p + 0x54, u32(0))]
    rows.extend((p + 0x68 + i * 4, u32(v)) for i, v in enumerate(bounds))
    if callback is not None:
        rows += [(p + 0xB0, u32(callback)), (p + 0xB4, u32(TITLE)), (p + 0x148, [1])]
    if children is not None:
        begin, *ids = children
        rows += [(p + 0x34, u32(begin)), (p + 0x38, u32(begin + 4 * len(ids)))]
        rows.extend((begin + 4 * i, u32(v)) for i, v in enumerate(ids))
    return rows


def census_memory():
    panel, button = 0x5C9D20, 0x5C9E94
    return [(HYP, u32(0x58369C)), (HYP + 0x2D8, [2]), (HYP + 0x388, u32(0)),
            (TITLE + 0x68, u32(FREE)), (OWNER + 8, u32(17))] \
        + component(ROOT, panel, 0, (0, 0, 640, 480), children=(ROOT_MEMBERS, PANEL)) \
        + component(PANEL, panel, ROOT, (0, 0, 640, 480), children=(PANEL_MEMBERS, MENU)) \
        + component(MENU, panel, PANEL, (20, 20, 300, 300),
                    children=(MENU_MEMBERS, START, FREE, RANK)) \
        + component(START, button, MENU, (15, 16, 70, 30), callback=0x442EA8) \
        + component(FREE, button, MENU, (15, 116, 70, 30), callback=0x443070) \
        + component(ALT_FREE, button, MENU, (15, 116, 70, 30), callback=0x443070) \
        + component(RANK, button, MENU, (15, 156, 70, 30), callback=0x4430D8)


def census_call(*rows, thread=17, between=(), reenter=False, unclosed=False, **scope):
    return dict(call(*rows, **scope), thread=thread, between=between, reenter=reenter, unclosed=unclosed)


def census(*calls, rows=(), **settings):
    return run(*calls, passive=True, rows=census_memory() + list(rows), **settings)


class HyTitleCensusHostTests(unittest.TestCase):
    def test_separate_bounded_wire(self):
        self.assertEqual(pump.decode_title_census({"type": "send", "payload": CENSUS_PAYLOAD}, None, 6),
                         CANDIDATES)
        for controls in ([], ["start"], ["start", "start"], ["free_play", "start"],
                         ["start", "free_play", "config"], ["start", FREE]):
            payload = dict(CENSUS_PAYLOAD, fields=dict(CENSUS_PAYLOAD["fields"], controls=controls))
            with self.subTest(controls=controls), self.assertRaises(pump.DispatchUnavailable):
                pump.decode_title_census({"type": "send", "payload": payload}, None, 6)
        for payload, data, t in ((CENSUS_PAYLOAD, b"A", 0), (PAYLOAD, None, 6),
                                 (CENSUS_PAYLOAD, None, True),
                                 (dict(CENSUS_PAYLOAD, fields=dict(CENSUS_PAYLOAD["fields"], owner=OWNER)), None, 0)):
            with self.subTest(payload=payload), self.assertRaises(pump.DispatchUnavailable):
                pump.decode_title_census({"type": "send", "payload": payload}, data, t)
        with self.assertRaises(pump.DispatchUnavailable):
            pump.decode_message({"type": "send", "payload": CENSUS_PAYLOAD}, None, 6)

    @patch.object(capture, "tap_owned_client", side_effect=AssertionError("unexpected input"))
    @patch.object(capture, "observe_owned_window", return_value="foreground_expected")
    def test_passive_entry_only_loads_ui_and_cleans_up(self, window, tap):
        device, exe = Mock(), "SR.exe"
        device.spawn.return_value = 78211
        session = device.attach.return_value
        session.is_detached = False
        script = session.create_script.return_value
        script.exports_sync.install.return_value = True
        device.resume.side_effect = lambda pid: script.on.call_args.args[1](
            {"type": "send", "payload": CENSUS_PAYLOAD}, None)
        self.assertEqual(capture.observe(device, ".", exe, None, (), title_census=True),
                         (CANDIDATES, None))
        self.assertEqual(session.create_script.call_count, 1)
        script.exports_sync.install.assert_called_once_with(exe, None, False, False, True, False)
        window.assert_called_once_with(78211, size=(640, 480))
        tap.assert_not_called()
        device.kill.assert_called_once_with(78211)
        session.detach.assert_called_once()
        device.reset_mock()
        window.return_value = "background_expected"
        self.assertEqual(capture.observe(device, ".", exe, None, (), title_census=True),
                         (None, "inline_title_census_window_unverified"))
        tap.assert_not_called()
        self.assertEqual(capture.observe(device, ".", exe, {}, (), title_census=True),
                         (None, "inline_title_census_scope"))


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class HyTitleCensusHookTests(unittest.TestCase):
    def test_one_bracketed_pair_independent_of_authored_coordinates(self):
        for rows in ((), ((FREE + 0x68, u32(201)), (FREE + 0x6C, u32(133))),
                     ((RANK, u32(0x5CAEB0)), (RANK + 0x25, [0]))):
            with self.subTest(rows=rows):
                observed = census(census_call(*rows), census_call())
                self.assertEqual(observed["sites"], [PUMP])
                self.assertEqual(observed["messages"], [CENSUS_PAYLOAD])
                self.assertEqual(observed["census"], "candidate_pair")

    def test_never_authorizes_an_action_and_modes_cannot_mix(self):
        self.assertEqual(census(census_call(unclosed=True))["messages"], [])
        self.assertEqual(census(census_call(), navigation="SR01")["ready"], False)
        self.assertEqual(census(census_call(caller=WRAPPER + 1))["messages"], [])

    def test_wrong_or_unavailable_current_controls_look_like_no_pair(self):
        negatives = (
            (census_call(thread=18), "title_scope"),
            (census_call((HYP + 0x388, u32(1))), "input_not_idle"),
            (census_call((HYP + 0x2D8, [1])), "input_not_idle"),
            (census_call((TITLE + 0x68, u32(START))), "component_alias"),
            (census_call((FREE + 0x24, [0])), "component_inactive"),
            (census_call((FREE + 0x25, [0])), "component_inactive"),
            (census_call((START + 0x25, [0])), "title_scope"),
            (census_call((FREE + 0x27, [0])), "component_inactive"),
            (census_call((MENU + 0x54, u32(START))), "component_inactive"),
            (census_call((FREE + 0xB0, u32(0x4430D8))), "button_binding"),
            (census_call((FREE + 0xB4, u32(ROOT))), "button_binding"),
            (census_call((FREE + 0x148, [0])), "button_binding"),
            (census_call((FREE + 0x2C, u32(PANEL))), "component_binding"),
            (census_call((FREE + 0x6C, u32(430))), "geometry_unverified"),
            (census_call((FREE + 0x6C, u32(25))), "potential_overlap"),
            (census_call((RANK + 0x6C, u32(120))), "potential_overlap"),
            (census_call((RANK, u32(0x5CAEB0))), "sibling_unverified"),
            (census_call((MENU + 0x38, u32(MENU_MEMBERS + 8)),
                         (MENU_MEMBERS + 4, u32(RANK))), "missing_membership"),
            (census_call((MENU_MEMBERS + 4, u32(ALT_FREE))), "missing_membership"),
            (census_call((MENU_MEMBERS + 8, u32(FREE))), "child_vector_unverified"),
            (census_call((PANEL + 0x38, u32(PANEL_MEMBERS))), "missing_membership"),
            (census_call((ROOT + 0x38, u32(ROOT_MEMBERS + 260))), "child_vector_unverified"),
        )
        for stimulus, reason in negatives:
            with self.subTest(reason=reason, stimulus=stimulus):
                observed = census(stimulus)
                self.assertEqual(observed["messages"], [])
                self.assertEqual(observed["census"], reason)

    def test_bracket_rejects_new_generation_even_with_identical_screen_geometry(self):
        swapped = ((TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))
        with_swap = census(census_call(between=swapped))
        self.assertEqual(with_swap["messages"], [])
        self.assertEqual(with_swap["census"], "generation_changed")
        self.assertEqual(census(census_call(between=swapped), census_call())["messages"],
                         [CENSUS_PAYLOAD])  # independently stable new generation
        for stimulus in (census_call(between=((FREE + 0x6C, u32(119)),)),
                         census_call(between=((HYP + 0x388, u32(1)),)),
                         census_call(between=((OWNER + 0x34, [1]),)),
                         census_call(reenter=True)):
            self.assertEqual(census(stimulus)["messages"], [])

    def test_read_error_is_bounded_and_never_raw(self):
        # Aligned but unbacked vector slots: guard at the source read.
        bad = census(census_call((MENU + 0x34, u32(0x710000)), (MENU + 0x38, u32(0x710008))))
        self.assertEqual(bad["messages"], [])
        self.assertEqual(bad["census"], "read_unavailable")


TITLE_HWND, SEL, SEL_PANEL, RELEASE = 0x5ABC, 0x710000, 0x711000, 0x712000


def rpc(name, *args):
    return {"rpc": name, "args": args}


def title_pointer(*calls, **options):
    return run(*calls, pointer=True, rows=census_memory() + [(HYP + 0x14C, u32(TITLE_HWND))], **options)


def title_arm(action="free_play"):
    return [census_call(), rpc("titleOffer"), rpc("armTitleAction", 1, action, TITLE_HWND)]


def closed_arm(gen=1, action="free_play", hwnd=TITLE_HWND, timeout=1500):
    return rpc("awaitClosedTitleArm", gen, action, hwnd, timeout)


def closed_hover(gen=1, timeout=1500):
    return rpc("admitTitleDown", gen, True, timeout)


def closed_capture(gen=1, timeout=1500):
    return rpc("admitTitleUp", gen, True, timeout)


def flat_title_press(*rows):
    return census_call(*[(p + 0x54, u32(FREE)) for p in (ROOT, PANEL, MENU, START, FREE)],
                       (FREE + 0x51, [1]), *rows)


def title_hover(target=FREE):
    return census_call((ROOT + 0x58, u32(PANEL)), (PANEL + 0x58, u32(MENU)), (MENU + 0x58, u32(target)),
                       (HYP + 0x328, u32(0)), (HYP + 0x32C, u32(70)), (HYP + 0x330, u32(151)))


def title_press(capture_owner=FREE):
    return census_call(between=((ROOT + 0x54, u32(PANEL)), (PANEL + 0x54, u32(MENU)),
                                (MENU + 0x54, u32(capture_owner)), (FREE + 0x51, [1])))


def title_release(kind=2, y=151, count=1, click=1, receiver=TITLE, unclosed=False):
    return dict(census_call((HYP + 0x360, u32(RELEASE)), (HYP + 0x388, u32(count)), (RELEASE, [kind]),
                            (RELEASE + 4, u32(70)), (RELEASE + 8, u32(y)),
                            between=((ROOT + 0x54, u32(0)), (PANEL + 0x54, u32(0)),
                                     (MENU + 0x54, u32(0)), (FREE + 0x51, [0]),
                                     (HYP + 0x388, u32(0)))),
                click=[dict(receiver=receiver, thread=17, unclosed=unclosed)] * click)


def authored_flat_title():
    return [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover(),
            closed_capture(), flat_title_press()]


def with_rows(call, *rows):
    return {**call, "rows": (*call["rows"], *rows)}


def title_selector(handler=0x449390):
    return census_call(
        (0x5DC76C, u32(0x58C624)), (0x58C624, u32(SEL)), (SEL, u32(0x58CBAC)),
        (SEL + 0x70, [1]), (SEL + 0x50, u32(SEL_PANEL)), (SEL_PANEL, u32(0x5C9D20)),
        (SEL_PANEL + 0x2C, u32(ROOT)), (SEL_PANEL + 0x54, u32(0)),
        (SEL_PANEL + 0x24, [1, 1, 1]), (SEL_PANEL + 0x108, u32(handler)),
        (SEL_PANEL + 0x10C, u32(SEL)), (ROOT + 0x38, u32(ROOT_MEMBERS + 4)),
        (ROOT_MEMBERS, u32(SEL_PANEL)))

PLAY, CHART_LIST, CHART_ROWS, CHART_TAG = 0x713000, 0x714000, 0x715000, 0x716000


def natural_selector(*extra, hovered=False):
    # Generated ordinary chart/control fields, not data read from the game.
    rows = [*title_selector()["rows"],
            *component(SEL_PANEL, 0x5C9D20, ROOT, (17, 30, 250, 300)),
            *component(PLAY, 0x5C9E94, SEL_PANEL, (15, 18, 70, 30), callback=0x44924C),
            (SEL_PANEL + 0x24, [1, 1, 1, 1]), (PLAY + 0xB4, u32(SEL)),
            (SEL + 0x64, u32(PLAY)), (SEL + 0x78, u32(CHART_LIST)),
            (SEL + 0x7C, u32(0)), (SEL + 0x80, [0]),
            (0x5FD120, [0]), (0x5FD121, [0]), (0x57DD6E, [0]),
            (CHART_LIST, u32(0x5193F4)), (CHART_LIST + 0x10, u32(1)),
            (CHART_LIST + 0xC, u32(CHART_ROWS)), (CHART_ROWS, u32(CHART_TAG)),
            (CHART_TAG - 4, u32(4)), (CHART_TAG, list(b"SR01")),
            (ROOT + 0x58, u32(SEL_PANEL)), (SEL_PANEL + 0x58, u32(PLAY if hovered else 0)),
            (HYP + 0x328, u32(0)), (HYP + 0x32C, u32(67)), (HYP + 0x330, u32(63))]
    return census_call(*rows, *extra)


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class HyTitleActionHookTests(unittest.TestCase):
    def test_offer_audit_is_empty_at_first_positive_and_ignores_intro(self):
        out = title_pointer(rpc("titleOfferAudit"), census_call(caller=WRAPPER + 1), rpc("titleOffer"),
                            census_call(), rpc("titleOffer"), rpc("titleOfferAudit"))
        self.assertEqual(out["returns"][:2], [None, None])
        self.assertEqual(out["returns"][2], {"id": 1, "controls": ["start", "free_play"]})
        self.assertEqual(out["returns"][3], {"polls": 0, "resamples": 0, "reoffered": 0,
                                            "first_loss": "none", "poll_blocks": {}, "pump_blocks": {}})
        self.assertEqual(out["sites"], [PUMP])

    def test_other_caller_loses_old_offer_but_next_usable_bracket_gets_new_generation(self):
        out = title_pointer(census_call(), rpc("titleOffer"), census_call(caller=WRAPPER + 1),
                            rpc("titleOffer"), rpc("armTitleAction", 1, "free_play", TITLE_HWND),
                            census_call(), rpc("titleOffer"),
                            rpc("armTitleAction", 1, "free_play", TITLE_HWND), rpc("titleOfferAudit"))
        self.assertEqual(out["returns"][1:3], [None, None])
        self.assertEqual(out["returns"][3], {"id": 2, "controls": ["start", "free_play"]})
        self.assertIsNone(out["returns"][4])
        self.assertEqual(out["returns"][5], {"polls": 2, "resamples": 1, "reoffered": 1,
                                            "first_loss": "other_wrapper", "poll_blocks": {"no_candidate": 1},
                                            "pump_blocks": {"other_wrapper": 1}})
        self.assertEqual(out["sites"], [PUMP])

    def test_audit_separates_busy_invalid_rpc_and_actual_census_loss(self):
        cases = [
            (census_call(unclosed=True), rpc("titleOffer"), "none", "pump_busy", {}),
            (census_call(edx=ROOT), rpc("titleOffer"), "wrapper_context", "no_candidate", {"wrapper_context": 1}),
            (census_call((HYP + 0x388, u32(1))), rpc("titleOffer"), "input_not_idle",
             "no_candidate", {"input_not_idle": 1}),
            (census_call((ROOT + 0x54, u32(PANEL))), rpc("titleOffer"), "component_inactive",
             "no_candidate", {"component_inactive": 1}),
            (census_call((FREE + 0x68, u32(641))), rpc("titleOffer"), "geometry_unverified",
             "no_candidate", {"geometry_unverified": 1}),
            (census_call(between=((TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))),
             rpc("titleOffer"), "generation_changed", "no_candidate", {"generation_changed": 1}),
            (None, dict(rpc("titleOffer"), rows=[(HYP + 0x388, u32(1))]), "input_not_idle", "sample_refused", {}),
        ]
        for change, poll, loss, blocked, pump_blocks in cases:
            with self.subTest(loss=loss, blocked=blocked):
                calls = [census_call(), rpc("titleOffer")] + ([change] if change is not None else [])
                out = title_pointer(*calls, poll, rpc("titleOfferAudit"), rpc("armTitleAction", 1, "free_play", TITLE_HWND))
                self.assertIsNone(out["returns"][1])
                self.assertEqual(out["returns"][2], {"polls": 1, "resamples": 0, "reoffered": 0,
                                                     "first_loss": loss, "poll_blocks": {blocked: 1},
                                                     "pump_blocks": pump_blocks})
                self.assertIsNone(out["returns"][3])
                self.assertEqual(out["sites"], [PUMP])

    def test_offer_count_saturates_without_changing_denials(self):
        out = title_pointer(census_call(), rpc("titleOffer"), census_call(caller=WRAPPER + 1),
                            *[rpc("titleOffer")] * 260, rpc("titleOfferAudit"))
        self.assertEqual(out["returns"][1:-1], [None] * 260)
        audit = out["returns"][-1]
        self.assertEqual((audit["polls"], audit["poll_blocks"]), (255, {"no_candidate": 255}))
        self.assertEqual(pointer.read_title_offer_audit(Mock(title_offer_audit=lambda: audit)), audit)

    def test_arm_refusal_diagnoses_site_without_a_retry_or_motion(self):
        cases = [
            (dict(clickRange="throw"), "click_range_exception", False),
            (dict(clickRange="missing"), "click_range_missing", False),
            (dict(clickRange="rwx"), "click_protection", False),
            (dict(clickAttach="throw"), "click_attach_exception", True),
            (dict(clickAttach="missing"), "click_attach_unavailable", True),
            (dict(clickFlush=True), "click_flush_exception", True),
        ]
        for options, reason, attempted in cases:
            with self.subTest(reason=reason):
                result = title_pointer(*title_arm(), rpc("titleArmAudit"), rpc("admitTitleDown", 1), **options)
                self.assertIsNone(result["returns"][1])
                self.assertIs(result["returns"][3], False)
                audit = result["returns"][2]
                self.assertEqual(audit["reason"], reason)
                self.assertIsNone(audit["snapshot"])
                self.assertEqual(audit["offer_audit"]["polls"], 0)
                self.assertEqual(result["sites"], [PUMP, 0x443070] if attempted else [PUMP])
                self.assertNotIn("private", json.dumps(result))

    def test_arm_refusal_separates_offer_and_native_window_gates(self):
        variants = [
            ([census_call(unclosed=True)], rpc("armTitleAction", 1, "free_play", TITLE_HWND),
             "pump_busy", None),
            ([census_call(caller=WRAPPER + 1)], rpc("armTitleAction", 1, "free_play", TITLE_HWND),
             "no_candidate", None),
            ([census_call(caller=WRAPPER + 1), census_call()],
             rpc("armTitleAction", 1, "free_play", TITLE_HWND), "generation_mismatch", None),
            ([], rpc("armTitleAction", 1, "free_play", TITLE_HWND + 1), "native_window_mismatch", None),
            ([], rpc("armTitleAction", 1, "free_play", 0), "invalid_request", None),
            ([], dict(rpc("armTitleAction", 1, "free_play", TITLE_HWND), rows=[(HYP + 0x388, u32(1))]),
             "snapshot_refused", "input_not_idle"),
        ]
        for middle, command, reason, sample in variants:
            with self.subTest(reason=reason):
                out = title_pointer(census_call(), rpc("titleOffer"), *middle, command, rpc("titleArmAudit"))
                self.assertEqual(out["sites"], [PUMP])
                self.assertIsNone(out["returns"][1])
                self.assertEqual((out["returns"][2]["reason"], out["returns"][2]["snapshot"]), (reason, sample))
                self.assertEqual(out["returns"][2]["offer_audit"]["first_loss"],
                                 "other_wrapper" if middle and middle[0]["caller"] != WRAPPER else "none")

    def test_one_future_closed_offer_replies_despite_every_busy_host_sample(self):
        canary = [rpc("titleOffer")] * 188
        out = title_pointer(
            census_call(),  # a valid historical sample cannot satisfy a new request
            rpc("awaitClosedTitleOffer", None, 1500), {"checkpoint": True},
            dict(census_call(), during=canary),
            rpc("awaitClosedTitleOffer", 1, 1500), dict(census_call(), during=canary),
            rpc("titleOfferAudit"), {"checkpoint": True},
        )
        pair = {"status": "ok", "offer": {"id": 1, "controls": ["start", "free_play"]}}
        head, waiting = out["returns"][:2]
        self.assertEqual(head, pair)
        self.assertEqual(waiting, {"pending": 1, "replies": ["pending"]})
        self.assertEqual(out["returns"][2:190], [None] * 188)
        self.assertEqual(out["returns"][190], pair)
        self.assertEqual(out["returns"][191:379], [None] * 188)
        self.assertEqual(out["returns"][379]["poll_blocks"], {"pump_busy": 188})
        self.assertEqual(out["returns"][-1]["pending"], 0)
        self.assertEqual((out["sites"], out["messages"]), ([PUMP], []))

    def test_open_prior_bracket_cannot_answer_and_pending_request_cannot_be_replaced(self):
        first, same, snap, last = title_pointer(
            dict(census_call(), during=[rpc("awaitClosedTitleOffer", None, 1500),
                                       rpc("awaitClosedTitleOffer", None, 1500)]),
            {"checkpoint": True}, census_call(), rpc("titleOfferAudit"),
        )["returns"]
        self.assertEqual(first["status"], "ok")
        self.assertEqual(same, {"status": "unavailable"})
        self.assertEqual(snap, {"pending": 1, "replies": ["pending", {"status": "unavailable"}]})
        self.assertEqual(last["polls"], 0)

    def test_bound_request_refuses_reentry_other_wrapper_and_changed_or_ineligible_sample(self):
        invalidations = [
            census_call(reenter=True), census_call(caller=WRAPPER + 1),
            census_call((ROOT + 0x54, u32(PANEL))), census_call((HYP + 0x388, u32(1))),
            census_call(between=((TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))),
        ]
        for change in invalidations:
            with self.subTest(change=change):
                out = title_pointer(census_call(), rpc("titleOffer"), rpc("awaitClosedTitleOffer", 1, 1500),
                                    change, rpc("armTitleAction", 1, "free_play", TITLE_HWND))
                self.assertEqual(out["returns"][1:], [{"status": "changed"}, None])
                self.assertEqual((out["sites"], out["messages"]), ([PUMP], []))

    def test_timeout_closes_single_pending_promise_without_carrying_a_result(self):
        out = title_pointer(census_call(), rpc("titleOffer"), rpc("awaitClosedTitleOffer", 1, 1500),
                            {"expire": True}, census_call(),
                            rpc("awaitClosedTitleOffer", 1, 1500), {"checkpoint": True}, census_call())
        self.assertEqual(out["returns"][1], {"status": "timeout"})
        self.assertEqual(out["returns"][2]["status"], "ok")
        self.assertEqual(out["returns"][3], {"pending": 1, "replies": [
            {"id": 1, "controls": ["start", "free_play"]}, {"status": "timeout"}, "pending"]})
        self.assertEqual((out["sites"], out["messages"]), ([PUMP], []))

    def test_closed_arm_waits_for_a_new_close_then_one_normal_chain(self):
        out = title_pointer(census_call(), rpc("titleOffer"),
                            dict(census_call(), during=[closed_arm(), closed_arm(),
                                 rpc("awaitClosedTitleOffer", 1, 1500),
                                 rpc("armTitleAction", 1, "free_play", TITLE_HWND)]),
                            {"checkpoint": True},
                            dict(census_call(), during=[rpc("titleOffer")] * 188),
                            rpc("admitTitleDown", 1), rpc("titleActionResult"),
                            title_hover(), rpc("admitTitleDown", 1), title_press(), rpc("admitTitleUp", 1),
                            title_release(), rpc("titleActionResult"), title_selector(), rpc("titleActionResult"))
        offer = {"id": 1, "controls": ["start", "free_play"]}
        unused = {"status": "unavailable"}
        self.assertEqual(out["returns"][:6], [offer, {"status": "armed", "id": 1, "point": [70, 151]},
                         unused, unused, None, {"pending": 1, "replies": [offer, "pending", unused, unused, None]}])
        self.assertEqual(out["returns"][6:-6], [None] * 188)
        self.assertEqual(out["returns"][-6:], [False,
            {"observed": False, "selector_ready": False, "refused": False}, True, True,
            {"observed": True, "selector_ready": False, "refused": False},
            {"observed": True, "selector_ready": True, "refused": False}])
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))

    def test_closed_arm_is_bound_to_issued_generation_and_next_valid_close(self):
        cases = [
            ([], closed_arm(), census_call(), "changed", None),  # No issued id.
            ([rpc("titleOffer")], closed_arm(gen=2), census_call(), "changed", None),
            ([rpc("titleOffer")], closed_arm(action="start"), census_call(), "unavailable", None),
            ([rpc("titleOffer")], closed_arm(hwnd=0), census_call(), "unavailable", None),
            ([rpc("titleOffer")], closed_arm(timeout=1501), census_call(), "unavailable", None),
            ([rpc("titleOffer")], closed_arm(), census_call(caller=WRAPPER + 1), "changed", None),
            ([rpc("titleOffer")], closed_arm(), census_call(edx=ROOT), "changed", None),
            ([rpc("titleOffer")], closed_arm(), census_call(reenter=True), "changed", None),
            ([rpc("titleOffer")], closed_arm(), census_call((TITLE_GLOBAL, u32(ALT_FREE))), "changed", None),
            ([rpc("titleOffer")], closed_arm(), census_call(between=((FREE + 0x25, [0]),)), "changed", None),
            ([rpc("titleOffer")], closed_arm(), census_call(between=((HYP + 0x388, u32(1)),)), "changed", None),
            ([rpc("titleOffer")], closed_arm(), census_call(between=(
                (TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))), "changed", None),
            ([rpc("titleOffer")], closed_arm(hwnd=TITLE_HWND + 1), census_call(), "refused", "native_window_mismatch"),
        ]
        for head, request, boundary, status, audit_reason in cases:
            with self.subTest(request=request, boundary=boundary):
                out = title_pointer(census_call(), *head, request, boundary, rpc("admitTitleDown", 1))
                self.assertEqual((out["sites"], out["messages"]), ([PUMP], []))
                self.assertEqual(out["returns"][-2:], [{"status": status}, False])
                if audit_reason:
                    out = title_pointer(census_call(), *head, request, boundary, rpc("titleArmAudit"))
                    self.assertEqual(out["returns"][-1]["reason"], audit_reason)

    def test_closed_arm_refuses_early_or_late_clock_and_cannot_be_replaced(self):
        for expiry, settings, sites in (
                ({"expire": True}, {}, [PUMP]), ({"advance": 1500}, {}, [PUMP]),
                ({"advance": -1}, {}, [PUMP]),
                ({"advance": 1499}, {"clickAttachMs": 1}, [PUMP, 0x443070])):
            with self.subTest(expiry=expiry, settings=settings):
                out = title_pointer(census_call(), rpc("titleOffer"), closed_arm(), expiry,
                                    census_call(), closed_arm(), rpc("armTitleAction", 1, "free_play", TITLE_HWND),
                                    rpc("admitTitleDown", 1), rpc("titleActionResult"), {"checkpoint": True},
                                    **settings)
                self.assertEqual((out["sites"], out["messages"]), (sites, []))
                self.assertEqual(out["returns"][1:6], [{"status": "timeout"}, {"status": "unavailable"}, None,
                                 False, {"observed": False, "selector_ready": False, "refused": False}])
                self.assertEqual(out["returns"][-1]["pending"], 0)

    def test_closed_arm_reports_listener_failure_or_post_install_change_not_readiness(self):
        for settings, reason, snapshot, attached in (
            ({"clickRange": "throw"}, "click_range_exception", None, False),
            ({"clickRange": "missing"}, "click_range_missing", None, False),
            ({"clickRange": "rwx"}, "click_protection", None, False),
            ({"clickAttach": "throw"}, "click_attach_exception", None, True),
            ({"clickAttach": "missing"}, "click_attach_unavailable", None, True),
            ({"clickFlush": True}, "click_flush_exception", None, True),
            ({"clickAttachRows": [(OWNER + 0x34, [1])]}, "snapshot_refused", "title_scope", True),
            ({"clickAttachRows": [(HYP + 0x14C, u32(3))]}, "native_window_mismatch", None, True),
            ({"clickAttachRows": [(TITLE + 0x68, u32(3))]}, "snapshot_refused", "component_binding", True),
        ):
            with self.subTest(reason=reason, settings=settings):
                out = title_pointer(census_call(), rpc("titleOffer"), closed_arm(), census_call(),
                                    rpc("titleArmAudit"), rpc("admitTitleDown", 1), rpc("titleActionResult"),
                                    closed_arm(), **settings)
                self.assertEqual(out["sites"], [PUMP, 0x443070] if attached else [PUMP])
                self.assertEqual(out["messages"], [])
                self.assertEqual(out["returns"][1], {"status": "refused"})
                audit = out["returns"][2]
                self.assertEqual((audit["reason"], audit["snapshot"]), (reason, snapshot))
                self.assertEqual(pointer.read_title_arm_audit(Mock(title_arm_audit=lambda: audit)), audit)
                self.assertEqual(out["returns"][3:], [False,
                    {"observed": False, "selector_ready": False, "refused": False}, {"status": "unavailable"}])
                self.assertNotIn("private", json.dumps(out))

    def test_one_closed_hover_survives_all_busy_host_samples_without_using_the_open_bracket(self):
        setup = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), title_hover()]
        old = rpc("admitTitleDown", 1, True)
        busy = dict(title_hover(), during=[old])
        previous = title_pointer(*setup, *[busy] * 70, *[title_hover()] * 260, busy)
        self.assertEqual([v["reason"] for v in previous["returns"][2:]], ["pump_busy"] * 71)
        self.assertEqual(previous["returns"][-1]["matches"], 255)

        waited = title_pointer(*setup,
            dict(title_hover(), during=[closed_hover(), closed_hover(), old]), {"checkpoint": True},
            title_hover(RANK), census_call((HYP + 0x388, u32(1))),
            {"checkpoint": True},
            dict(title_hover(), rows=(*title_hover()["rows"], (HYP + 0x388, u32(0))), during=[old]),
            rpc("titleActionResult"), rpc("admitTitleUp", 1), title_press(),
            rpc("admitTitleUp", 1), title_release(), title_selector(), rpc("titleActionResult"))
        rows = waited["returns"]
        self.assertEqual(rows[2], {"id": 1, "admitted": True, "reason": "admitted", "closes": 2, "matches": 1})
        self.assertEqual([rows[i]["pending"] for i in (5, 6)], [1, 1])
        self.assertEqual([rows[i]["replies"][2] for i in (5, 6)], ["pending", "pending"])
        self.assertTrue(all(rows[i]["reason"] == "unavailable" for i in (3, 4, 7)))
        self.assertEqual(rows[8:], [
            {"observed": False, "selector_ready": False, "refused": False},
            False, True, {"observed": True, "selector_ready": True, "refused": False}])
        self.assertEqual((waited["sites"], waited["messages"]), ([PUMP, 0x443070], []))

    def test_deferred_hover_never_admits_a_wrong_or_expired_native_sample(self):
        setup = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), title_hover()]
        altered = ((TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))
        cases = (
            (closed_hover(2), [], title_hover(), "generation_mismatch"),
            (closed_hover(timeout=1501), [], title_hover(), "unavailable"),
            (closed_hover(), [], census_call(*altered), "scope_lost"),
            (closed_hover(), [], census_call(thread=18), "scope_lost"),
            (closed_hover(), [], census_call(caller=WRAPPER + 1), "scope_lost"),
            (closed_hover(), [], dict(title_hover(), reenter=True), "scope_lost"),
            (closed_hover(), [], dict(title_hover(), rows=(*title_hover()["rows"], (HYP+0x14C, u32(7)))),
             "native_window_mismatch"),
            (closed_hover(), [], dict(title_hover(), tear={"at": HYP_GLOBAL, "n": 4,
                                              "rows": [(HYP + 0x388, u32(1))]}), "live_sample_refused"),
            (closed_hover(), [], dict(title_hover(), tear={"at": HYP_GLOBAL, "n": 4,
                           "rows": [(HYP + 0x4D8, u32(0x777000)), (PANEL + 0x2C, u32(0x777000))]}),
             "read_unavailable"),
            (closed_hover(), [{"expire": True}], title_hover(), "deadline"),
            (closed_hover(), [{"advance": -1}], title_hover(), "deadline"),
            (closed_hover(), [{"advance": 1500}], title_hover(), "deadline"),
            (closed_hover(), [{"advance": 1499}], dict(title_hover(), tear={"at": HYP_GLOBAL, "n": 4,
                                                           "rows": [], "advance": 1}), "deadline"),
        )
        for request, steps, sample, reason in cases:
            with self.subTest(reason=reason, sample=sample):
                out = title_pointer(*setup, request, *steps, sample, rpc("admitTitleUp", 1), {"checkpoint": True})
                result = out["returns"][2]
                self.assertEqual((result["admitted"], result["reason"]), (False, reason))
                self.assertIs(out["returns"][-2], False)
                self.assertEqual(out["returns"][-1]["pending"], 0)
                self.assertEqual(out["messages"], [])
        out = title_pointer(*setup, closed_hover(), {"expire": True}, title_hover(),
                            closed_hover(), rpc("admitTitleDown", 1))
        self.assertEqual((out["returns"][2]["reason"], out["returns"][3]["reason"], out["returns"][4]),
                         ("deadline", "unavailable", False))

    def test_hover_diagnostics_only_count_current_closes_after_the_first_request(self):
        observed = rpc("admitTitleDown", 1, True)
        out = title_pointer(census_call(), rpc("titleOffer"), closed_arm(), census_call(),
            title_hover(),  # A pre-diagnostic matching closure must not count.
            dict(title_hover(RANK), during=[observed]), observed,
            dict(title_hover(), during=[observed]),
            rpc("admitTitleDown", 2, True),
            dict(observed, rows=[(HYP + 0x14C, u32(TITLE_HWND + 1))]),
            dict(observed, rows=[(HYP + 0x14C, u32(TITLE_HWND)), (HYP + 0x32C, u32(71))]),
            dict(observed, rows=[(HYP + 0x32C, u32(70))]), observed)
        self.assertEqual(out["returns"][2:], [
            {"admitted": False, "reason": "pump_busy", "closes": 0, "matches": 0},
            {"admitted": False, "reason": "no_latched_hover", "closes": 1, "matches": 0},
            {"admitted": False, "reason": "pump_busy", "closes": 1, "matches": 0},
            {"admitted": False, "reason": "generation_mismatch", "closes": 0, "matches": 0},
            {"admitted": False, "reason": "native_window_mismatch", "closes": 2, "matches": 1},
            {"admitted": False, "reason": "live_sample_refused", "closes": 2, "matches": 1},
            {"admitted": True, "reason": "admitted", "closes": 2, "matches": 1},
            {"admitted": False, "reason": "not_hover_phase", "closes": 2, "matches": 1},
        ])
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))

    def test_hover_counts_saturate_under_busy_and_disallow_wrong_wrappers(self):
        observed = rpc("admitTitleDown", 1, True)
        out = title_pointer(census_call(), rpc("titleOffer"), closed_arm(), census_call(), observed,
            *[title_hover()] * 260, dict(census_call(caller=WRAPPER + 1), during=[observed]), observed)
        self.assertEqual(out["returns"][-2:], [
            {"admitted": False, "reason": "pump_busy", "closes": 255, "matches": 255},
            {"admitted": False, "reason": "not_hover_phase", "closes": 255, "matches": 255},
        ])
        self.assertEqual(out["messages"], [])

    def test_authored_capture_waits_for_fresh_flat_hold_despite_busy_polls(self):
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        old = rpc("admitTitleUp", 1, True)
        busy = dict(flat_title_press(), during=[old])
        previous = title_pointer(*head, *[busy] * 70, *[flat_title_press()] * 260, busy)["returns"][3:]
        self.assertEqual([r["reason"] for r in previous], ["pump_busy"] * 71)
        self.assertEqual((previous[-1]["closes"], previous[-1]["matches"]), (255, 0))

        # The held state from before the request and the bracket already
        # open at request time both look valid. Neither can authorize UP.
        release = title_release()
        release["between"] += ((START + 0x54, u32(0)), (FREE + 0x54, u32(0)))
        out = title_pointer(*head, flat_title_press(), dict(flat_title_press(),
            during=[closed_capture(), closed_capture(), old]), {"checkpoint": True},
            flat_title_press(), rpc("titleActionResult"), release, rpc("titleActionResult"),
            title_selector(), rpc("titleActionResult"))
        reply, duplicate, sync, stale, before, clicked, ready = out["returns"][3:]
        self.assertEqual(reply, {"id": 1, "admitted": True, "reason": "admitted", "closes": 1, "matches": 1,
                                 "sample": "matched", "loss": "none", "current": None, "shape": "flat"})
        self.assertEqual((duplicate["reason"], sync["reason"]), ("unavailable", "unavailable"))
        self.assertEqual((stale["pending"], stale["replies"][3]), (1, "pending"))
        self.assertEqual([v["observed"] for v in (before, clicked, ready)], [False, True, True])
        self.assertEqual([v["selector_ready"] for v in (before, clicked, ready)], [False, False, True])
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))

    def test_authored_capture_requires_one_complete_stable_shape_and_exact_scope(self):
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        chain = ((ROOT + 0x54, u32(PANEL)), (PANEL + 0x54, u32(MENU)), (MENU + 0x54, u32(FREE)),
                 (START + 0x54, u32(0)), (FREE + 0x54, u32(0)))
        changed = dict(flat_title_press(), tear={"at": ROOT + 0x54, "n": 2, "rows": chain})
        for frame, reason in (
                (flat_title_press((PANEL + 0x54, u32(MENU))), "capture_route_mismatch"),
                (flat_title_press(*[(p + 0x54, u32(START)) for p in (ROOT, PANEL, MENU, START, FREE)]),
                 "capture_route_mismatch"),
                (flat_title_press((ROOT + 0x54, u32(ROOT))), "capture_route_mismatch"),
                (flat_title_press((PANEL + 0x54, u32(0x777000))), "capture_route_mismatch"),
                (flat_title_press((FREE + 0x51, [0])), "pressed_flag_missing"),
                (flat_title_press((HYP + 0x32C, u32(71))), "cursor_mismatch"),
                (flat_title_press((HYP + 0x388, u32(1))), "input_not_idle"),
                (flat_title_press((FREE + 0xB4, u32(OWNER))), "button_binding"),
                (changed, "capture_shape_changed")):
            with self.subTest(reason=reason, frame=frame):
                out = title_pointer(*head, closed_capture(), frame, {"checkpoint": True}, {"expire": True},
                                    rpc("admitTitleUp", 1))
                reply, pending, fallback = out["returns"][3:]
                self.assertEqual((pending["pending"], pending["replies"][3]), (1, "pending"))
                self.assertEqual((reply["admitted"], reply["reason"], reply["shape"], reply["sample"],
                                  reply["closes"], reply["matches"]), (False, "deadline", None, reason, 1, 0))
                self.assertIs(fallback, False)
        for frame in (dict(flat_title_press(), thread=18), dict(flat_title_press(), reenter=True),
                      flat_title_press((HYP + 0x14C, u32(TITLE_HWND + 1)))):
            reply = title_pointer(*head, closed_capture(), frame)["returns"][-1]
            self.assertEqual((reply["admitted"], reply["reason"], reply["closes"], reply["shape"]),
                             (False, "scope_lost", 0, None))
        for steps in (({"advance": 1500}, flat_title_press()),
                      ({"advance": -1}, flat_title_press()),
                      ({"advance": 1499}, dict(flat_title_press(),
                           tear={"at": FREE + 0x51, "n": 2, "rows": [], "advance": 1})),
                      (dict(flat_title_press(), caller=WRAPPER+1), {"expire": True})):
            reply = title_pointer(*head, closed_capture(), *steps)["returns"][-1]
            self.assertEqual((reply["admitted"], reply["reason"], reply["shape"]), (False, "deadline", None))

    def test_flat_capture_never_changes_legacy_or_borrows_another_release_shape(self):
        direct = [*title_arm(), title_hover(), rpc("admitTitleDown", 1), flat_title_press()]
        self.assertIs(title_pointer(*direct, rpc("admitTitleUp", 1))["returns"][-1], False)
        self.assertFalse(title_pointer(*direct, closed_capture())["returns"][-1]["admitted"])
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        for held, shape in ((title_press(), "chain"), (flat_title_press(), "flat")):
            out = title_pointer(*head, closed_capture(), held)
            self.assertEqual((out["returns"][-1]["admitted"], out["returns"][-1]["shape"]), (True, shape))

        # The new positive held witness alone cannot verify the native
        # queued release, callback receiver/closure, or selector readiness.
        flat = [*head, closed_capture(), flat_title_press()]
        chain = ((ROOT + 0x54, u32(PANEL)), (PANEL + 0x54, u32(MENU)), (MENU + 0x54, u32(FREE)),
                 (START + 0x54, u32(0)), (FREE + 0x54, u32(0)))
        changed = title_release()
        changed["rows"] += chain
        torn_queue = dict(title_release(), tear={"at": ROOT + 0x54, "n": 2, "rows": [(RELEASE, [3])]})
        for release in (changed, torn_queue, title_release(kind=1), title_release(y=152), title_release(count=2),
                        title_release(receiver=ROOT), title_release(click=2), title_release(click=0),
                        title_release(unclosed=True)):
            state = title_pointer(*flat, release, title_selector(), rpc("titleActionResult"))["returns"][-1]
            self.assertFalse(state["observed"])
            self.assertFalse(state["selector_ready"])

    def test_authored_release_audit_distinguishes_no_sample_idle_and_open_queue(self):
        result = rpc("titleActionResult")
        out = title_pointer(*authored_flat_title(), result, census_call(caller=WRAPPER + 1), result,
            *[census_call()] * 260, dict(title_release(), during=[result]), result,
            title_selector(), result)
        rows = out["returns"][4:]
        parsed = []
        for row in rows:
            parsed.append(pointer._native_result(row, 1, parsed[-1] if parsed else None))
        self.assertEqual([(r["release"], r["callback"], r["selector"], r["empty_closes"]) for r in parsed], [
            ("waiting", "none", "not_attempted", 0), ("waiting", "none", "not_attempted", 0),
            ("entry_verified", "none", "not_attempted", 255), ("observed", "returned", "waiting", 255),
            ("observed", "returned", "ready", 255)])
        self.assertEqual([row["observed"] for row in rows], [False, False, False, True, True])
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))

    def test_authored_release_audit_classifies_exact_first_refusal_without_loosening(self):
        result = rpc("titleActionResult")
        base = title_release(click=0)
        chain = ((ROOT + 0x54, u32(PANEL)), (PANEL + 0x54, u32(MENU)), (MENU + 0x54, u32(FREE)),
                 (START + 0x54, u32(0)), (FREE + 0x54, u32(0)))
        cases = (
            (title_release(count=2, click=0), "queue_count", "none"),
            (with_rows(base, (HYP + 0x360, u32(1))), "queue_slot", "none"),
            (title_release(kind=1, click=0), "queue_type", "none"),
            (title_release(y=152, click=0), "queue_point", "none"),
            (dict(base, tear={"at": ROOT + 0x54, "n": 2, "rows": [(RELEASE, [3])]}),
             "queue_changed", "none"),
            (with_rows(base, *chain), "held_capture_shape_changed", "none"),
            (with_rows(base, (ROOT + 0x54, u32(START))), "held_capture_route_mismatch", "none"),
            (with_rows(base, (FREE + 0x51, [0])), "held_pressed_flag_missing", "none"),
            (with_rows(base, (HYP + 0x32C, u32(71))), "held_cursor_mismatch", "none"),
            (with_rows(base, (HYP + 0x14C, u32(1))), "native_window_mismatch", "none"),
            (dict(base, thread=18), "worker_scope", "none"),
            (title_release(receiver=ROOT), "callback_receiver", "none"),
            (dict(title_release(), click=[dict(receiver=TITLE, thread=18)]), "callback_scope", "none"),
            (title_release(click=2), "callback_duplicate", "returned"),
            (base, "callback_missing", "none"),
            (title_release(unclosed=True), "callback_unclosed", "entered"),
            (dict(title_release(), between=[(HYP + 0x388, u32(1))]), "queue_undrained", "returned"),
            (dict(title_release(), between=[(HYP + 0x388, u32(0)), (HYP + 0x14C, u32(1))]),
             "close_scope", "returned"),
            (dict(title_release(), reenter=True), "reentrant_pump", "returned"),
            (dict(title_release(), caller=WRAPPER + 1), "callback_outside", "outside_unbound"),
            (title_release(count=0, unclosed=True), "callback_outside", "outside_scoped"),
        )
        for frame, reason, callback in cases:
            with self.subTest(reason=reason, callback=callback):
                out = title_pointer(*authored_flat_title(), frame, result, title_selector(), result)
                first, after = out["returns"][-2:]
                self.assertEqual(first, after)
                self.assertEqual((after["observed"], after["selector_ready"], after["refused"]), (False, False, True))
                self.assertEqual(pointer._native_result(after, 1),
                    {"release": reason, "callback": callback, "selector": "not_attempted",
                     "close_pending": False, "empty_closes": int(frame == title_release(count=0, unclosed=True))})
                self.assertEqual(out["messages"], [])
        # An open native wrapper is not accepted merely because the code
        # site entered and returned. Also don't read an invented closure.
        row = title_pointer(*authored_flat_title(), dict(title_release(), unclosed=True), result)["returns"][-1]
        self.assertEqual(pointer._native_result(row, 1),
                         {"release": "entry_verified", "callback": "returned", "selector": "not_attempted",
                          "close_pending": False, "empty_closes": 0})
        self.assertFalse(row["observed"])

    def test_refused_release_keeps_same_wrapper_callback_as_nonadmitting_diagnostic(self):
        result = rpc("titleActionResult")
        for options, seen in (({}, "outside_scoped"), ({"receiver": ROOT}, "outside_receiver"),
                              ({"click": 0}, "none")):
            with self.subTest(seen=seen):
                wrong = dict(title_release(kind=1, **options), during=[result])
                out = title_pointer(*authored_flat_title(), wrong, result, title_release(), title_selector(), result)
                opened, closed, later = out["returns"][-3:]
                self.assertEqual(pointer._native_result(opened, 1),
                                 {"release": "queue_type", "callback": "none", "selector": "not_attempted",
                                  "close_pending": True, "empty_closes": 0})
                self.assertEqual(pointer._native_result(closed, 1, pointer._native_result(opened, 1)),
                    {**pointer._native_result(opened, 1), "callback": seen, "close_pending": False})
                self.assertEqual(closed, later)
                self.assertFalse(closed["observed"])

    def test_release_callback_revalidates_current_title_and_button_binding(self):
        result = rpc("titleActionResult")
        swaps = (
            ("different Title instance", ((TITLE_GLOBAL, u32(ROOT)),)),
            ("same Title memory but wrong type", ((TITLE, u32(0x5C9D20)),)),
            ("equivalent-looking replacement button",
             ((TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))),
            ("button no longer belongs to the current menu", ((FREE + 0x2C, u32(PANEL)),)),
            ("changed method", ((FREE + 0xB0, u32(0x442EA8)),)),
            ("changed method receiver", ((FREE + 0xB4, u32(OWNER)),)),
        )
        for name, change in swaps:
            for count in (0, 1):
                with self.subTest(change=name, queued_at_entry=bool(count)):
                    release = title_release(count=count)
                    # Pump-entry memory is healthy: only the live receiver
                    # mapping at the real callback has changed.
                    release["click"][0]["before"] = change
                    row = title_pointer(*authored_flat_title(), release, title_selector(), result)["returns"][-1]
                    parsed = pointer._native_result(row, 1)
                    self.assertEqual((row["observed"], row["selector_ready"], row["refused"]),
                                     (False, False, True), parsed)
                    self.assertNotIn("native_only", parsed)
                    self.assertEqual((parsed["release"], parsed["callback"]),
                                     ("callback_receiver", "none") if count else
                                     ("callback_outside", "outside_receiver"))

        # Normal native dispatch can clear capture and the down flag before
        # calling OnClick. These must not be re-required at callback entry.
        release = title_release()
        release["click"][0]["before"] = (*release["between"], (START + 0x54, u32(0)), (FREE + 0x54, u32(0)))
        row = title_pointer(*authored_flat_title(), release, title_selector(), result)["returns"][-1]
        self.assertEqual((row["observed"], row["selector_ready"], row["refused"]), (True, True, False))

    def test_empty_entry_callback_and_later_selector_are_native_qa_only(self):
        result = rpc("titleActionResult")
        release = dict(title_release(count=0), afterClick=[result])
        same = title_selector()
        # An aperture appearing inside the first wrapper does not count:
        # only the next distinct, matching closed selector pump can seal it.
        release["between"] += same["rows"]
        out = title_pointer(*authored_flat_title(), release, result,
                            dict(same, during=[result]), result)
        opened, closed, entering, ready = out["returns"][-4:]
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))
        self.assertTrue(all((r["observed"], r["selector_ready"], r["refused"]) == (False, False, True)
                            for r in (opened, closed, entering, ready)))
        parsed = []
        for row in (opened, closed, entering, ready):
            parsed.append(pointer._native_result(row, 1, parsed[-1] if parsed else None))
        strict = {"release": "callback_outside", "callback": "outside_scoped", "selector": "not_attempted",
                  "close_pending": False, "empty_closes": 1}
        only = {"callback": "same_empty_pump_returned", "selector": "pending", "host_attributed": False}
        self.assertEqual(parsed, [{**strict, "close_pending": True, "empty_closes": 0},
            {**strict, "native_only": only}, {**strict, "native_only": only},
            {**strict, "native_only": {**only, "selector": "ready"}}])

    def test_retained_selector_observes_two_new_closed_pumps_without_changing_action_receipt(self):
        result = rpc("titleActionResult")
        request = rpc("awaitClosedTitleSelector", 1, 1500)
        for count in (0, 1):
            with self.subTest(count=count):
                out = title_pointer(*authored_flat_title(), title_release(count=count), title_selector(),
                    result, request, {"checkpoint": True}, title_selector(),
                    request, {"checkpoint": True}, title_selector(), result)
                before, first, pending1, second, pending2, after = out["returns"][-6:]
                self.assertEqual(first, {"status": "ready", "id": 1})
                self.assertEqual(second, first)
                self.assertEqual(pending1["pending"], 1)
                self.assertEqual(pending2["pending"], 1)
                self.assertEqual(before, after)
                self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))
        # A request inside an already-open eligible pump cannot consume its close.
        out = title_pointer(*authored_flat_title(), title_release(count=0), title_selector(),
            dict(title_selector(), during=[request]), {"checkpoint": True}, title_selector())
        reply, checkpoint = out["returns"][-2:]
        self.assertEqual(reply, {"status": "ready", "id": 1})
        self.assertEqual((checkpoint["pending"], checkpoint["replies"][-1]), (1, "pending"))

    def test_retained_play_uses_actual_selector_probe_and_one_fresh_hover(self):
        request = rpc("awaitClosedTitlePlay", 1, 1500)
        arm = rpc("armSelectorHover", 67, 63)
        poll = rpc("latestTarget")
        out = title_pointer(*authored_flat_title(), title_release(count=0), title_selector(),
                            request, {"checkpoint": True}, natural_selector(), arm,
                            natural_selector(hovered=True), poll, poll, request, retainedNatural=True)
        offer, pending, armed, hovered, spent, again = out["returns"][-6:]
        self.assertEqual(offer, {"status": "ready", "id": 1, "selection": "SR01", "worker": 17,
            "window": TITLE_HWND, "target": {"observation": 1, "surface": "free_play_selector",
                                             "point": [67, 63], "hovered": False}})
        self.assertEqual(pending["replies"][-1], "pending")
        self.assertIs(armed, True)
        self.assertEqual(hovered, {"observation": 2, "surface": "free_play_selector",
                                   "point": [67, 63], "hovered": True})
        self.assertIsNone(spent)
        self.assertEqual(again, {"status": "unavailable"})
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))

    def test_retained_play_refuses_wrong_chart_disabled_changed_and_stale_scope(self):
        request = rpc("awaitClosedTitlePlay", 1, 1500)
        for bound in (natural_selector((CHART_TAG, list(b"SR02"))),
                      natural_selector((CHART_LIST + 0x10, u32(2))),
                      natural_selector((PLAY + 0x148, [0])),
                      natural_selector((0x5FD121, [1])),
                      dict(natural_selector(), between=[(CHART_TAG, list(b"SR02"))]),
                      dict(natural_selector(), between=[(HYP + 0x14C, u32(TITLE_HWND+1))])):
            with self.subTest(bound=bound):
                out = title_pointer(*authored_flat_title(), title_release(count=0), title_selector(),
                    request, bound, rpc("armSelectorHover", 67, 63), retainedNatural=True)
                self.assertNotEqual(out["returns"][-2].get("status"), "ready")
                self.assertIs(out["returns"][-1], False)
        out = title_pointer(*authored_flat_title(), title_release(count=0), title_selector(),
            request, natural_selector(), rpc("armSelectorHover", 67, 63),
            natural_selector((CHART_TAG, list(b"SR02")), hovered=True),
            natural_selector(hovered=True), rpc("latestTarget"), retainedNatural=True)
        self.assertIsNone(out["returns"][-1])  # Same pointer geometry cannot revive a retired Play offer.

    def test_retained_selector_refuses_unready_wrong_binding_and_scope_loss(self):
        request = rpc("awaitClosedTitleSelector", 1, 1500)
        out = title_pointer(*authored_flat_title(), request, title_release(count=0), request,
            title_selector(), rpc("awaitClosedTitleSelector", 2, 1500))
        self.assertEqual(out["returns"][-3:], [{"status": "unavailable"}]*3)
        # Actual changed owner/window and a changed same-pump binding retire
        # the separate semantic proof, not the historical native-only result.
        for changed in (dict(title_selector(), thread=18),
                        dict(title_selector(), between=[(HYP + 0x14C, u32(1))]),
                        dict(title_selector(), reenter=True)):
            with self.subTest(changed=changed):
                out = title_pointer(*authored_flat_title(), title_release(count=0), title_selector(),
                    request, changed, request, rpc("titleActionResult"))
                self.assertEqual(out["returns"][-3:-1], [{"status": "changed"}, {"status": "unavailable"}])
                self.assertFalse(out["returns"][-1]["observed"])

    def test_empty_entry_callback_does_not_credit_unclosed_wrong_or_ambiguous_scope(self):
        result, release = rpc("titleActionResult"), title_release(count=0)
        for step in (
                dict(release, unclosed=True), title_release(count=0, unclosed=True), title_release(count=0, click=0),
                title_release(count=0, click=2), title_release(count=0, receiver=OWNER),
                dict(release, thread=18), dict(release, caller=WRAPPER+1), dict(release, reenter=True),
                dict(release, click=[dict(receiver=TITLE, thread=18)]),
                dict(release, click=[dict(receiver=TITLE, thread=17, before=[(TITLE_GLOBAL, u32(ROOT))])]),
                dict(release, click=[dict(receiver=TITLE, thread=17, between=[(HYP + 0x14C, u32(1))])]),
                dict(release, between=[(HYP + 0x14C, u32(1))]),
                dict(release, between=[(OWNER_GLOBAL, u32(ROOT))]),
                dict(release, closeThread=18),
                dict(release, between=[(HYP + 0x388, u32(1))]),
                with_rows(release, (FREE + 0x51, [0])),
                with_rows(release, (ROOT + 0x54, u32(PANEL))),
                dict(release, tear={"at": FREE + 0x51, "n": 2, "rows": [(HYP + 0x388, u32(1))]}),
                title_release(kind=1), title_release(),
        ):
            with self.subTest(step=step):
                raw = title_pointer(*authored_flat_title(), step, result, title_selector(), result)["returns"][-2:]
                for row in raw:
                    self.assertNotIn("native_only", row["audit"])

    def test_empty_close_and_same_clock_callback_in_another_wrapper_do_not_combine(self):
        result = rpc("titleActionResult")
        # The fake clock never advances here. Bracket identity, not a shared
        # tick, decides whether this callback belongs to the empty entry.
        rows = title_pointer(*authored_flat_title(), title_release(count=0, click=0),
            dict(title_release(count=0), caller=WRAPPER+1), title_selector(), result)["returns"]
        parsed = pointer._native_result(rows[-1], 1)
        self.assertEqual((parsed["empty_closes"], parsed["callback"]), (1, "outside_unbound"))
        self.assertNotIn("native_only", parsed)

    def test_legacy_title_path_never_changes_to_native_only_on_empty_queue(self):
        legacy = [*title_arm(), title_hover(), rpc("admitTitleDown", 1),
                  title_press(), rpc("admitTitleUp", 1)]
        out = title_pointer(*legacy, title_release(count=0), title_selector(), rpc("titleActionResult"))
        self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))
        self.assertEqual(out["returns"][-1], {"observed": False, "selector_ready": False, "refused": True})

    def test_native_only_selector_requires_one_matching_later_closed_binding(self):
        result, same = rpc("titleActionResult"), title_selector()
        for step, wants in (
                (dict(same, unclosed=True), "pending"),
                (dict(same, caller=WRAPPER+1), "pending"),
                (title_selector(0x44924C), "pending"),
                (with_rows(same, (SEL_PANEL + 0x24, [1, 0, 1])), "pending"),
                (with_rows(same, (ROOT_MEMBERS, u32(PANEL))), "pending"),
                (dict(same, thread=18), "unverified"),
                (dict(same, closeThread=18), "unverified"),
                (dict(same, reenter=True), "unverified"),
                (dict(same, click=title_release()["click"]), "unverified"),
                (dict(same, between=[(HYP + 0x388, u32(1))]), "unverified"),
                (dict(same, between=[(SEL_PANEL + 0x10C, u32(TITLE))]), "unverified"),
                (dict(same, between=[(ROOT + 0x34, u32(ROOT_MEMBERS+4)),
                    (ROOT + 0x38, u32(ROOT_MEMBERS+8)), (ROOT_MEMBERS+4, u32(SEL_PANEL))]), "unverified"),
        ):
            with self.subTest(step=step):
                tail = (same, result) if wants == "unverified" else ()
                out = title_pointer(*authored_flat_title(), title_release(count=0), step, result, *tail)
                row = out["returns"][-1]
                self.assertEqual(pointer._native_result(row, 1)["native_only"]["selector"], wants)
                self.assertFalse(row["selector_ready"])

    def test_release_diagnostics_never_replace_pre_admission_press_loss(self):
        out = title_pointer(*authored_flat_title()[:-1], title_release(count=0))
        held = out["returns"][-1]
        self.assertEqual((held["reason"], held["loss"], held["shape"]),
                         ("scope_lost", "scope_or_read_refused", None))
        untouched = title_pointer(*authored_flat_title()[:-2], title_release(count=0), rpc("titleActionResult"))
        self.assertEqual(untouched["returns"][-1], {"observed": False, "selector_ready": False, "refused": True})

    def test_authored_selector_receipt_requires_fresh_entry_and_matching_close(self):
        result = rpc("titleActionResult")
        same = title_selector()
        failed_close = dict(same, between=[(SEL_PANEL + 0x10C, u32(TITLE))])
        changed_close = dict(same, between=[(ROOT + 0x34, u32(ROOT_MEMBERS + 4)),
                                           (ROOT + 0x38, u32(ROOT_MEMBERS + 8)),
                                           (ROOT_MEMBERS + 4, u32(SEL_PANEL))])
        out = title_pointer(*authored_flat_title(), title_release(), result, title_selector(0x44924C), result,
                            failed_close, result, changed_close, result,
                            with_rows(same, (ROOT + 0x34, u32(ROOT_MEMBERS))), result)
        rows = out["returns"][4:]
        self.assertEqual([pointer._native_result(row, 1)["selector"] for row in rows],
                         ["waiting", "entry_panel_binding", "close_panel_binding", "close_binding_changed", "ready"])
        self.assertEqual([row["selector_ready"] for row in rows], [False, False, False, False, True])
        self.assertTrue(all(row["observed"] and not row["refused"] for row in rows))

    def test_capture_audit_matches_legacy_reads_and_distinguishes_held_failures(self):
        def exercise(audit):
            admit = rpc("admitTitleUp", 1, True) if audit else rpc("admitTitleUp", 1)
            cells = dict(title_press(), between=(*title_press()["between"], (FREE + 0x51, [0])))
            return title_pointer(census_call(), rpc("titleOffer"), closed_arm(), census_call(),
                title_hover(), rpc("admitTitleDown", 1),
                title_press(),  # matching but pre-audit/potentially pre-UP-RPC; must not count
                dict(title_press(RANK), during=[admit]), admit,
                cells, admit, title_press(),
                dict(admit, rows=[(HYP + 0x388, u32(1))]),
                dict(admit, rows=[(HYP + 0x388, u32(0)), (HYP + 0x14C, u32(TITLE_HWND + 1))]),
                dict(admit, rows=[(HYP + 0x14C, u32(TITLE_HWND)), (FREE + 0x51, [0])]),
                dict(admit, rows=[(FREE + 0x51, [1])]),
                title_release(), title_selector(), rpc("titleActionResult"), traceReads=True)

        observed, plain = exercise(True), exercise(False)

        def expected(reason, closes=0, matches=0, sample="none", current=None):
            return {"admitted": reason == "admitted", "reason": reason, "closes": closes,
                    "matches": matches, "sample": sample, "loss": "none", "current": current}

        self.assertEqual(observed["returns"][3:-1], [
            expected("pump_busy"),
            expected("no_latched_capture", 1, sample="capture_route_mismatch"),
            expected("no_latched_capture", 2, sample="pressed_flag_missing"),
            expected("queue_not_idle", 3, 1, "matched"),
            expected("native_window_mismatch", 3, 1, "matched"),
            expected("live_sample_refused", 3, 1, "matched", "pressed_flag_missing"),
            expected("admitted", 3, 1, "matched"),
        ])
        self.assertEqual(observed["returns"][-1], {"observed": True, "selector_ready": True, "refused": False})
        normalized = [*observed["returns"][:3], *(r["admitted"] for r in observed["returns"][3:-1]),
                      observed["returns"][-1]]
        self.assertEqual({**observed, "returns": normalized}, plain)

    def test_authored_capture_detail_distinguishes_shape_and_independent_pressed_bit(self):
        common = [census_call(), rpc("titleOffer"), closed_arm(), census_call(),
                  closed_hover(), title_hover()]
        probe = rpc("admitTitleUp", 1, True)
        for sample, expected in (
                (census_call((FREE + 0x51, [0])), ("root", "empty", "all_empty", False, ["empty"] * 5)),
                (census_call((FREE + 0x51, [1]), (PANEL + 0x54, u32(MENU)), (MENU + 0x54, u32(FREE))),
                 ("root", "empty", "partial", True, ["empty", "menu", "free_play", "empty", "empty"])),
                (census_call((FREE + 0x51, [0]), (ROOT + 0x54, u32(RANK))),
                 ("root", "other", "other_link", False, ["unidentified"] + ["empty"] * 4)),
                (census_call((FREE + 0x51, [0]), (ROOT + 0x54, u32(PANEL))),
                 ("panel", "empty", "partial", False, ["panel"] + ["empty"] * 4)),
                (census_call((FREE + 0x51, [1]), (ROOT + 0x54, u32(PANEL)), (PANEL + 0x54, u32(MENU))),
                 ("menu", "empty", "partial", True, ["panel", "menu"] + ["empty"] * 3)),
                (census_call((FREE + 0x51, [1]), (ROOT + 0x54, u32(PANEL)), (PANEL + 0x54, u32(MENU)),
                             (MENU + 0x54, u32(FREE)), (START + 0x54, u32(RANK))),
                 ("start", "other", "other_link", True, ["panel", "menu", "free_play", "unidentified", "empty"])),
        ):
            with self.subTest(expected=expected):
                out = title_pointer(*common, probe, sample, sample, probe, rpc("titleActionResult"))
                result = out["returns"][-2]
                self.assertFalse(result["admitted"])
                # Even a previously observed pressed bit does not latch held.
                self.assertEqual((result["sample"], result["closes"], result["matches"]),
                                 ("capture_route_mismatch", 2, 0))
                keys = ("link", "mismatch", "layout", "pressed", "targets")
                self.assertEqual(result["route"], {"status": "consistent", "attempts": 2, "cursor": "target",
                                                   **dict(zip(keys, expected))})
                self.assertEqual(out["returns"][-1], {"observed": False, "selector_ready": False, "refused": False})
                self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))

    def test_capture_role_equality_distinguishes_flattened_intermediate_and_competing_shapes(self):
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        probe = rpc("admitTitleUp", 1, True)
        arbitrary = 0x777000
        for target, role in ((FREE, "free_play"), (MENU, "menu"), (START, "start"),
                             (ROOT, "root"), (arbitrary, "unidentified")):
            with self.subTest(role=role):
                sample = census_call((ROOT + 0x54, u32(target)), (FREE + 0x51, [1]))
                out = title_pointer(*head, probe, sample, sample, probe, rpc("titleActionResult"), traceReads=True)
                held, result = out["returns"][-2:]
                self.assertEqual(held["route"], {"status": "consistent", "attempts": 2,
                    "link": "root", "mismatch": "other", "layout": "other_link", "pressed": True,
                    "targets": [role] + ["empty"] * 4, "cursor": "target"})
                self.assertFalse(held["admitted"])
                self.assertEqual(held["matches"], 0)
                self.assertFalse(result["observed"])
                self.assertEqual((out["sites"], out["messages"]), ([PUMP, 0x443070], []))
                self.assertFalse(any(arbitrary <= at < arbitrary + 0x180 for at, _ in out["reads"]))

    def test_capture_roles_cannot_drift_and_cursor_corroboration_degrades_separately(self):
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        probe = rpc("admitTitleUp", 1, True)
        leaf = census_call((ROOT + 0x54, u32(FREE)), (FREE + 0x51, [1]))
        other = census_call((ROOT + 0x54, u32(MENU)), (FREE + 0x51, [1]))
        out = title_pointer(*head, probe, leaf, probe, other, probe)
        self.assertEqual(out["returns"][-2]["route"]["targets"][0], "free_play")
        self.assertEqual(out["returns"][-1]["route"], {"status": "ambiguous", "attempts": 2})
        away = census_call((HYP + 0x32C, u32(71)), *(leaf["rows"]))
        tear = dict(leaf, tear={"at": HYP + 0x32C, "n": 2, "rows": [(HYP + 0x32C, u32(71))]})
        for events, exact in (([away], "elsewhere"), ([leaf, away], "unverified"), ([tear], "unverified")):
            with self.subTest(exact=exact):
                out = title_pointer(*head, probe, *events, probe)
                result = out["returns"][-1]
                self.assertEqual((result["route"]["status"], result["route"]["targets"][0],
                                  result["route"]["cursor"], result["admitted"], result["matches"]),
                                 ("consistent", "free_play", exact, False, 0))

    def test_capture_detail_excludes_prior_open_bracket_and_drops_torn_or_foreign_reads(self):
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        probe = rpc("admitTitleUp", 1, True)
        early = dict(census_call((FREE + 0x51, [1])), during=[probe])
        stable = census_call((FREE + 0x51, [0]))
        out = title_pointer(*head, early, probe, stable, probe)
        self.assertNotIn("route", out["returns"][-2])
        self.assertEqual(out["returns"][-1]["route"]["pressed"], False)
        invalid = (
            census_call((FREE + 0xB4, u32(OWNER)), (FREE + 0x51, [1])),
            census_call((ROOT + 0x54, u32(RANK)), (FREE + 0x51, [1]),
                        tear={"at": ROOT + 0x54, "n": 3, "rows": [(ROOT + 0x54, u32(START))]}),
            census_call((FREE + 0x51, [2])),
            census_call(),  # no readable independent pressed byte
        )
        for bad in invalid:
            with self.subTest(bad=bad):
                out = title_pointer(*head, probe, bad, probe)
                got = out["returns"][-1]
                self.assertEqual(got["route"], {"status": "unverified", "attempts": 1})
                self.assertEqual((got["reason"], got["sample"], got["admitted"]),
                                 ("no_latched_capture", "capture_route_mismatch", False))

    def test_capture_detail_retains_only_agreement_and_has_nine_bounded_samples(self):
        head = [census_call(), rpc("titleOffer"), closed_arm(), census_call(), closed_hover(), title_hover()]
        probe = rpc("admitTitleUp", 1, True)
        empty = census_call((FREE + 0x51, [0]))
        changed = census_call((FREE + 0x51, [1]), (PANEL + 0x54, u32(MENU)))
        mixed = title_pointer(*head, probe, empty, probe, changed, *[empty] * 5, probe)["returns"]
        self.assertEqual(mixed[-2]["route"]["status"], "consistent")
        self.assertEqual(mixed[-1]["route"], {"status": "ambiguous", "attempts": 2})
        self.assertEqual((mixed[-1]["closes"], mixed[-1]["matches"], mixed[-1]["admitted"]), (7, 0, False))
        long = title_pointer(*head, probe, *[empty] * 260, probe)["returns"][-1]
        self.assertEqual((long["closes"], long["matches"], long["route"]["attempts"]), (255, 0, 9))
        self.assertEqual(long["route"]["status"], "consistent")

    def test_capture_audit_keeps_press_loss_and_never_latches_from_bad_scope(self):
        initial = [census_call(), rpc("titleOffer"), closed_arm(), census_call(),
                   title_hover(), rpc("admitTitleDown", 1)]
        probe = rpc("admitTitleUp", 1, True)
        for failure, loss in (
                (census_call(thread=18), "worker_scope"),
                (census_call((HYP + 0x14C, u32(TITLE_HWND+1))), "native_window_mismatch"),
                (census_call(reenter=True), "reentrant_pump"),
                (census_call((HYP + 0x4D8, u32(0x777000)), (PANEL + 0x2C, u32(0x777000))),
                 "scope_or_read_refused")):
            with self.subTest(loss=loss):
                out = title_pointer(*initial, failure, probe)
                self.assertEqual(out["returns"][-1],
                    {"admitted": False, "reason": "not_press_phase", "closes": 0, "matches": 0,
                     "sample": "none", "loss": loss, "current": None})
        out = title_pointer(*initial, probe, *[title_press()] * 260,
                            dict(census_call(), during=[probe]), probe)
        self.assertEqual(out["returns"][-2]["reason"], "pump_busy")
        self.assertEqual((out["returns"][-2]["closes"], out["returns"][-2]["matches"]), (255, 255))
        self.assertTrue(out["returns"][-1]["admitted"])

    def test_normal_native_chain_then_independent_selector(self):
        sequence = [*title_arm(), rpc("admitTitleDown", 1), title_hover(), rpc("admitTitleDown", 1),
                    rpc("admitTitleDown", 1), rpc("admitTitleUp", 1), title_press(),
                    rpc("admitTitleUp", 1), rpc("admitTitleUp", 1)]
        out = title_pointer(*sequence, title_release(), rpc("titleActionResult"),
                            title_selector(), rpc("titleActionResult"))
        self.assertEqual(out["sites"], [PUMP, 0x443070])
        self.assertEqual(out["messages"], [])
        self.assertEqual(out["returns"], [{"id": 1, "controls": ["start", "free_play"]}, [70, 151],
                                          False, True, False, False, True, False,
                                          {"observed": True, "selector_ready": False, "refused": False},
                                          {"observed": True, "selector_ready": True, "refused": False}])

    def test_unoffered_wrong_generation_or_window_cannot_arm(self):
        for changes in (
            [*title_arm("start")],
            [census_call(), rpc("armTitleAction", 1, "free_play", TITLE_HWND)],
            [census_call(), rpc("titleOffer"), rpc("armTitleAction", 1, "free_play", TITLE_HWND + 1)],
            [census_call(), rpc("titleOffer"), census_call((TITLE + 0x68, u32(ALT_FREE)),
                                                         (MENU_MEMBERS + 4, u32(ALT_FREE))),
             rpc("armTitleAction", 1, "free_play", TITLE_HWND)],
        ):
            with self.subTest(changes=changes):
                out = title_pointer(*changes)
                self.assertEqual(out["sites"], [PUMP])
                self.assertIsNone(out["returns"][-1])
        self.assertFalse(title_pointer(passive=True)["ready"])

    def test_wrong_hit_or_native_capture_never_admits_corresponding_edge(self):
        for transient in (title_hover(RANK), census_call(edx=ROOT), census_call(caller=WRAPPER + 1)):
            with self.subTest(transient=transient):
                self.assertIs(title_pointer(*title_arm(), transient, rpc("admitTitleDown", 1))["returns"][-1], False)
        out = title_pointer(*title_arm(), title_hover(), rpc("admitTitleDown", 1),
                            title_press(RANK), rpc("admitTitleUp", 1))
        self.assertIs(out["returns"][-1], False)

    def test_no_release_credit_from_wrong_slot_receiver_or_duplicate_callbacks(self):
        body = [*title_arm(), title_hover(), rpc("admitTitleDown", 1), title_press(), rpc("admitTitleUp", 1)]
        for release in (title_release(kind=1), title_release(y=152), title_release(count=2),
                        title_release(receiver=ROOT), title_release(click=2), title_release(click=0),
                        title_release(unclosed=True)):
            with self.subTest(release=release):
                state = title_pointer(*body, release, title_selector(), rpc("titleActionResult"))["returns"][-1]
                self.assertFalse(state["observed"])
                self.assertFalse(state["selector_ready"])
        state = title_pointer(*body, title_release(), title_selector(handler=0x44924C),
                              rpc("titleActionResult"))["returns"][-1]
        self.assertTrue(state["observed"])
        self.assertFalse(state["selector_ready"])


class HyTitleActionHostTests(unittest.TestCase):
    def test_retained_selector_host_accepts_only_current_bounded_reply_once(self):
        for reply, elapsed in (({"status":"ready","id":7}, .1),
                               ({"status":"ready","id":7}, 1.5),
                               ({"status":"ready","id":8}, .1),
                               ({"status":"ready","id":True}, .1),
                               ({"status":"ready","id":7,"raw":123}, .1),
                               ({"status":"timeout"}, .1)):
            with self.subTest(reply=reply,elapsed=elapsed):
                waiter = Mock()
                waiter.request_selector.return_value = reply
                clock = Mock(side_effect=[0,elapsed])
                api = Mock()
                self.assertIs(pointer.wait_closed_title_selector(api,7,lambda:True,
                    waiter=waiter, now=clock), reply=={"status":"ready","id":7} and elapsed<1.5)
                waiter.request_selector.assert_called_once_with(api,7,1.5)
        waiter=Mock()
        self.assertIs(pointer.wait_closed_title_selector(Mock(),7,lambda:False,waiter=waiter),False)
        waiter.request_selector.assert_not_called()

    def test_authored_native_result_rejects_raw_stale_and_contradictory_replies(self):
        good = {"observed": False, "selector_ready": False, "refused": True, "audit": {
            "id": 7, "release": "queue_type", "callback": "outside_scoped", "selector": "not_attempted",
            "empty_closes": 2, "close_pending": False}}
        parsed = pointer._native_result(good, 7)
        self.assertEqual(set(parsed), {"release", "callback", "selector", "empty_closes", "close_pending"})
        self.assertEqual(pointer._native_result(good, 7, parsed), parsed)
        for bad in (None, {}, {**good, "audit": []}, {**good, "selector_ready": True},
                    {**good, "refused": False}, {**good, "observed": True},
                    *({**good, "audit": {**good["audit"], **delta}} for delta in (
                        {"id": True}, {"id": 8}, {"raw": 0xBABE}, {"release": "private/path"},
                        {"release": []}, {"callback": "private/value"}, {"callback": ["inside"]},
                        {"selector": "ready"}, {"empty_closes": 256}, {"empty_closes": True}, {"close_pending": 1},
                        {"release": "callback_missing", "callback": "none", "close_pending": True}))):
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, "^unverified_title_result$"):
                pointer._native_result(bad, 7)
        for delta in ({"release": "queue_point"}, {"callback": "none"}, {"close_pending": True},
                      {"empty_closes": 1}, {"empty_closes": 3}):
            with self.subTest(replay=delta), self.assertRaisesRegex(ValueError, "^unverified_title_result$"):
                pointer._native_result({**good, "audit": {**good["audit"], **delta}}, 7, parsed)
        with self.assertRaisesRegex(ValueError, "^unverified_title_result$"):
            pointer._native_result(good)
        base = {key: good[key] for key in ("observed", "selector_ready", "refused")}
        self.assertIsNone(pointer._native_result(base))
        with self.assertRaisesRegex(ValueError, "^unverified_title_result$"):
            pointer._native_result(base, 7)

    def test_native_only_row_is_bounded_admission_separate_and_monotone(self):
        only = {"callback": "same_empty_pump_returned", "selector": "ready", "host_attributed": False}
        audit = {"id": 7, "release": "callback_outside", "callback": "outside_scoped",
                 "selector": "not_attempted", "empty_closes": 1, "close_pending": False}
        def entry(row):
            return {"observed": False, "selector_ready": False, "refused": True, "audit": row}
        before = pointer._native_result(entry({**audit, "close_pending": True, "empty_closes": 0}), 7)
        good = entry({**audit, "native_only": only})
        parsed = pointer._native_result(good, 7, before)
        self.assertEqual(parsed["native_only"], only)
        self.assertNotIn("id", parsed)
        pending = entry({**audit, "native_only": {**only, "selector": "pending"}})
        self.assertEqual(pointer._native_result(good, 7, pointer._native_result(pending, 7)), parsed)
        for delta in ({"release": "queue_type"}, {"callback": "outside_receiver"},
                      {"selector": "ready"}, {"empty_closes": 0}, {"close_pending": True}, {"id": 8},
                      {"native_only": None}, {"native_only": {**only, "host_attributed": True}},
                      {"native_only": {**only, "host_attributed": 0}},
                      {"native_only": {**only, "callback": "raw"}},
                      {"native_only": {**only, "selector": []}},
                      {"native_only": {**only, "selector": "waiting"}},
                      {"native_only": {**only, "raw": 0xFACE}}):
            with self.subTest(delta=delta), self.assertRaisesRegex(ValueError, "^unverified_title_result$"):
                pointer._native_result(entry({**audit, "native_only": only, **delta}), 7)
        for row, earlier in ((pending, parsed), (entry(audit), parsed), (good, pointer._native_result(entry(audit), 7)),
                             ({**good, "observed": True}, before), ({**good, "selector_ready": True}, before)):
            with self.subTest(row=row), self.assertRaisesRegex(ValueError, "^unverified_title_result$"):
                pointer._native_result(row, 7, earlier)

    def test_native_only_ready_cannot_survive_late_rpc_or_foreign_window(self):
        for window, elapsed, selector in ((TITLE_HWND, .01, "ready"), (TITLE_HWND+1, .01, "unverified"),
                                           (TITLE_HWND, 1.0, "unverified")):
            with self.subTest(window=window, elapsed=elapsed):
                api, output = Mock(), {}
                steps, tick = [], [0.]
                only = {"callback": "same_empty_pump_returned", "selector": "ready", "host_attributed": False}
                def reply():
                    tick[0] += elapsed
                    return {"observed": False, "selector_ready": False, "refused": True, "audit": {
                        "id": 7, "release": "callback_outside", "callback": "outside_scoped",
                        "selector": "not_attempted", "empty_closes": 1, "close_pending": False,
                        "native_only": only}}
                api.title_action_result.side_effect = reply
                with patch.object(pointer, "observe_owned_window", return_value="foreground_expected"), \
                        patch.object(pointer, "foreground_owned_client", side_effect=[TITLE_HWND, window]), \
                        patch.object(pointer, "_wait_closed_title_arm", return_value=([61, 212], None)), \
                        patch.object(pointer, "tap_owned_client", return_value=None) as tap:
                    got = pointer.run_title_action(2, api, "free_play", 1.5, 1., lambda: True, steps.append,
                        expected_offer=7, closed_offers=pointer.ClosedOfferWaiter(), pointer_audit=output,
                        now=lambda: tick[0])
                self.assertEqual(got, (None, "inline_title_action_native_unverified"))
                self.assertEqual(output["native"]["native_only"], {**only, "selector": selector})
                self.assertEqual(steps, ["title_action_armed"])
                api.title_action_result.assert_called_once_with()
                tap.assert_called_once()

    def test_one_closed_hover_host_requires_exact_scope_fresh_receipt_and_deadline(self):
        positive = {"id": 7, "admitted": True, "reason": "admitted", "closes": 1, "matches": 1}
        for value, elapsed, alive, okay, status in (
            (positive, 1.49, True, True, "admitted"),
            (positive, 1.5, True, False, "host_deadline"),
            (positive, 1.51, True, False, "host_deadline"),
            (positive, .02, False, False, "child_unavailable"),
            (dict(positive, id=8), .02, True, False, "refused"),
            (dict(positive, id=True), .02, True, False, "refused"),
            ({k: v for k, v in positive.items() if k != "id"}, .02, True, False, "refused"),
            (dict(positive, matches=0), .02, True, False, "refused"),
            (dict(positive, admitted=False), .02, True, False, "refused"),
            (dict(positive, admitted=False, reason="private"), .02, True, False, "refused"),
            (dict(positive, admitted=False, reason="deadline"), .02, True, False, "deadline"),
        ):
            with self.subTest(value=value, elapsed=elapsed, alive=alive):
                api, audit = Mock(), {}
                api.admit_title_down.return_value = value
                self.assertIs(pointer._wait_closed_hover(api, 7, Mock(side_effect=[True, alive]),
                    pointer.ClosedOfferWaiter(), audit, now=Mock(side_effect=[0., elapsed])), okay)
                self.assertEqual(audit["status"], status)
                api.admit_title_down.assert_called_once_with(7, True, 1500)
                self.assertEqual(len(api.mock_calls), 1)
                self.assertNotIn("private", json.dumps(audit))

    def test_one_closed_capture_host_requires_exact_fresh_and_bounded_receipt(self):
        positive = {"id": 7, "admitted": True, "reason": "admitted", "closes": 1, "matches": 1,
                    "sample": "matched", "loss": "none", "current": None, "shape": "flat"}
        for value, elapsed, alive, okay, status in (
                (positive, 1.49, True, True, "admitted"),
                (dict(positive, shape="chain"), .01, True, True, "admitted"),
                (positive, 1.5, True, False, "host_deadline"),
                (positive, 1.51, True, False, "host_deadline"),
                (positive, .02, False, False, "child_unavailable"),
                (dict(positive, id=True), .02, True, False, "refused"),
                (dict(positive, id=8), .02, True, False, "refused"),
                (dict(positive, shape="private/raw"), .02, True, False, "refused"),
                (dict(positive, matches=0), .02, True, False, "refused"),
                (dict(positive, matches=2, closes=2), .02, True, False, "refused"),
                (dict(positive, sample="capture_route_mismatch"), .02, True, False, "refused"),
                (dict(positive, loss="worker_scope"), .02, True, False, "refused"),
                (dict(positive, reason="deadline", admitted=False, matches=0, shape=None,
                      sample="capture_route_mismatch"), .02, True, False, "deadline")):
            with self.subTest(value=value, elapsed=elapsed, alive=alive):
                api, audit = Mock(), {}
                api.admit_title_up.return_value = value
                self.assertIs(pointer._wait_closed_capture(api, 7, Mock(side_effect=[True, alive]),
                    pointer.ClosedOfferWaiter(), audit, now=Mock(side_effect=[0., elapsed])), okay)
                self.assertEqual((audit["status"], audit["shape"]), (status, value["shape"] if okay else None))
                self.assertNotIn("private", json.dumps(audit))
                api.admit_title_up.assert_called_once_with(7, True, 1500)
                self.assertEqual(len(api.mock_calls), 1)

    def test_capture_rpc_timeout_keeps_one_cleanup_up_and_no_next_phase(self):
        from test_windows_game_input import UncoalescedMoveTests

        class Window(UncoalescedMoveTests.Motion):
            def GetClientRect(self, _window, rect):
                rect._obj.right, rect._obj.bottom = 640, 480
                return 1

            def GetAsyncKeyState(self, _key):
                return 0

        win, api, audit, waiter = Window(), Mock(), {}, pointer.ClosedOfferWaiter()
        started, destroyed = Event(), Event()
        api.admit_title_down.return_value = {"id": 7, "admitted": True, "reason": "admitted",
                                            "closes": 1, "matches": 1}

        def stalled(*_args):
            saw_down = win.flags == [0xe001, 2]
            started.set()
            destroyed.wait(1)
            if not saw_down:
                raise AssertionError("capture offered before the one DOWN")
            return {"id": 7, "admitted": True, "reason": "admitted", "closes": 1, "matches": 1,
                    "sample": "matched", "loss": "none", "current": None, "shape": "flat"}

        api.admit_title_up.side_effect = stalled
        bounded = pointer._wait_closed_capture

        def short(*args, **kwargs):
            return bounded(*args, **kwargs, seconds=.02)

        steps = []
        try:
            with patch.object(pointer, "observe_owned_window", return_value="foreground_expected"), \
                    patch.object(pointer, "foreground_owned_client", return_value=8), \
                    patch.object(pointer, "_wait_closed_title_arm", return_value=([401, 336], None)), \
                    patch.object(pointer, "_wait_closed_capture", side_effect=short), \
                    patch.object(pointer, "tap_owned_client", side_effect=lambda *a, **kw:
                                  windows_game_input.tap_owned_client(*a, api=win, sleep=lambda _: None, **kw)):
                self.assertEqual(pointer.run_title_action(33, api, "free_play", 1.5, 1, lambda: True,
                    steps.append, expected_offer=7, closed_offers=waiter, pointer_audit=audit),
                    (None, "inline_title_action_pointer_refused"))
            self.assertTrue(started.wait(.5))
            self.assertEqual((win.flags, steps), ([0xe001, 2, 4], ["title_action_armed", "title_native_hover_verified"]))
            self.assertEqual((audit["capture"]["status"], audit["boundary"], audit["down"], audit["up"]),
                             ("host_deadline", "native_capture_gate", "queued", "queued"))
            api.admit_title_up.assert_called_once_with(7, True, 20)
            api.title_action_result.assert_not_called()
            with self.assertRaises(pointer.TitleOfferHostDeadline):
                waiter.request_capture(api, 7, .02)
        finally:
            destroyed.set()
            self.assertTrue(waiter.reap_after_close())

    def test_abandoned_hover_transport_never_reissues_and_reaps_only_after_close(self):
        api, waiter, audit = Mock(), pointer.ClosedOfferWaiter(), {}
        started, destroyed = Event(), Event()

        def stalled(*_args):
            started.set()
            destroyed.wait(1)
            return {"id": 7, "admitted": True, "reason": "admitted", "closes": 1, "matches": 1}

        api.admit_title_down.side_effect = stalled
        try:
            self.assertFalse(pointer._wait_closed_hover(api, 7, lambda: True, waiter, audit,
                                                        now=pointer.monotonic, seconds=.02))
            self.assertEqual(audit["status"], "host_deadline")
            self.assertTrue(started.wait(.5))
            with self.assertRaises(pointer.TitleOfferHostDeadline):
                waiter.request_hover(api, 7, .02)
            api.admit_title_down.assert_called_once_with(7, True, 20)
        finally:
            destroyed.set()
            self.assertTrue(waiter.reap_after_close())

    def test_late_hover_or_lost_window_after_fresh_admission_never_sends_a_button(self):
        from test_windows_game_input import UncoalescedMoveTests

        class Window(UncoalescedMoveTests.Motion):
            def GetClientRect(self, _window, rect):
                rect._obj.right, rect._obj.bottom = 640, 480
                return 1

        for late, boundary in ((True, "native_hover_gate"), (False, "pre_down_recheck")):
            win, api, audit = Window(), Mock(), {}

            def receipt(*_args):
                self.assertEqual(win.flags, [0xe001])  # after the existing move/contact checks
                if not late:
                    win.foreground = 50
                return {"id": 7, "admitted": True, "reason": "admitted", "closes": 1, "matches": 1}

            api.admit_title_down.side_effect = receipt
            with self.subTest(late=late), patch.object(pointer, "observe_owned_window",
                                                       return_value="foreground_expected"), \
                    patch.object(pointer, "foreground_owned_client", return_value=8), \
                    patch.object(pointer, "_wait_closed_title_arm", return_value=([401,336], None)), \
                    patch.object(pointer, "tap_owned_client", side_effect=lambda *a, **kw:
                                  windows_game_input.tap_owned_client(*a, api=win, sleep=lambda _: None, **kw)):
                self.assertEqual(pointer.run_title_action(33, api, "free_play", 1.5, 1, lambda: True,
                    lambda _: None, expected_offer=7, closed_offers=pointer.ClosedOfferWaiter(), pointer_audit=audit,
                    now=Mock(side_effect=[0., 1.5 if late else .01])),
                    (None, "inline_title_action_pointer_refused"))
            self.assertEqual((audit["boundary"], win.flags), (boundary, [0xe001]))
            self.assertEqual(audit["hover"]["status"], "host_deadline" if late else "admitted")
            api.admit_title_down.assert_called_once_with(7, True, 1500)
            self.assertEqual(len(api.mock_calls), 1)

    def test_hover_witness_reuses_existing_poll_schedule_and_separates_fixed_outcomes(self):
        def clock():
            elapsed, sleeps = [0.], []
            def wait(seconds):
                sleeps.append(seconds)
                elapsed[0] += seconds
            return lambda: elapsed[0], wait, sleeps

        now, wait, legacy = clock()
        checks = Mock(return_value=False)
        self.assertIsNone(pointer.live_poll(checks, 1.5, lambda: True, now=now, wait=wait))
        now, wait, seen = clock()
        api = Mock(return_value={"admitted": False, "reason": "pump_busy", "closes": 2, "matches": 1})
        audit = {}
        self.assertFalse(pointer._hover_poll(api, 7, lambda: True, audit, now=now, wait=wait))
        self.assertEqual((seen, api.call_count), (legacy, checks.call_count))
        api.assert_called_with(7, True)
        self.assertEqual(audit, {"status": "deadline", "polls": {"pump_busy": checks.call_count},
                                 "closes": 2, "matches": 1})

        now, wait, _ = clock()
        api.reset_mock()
        self.assertFalse(pointer._hover_poll(api, 7, lambda: False, audit, now=now, wait=wait))
        api.assert_not_called()
        self.assertEqual(audit["status"], "child_unavailable")

        api.side_effect = OSError("private hwnd detail")
        with self.assertRaises(OSError):
            pointer._hover_poll(api, 7, lambda: True, audit, now=now, wait=wait)
        api.assert_called_once_with(7, True)
        self.assertEqual(audit, {"status": "rpc_error", "polls": {}, "closes": 0, "matches": 0})

    def test_hover_receipt_never_logs_raw_scalars_or_uses_them_as_admission(self):
        for contents, admitted, reason in [
            ({"admitted": False, "reason": "private", "closes": 0, "matches": 0}, False, "malformed_reply"),
            ({"admitted": False, "reason": "admitted", "closes": 0, "matches": 0}, False, "malformed_reply"),
            ({"admitted": False, "reason": "pump_busy", "closes": 256, "matches": 0}, False, "malformed_reply"),
            ({"admitted": 1, "reason": "admitted", "closes": 0, "matches": 0}, False, "malformed_reply"),
            ({"admitted": True, "reason": "admitted", "closes": 0, "matches": 0}, True, "admitted"),
            ({"admitted": True, "reason": "admitted", "closes": 256, "matches": 0}, True, "malformed_reply"),
            ({"admitted": False, "reason": "pump_busy", "closes": True, "matches": 0}, False, "malformed_reply"),
            ({"admitted": False, "reason": "pump_busy", "closes": 2, "matches": 3}, False, "malformed_reply"),
            ({"admitted": False, "reason": "pump_busy", "closes": 0, "matches": 0, "private": TITLE_HWND},
             False, "malformed_reply"),
        ]:
            with self.subTest(contents=contents):
                audit = {}
                self.assertIs(pointer._hover_poll(Mock(return_value=contents), 7, lambda: True, audit,
                              now=Mock(side_effect=[0., 0., 1.5, 1.5]), wait=lambda _: None), admitted)
                self.assertEqual(audit["polls"], {reason: 1})
                self.assertEqual((audit["closes"], audit["matches"]), (0, 0))
                self.assertNotIn("private", json.dumps(audit))
    def test_capture_poll_uses_same_schedule_and_preserves_independent_admission(self):
        def execute(fn, check, alive, audit):
            elapsed, sleeps = [0.], []
            def wait(seconds):
                elapsed[0] += seconds
                sleeps.append(seconds)
            return fn(check, alive, audit, lambda: elapsed[0], wait), sleeps

        plain = Mock(return_value=False)
        observe = {"admitted": False, "reason": "pump_busy", "closes": 10, "matches": 2,
                   "sample": "matched", "loss": "none", "current": None}
        provider, audit = Mock(return_value=observe), {}
        old, sleeps = execute(lambda c, a, d, n, w: pointer.live_poll(c, 1.5, a, now=n, wait=w),
                             plain, lambda: True, {})
        captured, new = execute(lambda c, a, d, n, w: pointer._capture_poll(c, 7, a, d, now=n, wait=w),
                                provider, lambda: True, audit)
        self.assertEqual((old, captured, new, provider.call_count), (None, False, sleeps, plain.call_count))
        provider.assert_called_with(7, True)
        self.assertEqual(audit, {"status": "deadline", "polls": {"pump_busy": plain.call_count},
                                 "matches": 2, "closes": 10, "sample": "matched", "loss": "none", "current": None})
        for raw, granted, label in (
            ({**observe, "loss": "/private"}, False, "malformed_reply"),
            ({**observe, "sample": TITLE_HWND}, False, "malformed_reply"),
            ({**observe, "reason": "live_sample_refused", "current": "cursor_mismatch"}, False, "live_sample_refused"),
            ({**observe, "reason": "admitted"}, False, "malformed_reply"),
            ({**observe, "admitted": True, "sample": "private"}, True, "malformed_reply"),
            ({**observe, "admitted": True, "reason": "admitted"}, True, "admitted"),
        ):
            with self.subTest(label=label, granted=granted):
                details = {}
                got = pointer._capture_poll(Mock(return_value=raw), 7, lambda: True, details,
                      now=Mock(side_effect=[0., 0., 1.5, 1.5]), wait=lambda _: None)
                self.assertIs(got, granted)
                self.assertEqual(details["polls"], {label: 1})
                self.assertNotIn("private", json.dumps(details))

    def test_capture_route_fields_are_read_only_and_unknowns_stay_private(self):
        stable = {"status": "consistent", "attempts": 1, "link": "root", "mismatch": "empty",
                  "layout": "partial", "pressed": True, "cursor": "target",
                  "targets": ["empty", "menu", "free_play", "empty", "empty"]}
        model = {"admitted": False, "reason": "pump_busy", "closes": 8, "matches": 0,
                 "sample": "capture_route_mismatch", "loss": "none", "current": None}
        for route, accepted in (
                (stable, True), (dict(stable, pressed=1), False), (dict(stable, attempts=10), False),
                (dict(stable, link="/private"), False), (dict(stable, link="free_play"), False),
                (dict(stable, mismatch="other"), False), (dict(stable, raw=TITLE_HWND), False),
                (dict(stable, targets=[TITLE_HWND] + ["empty"] * 4), False),
                (dict(stable, cursor="/private"), False),
                (dict(stable, targets=["/private"] + ["empty"] * 4), False),
                (dict(stable, targets=["panel", "menu", "start", "empty", "empty"]), False),
                (dict(stable, targets=["panel", "menu", "free_play", "empty", "empty"]), False),
                ({"status": "unverified", "attempts": 1}, True),
                ({"status": "ambiguous", "attempts": 1}, False),
                ({"status": "ambiguous", "attempts": 2}, True)):
            with self.subTest(route=route):
                audit = {}
                self.assertFalse(pointer._capture_poll(Mock(return_value={**model, "route": route}), 1,
                    lambda: True, audit, now=Mock(side_effect=[0.,0.,1.5,1.5]), wait=lambda _: None))
                self.assertEqual(audit.get("route"), route if accepted else None)
                self.assertNotIn("private", json.dumps(audit))
        self.assertFalse(pointer._valid_capture_route(dict(stable, pressed=False, attempts=2), stable, 8))
        self.assertFalse(pointer._valid_capture_route(dict(stable, cursor="elsewhere", attempts=2), stable, 8))
        self.assertTrue(pointer._valid_capture_route(dict(stable, cursor="unverified", attempts=2), stable, 8))
        self.assertTrue(pointer._valid_capture_route({"status": "ambiguous", "attempts": 2}, stable, 8))
        self.assertFalse(pointer._valid_capture_route(dict(stable, attempts=3),
                                                      {"status": "ambiguous", "attempts": 2}, 8))
        audit = {}
        granted = dict(model, admitted=True, reason="admitted", route=dict(stable, link="private"))
        self.assertTrue(pointer._capture_poll(Mock(return_value=granted), 1, lambda: True, audit,
                                             now=Mock(side_effect=[0.,0.]), wait=lambda _: None))
        self.assertNotIn("route", audit)
        self.assertEqual(audit["polls"], {"malformed_reply": 1})

    def test_stalled_provider_has_one_bounded_wait_reaped_by_owned_destroy(self):
        api = Mock()
        started, destroyed = Event(), Event()

        def native_wait(*_args):
            started.set()
            destroyed.wait(1)
            raise RuntimeError("fixture script was destroyed")

        api.await_closed_title_offer.side_effect = native_wait
        waiter = pointer.ClosedOfferWaiter()
        try:
            with self.assertRaises(pointer.TitleOfferHostDeadline):
                waiter.request(api, 7, .02)
            self.assertTrue(started.wait(.5))
            self.assertTrue(waiter.thread.is_alive())
            with self.assertRaises(pointer.TitleOfferHostDeadline):
                waiter.request(api, 7, .02)
            api.await_closed_title_offer.assert_called_once_with(7, 20)
        finally:
            destroyed.set()
            self.assertTrue(waiter.reap_after_close())
        self.assertIsNone(waiter.thread)

    def test_closed_offer_rpc_once_and_independent_host_deadline_and_alive_gate(self):
        api = Mock()
        response = {"status": "ok", "offer": {"id": 1, "controls": ["start", "free_play"]}}
        for elapsed, alive_after, expected in [(1.49, True, response["offer"]),
                                               (1.5, True, None), (1.51, True, None),
                                               (0.01, False, None)]:
            with self.subTest(elapsed=elapsed, alive_after=alive_after), \
                    patch.object(pointer, "_closed_offer_rpc", return_value=response) as call:
                self.assertEqual(pointer.wait_closed_title_offer(api, 1.5, Mock(side_effect=[True, alive_after]),
                                 waiter=pointer.ClosedOfferWaiter(), expected=1,
                                 now=Mock(side_effect=[0.0, elapsed])), expected)
                call.assert_called_once_with(api, 1, 1.5)
        api.title_offer.assert_not_called()
        api.arm_title_action.assert_not_called()
        with patch.object(pointer, "_closed_offer_rpc") as call:
            self.assertIsNone(pointer.wait_closed_title_offer(api, 1.5, lambda: False,
                                                                waiter=pointer.ClosedOfferWaiter()))
            call.assert_not_called()

    def test_closed_offer_reports_changed_or_malformed_without_old_ticket_fallback(self):
        for raw in ({"status": "changed"}, {"status": "ok", "offer": {"id": 2, "controls": ["start", "free_play"]}}):
            with self.subTest(raw=raw), patch.object(pointer, "_closed_offer_rpc", return_value=raw), \
                    self.assertRaises(pointer.TitleOfferChanged):
                pointer.wait_closed_title_offer(Mock(), 1.5, lambda: True,
                                                waiter=pointer.ClosedOfferWaiter(), expected=1)
        for raw in ({"status": "late"}, {"status": "ok", "offer": {"id": True, "controls": ["start", "free_play"]}},
                    {"status": "timeout", "offer": {"id": 1, "controls": ["start", "free_play"]}}):
            with self.subTest(raw=raw), patch.object(pointer, "_closed_offer_rpc", return_value=raw), \
                    self.assertRaises(ValueError):
                pointer.wait_closed_title_offer(Mock(), 1.5, lambda: True,
                                                waiter=pointer.ClosedOfferWaiter(), expected=1)

    def test_owned_scope_precedes_one_closed_arm_with_no_legacy_fallback(self):
        api = Mock()
        call_order = []
        foreground = Mock(side_effect=lambda *_a, **_kw: call_order.append("foreground") or "foreground_expected")
        handle = Mock(side_effect=lambda *_a: call_order.append("handle") or TITLE_HWND)

        def armed(gen, action, window, ms):
            call_order.append("closed_arm")
            self.assertEqual((gen, action, window, ms), (7, "free_play", TITLE_HWND, 1500))
            return {"status": "refused"}

        api.await_closed_title_arm.side_effect = armed
        with patch.object(pointer, "observe_owned_window", foreground), \
                patch.object(pointer, "foreground_owned_client", handle), \
                patch.object(pointer, "tap_owned_client") as tap:
            self.assertEqual(pointer.run_title_action(7, api, "free_play", 1.5, 1, lambda: True,
                             lambda _: None, expected_offer=7, closed_offers=pointer.ClosedOfferWaiter()),
                             (None, "inline_title_action_arm_refused"))
            foreground.side_effect = None
            foreground.return_value = "background_expected"
            self.assertEqual(pointer.run_title_action(7, api, "free_play", 1.5, 1, lambda: True,
                             lambda _: None, expected_offer=7, closed_offers=pointer.ClosedOfferWaiter()),
                             (None, "inline_title_action_window_unverified"))
        self.assertEqual(call_order, ["foreground", "handle", "closed_arm"])
        api.await_closed_title_arm.assert_called_once()
        api.await_closed_title_offer.assert_not_called()
        api.title_offer.assert_not_called()
        api.arm_title_action.assert_not_called()
        tap.assert_not_called()

    def test_closed_arm_late_stale_dead_and_malformed_replies_never_move_pointer(self):
        positive = {"status": "armed", "id": 7, "point": [61, 212]}
        for reply, elapsed, alive, reason in (
            (positive, 1.5, True, "inline_title_offer_host_deadline"),
            (positive, 1.51, True, "inline_title_offer_host_deadline"),
            (positive, .01, False, "inline_title_action_window_unverified"),
            (dict(positive, id=8), .01, True, "inline_title_offer_changed"),
            (dict(positive, id=True), .01, True, "inline_title_offer_changed"),
            (dict(positive, point=[True, 212]), .01, True, "inline_title_action_arm_refused"),
            ({"status": "changed"}, .01, True, "inline_title_offer_changed"),
            ({"status": "timeout"}, .01, True, "inline_title_action_arm_timeout"),
            (dict(positive, status="timeout"), .01, True, None),
            (dict(positive, raw=TITLE_HWND), .01, True, None),
        ):
            api = Mock()
            api.await_closed_title_arm.return_value = reply
            with self.subTest(reply=reply, elapsed=elapsed, alive=alive), \
                    patch.object(pointer, "observe_owned_window", return_value="foreground_expected"), \
                    patch.object(pointer, "foreground_owned_client", return_value=TITLE_HWND), \
                    patch.object(pointer, "tap_owned_client") as tap:
                go = lambda: pointer.run_title_action(7, api, "free_play", 1.5, 1,
                    Mock(side_effect=[True, alive]), lambda _: None, expected_offer=7,
                    closed_offers=pointer.ClosedOfferWaiter(), now=Mock(side_effect=[0., elapsed]))
                if reason is None:
                    with self.assertRaisesRegex(ValueError, "^unverified_closed_title_arm$"):
                        go()
                else:
                    self.assertEqual(go(), (None, reason))
                tap.assert_not_called()
            api.await_closed_title_arm.assert_called_once_with(7, "free_play", TITLE_HWND, 1500)
            self.assertEqual(len(api.mock_calls), 1)

    def test_closed_arm_host_timeout_reaps_provider_without_followup_or_motion(self):
        api, waiter = Mock(), pointer.ClosedOfferWaiter()
        started, destroyed = Event(), Event()

        def delayed(*_args):
            started.set()
            destroyed.wait(1)
            return {"status": "armed", "id": 7, "point": [61, 212]}

        api.await_closed_title_arm.side_effect = delayed
        try:
            with patch.object(pointer, "observe_owned_window", return_value="foreground_expected"), \
                    patch.object(pointer, "foreground_owned_client", return_value=TITLE_HWND), \
                    patch.object(pointer, "tap_owned_client") as tap:
                self.assertEqual(pointer.run_title_action(7, api, "free_play", .02, 1, lambda: True,
                                 lambda _: None, expected_offer=7, closed_offers=waiter),
                                 (None, "inline_title_offer_host_deadline"))
                self.assertTrue(started.wait(.5))
                with self.assertRaises(pointer.TitleOfferHostDeadline):
                    waiter.request(api, 7, .02)
                api.await_closed_title_arm.assert_called_once_with(7, "free_play", TITLE_HWND, 20)
                self.assertEqual(len(api.mock_calls), 1)
                tap.assert_not_called()
        finally:
            destroyed.set()
            self.assertTrue(waiter.reap_after_close())
        self.assertIsNone(waiter.thread)

    def test_offer_audit_decoder_rejects_unbounded_unknown_or_inconsistent_data(self):
        start = {"polls": 1, "resamples": 0, "reoffered": 0, "first_loss": "other_wrapper",
                 "poll_blocks": {"no_candidate": 1}, "pump_blocks": {"other_wrapper": 1}}
        api = Mock()
        api.title_offer_audit.return_value = start
        self.assertEqual(pointer.read_title_offer_audit(api), start)
        for value in (None, {**start, "first_loss": "/private/status"},
                      {**start, "poll_blocks": {"no_candidate": True}},
                      {**start, "poll_blocks": {"no_candidate": 2}},
                      {**start, "poll_blocks": {"unknown": 1}},
                      {**start, "polls": 256},
                      {**start, "pump_blocks": {"other_wrapper": 260}},
                      {**start, "pump_blocks": {"other_wrapper": 0}},
                      {**start, "pump_blocks": {"user_pointer": 1}}):
            api.title_offer_audit.return_value = value
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "^unverified_title_offer_audit$"):
                pointer.read_title_offer_audit(api)

    def test_arm_audit_decoder_is_fixed_and_maps_a_rejected_point_to_host_scope(self):
        offer = {"polls": 0, "resamples": 0, "reoffered": 0, "first_loss": "none",
                 "poll_blocks": {}, "pump_blocks": {}}
        audit = {"reason": "snapshot_refused", "snapshot": "input_not_idle", "offer_audit": offer}
        api = Mock()
        api.title_arm_audit.return_value = audit
        self.assertEqual(pointer.read_title_arm_audit(api), audit)
        api.title_arm_audit.return_value = {**audit, "reason": "armed", "snapshot": None}
        self.assertEqual(pointer.read_title_arm_audit(api)["reason"], "point_unverified")
        for bad in ({**audit, "reason": "private/value"}, {**audit, "snapshot": "private/location"},
                    {**audit, "snapshot": None}, {**audit, "reason": "armed"},
                    {**audit, "offer_audit": {**offer, "polls": 2}}, {**audit, "window": 123}):
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, "^unverified_title_(arm|offer)_audit$"):
                api.title_arm_audit.return_value = bad
                pointer.read_title_arm_audit(api)

    def test_scoped_owner_check_precedes_adjacent_offer_and_arm(self):
        api = Mock()
        order = []
        def witness(name, result):
            def call(*args, **kwargs):
                order.append(name)
                return result
            return call
        api.title_offer.side_effect = witness("offer", {"id": 1, "controls": ["start", "free_play"]})
        api.arm_title_action.side_effect = witness("arm", None)
        for foreground, handle, expected in [
                ("foreground_expected", TITLE_HWND, ["foreground", "handle", "offer", "arm"]),
                ("background_expected", TITLE_HWND, ["foreground"]),
                ("foreground_expected", None, ["foreground", "handle"])]:
            with self.subTest(foreground=foreground, handle=handle), \
                    patch.object(pointer, "observe_owned_window", side_effect=witness("foreground", foreground)), \
                    patch.object(pointer, "foreground_owned_client", side_effect=witness("handle", handle)), \
                    patch.object(pointer, "tap_owned_client") as tap:
                order.clear()
                result = pointer.run_title_action(7, api, "free_play", 1, 1, lambda: True, lambda _: None,
                                                  expected_offer=1)
                self.assertEqual(order, expected)
                self.assertEqual(result, (None, "inline_title_action_arm_refused" if handle and foreground == "foreground_expected"
                                          else "inline_title_action_window_unverified"))
                tap.assert_not_called()

    def test_after_scope_confirmation_window_loss_still_refuses_even_pointer_motion(self):
        api = Mock()
        api.title_offer.return_value = {"id": 1, "controls": ["start", "free_play"]}
        fixture = WindowFixture()

        def last_sample_then_arm(*args):
            fixture.foreground = 50  # non-owner now, before actual tap checks it
            return [61, 212]

        def closed_sample_then_arm(*args):
            return {"status": "armed", "id": 1, "point": last_sample_then_arm(*args)}

        api.arm_title_action.side_effect = last_sample_then_arm
        api.await_closed_title_arm.side_effect = closed_sample_then_arm
        for waiter in (None, pointer.ClosedOfferWaiter()):
            fixture = WindowFixture()
            with self.subTest(closed=waiter is not None), \
                    patch.object(pointer, "observe_owned_window", return_value="foreground_expected"), \
                    patch.object(pointer, "foreground_owned_client", return_value=8), \
                    patch.object(pointer, "tap_owned_client",
                                 side_effect=lambda *args, **kwargs: windows_game_input.tap_owned_client(
                                     *args, api=fixture, **kwargs)):
                result = pointer.run_title_action(33, api, "free_play", 1, 1, lambda: True, lambda _: None,
                                                  expected_offer=1, closed_offers=waiter)
            self.assertEqual(result, (None, "inline_title_action_pointer_refused"))
            self.assertEqual((fixture.moves, fixture.flags), ([], []))
        api.admit_title_down.assert_not_called()

    @patch.object(pointer, "foreground_owned_client", return_value=TITLE_HWND)
    @patch.object(pointer, "observe_owned_window", return_value="foreground_expected")
    @patch.object(pointer, "tap_owned_client")
    def test_host_uses_one_private_derived_pair_and_does_not_credit_delivery(self, tap, _, window):
        api = Mock()
        api.title_offer.return_value = {"id": 1, "controls": ["start", "free_play"]}
        api.arm_title_action.return_value = [61, 212]  # unrelated to generated native geometry
        api.admit_title_down.return_value = api.admit_title_up.return_value = True
        api.title_action_result.return_value = {"observed": True, "selector_ready": True, "refused": False}

        def normal_pair(pid, **request):
            self.assertEqual(pid, 7)
            self.assertEqual(request["expected_window"], TITLE_HWND)
            self.assertEqual(request["point"], (61, 212))
            self.assertTrue(request["recheck"] and request["uncoalesced_move"])
            self.assertTrue(request["before_press"]())
            self.assertTrue(request["before_release"]())
            return None

        tap.side_effect = normal_pair
        self.assertEqual(pointer.run_title_action(7, api, "free_play", 1, 1, lambda: True, lambda _: None),
                         ({"status": "native_observed", "action": "free_play", "selector_ready": True,
                           "host_attributed": False}, None))
        tap.assert_called_once()
        api.arm_title_action.assert_called_once_with(1, "free_play", TITLE_HWND)
        for action in ("start", "rank", ""):
            self.assertEqual(pointer.run_title_action(7, api, action, 1, 1, lambda: True, lambda _: None),
                             (None, "inline_title_action_unsupported"))
        tap.assert_called_once()

    @patch.object(pointer, "foreground_owned_client", return_value=TITLE_HWND)
    @patch.object(pointer, "observe_owned_window", return_value="foreground_expected")
    @patch.object(pointer, "tap_owned_client", return_value="native_input_release_unverified")
    def test_host_cleanup_is_not_native_receipt(self, tap, *_):
        api = Mock()
        api.title_offer.return_value = {"id": 1, "controls": ["start", "free_play"]}
        api.arm_title_action.return_value = [61, 212]
        self.assertEqual(pointer.run_title_action(7, api, "free_play", 1, 1, lambda: True, lambda _: None),
                         (None, "inline_title_action_pointer_refused"))
        api.title_action_result.assert_not_called()


# Two unrelated generated Delphi receiver types; the first has two fields
# sharing an actual method address. No stock form or EXE enters this test.
_CTL = (0x4d4b20, 0x4dc0b4, 0x4d88d0, 0x4d8d6f, 0x4d82e4, 0x416d55,
        0x4d8408, 0x4d8800, 0x416d72, 0x416d93)
_CTL_BYTES = [bytes.fromhex(k) for k in (
    '536683b8b2000000007410', '8a904801000084d27405e85d8affff', 'ff5230', 'ff5230', '558bec83c4f0535657',
    '8b55b8528b4dd88b81d80400008b4db48a55bce877150c00',
    '558bec81c434feffff535657','558bec81c42cfeffff535657',
    '8b45b4508b55b8528b4dd88b81d80400008a4dbc8a55bde87a160c00',
    '8b45b4508b55b8528b4dd88b81d80400008a4dbc8a55bde8511a0c00')]
FORM_A, FORM_B, FORM_PANEL_B, CTRL_ON_B, FORM_B_MEMBERS = range(0x730000, 0x735000, 0x1000)
VMT_A, VMT_B = 0x58d000, 0x58e000
SHARED_HANDLER, OTHER_HANDLER = 0x421000, 0x421100


def _ctl_rtti(owner, vmt, name, offset_and_names, code):
    def short(value):
        return bytes([len(value)]) + value.encode('ascii')
    table = vmt + 0x300
    classes, slot, methods, class_name = (vmt + offset for offset in (0x500, 0x540, 0x600, 0x660))
    method = struct.pack('<I', code) + short('Invoke')
    fields = b''.join(struct.pack('<IH', offset, 0) + short(field) for offset, field in offset_and_names)
    return [(owner, u32(vmt)), (vmt-0x4c, u32(vmt)), (vmt-0x2c, u32(class_name)),
            (vmt-0x28, u32(0xc0)), (vmt-0x38, u32(table)), (vmt-0x34, u32(methods)),
            (table, list(struct.pack('<HI', len(offset_and_names), classes) + fields)),
            (classes, list(struct.pack('<HI', 1, slot))), (slot, u32(0x5c9e94)),
            (methods, list(struct.pack('<HH', 1, len(method)+2) + method)), (class_name, list(short(name)))]


def _ctl_sample():
    btn, panel, a, b = 0x5c9e94, 0x5c9d20, START, FREE
    return [(p, list(raw)) for p, raw in zip(_CTL, _CTL_BYTES)] + [
            (btn-0x4c,u32(btn)), (btn-0x28,u32(0x170)),
            (HYP, u32(0x58369c)), (HYP + 0x14c, u32(444)), (HYP + 0x2d8, [2]),
            (HYP + 0x388, u32(0)), (OWNER + 8, u32(17)), (STACK + 4, u32(0x4d88d3)),
            (HYP+0x328,u32(0)), (HYP+0x32c,u32(0)), (HYP+0x330,u32(0)),
            (ROOT+0x58,u32(0)), (PANEL+0x58,u32(0)), (FORM_PANEL_B+0x58,u32(0)),
            (FORM_A + 0x58, u32(a)), (FORM_A + 0x5c, u32(b)),
            (FORM_B + 0x68, u32(CTRL_ON_B)),
            (ROOT+0x28,[0]), (PANEL+0x28,[0]), (FORM_PANEL_B+0x28,[0]),
            (a+0x28,[0]), (b+0x28,[1]), (CTRL_ON_B+0x28,[0]),
            (a + 0xb4, u32(FORM_A)), (b + 0xb4, u32(FORM_A)),
            (CTRL_ON_B + 0xb4, u32(FORM_B)),
            (a + 0xc, u32(17)), (b + 0xc, u32(21)), (CTRL_ON_B + 0xc, u32(3)),
            ] + _ctl_rtti(FORM_A, VMT_A, 'TFixtureA', ((0x58,'Alpha'),(0x5c,'Beta')), SHARED_HANDLER) \
        + _ctl_rtti(FORM_B, VMT_B, 'TFixtureB', ((0x68,'Third'),), OTHER_HANDLER) \
        + component(ROOT, panel, 0, (0,0,640,480), children=(ROOT_MEMBERS, PANEL)) \
        + component(PANEL, panel, ROOT, (11,22,100,45), children=(PANEL_MEMBERS,a,b)) \
        + component(a, btn, PANEL, (2,1,20,16), callback=SHARED_HANDLER, children=(0,)) \
        + component(b, btn, PANEL, (55,21,100,40), callback=SHARED_HANDLER, children=(0,)) \
        + component(FORM_PANEL_B, panel, ROOT, (30,35,80,60), children=(FORM_B_MEMBERS,CTRL_ON_B)) \
        + component(CTRL_ON_B, btn, FORM_PANEL_B, (6,3,30,20), callback=OTHER_HANDLER, children=(0,)) \
        + [(a + 0xb4, u32(FORM_A)), (b + 0xb4, u32(FORM_A)), (CTRL_ON_B + 0xb4, u32(FORM_B))]


def _ctl_rpc(name, *args):
    return {'rpc':name, 'args':list(args)}


def _ctl_click(sender=FREE, **overrides):
    return dict({'sender':sender,'esp':STACK,'caller':0x4dc0c3,'thread':17}, **overrides)


def _ctl_move(x, y, **overrides):
    return dict(dict(root=ROOT,x=x,y=y,esp=STACK+0x80,caller=0x416D6D,thread=17),**overrides)


def _ctl_edge(kind, x=70, y=51, **overrides):
    return dict(dict(kind=kind,root=ROOT,x=x,y=y,esp=STACK+0x100,button=0,
                     caller={'down':0x416d8e,'up':0x416daf}[kind],thread=17),**overrides)


def _ctl_pump(*rows, clicks=(), moves=None, drags=(), during=(), afterClick=(), **knobs):
    if moves is None:
        # The historical fixture marked an intended move with two rendered
        # cursor fields. Emit the actual queued root move in the fixture;
        # no production hit reads those fields. Explicit moves=() is no move.
        before_close = dict(knobs.get('between', ()))
        if HYP+0x32c in before_close and HYP+0x330 in before_close:
            x,y = (struct.unpack('<i',bytes(before_close[p]))[0] for p in (HYP+0x32c,HYP+0x330))
            moves = (_ctl_move(x,y,between=knobs['between']),)
    return dict(census_call(*rows, **knobs), controlClicks=clicks, controlMoves=moves or (),drags=drags,
                during=during, afterClick=afterClick)


# Exact published callback pairs and writer offsets from static UI
# evidence; generated independent memory and ABI registers, no PE input.
_SLIDER_SPECS = (
    (0x60,'BGMVSlider',0x44776c,0x44778c,HYP+0x4a8,100,False),
    (0x70,'VoiceVSlider',0x447808,0x447828,HYP+0x4b0,100,False),
    (0x80,'SEVSlider',0x4478a4,0x4478c4,HYP+0x4b8,100,False),
    (0x90,'RearVSlider',0x447940,0x447960,HYP+0x4c8,100,False),
    (0xb8,'SpeedSlider',0x447ab8,0x447adc,0x5fd10c,100,True),
    (0xc8,'MesBoxSlider',0x447c10,0x447c30,0x5fd104,100,False),
    (0xd8,'ASkipSlider',0x447cd0,0x447cf0,0x5fd110,5000,False),
    (0xfc,'MainVSlider',0x447e28,0x447e48,0x5fd118,100,False),
    (0x10c,'KeyVSlider',0x447ec4,0x447ee4,0x5fd11c,100,False),
)
_SLIDER_FORM, _SLIDER_PANEL, _SLIDER_VEC = 0x735000,0x736000,0x737000
_SLIDER_CONTROLS = tuple(0x740000+i*0x1000 for i in range(9))


def _slider_sample():
    vmt=0x58bb64
    rows=_ctl_sample()+census_memory()+_ctl_rtti(_SLIDER_FORM,vmt,'TConfigMenu',
                    tuple((o,n) for o,n,*_ in _SLIDER_SPECS),_SLIDER_SPECS[0][2])
    rows += [(vmt-0x28,u32(0x168)),(vmt+0x540,u32(0x5c9d20)),
             (0x5c9d20-0x4c,u32(0x5c9d20)),(0x5c9d20-0x28,u32(0x148)),
             (0x5dc768,u32(0x58b354)),(0x58b354,u32(_SLIDER_FORM)),(_SLIDER_FORM+0x50,u32(_SLIDER_PANEL)),
             (0x5c9d20+0x48,u32(0x4d4bf0)),(0x5c9d20+0x44,u32(0x4d4bc0)),(0x5c9d20+0x4c,u32(0x4d4c28)),
             (0x4d87e0,[0xff,0x53,0x48]),(0x4d8330,[0xff,0x53,0x44]),(0x4d8899,[0xff,0x53,0x4c])]
    rows += component(ROOT,0x5c9d20,0,(0,0,640,480),children=(ROOT_MEMBERS,_SLIDER_PANEL))
    rows += component(_SLIDER_PANEL,0x5c9d20,ROOT,(0,0,640,480),children=(_SLIDER_VEC,*_SLIDER_CONTROLS))
    rows += [(ROOT+0x27,[0,0]),(_SLIDER_PANEL+0x27,[0,0]),(ROOT+0x58,u32(0)),(_SLIDER_PANEL+0x58,u32(0))]
    methods=bytearray(struct.pack('<H',2*len(_SLIDER_SPECS)))
    for i,(offset,field,down,move,store,maximum,inverse) in enumerate(_SLIDER_SPECS):
        sender=_SLIDER_CONTROLS[i]
        for addr,suffix in ((down,'MouseDown'),(move,'MouseMove')):
            name=(field+suffix).encode('ascii')
            method=struct.pack('<I',addr)+bytes([len(name)])+name
            methods+=struct.pack('<H',len(method)+2)+method
        rows += component(sender,0x5c9d20,_SLIDER_PANEL,(40,30+i*40,117,15),children=(0,))
        initial=maximum//2
        rows += [(sender+0x28,[0]),(sender+0x51,[0]),(sender+0x58,u32(0)),(_SLIDER_FORM+offset,u32(sender)),
                 (sender+0xe0,u32(down)),(sender+0xe4,u32(_SLIDER_FORM)),
                 (sender+0xd8,u32(move)),(sender+0xdc,u32(_SLIDER_FORM)),
                 (sender+0xe8,u32(0)),(sender+0xec,u32(0)),(sender+0xb0,u32(0)),
                 (store,u32(initial)),(sender+0xc,u32(maximum-initial if inverse else initial))]
    # The generated table does not overlap the generated class-name token.
    method_table=0x58bb64+0xa00
    rows += [(vmt-0x34,u32(method_table)),(method_table,list(methods))]
    return rows


def _repeat_config_sample():
    rows=_slider_sample()
    vmt=0x58bb64
    # Generated field slots and synthetic Anime method, with the
    # independently documented ASkip left-arrow handler address.
    # These are dynamic published identities, not recovered PE fields.
    names=((0x110,'AnimeON',0x421000,0x75a000,(250,60,70,24)),
           (0x114,'ASkipBtnL',0x447c64,0x75b000,(250,100,70,24)))
    def short(name):return bytes([len(name)])+name.encode('ascii')
    cls,slots,table,mt=vmt+0x500,vmt+0x540,vmt+0x300,vmt+0xa00
    fields=b''.join(struct.pack('<IH',o,0)+short(n) for o,n,*_ in _SLIDER_SPECS)
    fields+=b''.join(struct.pack('<IH',o,1)+short(n) for o,n,*_ in names)
    methods=[]
    for _,n,down,move,*_ in _SLIDER_SPECS:
        methods.extend(((down,n+'MouseDown'),(move,n+'MouseMove')))
    methods.extend((cb,n+'Click') for _,n,cb,_,_ in names)
    methoddata=bytearray(struct.pack('<H',len(methods)))
    for cb,n in methods:
        entry=struct.pack('<I',cb)+short(n)
        methoddata+=struct.pack('<H',len(entry)+2)+entry
    rows.extend(((table,list(struct.pack('<HI',len(_SLIDER_SPECS)+len(names),cls)+fields)),
                 (cls,list(struct.pack('<HII',2,slots,slots+4))),
                 (slots,u32(0x5c9d20)),(slots+4,u32(0x5c9e94)),(mt,list(methoddata))))
    members=(*_SLIDER_CONTROLS,*(r[3] for r in names))
    rows+=component(_SLIDER_PANEL,0x5c9d20,ROOT,(0,0,640,480),children=(_SLIDER_VEC,*members))
    rows.extend(((_SLIDER_PANEL+0x27,[0,0]),(_SLIDER_PANEL+0x58,u32(0))))
    for o,_,cb,sender,bounds in names:
        rows+=component(sender,0x5c9e94,_SLIDER_PANEL,bounds,callback=cb,children=(0,))
        rows.extend(((sender+0xb4,u32(_SLIDER_FORM)),(_SLIDER_FORM+o,u32(sender)),
                     (sender+0x28,[0]),(sender+0x51,[0]),(sender+0x58,u32(0)),(sender+0xc,u32(0))))
    return rows,names,members


@unittest.skipUnless(shutil.which('node'), 'Node is required for native pump controls')
class HySliderCatalogTests(unittest.TestCase):
    def run_drag(self, *steps, rows=()):
        return run(*steps,controls=True,controlProjection=True,controlDrag=True,rows=_slider_sample()+list(rows))

    @staticmethod
    def lease(i):
        sender=_SLIDER_CONTROLS[i];name='tconfigmenu.'+_SLIDER_SPECS[i][1].lower()
        return (_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                _ctl_rpc('watchControlClick',1,name),_ctl_pump(),_ctl_rpc('controlPoint',1),
                _ctl_pump(between=((ROOT+0x58,u32(_SLIDER_PANEL)),(_SLIDER_PANEL+0x58,u32(sender)),
                                   (HYP+0x32c,u32(71)),(HYP+0x330,u32(37+i*40)))),
                _ctl_rpc('controlHit',1))

    @staticmethod
    def event(i,phase,**override):
        sender=_SLIDER_CONTROLS[i]
        _,_,_,_,store,maximum,inverse=_SLIDER_SPECS[i]
        phase_info={"down":(0x4d4bf0,0x4d87e3,0,8,31),
                    "move":(0x4d4bc0,0x4d8333,8,85,85),
                    "up": (0x4d4c28,0x4d889c,0,0,85)}
        site,caller,edx,ecx,x=phase_info[phase]
        held=phase!='up'
        captures=tuple((p+0x54,u32(sender if held else 0)) for p in (ROOT,_SLIDER_PANEL,sender))
        before=(*captures,(sender+0x51,[int(held)]),(STACK+4,u32(7)),(STACK+8,u32(x)))
        value=(maximum//4 if phase=='down' else maximum*3//4)
        stored=maximum-value if inverse else value
        between=((store,u32(stored)),(sender+0xc,u32(maximum-stored if inverse else stored))) if held else ()
        return {**dict(site=site,caller=caller,sender=sender,esp=STACK,edx=edx,ecx=ecx,thread=17,
                       before=before,between=between),**override}

    @staticmethod
    def drag_pump(i,stage,event):
        if stage=='move':
            return _ctl_pump(moves=(_ctl_move(125,37+i*40,drags=[event]),))
        return _ctl_pump(drags=[event])

    def test_all_nine_native_panel_pairs_close_actual_held_gesture(self):
        for i,(_,field,_,_,_,maximum,inverse) in enumerate(_SLIDER_SPECS):
            with self.subTest(field=field):
                action='tconfigmenu.'+field.lower()
                got=self.run_drag(*self.lease(i),_ctl_pump(drags=[self.event(i,'down')]),
                    _ctl_rpc('controlDragPhase',1,'pressed'),self.drag_pump(i,'move',self.event(i,'move')),
                    _ctl_rpc('controlDragPhase',1,'moved'),_ctl_pump(drags=[self.event(i,'up')]),
                    _ctl_rpc('controlClickResult'),_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'))
                self.assertTrue(got['ready'])
                self.assertEqual(set(got['sites']),{0x4d4b20,0x4d4bf0,0x4d4bc0,0x4d4c28,0x4d82e4,0x4d8408,0x4d8800,PUMP})
                self.assertEqual(len(got['returns'][1]['drags']),9)
                before=next(row for row in got['returns'][1]['config_values'] if row['name']==action)
                self.assertEqual(before,dict(name=action,value=maximum//2,maximum=maximum,inverse=inverse))
                self.assertEqual(got['returns'][3]['point'],[71,37+i*40])
                self.assertEqual(got['returns'][3]['drag_point'],[125,37+i*40])
                self.assertEqual(got['returns'][4:7],[True,True,True])
                values=dict(kind='drag',before=maximum//2,down=maximum*3//4 if inverse else maximum//4,
                            move=maximum//4 if inverse else maximum*3//4,maximum=maximum,inverse=inverse)
                self.assertEqual(got['returns'][7],dict(id=action,generation=1,status='native_drag_observed',
                                                          host_attributed=False,successor='unobserved',values=values))
                self.assertEqual(got['returns'][-1]['generation'],2)
                after=next(row for row in got['returns'][-1]['config_values'] if row['name']==action)
                self.assertEqual(after,dict(name=action,value=values['move'],maximum=maximum,inverse=inverse))

    @classmethod
    def root_drag_edge(cls,i,phase,*,pending=False,edge=None,event=None,outside=False,extra=()):
        y=37+i*40
        e=cls.event(i,phase) if event is None else event
        ordinary=_ctl_edge(phase,x=71 if phase=='down' else 125,y=y,drags=[] if outside else [e])
        if edge: ordinary.update(edge)
        return dict(_ctl_pump((HYP+0x388,u32(1)),between=((HYP+0x388,u32(int(pending))),),
            drags=[e] if outside else []),controlEdges=[ordinary,*extra])

    def returned_pending_release(self,i,before=None,move_value=None,*,supplemental_hover=False):
        _,_,_,_,store,maximum,inverse=_SLIDER_SPECS[i];sender=_SLIDER_CONTROLS[i]
        initial=maximum//2 if before is None else before
        rows=((store,u32(initial)),(sender+0xc,u32(maximum-initial if inverse else initial)))
        move=self.event(i,'move')
        if move_value is not None:
            move={**move,'between':((store,u32(move_value)),(sender+0xc,u32(maximum-move_value if inverse else move_value)))}
        release=self.release_with_hover(i,pending=True) if supplemental_hover else self.root_drag_edge(i,'up',pending=True)
        if supplemental_hover:
            rows=(*rows,(0x4d83f5,[0xff,0x53,0x44]))
        return self.run_drag(*self.lease(i),self.root_drag_edge(i,'down'),_ctl_rpc('controlDragPhase',1,'pressed'),
            self.drag_pump(i,'move',move),_ctl_rpc('controlDragPhase',1,'moved'),
            release,_ctl_rpc('controlClickResult',True),
            _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_pump((HYP+0x388,u32(0))),_ctl_rpc('controlView'),rows=rows)

    def test_all_nine_returned_root_release_preserves_value_with_pending_native_record(self):
        # A returned exact terminal Up is not invalidated by a later
        # queued record. The fresh semantic successor still needs its
        # own independently closed idle pump before publication.
        for i,(_,field,_,_,_,maximum,inverse) in enumerate(_SLIDER_SPECS):
            with self.subTest(field=field):
                action='tconfigmenu.'+field.lower()
                got=self.returned_pending_release(i)
                self.assertTrue(got['ready'],got)
                self.assertEqual(got['returns'][4:7],[True,True,True],got)
                values=dict(kind='drag',before=maximum//2,down=maximum*3//4 if inverse else maximum//4,
                            move=maximum//4 if inverse else maximum*3//4,maximum=maximum,inverse=inverse)
                self.assertEqual(got['returns'][7],dict(id=action,generation=1,status='native_drag_observed',
                    host_attributed=False,successor='unobserved',values=values),got)
                self.assertEqual(got['returns'][-3:-1],[True,None],got)
                settled=got['returns'][-1]
                self.assertEqual(settled['generation'],2,got)
                self.assertEqual(next(x for x in settled['config_values'] if x['name']==action)['value'],values['move'],got)

    def test_pending_terminal_release_never_substitutes_for_same_root_and_leaf_return(self):
        good=self.event(0,'up');sender=_SLIDER_CONTROLS[0];store=_SLIDER_SPECS[0][4]
        cases={
            'root_wrong_point':self.root_drag_edge(0,'up',pending=True,edge={'x':124}),
            'root_foreign':self.root_drag_edge(0,'up',pending=True,edge={'root':_SLIDER_PANEL}),
            'root_wrong_thread':self.root_drag_edge(0,'up',pending=True,edge={'thread':18}),
            'root_unconsumed':self.root_drag_edge(0,'up',pending=True,edge={'consumed':False}),
            'root_unreturned':self.root_drag_edge(0,'up',pending=True,edge={'unclosed':True}),
            'leaf_outside_root':self.root_drag_edge(0,'up',pending=True,outside=True),
            'root_duplicate':self.root_drag_edge(0,'up',pending=True,extra=(_ctl_edge('up',x=125,y=37),)),
            'leaf_unreturned':self.root_drag_edge(0,'up',pending=True,event={**good,'unclosed':True}),
            'leaf_wrong_point':self.root_drag_edge(0,'up',pending=True,event={**good,'before':(*good['before'],(STACK+8,u32(84)))}),
            'leaf_capture_aba':self.root_drag_edge(0,'up',pending=True,event={**good,
                 'before':(*good['before'],(ROOT+0x54,u32(sender))), 'between':((ROOT+0x54,u32(0)),)}),
            'leaf_binding_aba':self.root_drag_edge(0,'up',pending=True,event={**good,
                 'before':(*good['before'],(sender+0xb0,u32(0x421000))), 'between':((sender+0xb0,u32(0)),)}),
            'leaf_value_changed':self.root_drag_edge(0,'up',pending=True,event={**good,
                 'between':((store,u32(76)),(sender+0xc,u32(76)))}),
            'leaf_wrong_caller':self.root_drag_edge(0,'up',pending=True,event={**good,'caller':0x4d8d38}),
            'leaf_return_capture_aba':dict(self.root_drag_edge(0,'up',pending=True,event={**good,
                 'between':((ROOT+0x54,u32(sender)),)}),between=((HYP+0x388,u32(1)),(ROOT+0x54,u32(0)))),
            'close_capture_changed':dict(self.root_drag_edge(0,'up',pending=True),
                 between=((HYP+0x388,u32(1)),(ROOT+0x54,u32(sender)))),
            'close_value_changed':dict(self.root_drag_edge(0,'up',pending=True),
                 between=((HYP+0x388,u32(1)),(store,u32(76)),(sender+0xc,u32(76)))),
        }
        reasons={'leaf_unreturned':'up_unclosed','leaf_wrong_point':'up_entry_input',
            'leaf_capture_aba':'up_entry_capture','leaf_binding_aba':'up_entry_capture',
            'leaf_value_changed':'up_changed_value','leaf_wrong_caller':'up_entry_scope',
            'leaf_return_capture_aba':'up_return_capture','close_capture_changed':'up_close_capture',
            'close_value_changed':'up_close_value'}
        for label,release in cases.items():
            with self.subTest(label=label):
                got=self.run_drag(*self.lease(0),self.root_drag_edge(0,'down'),_ctl_rpc('controlDragPhase',1,'pressed'),
                    self.drag_pump(0,'move',self.event(0,'move')),_ctl_rpc('controlDragPhase',1,'moved'),
                    release,_ctl_rpc('controlClickResult',True))
                self.assertTrue(got['ready'],got)
                self.assertEqual(got['returns'][4:7],[True,True,True],got)
                receipt=got['returns'][-1]
                self.assertNotEqual((receipt or {}).get('status'),'native_drag_observed',got)
                self.assertEqual(receipt['drag_refusal'],reasons.get(label,'close_pending_input'),got)
        # Pending input after genuine Down/Move is still not an idle
        # continuation gate; the terminal exception cannot grant them.
        for phase in ('down','move'):
            with self.subTest(phase=phase):
                down=self.root_drag_edge(0,'down',pending=phase=='down')
                move=self.drag_pump(0,'move',self.event(0,'move'))
                if phase=='move':move=dict(move,between=((HYP+0x388,u32(1)),))
                got=self.run_drag(*self.lease(0),down,_ctl_rpc('controlDragPhase',1,'pressed'),
                    move,_ctl_rpc('controlDragPhase',1,'moved'),_ctl_rpc('controlClickResult',True))
                self.assertIs(got['returns'][5 if phase=='down' else 6],False,got)
                self.assertEqual(got['returns'][-1]['drag_refusal'],'close_pending_input',got)

    def test_slider_audio_anchors_actual_down_and_fresh_closed_config_successor(self):
        before = {"channel":"ui_se","source":"syssefixture","phase":"before"}
        after = {"channel":"bgm","source":"track14","phase":"after"}
        for bad in (False, True):
            with self.subTest(bad=bad):
                down=dict(_ctl_pump(drags=[self.event(0,"down")]),
                          audioBefore=[{"retval":0 if bad else 1}],audioAfter=[{"channel":"bgm"}])
                got=run(*self.lease(0),down,_ctl_rpc("controlDragPhase",1,"pressed"),
                        self.drag_pump(0,"move",self.event(0,"move")),_ctl_rpc("controlDragPhase",1,"moved"),
                        _ctl_pump(drags=[self.event(0,"up")]),_ctl_rpc("controlClickResult"),
                        _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"),
                        _ctl_rpc("controlAudioResult",1,2),_ctl_rpc("controlAudioResult",1,2),
                        controls=True,controlProjection=True,controlDrag=True,audioStarts=True,
                        rows=_slider_sample()+_audio_control_memory())
                self.assertTrue(got["ready"],got)
                self.assertEqual(got["returns"][-3]["generation"],2,got)
                self.assertEqual(got["returns"][-2], {"generation":1,"successor_generation":2,
                    **({"status":"unverified"} if bad else {"status":"observed","starts":[before,after]})},got)
                self.assertIsNone(got["returns"][-1],got)
                self.assertEqual(got["returns"][7]["status"],"native_drag_observed",got)

    def test_unavailable_optional_drag_keeps_all_typed_readback_ids_and_no_click_authority(self):
        action='tconfigmenu.bgmvslider'
        for settings,mutated,detached in (({},[(0x4d87e0,[0])],[]),
            ({'dragAttach':'missing'},[],[0x4d4bf0]),({'dragAttach':'throw'},[],[0x4d4bf0]),
            ({'dragFlush':True},[],[0x4d4bf0,0x4d4bc0,0x4d4c28])):
            with self.subTest(settings=settings,mutated=mutated):
                out=run(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                    _ctl_rpc('watchControlClick',1,action),controls=True,controlProjection=True,controlDrag=True,
                    rows=_slider_sample()+mutated,**settings)
                self.assertTrue(out['ready'],out)
                self.assertEqual(out.get('dragDetached',[]),detached,out)
                view=out['returns'][1]
                self.assertEqual(len(view['candidates']),9,out)
                self.assertEqual(len(view['config_values']),9,out)
                self.assertNotIn('drags',view,out)
                self.assertFalse(out['returns'][-1],out)
                self.assertEqual(next(x for x in view['config_values'] if x['name']==action)['value'],50)

    def test_drag_leaf_move_without_exact_ordinary_root_motion_is_not_consumed(self):
        for move in (_ctl_pump(drags=[self.event(0,'move')]),
                     _ctl_pump(moves=(_ctl_move(126,37,drags=[self.event(0,'move')]),)),
                     _ctl_pump(moves=(_ctl_move(125,37,drags=[self.event(0,'move')],consumed=False),))):
            with self.subTest(move=move):
                out=self.run_drag(*self.lease(0),_ctl_pump(drags=[self.event(0,'down')]),move,
                    _ctl_rpc('controlDragPhase',1,'moved'),_ctl_pump(drags=[self.event(0,'up')]),
                    _ctl_rpc('controlClickResult'))
                self.assertEqual(out['returns'][-2:],[False,None],out)

    def test_drag_wrong_dispatch_or_capture_cannot_become_click_or_value(self):
        for phase,mutation in (('down',{'caller':0x4d889c}),('down',{'unclosed':True}),
                               ('move',{'caller':0x4d83f8}),('move',{'edx':0}),('move',{'thread':18}),
                               ('up',{'caller':0x4d8d38}),('up',{'unclosed':True})):
            with self.subTest(phase=phase,mutation=mutation):
                events=[]
                for stage in ('down','move','up'):
                    event=self.event(0,stage)
                    if stage==phase:event.update(mutation)
                    events.append(self.drag_pump(0,stage,event))
                got=self.run_drag(*self.lease(0),*events,_ctl_rpc('controlClickResult'))
                self.assertIsNone(got['returns'][-1])
        # A valid bridge alone cannot stand in for the selected captured
        # leaf, its exact local coordinates or one closed dispatch.
        down=self.event(0,'down')
        bad_capture=dict(down,before=(*down['before'],(ROOT+0x54,u32(_SLIDER_CONTROLS[1]))))
        bad_point=dict(down,before=(*down['before'],(STACK+8,u32(32))))
        for calls in ((bad_capture,),(bad_point,),(down,down)):
            with self.subTest(calls=len(calls),before=calls[0]['before'][-1]):
                got=self.run_drag(*self.lease(0),_ctl_pump(drags=calls),
                    self.drag_pump(0,'move',self.event(0,'move')),_ctl_pump(drags=[self.event(0,'up')]),
                    _ctl_rpc('controlClickResult'))
                self.assertIsNone(got['returns'][-1])
        # Both published method pairs and actual readback are required.
        for update in (((_SLIDER_CONTROLS[0]+0xdc,u32(0)),),((_SLIDER_CONTROLS[0]+0xc,u32(99)),)):
            got=self.run_drag(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),rows=update)
            self.assertNotIn('tconfigmenu.bgmvslider',got['returns'][-1]['candidates'])


    @classmethod
    def terminal_hover(cls,i,**override):
        # Exact ordinary idle VMT+44 return of the already selected panel
        # after the nested Up leaf returned. Do not rewrite capture/pressed
        # or the stored value to synthesize a successful release.
        return cls.event(i,"move",**({"caller":0x4d83f8,"edx":0,
            "before":((STACK+4,u32(7)),),"between":()}|override))

    @classmethod
    def release_with_hover(cls,i,*,pending=False,hover=None,edge=None,up=None,after=False,extra=()):
        release=cls.root_drag_edge(i,"up",pending=pending,edge=edge,event=up,extra=extra)
        leaf=cls.terminal_hover(i) if hover is None else hover
        if after:
            release["drags"]=[leaf]
        else:
            release["controlEdges"][0]["drags"].append(leaf)
        return release

    def test_all_nine_actual_terminal_idle_hover_keeps_one_returned_up_and_fresh_successor(self):
        for i,(_,field,_,_,_,maximum,inverse) in enumerate(_SLIDER_SPECS):
            for pending in (False,True):
                with self.subTest(field=field,pending=pending):
                    name="tconfigmenu."+field.lower()
                    release=self.release_with_hover(i,pending=pending)
                    got=self.run_drag(*self.lease(i),self.root_drag_edge(i,"down"),
                        _ctl_rpc("controlDragPhase",1,"pressed"),
                        self.drag_pump(i,"move",self.event(i,"move")),
                        _ctl_rpc("controlDragPhase",1,"moved"),release,
                        _ctl_rpc("controlClickResult",True),
                        _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"),
                        _ctl_pump((HYP+0x388,u32(0))),_ctl_rpc("controlView"),
                        rows=[(0x4d83f5,[0xff,0x53,0x44])])
                    self.assertEqual(got["returns"][4:7],[True,True,True],got)
                    values=dict(kind="drag",before=maximum//2,down=maximum*3//4 if inverse else maximum//4,
                        move=maximum//4 if inverse else maximum*3//4,maximum=maximum,inverse=inverse)
                    self.assertEqual(got["returns"][7],dict(id=name,generation=1,status="native_drag_observed",
                        host_attributed=False,successor="unobserved",values=values),got)
                    self.assertTrue(got["returns"][-3],got)
                    if pending:
                        self.assertIsNone(got["returns"][-2],got)
                    else:
                        self.assertEqual(got["returns"][-2]["generation"],2,got)
                    closed=got["returns"][-1]
                    self.assertEqual(closed["generation"],2,got)
                    self.assertEqual(next(x for x in closed["config_values"] if x["name"]==name)["value"],values["move"],got)

    def test_terminal_idle_hover_never_spends_foreign_changed_or_unclosed_root_or_leaf(self):
        sender=_SLIDER_CONTROLS[0];store=_SLIDER_SPECS[0][4];up=self.event(0,"up")
        hover=self.terminal_hover(0)
        anchor=[(0x4d83f5,[0xff,0x53,0x44])]
        cases={
            "foreign_sender":(self.release_with_hover(0,hover={**hover,"sender":_SLIDER_CONTROLS[1]}),
                              "move_entry_hover_after_leaf_up_other_sender"),
            "foreign_thread":(self.release_with_hover(0,hover={**hover,"thread":18}),"move_entry_thread"),
            "held_caller":(self.release_with_hover(0,hover={**hover,"caller":0x4d8333}),"move_entry_prior_after_leaf_up"),
            "after_root":(self.release_with_hover(0,after=True),"move_entry_hover_after_root_up"),
            "active_leaf_up":(self.release_with_hover(0,up={**up,"unclosed":True}),"move_entry_hover_during_leaf_up"),
            "wrong_root":(self.release_with_hover(0,edge={"root":_SLIDER_PANEL}),"move_entry_hover_caller"),
            "wrong_root_point":(self.release_with_hover(0,edge={"x":124}),"move_entry_hover_caller"),
            "wrong_root_thread":(self.release_with_hover(0,edge={"thread":18}),"move_entry_hover_caller"),
            "left_shift":(self.release_with_hover(0,hover={**hover,"edx":8}),"terminal_hover_entry_input"),
            "wrong_x":(self.release_with_hover(0,hover={**hover,"ecx":84}),"terminal_hover_entry_input"),
            "wrong_y":(self.release_with_hover(0,hover={**hover,"before":((STACK+4,u32(6)),)}),"terminal_hover_entry_input"),
            "invalid_stack":(self.release_with_hover(0,hover={**hover,"esp":0x10}),"terminal_hover_entry_input"),
            "deadline":(self.release_with_hover(0,hover={**hover,"advance":6001}),"terminal_hover_entry_scope"),
            "foreign_return_thread":(self.release_with_hover(0,hover={**hover,"closeThread":18}),"terminal_hover_return_scope"),
            "unreturned_hover":(self.release_with_hover(0,hover={**hover,"unclosed":True}),"terminal_hover_unclosed"),
            "unreturned_root":(self.release_with_hover(0,edge={"unclosed":True}),"terminal_hover_unclosed"),
            "unconsumed_root":(self.release_with_hover(0,edge={"consumed":False}),"terminal_hover_unclosed"),
            "duplicate_root":(self.release_with_hover(0,extra=(_ctl_edge("up",x=125,y=37),)),"terminal_hover_unclosed"),
        }
        outside=self.root_drag_edge(0,"up",outside=True)
        outside["drags"].append(hover)
        cases["leaf_outside_root"]=(outside,"move_entry_hover_up_unqualified")
        duplicate=self.release_with_hover(0)
        duplicate["controlEdges"][0]["drags"].append(hover)
        cases["duplicate_hover"]=(duplicate,"terminal_hover_entry_scope")
        for phase,changed,restored,gate in (
            ("entry",((ROOT+0x54,u32(sender)),),((ROOT+0x54,u32(0)),),"capture"),
            ("entry",((sender+0x51,[1]),),((sender+0x51,[0]),),"capture"),
            ("entry",((sender+0xd8,u32(0)),),((sender+0xd8,u32(_SLIDER_SPECS[0][3])),),"capture"),
            ("entry",((store,u32(76)),(sender+0xc,u32(76))),
                     ((store,u32(75)),(sender+0xc,u32(75))),"value"),
            ("entry",((OWNER+8,u32(18)),),((OWNER+8,u32(17)),),"scope"),
            ("return",((ROOT+0x54,u32(sender)),),((ROOT+0x54,u32(0)),),"capture"),
            ("return",((sender+0xd8,u32(0)),),((sender+0xd8,u32(_SLIDER_SPECS[0][3])),),"capture"),
            ("return",((store,u32(76)),(sender+0xc,u32(76))),
                      ((store,u32(75)),(sender+0xc,u32(75))),"value"),
            ("return",((OWNER+8,u32(18)),),((OWNER+8,u32(17)),),"scope")):
            # A defect at either exact callback boundary cannot be
            # laundered by restoring it before the later root/pump closes.
            if phase=="entry":
                altered={**hover,"before":(*hover["before"],*changed),"between":restored}
                release=self.release_with_hover(0,hover=altered)
            else:
                release=self.release_with_hover(0,hover={**hover,"between":changed})
                release["between"]=(*release["between"],*restored)
            cases[f"{phase}_aba_{changed[0][0]}"]=(release,f"terminal_hover_{phase}_{gate}")
        for label,(release,gate) in cases.items():
            with self.subTest(label=label):
                got=self.run_drag(*self.lease(0),self.root_drag_edge(0,"down"),
                    _ctl_rpc("controlDragPhase",1,"pressed"),self.drag_pump(0,"move",self.event(0,"move")),
                    _ctl_rpc("controlDragPhase",1,"moved"),release,_ctl_rpc("controlClickResult",True),rows=anchor)
                self.assertEqual(got["returns"][4:7],[True,True,True],got)
                receipt=got["returns"][-1]
                self.assertEqual(receipt["drag_refusal"],gate,got)
                self.assertNotIn("values",receipt,got)

    def test_optional_idle_call_shape_never_vetoes_existing_drag_or_guesses_another_caller(self):
        for code,qualifies in ((None,False),([0xff,0x53,0x48],False),([0xff,0x54,0x44],False),
                               ([0xff,0x52,0x44],True)):
            with self.subTest(code=code):
                rows=[] if code is None else [(0x4d83f5,code)]
                for supplemental in (False,True):
                    release=self.release_with_hover(0) if supplemental else self.root_drag_edge(0,"up")
                    got=self.run_drag(*self.lease(0),self.root_drag_edge(0,"down"),
                        _ctl_rpc("controlDragPhase",1,"pressed"),self.drag_pump(0,"move",self.event(0,"move")),
                        _ctl_rpc("controlDragPhase",1,"moved"),release,_ctl_rpc("controlClickResult",True),rows=rows)
                    self.assertTrue(got["ready"],got)
                    if supplemental and not qualifies:
                        self.assertEqual(got["returns"][-1]["drag_refusal"],"move_entry_hover_after_leaf_up",got)
                    else:
                        self.assertEqual(got["returns"][-1]["status"],"native_drag_observed",got)

    def test_terminal_idle_hover_does_not_replace_down_audio_anchor_or_fresh_successor(self):
        before={"channel":"ui_se","source":"syssefixture","phase":"before"}
        after={"channel":"bgm","source":"track14","phase":"after"}
        for unknown in (False,True):
            with self.subTest(unknown=unknown):
                down=dict(self.root_drag_edge(0,"down"),audioBefore=[{"retval":0 if unknown else 1}])
                release=dict(self.release_with_hover(0,pending=True),audioAfter=[{"channel":"bgm"}])
                got=run(*self.lease(0),down,_ctl_rpc("controlDragPhase",1,"pressed"),
                        self.drag_pump(0,"move",self.event(0,"move")),_ctl_rpc("controlDragPhase",1,"moved"),
                        release,_ctl_rpc("controlClickResult"),_ctl_rpc("requestControlView"),
                        _ctl_pump(),_ctl_rpc("controlView"),_ctl_rpc("controlAudioResult",1,2),
                        _ctl_pump((HYP+0x388,u32(0))),_ctl_rpc("controlView"),
                        _ctl_rpc("controlAudioResult",1,2),_ctl_rpc("controlAudioResult",1,2),
                        controls=True,controlProjection=True,controlDrag=True,audioStarts=True,
                        rows=_slider_sample()+_audio_control_memory()+[(0x4d83f5,[0xff,0x53,0x44])])
                self.assertEqual(got["returns"][7]["status"],"native_drag_observed",got)
                self.assertIsNone(got["returns"][-5],got)
                self.assertIsNone(got["returns"][-4],got)
                self.assertEqual(got["returns"][-3]["generation"],2,got)
                self.assertEqual(got["returns"][-2],{"generation":1,"successor_generation":2,
                    **({"status":"unverified"} if unknown else {"status":"observed","starts":[before,after]})},got)
                self.assertIsNone(got["returns"][-1],got)

    def test_terminal_release_followed_by_native_move_distinguishes_actual_first_failed_scope(self):
        # #741 reaches this terminal phase: the host reads the detailed
        # refusal only after a successful closed pressed + moved gate and
        # an actual ordinary Up. Neither extra callback earns a receipt.
        for i in range(len(_SLIDER_SPECS)):
            for where in ("inside_up","after_up"):
                stage="after_leaf_up" if where=="inside_up" else "after_root_up"
                for caller,gate in ((0x4d83f8,"move_entry_hover_"+stage),
                                    (0x4d8333,"move_entry_prior_"+stage)):
                    with self.subTest(field=_SLIDER_SPECS[i][1],where=where,caller=caller):
                        release=self.root_drag_edge(i,"up")
                        # Generated ordinary idle bridge at the exact endpoint
                        # after the selected captured Up clears pressed/capture.
                        # The alternative held caller is invalid in this scope.
                        extra=self.event(i,"move",caller=caller,edx=0,
                            before=self.event(i,"up")["before"],between=())
                        if where=="inside_up":
                            release["controlEdges"][0]["drags"].append(extra)
                        else:
                            release["drags"]=[extra]
                        got=self.run_drag(*self.lease(i),self.root_drag_edge(i,"down"),
                            _ctl_rpc("controlDragPhase",1,"pressed"),
                            self.drag_pump(i,"move",self.event(i,"move")),
                            _ctl_rpc("controlDragPhase",1,"moved"),release,
                            _ctl_rpc("controlClickResult",True))
                        self.assertEqual(got["returns"][4:7],[True,True,True],got)
                        receipt=got["returns"][-1]
                        self.assertEqual({k:receipt[k] for k in ("refused","down","capture","up","bridge")},
                            dict(refused="pump_unclosed",down="consumed",capture="flat",up="consumed",bridge="not_applicable"),got)
                        self.assertEqual(receipt["drag_refusal"],gate,got)
                        self.assertNotIn("values",receipt)
        # The finite caller classification does not grant the same-window
        # sibling's hover, or any callback from a foreign thread.
        for mutation,gate in (({"sender":_SLIDER_CONTROLS[1]},"move_entry_hover_after_leaf_up_other_sender"),
                              ({"thread":18},"move_entry_thread")):
            with self.subTest(mutation=mutation):
                release=self.root_drag_edge(0,"up")
                release["controlEdges"][0]["drags"].append(dict(self.event(0,"move",caller=0x4d83f8,edx=0,
                    before=self.event(0,"up")["before"],between=()),**mutation))
                got=self.run_drag(*self.lease(0),self.root_drag_edge(0,"down"),
                    _ctl_rpc("controlDragPhase",1,"pressed"),self.drag_pump(0,"move",self.event(0,"move")),
                    _ctl_rpc("controlDragPhase",1,"moved"),release,_ctl_rpc("controlClickResult",True))
                self.assertEqual(got["returns"][4:7],[True,True,True],got)
                self.assertEqual(got["returns"][-1]["drag_refusal"],gate,got)
                self.assertNotIn("values",got["returns"][-1])

    def test_terminal_move_scope_keeps_unjoined_unreturned_or_unconsumed_up_distinct(self):
        up=self.event(0,"up")
        hover=self.event(0,"move",caller=0x4d83f8,edx=0,before=up["before"],between=())
        held={**hover,"caller":0x4d8333}
        for case,extra,inside,gate in (
            ("active_leaf",hover,True,"move_entry_hover_during_leaf_up"),
            ("active_leaf",held,True,"move_entry_prior_during_leaf_up"),
            ("wrong_root",hover,True,"move_entry_hover_caller"),
            ("unconsumed_root",hover,False,"move_entry_hover_up_unqualified"),
            ("unconsumed_root",held,False,"move_entry_prior_up_unqualified"),
            ("no_root",hover,False,"move_entry_hover_caller"),
            ("leaf_outside_root",hover,False,"move_entry_hover_up_unqualified"),
            ("unreturned_root",hover,False,"move_entry_hover_after_leaf_up"),
            ("duplicate_root",hover,False,"move_entry_hover_up_unqualified"),
            ("foreign_sender",{**held,"sender":_SLIDER_CONTROLS[1]},True,
                "move_entry_prior_after_leaf_up_other_sender")):
            with self.subTest(case=case,gate=gate):
                edge={
                    "wrong_root":{"root":_SLIDER_PANEL},
                    "unconsumed_root":{"consumed":False},
                    "unreturned_root":{"unclosed":True},
                }.get(case)
                release=self.root_drag_edge(0,"up",edge=edge,
                    event={**up,"unclosed":True} if case=="active_leaf" else up,
                    outside=case=="leaf_outside_root",
                    extra=(_ctl_edge("up",x=125,y=37),) if case=="duplicate_root" else ())
                if case=="no_root":
                    release=_ctl_pump(drags=[up,extra])
                elif inside:
                    release["controlEdges"][0]["drags"].append(extra)
                else:
                    release.setdefault("drags",[]).append(extra)
                got=self.run_drag(*self.lease(0),self.root_drag_edge(0,"down"),
                    _ctl_rpc("controlDragPhase",1,"pressed"),self.drag_pump(0,"move",self.event(0,"move")),
                    _ctl_rpc("controlDragPhase",1,"moved"),release,_ctl_rpc("controlClickResult",True))
                self.assertEqual(got["returns"][4:7],[True,True,True],got)
                self.assertEqual(got["returns"][-1]["drag_refusal"],gate,got)
                self.assertNotIn("values",got["returns"][-1])

    def test_move_scope_detail_keeps_other_native_entry_failures_refused(self):
        for mutation,gate in (({"thread":18},"move_entry_thread"),
                              ({"caller":0x4d889c},"move_entry_caller"),
                              ({"advance":6001},"move_entry_deadline"),
                              ({"sender":_SLIDER_CONTROLS[1]},"move_entry_sender"),
                              ({"esp":0x10},"move_entry_stack")):
            with self.subTest(gate=gate):
                got=self.run_drag(*self.lease(0),self.root_drag_edge(0,"down"),
                    _ctl_rpc("controlDragPhase",1,"pressed"),
                    self.drag_pump(0,"move",self.event(0,"move",**mutation)),
                    _ctl_rpc("controlDragPhase",1,"moved"),_ctl_rpc("controlClickResult",True))
                self.assertEqual(got["returns"][-2],False,got)
                self.assertEqual(got["returns"][-1]["drag_refusal"],gate,got)
                self.assertNotIn("values",got["returns"][-1])
        for returned in (True,False):
            with self.subTest(previous_returned=returned):
                first=self.event(0,"move",unclosed=not returned)
                duplicate=self.event(0,"move")
                got=self.run_drag(*self.lease(0),self.root_drag_edge(0,"down"),
                    _ctl_rpc("controlDragPhase",1,"pressed"),
                    _ctl_pump(moves=(_ctl_move(125,37,drags=[first,duplicate]),)),
                    _ctl_rpc("controlDragPhase",1,"moved"),_ctl_rpc("controlClickResult",True))
                self.assertEqual(got["returns"][-2],False,got)
                self.assertEqual(got["returns"][-1]["drag_refusal"],
                    "move_entry_prior_move_"+("returned" if returned else "active"),got)
                self.assertNotIn("values",got["returns"][-1])

    def test_drag_closed_stationary_readback_is_an_observable_difference(self):
        # Never replace a valid readback by the requested pointer value.
        # A broken callback could consume a genuine gesture yet keep its
        # initial value. The shared explorer needs that difference.
        sender=_SLIDER_CONTROLS[0]
        store=_SLIDER_SPECS[0][4]
        unchanged=((store,u32(50)),(sender+0xc,u32(50)))
        got=self.run_drag(*self.lease(0),
            _ctl_pump(drags=[self.event(0,'down',between=unchanged)]),
            _ctl_rpc('controlDragPhase',1,'pressed'),
            self.drag_pump(0,'move',self.event(0,'move',between=unchanged)),
            _ctl_rpc('controlDragPhase',1,'moved'),
            _ctl_pump(drags=[self.event(0,'up')]),_ctl_rpc('controlClickResult'))
        self.assertEqual(got['returns'][-1]['values'],
            dict(kind='drag',before=50,down=50,move=50,maximum=100,inverse=False))


def _audio_control_memory():
    pins = [(0x419280,'558bec83c4cc535657'),(0x4173b4,'558bec83c4d0535657'),
        (0x4b1d6c,'538bd851881424'),(0x4b1df8,'538bd88a432484'),(0x4b2d24,'538bd856518814248a'),
        (0x4b2e80,'558bec83c4d8535657'),(0x4b1438,'518a502484d275'),
        (0x4b144b,'ff502485c07d0433c05ac3'),(0x4b0cd2,'89583885db74'),
        (0x4b1d99,'ff513085c07d0533c0'),(0x4b1de7,'ff513085c07d0533c0'),
        (0x4b2e21,'ff513085c07d0433c0'),(0x4b1e1a,'ff514885c07d0433c0'),
        (0x4b1e3a,'ff514885c07d0433c0'),(0x4b2ef0,'ff514885c07d1533c0'),
        (0x41932c,'ff513c8845d3'),(0x4193c3,'ff513c8845d3'),(0x4174dc,'ff513c8845d3'),
        (0x4b1db5,'ff52408bc3e8'),(0x4b2d4c,'ff52408bc3e8')]
    rows = [(p,list(bytes.fromhex(h))) for p,h in pins]
    for v,size,play,stop in [(0x5c3618,0x70,0x4b1d6c,0x4b1df8),(0x5c36bc,0x78,0x4b1d6c,0x4b1df8),
                            (0x5c34d0,0x250,0x4b2d24,0x4b2e80),(0x5c3574,0x258,0x4b2d24,0x4b2e80)]:
        rows += [(v-0x4c,u32(v)),(v-0x28,u32(size)),(v+0x3c,u32(play)),(v+0x40,u32(stop))]
    rows += [(HYP+off,u32(0)) for off in (0x3a0,0x3a4,0x3a8,0x3c8,0x3d8,0x3e8,0x400,0x404,0x408,0x41c)]
    rows += [(HYP+0x4d4,u32(0x782000)),(0x782000,u32(0x5c33a4)),
        (HYP+0x41c,u32(0x783000)),(HYP+0x3a4,u32(0x784000)),
        (0x781000,u32(16)),(0x781004,list(b'SysSEFixture.adp'))]
    for p,typ in [(0x783000,0x5c3618),(0x784000,0x5c34d0)]:
        rows += [(p,u32(typ)),(p+0x24,[1]),(p+0x38,u32(0x782000)),(p+0x3c,u32(0x785000))]
    return rows


def _audio_role_memory():
    rows=[(HYP+0x3c8,u32(0x790000)),(HYP+0x3d8,u32(0x791000))]
    for p,typ,com in [(0x790000,0x5c34d0,0x792000),(0x791000,0x5c3618,0x793000)]:
        rows += [(p,u32(typ)),(p+0x24,[1]),(p+0x38,u32(0x782000)),(p+0x3c,u32(com))]
    return rows


def _audio_rhythm_fixture():
    """Generated typed Perform successor, independent of audio/ordinary click."""
    unit,panel,sheet,scratch,vector,fp,sp=0x760000,0x766000,0x767000,0x768000,0x769000,0x76a100,0x76b100
    pins=[(address,list(bytes.fromhex(code))) for address,code in (
        (0x43e6c4,'558bec83c4c45356578bfa8bd8'), (0x4db194,'558bec81c404feffff5356578955908bd8'),
        (0x43f17c,'558bec81c45cffffff535657894df48955f8'), (0x41b6a5,'ff9380040000'),
        (0x41a21e,'e8710f0c00'), (0x4d4df4,'ff9340010000'))]
    pins.append((0x5c9d20+0x78,u32(0x4d4dc4)))
    active=[(0x5dc750,u32(0x5882d0)),(0x5882d0,u32(unit)),(unit,u32(0x589a78)),
        (unit+0x135,[3]),(unit+0x238,u32(0)),(unit+0x50,u32(panel)),(unit+0xa8,u32(sheet)),
        (unit+0x229,list(b'SR01')),(HYP+0x480,u32(0x43e6c4)),(HYP+0x484,u32(unit)),
        (HYP+0x31c,u32(scratch)),(ROOT_MEMBERS,u32(panel)),
        (sheet+0x140,u32(0x43f17c)),(sheet+0x144,u32(unit)),
        (scratch+0x34,[1]),(scratch+0x38,u32(640)),(scratch+0x3c,u32(480)),
        (scratch+0x42,[0,1]),(scratch+0x44,u32(1)),(fp-0x98,u32(HYP)),(fp-0xa4,u32(scratch))]
    active+=component(panel,0x5c9d20,ROOT,(0,0,640,480),children=(vector,sheet))
    active+=component(sheet,0x5c9d20,panel,(0,300,477,180),children=(0,))
    active += [(sp+4+4*i,u32(value)) for i,value in enumerate((50,100,3,4,5,6))]
    return pins,active


@unittest.skipUnless(shutil.which('node'), 'Node is required for native pump controls')
class HyControlCatalogTests(unittest.TestCase):
    _beta_hit = ((ROOT+0x58,u32(PANEL)), (PANEL+0x58,u32(FREE)), (HYP+0x32c,u32(88)), (HYP+0x330,u32(55)))
    _third_hit = ((ROOT+0x58,u32(FORM_PANEL_B)), (FORM_PANEL_B+0x58,u32(CTRL_ON_B)),
                  (HYP+0x32c,u32(51)), (HYP+0x330,u32(48)))

    def run_controls(self, *steps, rows=(), projection=False, **settings):
        return run(*steps, controls=True, controlProjection=projection, rows=_ctl_sample()+list(rows), **settings)

    def watch(self, *, id='tfixturea.beta'):
        return (_ctl_rpc('requestControlView'), _ctl_pump(), _ctl_rpc('controlView'),
                _ctl_rpc('watchControlClick',1,id), _ctl_rpc('controlPoint',1), _ctl_pump(), _ctl_rpc('controlPoint',1),
                _ctl_rpc('controlHit',1), _ctl_pump(between=self._beta_hit), _ctl_rpc('controlHit',1))

    def test_owned_audio_start_window_real_hooks_and_fresh_successor(self):
        before = {"channel":"ui_se","source":"syssefixture","phase":"before"}
        after = {"channel":"bgm","source":"track14","phase":"after"}
        for case in ("match", "empty", "unknown", "foreign", "unclosed", "failure", "stale"):
            with self.subTest(case=case):
                hover = [] if case=="empty" else [{"thread":18 if case=="foreign" else 17,
                    "retval":0 if case=="failure" else 1, "unclosed":case=="unclosed",
                    "before":[(0x781000,u32(16)),(0x781004,list(b'UnknownCueXX.adp'))] if case=="unknown" else []}]
                click = dict(_ctl_pump(clicks=(_ctl_click(),), between=((ROOT_MEMBERS,u32(FORM_PANEL_B)),)),
                    audioBefore=hover, audioAfter=[] if case=="empty" else [{"channel":"bgm"}])
                result = run(*self.watch(), click, _ctl_rpc('controlClickResult'),
                    _ctl_rpc('requestControlView'), _ctl_pump(), _ctl_rpc('controlView'),
                    _ctl_rpc('controlAudioResult',1,1 if case=="stale" else 2),
                    _ctl_rpc('controlAudioResult',1,2), _ctl_rpc('controlAudioResult',1,2),
                    controls=True,audioStarts=True, rows=_ctl_sample()+_audio_control_memory())
                self.assertTrue(result['ready'], result)
                got=result['returns'][-3:]
                expected={"generation":1,"successor_generation":2}
                if case in ("match", "empty", "stale"):
                    expected.update(status="observed",starts=[] if case=="empty" else [before,after])
                else: expected.update(status="unverified")
                self.assertEqual(got, [None,expected,None] if case=="stale" else [expected,None,None],result)

    def audio_passive_rhythm_episode(self, case="valid", shared_motion=None):
        pins,active=_audio_rhythm_fixture()
        # Close an ordinary actual callback, then a separately proven native
        # Perform paint. Refresh the retained empty generation on its next
        # real paint before the final immutable audio packet is requested.
        click=dict(_ctl_pump(clicks=(_ctl_click(),),between=active),
                   audioBefore=[{"retval":0}] if case=='unverified' else [{}],audioAfter=[{"channel":"bgm"}])
        action=({"advance":5000},_ctl_pump(between=active)) if case=='incomplete' else (click,)
        earlier=(_ctl_rpc('controlAudioResult',1,2),) if case=='queued' else ()
        def paint(mode=True, **knobs): return dict(_ctl_pump(**knobs),rhythmPaint=mode)
        steps=[*self.watch(),*action,_ctl_rpc('controlClickResult'),_ctl_rpc('requestControlView'),
            paint(),_ctl_rpc('controlView'),
            paint(during=(_ctl_rpc('requestControlView',2),*earlier)),
            _ctl_rpc('controlView'),paint(),_ctl_rpc('controlView')]
        result=_ctl_rpc('controlAudioResult',1,2)
        if case in ('valid','queued','unverified'):
            steps += [paint(during=(_ctl_rpc('controlAudioResult',2,2),result,result),
                               audioAfter=[{"channel":"bgm"}]),result]
        elif case in ('bad','foreign_update'):
            steps += [paint('failed_compose' if case=='bad' else 'foreign_update',afterClick=(result,)),result]
        elif case=='foreign':
            steps += [dict(_ctl_pump(during=(result,)),thread=18),result]
        elif case=='stale':
            steps += [paint(during=(_ctl_rpc('controlAudioResult',1,3),)),result]
        elif case=='incomplete':
            steps += [paint(during=(result,)),result]
        elif case=='new_generation':
            steps += [_ctl_rpc('requestControlView'),paint(during=(result,)),_ctl_rpc('controlView'),result]
        else: raise AssertionError(case)
        options={}
        if shared_motion is not None:
            import re
            from test_hy_sr_motion import _NODE
            pins += [(int(p,16),list(bytes.fromhex(h))) for p,h in
                     re.findall(r"\[(0x[0-9a-f]+),'([0-9a-f]+)'\]",_NODE.split("const [owner")[0])]
            pins += [(p,list(bytes.fromhex(h))) for p,h in _STORY_PINS]
            pins += [(p,list(bytes.fromhex(h))) for p,h in (
                (0x419eac,'558bec81c44cfdffff'),(0x4cd314,'558bec83c4b8535657'),
                (0x4abda8,'538bd88a433484c0'),(0x4aea48,'558bec83c4cc5356'),(0x41ab53,'ff524c'))]
            for ret,site in ((0x4168f4,0x419eac),(0x41ab10,0x4cd314),(0x41aca4,0x4aea48),
                             (0x4db118,0x4da13c),(0x4db50c,0x4da13c)):
                pins += [(ret-5,[0xe8]),(ret-4,u32((site-ret)&0xffffffff))]
            pins += [(0x5c2480+0x48,u32(0x4abc88)),(0x5c2480+0x4c,u32(0x4abda8))]
            options={"story":True,"motion":True,"clockPaint":True,"patchCompose":True,**shared_motion}
        return run(*steps,controls=True,controlDrag=True,audioStarts=True,rhythmView=True,
                   rows=_ctl_sample()+_audio_control_memory()+pins,**options)

    def test_partial_clock_observer_keeps_actual_retained_rhythm_compose(self):
        expected=dict(generation=1,successor_generation=2,status='observed',starts=[
            {'channel':'ui_se','source':'syssefixture','phase':'before'},
            {'channel':'bgm','source':'track14','phase':'after'}])
        state=dict(generation=2,candidates=[],catalog_complete=False,state=dict(scene='rhythm_ready',selection='SR01'))
        failures=[{},{"canvasFlushThrows":True,"canvasDetachThrows":True}]
        failures += [{"canvasAttach":[site,mode],"canvasDetachThrows":True}
                     for site in (0x419eac,0x4cd314,0x4abda8,0x4aea48,0x4da13c) for mode in ("throw","missing")]
        for failure in failures:
            with self.subTest(failure=failure):
                out=self.audio_passive_rhythm_episode("valid",shared_motion=failure)
                self.assertTrue(out["ready"] and out["motionReady"],out)
                self.assertEqual(out["sites"].count(0x4db194),1,out)
                self.assertIn(state,out["returns"],out)
                self.assertEqual(out["returns"][-4:],[None,expected,None,None],out)

    def natural_occurrence_episode(self, case="valid"):
        pins,active=_audio_rhythm_fixture()
        unit=0x760000
        pins += [(address,list(bytes.fromhex(code))) for address,code in (
            (0x441200,'558bec81c460ffffff535657'),(0x4410e8,'53568bd833c083fa03'),(0x4414eb,'c7461801000000'))]
        pins += [(ret-5,[0xe8]+list(struct.pack("<i",target-ret))) for ret,target in (
            (0x43e9c8,0x441200),(0x4414c8,0x4410e8))]
        active += [(unit+0x224,[1 if case=="auto" else 0,0]),(unit+0x2018,u32(0)),
                   (unit+0x2014,u32(20)),(unit+0x201c,u32(3)),(unit+0x200,u32(2))]
        click=_ctl_pump(clicks=(_ctl_click(),),between=active)
        def paint(natural=None,mode=True,**kw):return dict(_ctl_pump(**kw),rhythmPaint=mode,naturalEvent=natural)
        steps=[*self.watch(),click,_ctl_rpc("controlClickResult"),_ctl_rpc("requestControlView"),
               paint(),_ctl_rpc("controlView")]
        request=_ctl_rpc("requestControlMotion",2);result=_ctl_rpc("controlMotionResult",2)
        if case=="queued":
            # The already in-flight valid score/paint cannot satisfy the
            # subsequently queued request. Only the next closed Perform.
            steps += [paint("valid",during=(request,)),result,
                      paint("queued"),result,result]
        elif case=="idle_no_dirty":
            # The previously closed exact snapshot survives an ordinary
            # no-dirty pump. Its idle result cannot satisfy the new request.
            steps += [paint(mode=False),request,result,paint("valid"),result,result]
        elif case in ("auto","attach","flush"):
            steps += [request,result,_ctl_rpc("controlView")]
        elif case=="stale_request":
            steps += [{**request,"rows":[(unit+0x135,[2])]},result]
        elif case=="idle_stale":
            steps += [paint(mode=False),{**request,"rows":[(unit+0x135,[2])]},result]
        elif case=="bad_queued":
            steps += [paint(mode="foreign_update",afterClick=(request,)),result]
        elif case=="prior_lost":
            steps += [paint(mode="failed_compose"),request,result]
        elif case=="stale_result":
            steps += [request,paint("valid"),{**result,"rows":[(unit+0x135,[2])]},
                      {**result,"rows":[(unit+0x135,[3])]}]
        elif case=="none":
            steps += [request,paint(),{"advance":7100},result,result]
        else:
            fault="valid" if case in ("valid","stale","compose_failed") else case
            steps += [_ctl_rpc("requestControlMotion",1),request,
                      paint(fault,mode="failed_compose" if case=="compose_failed" else True),
                      paint(during=(_ctl_rpc("controlMotionResult",1),result)),result]
        return run(*steps,controls=True,rhythmView=True,motion=True,naturalOccurrence=True,
                   naturalFault=case if case in ("attach","flush") else None,rows=_ctl_sample()+pins)

    def test_current_natural_occurrence_is_closed_without_chart_or_fixed_key(self):
        from hy_motion_wire import native_natural_rows,NATURAL_EVENT
        for case in ("valid","queued","wrong_score","wrong_gauge","wrong_clef","unknown_clef","wrong_owner","wrong_tier","wrong_caller",
                     "foreign_perform","no_post","score_unclosed","perform_unclosed","multiple",
                     "compose_failed","none","auto","attach","flush","stale_request","stale_result","idle_no_dirty","idle_stale","bad_queued","prior_lost"):
            with self.subTest(case=case):
                out=self.natural_occurrence_episode(case)
                self.assertTrue(out["ready"],out)
                self.assertIn({"generation":2,"candidates":[],"catalog_complete":False,
                               "state":{"scene":"rhythm_ready","selection":"SR01"}},out["returns"],out)
                if case in ("stale_request","stale_result","idle_stale","bad_queued","prior_lost"):
                    self.assertEqual(out["returns"][-2:],[None,None] if case=="stale_result" else [False,None],out)
                    continue
                if case in ("auto","attach","flush"):
                    self.assertEqual(out["returns"][-3:-1],[False,None],out)
                    self.assertEqual(out["returns"][-1]["state"]["scene"],"rhythm_ready",out)
                    continue
                packet=out["returns"][-2]
                self.assertIsNone(out["returns"][-1],out) # single-use eventual receipt
                if case in ("queued","idle_no_dirty"):
                    self.assertEqual(out["returns"][-4:-2],[True,None],out)
                if case in ("valid","queued","idle_no_dirty","wrong_score","wrong_gauge","wrong_clef","unknown_clef"):
                    fields=native_natural_rows(packet,2)[0]["fields"]
                    self.assertEqual(fields,{"facet":"natural_timeout","trigger":"timeout","score":"1" if case=="wrong_score" else "0",
                                             "gauge":"violates_update" if case=="wrong_gauge" else "applied",
                                             "streak":"0","clef":"2" if case=="wrong_clef" else "unverified" if case in ("wrong_gauge","unknown_clef") else "0"},out)
                    self.assertGreaterEqual(packet["sample"]["ordinal"],1)
                else:
                    self.assertTrue(all(v=="unverified" for k,v in native_natural_rows(packet,2)[0]["fields"].items() if k!="facet"),out)

    def test_immutable_audio_receipt_is_not_starved_by_retained_passive_rhythm(self):
        expected=dict(generation=1,successor_generation=2,status='observed',starts=[
            {'channel':'ui_se','source':'syssefixture','phase':'before'},
            {'channel':'bgm','source':'track14','phase':'after'}])
        state=dict(generation=2,candidates=[],catalog_complete=False,state=dict(scene='rhythm_ready',selection='SR01'))
        for case in ('valid','queued','unverified','bad','foreign','foreign_update','stale','incomplete','new_generation'):
            with self.subTest(case=case):
                out=self.audio_passive_rhythm_episode(case)
                self.assertTrue(out['ready'],out)
                self.assertIn(state,out['returns'],out)
                if case in ('valid','queued'):
                    self.assertEqual(out['returns'][-4:],[None,expected,None,None],out)
                elif case=='unverified':
                    self.assertEqual(out['returns'][-4:],[None,dict(generation=1,successor_generation=2,status='unverified'),None,None],out)
                elif case in ('bad','foreign','foreign_update'):
                    self.assertEqual(out['returns'][-2:],[None,None],out)
                elif case=='new_generation':
                    self.assertEqual(out['returns'][-4:],[True,None,{**state,'generation':3},None],out)
                elif case=='incomplete':
                    self.assertEqual(out['returns'][-2:],[None,dict(generation=1,successor_generation=2,status='incomplete')],out)
                else:
                    self.assertEqual(out['returns'][-2:],[None,expected],out)
                if case=='queued': self.assertIsNone(out['returns'][-7],out)

    def test_optional_audio_observer_failure_and_missing_manager_do_not_veto_click(self):
        cases=[("anchor",{},[(0x4b1d99,[0])]),("attach",{"audioAttach":"missing"},[]),
               ("throw",{"audioAttach":"throw"},[]),("flush",{"audioFlush":True},[]),
               ("manager",{},[(HYP+0x4d4,u32(0))])]
        for label,settings,mutation in cases:
            with self.subTest(label=label):
                out=run(*self.watch(),_ctl_pump(clicks=(_ctl_click(),),between=((ROOT_MEMBERS,u32(FORM_PANEL_B)),)),
                    _ctl_rpc('controlClickResult'),_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                    _ctl_rpc('controlAudioResult',1,2),controls=True,audioStarts=True,
                    rows=_ctl_sample()+_audio_control_memory()+mutation,**settings)
                self.assertTrue(out['ready'],out)
                self.assertEqual(out['returns'][-4]['status'],'native_click_observed',out)
                self.assertEqual(out['returns'][-1],dict(generation=1,successor_generation=2,status='unverified'),out)

    def test_audio_manager_change_and_later_idle_play_cannot_forge_closed_receipt(self):
        for case in ("replacement","restored","late"):
            with self.subTest(case=case):
                replacement=((0x786000,u32(0x5c33a4)),(HYP+0x4d4,u32(0x786000)))
                restore=((HYP+0x4d4,u32(0x782000)),)
                click=_ctl_pump(clicks=(_ctl_click(),),between=((ROOT_MEMBERS,u32(FORM_PANEL_B)),))
                if case=="replacement":click["between"]=(*click['between'],*replacement)
                if case=="restored":
                    click['audioBefore']=[{"before":replacement}]
                    click['audioAfter']=[{"channel":"bgm","before":restore}]
                late=dict(_ctl_pump(),audioAfter=[{"channel":"bgm"}]) if case=="late" else _ctl_pump()
                out=run(*self.watch(),click,_ctl_rpc('controlClickResult'),_ctl_rpc('requestControlView'),
                        _ctl_pump(),_ctl_rpc('controlView'),late,_ctl_rpc('controlAudioResult',1,2),
                        controls=True,audioStarts=True,rows=_ctl_sample()+_audio_control_memory())
                expected=dict(generation=1,successor_generation=2,status='observed',starts=[]) if case=='late' \
                         else dict(generation=1,successor_generation=2,status='unverified')
                self.assertEqual(out['returns'][-1],expected,out)

    def test_request_crossing_closed_arm_cannot_certify_empty_start_window(self):
        watch=list(self.watch())
        # Independently generated request begins after watch but before
        # the closed native arm and returns later without any Play.
        watch[5]=dict(watch[5],audioBefore=[{"deferRequest":True}])
        watch[8]=dict(watch[8],audioBefore=[{"finishRequest":True}])
        out=run(*watch,_ctl_pump(clicks=(_ctl_click(),),between=((ROOT_MEMBERS,u32(FORM_PANEL_B)),)),
            _ctl_rpc('controlClickResult'),_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('controlAudioResult',1,2),controls=True,audioStarts=True,rows=_ctl_sample()+_audio_control_memory())
        self.assertEqual(out['returns'][-4]['status'],'native_click_observed',out)
        self.assertEqual(out['returns'][-1],dict(generation=1,successor_generation=2,status='unverified'),out)

    def test_audio_unknown_cannot_qualify_without_a_consumed_action(self):
        got=run(*self.watch(), {"advance":5000}, _ctl_pump(), _ctl_rpc("controlClickResult"),
                _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"),
                _ctl_rpc("controlAudioResult",1,2),controls=True,audioStarts=True,
                rows=_ctl_sample()+_audio_control_memory())
        self.assertTrue(got["ready"],got)
        self.assertIsNone(got["returns"][-4],got)
        self.assertEqual(got["returns"][-1],{"generation":1,"successor_generation":2,"status":"incomplete"},got)

    def test_two_live_views_and_shared_callback_single_sender(self):
        got = self.run_controls(*self.watch(), _ctl_pump(clicks=(_ctl_click(),),
                between=((ROOT_MEMBERS,u32(FORM_PANEL_B)),)), _ctl_rpc('controlClickResult'),
            _ctl_rpc('requestControlView'), _ctl_pump(), _ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,'tfixtureb.third'), _ctl_rpc('watchControlClick',2,'tfixtureb.third'),
            _ctl_pump(), _ctl_rpc('controlPoint',2), _ctl_pump(between=self._third_hit),
            _ctl_pump((STACK+4,u32(0x4d8d72)), clicks=(_ctl_click(CTRL_ON_B),)),
            _ctl_rpc('controlClickResult'))
        self.assertTrue(got['ready'])
        self.assertEqual(got['sites'], [0x4d4b20,0x4d82e4,0x4d8408,0x4d8800,PUMP])
        self.assertEqual(got['messages'], [])
        self.assertEqual(got['returns'], [True,
            {'generation':1,'candidates':['tfixturea.alpha','tfixturea.beta'],'catalog_complete':False},
            True,None,{'generation':1,'point':[88,55],'window':444},False,True,
            {'id':'tfixturea.beta','generation':1,'status':'native_click_observed',
             'host_attributed':False,'successor':'unobserved'},True,
            {'generation':2,'candidates':['tfixtureb.third'],'catalog_complete':False},False,True,
            {'generation':2,'point':[51,48],'window':444},
            {'id':'tfixtureb.third','generation':2,'status':'native_click_observed',
             'host_attributed':False,'successor':'unobserved'}])

    def test_point_and_root_move_waiters_resolve_from_closed_pump_not_poll_gap(self):
        # A busy original need not have any available inter-pump RPC slot.
        pre = (_ctl_rpc('requestControlView'),_ctl_pump(),
               _ctl_rpc('watchControlClick',1,'tfixturea.beta'))
        route = ((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(FREE)))
        got = self.run_controls(*pre,
            _ctl_pump(during=[_ctl_rpc('controlPoint',1),_ctl_rpc('controlPoint',1,1000)],
                      afterClick=[_ctl_rpc('controlPoint',1)]),
            {'checkpoint':True},
            _ctl_pump(during=[_ctl_rpc('controlHit',1),_ctl_rpc('controlHit',1,1000)],
                      moves=(_ctl_move(88,55,before=((HYP+0x388,u32(2)),),
                                             between=route+((HYP+0x388,u32(1)),)),),
                      between=((HYP+0x388,u32(0)),),
                      afterClick=[_ctl_rpc('controlHit',1)]),
            {'checkpoint':True},_ctl_pump(clicks=(_ctl_click(),)),_ctl_rpc('controlClickResult'))
        r=got['returns']
        self.assertEqual(r[:6],[True,True,None,{'generation':1,'point':[88,55],'window':444},None,
             {'pending':0,'replies':[True,True,None,{'generation':1,'point':[88,55],'window':444},None]}])
        self.assertEqual(r[6:9],[False,True,False])
        self.assertEqual(r[9]['pending'],0)
        self.assertEqual(r[-1]['status'],'native_click_observed')

    def test_root_move_requires_new_closed_exact_route_after_grant(self):
        route=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(FREE)))
        arm=(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('watchControlClick',1,'tfixturea.beta'),
             _ctl_pump(),_ctl_rpc('controlPoint',1))
        for moves in ((),(_ctl_move(87,55),),(_ctl_move(88,55,root=PANEL),),
                      (_ctl_move(88,55,caller=0x4d83da),),(_ctl_move(88,55,thread=18),),
                      (_ctl_move(88,55,consumed=False),),(_ctl_move(88,55,unclosed=True),),
                      (_ctl_move(88,55),_ctl_move(87,55))):
            with self.subTest(moves=moves):
                r=self.run_controls(*arm,_ctl_pump(moves=moves),_ctl_rpc('controlHit',1),
                    _ctl_pump(clicks=(_ctl_click(),)),_ctl_rpc('controlClickResult'),rows=route)['returns']
                self.assertEqual(r[-2:],[False,None])
        # Even an exact move before the point leaves the generation cannot
        # license a later gesture. A later unrelated route revokes the hit.
        r=self.run_controls(*arm[:-1],_ctl_pump(moves=(_ctl_move(88,55),)),arm[-1],
            _ctl_pump(),_ctl_rpc('controlHit',1),rows=route)['returns']
        self.assertFalse(r[-1])
        r=self.run_controls(*arm,_ctl_pump(moves=(_ctl_move(88,55),)),_ctl_rpc('controlHit',1),
            _ctl_pump(moves=(_ctl_move(87,55),)),_ctl_rpc('controlHit',1),
            _ctl_pump(clicks=(_ctl_click(),)),_ctl_rpc('controlClickResult'),rows=route)['returns']
        self.assertEqual(r[-3:],[True,False,None])

    def test_root_move_entry_binding_must_match_even_if_restored_before_return(self):
        route=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(FREE)))
        arm=(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('watchControlClick',1,'tfixturea.beta'),
             _ctl_pump(),_ctl_rpc('controlPoint',1))
        for at,bad,good in ((FREE+0xc,u32(99),u32(21)),
                            (FREE+0xb0,u32(OTHER_HANDLER),u32(SHARED_HANDLER)),
                            (FREE+0xb4,u32(FORM_B),u32(FORM_A)),
                            (HYP+0x14c,u32(445),u32(444)),
                            (OWNER+8,u32(18),u32(17))):
            with self.subTest(at=at):
                r=self.run_controls(*arm,_ctl_pump(moves=(_ctl_move(88,55,
                    before=((at,bad),),between=route+((at,good),)),)),_ctl_rpc('controlHit',1),
                    _ctl_pump(clicks=(_ctl_click(),)),_ctl_rpc('controlClickResult'))['returns']
                self.assertEqual(r[-2:],[False,None])
        # The same true binding, but not yet selected at the entry, is
        # ordinary hover and must still be admitted at real closure.
        r=self.run_controls(*arm,_ctl_pump(moves=(_ctl_move(88,55,between=route),)),
            _ctl_rpc('controlHit',1))['returns']
        self.assertTrue(r[-1])

    def test_expired_closed_wait_never_delivers_late_point_or_hit(self):
        pre=(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('watchControlClick',1,'tfixturea.beta'))
        route=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(FREE)))
        r=self.run_controls(*pre,_ctl_rpc('controlPoint',1,20),{'advance':21},
            _ctl_pump(),{'checkpoint':True},_ctl_pump(moves=(_ctl_move(88,55),)),
            _ctl_rpc('controlHit',1),_ctl_rpc('controlPoint',1),
            _ctl_rpc('controlHit',1,20),{'advance':21},_ctl_pump(moves=(_ctl_move(88,55),)),
            {'checkpoint':True},rows=route)['returns']
        self.assertIsNone(r[2])
        self.assertEqual(r[3]['pending'],0)
        self.assertFalse(r[4]) # expired point never reached host
        self.assertEqual(r[5],{'generation':1,'point':[88,55],'window':444})
        self.assertFalse(r[6]) # expired hit request not answered late
        self.assertEqual(r[7]['pending'],0)
        # A native closed terminal refusal resolves the actual waiter.
        r=self.run_controls(*pre,_ctl_pump(during=[_ctl_rpc('controlPoint',1,1000)],
            between=((FREE+0xc,u32(22)),)),{'checkpoint':True},
            _ctl_rpc('controlPoint',2),_ctl_rpc('controlHit',2))['returns']
        self.assertEqual(r[2],{'generation':1,'refused':'arm_close_changed'})
        self.assertEqual(r[-2:],[None,False])

    def test_missing_or_stale_binding_does_not_offer(self):
        for updates in (((FREE + 0x148,[0]),), ((FREE + 0x25,[0]),), ((FREE + 0x27,[0]),), ((FREE + 0xb0,u32(OTHER_HANDLER)),),
                        ((FORM_A + 0x5c,u32(0)),), ((FORM_A + 0x58,u32(FREE)),)):
            with self.subTest(updates=updates):
                got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(),
                                        _ctl_rpc('controlView'),rows=updates)['returns'][-1]
                self.assertNotIn('tfixturea.beta',got['candidates'])
        got = self.run_controls(_ctl_rpc('requestControlView'),
            _ctl_pump(between=((FREE+0xc,u32(22)),)), _ctl_rpc('controlView'))
        self.assertIsNone(got['returns'][-1])
        got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(),
            _ctl_rpc('watchControlClick',1,'tfixturea.beta'),
            _ctl_pump((PANEL_MEMBERS + 4,u32(RANK))), _ctl_rpc('controlPoint',1))
        self.assertIsNone(got['returns'][-1])

    def test_transparent_candidate_center_without_native_hit_cannot_earn_receipt(self):
        got = self.run_controls(*self.watch()[:7],
            _ctl_pump(between=((HYP+0x32c,u32(88)), (HYP+0x330,u32(55)),
                               (ROOT+0x58,u32(PANEL)), (PANEL+0x58,u32(START)))),
            _ctl_rpc('controlHit',1), _ctl_pump(clicks=(_ctl_click(),)), _ctl_rpc('controlClickResult'))
        self.assertEqual(got['returns'][-2:],[False,None])

    def _held_title_episode(self, shape='chain'):
        _, init = self.animated_title()
        path=(ROOT,PANEL,MENU,START)
        route=tuple((p+0x58,u32(child)) for p,child in zip(path,path[1:]))
        capture=tuple((p+0x54,u32(child)) for p,child in zip(path,path[1:]+(0,))) if shape=='chain' else tuple(
            (p+0x54,u32(START)) for p in path+(FREE,))
        held=capture+((START+0x51,[1]),)
        clear=tuple((p+0x54,u32(0)) for p in path+(FREE,))+((START+0x51,[0]),)
        watch=(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
               _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),_ctl_pump(),_ctl_rpc('controlPoint',1))
        hover=_ctl_pump(moves=(_ctl_move(70,51,between=route),))
        def input_pump(kind, *, between=(), clicks=(), moves=()):
            # Ordinary event queue record; the generated fixture runs the
            # actual pinned pump observer at entry and at closed return.
            return _ctl_pump((HYP+0x360,u32(RELEASE)),(HYP+0x388,u32(1)),
                (RELEASE,[kind]),(RELEASE+4,u32(70)),(RELEASE+8,u32(51)),
                between=between+((HYP+0x388,u32(0)),),clicks=clicks,moves=moves)
        down=input_pump(1,between=held)
        # Ordinary release clears capture and pressed state before the actual
        # native button Click wrapper calls the common bridge.
        up=input_pump(2,clicks=(_ctl_click(START,before=clear),))
        return init,watch,hover,held,clear,down,up,input_pump

    def repeat_config_episode(self, case, shape='flat', fault=None, audio=False):
        rows,names,members=_repeat_config_sample()
        _,name,_,sender,rect=names[case]
        identity='tconfigmenu.'+name.lower()
        point=(rect[0]+rect[2]//2,rect[1]+rect[3]//2)
        chain=(ROOT,_SLIDER_PANEL,sender)
        nodes=(ROOT,_SLIDER_PANEL,*members)
        route=((ROOT+0x58,u32(_SLIDER_PANEL)),(_SLIDER_PANEL+0x58,u32(sender)))
        flat=tuple((p+0x54,u32(sender)) for p in nodes)
        linked=tuple((p+0x54,u32(q)) for p,q in zip(chain,chain[1:]+(0,)))
        hold=(flat if shape=='flat' else linked)+((sender+0x51,[1]),)
        clear=tuple((p+0x54,u32(0)) for p in nodes)+((sender+0x51,[0]),)
        def lease(g,hover=True):
            return (_ctl_rpc('watchControlClick',g,identity),_ctl_pump(),_ctl_rpc('controlPoint',g),
                    _ctl_pump(moves=(_ctl_move(*point,between=route),) if hover else ()),
                    _ctl_rpc('controlHit',g))
        def input_pump(kind,edge=None,moves=()):
            return dict(_ctl_pump((HYP+0x360,u32(RELEASE)),(HYP+0x388,u32(1)),
                (RELEASE,[kind]),(RELEASE+4,u32(point[0])),(RELEASE+8,u32(point[1])),
                between=((HYP+0x388,u32(0)),),moves=moves),controlEdges=[edge] if edge else [])
        def down():
            return input_pump(1,_ctl_edge('down',*point,between=hold))
        def up(value):
            # The second selected radio is a no-op; the independently
            # read ASkip slider is actually decremented by each arrow.
            change=() if case==0 else ((0x5fd110,u32(value)),(_SLIDER_CONTROLS[6]+0xc,u32(value)))
            return input_pump(2,_ctl_edge('up',*point,clicks=[_ctl_click(sender,before=clear,between=change)]))
        move=_ctl_move(*point)
        tail=()
        if fault=='wrong_point':move['x']+=1
        elif fault=='wrong_root':move['root']=_SLIDER_PANEL
        elif fault=='wrong_thread':move['thread']=18
        elif fault=='wrong_return_thread':move['closeThread']=18
        elif fault=='unconsumed':move['consumed']=False
        elif fault in ('unreturned','overlap'):move['unclosed']=True
        elif fault in ('foreign_capture','partial_capture','wrong_selected','wrong_owner','changed_tag','geometry','other_shape'):
            before,restore={
                'foreign_capture':(((ROOT+0x54,u32(members[0])),),hold),
                'partial_capture':(((_SLIDER_PANEL+0x54,u32(0)),),hold),
                'wrong_selected':(((_SLIDER_PANEL+0x58,u32(members[0])),),route),
                'wrong_owner':(((OWNER+8,u32(18)),),((OWNER+8,u32(17)),)),
                'changed_tag':(((sender+0xc,u32(1)),),((sender+0xc,u32(0)),)),
                'geometry':(((sender+0x68,u32(rect[0]+1)),),((sender+0x68,u32(rect[0])),)),
                'other_shape':(((linked if shape=='flat' else flat)),hold),
            }[fault]
            move.update(before=before,between=restore)
        elif fault=='return_capture':
            move['between']=((ROOT+0x54,u32(members[0])),)
            tail=hold
        elif fault=='return_selected':
            move['between']=((_SLIDER_PANEL+0x58,u32(members[0])),)
            tail=route
        elif fault=='return_tag':
            move['between']=((sender+0xc,u32(1)),)
            tail=((sender+0xc,u32(0)),)
        elif fault=='return_geometry':
            move['between']=((sender+0x68,u32(rect[0]+1)),)
            tail=((sender+0x68,u32(rect[0])),)
        elif fault=='closure_capture':
            tail=((ROOT+0x54,u32(members[0])),)
        elif fault=='invalid_then_same':
            move['x']+=1
        additional=(_ctl_move(*point),) if fault in ('invalid_then_same','overlap') else ()
        mid=_ctl_pump(moves=() if fault=='none' else (move,*additional),between=tail)
        prefix=[_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                *lease(1),down(),up(2400),_ctl_rpc('controlClickResult',True),
                _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView')]
        if audio:prefix.append(_ctl_rpc('controlAudioResult',1,2))
        elapsed=({'advance':4100},) if fault=='expiry' else ()
        steps=(*prefix,*lease(2,hover=fault!='no_prior_hover'),down(),_ctl_rpc('controlHit',2),
               *elapsed,mid,_ctl_rpc('controlHit',2),up(2300),{'advance':4100},_ctl_rpc('controlClickResult',True))
        if fault in (None,'none'):
            steps+=(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'))
            if audio:steps+=(_ctl_rpc('controlAudioResult',2,3),)
        return run(*steps,controls=True,controlProjection=True,controlDrag=True,audioStarts=audio,
                   rows=rows+(_audio_control_memory() if audio else [])),identity

    def test_repeated_config_same_point_held_move_keeps_only_prior_native_click(self):
        # #763's two failed action windows were second presses of the
        # same already successfully closed control. Reproduce both
        # independent no-op/decrement successors with a genuine root
        # Move in the prior exact held path, not a fabricated callback.
        for case in (0,1):
            for shape in ('flat','chain'):
                for audio in (False,True):
                    for middle in (None,'none'):
                        with self.subTest(case=case,shape=shape,audio=audio,middle=middle):
                            got,identity=self.repeat_config_episode(case,shape,middle,audio)
                            self.assertTrue(got['ready'],got)
                            rows=got['returns']
                            for g in (1,2):
                                self.assertIn({'id':identity,'generation':g,'status':'native_click_observed',
                                    'host_attributed':False,'successor':'unobserved'},rows,got)
                            end=len(rows)-int(audio)
                            # Public hit still cannot be delivered from either
                            # closed held pump; the source is a prior private hit.
                            self.assertEqual(rows[end-5:end-3],[False,False],got)
                            self.assertEqual(rows[end-1]['generation'],3,got)
                            self.assertEqual(rows[end-1]['state']['scene'],'config',got)
                            field=next(x for x in rows[end-1]['config_values'] if x['name']=='tconfigmenu.askipslider')
                            self.assertEqual(field['value'],2500 if case==0 else 2300,got)
                            if audio:
                                self.assertIn({'generation':1,'successor_generation':2,'status':'observed','starts':[]},rows,got)
                                self.assertEqual(rows[-1],{'generation':2,'successor_generation':3,
                                    'status':'observed','starts':[]},got)

    def test_repeated_config_held_move_cannot_recreate_an_invalid_or_absent_hit(self):
        for case in (0,1):
            for shape in ('flat','chain'):
                for fault in ('no_prior_hover','wrong_point','wrong_root','wrong_thread','wrong_return_thread',
                              'unconsumed','unreturned','overlap','foreign_capture','partial_capture','wrong_selected',
                              'wrong_owner','changed_tag','geometry','other_shape','return_capture','return_selected',
                              'return_tag','return_geometry','closure_capture','expiry','invalid_then_same'):
                    with self.subTest(case=case,shape=shape,fault=fault):
                        got,identity=self.repeat_config_episode(case,shape,fault)
                        self.assertTrue(got['ready'],got)
                        rows=got['returns']
                        self.assertIn({'id':identity,'generation':1,'status':'native_click_observed',
                            'host_attributed':False,'successor':'unobserved'},rows,got)
                        self.assertNotIn({'id':identity,'generation':2,'status':'native_click_observed',
                            'host_attributed':False,'successor':'unobserved'},rows,got)
                        self.assertEqual(rows[-3:-1],[False,False],got)

    def test_fresh_native_hover_survives_separate_down_and_held_pumps_until_release(self):
        # Pinned native closure is the observed receipt, not a host claim.
        # Reproduce #687's ordinary held interval (the host waits 35ms).
        # Both full native capture layouts are already documented by the
        # independent title receipt producer; neither is a new hover.
        for shape in ('chain','flat'):
            with self.subTest(shape=shape):
                init,watch,hover,held,clear,down,up,_ = self._held_title_episode(shape)
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,
                    _ctl_rpc('controlHit',1),_ctl_rpc('controlClickResult'),_ctl_pump(),{'advance':35},_ctl_pump(),
                    _ctl_rpc('controlHit',1),up,_ctl_rpc('controlClickResult'),rows=init,projection=True)
                self.assertEqual(got['returns'][-5:],[True,False,None,False,
                    {'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
                     'host_attributed':False,'successor':'unobserved'}],got)
                self.assertEqual(got['messages'],[])

    def test_optional_rhythm_install_failure_preserves_existing_native_menu_receipt(self):
        init,watch,hover,held,clear,down,up,_=self._held_title_episode("chain")
        pins=[(address,list(bytes.fromhex(code))) for address,code in (
            (0x43e6c4,'558bec83c4c45356578bfa8bd8'),
            (0x4db194,'558bec81c404feffff5356578955908bd8'),
            (0x43f17c,'558bec81c45cffffff535657894df48955f8'),
            (0x41b6a5,'ff9380040000'),(0x41a21e,'e8710f0c00'),(0x4d4df4,'ff9340010000'))]
        pins.append((0x5c9d20+0x78,u32(0x4d4dc4)))
        for fault in ("wrong_anchor","attach_throw","attach_null","flush_throw","detach_throw"):
            with self.subTest(fault=fault):
                rows=init+pins+([(0x41a21e,[0])] if fault=="wrong_anchor" else [])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,up,
                    _ctl_rpc('controlClickResult'),rows=rows,projection=True,rhythmView=True,rhythmFault=fault)
                self.assertTrue(got['ready'],got)
                self.assertEqual(got['returns'][-1],{'id':'ttitlemenu.btnstart','generation':1,
                    'status':'native_click_observed','host_attributed':False,'successor':'unobserved'},got)

    def test_held_pumps_cannot_create_or_retain_a_stale_or_foreign_hover(self):
        init,watch,hover,held,clear,down,up,input_pump=self._held_title_episode()
        # Even an exact held path, pressed flag and selected hit fields
        # do not create an ordinary generation-scoped queued move receipt.
        stale=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),(MENU+0x58,u32(START)))
        no_move=self.run_controls(*watch,_ctl_pump(between=stale),down,
            _ctl_rpc('controlHit',1),up,_ctl_rpc('controlClickResult'),rows=init,projection=True)
        self.assertEqual(no_move['returns'][-2:],[False,None],no_move)
        # A stale selected +58 route is never enough for a foreign capture,
        # a partial or mixed capture, a missing down flag or changed hover.
        cases=(('foreign_capture',((ROOT+0x54,u32(FREE)),)),
               ('partial_capture',((MENU+0x54,u32(0)),)),
               ('mixed_capture',((ROOT+0x54,u32(START)),)),
               ('missing_down',((START+0x51,[0]),)),
               ('changed_route',((MENU+0x58,u32(FREE)),)))
        for label,change in cases:
            with self.subTest(label=label):
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),
                    input_pump(1,between=held+change),_ctl_rpc('controlHit',1),
                    up,_ctl_rpc('controlClickResult'),rows=init,projection=True)
                self.assertEqual(got['returns'][-3:],[True,False,None],got)
        # Any later different root move revokes the existing grant even
        # when the selected button is still held. A captured input that
        # ends without a real bridge cannot license a later bridge either.
        flat=tuple((p+0x54,u32(START)) for p in (ROOT,PANEL,MENU,START,FREE))
        for intermediate in (_ctl_pump(moves=(_ctl_move(69,51),)),_ctl_pump(between=clear),
                             _ctl_pump(between=flat),
                             _ctl_pump(between=((START+0xc,u32(99)),))):
            with self.subTest(intermediate=intermediate):
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,
                    intermediate,up,_ctl_rpc('controlClickResult'),rows=init,projection=True)
                self.assertEqual(got['returns'][-2:],[True,None],got)
        # A foreign capture or selected route at actual release-pump entry
        # must revoke the lease even if restored before the bridge itself.
        for change,restore in (((ROOT+0x54,u32(FREE)),()),
                               ((MENU+0x58,u32(FREE)),((MENU+0x58,u32(START)),))):
            with self.subTest(release_entry=change):
                altered=dict(up,rows=list(up['rows'])+[change],controlClicks=[
                    _ctl_click(START,before=clear+restore)])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,
                    altered,_ctl_rpc('controlClickResult'),rows=init,projection=True)
                self.assertEqual(got['returns'][-2:],[True,None],got)

    def test_closed_click_phase_is_passive_and_refusal_is_finite(self):
        for shape in ('chain','flat'):
            with self.subTest(shape=shape):
                init,watch,hover,held,clear,down,up,_=self._held_title_episode(shape)
                down=dict(down,controlEdges=[_ctl_edge('down',between=held)])
                up=dict(up,controlEdges=[_ctl_edge('up',clicks=up['controlClicks'])],controlClicks=[])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,up,
                    _ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],{'id':'ttitlemenu.btnstart','generation':1,
                    'status':'native_click_observed','host_attributed':False,'successor':'unobserved'})
                # The ordinary native root Up actually returned but never
                # called the bridge. This differs from a missing input edge.
                no_bridge=dict(up,controlEdges=[_ctl_edge('up',between=clear)])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,no_bridge,
                    {'advance':4001},_ctl_pump(),_ctl_rpc('controlClickResult'),
                    _ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                expected={'id':'ttitlemenu.btnstart','generation':1,'refused':'watch_expired',
                          'down':'consumed','capture':shape,'up':'consumed','bridge':'not_seen'}
                self.assertEqual(got[-2:],[None,expected],got)
                # Unrelated recursive/foreign path does not count as the
                # ordinary root release; no successful receipt is invented.
                mismatch=dict(no_bridge,controlEdges=[_ctl_edge('up',x=69,between=clear)])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,mismatch,
                    {'advance':4001},_ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],dict(expected,up='mismatch'),got)
                recursive=dict(no_bridge,controlEdges=[_ctl_edge('up',caller=0x4d892d,between=clear)])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,recursive,
                    {'advance':4001},_ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],dict(expected,up='not_seen'),got)
                foreign=dict(up,controlEdges=[_ctl_edge('up',clicks=[_ctl_click(FREE,before=clear)])])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,foreign,
                    _ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],dict(expected,refused='pump_unclosed',bridge='binding_refused'),got)
                open_bridge=dict(up,controlEdges=[_ctl_edge('up',clicks=[_ctl_click(START,before=clear,unclosed=True)])])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,open_bridge,
                    _ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],dict(expected,refused='pump_unclosed',bridge='entered'),got)
                # Invalid capture with no bridge is distinct from no down.
                invalid=dict(down,controlEdges=[_ctl_edge('down',between=clear)],between=clear+((HYP+0x388,u32(0)),))
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),invalid,no_bridge,
                    {'advance':4001},_ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],dict(expected,capture='unverified'),got)
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),
                    {'advance':4001},_ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-1],dict(expected,down='not_seen',capture='not_seen',up='not_seen'),got)

    def test_optional_pointer_attach_failure_leaves_original_bridge_usable(self):
        init,watch,hover,held,clear,down,up,_=self._held_title_episode()
        for settings,mutation,detached in (
                ({},[(0x4d8408,[0])],[]), ({},[(0x416d93,[0])],[]),
                ({'pointerAttach':'down_missing'},[],[]), ({'pointerAttach':'down_throw'},[],[]),
                ({'pointerAttach':'up_missing'},[],['down']),({'pointerAttach':'up_throw'},[],['down']),
                ({'pointerFlush':True},[],['down','up'])):
            with self.subTest(settings=settings,mutation=mutation):
                def sample(*steps):
                    return run(*steps,controls=True,controlProjection=True,
                               rows=_ctl_sample()+list(init)+mutation,**settings)
                out=sample(*watch,hover,_ctl_rpc('controlHit',1),down,up,_ctl_rpc('controlClickResult',True))
                self.assertTrue(out['ready'],out)
                self.assertEqual(out.get('pointerDetached',[]),detached,out)
                self.assertEqual(out['returns'][-1],{'id':'ttitlemenu.btnstart','generation':1,
                    'status':'native_click_observed','host_attributed':False,'successor':'unobserved'})
                no_bridge=dict(up,controlClicks=[],between=clear+((HYP+0x388,u32(0)),))
                out=sample(*watch,hover,_ctl_rpc('controlHit',1),down,no_bridge,
                           {'advance':4001},_ctl_rpc('controlClickResult',True))
                self.assertEqual(out['returns'][-1],{'id':'ttitlemenu.btnstart','generation':1,
                    'refused':'watch_expired','down':'unavailable','capture':'chain',
                    'up':'unavailable','bridge':'not_seen'},out)

    def test_queued_down_after_previously_closed_hover_does_not_lose_native_binding(self):
        # The GUI producer can enqueue the ordinary button Down after a
        # worker's earlier queue drain. A genuine already-closed hover
        # cannot become an idle hit while the record is pending, but the
        # still-exact selected binding has not changed.
        init,watch,hover,held,clear,down,up,_=self._held_title_episode('flat')
        queued_down=((HYP+0x360,u32(RELEASE)),(HYP+0x388,u32(1)),(RELEASE,[1]),
                     (RELEASE+4,u32(70)),(RELEASE+8,u32(51)))
        pending=_ctl_pump(between=queued_down)
        down=dict(down,controlEdges=[_ctl_edge('down',between=held)])
        up=dict(up,controlEdges=[_ctl_edge('up',clicks=up['controlClicks'])],controlClicks=[])
        got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),pending,_ctl_rpc('controlHit',1),
                              down,up,_ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
        self.assertEqual(got[-3:-1],[True,False],got)
        self.assertEqual(got[-1],{'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
            'host_attributed':False,'successor':'unobserved'},got)

    def test_queued_up_after_closed_down_does_not_change_the_exact_held_capture(self):
        # Root Down really returned consumed and established a complete
        # capture. The normal pending Up arrives before pump closure,
        # but the capture/pressed/selected fields still agree exactly.
        for shape in ('chain','flat'):
            with self.subTest(shape=shape):
                init,watch,hover,held,clear,down,up,_=self._held_title_episode(shape)
                queued_up=((HYP+0x388,u32(1)),(RELEASE,[2]),(RELEASE+4,u32(70)),(RELEASE+8,u32(51)))
                down=dict(down,controlEdges=[_ctl_edge('down',between=held)],between=held+queued_up)
                up=dict(up,controlEdges=[_ctl_edge('up',clicks=up['controlClicks'])],controlClicks=[],
                        between=tuple(up['between'])+((OWNER+0x34,[1]),))
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),down,_ctl_rpc('controlHit',1),
                                      up,_ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
                self.assertEqual(got[-3:-1],[True,False],got)
                self.assertEqual(got[-1],{'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
                    'host_attributed':False,'successor':'unobserved'},got)

    def test_pending_queue_never_qualifies_an_initial_hover_or_a_new_point(self):
        init,watch,hover,held,clear,down,up,_=self._held_title_episode('flat')
        pending=((HYP+0x388,u32(1)),(HYP+0x360,u32(RELEASE)),(RELEASE,[0]),
                 (RELEASE+4,u32(70)),(RELEASE+8,u32(51)))
        # No prior closed native hover. A real root move with a further
        # queued record is not an idle hit, nor does becoming idle without
        # another normal move confer a new public hit.
        busy=dict(hover,between=pending)
        idle=_ctl_pump(between=((HYP+0x388,u32(0)),))
        out=self.run_controls(*watch,busy,_ctl_rpc('controlHit',1),idle,_ctl_rpc('controlHit',1),
                              down,up,_ctl_rpc('controlClickResult'),rows=init,projection=True)['returns']
        self.assertEqual(out[-3:],[False,False,None],out)
        # An armed point not yet delivered stays pending until the same
        # current menu/geometry is independently idle and closed again.
        out=self.run_controls(*watch[:-1],_ctl_pump(between=pending),_ctl_rpc('controlPoint',1),
            idle,_ctl_rpc('controlPoint',1),rows=init,projection=True)['returns']
        self.assertEqual(out[-2:],[None,{'generation':1,'point':[70,51],'window':444}],out)

    def test_pending_queue_does_not_mask_stale_catalog_or_incomplete_capture(self):
        init,watch,hover,held,clear,down,up,_=self._held_title_episode('flat')
        queued=((HYP+0x388,u32(1)),(HYP+0x360,u32(RELEASE)),(RELEASE,[2]),
                (RELEASE+4,u32(70)),(RELEASE+8,u32(51)))
        # Actual nonselected catalog member is no longer active; private
        # full-catalog equality must still be checked even with a queue.
        drift=_ctl_pump(between=queued+((FREE+0x24,[0]),))
        restored=dict(down,rows=list(down['rows'])+[(FREE+0x24,[1])])
        got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),drift,restored,up,
            _ctl_rpc('controlClickResult',True),rows=init,projection=True)['returns']
        self.assertEqual(got[-1]['refused'],'armed_binding_lost',got)
        self.assertEqual(got[-1]['down'],'not_seen',got)
        # A queued Up cannot excuse a foreign capture or a wrong selected
        # route, even if the true release restores the old memory fields.
        for foreign,restore in (((ROOT+0x54,u32(FREE)),()),
                                 ((MENU+0x58,u32(FREE)),((MENU+0x58,u32(START)),))):
            with self.subTest(foreign=foreign):
                busy_down=dict(down,controlEdges=[_ctl_edge('down',between=held)],
                               between=held+queued+(foreign,))
                release=dict(up,controlEdges=[_ctl_edge('up',clicks=[_ctl_click(START,before=clear+restore)])],
                             controlClicks=[])
                got=self.run_controls(*watch,hover,_ctl_rpc('controlHit',1),busy_down,release,
                    _ctl_rpc('controlClickResult'),rows=init,projection=True)['returns']
                self.assertIsNone(got[-1],got)

    def test_wrong_sender_stack_thread_or_unclosed_receipt(self):
        for event in (
            _ctl_click(START), _ctl_click(thread=18), _ctl_click(caller=0x4d88d3),
            _ctl_click(before=((STACK+4,u32(0x4d9200)),)), _ctl_click(unclosed=True),
            _ctl_click(before=((FREE+0xc,u32(99)),)),
        ):
            with self.subTest(event=event):
                got = self.run_controls(*self.watch(), _ctl_pump(clicks=(event,)), _ctl_rpc('controlClickResult'))
                self.assertIsNone(got['returns'][-1])
        for step in (_ctl_pump(clicks=(_ctl_click(), _ctl_click())), _ctl_pump(clicks=(_ctl_click(),), unclosed=True),
                     dict(_ctl_pump(clicks=(_ctl_click(),)),closeThread=18),
                     _ctl_pump(clicks=(_ctl_click(),), reenter=True)):
            with self.subTest(step=step):
                got = self.run_controls(*self.watch(),step,_ctl_rpc('controlClickResult'))
                self.assertIsNone(got['returns'][-1])

    def test_fresh_reobserve_keeps_generation_and_revokes_changed_scope(self):
        got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(), _ctl_rpc('controlView'),
            _ctl_rpc('requestControlView',2), _ctl_rpc('requestControlView',1), _ctl_rpc('controlView'),
            _ctl_pump(), _ctl_rpc('controlView'), _ctl_rpc('requestControlView',1),
            _ctl_pump(between=((FREE+0xc,u32(22)),)), _ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,'tfixturea.beta'))['returns']
        self.assertEqual(got[2:6],[False,True,None,got[1]])
        self.assertEqual(got[6:],[True,None,False])
        got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(),
            _ctl_pump((ROOT_MEMBERS,u32(FORM_PANEL_B)), (ROOT+0x38,u32(ROOT_MEMBERS+8))),
            _ctl_rpc('requestControlView',1), _ctl_rpc('controlView'))['returns']
        self.assertEqual(got[-2:],[False,None])

    def test_active_ordinary_input_pump_cannot_queue_a_passive_rhythm_refresh(self):
        got=self.run_controls(*self.watch(),_ctl_pump(during=(_ctl_rpc('requestControlView',1),)),
            _ctl_rpc('controlView'),_ctl_rpc('controlClickResult'))['returns']
        self.assertEqual(got[-3:],[False,None,None])

    def test_ordinary_control_catalog_still_requires_mouse_idle(self):
        for row in ((HYP+0x2d8,[1]),(HYP+0x388,u32(3))):
            with self.subTest(row=row):
                got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(row),
                    _ctl_rpc('controlView'), _ctl_pump((HYP+0x2d8,[2]),(HYP+0x388,u32(0))),
                    _ctl_rpc('controlView'))['returns']
                self.assertEqual(got[:2], [True,None])
                self.assertEqual(got[-1]['candidates'], ['tfixturea.alpha','tfixturea.beta'])

    def test_live_catalog_runs_independent_typed_projection_or_refuses(self):
        init = census_memory() + _ctl_rtti(TITLE,0x58a4e4,'TTitleMenu',
                ((0x58,'BtnStart'),(0x68,'BtnFreePlay')),SHARED_HANDLER) + [
            (MENU+0x28,[0]),(RANK+0x28,[0]),(RANK+0x34,u32(0)),(RANK+0x38,u32(0)),
            (START+0xb0,u32(SHARED_HANDLER)),(FREE+0xb0,u32(SHARED_HANDLER)),
        ]
        got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(), _ctl_rpc('controlView'),
            _ctl_rpc('requestControlView',1), _ctl_pump((TITLE + 0xa4,[0])), _ctl_rpc('controlView'),
            rows=init,projection=True)['returns']
        self.assertEqual(got,[True,{'generation':1,'candidates':['ttitlemenu.btnfreeplay','ttitlemenu.btnstart'],
            'catalog_complete':False, 'state':{'scene':'title','selection':'none'}},True,None])
        got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(), _ctl_rpc('controlView'), projection=True)
        self.assertEqual(got['returns'],[True,None])

    _load_form = 0x740000
    _load_panel = 0x742000
    _load_button = 0x744000

    def load_memory(self):
        # Sparse generated heap uses the reverse-proven field/method ABI,
        # not original form bytes, sprites, saved data or coordinates.
        vmt, form, panel, close = 0x58ac94, self._load_form, self._load_panel, self._load_button
        up, action, vector = close+0x1000, close+0x2000, 0x743000
        slots = ((0xd0, "UpButton", 0x4445f0, up), (0xe0, "LoadButton", 0x444780, action),
                 (0xe4, "CloseButton", 0x4447f4, close))
        rows = _ctl_rtti(form, vmt, 'TSaveMenu', tuple((off, name) for off, name, _, _ in slots),
                         slots[0][2]) + [
            (vmt-0x28, u32(0x10f8)), (0x5dc760, u32(0x58a8a8)), (0x58a8a8,u32(form)),
            (form+0x50,u32(panel)), (form+0xf4,u32(1)), (form+0xf8,u32(0x4438a0)),
            (form+0xfc,u32(TITLE)), (form+0x10f4,u32(0xffffffff)),
            (ROOT+0x38,u32(ROOT_MEMBERS+8)), (ROOT_MEMBERS,u32(PANEL)), (ROOT_MEMBERS+4,u32(panel)),
        ]
        rows += component(panel,0x5c9d20,ROOT,(0,0,640,480),children=(vector,up,action,close))
        rows += [(panel+0x28,[0])]
        methods = bytearray(struct.pack('<H',len(slots)))
        for i,(off,name,callback,button) in enumerate(slots):
            name = (name+'Click').encode('ascii')
            method = struct.pack('<I',callback)+bytes([len(name)])+name
            methods += struct.pack('<H',len(method)+2)+method
            rows += component(button,0x5c9e94,panel,(70+i*90,55,40,30),
                              callback=callback,children=(0,))
            rows += [(form+off,u32(button)),(button+0xb4,u32(form)),(button+0x28,[0]),
                     (button+0xc,u32(i+1))]
        rows += [(vmt+0x600,list(methods))]
        return rows

    def test_load_front_title_completion_and_only_close(self):
        rows = self.load_memory()
        close = self._load_button
        hit = ((ROOT+0x58,u32(self._load_panel)),(self._load_panel+0x58,u32(close)),
               (HYP+0x32c,u32(270)),(HYP+0x330,u32(70)))
        got = self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
             _ctl_rpc('watchControlClick',1,'tsavemenu.loadbutton'),
             _ctl_rpc('watchControlClick',1,'tsavemenu.upbutton'),
             _ctl_rpc('watchControlClick',1,'tsavemenu.closebutton'),_ctl_pump(),
             _ctl_rpc('controlPoint',1),_ctl_pump(between=hit),_ctl_rpc('controlHit',1),
             _ctl_pump(clicks=(_ctl_click(close),)),_ctl_rpc('controlClickResult'),
             rows=rows,projection=True)['returns']
        self.assertEqual(got,[True,{'generation':1,'candidates':['tsavemenu.closebutton'],
             'catalog_complete':False,'state':{'scene':'load','selection':'none'}},
             False,False,True,{'generation':1,'point':[270,70],'window':444},True,
             {'id':'tsavemenu.closebutton','generation':1,'status':'native_click_observed',
              'host_attributed':False,'successor':'unobserved'}])

    def test_load_refuses_wrong_origin_mode_selection_owner_or_binding(self):
        form,close = self._load_form,self._load_button
        rows = self.load_memory()
        cases = (
            ('wrong global slot',(0x5dc760,u32(0x58a8ac))),
            ('wrong receiver',(0x58a8a8,u32(FORM_B))),
            ('wrong panel',(form+0x50,u32(PANEL))),
            ('save mode',(form+0xf4,u32(0))),
            ('unknown mode',(form+0xf4,u32(2))),
            ('other completion',(form+0xf8,u32(0x443894))),
            ('other completion receiver',(form+0xfc,u32(FORM_B))),
            ('other title global',(TITLE_GLOBAL,u32(FORM_A))),
            ('slot selected',(form+0x10f4,u32(0))),
            ('invalid selected slot',(form+0x10f4,u32(0xfffffffe))),
            ('wrong close callback',(close+0xb0,u32(0x444780))),
            ('wrong ID field',(form+0xe4,u32(close+0x1000))),
            ('hidden close',(close+0x25,[0])),
            ('disabled close',(close+0x148,[0])),
        )
        for label,change in cases:
            with self.subTest(label=label):
                got = self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                     rows=rows+[change],projection=True)['returns']
                self.assertEqual(got,[True,None])
        # The same checks apply immediately before the common callback
        # (not merely to the earlier closed view). No receipt for a stale
        # bound completion/mode/selection even if Sender and point survive.
        hit = ((ROOT+0x58,u32(self._load_panel)),(self._load_panel+0x58,u32(close)),
               (HYP+0x32c,u32(270)),(HYP+0x330,u32(70)))
        for change in ((form+0xf4,u32(0)),(form+0xf8,u32(0x443894)),
                       (form+0xfc,u32(FORM_B)),(form+0x10f4,u32(12))):
            with self.subTest(change=change):
                got = self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),
                    _ctl_rpc('watchControlClick',1,'tsavemenu.closebutton'),_ctl_pump(),
                    _ctl_rpc('controlPoint',1),_ctl_pump(between=hit),_ctl_rpc('controlHit',1),
                    _ctl_pump(clicks=(_ctl_click(close,before=(change,)),)),_ctl_rpc('controlClickResult'),
                    rows=rows,projection=True)['returns']
                self.assertEqual(got[-2:],[True,None])

    # Independent generated memory, same generic live RTTI/panel walker.
    # Actual published callbacks and field offsets from the pinned EXE
    # evidence; artificial heap objects/geometry, no original bytes loaded.
    _ranking_form = 0x735000
    _ranking_panel = 0x736000
    _ranking_vector = 0x737000
    _ranking_slots = (
        (0x54, 'BtnEasy', 0x4505d8), (0x58, 'BtnNormal', 0x450560),
        (0x5c, 'BtnHard', 0x4504e4), (0xb0, 'BtnBack', 0x4506d4),
        (0xb4, 'BtnFwd', 0x450654), (0x110, 'BtnExit', 0x45074c),
    )

    def ranking_memory(self, native_rank, page, count, tabs=('BtnEasy', 'BtnNormal', 'BtnHard')):
        vmt, form, panel = 0x58fe7c, self._ranking_form, self._ranking_panel
        controls = tuple(range(0x738000, 0x73e000, 0x1000))
        slots = self._ranking_slots
        fields = tuple((offset, field) for offset, field, _ in slots)
        rows = _ctl_rtti(form, vmt, 'TSongRankingMenu', fields, slots[0][2]) + [
            (vmt-0x28, u32(0x1e8)),
            (0x5dc778, u32(0x58fa44)), (0x58fa44, u32(form)),
            (form+0x50, u32(panel)), (form+0x1e0, [native_rank]),
            (form+0x11c, u32(count)), (form+0x1c0, u32(page)),
            (ROOT+0x38, u32(ROOT_MEMBERS+4)), (ROOT_MEMBERS, u32(panel)),
        ]
        rows += component(panel, 0x5c9d20, ROOT, (0,0,640,480),
                          children=(self._ranking_vector, *controls))
        rows += [(panel+0x28,[0])]
        methods = bytearray(struct.pack('<H', len(slots)))
        ids = []
        for i, (offset, field, callback) in enumerate(slots):
            control = controls[i]
            name = (field + 'Click').encode('ascii')
            method = struct.pack('<I', callback) + bytes([len(name)]) + name
            methods += struct.pack('<H', len(method)+2) + method
            enabled = field == 'BtnExit' or field in tabs or (
                field == 'BtnBack' and page > 0) or (
                field == 'BtnFwd' and page + 1 < count)
            rows += component(control, 0x5c9e94, panel, (19+i*61,15,49,27),
                              callback=callback, children=(0,))
            rows += [(form+offset, u32(control)), (control+0xb4,u32(form)),
                     (control+0x24,[int(enabled)]), (control+0x28,[0]), (control+0xc,u32(i+1))]
            if enabled:
                ids.append('tsongrankingmenu.' + field.lower())
        # The six published methods exceed the single-method helper's
        # reserved 0x60 bytes; keep the synthetic class name disjoint.
        form_name = b'TSongRankingMenu'
        rows += [(vmt+0x600, list(methods)), (vmt-0x2c,u32(vmt+0x800)),
                 (vmt+0x800,[len(form_name),*form_name])]
        return rows, sorted(ids)

    def test_local_ranking_typed_front_and_actual_rank_page_state(self):
        # Rank is native enum 0/1/2, not the current offered button or
        # global configuration. Empty opening ranks can have other tabs;
        # no recomputation of the original stored opening page count.
        for nr,rank,page,count,tabs in (
            (0,1,0,2,('BtnEasy','BtnNormal','BtnHard')),
            (1,2,1,2,('BtnEasy','BtnNormal','BtnHard')),
            (2,0,25,26,('BtnEasy',)),
            (0,1,0,0,('BtnEasy',)),
            (1,2,0,0,()),
        ):
            with self.subTest(native=nr,rank=rank,page=page,count=count,tabs=tabs):
                rows,ids = self.ranking_memory(nr,page,count,tabs)
                got = self.run_controls(_ctl_rpc('requestControlView'), _ctl_pump(),
                                        _ctl_rpc('controlView'), rows=rows,projection=True)['returns']
                self.assertEqual(got,[True,{'generation':1,'candidates':ids,
                    'catalog_complete':False,
                    'state':{'scene':'ranking','selection':f'rank_{rank}_page_{page}_of_{count}'}}])

    def test_local_ranking_refuses_wrong_owner_or_invalid_page_state(self):
        form = self._ranking_form
        rows,_ = self.ranking_memory(0,0,2)
        for name,change in (
            ('wrong global slot', ((0x5dc778,u32(0x58fa48)),)),
            ('wrong bound instance', ((0x58fa44,u32(FORM_B)),)),
            ('wrong receiver root', ((form+0x50,u32(ROOT)),)),
            ('unknown rank', ((form+0x1e0,[3]),)),
            ('negative rank byte', ((form+0x1e0,[255]),)),
            ('page beyond count', ((form+0x1c0,u32(2)),)),
            ('negative page word', ((form+0x1c0,u32(0xffffffff)),)),
            ('count beyond table', ((form+0x11c,u32(27)),)),
            ('negative count word', ((form+0x11c,u32(0xffffffff)),)),
            ('empty opening count with nonzero page', ((form+0x11c,u32(0)),(form+0x1c0,u32(1)))),
        ):
            with self.subTest(name=name):
                got = self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),
                                        _ctl_rpc('controlView'),rows=rows+list(change),projection=True)['returns']
                self.assertEqual(got,[True,None])
        # A rank or page change in the same scoped pump retires the
        # previous semantic lease even though every raw control is unchanged.
        for change in (((form+0x1e0,[2]),), ((form+0x1c0,u32(1)),), ((form+0x11c,u32(3)),)):
            with self.subTest(transition=change):
                got = self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                    _ctl_rpc('requestControlView',1),_ctl_pump(between=change),_ctl_rpc('controlView'),
                    rows=rows,projection=True)['returns']
                self.assertEqual(got[1]['state'],{'scene':'ranking','selection':'rank_1_page_0_of_2'})
                self.assertEqual(got[-2:],[True,None])

    def animated_title(self):
        decor = 0x74f000
        init = census_memory() + _ctl_rtti(TITLE,0x58a4e4,'TTitleMenu',
                ((0x58,'BtnStart'),(0x68,'BtnFreePlay')),SHARED_HANDLER) + [
            (MENU+0x28,[0]),(MENU+0x58,u32(0)),(RANK+0x28,[0]),
            (RANK+0x34,u32(0)),(RANK+0x38,u32(0)),
            (START+0xb0,u32(SHARED_HANDLER)),(FREE+0xb0,u32(SHARED_HANDLER)),
            (MENU+0x38,u32(MENU_MEMBERS+16)),(MENU_MEMBERS+12,u32(decor)),
        ] + component(decor,0x5c9d20,MENU,(180,20,32,48),children=(0,)) + [
            (decor+0x27,[0]),(decor+0x28,[0]),
        ]
        return decor,init

    def test_animated_unrelated_sibling_preserves_semantic_catalog_and_selected_arm(self):
        decor,init=self.animated_title()
        view=dict(generation=1,candidates=['ttitlemenu.btnfreeplay','ttitlemenu.btnstart'],
                  catalog_complete=False,state={'scene':'title','selection':'none'})
        hit=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),(MENU+0x58,u32(START)),
             (HYP+0x32c,u32(70)),(HYP+0x330,u32(51)))
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),
            _ctl_rpc('controlView'),_ctl_rpc('requestControlView',1),
            _ctl_pump((decor+0x68,u32(181)),between=((decor+0x25,[0]),)),
            _ctl_rpc('controlView'),_ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),
            # An irrelevant moving decoration and another offered control
            # may animate. The selected binding and hit point are unchanged.
            _ctl_pump((decor+0x25,[1]),(decor+0x68,u32(185)),(FREE+0x6c,u32(119)),
                between=((decor+0x6c,u32(25)),(FREE+0x6c,u32(120)))),
            _ctl_rpc('controlPoint',1),_ctl_pump(between=hit),_ctl_rpc('controlHit',1),
            _ctl_pump(clicks=(_ctl_click(START),)),_ctl_rpc('controlClickResult'),
            rows=init,projection=True)['returns']
        self.assertEqual(r,[True,view,True,view,True,{'generation':1,'point':[70,51],'window':444},
            True,{'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
                  'host_attributed':False,'successor':'unobserved'}])

    def test_animated_other_control_does_not_revoke_selected_arm(self):
        decor,init=self.animated_title()
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),
            _ctl_pump((decor+0x68,u32(185)),(FREE+0x6c,u32(119)),
                between=((decor+0x25,[0]),(FREE+0x6c,u32(120)))),
            _ctl_rpc('controlPoint',1),rows=init,projection=True)['returns']
        self.assertEqual(r[-2:],[True,{'generation':1,'point':[70,51],'window':444}])

    def test_fresh_view_updates_pointer_but_moving_armed_target_retires_old_center(self):
        _decor,init=self.animated_title()
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('requestControlView',1),_ctl_pump(between=((START+0x68,u32(19)),)),
            _ctl_rpc('controlView'),_ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),
            _ctl_pump(),_ctl_rpc('controlPoint',1),
            _ctl_pump(between=((START+0x68,u32(20)),)),_ctl_rpc('controlPoint',1),
            _ctl_pump(between=((START+0x68,u32(19)),(ROOT+0x58,u32(PANEL)),
                (PANEL+0x58,u32(MENU)),(MENU+0x58,u32(START)),
                (HYP+0x32c,u32(74)),(HYP+0x330,u32(51)))),
            _ctl_rpc('controlHit',1),_ctl_pump(clicks=(_ctl_click(START),)),
            _ctl_rpc('controlClickResult'),rows=init,projection=True)['returns']
        self.assertEqual(r[1],r[3])
        self.assertEqual(r[5:],[
            {'generation':1,'point':[74,51],'window':444},None,False,None])

    def test_undelivered_point_can_refresh_in_new_closed_arm_view(self):
        _decor,init=self.animated_title()
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),
            # The previous pointer is stale, but has never left the native
            # producer. A fresh matching typed view remains stable at x74.
            _ctl_pump((START+0x68,u32(19)),),
            _ctl_rpc('controlPoint',1),_ctl_rpc('controlHit',1),
            _ctl_pump(between=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),
                (MENU+0x58,u32(START)),(HYP+0x32c,u32(74)),(HYP+0x330,u32(51)))),
            _ctl_rpc('controlHit',1),_ctl_pump(clicks=(_ctl_click(START),)),
            _ctl_rpc('controlClickResult'),rows=init,projection=True)['returns']
        self.assertEqual(r[3:],[{'generation':1,'point':[74,51],'window':444},False,True,
            {'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
             'host_attributed':False,'successor':'unobserved'}])

    def test_already_hovered_requires_new_closed_queued_move(self):
        _decor,init=self.animated_title()
        hover=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),(MENU+0x58,u32(START)),
               (HYP+0x32c,u32(70)),(HYP+0x330,u32(51)))
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),_ctl_pump(),
            _ctl_rpc('controlPoint',1),_ctl_rpc('controlHit',1),_ctl_pump(),
            _ctl_rpc('controlHit',1),_ctl_pump(moves=(_ctl_move(70,51),)),
            _ctl_rpc('controlHit',1),_ctl_rpc('controlClickResult'),
            _ctl_pump(clicks=(_ctl_click(START),)),_ctl_rpc('controlClickResult'),
            rows=init+list(hover),projection=True)['returns']
        self.assertEqual(r[3:],[
            {'generation':1,'point':[70,51],'window':444},False,False,True,None,
            {'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
             'host_attributed':False,'successor':'unobserved'}])

    def test_already_hovered_held_input_cannot_supply_idle_hit(self):
        _decor,init=self.animated_title()
        hover=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),(MENU+0x58,u32(START)),
               (HYP+0x32c,u32(70)),(HYP+0x330,u32(51)))
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),_ctl_pump(),
            _ctl_rpc('controlPoint',1),_ctl_pump((START+0x54,u32(START)),moves=(_ctl_move(70,51),),
                between=((START+0x54,u32(0)),)),
            _ctl_rpc('controlHit',1),_ctl_rpc('controlClickResult'),
            _ctl_pump(moves=(_ctl_move(70,51),)),_ctl_rpc('controlHit',1),
            _ctl_pump(clicks=(_ctl_click(START),)),_ctl_rpc('controlClickResult'),
            rows=init+list(hover),projection=True)['returns']
        self.assertEqual(r[3:],[{'generation':1,'point':[70,51],'window':444},False,None,True,
            {'id':'ttitlemenu.btnstart','generation':1,'status':'native_click_observed',
             'host_attributed':False,'successor':'unobserved'}])

    def test_control_point_exact_terminal_refusals_distinct_from_pending(self):
        _, init = self.animated_title()
        pre = (_ctl_rpc('requestControlView'), _ctl_pump(),
               _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'))
        def entry(change):
            return (_ctl_pump(change),)
        def close(change):
            return (_ctl_pump(between=(change,)),)
        cases = (
            ('arm_entry_view',entry((TITLE+0xa4,[0]))),
            ('arm_entry_candidate',entry((START+0x25,[0]))),
            ('arm_entry_changed',entry((FREE+0x25,[0]))),
            ('arm_close_view',close((TITLE+0xa4,[0]))),
            ('arm_close_candidate',close((START+0x25,[0]))),
            ('arm_close_changed',close((START+0xc,u32(23)))),
            ('arm_point_moved',close((START+0x68,u32(16)))),
            ('scope_lost',(_ctl_pump((OWNER+8,u32(18)),thread=18),)),
            ('scope_lost',(dict(_ctl_pump(),closeThread=18),)),
            ('pump_unclosed',(_ctl_pump(reenter=True),)),
            ('armed_binding_lost',(_ctl_pump(),_ctl_pump((START+0x68,u32(17))))),
            ('watch_expired',({'advance':4001},_ctl_pump())),
            ('arm_close_read_error',close((START+0x28,[2]))),
        )
        for reason,steps in cases:
            with self.subTest(reason=reason,steps=steps):
                r=self.run_controls(*pre,_ctl_rpc('controlPoint',1),*steps,
                    _ctl_rpc('controlPoint',1),_ctl_rpc('controlPoint',2),
                    _ctl_rpc('controlHit',1),_ctl_rpc('controlClickResult'),
                    rows=init,projection=True)['returns']
                self.assertEqual(r,[True,True,None,{'generation':1,'refused':reason},None,False,None])
        pending=self.run_controls(*pre,_ctl_pump(unclosed=True),_ctl_rpc('controlPoint',1),
            rows=init,projection=True)['returns']
        self.assertEqual(pending,[True,True,None])

    def test_control_point_native_refusal_cannot_retarget_or_leak_to_new_generation(self):
        _,init=self.animated_title()
        r=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),
            _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),
            _ctl_pump(between=((START+0x68,u32(16)),)),_ctl_rpc('controlPoint',1),
            _ctl_pump((START+0x68,u32(15)),),_ctl_rpc('controlPoint',1),
            _ctl_rpc('controlHit',1),_ctl_rpc('controlClickResult'),
            _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('controlPoint',1),_ctl_rpc('watchControlClick',2,'ttitlemenu.btnstart'),
            _ctl_pump(),_ctl_rpc('controlPoint',2),_ctl_rpc('controlPoint',1),
            rows=init,projection=True)['returns']
        refused={'generation':1,'refused':'arm_point_moved'}
        self.assertEqual(r,[True,True,refused,refused,False,None,True,
            {'generation':2,'candidates':['ttitlemenu.btnfreeplay','ttitlemenu.btnstart'],
             'catalog_complete':False,'state':{'scene':'title','selection':'none'}},
            None,True,{'generation':2,'point':[70,51],'window':444},None])
        # A read exception at arm entry did not close or retire the ordinary
        # pending watch in the existing bridge. Do not invent a terminal reason.
        pending=self.run_controls(_ctl_rpc('requestControlView'),_ctl_pump(),
            _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'),
            _ctl_pump((START+0x28,[2])),_ctl_rpc('controlPoint',1),
            _ctl_pump((START+0x28,[0])),_ctl_rpc('controlPoint',1),
            rows=init,projection=True)['returns']
        self.assertEqual(pending,[True,True,None,{'generation':1,'point':[70,51],'window':444}])

    def test_selected_movement_changed_identity_or_wrong_native_hit_refuses(self):
        decor,init=self.animated_title()
        pre=(_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
             _ctl_rpc('watchControlClick',1,'ttitlemenu.btnstart'))
        for changed,refusal in ((((START+0x68,u32(16)),),'arm_point_moved'),
                                (((START+0xc,u32(23)),),'arm_close_changed'),
                                (((FREE+0x25,[0]),),'arm_close_changed'),
                                (((TITLE+0xa4,[0]),),'arm_close_view')):
            with self.subTest(changed=changed):
                got=self.run_controls(*pre,_ctl_pump(between=changed),_ctl_rpc('controlPoint',1),
                    _ctl_rpc('controlClickResult'),rows=init,projection=True)['returns']
                self.assertEqual(got[-2:],[{'generation':1,'refused':refusal},None])
        wrong_hit=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),(MENU+0x58,u32(decor)),
                   (HYP+0x32c,u32(70)),(HYP+0x330,u32(51)))
        r=self.run_controls(*pre,_ctl_pump(),_ctl_pump(between=wrong_hit),_ctl_rpc('controlHit',1),
            _ctl_pump(clicks=(_ctl_click(START),)),_ctl_rpc('controlClickResult'),
            rows=init,projection=True)['returns']
        self.assertEqual(r[-2:],[False,None])
        actual_hit=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),(MENU+0x58,u32(START)),
                    (HYP+0x32c,u32(70)),(HYP+0x330,u32(51)),(FREE+0x25,[0]))
        r=self.run_controls(*pre,_ctl_pump(),_ctl_pump(between=actual_hit),_ctl_rpc('controlHit',1),
            _ctl_pump(clicks=(_ctl_click(START),)),_ctl_rpc('controlClickResult'),
            rows=init,projection=True)['returns']
        self.assertEqual(r[-2:],[False,None])

    def test_python_loader_only_arms_opt_in_owned_verified_child(self):
        from pathlib import Path
        cwd = Path('/fixture')
        exe = cwd / 'SR.exe'
        device = Mock()
        with patch.object(capture,'verified_game',return_value=(cwd,exe)) as verify:
            session = device.attach.return_value
            session.is_detached = False
            script = session.create_script.return_value
            script.exports_sync.install_controls.return_value = True
            with capture.owned_hy_child(device,cwd,exe,RuntimeError,progress=lambda _:None,
                                        ui_only=True,control_catalog=True) as live:
                self.assertIs(live.ui,script)
            verify.assert_called_once_with(cwd)
            script.exports_sync.install_controls.assert_called_once_with(str(exe))
            script.exports_sync.install.assert_not_called()
            device.kill.assert_called_once_with(device.spawn.return_value)
            source = session.create_script.call_args.args[0]
            self.assertIn('function hySrControlCatalog(dragEnabled = false, audioStarts = false, audioRoles = false, audioBgmCurrent = false)',source)
            self.assertNotIn('function hySrAudioTransport',source)
            self.assertIn('function hySrSemanticState(view)',source)
            self.assertIn('function hySrStoryWaitProfile(m)',source)
            self.assertIn('function hySrDispatchProvider(hooks = null)',source)
        device.reset_mock()
        with self.assertRaises(capture.NativeLaunchRefused):
            with capture.owned_hy_child(device,cwd,exe,RuntimeError,progress=lambda _:None,
                                        ui_only=True,pointer_title=True,control_catalog=True):
                self.fail('mixed scope must refuse before spawn')
        device.spawn.assert_not_called()
        # Drag is explicit within the same authenticated native catalog.
        device.reset_mock()
        with patch.object(capture,'verified_game',return_value=(cwd,exe)):
            with capture.owned_hy_child(device,cwd,exe,RuntimeError,progress=lambda _:None,
                                        ui_only=True,control_catalog=True,control_drag=True):
                pass
            script.exports_sync.install_controls.assert_called_once_with(str(exe),True)
        device.reset_mock()
        with self.assertRaises(capture.NativeLaunchRefused):
            with capture.owned_hy_child(device,cwd,exe,RuntimeError,progress=lambda _:None,
                                        ui_only=True,control_drag=True):
                self.fail('drag without native catalog must refuse')
        device.spawn.assert_not_called()

    def test_malformed_binary_anchor_is_not_hooked(self):
        got = self.run_controls(rows=((_CTL[0],[0xcc]),))
        self.assertFalse(got['ready'])
        self.assertEqual(got['sites'],[])

# The exact same UI pump and private dispatch-one owner, with generated typed
# AVG/SubWin memory. These addresses are unrelated to stock heap allocations.
_STORY_AVG, _STORY_VM, _STORY_SUB, _STORY_AVG_PANEL, _STORY_PANEL, _STORY_BACK, _STORY_TEXT, _STORY_MARKER, _STORY_STACK = range(0x750000,0x759000,0x1000)
_STORY_SNAP = 0x5dfff4
_STORY_ID = 'tsubwinunit.meswinmousedown'
_STORY_PINS = [
    (0x436acc,'538bd88b4374'),(0x436a37,'e890000000'),
    (0x4377e8,'8b90880000004a7f05e8cef1ffffc3'),(0x437798,'8b90880000004a7f05e81ef2ffffc3'),
    (0x431b6e,'ff9308020000'),(0x4323d6,'ff93b8050000'),(0x4d4c19,'ff93e0000000'),
    (0x4d87e0,'ff5348'),(0x416d89,'e87a160c00'),(0x424a68,'e8a7000000'),
    (0x424b14,'558bec83c4d0535657'),(0x424c3d,'8b53688915a00d5e00'),
]


def _story_memory():
    avg, vm, sub, panel, back, txt, marker = (_STORY_AVG,_STORY_VM,_STORY_SUB,_STORY_PANEL,
        _STORY_BACK,_STORY_TEXT,_STORY_MARKER)
    return [(p,u32(v)) for p,v in [
        (0x5dc74c,0x587ab8),(0x587ab8,avg),(avg,0x588204),(sub,0x5875ec),
        (HYP+0x480,0x4359b8),(HYP+0x484,avg),(HYP+0x388,0),
        (avg+0x50,_STORY_AVG_PANEL),(avg+0x68,vm),(avg+0x74,sub),(avg+0x88,0),
        (vm+0x20,4),(vm+0x44,10000),(sub+0x78,panel),(sub+0x58,txt),(sub+0x5c,marker),
        (sub+0x50,back),(sub+0x1f8,1),(panel+0xe0,0x431b54),(panel+0xe4,sub),
        (sub+0x208,0x4377e8),(sub+0x20c,avg),(_STORY_SNAP+0xda4,42),
        (_STORY_SNAP+0xda8,0x12345),(_STORY_SNAP+0xdac,731),
    ]] + [(p,[v]) for p,v in [
        (avg+0x54,1),(avg+0x55,3),(avg+0x78,1),(vm+0x64,1),
        (_STORY_SNAP,1),(_STORY_SNAP+0xdb0,0),(_STORY_SNAP+0xdb1,0),
        (0x5e13d4,0),(0x5e13d9,0),(avg+0x81,0),(avg+0x82,0),
        (avg+0x83,0),(avg+0x84,0),(sub+0x108,1),(TITLE+0xa4,0),
    ]] + [
        row for i,(node,parent,geom,children) in enumerate([
            (ROOT,0,(0,0,640,480),(_STORY_AVG_PANEL,)),
            (_STORY_AVG_PANEL,ROOT,(0,0,640,480),(panel,marker)),
            (panel,_STORY_AVG_PANEL,(35,20,530,450),(back,)),
            (back,panel,(2,200,520,230),(txt,)),(txt,back,(5,8,420,180),()),
            (marker,_STORY_AVG_PANEL,(400,100,14,14),()),
        ]) for row in component(node,0x5c9e94 if node==marker else 0x5c9d20,parent,geom,
            children=(0x760000+i*0x100,*children))+[
                (node+0x28,[0]),(node+0x51,[0]),(node+0x58,u32(0))]
    ]


@unittest.skipUnless(shutil.which('node'), 'Node is required for generated Hy story catalog controls')
class HyStoryCatalogTests(unittest.TestCase):
    title_id='ttitlemenu.btnstart'
    def run_catalog(self,*steps,rows=(),audio_starts=False,motion=False,audio_roles=False,**settings):
        title = census_memory() + _ctl_rtti(TITLE,0x58a4e4,'TTitleMenu',
                ((0x58,'BtnStart'),(0x68,'BtnFreePlay')),SHARED_HANDLER) + [
            (MENU+0x28,[0]),(MENU+0x58,u32(0)),(RANK+0x28,[0]),(RANK+0x34,u32(0)),(RANK+0x38,u32(0)),
            (START+0xb0,u32(SHARED_HANDLER)),(FREE+0xb0,u32(SHARED_HANDLER)),
        ]
        return run(*steps,controls=True,controlProjection=True,story=True,audioStarts=audio_starts,audioRoles=audio_roles,motion=motion,
                   rows=_ctl_sample()+title+[(p,list(bytes.fromhex(h))) for p,h in _STORY_PINS]
                   +(_audio_control_memory() if audio_starts else [])+(_audio_role_memory() if audio_roles else [])+list(rows),**settings)

    def title_to_story(self,*rows):
        return (_ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('watchControlClick',1,self.title_id),_ctl_pump(),_ctl_rpc('controlPoint',1),
            _ctl_pump(between=((ROOT+0x58,u32(PANEL)),(PANEL+0x58,u32(MENU)),
                     (MENU+0x58,u32(START)),(HYP+0x32c,u32(70)),(HYP+0x330,u32(51)))),
            _ctl_rpc('controlHit',1),_ctl_pump(clicks=(_ctl_click(START),),
                between=_story_memory()+list(rows)),_ctl_rpc('controlClickResult'),
            _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'))

    def test_preexisting_current_bgm_requires_real_status_in_the_same_typed_room(self):
        for case in ("playing","stopped","unsampled","failed_status","foreign_thread","torn_room","wrong_slot","unallocated"):
            with self.subTest(case=case):
                rows=[(HYP+0x3bc,u32(0)),(HYP+0x3b4,u32(14))]
                if case=="unallocated": rows += [(HYP+0x3a4,u32(0)),(HYP+0x3b4,u32(0))]
                if case=="wrong_slot": rows += [(HYP+0x3a8,u32(0x784000))]
                steps=list(self.title_to_story())
                if case not in ("unsampled","unallocated"):
                    status={"currentStatus":{"bits":0,"retval":0} if case=="stopped" else
                        {"hr":0xffffffff,"retval":0} if case=="failed_status" else {"bits":1,"retval":1}}
                    if case=="foreign_thread":status["thread"]=18
                    if case=="torn_room":
                        status["between"]=[(ROOT_MEMBERS,u32(FORM_PANEL_B))]
                        status["afterResult"]=[(ROOT_MEMBERS,u32(PANEL))]
                    steps[4]=dict(steps[4],audioBefore=[status])
                out=self.run_catalog(*steps,_ctl_rpc('controlAudioResult',1,2),audio_starts=True,
                        audioBgmCurrent=True,rows=rows)
                packet=out['returns'][-1]
                self.assertTrue(out['ready'],out)
                self.assertEqual(packet['status'],'observed',out)
                self.assertEqual(packet['starts'],[],out) # no actual START in any of these action windows
                expected={'status':'observed','playing':case=='playing'} if case in ('playing','stopped','unallocated') \
                    else {'status':'unverified'}
                self.assertEqual(packet.get('bgm_current'),expected,out)

    def test_parked_closed_menu_bgm_status_uses_only_its_current_pre_action_lease(self):
        # An ordinary native query may return after the closed initial
        # menu observation, before the host requests its action. It must
        # be the same exact room generation, not a sample from boot or a
        # stale previous view. The existing Story settlement is unchanged.
        for case in ("playing","stopped","before_view","refresh","foreign_only",
                     "foreign_after","torn_room","failed_after","play_after",
                     "stop_after","com_changed","pending_cross_refresh","pending_cross_watch"):
            with self.subTest(case=case):
                rows=[(HYP+0x3bc,u32(0)),(HYP+0x3b4,u32(14))]
                steps=list(self.title_to_story())
                status={"currentStatus":{"bits":0,"retval":0} if case=="stopped" else {"bits":1,"retval":1}}
                if case=="foreign_only": status["thread"]=18
                if case=="torn_room":
                    status["between"]=[(ROOT_MEMBERS,u32(FORM_PANEL_B))]
                    status["afterResult"]=[(ROOT_MEMBERS,u32(PANEL))]
                if case=="before_view":
                    steps[1]=dict(steps[1],audioBefore=[status])
                elif case in ("pending_cross_refresh","pending_cross_watch"):
                    steps.insert(3,dict(_ctl_pump(),audioBefore=[{"beginCurrentStatus":True}]))
                    finish={**status,"finishCurrentStatus":True}
                    if case=="pending_cross_refresh":
                        steps[4:4]=[_ctl_rpc('requestControlView',1),_ctl_pump(),_ctl_rpc('controlView'),
                                    dict(_ctl_pump(),audioBefore=[finish])]
                    else:
                        steps[5]=dict(steps[5],audioBefore=[finish])
                else:
                    events=[status]
                    if case=="foreign_after":
                        events.append({"currentStatus":{"bits":0,"retval":0},"thread":18})
                    if case=="failed_after":
                        events.append({"currentStatus":{"hr":0xffffffff,"retval":0}})
                    if case=="play_after": events.append({"channel":"bgm"})
                    if case=="stop_after": events.append({"currentStop":True})
                    parked=dict(_ctl_pump(),audioBefore=events)
                    if case=="com_changed":
                        parked["audioBefore"].append({"requestOnly":True,
                            "before":[(0x784000+0x3c,u32(0x786000))]})
                    steps.insert(3,parked)
                    if case=="refresh":
                        steps[4:4]=[_ctl_rpc('requestControlView',1),_ctl_pump(),_ctl_rpc('controlView')]
                out=self.run_catalog(*steps,_ctl_rpc('controlAudioResult',1,2),audio_starts=True,
                        audioBgmCurrent=True,rows=rows)
                packet=out['returns'][-1]
                self.assertTrue(out['ready'],out)
                self.assertEqual(packet['status'],'observed',out)
                self.assertEqual(packet['starts'],[],out) # parked maintenance is not an action START
                expected={'status':'observed','playing':case!='stopped'} if case in (
                    'playing','stopped','pending_cross_watch') else {'status':'unverified'}
                self.assertEqual(packet.get('bgm_current'),expected,out)

    def test_current_menu_bgm_does_not_report_story_as_stopped(self):
        out=self.run_catalog(*self.title_to_story(),_ctl_rpc('controlAudioResult',1,2),
                *self.watch_story(),self.release_dispatch(),_ctl_pump(),_ctl_rpc('controlClickResult'),
                _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
                _ctl_rpc('controlAudioResult',2,3),audio_starts=True,audioBgmCurrent=True)
        packet=out['returns'][-1]
        self.assertEqual(packet['bgm_current'],{'status':'not_applicable'},out)
        self.assertEqual(packet['status'],'observed',out)

    def watch_story(self, identity=_STORY_ID):
        return (_ctl_rpc('watchControlClick',2,identity),_ctl_pump(),_ctl_rpc('controlPoint',2),
            _ctl_pump(moves=(_ctl_move(252,318,before=((HYP+0x388,u32(2)),),
                between=((ROOT+0x58,u32(_STORY_AVG_PANEL)),(_STORY_AVG_PANEL+0x58,u32(_STORY_PANEL)),
                         (HYP+0x388,u32(1)))),),between=((HYP+0x388,u32(0)),)),
            _ctl_rpc('controlHit',2))

    def release_dispatch(self, *, stale=False, no_dispatch=False, unclosed=False, same_pc=False):
        avg,vm,sub,panel,marker,stack=(_STORY_AVG,_STORY_VM,_STORY_SUB,_STORY_PANEL,_STORY_MARKER,_STORY_STACK)
        release=dict(receiver=avg,esp=stack,caller=0x436a3c,thread=17,
            before=[(panel+0x51,[1]),(panel+0x54,u32(panel)),(HYP+0x388,u32(1))]+
            [(stack+off,u32(v)) for off,v in [(4,sub),(8,0x4377f6),(12,0x431b74),
                (16,panel),(24,0x4d4c1f),(52,0x4d87e3)]],
            between=[(avg+0x55,[1]),(sub+0x1f8,u32(0)),(marker+0x25,[0])])
        dispatch=dict(receiver=vm,caller=0x424a6d,thread=17,
            before=[(_STORY_SNAP,[0]),(vm+0x64,[0])]+([(_STORY_SNAP+0xdac,u32(732))] if stale else []),
            between=[(_STORY_SNAP+0xdac,u32(735))],unclosed=unclosed)
        barrier=dict(receiver=vm,caller=0x424a6d,thread=17,between=[
            (_STORY_SNAP,[1]),(_STORY_SNAP+0xdac,u32(731 if same_pc else 741)),(vm+0x64,[1]),
            (avg+0x55,[3]),(sub+0x1f8,u32(1)),(marker+0x25,[1])])
        return dict(_ctl_pump(between=((HYP+0x388,u32(0)),(panel+0x54,u32(0)),(panel+0x51,[0]))),
            storyReleases=[release], dispatches=[] if no_dispatch else [dispatch,barrier],
            afterClick=[_ctl_rpc('controlClickResult')])

    def test_motion_installed_on_same_owned_story_offer_and_closed_avg_callback(self):
        # Reuse the same exact-build native anchors and independent fake
        # heap, while driving the real UI-pump/catalog/AVG hook wiring.
        import re
        from test_hy_sr_motion import _NODE
        pins=[(int(p,16),list(bytes.fromhex(h))) for p,h in
              re.findall(r"\[(0x[0-9a-f]+),'([0-9a-f]+)'\]",_NODE.split("const [owner")[0])]
        stage,time,sep=0x770000,0x771000,0x772000
        avg,sub=_STORY_AVG,_STORY_SUB
        motion_state=[(avg+0x6c,u32(stage)),(stage,u32(0x5868a0)),
                      (avg+0xac,u32(0x7fffffff)),(sub+0xcc,u32(time)),(sub+0xd8,u32(sep)),
                      (sub+0x5d9,[1]),(sub+0x5ec,u32(14)),(0x5fd114,[1])]
        motion_state += component(_STORY_AVG_PANEL,0x5c9d20,ROOT,(0,0,640,480),
            children=(0x760100,_STORY_PANEL,_STORY_MARKER,time))
        motion_state += component(time,0x5c9d20,_STORY_AVG_PANEL,(500,3,100,26),children=(0x773000,sep))
        motion_state += component(sep,0x5c9d20,time,(35,2,11,21),children=(0x773100,))
        event=dict(receiver=avg,ticks=2,caller=0x41b6ab,thread=17,
                   between=[(sub+0x5ec,u32(16)),(sep+0x25,[0])])
        for fault in (None,"unclosed","wrong_caller","wrong_thread","pump_unclosed","stage_untyped","stage_null","stage_foreign"):
            with self.subTest(fault=fault):
                e=dict(event);state=list(motion_state)
                if fault=="stage_untyped":state += [(stage,u32(0x5875ec)),(0x5fd114,[0])]
                if fault=="stage_null":state += [(avg+0x6c,u32(0)),(0x5fd114,[0])]
                if fault=="stage_foreign":state += [(avg+0x6c,u32(sub)),(0x5fd114,[0])]
                if fault=="unclosed":e["unclosed"]=True
                if fault=="wrong_caller":e["caller"]=0x435a67
                if fault=="wrong_thread":e["thread"]=18
                pump_call=dict(_ctl_pump(),motionUpdates=[e],unclosed=fault=="pump_unclosed")
                result=self.run_catalog(*self.title_to_story(*state),
                    _ctl_rpc("requestControlMotion",1),_ctl_rpc("requestControlMotion",2),
                    pump_call,_ctl_rpc("controlMotionResult",2),_ctl_rpc("controlMotionResult",2),
                    rows=pins,motion=True)
                self.assertTrue(result["motionReady"],result)
                self.assertEqual(result["returns"][-4:-2],[False,True],result)
                got=result["returns"][-2]
                self.assertIsNone(result["returns"][-1])
                if fault in ("unclosed","wrong_caller","wrong_thread","pump_unclosed"):
                    self.assertIsNone(got,result)
                else:
                    self.assertEqual(got["generation"],2)
                    self.assertEqual(got["sample"]["clock"],
                        {"status":"observed","before":[14,1],"after":[16,0]})
                    self.assertEqual(got["sample"]["rain"],{"status":"unverified"})

    def test_motion_same_visible_calendar_slide_must_reach_ordinary_settled_delivery(self):
        import re
        from test_hy_sr_motion import _NODE
        pins=[(int(p,16),list(bytes.fromhex(h))) for p,h in
              re.findall(r"\[(0x[0-9a-f]+),'([0-9a-f]+)'\]",_NODE.split("const [owner")[0])]
        stage,time,sep=0x770000,0x771000,0x772000
        avg,sub=_STORY_AVG,_STORY_SUB
        # Generated clipped visible envelope, not an asserted stock enum or
        # position. Its actual recorded endpoint follows the documented
        # ordinary diagonal show and settled TimeWin state.
        state=[(avg+0x6c,u32(stage)),(stage,u32(0x5868a0)),(avg+0xac,u32(0x7fffffff)),
               (sub+0xcc,u32(time)),(sub+0xd8,u32(sep)),(sub+0x5d9,[2]),
               (sub+0x5ec,u32(14)),(0x5fd114,[1]),(0x5e13d7,[1])]
        state+=component(_STORY_AVG_PANEL,0x5c9d20,ROOT,(0,0,640,480),
            children=(0x760100,_STORY_PANEL,_STORY_MARKER,time))
        state+=component(time,0x5c9d20,_STORY_AVG_PANEL,(620,(-19)&0xffffffff,81,26),children=(0x773000,sep))
        state+=component(sep,0x5c9d20,time,(35,2,11,21),children=(0x773100,))
        def pulse(phase,rows=()):
            return dict(_ctl_pump(),motionUpdates=[dict(receiver=avg,ticks=1,caller=0x41b6ab,thread=17,
                between=[(sub+0x5ec,u32(phase)),(sep+0x25,[int(phase<15)]),*rows])])
        first=pulse(15,[(time+0x68,u32(600)),(time+0x6c,u32((-13)&0xffffffff))])
        settle=pulse(16,[(sub+0x5d9,[1]),(time+0x68,u32(559)),(time+0x6c,u32(0))])
        stable=pulse(17)
        packet=self.run_catalog(*self.title_to_story(*state),_ctl_rpc("requestControlMotion",2),
            first,_ctl_rpc("controlMotionResult",2),settle,_ctl_rpc("controlMotionResult",2),
            stable,_ctl_rpc("controlMotionResult",2),rows=pins,motion=True)["returns"][-4:]
        self.assertEqual(packet[:3],[True,None,None],packet)
        self.assertEqual(packet[-1]["sample"]["clock"],{"status":"observed","before":[16,0],"after":[17,0]},packet)
        self.assertEqual(packet[-1]["sample"]["rain"],{"status":"unverified"})
        for fault in ("disabled","reverse","hidden","foreign","lost_wait","unclosed"):
            with self.subTest(fault=fault):
                initial=[*state]
                between=[]
                if fault=="disabled":initial.append((0x5e13d7,[0]))
                if fault=="reverse":between=[(time+0x68,u32(620)),(time+0x6c,u32((-19)&0xffffffff))]
                if fault=="hidden":between=[(time+0x25,[0])]
                if fault=="foreign":between=[(sub+0xd8,u32(0x778000))]
                if fault=="lost_wait":between=[(_STORY_SNAP+0xdac,u32(912))]
                replaced=pulse(16,between)
                if fault=="unclosed":replaced["motionUpdates"][0]["unclosed"]=True
                terminal=pulse(17,[(0x5e13d7,[1]),(time+0x25,[1]),(sub+0xd8,u32(sep)),
                    (_STORY_SNAP+0xdac,u32(731)),(sub+0x5d9,[1]),(time+0x68,u32(559)),(time+0x6c,u32(0))])
                got=self.run_catalog(*self.title_to_story(*initial),_ctl_rpc("requestControlMotion",2),
                    first,_ctl_rpc("controlMotionResult",2),replaced,_ctl_rpc("controlMotionResult",2),
                    terminal,_ctl_rpc("controlMotionResult",2),pulse(18),_ctl_rpc("controlMotionResult",2),
                    rows=pins,motion=True)["returns"][-5:]
                self.assertTrue(all(x is None or x["sample"]["clock"]["status"]=="unverified" for x in got[1:]),got)
        # A different genuinely active facet already closed on the first
        # pump. A later calendar settle cannot replace that earlier positive.
        stage_panel,rain,rain2,mask=0x775000,0x776000,0x777000,0x778000
        weather=stage+0x1c4
        positive=[*state,(0x5fd114,[0]),(stage+0xa1,[1]),(stage+0x50,u32(stage_panel)),
            (stage+0x70,u32(rain)),(stage+0x90,u32(rain2)),(stage+0x880,u32(0)),
            (weather,[1]),(weather+8,u32(mask)),(weather+0xc,u32(5)),(weather+0x10,u32(1))]
        positive+=component(_STORY_AVG_PANEL,0x5c9d20,ROOT,(0,0,640,480),
            children=(0x760100,_STORY_PANEL,_STORY_MARKER,time,stage_panel))
        positive+=component(stage_panel,0x5c9d20,_STORY_AVG_PANEL,(0,0,640,480),children=(0x779000,rain,rain2))
        positive+=component(rain,0x5c9d20,stage_panel,(0,0,640,480),children=(0x77a000,))
        positive+=component(rain2,0x5c9d20,stage_panel,(0,0,640,480),children=(0x77b000,))
        positive += [(rain+0x140,u32(0x42e340)),(rain+0x144,u32(stage)),(rain2+0x25,[0])]
        first_rain=pulse(15,[(time+0x68,u32(600)),(time+0x6c,u32((-13)&0xffffffff)),(weather+0x10,u32(0))])
        got=self.run_catalog(*self.title_to_story(*positive),_ctl_rpc("requestControlMotion",2),
            first_rain,_ctl_rpc("controlMotionResult",2),settle,stable,_ctl_rpc("controlMotionResult",2),
            rows=pins,motion=True)["returns"][-3:]
        self.assertEqual(got[1]["sample"]["rain"],{"status":"observed","before":[1],"after":[0],"regenerated":True},got)
        self.assertEqual(got[1]["sample"]["clock"],{"status":"unverified"})
        self.assertIsNone(got[2],got)

    def test_rejected_read_only_story_hud_does_not_interrupt_same_wait_motion(self):
        import re
        from test_hy_sr_motion import _NODE
        pins=[(int(p,16),list(bytes.fromhex(h))) for p,h in
              re.findall(r"\[(0x[0-9a-f]+),'([0-9a-f]+)'\]",_NODE.split("const [owner")[0])]
        stage,time,sep=0x770000,0x771000,0x772000
        avg,sub=_STORY_AVG,_STORY_SUB
        state=[(avg+0x6c,u32(stage)),(stage,u32(0x5868a0)),(avg+0xac,u32(0x7fffffff)),
               (sub+0xcc,u32(time)),(sub+0xd8,u32(sep)),(sub+0x5d9,[1]),(sub+0x5ec,u32(14)),(0x5fd114,[1])]
        state+=component(_STORY_AVG_PANEL,0x5c9d20,ROOT,(0,0,640,480),
            children=(0x760100,_STORY_PANEL,_STORY_MARKER,time))
        state+=component(time,0x5c9d20,_STORY_AVG_PANEL,(500,3,100,26),children=(0x773000,sep))
        state+=component(sep,0x5c9d20,time,(35,2,11,21),children=(0x773100,))
        state += [(node+0x28,[0]) for node in (time,sep)]
        update=dict(_ctl_pump(),motionUpdates=[dict(receiver=avg,ticks=2,caller=0x41b6ab,thread=17,
                            between=[(sub+0x5ec,u32(16)),(sep+0x25,[0])])])
        result=self.run_catalog(*self.title_to_story(*self.story_hud_rows(),*state),
            _ctl_rpc("requestControlMotion",2),_ctl_rpc("watchControlClick",2,"tsubwinunit.auxiliaryone"),
            update,_ctl_rpc("controlMotionResult",2),rows=pins,motion=True)
        self.assertIn("tsubwinunit.auxiliaryone",result["returns"][7]["candidates"],result)
        self.assertEqual(result["returns"][-3:-1],[True,False],result)
        self.assertEqual(result["returns"][-1]["sample"]["clock"],
                         {"status":"observed","before":[14,1],"after":[16,0]},result)

    def test_optional_motion_attach_failure_keeps_real_story_offer(self):
        import re
        from test_hy_sr_motion import _NODE
        pins=[(int(p,16),list(bytes.fromhex(h))) for p,h in
              re.findall(r"\[(0x[0-9a-f]+),'([0-9a-f]+)'\]",_NODE.split("const [owner")[0])]
        for fault in ("attach_throw","attach_null","flush_throw","detach_throw"):
            with self.subTest(fault=fault):
                steps=self.title_to_story()
                late=[dict(_ctl_pump(),motionUpdates=[dict(receiver=_STORY_AVG,ticks=2,
                    caller=0x41b6ab,thread=17)])] if fault=="detach_throw" else []
                result=self.run_catalog(*steps,_ctl_rpc("requestControlMotion",2),*late,
                        _ctl_rpc("controlMotionResult",2),_ctl_rpc("controlView"),
                        rows=pins,motion=True,motionFault=fault)
                self.assertTrue(result["ready"],result)
                self.assertFalse(result["motionReady"],result)
                self.assertEqual(result["returns"][-3:-1],[False,None],result)
                self.assertEqual(result["returns"][-1]["state"]["scene"],"story_wait")

    def actual_clock_panel_and_canvas_handoff(self, fault=None, install_failure=None, shared=False,
                                              foreign=False, rhythm_fault=None):
        # Real source hooks on one generated normal owned pump, not a
        # simulated native receipt. The retained source crop never leaves JS.
        import re
        from test_hy_sr_motion import _NODE
        pins = [(int(p,16),list(bytes.fromhex(h))) for p,h in
                re.findall(r"\[(0x[0-9a-f]+),'([0-9a-f]+)'\]", _NODE.split("const [owner")[0])]
        stage,time,sep,backing=0x770000,0x771000,0x772000,0x774000
        avg,sub=_STORY_AVG,_STORY_SUB
        fp,sp,driver,target,scratch=0x7b0100,0x7afe00,0x7c0000,0x7d0000,0x7e0000
        raster,sraster,VEC=0x2000000,0x2100000,0x7f0000
        pitch=1296
        x,y,w,h=535,5,11,21
        motion_state=[(avg+0x6c,u32(stage)),(stage,u32(0x5868a0)),(avg+0xac,u32(0x7fffffff)),
                      (sub+0xcc,u32(time)),(sub+0xd8,u32(sep)),(sub+0x5d9,[1]),(sub+0x5ec,u32(14)),
                      (0x5fd114,[1]),(sep+0x140,u32(0)),(sep+0x5c,u32(backing)),
                      (backing+0x34,[1]),(backing+0x38,u32(w)),(backing+0x3c,u32(h))]
        motion_state += component(_STORY_AVG_PANEL,0x5c9d20,ROOT,(0,0,640,480),
                                  children=(0x760100,_STORY_PANEL,_STORY_MARKER,time))
        motion_state += component(time,0x5c9d20,_STORY_AVG_PANEL,(500,3,100,26),children=(0x773000,sep))
        motion_state += component(sep,0x5c9d20,time,(35,2,w,h),children=(0x773100,))
        DRAW,COPY,UNLOCK,HANDOFF,COMPOSE,PANEL_DRAW=0x419eac,0x4cd314,0x4abda8,0x4aea48,0x4db194,0x4da13c
        pins += [(p,list(bytes.fromhex(code))) for p,code in (
            (DRAW,'558bec81c44cfdffff'),(COPY,'558bec83c4b8535657'),(UNLOCK,'538bd88a433484c0'),
            (HANDOFF,'558bec83c4cc5356'),(0x41ab53,'ff524c'),(COMPOSE,'558bec81c404feffff5356578955908bd8'))]
        for ret,site in ((0x4168f4,DRAW),(0x41ab10,COPY),(0x41aca4,HANDOFF),
                         (0x41a223,COMPOSE),(0x4db118,PANEL_DRAW),(0x4db50c,PANEL_DRAW)):
            pins += [(ret-5,[0xe8]),(ret-4,u32((site-ret)&0xffffffff))]
        pins += [(p,u32(v)) for p,v in (
            (0x5c2480+0x48,0x4abc88),(0x5c2480+0x4c,UNLOCK),(HYP+0x4d0,driver),(HYP+0x31c,scratch),
            (driver,0x5c23fc),(driver+0x24,HYP),(driver+0x5c,target),(driver+0x58,target),
            (target,0x5c2480),(target+0x38,640),(target+0x3c,480),(target+0x7c,0x7d1000),
            (target+0x48,raster),(target+0x4c,pitch),(scratch+0x38,640),(scratch+0x3c,480),
            (scratch+0x48,sraster),(scratch+0x4c,pitch),(fp-0x98,HYP),(fp-0xa4,scratch),
            (fp-0x1c,VEC),(fp-0x18,VEC+16))]
        pins += [(p,[v]) for p,v in (
            (0x57dd6b,1),(driver+0x33,1),(driver+0x48,1),(driver+0x6c,0),
            (target+0x34,1),(target+0x40,2),(target+0x41,1),
            (scratch+0x34,1),(scratch+0x40,2),(scratch+0x41,1),(scratch+0x42,0))]
        def paint_rows(base,show=False):
            pixels=[base&255,base>>8]*w
            return [(sraster+(y+i)*pitch+x*2,([0x5d]+pixels[1:] if show and i==0 else pixels)) for i in range(h)]
        def target_rows(base,show=False,overlay=False):
            rows=paint_rows(base,show)
            return [(r-sraster+raster,([0x44]+data[1:] if overlay and i==0 else data))
                    for i,(r,data) in enumerate(rows)]
        def enter(name,site,caller,rows=(),**regs):
            return dict(kind='enter',name=name,site=site,caller=caller,regs=regs,rows=list(rows))
        def leave(name,site,rows=()):
            return dict(kind='leave',name=name,site=site,rows=list(rows))
        def canvas(visible,fault=None):
            right=x+w-(1 if fault=='partial' else 0)
            events=[enter('draw',DRAW,0x4168f4,eax=HYP,esp=fp+4),
                    enter('compose',COMPOSE,0x41a223,
                        rows=paint_rows(0x1234)+[(scratch+0x43,[1]),(scratch+0x44,u32(1))],
                        eax=ROOT,edx=scratch,ebp=fp)]
            if fault in ('nested_foreign','nested_owned'):
                events += [enter('nested',COMPOSE,0x41a224 if fault=='nested_foreign' else 0x41a223,
                    eax=ROOT,edx=scratch,ebp=fp),leave('nested',COMPOSE)]
            if visible:
                events += [enter('panel',PANEL_DRAW,0x4db119 if fault=='wrong_caller' else 0x4db118,
                                 eax=sep,edx=scratch),
                           leave('panel',PANEL_DRAW,paint_rows(0x1234,True))]
            events += [leave('compose',COMPOSE),
                enter('copy',COPY,0x41ab10,
                      rows=[(target+0x43,[1]),(target+0x44,u32(1))]+[(p,u32(v)) for p,v in
                           ((fp-0x184,x),(fp-0x180,y),(fp-0x17c,right),(fp-0x178,y+h),
                            (sp+4,h),(sp+8,right-x),(sp+12,y),(sp+16,x),(sp+20,scratch))],
                      eax=target,edx=x,ecx=y,ebx=0,ebp=fp,esp=sp),
                leave('copy',COPY,target_rows(0x1234,visible,overlay=fault=='overlay')),
                enter('unlock',UNLOCK,0x41ab56,eax=target,ebp=fp),
                leave('unlock',UNLOCK,[(target+0x43,[0]),(target+0x44,u32(0))]),
                enter('handoff',HANDOFF,0x41aca4,eax=driver,ebp=fp),
                leave('handoff',HANDOFF),leave('draw',DRAW,[(scratch+0x43,[0]),(scratch+0x44,u32(0))])]
            return events
        def pulse(ticks,phase,visible,events=()):
            return dict(_ctl_pump(),motionUpdates=[dict(receiver=avg,ticks=ticks,caller=0x41b6ab,thread=17,
                between=[(sub+0x5ec,u32(phase)),(sep+0x25,[int(visible)])])],canvasEvents=list(events))
        if shared:
            # The ordinary raw catalog installs its independent rhythm
            # observer before optionally enabling clock paint.
            pins += _audio_rhythm_fixture()[0]
        if foreign:
            pins += [(COMPOSE,[0xe9])]
        handoffs = install_failure is None and not foreign
        first = pulse(2,16,False,canvas(False) if handoffs else [])
        later = []
        if handoffs and fault!='idle':
            later += [pulse(15,1,True,canvas(True,'overlay' if fault=='late_pump' else fault))]
        if handoffs and fault and fault!='nested_foreign':
            later += [{'advance':1250}]
        if fault=='late_pump':
            later += [pulse(1,2,True)]
        got=self.run_catalog(*self.title_to_story(*motion_state),_ctl_rpc('requestControlMotion',2),
            first,_ctl_rpc('controlMotionResult',2),*later,
            _ctl_rpc('controlMotionResult',2),rows=pins,motion=True,clockPaint=True,
            **({'rhythmView':True,'patchCompose':True,'rhythmFault':rhythm_fault} if shared else {}),
            **(install_failure or {}))
        self.assertTrue(got['motionReady'],got)
        if shared:
            self.assertEqual(got['sites'].count(COMPOSE),0 if foreign else 1,got)
        self.assertEqual(got['messages'],[],got)
        self.assertTrue(got['returns'][4]) # normal title-to-story bridge remains available
        self.assertTrue(any(isinstance(r,dict) and r.get('state')=={'scene':'story_wait','selection':'none'} for r in got['returns']))
        self.assertTrue(got['returns'][-3])
        if handoffs:
            self.assertTrue(all(site in got['sites'] for site in (DRAW,COPY,UNLOCK,HANDOFF,COMPOSE,PANEL_DRAW)),got)
            self.assertIsNone(got['returns'][-2])
            result=got['returns'][-1]
        else:
            result=got['returns'][-2]
            self.assertIsNone(got['returns'][-1])
        self.assertEqual(result['generation'],2)
        self.assertEqual(result['sample']['paint'],'unverified' if fault and fault!='nested_foreign' or not handoffs else 'changed')
        self.assertEqual(result['sample']['clock'], {'status':'observed','before':[14,1],'after':[16,0]})
        return result

    def test_shared_compose_observer_survives_actual_inline_prologue_rewrite(self):
        self.actual_clock_panel_and_canvas_handoff(shared=True)
        # Rhythm's unrelated optional Sheet attachment can fail after the
        # compose hook was already activated; clock remains independent.
        self.actual_clock_panel_and_canvas_handoff(shared=True,rhythm_fault='attach_null')
        self.actual_clock_panel_and_canvas_handoff(shared=True,foreign=True)
        self.actual_clock_panel_and_canvas_handoff(shared=True,fault='nested_foreign')
        self.actual_clock_panel_and_canvas_handoff(shared=True,fault='nested_owned')

    def test_same_owned_motion_request_observes_actual_clock_panel_and_canvas_handoff(self):
        for fault in (None,'partial','wrong_caller','overlay','idle','late_pump'):
            with self.subTest(fault=fault):
                self.actual_clock_panel_and_canvas_handoff(fault=fault)

    def test_optional_canvas_failure_preserves_menu_and_closed_logical_receipt(self):
        for at in (0x419eac,0x4cd314,0x4abda8,0x4aea48,0x4db194,0x4da13c):
            for mode in ('throw','missing'):
                with self.subTest(at=at,mode=mode):
                    self.actual_clock_panel_and_canvas_handoff(
                        install_failure={'canvasAttach':[at,mode], 'canvasDetachThrows':True})
        self.actual_clock_panel_and_canvas_handoff(
            install_failure={'canvasFlushThrows':True,'canvasDetachThrows':True})

    def test_title_story_and_fresh_native_dispatch_in_same_catalog(self):
        for same_pc in (False,True):
            with self.subTest(same_pc=same_pc):
                got=self.run_catalog(*self.title_to_story(),*self.watch_story(),self.release_dispatch(same_pc=same_pc),
                    _ctl_rpc('controlClickResult'),_ctl_pump(),_ctl_rpc('controlClickResult'),
                    _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'))
                self.assertEqual(got['sites'],[0x424b14,0x436acc,0x4d4b20,0x4d82e4,0x4d8408,0x4d8800,PUMP])
                self.assertEqual(got['messages'],[])
                r=got['returns']
                self.assertEqual(r[1]['state'],{'scene':'title','selection':'none'})
                self.assertTrue(r[4])
                self.assertEqual(r[5]['status'],'native_click_observed')
                story=dict(generation=2,candidates=[_STORY_ID],catalog_complete=False,state={'scene':'story_wait','selection':'none'})
                self.assertEqual(r[7],story)
                self.assertEqual(r[9],{'generation':2,'point':[252,318],'window':444})
                self.assertTrue(r[10])
                self.assertEqual(r[11:13],[None,None])
                self.assertEqual(r[13],{'id':_STORY_ID,'generation':2,'status':'native_advance_observed',
                    'host_attributed':False,'successor':'observed'})
                self.assertEqual(r[14:],[True,dict(story,generation=3)])

    def story_hud_rows(self):
        # Same live front AVG/SubWin typed owner. The generated DFM field
        # names are unrelated, not a stock route or button-name allowlist.
        hud_a,hud_b,hud_hidden,hud_disabled,hud_foreign=range(0x75a000,0x75f000,0x1000)
        sub,panel=_STORY_SUB,_STORY_PANEL
        fields=((0x90,"AuxiliaryOne"),(0x94,"AuxiliaryTwo"),(0x98,"Hidden"),
                (0x9c,"Disabled"),(0xa0,"Foreign"))
        rows=_ctl_rtti(sub,0x5875ec,"TSubWinUnit",fields,OTHER_HANDLER)+[(0x5875ec-0x28,u32(0x738))]
        rows += [(sub+off,u32(node)) for (off,_),node in zip(fields,(hud_a,hud_b,hud_hidden,hud_disabled,hud_foreign))]
        # The old WAIT fixture's marker is decorative, not a click.
        rows += [(_STORY_MARKER+0x148,[0])]
        rows += component(panel,0x5c9d20,_STORY_AVG_PANEL,(35,20,530,450),
                          children=(0x760200,_STORY_BACK,hud_a,hud_b,hud_hidden,hud_disabled,hud_foreign))
        for i,node in enumerate((hud_a,hud_b,hud_hidden,hud_disabled,hud_foreign)):
            rows += component(node,0x5c9e94,panel,(410,40+i*30,25,25),callback=OTHER_HANDLER,
                              children=(0x77a000+i*0x100,)) + [(node+0xc,u32(100+i)),(node+0x28,[0]),
                              (node+0xb4,u32(sub)),(node+0x58,u32(0))]
        rows += [(hud_hidden+0x25,[0]),(hud_disabled+0x24,[0])]
        # A real foreign bound receiver of exactly the same published
        # class must not be projected as this live SubWin's control.
        other=0x75f000
        rows += [(other,u32(0x5875ec)),(other+0xa0,u32(hud_foreign)),(hud_foreign+0xb4,u32(other))]
        rows += [(other+off,u32(0)) for off in (0x90,0x94,0x98,0x9c)]
        return rows

    def test_story_generic_hud_discovery_preserves_only_manual_advance_lease(self):
        expected=sorted(["tsubwinunit.auxiliaryone","tsubwinunit.auxiliarytwo",_STORY_ID])
        got=self.run_catalog(*self.title_to_story(*self.story_hud_rows()),
            _ctl_rpc("watchControlClick",2,"tsubwinunit.auxiliaryone"),_ctl_rpc("controlView"),
            *self.watch_story(),self.release_dispatch(),_ctl_rpc("controlClickResult"),
            _ctl_pump(),_ctl_rpc("controlClickResult"),_ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"))
        r=got["returns"]
        self.assertEqual(r[7]["candidates"],expected,got)
        self.assertFalse(r[8],got) # Discovery never grants native HUD input.
        self.assertEqual(r[9],r[7],got) # No consumed/rebound lease.
        self.assertEqual(r[-1]["candidates"],expected,got)
        self.assertEqual(r[-3]["status"],"native_advance_observed",got)

    def test_story_hud_read_only_identity_must_close_but_cannot_veto_manual_advance(self):
        hud=0x75a000
        # A changed optional binding within a refresh is not a newly
        # closed generation even when the strict manual WAIT is unchanged.
        got=self.run_catalog(*self.title_to_story(*self.story_hud_rows()),
            _ctl_rpc("requestControlView",2),_ctl_pump(between=((hud+0xb0,u32(0)),)),_ctl_rpc("controlView"))
        self.assertIsNone(got["returns"][-1],got)
        # A separately armed ordinary manual advance depends on its
        # existing strict WAIT proof, not on unrelated observed-only HUD
        # callback identity or paint geometry.
        watch=list(self.watch_story())
        watch[1]=_ctl_pump(between=((hud+0xb0,u32(0)),))
        got=self.run_catalog(*self.title_to_story(*self.story_hud_rows()),*watch,
            self.release_dispatch(),_ctl_rpc("controlClickResult"),_ctl_pump(),_ctl_rpc("controlClickResult"),
            _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"))
        self.assertEqual(got["returns"][-3]["status"],"native_advance_observed",got)
        self.assertEqual(got["returns"][-1]["candidates"],sorted(["tsubwinunit.auxiliarytwo",_STORY_ID]),got)

    def test_story_hud_clipping_is_actual_generic_geometry(self):
        rows=self.story_hud_rows()+[(0x75a000+0x68,u32(1000))]
        got=self.run_catalog(*self.title_to_story(*rows))
        self.assertEqual(got["returns"][-1]["candidates"],sorted(["tsubwinunit.auxiliarytwo",_STORY_ID]),got)

    def test_story_unknown_generic_subtree_does_not_fabricate_or_veto_wait(self):
        # Unknown visible generated control type: generic tree cannot
        # complete. Preserve the separately proved manual WAIT only.
        rows=self.story_hud_rows()+[(0x75a000,u32(0x5ca999))]
        got=self.run_catalog(*self.title_to_story(*rows),*self.watch_story(),self.release_dispatch(),
            _ctl_rpc("controlClickResult"),_ctl_pump(),_ctl_rpc("controlClickResult"),
            _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"))
        self.assertEqual(got["returns"][7]["candidates"],[_STORY_ID],got)
        self.assertFalse(got["returns"][7]["catalog_complete"],got)
        self.assertEqual(got["returns"][-3]["status"],"native_advance_observed",got)
        self.assertEqual(got["returns"][-1]["candidates"],[_STORY_ID],got)

    def test_story_move_entry_must_be_same_wait_even_if_restored_before_return(self):
        for at,bad,good in ((_STORY_AVG+0x55,[2],[3]),(_STORY_AVG+0x81,[1],[0])):
            with self.subTest(at=at):
                got=self.run_catalog(*self.title_to_story(),*self.watch_story()[:3],
                    _ctl_pump(moves=(_ctl_move(252,318,before=((HYP+0x388,u32(2)),(at,bad)),
                        between=((ROOT+0x58,u32(_STORY_AVG_PANEL)),(_STORY_AVG_PANEL+0x58,u32(_STORY_PANEL)),
                                 (HYP+0x388,u32(1)),(at,good))),),between=((HYP+0x388,u32(0)),)),
                    _ctl_rpc('controlHit',2))
                self.assertFalse(got['returns'][-1])

    def test_previously_closed_story_hover_survives_only_same_pending_native_wait(self):
        # A genuine native normal mouse-down/dispatch is still required.
        # No pending record can establish a new public idle hit or resurrect
        # a changed WAIT, even if the old fields are restored by Down.
        p, avg, sub = _STORY_PANEL, _STORY_AVG, _STORY_SUB
        changes = {
            "valid": ((), ()),
            "foreign_owner": (((avg+0x74,u32(0)),), ((avg+0x74,u32(sub)),)),
            "window": (((HYP+0x14c,u32(445)),), ((HYP+0x14c,u32(444)),)),
            "mode": (((avg+0x55,[2]),), ((avg+0x55,[3]),)),
            "cursor": (((_STORY_SNAP+0xdac,u32(732)),), ((_STORY_SNAP+0xdac,u32(731)),)),
            "receiver": (((p+0xe4,u32(0)),), ((p+0xe4,u32(sub)),)),
            "route": (((_STORY_AVG_PANEL+0x58,u32(_STORY_MARKER)),), ((_STORY_AVG_PANEL+0x58,u32(p)),)),
            "torn_route": ((), ((_STORY_AVG_PANEL+0x58,u32(p)),)),
            "wrong_move": ((), ()),
            "no_prior": (((ROOT+0x58,u32(_STORY_AVG_PANEL)),(_STORY_AVG_PANEL+0x58,u32(p))), ()),
        }
        for case,(bad,restore) in changes.items():
            with self.subTest(case=case):
                watch=self.watch_story()[:3] if case=="no_prior" else self.watch_story()
                pending=_ctl_pump((HYP+0x388,u32(1)),*bad)
                if case=="torn_route":
                    # The second private WAIT read is after the first
                    # selected-route check. A changed route at that closure
                    # must revoke the prior hit, not survive an ABA.
                    pending={**pending,"tear":{"at":sub+0x108,"n":2,
                                  "rows":[(_STORY_AVG_PANEL+0x58,u32(_STORY_MARKER))]}}
                if case=="wrong_move":
                    pending=_ctl_pump(moves=(_ctl_move(253,318,before=((HYP+0x388,u32(2)),),
                        between=((HYP+0x388,u32(1)),)),),between=((HYP+0x388,u32(1)),))
                release={**self.release_dispatch(),"rows":restore}
                got=self.run_catalog(*self.title_to_story(),_ctl_rpc("controlAudioResult",1,2),
                    *watch,pending,_ctl_rpc("controlHit",2),_ctl_rpc("controlClickResult"),
                    release,_ctl_rpc("controlClickResult"),_ctl_pump(),_ctl_rpc("controlClickResult"),
                    audio_starts=True)
                self.assertTrue(got["ready"],got)
                receipt={"id":_STORY_ID,"generation":2,"status":"native_advance_observed",
                         "host_attributed":False,"successor":"observed"}
                # Pending maintains only the earlier private hit. Its public
                # hit remains false, and actual closed successor is separate.
                self.assertEqual(got["returns"][-5:-1],[False,None,None,None],got)
                self.assertEqual(got["returns"][-1],receipt if case=="valid" else None,got)

    def test_armed_story_rechecks_exact_wait_without_optional_hud_walk(self):
        receipt = {"generation": 2, "status": "native_advance_observed",
                   "host_attributed": False, "successor": "observed"}
        for novel in (False, True):
            identity = "tsubwinunit.novelwinmousedown" if novel else _STORY_ID
            layout = self.novel_story_layout() if novel else []
            for changed in (False, True):
                with self.subTest(novel=novel, changed_wait=changed):
                    # Only an optional generic walk would read the marker's
                    # mouse flag. Ordinary queue ingress during that redundant
                    # walk used to retire an otherwise unchanged owned WAIT.
                    # A torn exact registered receiver still must refuse.
                    addr = _STORY_PANEL + 0xe4 if changed else _STORY_MARKER + 0x27
                    value = [(_STORY_PANEL + 0xe4, u32(0))] if changed else [(HYP+0x388, u32(1))]
                    pulse = {**_ctl_pump(), "tear": {"at": addr, "n": 2 if changed else 1, "rows": value}}
                    release = self.release_dispatch()
                    if novel:
                        call = release["storyReleases"][0]
                        call["before"] += [(_STORY_STACK+8,u32(0x4377a6)),(_STORY_STACK+12,u32(0x4323dc))]
                        call["between"] += [(_STORY_SUB+0x5a4,u32(0))]
                        release["dispatches"][1]["between"] += [(_STORY_SUB+0x5a4,u32(1))]
                    release["rows"] = [(HYP+0x388,u32(0)),(_STORY_PANEL+0xe4,u32(_STORY_SUB))]
                    got = self.run_catalog(*self.title_to_story(*layout), *self.watch_story(identity),
                        pulse, _ctl_rpc("controlClickResult",True), release,
                        _ctl_pump(), _ctl_rpc("controlClickResult",True))
                    expected_failure = {"id":identity,"generation":2,"refused":"story_watch_armed_binding_lost"}
                    self.assertIs(got["returns"][10], True, got)
                    self.assertEqual(got["returns"][-3], expected_failure if changed else None, got)
                    self.assertEqual(got["returns"][-1], expected_failure if changed else {"id":identity,**receipt}, got)
                    if changed:
                        self.assertNotIn({"id":identity,**receipt}, got["returns"])

    def test_queue_ingress_during_armed_story_exact_read_pair(self):
        # The normal input producer may enqueue while the owned worker
        # reads an unchanged WAIT. A previously closed hover is private
        # until the exact subsequent Down/VM/pump receipts close.
        p, avg, sub = _STORY_PANEL, _STORY_AVG, _STORY_SUB
        mutations = {
            "valid": ((), ()),
            "receiver": (((p+0xe4,u32(0)),), ((p+0xe4,u32(sub)),)),
            "route": (((_STORY_AVG_PANEL+0x58,u32(_STORY_MARKER)),),
                      ((_STORY_AVG_PANEL+0x58,u32(p)),)),
            "capture": (((p+0x54,u32(p)),), ((p+0x54,u32(0)),)),
            "cursor": (((_STORY_SNAP+0xdac,u32(732)),),
                       ((_STORY_SNAP+0xdac,u32(731)),)),
            "modal": (((avg+0x81,[1]),), ((avg+0x81,[0]),)),
            "late_queue": ((), ()),
            "no_prior_hover": ((), ()),
        }
        for novel in (False, True):
            identity = "tsubwinunit.novelwinmousedown" if novel else _STORY_ID
            layout = self.novel_story_layout() if novel else []
            receipt = {"id":identity,"generation":2,"status":"native_advance_observed",
                       "host_attributed":False,"successor":"observed"}
            refusal = {"id":identity,"generation":2,"refused":"story_watch_armed_binding_lost"}
            for case,(bad,restore) in mutations.items():
                with self.subTest(novel=novel,case=case):
                    watch = self.watch_story(identity)
                    if case=="no_prior_hover":
                        watch = (*watch[:3],_ctl_pump(
                            (ROOT+0x58,u32(_STORY_AVG_PANEL)),
                            (_STORY_AVG_PANEL+0x58,u32(p))),
                            _ctl_rpc("controlHit",2))
                    pulse = {**_ctl_pump(), "tear": {"at": p+0xe4,
                        "n":3 if case=="late_queue" else 2,
                        "rows":[(HYP+0x388,u32(1)), *bad]}}
                    release = self.release_dispatch()
                    if novel:
                        call = release["storyReleases"][0]
                        call["before"] += [(_STORY_STACK+8,u32(0x4377a6)),(_STORY_STACK+12,u32(0x4323dc))]
                        call["between"] += [(sub+0x5a4,u32(0))]
                        release["dispatches"][1]["between"] += [(sub+0x5a4,u32(1))]
                    release["rows"] = [(HYP+0x388,u32(0)), *restore]
                    got=self.run_catalog(*self.title_to_story(*layout), *watch,
                        pulse, _ctl_rpc("controlHit",2), _ctl_rpc("controlClickResult",True),
                        release, _ctl_pump(), _ctl_rpc("controlClickResult",True))
                    returns=got["returns"]
                    self.assertIs(returns[10], case!="no_prior_hover")
                    # No new idle hit, point, or action acceptance from any
                    # pending record. The real closed successor is separate.
                    retained=case in ("valid","late_queue")
                    self.assertIs(returns[-4], False)
                    self.assertEqual(returns[-3], None if retained else refusal)
                    self.assertEqual(returns[-1], receipt if retained else refusal)
                    if not retained:
                        self.assertNotIn(receipt, returns)

    @staticmethod
    def story_cleanup_up(*,point=(252,318),count=1,kind=2,edge=None,between=(),during=()):
        # Existing native FIFO ABI: type byte +0, client x/y +4/+8,
        # 24-byte front; this is generated input, not a game resource.
        front=0x79f000
        rec=bytearray(24)
        rec[0]=kind
        struct.pack_into("<ii",rec,4,*point)
        release=_ctl_edge("up",x=point[0],y=point[1])
        if edge:release.update(edge)
        return dict(_ctl_pump((HYP+0x388,u32(count)),(HYP+0x360,u32(front)),(front,list(rec)),
            between=((HYP+0x388,u32(0)),*between),during=during),controlEdges=[release])

    def test_closed_story_dispatch_result_survives_only_its_later_ordinary_cleanup_up(self):
        receipt={"id":_STORY_ID,"generation":2,"status":"native_advance_observed",
                 "host_attributed":False,"successor":"observed"}
        for audio in (False,True):
            for requested in (False,True):
                for drained in (False,True):
                    with self.subTest(audio=audio,request_before_cleanup=requested,drained=drained):
                        # An actual native Down may already have dispatched
                        # and independently closed its next WAIT before the
                        # host's later ordinary physical Up is drained.
                        steps=[*self.title_to_story()]
                        if audio:steps.append(_ctl_rpc("controlAudioResult",1,2))
                        steps += [*self.watch_story(),self.release_dispatch(),_ctl_pump(),
                                  _ctl_rpc("controlClickResult")]
                        if requested:steps.append(_ctl_rpc("requestControlView"))
                        # It is a cleanup, not a new click: either native
                        # boolean return is valid, and the same queued
                        # record may be popped before the root callback.
                        cleanup=self.story_cleanup_up(edge={"consumed":not drained,
                            "before":((HYP+0x388,u32(0)),) if drained else ()},
                            during=(_ctl_rpc("controlClickResult"),_ctl_rpc("controlView"),
                                    _ctl_rpc("controlHit",2),_ctl_rpc("requestControlView")))
                        steps += [cleanup,_ctl_rpc("controlClickResult")]
                        if not requested:steps.append(_ctl_rpc("requestControlView"))
                        steps += [_ctl_pump(),_ctl_rpc("controlView")]
                        if audio:steps.append(_ctl_rpc("controlAudioResult",2,3))
                        got=self.run_catalog(*steps,audio_starts=audio)
                        rows=got["returns"]
                        # No public hit/offer or fresh request is admitted
                        # during this private pump. Only the *previous*
                        # independently closed receipt is retained.
                        end=len(rows)-1-int(audio)-int(not requested)
                        self.assertEqual(rows[end-5:end],[None,None,False,False,
                            None if requested else receipt],got)
                        self.assertEqual(rows.count(receipt),1 if requested else 2,got)
                        self.assertIsInstance(rows[-2 if audio else -1],dict,got)
                        self.assertEqual(rows[-2 if audio else -1]["generation"],3,got)
                        self.assertEqual(rows[-2 if audio else -1]["state"]["scene"],"story_wait",got)
                        if audio:self.assertEqual(rows[-1],{"generation":2,"successor_generation":3,
                            "status":"observed","starts":[]},got)

    def test_story_cleanup_rejects_unbound_queue_or_unclosed_native_up(self):
        receipt={"id":_STORY_ID,"generation":2,"status":"native_advance_observed",
                 "host_attributed":False,"successor":"observed"}
        clean=self.story_cleanup_up
        def extra(**args):
            return dict(clean(),**args)
        prior_up=dict(_ctl_pump(),controlEdges=[_ctl_edge("up",x=252,y=318)])
        prior_down=dict(_ctl_pump(),controlEdges=[_ctl_edge("down",x=252,y=318)])
        prior_move=_ctl_pump(moves=[_ctl_move(252,318)])
        cases={
            "wrong_queue_type": (clean(kind=1),{}),
            "multiple_records": (clean(count=2),{}),
            "wrong_queue_point": (clean(point=(253,318)),{}),
            "wrong_callback_point": (clean(edge={"x":253}),{}),
            "wrong_callback_root": (clean(edge={"root":_STORY_PANEL}),{}),
            "wrong_callback_thread": (clean(edge={"thread":18}),{}),
            "wrong_return_thread": (clean(edge={"closeThread":18}),{}),
            "wrong_callback_button": (clean(edge={"button":1}),{}),
            "wrong_callback_caller": (clean(edge={"caller":0x4d892d}),{}),
            "unreturned_up": (clean(edge={"unclosed":True}),{}),
            "unreturned_pump": (extra(unclosed=True),{}),
            "wrong_closure_thread": (extra(closeThread=18),{}),
            "not_observed": (extra(controlEdges=[]),{}),
            "optional_observer_failed": (extra(controlEdges=[]),{"pointerAttach":"up_throw"}),
            "duplicate_callback": (extra(controlEdges=[_ctl_edge("up",x=252,y=318)]*2),{}),
            "competing_down": (extra(controlEdges=[_ctl_edge("down",x=252,y=318),
                                                   _ctl_edge("up",x=252,y=318)]),{}),
            "competing_move": (extra(controlMoves=[_ctl_move(252,318)]),{}),
            "competing_dispatch": (extra(dispatches=self.release_dispatch()["dispatches"][:1]),{}),
            "competing_story": (extra(storyReleases=self.release_dispatch()["storyReleases"]),{}),
            "undrained_queue": (clean(between=((HYP+0x388,u32(1)),)),{}),
            "different_front_at_entry": (clean(edge={"before":((HYP+0x360,u32(0x792000)),),
                                                       "between":((HYP+0x360,u32(0x79f000)),)}),{}),
            "different_count_at_return": (clean(edge={"between":((HYP+0x388,u32(2)),)}),{}),
        }
        for case,prior in (("previous_up",prior_up),("previous_down",prior_down),
                           ("previous_move",prior_move),("duplicate_pump",clean()),
                           ("expired",{"advance":100001})):
            cases[case]=(clean(),{"prior":prior})
        # A cleanup already seen in the actual Down/VM successor episode
        # cannot later be spent again.
        cases["already_up_before_wait_closed"]=(clean(),{"prior_up_before_close":True})
        for name,(failure,settings) in cases.items():
            for requested in (False,True):
                with self.subTest(case=name,requested=requested):
                    options=dict(settings)
                    before=options.pop("prior_up_before_close",False)
                    prior=options.pop("prior",None)
                    steps=[*self.title_to_story(),*self.watch_story(),self.release_dispatch(),
                           prior_up if before else _ctl_pump(),_ctl_rpc("controlClickResult")]
                    if prior is not None:steps.append(prior)
                    if requested:steps.append(_ctl_rpc("requestControlView"))
                    steps += list(failure) if isinstance(failure,tuple) else [failure]
                    steps += [_ctl_rpc("controlClickResult"),_ctl_rpc("requestControlView"),
                              _ctl_pump(),_ctl_rpc("controlView")]
                    got=self.run_catalog(*steps,**options)
                    self.assertTrue(got["ready"],got)
                    self.assertEqual(got["returns"].count(receipt),1,got)
                    self.assertEqual(got["returns"][-3:],[None,False,None],got)

    def test_story_cleanup_rechecks_same_native_wait_at_entry_return_and_idle_close(self):
        receipt={"id":_STORY_ID,"generation":2,"status":"native_advance_observed",
                 "host_attributed":False,"successor":"observed"}
        changes={
            "owner": ((OWNER+8,u32(18)),(OWNER+8,u32(17))),
            "window": ((HYP+0x14c,u32(445)),(HYP+0x14c,u32(444))),
            "cursor": ((_STORY_SNAP+0xdac,u32(742)),(_STORY_SNAP+0xdac,u32(741))),
            "receiver": ((_STORY_PANEL+0xe4,u32(0)),(_STORY_PANEL+0xe4,u32(_STORY_SUB))),
            "marker": ((_STORY_MARKER+0x25,[0]),(_STORY_MARKER+0x25,[1])),
            "mode": ((_STORY_AVG+0x55,[2]),(_STORY_AVG+0x55,[3])),
            "capture": ((ROOT+0x54,u32(_STORY_PANEL)),(ROOT+0x54,u32(0))),
        }
        for name,(bad,good) in changes.items():
            for stage in ("pump_entry","callback_entry","callback_return","idle_close"):
                with self.subTest(change=name,stage=stage):
                    cleanup=self.story_cleanup_up()
                    edge=cleanup["controlEdges"][0]
                    if stage=="pump_entry":
                        cleanup["rows"]=(*cleanup["rows"],bad)
                        edge["before"]=(good,)
                    elif stage=="callback_entry":
                        edge["before"]=(bad,)
                        edge["between"]=(good,)
                    elif stage=="callback_return":
                        edge["between"]=(bad,)
                        cleanup["between"]=(*cleanup["between"],good)
                    else:cleanup["between"]=(*cleanup["between"],bad)
                    got=self.run_catalog(*self.title_to_story(),*self.watch_story(),
                        self.release_dispatch(),_ctl_pump(),_ctl_rpc("controlClickResult"),
                        cleanup,_ctl_rpc("controlClickResult"),_ctl_rpc("requestControlView"),
                        _ctl_pump(good),_ctl_rpc("controlView"))
                    self.assertEqual(got["returns"].count(receipt),1,got)
                    self.assertEqual(got["returns"][-3:],[None,False,None],got)

    def test_audio_start_phase_anchors_actual_story_release_then_dispatch_successor(self):
        release=dict(self.release_dispatch(),audioBefore=[{}],audioAfter=[{"channel":"bgm"}])
        got=self.run_catalog(*self.title_to_story(),_ctl_rpc('controlAudioResult',1,2),
            *self.watch_story(),release,_ctl_pump(),_ctl_rpc('controlClickResult'),
            _ctl_rpc('requestControlView'),_ctl_pump(),_ctl_rpc('controlView'),
            _ctl_rpc('controlAudioResult',2,3),audio_starts=True)
        self.assertTrue(got['ready'],got)
        self.assertEqual(got['returns'][-1],{"generation":2,"successor_generation":3,"status":"observed","starts":[
            {"channel":"ui_se","source":"syssefixture","phase":"before"},
            {"channel":"bgm","source":"track14","phase":"after"}]},got)

    def test_story_current_failed_native_occurrence_reports_only_first_finite_gate(self):
        avg,vm,sub,panel,marker,stack=(_STORY_AVG,_STORY_VM,_STORY_SUB,_STORY_PANEL,_STORY_MARKER,_STORY_STACK)
        def pulse(where, **change):
            call=self.release_dispatch()
            event=call["storyReleases"][0] if where=="release" else call["dispatches"][0 if where=="first" else 1]
            for key,value in change.items():
                event[key]=[*event.get(key,()),*value] if key in ("before","between") else value
            return call
        cases={
            "release_entry_wait": (pulse("release",before=((avg+0x55,[2]),)),),
            "release_entry_witness": (pulse("release",before=((_STORY_SNAP+0xdac,u32(732)),)),),
            "release_entry_receiver": (pulse("release",receiver=0),),
            "release_entry_stack": (pulse("release",before=((stack+4,u32(0)),)),),
            "release_entry_pressed": (pulse("release",before=((panel+0x51,[0]),)),),
            "release_exit_owner": (pulse("release",between=((avg+0x74,u32(0)),)),),
            "release_exit_mode": (pulse("release",between=((avg+0x55,[3]),)),),
            "release_exit_marker": (pulse("release",between=((marker+0x25,[1]),)),),
            "first_dispatch_cursor": (self.release_dispatch(stale=True),),
            "dispatch_provider": (pulse("first",caller=0x424a6e),),
            "dispatch_entry_overlap": (self.release_dispatch(unclosed=True),),
            "dispatch_terminal_other": (pulse("barrier",between=((_STORY_SNAP,[2]),(avg+0x55,[8]))),),
            "dispatch_wait_unready": (pulse("barrier",between=((avg+0x55,[5]),)),),
            "next_wait_changed": (self.release_dispatch(),_ctl_pump(between=((_STORY_SNAP+0xdac,u32(742)),))),
            "cleanup_entry": (self.release_dispatch(),_ctl_pump(),self.story_cleanup_up(kind=1)),
            "cleanup_return": (self.release_dispatch(),_ctl_pump(),self.story_cleanup_up(edge={"unclosed":True})),
        }
        for phase,steps in cases.items():
            with self.subTest(phase=phase):
                got=self.run_catalog(*self.title_to_story(),*self.watch_story(),*steps,
                    _ctl_rpc("controlClickResult"),_ctl_rpc("controlClickResult",True),
                    _ctl_pump(),_ctl_rpc("controlClickResult",True))
                failed={"generation":2,"id":_STORY_ID,"refused":"story_"+phase}
                self.assertEqual(got["returns"][-3:],[None,failed,failed],got)
                self.assertFalse(any(isinstance(r,dict) and r.get("status")=="native_advance_observed"
                                     for r in got["returns"]),got)
        # No prior certified hover cannot regain a native advance.
        got=self.run_catalog(*self.title_to_story(),*self.watch_story()[:3],self.release_dispatch(),
            _ctl_rpc("controlClickResult"),_ctl_rpc("controlClickResult",True))
        self.assertEqual(got["returns"][-2:],[None,{"generation":2,"id":_STORY_ID,
                         "refused":"story_release_hit_lost"}],got)

    @staticmethod
    def novel_story_layout():
        avg,sub,panel,txt,marker=(_STORY_AVG,_STORY_SUB,_STORY_PANEL,_STORY_TEXT,_STORY_MARKER)
        novel=[(0x5e13d4,[1]),(sub+0x238,[1]),(sub+0xa8,u32(panel)),(sub+0xac,u32(txt)),
               (sub+0xfc,u32(marker)),(sub+0x5a4,u32(1)),(sub+0x5b8,u32(0x437798)),
               (sub+0x5bc,u32(avg)),(panel+0xe0,u32(0x4323bc))]
        for node,parent,geometry,children in (
            (_STORY_AVG_PANEL,ROOT,(0,0,640,480),(0x760100,panel)),
            (panel,_STORY_AVG_PANEL,(35,20,530,450),(0x760200,txt,marker)),
            (txt,panel,(7,208,420,180),(0,)),(marker,panel,(400,100,14,14),(0,))):
            novel+=component(node,0x5c9e94 if node==marker else 0x5c9d20,
                             parent,geometry,children=children)+[(node+0x28,[0]),(node+0x51,[0]),(node+0x58,u32(0))]
        return novel

    def test_novel_native_stack_uses_the_same_failed_receipt_contract(self):
        identity="tsubwinunit.novelwinmousedown"
        sub,stack=_STORY_SUB,_STORY_STACK
        novel=self.novel_story_layout()
        for case in ("valid","stack","marker","cursor"):
            with self.subTest(case=case):
                call=self.release_dispatch(stale=case=="cursor")
                release=call["storyReleases"][0]
                release["before"] += [(stack+8,u32(0x4377a6)),
                                      (stack+12,u32(0x431b74 if case=="stack" else 0x4323dc))]
                release["between"] += [(sub+0x5a4,u32(0 if case!="marker" else 1))]
                call["dispatches"][1]["between"] += [(sub+0x5a4,u32(1))]
                got=self.run_catalog(*self.title_to_story(*novel),*self.watch_story(identity),
                    call,_ctl_pump(),_ctl_rpc("controlClickResult",True))
                expected={"generation":2,"id":identity}
                if case=="valid":
                    expected.update(status="native_advance_observed",host_attributed=False,successor="observed")
                else:
                    expected["refused"]="story_"+{"stack":"release_entry_stack",
                        "marker":"release_exit_marker","cursor":"first_dispatch_cursor"}[case]
                self.assertEqual(got["returns"][-1],expected,got)

    def test_story_native_leaf_onleave_trampoline_keeps_exact_caller(self):
        # Gum 17.25.2 invokes the 4D4BF0 listener before it replaces its
        # return slot with its onLeave trampoline. The deeper 436ACC stack
        # points to exactly that same slot, not an arbitrary outside address.
        pins=[(0x5c9d20+0x48,u32(0x4d4bf0)),(0x5c9d20+0x44,u32(0x4d4bc0)),
              (0x5c9d20+0x4c,u32(0x4d4c28)),(0x4d8330,[0xff,0x53,0x44]),
              (0x4d8899,[0xff,0x53,0x4c]),(ROOT+0x27,[0]),(PANEL+0x27,[0]),(MENU+0x27,[0])]
        stack,panel,avg,sub,txt,marker=(_STORY_STACK,_STORY_PANEL,_STORY_AVG,_STORY_SUB,_STORY_TEXT,_STORY_MARKER)
        novel=[(0x5e13d4,[1]),(sub+0x238,[1]),(sub+0xa8,u32(panel)),(sub+0xac,u32(txt)),
               (sub+0xfc,u32(marker)),(sub+0x5a4,u32(1)),(sub+0x5b8,u32(0x437798)),
               (sub+0x5bc,u32(avg)),(panel+0xe0,u32(0x4323bc))]
        for node,parent,geometry,children in (
            (_STORY_AVG_PANEL,ROOT,(0,0,640,480),(0x760100,panel)),
            (panel,_STORY_AVG_PANEL,(35,20,530,450),(0x760200,txt,marker)),
            (txt,panel,(7,208,420,180),(0,)),(marker,panel,(400,100,14,14),(0,))):
            novel+=component(node,0x5c9e94 if node==marker else 0x5c9d20,
                             parent,geometry,children=children)+[(node+0x28,[0]),(node+0x51,[0]),(node+0x58,u32(0))]

        def occurrence(is_novel, fault):
            call=self.release_dispatch()
            release=call.pop("storyReleases")[0]
            if is_novel:
                release["before"] += [(stack+8,u32(0x4377a6)),(stack+12,u32(0x4323dc))]
                release["between"] += [(sub+0x5a4,u32(0))]
                call["dispatches"][1]["between"] += [(sub+0x5a4,u32(1))]
            # Preserve the actual raw pre-entry path when the optional
            # observer is unavailable (including all-or-none attach failure).
            if fault in ("raw_only","attach_missing","raw_bad","raw_without_leaf","rewrite_without_leaf"):
                if fault in ("raw_bad","rewrite_without_leaf"):
                    release["before"] += [(stack+52,u32(0x6eabc000))]
                call["storyReleases"]=[release]
                return call
            release["before"]=[(p,v) for p,v in release["before"] if p!=stack+52]
            leaf=dict(site=0x4d4bf0,caller=0x4d87e3,sender=panel,esp=stack+52,
                      edx=0,ecx=8,thread=17,
                      before=[(stack+52,u32(0x4d87e3)),(panel+0x51,[1]),
                              (panel+0x54,u32(panel)),(HYP+0x388,u32(1))],
                      between=[(stack+52,u32(0x6eabc000))],storyReleases=[release])
            if fault=="wrong_caller": leaf["caller"]=0x4d87e4
            if fault=="old_raw_wrong": leaf["before"] += [(stack+52,u32(0x6eabc000))]
            if fault=="wrong_sender": leaf["sender"]=_STORY_BACK
            if fault=="wrong_thread": leaf["thread"]=18
            if fault=="wrong_button": leaf["edx"]=1
            if fault=="wrong_slot":
                leaf["esp"]=stack+56
                leaf["before"] += [(stack+56,u32(0x4d87e3))]
            if fault=="wrong_pressed": leaf["before"] += [(panel+0x51,[0])]
            if fault=="wrong_release_thread": release["thread"]=18
            if fault=="wrong_release_caller": release["caller"]=0x436a3d
            if fault.startswith("inner_"):
                release["before"] += [(stack+int(fault[6:]),u32(0))]
            if fault=="wrong_return_thread": leaf["closeThread"]=18
            if fault=="unclosed_leaf": leaf["unclosed"]=True
            if fault=="unclosed_release": release["unclosed"]=True
            if fault=="wrong_return_owner":
                leaf["afterStory"]=[(avg+0x74,u32(0))]
                call["between"]=[*call["between"],(avg+0x74,u32(sub))]
            if fault=="returned_before_release":
                leaf["storyReleases"]=[]
                call["storyReleases"]=[release]
            call["drags"]=[leaf]
            if fault=="duplicate_leaf": call["drags"].append(leaf)
            if fault=="unclosed_pump": call["unclosed"]=True
            return call

        positives=("hooked","raw_only","attach_missing")
        negatives=("raw_bad","raw_without_leaf","rewrite_without_leaf","wrong_caller","old_raw_wrong",
                   "wrong_sender","wrong_thread","wrong_button","wrong_slot","wrong_pressed",
                   "wrong_release_thread","wrong_release_caller","inner_4","inner_8","inner_12",
                   "inner_16","inner_24","wrong_return_thread","wrong_return_owner","unclosed_leaf",
                   "unclosed_release","returned_before_release","duplicate_leaf","unclosed_pump")
        for is_novel in (False,True):
            identity="tsubwinunit.novelwinmousedown" if is_novel else _STORY_ID
            for fault in (*positives,*negatives):
                with self.subTest(novel=is_novel,fault=fault):
                    use_hooks=fault not in ("raw_only","raw_bad")
                    got=self.run_catalog(*self.title_to_story(*(novel if is_novel else ())),
                        *self.watch_story(identity),occurrence(is_novel,fault),
                        _ctl_pump(),_ctl_rpc("controlClickResult",True),
                        controlDrag=use_hooks,dragAttach="missing" if fault=="attach_missing" else None,rows=pins)
                    self.assertTrue(got["ready"],got)
                    self.assertEqual(got["returns"][10],True,got)
                    self.assertEqual(0x4d4bf0 in got["sites"],use_hooks,got)
                    expected={"generation":2,"id":identity,"status":"native_advance_observed",
                              "host_attributed":False,"successor":"observed"}
                    if fault in positives:
                        self.assertEqual(got["returns"][-1],expected,got)
                    else:
                        self.assertNotIn(expected,got["returns"],got)

    def test_story_existing_deadline_refusal_keeps_pending_stage_and_no_success(self):
        release=self.release_dispatch()
        one=release["dispatches"][:1]
        cases={
            "await_release": (),
            "await_first_dispatch": (self.release_dispatch(no_dispatch=True),),
            "await_dispatch_return": (dict(release,dispatches=[dict(one[0],unclosed=True)]),),
            "await_next_barrier": (dict(release,dispatches=one),),
            "await_next_wait": (release,),
        }
        for phase,steps in cases.items():
            with self.subTest(phase=phase):
                got=self.run_catalog(*self.title_to_story(),*self.watch_story(),*steps,
                    _ctl_rpc("controlClickResult",True),{"advance":100001},
                    _ctl_rpc("controlClickResult"),_ctl_rpc("controlClickResult",True))
                self.assertEqual(got["returns"][-3:],[None,None,{"generation":2,"id":_STORY_ID,
                                 "refused":"story_"+phase}],got)
        # Merely observed or not-delivered Story point must not produce a refusal.
        got=self.run_catalog(*self.title_to_story(),_ctl_rpc("watchControlClick",2,_STORY_ID),
            _ctl_pump(),{"advance":100001},_ctl_rpc("controlClickResult",True))
        self.assertIsNone(got["returns"][-1],got)

    def test_story_success_wire_does_not_change_with_diagnostics_enabled(self):
        got=self.run_catalog(*self.title_to_story(),*self.watch_story(),
            _ctl_rpc("controlClickResult",True),self.release_dispatch(),
            _ctl_rpc("controlClickResult",True),_ctl_pump(),_ctl_rpc("controlClickResult",True),
            _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"))
        self.assertEqual(got["returns"][-3],{"generation":2,"id":_STORY_ID,
            "status":"native_advance_observed","host_attributed":False,"successor":"observed"},got)
        self.assertEqual(got["returns"][-1]["generation"],3,got)

    def test_closed_story_role_starts_are_independent_of_symbolic_identity_and_success(self):
        for case in ("normal","voice_refused","unknown_symbol","unmapped","binding_changed",
                     "unclosed","foreign_thread","no_role","disabled"):
            with self.subTest(case=case):
                voice={"channel":"voice"}
                se={"channel":"se"}
                before=[{} , voice]
                after=[{"channel":"bgm"},se]
                roles=True
                rows=[]
                if case=="voice_refused":
                    voice["retval"]=0
                elif case=="unknown_symbol":
                    before[0]={"retval":0}
                elif case=="unmapped":
                    voice["before"]=[(HYP+0x3e8,u32(0x790000))]
                elif case=="binding_changed":
                    voice["between"]=[(0x790000+0x3c,u32(0x792004))]
                elif case=="unclosed":
                    voice["unclosed"]=True
                elif case=="foreign_thread":
                    voice["thread"]=23
                elif case=="no_role":
                    before=before[:1];after=after[:1]
                elif case=="disabled":
                    roles=False;rows=_audio_role_memory()
                release=dict(self.release_dispatch(),audioBefore=before,audioAfter=after)
                got=self.run_catalog(*self.title_to_story(),_ctl_rpc("controlAudioResult",1,2),
                    *self.watch_story(),release,_ctl_pump(),_ctl_rpc("controlClickResult"),
                    _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"),
                    _ctl_rpc("controlAudioResult",2,3),_ctl_rpc("controlAudioResult",2,3),
                    audio_starts=True,audio_roles=roles,rows=rows)
                self.assertTrue(got["ready"],got)
                packet=got["returns"][-2]
                self.assertIsNone(got["returns"][-1],got)
                self.assertEqual(packet["generation"],2,got)
                self.assertEqual(packet["successor_generation"],3,got)
                if case in ("unmapped","foreign_thread","unclosed","unknown_symbol"):
                    self.assertEqual(packet["status"],"unverified",got)
                else:
                    self.assertEqual(packet["status"],"observed",got)
                if not roles:
                    self.assertNotIn("roles",packet)
                elif case in ("voice_refused","unmapped","binding_changed","unclosed","foreign_thread"):
                    self.assertEqual(packet["roles"],{"status":"unverified"},got)
                else:
                    self.assertEqual(packet["roles"],{"status":"observed","starts":[] if case=="no_role" else [
                        {"channel":"voice","phase":"before"},{"channel":"se","phase":"after"}]},got)

    def test_role_scope_boundary_and_cross_domain_binding_tears_never_certify_silence(self):
        for case in ("voice_to_ui","ui_to_voice","voice_to_se","unsupported_arm","unsupported_close",
                     "invalid_manager","null_roles","inactive_typed_role","disabled_cross_domain"):
            with self.subTest(case=case):
                before=[{}];after=[{"channel":"bgm"}];rows=[];roles=True
                if case in ("voice_to_ui","disabled_cross_domain"):
                    before.append({"channel":"voice","between":[(HYP+0x3c8,u32(0)),(HYP+0x41c,u32(0x790000))]})
                    if case=="disabled_cross_domain":
                        roles=False;rows=_audio_role_memory()
                elif case=="ui_to_voice":
                    before[0]["between"]=[(HYP+0x41c,u32(0)),(HYP+0x3c8,u32(0x783000))]
                elif case=="voice_to_se":
                    before.append({"channel":"voice","between":[(HYP+0x3c8,u32(0)),(HYP+0x3d8,u32(0x790000))]})
                elif case=="unsupported_arm":
                    rows=[(0x790000,u32(0x5c33a4))]
                elif case=="unsupported_close":
                    after[0]["between"]=[(0x790000,u32(0x5c33a4))]
                elif case=="invalid_manager":
                    after[0]["between"]=[(HYP+0x4d4,u32(0))]
                elif case=="null_roles":
                    rows=[(HYP+0x3c8,u32(0)),(HYP+0x3d8,u32(0))]
                elif case=="inactive_typed_role":
                    rows=[(0x790000+0x24,[0]),(0x790000+0x3c,u32(0))]
                got=self.run_catalog(*self.title_to_story(),_ctl_rpc("controlAudioResult",1,2),
                    *self.watch_story(),dict(self.release_dispatch(),audioBefore=before,audioAfter=after),
                    _ctl_pump(),_ctl_rpc("controlClickResult"),_ctl_rpc("requestControlView"),_ctl_pump(),
                    _ctl_rpc("controlView"),_ctl_rpc("controlAudioResult",2,3),
                    audio_starts=True,audio_roles=roles,rows=rows)
                packet=got["returns"][-1]
                self.assertEqual(packet["status"],"unverified" if case in ("voice_to_ui","ui_to_voice","invalid_manager")
                                 else "observed",got)
                if not roles:
                    self.assertNotIn("roles",packet,got)
                elif case in ("null_roles","inactive_typed_role"):
                    self.assertEqual(packet["roles"],{"status":"observed","starts":[]},got)
                else:
                    self.assertEqual(packet["roles"],{"status":"unverified"},got)

    def test_optional_role_transport_unavailable_preserves_ordinary_story_admission(self):
        for settings,rows in (({"missingAudioTransport":True},[]),({},[(0x419280,[0xcc])])):
            with self.subTest(settings=settings):
                got=self.run_catalog(*self.title_to_story(),_ctl_rpc("controlAudioResult",1,2),
                    *self.watch_story(),self.release_dispatch(),_ctl_pump(),_ctl_rpc("controlClickResult"),
                    _ctl_rpc("requestControlView"),_ctl_pump(),_ctl_rpc("controlView"),
                    _ctl_rpc("controlAudioResult",2,3),audio_starts=True,audio_roles=True,rows=rows,**settings)
                self.assertTrue(got["ready"],got)
                self.assertEqual(got["returns"][-1],{"generation":2,"successor_generation":3,
                    "status":"unverified","roles":{"status":"unverified"}},got)

    def test_story_reveal_auto_and_stale_dispatch_remain_unknown(self):
        for rows in (((_STORY_AVG+0x55,[2]),),((_STORY_AVG+0x81,[1]),)):
            got=self.run_catalog(*self.title_to_story(*rows))
            self.assertIsNone(got['returns'][-1])
        for invalid in ('stale','no_dispatch','unclosed'):
            got=self.run_catalog(*self.title_to_story(),*self.watch_story(),
                self.release_dispatch(**{invalid:True}),_ctl_pump(),_ctl_rpc('controlClickResult'))
            self.assertIsNone(got['returns'][-1])

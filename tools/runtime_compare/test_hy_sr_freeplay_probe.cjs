const assert = require('node:assert/strict'), fs = require('node:fs'), vm = require('node:vm');
const source = fs.readFileSync(__dirname + '/native/hy_sr_freeplay_probe.js', 'utf8');
const pump = fs.readFileSync(__dirname + '/native/hy_sr_ui_pump.js', 'utf8');
const probe = vm.runInNewContext(source + '\nhySrFreePlayProbe');
const f = (surface, change, hovered = true, viaPump = false, diagnose = null, keyEnabled = false,
    {paired, navTag = 'SR01', installed = true} = {}) => {
    const title = surface === 'title', hyp = 0x2100000, owner = 0x2101000, form = 0x2102000;
    const root = 0x2103000, panel = 0x2104000, menu = 0x2105000, btn = 0x2106000;
    const rank = 0x2106100, list = 0x2107000, rows = 0x2108000, str = 0x2109000;
    const m = new Map();
    const u32 = p => m.get(p) ?? 0;
    Object.assign(m, {u32, u8: p => u32(p) & 255, root, panel, menu, btn, rank, form, list, rows, str, hyp, owner});
    const ctx = {hyp, owner, ebx: owner, returnAddress: 0x41f123};
    const write = (p, values) => Object.entries(values).forEach(([off, v]) => m.set(p + Number(off), v));
    write(0x5dc740,{0:0x58155c,4:0x583954,0x1c:0x58a080,0x2c:0x58c624});
    m.set(0x58155c,hyp).set(0x583954,owner).set(0x58a080,title ? form : 0).set(0x58c624,title ? 0 : form);
    write(hyp,{0x4d8:root}); write(owner,{0:0x584824});
    if (title) write(form,{0:0x58a4e4,0xa4:1,0x50:panel,0x54:menu,0x68:btn,0x6c:rank});
    else write(form,{0:0x58cbac,0x70:1,0x80:1,0x50:panel,0x64:btn,0x78:list});
    write(list,{0:0x5193f4,0x10:1,0xc:rows});
    write(rows,{0:str}); write(str,{[-4]:4,0:0x31305253});
    const geom = (p,t,parent,hover,x,y,w,h) => write(p,{0:t,0x24:1,0x25:1,0x27:1,0x2c:parent,0x58:hover,
        0x68:x,0x6c:y,0x70:w,0x74:h});
    geom(root,0x5c9d20,0,panel,0,0,640,480);
    geom(panel,0x5c9d20,root,title ? menu : btn,17,30,250,300);
    if (title) geom(menu,0x5c9d20,panel,btn,20,30,200,240);
    geom(btn,0x5c9e94,title ? menu : panel,0,15,18,70,30);
    // Both native siblings exist: fields are published by the pinned PE.
    if (title) {
        geom(rank,0x5c9e94,menu,0,15,55,70,30);
        write(rank,{0xb0:0x4430d8,0xb4:form,0x148:1});
    }
    write(btn,{0xb0:title ? 0x443070 : 0x44924c,0xb4:form,0x148:1});
    if (!hovered) write(panel,{0x58:0});
    if (change) change(m,ctx);
    if (!viaPump) return JSON.parse(JSON.stringify(probe(m,ctx,surface,0x31305253)));
    let callbacks;
    const code = {
        0x4167e4: [0x55, 0x8b, 0xec, 0x83, 0xc4, 0xd8, 0x53, 0x56, 0x57],
        0x41f11e: [0xe8, 0xc1, 0x76, 0xff, 0xff],
    };
    const ptr = p => ({readU32:()=>m.u32(p), readU8:()=>m.u8(p),
        readByteArray:()=>Uint8Array.from(code[p]), toUInt32:()=>p});
    const path = 'C:\\Fixtures\\SR.exe', rpc = {};
    vm.runInNewContext(source + '\n' + pump, {ptr, rpc, send:()=>assert.fail('streamed target'),
        Interceptor:{attach(p,c) { assert.equal(p.toUInt32(),0x4167e4); callbacks=c; },flush(){}},
        Process:{platform:'windows',arch:'ia32',mainModule:{base:ptr(0x400000),size:0x251000,path}}});
    const extras = paired === undefined ? [] : [paired];
    assert.equal(rpc.exports.install(path,navTag,keyEnabled,...extras),installed);
    if (!installed) {
        assert.equal(callbacks,undefined);
        return;
    }
    assert.equal(rpc.exports.latestTarget(),null);
    const hook = (returnAddress, between = null, contextOwner = owner) => {
        const invocation = {returnAddress:ptr(returnAddress),threadId:17,
            context:{eax:ptr(hyp),edx:ptr(contextOwner),ebx:ptr(contextOwner === owner ? ctx.ebx : contextOwner)}};
        callbacks.onEnter.call(invocation);
        if (between) between();
        callbacks.onLeave.call(invocation);
    };
    hook(ctx.returnAddress);
    const a = rpc.exports.latestTarget();
    if (diagnose) return diagnose(rpc.exports,m,ctx,hook,a);
    hook(ctx.returnAddress);
    const b = rpc.exports.latestTarget();
    hook(0x421e1d);
    assert.equal(rpc.exports.latestTarget(),null);
    return JSON.parse(JSON.stringify([a,b]));
};
const enter = f('title'), select = f('free_play_selector');
assert.deepEqual(enter,{point:[87,93],hovered:true});
assert.deepEqual(select,{point:[67,63],hovered:true});
assert.equal(f('title',m=>m.set(m.form+0x68,m.rank)),null);
assert.equal(f('title',m=>m.set(m.btn+0xb0,0x4430d8)),null);
assert.deepEqual(f('title',m=>m.set(m.menu+0x58,m.rank)),{...enter,hovered:false});
assert.deepEqual(f('free_play_selector',null,false),{point:[67,63],hovered:false});
assert.deepEqual(f('title',m => m.set(m.btn+0x6c,19)),{point:[87,94],hovered:true});
assert.deepEqual(f('title',m => m.set(m.btn+0x68,180)),{point:[227,93],hovered:true});
[
    (m,c) => c.returnAddress=0x421e1d, // wrong wait family
    (m,c) => c.ebx=m.form,
    m => m.set(0x5dc744,0x58c624),
    m => m.set(0x5dc76c,0x58cd38), // ranking global
    m => m.set(m.owner+0x34,1), // already posted/resolving
    m => m.set(m.form+0x80,0), // legacy route requires an active preview
    m => m.set(m.form+0x7c,1), // different selection
    m => m.set(m.form,0x58d100), // ranking VMT
    m => m.set(m.list+0x10,2),
    m => m.set(m.list,0x5c9d20),
    m => m.set(m.str,0x32305253), // wrong title chart
    m => m.set(m.str-4,5),
    m => m.set(0x5fd120,1), // difficulty changed
    m => m.set(0x5fd121,1), // autoplay
    m => m.set(0x57dd6e,1), // forced autoplay
    m => m.set(m.btn+0x2c,m.root),
    m => m.set(m.panel+0x54,m.btn), // captured route overrides hit-test
    m => m.set(m.btn+0x27,0), // rejects hit-test
    m => m.set(m.btn+0x25,0), // hidden
    m => m.set(m.btn+0x148,0), // OnClick disabled
    m => m.set(m.btn+0xb0,0x4492ec), // Exit, not Play
    m => m.set(m.btn+0xb4,m.hyp),
    m => m.set(m.btn+0x70,0),
    m => m.set(m.btn+0x68,480), // outside parent clip
    m => m.set(m.form+0x64,m.panel), // alias/cycle
    m => { const u=m.u32; let n=0; m.u32 = p => p===m.btn+0x68 ? u(p)+n++ : u(p); }, // torn layout
    m => { const u=m.u32; m.u32 = p => { if (p===m.rows) throw Error('unreadable'); return u(p); }; },
].forEach((negative,i)=>assert.equal(f('free_play_selector',negative),null,'negative '+i));
assert.deepEqual(f('title',null,true,true),
    [{observation:1,surface:'title',...enter},{observation:2,surface:'title',...enter}]);
assert.deepEqual(f('free_play_selector',null,true,true),
    [{observation:1,surface:'free_play_selector',...select},{observation:2,surface:'free_play_selector',...select}]);
assert.deepEqual(f('free_play_selector',m=>m.set(m.form+0x70,0),true,true), [null,null]);
console.log('Hy Free Play typed snapshot: 6 positive / 29 negative; 3 installed-pump controls');

const selectorEvidence = (route, qkind = "empty", existing = false) =>
    f("free_play_selector",null,true,true,(rpc,m,ctx,hook,a)=>{
        const [x,y] = a.point, q = 0x2112000;
        m.set(m.hyp+0x328,4).set(m.hyp+0x32c,x-15).set(m.hyp+0x330,y-15);
        const pushMove = match => m.set(m.hyp+0x2d8,2).set(m.hyp+0x388,1).set(m.hyp+0x360,q)
            .set(q,0).set(q+4,match ? x : x+8).set(q+8,y);
        if (existing) pushMove(true);
        assert.equal(rpc.armSelectorHover(x+1,y),false);
        assert.equal(rpc.armSelectorHover(x,y),true);
        assert.equal(rpc.armSelectorHover(x,y),false);
        if (route === "root_other") m.set(m.root+0x58,m.btn);
        if (route === "selector_other") m.set(m.panel+0x58,m.form);
        if (route === "selector_empty") m.set(m.panel+0x58,0);
        if (qkind !== "empty") pushMove(qkind === "exact");
        hook(ctx.returnAddress);
        const after = rpc.latestTarget();
        assert.equal(after?.hovered ?? false,route === "target");
        if (after) assert.deepEqual(after.point,a.point);
        return JSON.parse(JSON.stringify(rpc.selectorHoverEvidence()));
    });
assert.deepEqual(selectorEvidence("root_other"),{cursor:"point",route:"root_other",queue:"unobserved"});
assert.deepEqual(selectorEvidence("selector_other","exact"),{cursor:"point",route:"selector_other",queue:"exact"});
assert.deepEqual(selectorEvidence("selector_empty","other"),{cursor:"point",route:"selector_empty",queue:"other"});
assert.deepEqual(selectorEvidence("selector_empty","exact",true),{cursor:"point",route:"selector_empty",queue:"unobserved"});
console.log("Hy Free Play selector: fixed cursor/route/FIFO diagnostics in 4 controls");

const bracketed = (variant) =>
    f("free_play_selector",null,false,true,(rpc,m,ctx,hook,a)=>{
        const [x,y] = a.point, q = 0x2112000;
        const queue = (count, dx=0) => m.set(m.hyp+0x2d8,2).set(m.hyp+0x388,count)
            .set(m.hyp+0x360,q).set(q,0).set(q+4,x+dx).set(q+8,y);
        m.set(m.hyp+0x32c,x).set(m.hyp+0x330,y);
        if (variant === "prearm") queue(1);
        assert.equal(rpc.armSelectorHover(x,y),true);
        queue(variant === "multiple" ? 2 : 1, variant === "other" ? 2 : 0);
        hook(variant === "unrelated" ? 0x42198b : ctx.returnAddress, () => {
            if (variant !== "pending") m.set(m.hyp+0x388,0);
            if (variant === "wrong_owner") m.set(0x583954,m.form);
            if (variant === "reenter") hook(ctx.returnAddress);
            if (variant === "wrong_nested_owner") hook(ctx.returnAddress,null,m.form);
            if (variant === "cursor_off") m.set(m.hyp+0x32c,x+1);
            if (variant !== "miss") m.set(m.panel+0x58,m.btn);
            if (variant === "moved") m.set(m.btn+0x68,16);
            if (variant === "capture") m.set(m.panel+0x54,m.btn);
            if (variant === "changed_mode") m.set(m.hyp+0x2d8,4);
        });
        if (variant === "invalidated" || variant === "hover_lost") hook(0x42198b);
        if (variant === "hover_lost") m.set(m.panel+0x58,0);
        if (variant === "stale_next_entry") {
            // The next entry clears the earlier lease and observes a
            // transient empty route; by the RPC the route is current again.
            m.set(m.panel+0x58,0);
            hook(ctx.returnAddress,()=>m.set(m.panel+0x58,m.btn));
        }
        const receipt = rpc.latestTarget();
        if (["hit","invalidated","pending","multiple","other","prearm","unrelated","changed_mode","reenter",
             "wrong_nested_owner","stale_next_entry"].includes(variant)) {
            assert.equal(receipt.observation > a.observation,true,variant);
            assert.deepEqual(JSON.parse(JSON.stringify(receipt.point)),[x,y],variant);
            assert.equal(receipt.hovered,true,variant);
            assert.equal(rpc.latestTarget(),null); // Exactly one current hover credit.
        } else {
            assert.equal(receipt,null,variant);
        }
        const result = JSON.parse(JSON.stringify(rpc.selectorHoverEvidence()));
        if (variant === "hit") {
            m.set(m.panel+0x58,0);
            hook(ctx.returnAddress);
            assert.equal(rpc.selectorHoverEvidence().route,"target"); // keep paired result
        }
        return result;
    });
assert.deepEqual(bracketed("hit"),{cursor:"point",route:"target",queue:"exact_drained"});
assert.deepEqual(bracketed("miss"),{cursor:"point",route:"selector_empty",queue:"exact_drained"});
for (const name of ["pending","multiple","moved","capture","changed_mode"])
    assert.deepEqual(bracketed(name),{cursor:"point",route:"selector_empty",queue:"exact"},name);
assert.deepEqual(bracketed("other"),{cursor:"point",route:"selector_empty",queue:"other"});
assert.deepEqual(bracketed("prearm"),{cursor:"point",route:"selector_empty",queue:"unobserved"});
assert.deepEqual(bracketed("unrelated"),{cursor:"unknown",route:"unknown",queue:"unobserved"});
assert.deepEqual(bracketed("invalidated"),{cursor:"point",route:"target",queue:"exact_drained"});
assert.deepEqual(bracketed("cursor_off"),{cursor:"elsewhere",route:"target",queue:"exact_drained"});
for (const name of ["wrong_owner","reenter","wrong_nested_owner"])
    assert.deepEqual(bracketed(name),{cursor:"point",route:"selector_empty",queue:"exact"},name);
assert.deepEqual(bracketed("hover_lost"),{cursor:"point",route:"target",queue:"exact_drained"});
assert.deepEqual(bracketed("stale_next_entry"),{cursor:"point",route:"target",queue:"exact_drained"});
console.log("Hy Free Play selector: queue diagnostics and independent current hover controls");

function currentControl(change, recover = false) {
    return f("free_play_selector",null,false,true,(rpc,m,ctx,hook,a)=>{
        const [x,y] = a.point;
        // Lose the ordinary snapshot before arming. The still-current same
        // typed selector is revalidated; no entry or post receipt is needed.
        hook(0x42198b);
        assert.equal(rpc.armSelectorHover(x,y),true);
        m.set(m.panel+0x58,m.btn).set(m.hyp+0x32c,x).set(m.hyp+0x330,y);
        const values = [...m], u32 = m.u32;
        change(m,hook,ctx,x,y);
        assert.equal(rpc.latestTarget(),null);
        if (recover) {
            m.clear();
            for (const [key,value] of values) m.set(key,value);
            m.u32 = u32;
            assert.equal(rpc.latestTarget(),null); // Revoked binding never revives.
        }
    });
}
currentControl(m=>m.set(0x583954,m.form),true); // active owner changed
currentControl(m=>m.set(m.form+0x70,0),true); // inactive phase
currentControl(m=>m.set(m.form+0x64,m.rank),true); // replaced object
currentControl(m=>m.set(m.str,0x32305253),true); // wrong chart
currentControl(m=>m.set(m.btn+0x68,21),true); // different point
currentControl(m=>m.set(m.panel+0x58,0)); // no current hover
currentControl((m,h,c,x)=>m.set(m.hyp+0x32c,x+1)); // other cursor
currentControl(m=>{const u=m.u32; let n=0; m.u32=p=>p===m.hyp+0x32c ? u(p)+n++ : u(p);});
currentControl(m=>{const u=m.u32; m.u32=p=>{if (p===m.btn) throw Error("stale"); return u(p);};},true);
f("free_play_selector",null,false,true,(rpc,m,ctx,hook,initial)=>{
    const [x,y] = initial.point, read = m.u32;
    assert.equal(rpc.armSelectorHover(x,y),true);
    m.set(m.panel+0x58,m.btn).set(m.hyp+0x32c,x).set(m.hyp+0x330,y);
    let hoverReads = 0;
    m.u32 = p => p === m.panel+0x58 && ++hoverReads === 1 ? 0 : read(p);
    assert.equal(rpc.latestTarget(),null); // Two reads disagreed only about hover.
    assert.equal(rpc.selectorHoverEvidence(true).probe, 'hover_transition');
    m.u32 = read;
    hook(ctx.returnAddress);
    assert.deepEqual(JSON.parse(JSON.stringify(rpc.selectorHoverEvidence())),
        {cursor:"point",route:"target",queue:"unobserved"});
    const receipt = rpc.latestTarget();
    assert.ok(receipt, "A proven hover on the same live binding must not be lost");
    assert.deepEqual(Array.from(receipt.point), [x,y]);
    assert.equal(receipt.hovered,true);
    assert.ok(receipt.observation > initial.observation);
    assert.equal(rpc.selectorHoverEvidence(true).probe, 'issued');
    assert.equal(rpc.latestTarget(),null); // One shot even through a transition.
});
currentControl(m=>{
    const read = m.u32;
    let geometryReads = 0;
    m.u32 = p => p === m.btn+0x68 && ++geometryReads === 2 ? read(p)+1 : read(p);
},true); // An inconsistent binding still revokes and never revives.
console.log("Hy Free Play selector: ten fresh-read negative controls and one recoverable hover transition");


// Same outward diagnostic from independent causes, with no added input.
for (const [status, hit, change] of [
    ['pump_revoked', 'different_binding', (rpc,m,ctx,hook)=>{
        const rows=m.rows+0x400;
        m.set(m.list+0xc,rows).set(rows,m.str);
        hook(ctx.returnAddress);
        assert.equal(rpc.latestTarget(),null);
    }],
    ['read_selector_preview','same_binding',(rpc,m,ctx,hook)=>{
        m.set(m.form+0x80,0);
        assert.equal(rpc.latestTarget(),null);
        m.set(m.form+0x80,1);
        hook(ctx.returnAddress);
        assert.equal(rpc.latestTarget(),null);
    }],
    ['cursor_or_point_mismatch','same_binding',(rpc,m,ctx,hook,initial)=>{
        const read=m.u32; let samples=0;
        hook(ctx.returnAddress);
        m.u32=p=>p===m.hyp+0x32c && ++samples===2 ? initial.point[0]+1 : read(p);
        assert.equal(rpc.latestTarget(),null);
    }],
]) {
    f('free_play_selector',null,false,true,(rpc,m,ctx,hook,initial)=>{
        const [x,y]=initial.point;
        assert.equal(rpc.armSelectorHover(x,y),true);
        m.set(m.panel+0x58,m.btn).set(m.hyp+0x32c,x).set(m.hyp+0x330,y);
        change(rpc,m,ctx,hook,initial);
        const legacy = {cursor:'point',route:'target',queue:'unobserved'};
        assert.deepEqual(JSON.parse(JSON.stringify(rpc.selectorHoverEvidence())),legacy);
        assert.deepEqual(JSON.parse(JSON.stringify(rpc.selectorHoverEvidence('true'))),legacy);
        assert.deepEqual(JSON.parse(JSON.stringify(rpc.selectorHoverEvidence(true))),
            {...legacy,probe:status,hit});
    });
}


function refusedRead(reason, change) {
    f('free_play_selector',null,false,true,(rpc,m,ctx,hook,initial)=>{
        const [x,y] = initial.point;
        assert.equal(rpc.armSelectorHover(x,y),true);
        m.set(m.panel+0x58,m.btn).set(m.hyp+0x32c,x).set(m.hyp+0x330,y);
        const saved = [...m], {u8,u32} = m;
        change(m);
        assert.equal(rpc.latestTarget(),null,reason);
        m.clear();
        for (const [key, value] of saved) m.set(key,value);
        Object.assign(m,{u8,u32});
        hook(ctx.returnAddress);
        assert.equal(rpc.latestTarget(),null,reason); // Real typed hit never revives a revoked arm.
        assert.deepEqual(JSON.parse(JSON.stringify(rpc.selectorHoverEvidence(true))),
            {cursor:'point',route:'target',queue:'unobserved',probe:reason,hit:'same_binding'});
    });
}

for (const [gate, mutate] of [
    ['hyp_binding', m=>m.set(0x58155c,0)], ['owner_binding', m=>m.set(0x583954,0)],
    ['owner_type', m=>m.set(m.owner,0)], ['owner_flag_a', m=>m.set(m.owner+0xc,1)],
    ['owner_flag_b', m=>m.set(m.owner+0x34,1)], ['selector_form', m=>m.set(m.form,0)],
    ['selector_active', m=>m.set(m.form+0x70,0)], ['selector_preview', m=>m.set(m.form+0x80,0)],
    ['selector_index', m=>m.set(m.form+0x7c,1)], ['difficulty', m=>m.set(0x5fd120,1)],
    ['autoplay', m=>m.set(0x5fd121,1)], ['forced_autoplay', m=>m.set(0x57dd6e,1)],
    ['chart_list', m=>m.set(m.list,0)], ['chart_count', m=>m.set(m.list+0x10,2)],
    ['chart_rows', m=>m.set(m.list+0xc,0)], ['chart_string', m=>m.set(m.rows,0)],
    ['chart_length', m=>m.set(m.str-4,5)], ['chart_tag', m=>m.set(m.str,0)],
    ['component_alias', m=>m.set(m.form+0x50,m.root)],
    ['play_callback', m=>m.set(m.btn+0xb0,0)], ['play_callback_owner', m=>m.set(m.btn+0xb4,0)],
    ['play_click_enabled', m=>m.set(m.btn+0x148,0)],
    ['root_geometry', m=>m.set(m.root+0x70,639)], ['clip', m=>m.set(m.btn+0x68,630)],
]) refusedRead('read_'+gate, mutate);

for (const [component, field] of [['root','root'],['panel','panel'],['play','btn']]) {
    for (const [gate, off, value] of [
        ['type',0,0], ['enabled',0x24,0], ['visible',0x25,0], ['hit_test',0x27,0],
        ['capture',0x54,1], ['parent',0x2c,1], ['position',0x68,641], ['size',0x70,0],
    ]) refusedRead('read_'+component+'_'+gate, m=>m.set(m[field]+off,value));
}

for (const failingRead of [1,2]) refusedRead('read_flip_selector_preview', m=>{
    const read=m.u8; let n=0;
    m.u8=p=>p===m.form+0x80 && ++n===failingRead ? 0 : read(p);
});
refusedRead('read_guard_changed', m=>{
    const read=m.u8; let n=0;
    m.u8=p=>p===m.form+0x80 && ++n===1 ? 0 : p===0x5fd120 ? 1 : read(p);
});
refusedRead('read_witness_changed', m=>{
    const read=m.u32; let n=0;
    m.set(m.rows+0x400,m.str);
    m.u32=p=>p===m.list+0xc && ++n===2 ? m.rows+0x400 : read(p);
});
refusedRead('different_binding', m=>m.set(m.list+0xc,m.rows+0x400).set(m.rows+0x400,m.str));
refusedRead('read_body_exception', m=>{
    const read=m.u32;
    m.u32=p=>{if (p===m.form+0x78) throw Error('fixture read'); return read(p);};
});
refusedRead('read_exception', m=>{
    const read=m.u32;
    m.u32=p=>{if (p===m.hyp+0x32c) throw Error('fixture cursor read'); return read(p);};
});
console.log("Hy Free Play selector: 48 exact predicate fixtures and 7 read-pattern/refusal controls");

// Only a paired natural selector may proceed after its preview ends.
function endedPreview(paired, initialPreview, mutate, refusal) {
    return f('free_play_selector',m=>m.set(m.form+0x80,initialPreview),false,true,
        (rpc,m,ctx,hook,initial)=>{
            if (!paired && initialPreview === 0) {
                assert.equal(initial,null);
                return;
            }
            const [x,y] = initial.point;
            assert.equal(rpc.armSelectorHover(x,y),true);
            m.set(m.form+0x80,0).set(m.panel+0x58,m.btn).set(m.hyp+0x32c,x).set(m.hyp+0x330,y);
            if (mutate) mutate(m);
            const receipt = rpc.latestTarget();
            if (refusal) {
                assert.equal(receipt,null,refusal);
                assert.equal(rpc.selectorHoverEvidence(true).probe,refusal);
            } else {
                assert.ok(receipt && receipt.observation > initial.observation);
                assert.deepEqual(Array.from(receipt.point),[x,y]);
                assert.equal(receipt.hovered,true);
                assert.equal(rpc.latestTarget(),null); // One fresh native receipt only.
            }
        },false,{paired});
}
endedPreview(false,0); // legacy refusal before arm
endedPreview(false,1,null,'read_selector_preview'); // legacy refusal after arm
endedPreview(true,0);
endedPreview(true,1); // preview expires between arm and live double read
for (const [reason, mutate] of [
    ['read_selector_active',m=>m.set(m.form+0x70,0)],
    ['read_panel_visible',m=>m.set(m.panel+0x25,0)],
    ['read_owner_binding',m=>m.set(0x583954,0)],
    ['read_play_callback_owner',m=>m.set(m.btn+0xb4,0)],
    ['read_play_click_enabled',m=>m.set(m.btn+0x148,0)],
    ['read_root_capture',m=>m.set(m.root+0x54,m.panel)],
    ['read_chart_tag',m=>m.set(m.str,0)],
    ['read_chart_count',m=>m.set(m.list+0x10,2)],
    ['read_selector_index',m=>m.set(m.form+0x7c,1)],
    ['read_difficulty',m=>m.set(0x5fd120,1)],
    ['read_autoplay',m=>m.set(0x5fd121,1)],
    ['read_forced_autoplay',m=>m.set(0x57dd6e,1)],
    ['not_hovered',m=>m.set(m.panel+0x58,0)],
    ['cursor_or_point_mismatch',m=>m.set(m.hyp+0x32c,0)],
    ['read_selector_preview',m=>m.set(m.form+0x80,2)],
    ['read_body_exception',m=>{
        const read=m.u8;
        m.u8=p=>{if (p===m.form+0x80) throw Error('fixture read'); return read(p);};
    }],
]) endedPreview(true,1,mutate,reason);
f('free_play_selector',null,false,true,null,true,{paired:true,installed:false});
f('free_play_selector',null,false,true,null,false,{paired:true,navTag:'SR02',installed:false});
f('free_play_selector',null,false,true,null,false,{paired:'true',installed:false});
console.log("Hy Free Play selector: scoped ended-preview positives plus independent refusal controls");

const selectorKey = (change, keyEnabled=true, window=99) =>
    f('free_play_selector', m=>{
        const roots = 0x2118000, kids = 0x2119000;
        m.set(m.root+0x34,roots).set(m.root+0x38,roots+4).set(roots,m.panel);
        m.set(m.panel+0x34,kids).set(m.panel+0x38,kids+4).set(kids,m.btn);
        m.set(m.panel+0x26,1).set(m.panel+0x108,0x449390).set(m.panel+0x10c,m.form);
        m.set(m.hyp+0x2d8,2);
        m.set(m.hyp,0x58369c).set(m.hyp+0x14c,99)
            .set(m.hyp+0x1b0,0x4170fc).set(m.hyp+0x1b4,m.hyp) // OnKeyDown
            .set(m.hyp+0x1b8,0x417184).set(m.hyp+0x1bc,m.hyp) // OnKeyPress
            .set(m.hyp+0x1c0,0x417140).set(m.hyp+0x1c4,m.hyp) // OnKeyUp
            .set(m.owner+8,17);
    }, false, true, (rpc,m,ctx,hook,target)=>{
        assert.equal(target.hovered,false); // No pointer admission.
        const changedObservation = change?.(m,hook,ctx,target);
        const seq = changedObservation ?? target.observation;
        const receipt = rpc.admitSelectorSpace(seq,window);
        if (receipt.refusal === undefined) {
            assert.equal(receipt.observation > seq,true);
            assert.deepEqual(JSON.parse(JSON.stringify(receipt)),
                {observation:receipt.observation,window:99,worker:17});
        } else {
            assert.deepEqual(Object.keys(receipt),['refusal']);
        }
        assert.equal(rpc.admitSelectorSpace(seq,window).refusal,'request');
        return receipt.refusal ?? 'admitted';
    }, keyEnabled);
assert.equal(selectorKey(null),'admitted');
assert.equal(selectorKey(m=>{m.set(m.hyp+0x2d8,4);}),'admitted');
assert.equal(selectorKey(m=>{
    // A disabled top sibling cannot take keyboard focus; don't use mouse order.
    m.set(m.root+0x38,0x2118008).set(0x2118004,m.rank);
}),'admitted');
assert.equal(selectorKey(null,false),'request');
assert.equal(selectorKey(null,true,98),'gui_window');
[
    ['request',(m,h,c,t)=>t.observation-1],
    ['keyboard_mode',m=>{m.set(m.hyp+0x2d8,1);}],
    ['queue_nonempty',m=>{m.set(m.hyp+0x388,1);}],
    ['selector_state',m=>{m.set(0x583954,m.form);}],
    ['selector_state',m=>{m.set(m.form+0x70,0);}],
    ['selector_preview_inactive',m=>{m.set(m.form+0x80,0);}],
    ['selector_state',m=>{m.set(m.btn+0x148,0);}],
    ['selector_state',m=>{m.set(m.panel+0x25,0);}],
    ['keyboard_handler',m=>{m.set(m.panel+0x26,0);}],
    ['keyboard_handler',m=>{m.set(m.panel+0x108,0x4492ec);}], // Exit instead of KeyDown
    ['keyboard_handler',m=>{m.set(m.panel+0x10c,m.owner);}],
    ['descendant_route',m=>{m.set(m.btn+0x26,1);}], // consumes even with nil handler
    ['descendant_route',m=>{m.set(m.panel+0x34,0x2119008).set(m.panel+0x38,0x2119004);}],
    ['descendant_route',m=>{m.set(m.panel+0x38,0x2119000+65*4);}],
    ['descendant_route',m=>{m.set(m.btn+0x34,0x2119000).set(m.btn+0x38,0x2119004);}],
    ['root_route',m=>{m.set(m.root+0x38,0x2118008).set(0x2118004,m.rank)
        .set(m.rank+0x24,1).set(m.rank+0x25,1);}], // active modal above selector
    ['witness_changed',m=>{let reads=0; const u=m.u32;
        m.u32=p=>p===0x2119000 && ++reads===2 ? m.rank : u(p);}],
    ['pump_binding',(m,hook)=>{hook(0x42198b);}],
    ['gui_form',m=>{m.set(m.hyp,0x584824);}],
    ['gui_window',m=>{m.set(m.hyp+0x14c,0);}],
    ['gui_window',m=>{let reads=0; const u=m.u32;
        m.u32=p=>p===m.hyp+0x14c && ++reads===2 ? 98 : u(p);}], // changed after witness
    ['gui_key_binding',m=>{m.set(m.hyp+0x1b0,0x417140);}], // KeyUp is not KeyDown
    ['gui_key_binding',m=>{m.set(m.hyp+0x1b0,0x417184);}], // KeyPress is not KeyDown
    ['gui_key_binding',m=>{m.set(m.hyp+0x1b4,m.form);}],
    // A stale-looking exact handler in either neighboring slot is not proof.
    ['gui_key_binding',m=>{m.set(m.hyp+0x1b0,0).set(m.hyp+0x1b8,0x4170fc);}],
    ['gui_key_binding',m=>{m.set(m.hyp+0x1b0,0).set(m.hyp+0x1c0,0x4170fc);}],
    ['worker_thread',m=>{m.set(m.owner+8,18);}],
    ['worker_thread',m=>{let reads=0; const u=m.u32;
        m.u32=p=>p===m.owner+8 && ++reads===2 ? 18 : u(p);}],
].forEach(([reason,negative],i)=>assert.equal(selectorKey(negative),reason,'Space negative '+i));
console.log('Hy Free Play selector: 3 stock Space ownership positives / 30 fixed refusal controls');

// Semantic projection is separate from the shared native control census.
// Use generated heap values here, including wrong owner and background rows.
{
    const semantic = fs.readFileSync(__dirname + '/native/hy_sr_semantic_profile.js', 'utf8');
    function projected(scene, mutate) {
        const vmt = {title:0x58a4e4,song_select:0x58cbac,album:0x590f9c,config:0x58bb64}[scene];
        const slots = {title:0x5dc75c,song_select:0x5dc76c,album:0x5dc780,config:0x5dc768};
        const prefix = {title:'ttitlemenu',song_select:'tsongselectmenu',album:'talbummenu',config:'tconfigmenu'}[scene];
        const hyp=0x2100000, owner=0x2101000, root=0x2102000, panel=0x2103000, menu=0x2104000;
        const form=0x2105000, behind=0x2106000, rows=0x2107000, list=0x2108000, str1=0x2109000,str2=0x2109100;
        const PANEL_TYPE=0x5c9d20, m=new Map(), globals=new Map([[slots[scene],form]]);
        const put=(p, values)=>Object.entries(values).forEach(([off,value])=>m.set(p+Number(off),value));
        put(hyp,{0x4d8:root}); put(root,{0:PANEL_TYPE,0x24:1,0x25:1,0x34:rows,0x38:rows+8});
        put(rows,{0:behind,4:panel}); put(behind,{0:PANEL_TYPE,0x24:1,0x25:1,0x2c:root});
        put(panel,{0:PANEL_TYPE,0x24:1,0x25:1,0x2c:root}); put(menu,{0:PANEL_TYPE,0x24:1,0x25:1,0x2c:panel});
        put(form,{0:vmt,0x50:panel,0x54:menu,0xa4:1,0x70:1,0x78:list,0x7c:0,0x6c8:0,0x818:0});
        put(list,{0:0x5193f4,0x10:2,0xc:rows+16}); put(rows,{16:str1,24:str2});
        put(str1,{[-4]:4,0:83,1:82,2:48,3:49}); put(str2,{[-4]:4,0:83,1:82,2:48,3:50});
        const id=prefix+'.btnsample', view={hyp,owner,candidates:new Map([[id,{chain:scene==='title'?[root,panel,menu]:[root,panel],identity:[0,vmt,form]}],
            [prefix+'.background',{chain:[root,behind],identity:[0,vmt,form]}]])};
        const u32=p=>m.get(p)??0,u8=p=>u32(p)&255;
        if (mutate) mutate({m,view,globals,hyp,owner,root,panel,menu,form,behind,list,rows,str1,str2});
        const run=vm.runInNewContext(semantic+'\nhySrSemanticState',{u32,u8,typed:(p,t)=>u32(p)===t,
            data:(p,n)=>p>=0x2100000&&p+n<0x2110000,active:p=>u8(p+0x24)===1&&u8(p+0x25)===1,
            boundGlobal:p=>globals.get(p),PANEL_TYPE});
        const value=run(view);
        return value&&JSON.parse(JSON.stringify(value));
    }
    assert.deepEqual(projected('title'),{scene:'title',selection:'none',ids:['ttitlemenu.btnsample']});
    assert.deepEqual(projected('song_select'),{scene:'song_select',selection:'SR01',ids:['tsongselectmenu.btnsample']});
    assert.equal(projected('song_select',x=>x.m.set(x.form+0x7c,1)).selection,'SR02');
    assert.equal(projected('song_select',x=>x.m.set(x.form+0x7c,3)),null);
    assert.equal(projected('song_select',x=>x.m.set(x.str2+3,49)),null);
    assert.equal(projected('album',x=>x.m.set(x.form+0x6c8,1)).selection,'page_2');
    assert.equal(projected('album',x=>x.m.set(x.form+0x818,1)),null);
    assert.equal(projected('album',x=>x.m.set(x.form+0x6c8,2)),null);
    assert.equal(projected('title',x=>x.m.set(x.owner+0x39,1)),null);
    assert.equal(projected('title',x=>x.globals.clear()),null);
    assert.equal(projected('title',x=>x.m.set(x.panel+0x24,0)),null);
    assert.equal(projected('config').scene,'config');
}

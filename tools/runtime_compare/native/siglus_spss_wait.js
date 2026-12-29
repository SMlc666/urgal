// Passive, exact original Siglus wait/consume and GPU-backbuffer completion reader.
// No input injection, title
// guesses, guest method calls, script values, pixels, media, or parity claims.
'use strict';

(() => {
    const IMAGE_BASE = 0x400000, IMAGE_SIZE = 0x4c11000;
    const SHA256 = '0d67787ca9abbadbdd8133a2e991e8d7f68d52d0311faa2ac2454cb4ceda8208';
    const PROC_SLOT = 0xaeca94, INPUT_SLOT = 0xaecaac;
    const PROC_OFFSET = 0x67470, INPUT_OFFSET = 0x369c0, STRIDE = 0x158;
    const OWNER_CONSTRUCT = 0x64eed0, SCHEDULER = 0x63a470, PUSH = 0x689ef0, COPY = 0x689fa0;
    const POLL = 0x64e820, POLL_KEYS = 0x64e080, STOCK = 0x6c9590, POP = 0x68a050, MESSAGE = 0x6860e0;
    const RENDER = 0x61fc70, BACKBUFFER = 0x713480, TARGET = 0x713690;
    const COMPOSITE = 0x6228b0, DRAW = 0x7141a0, END_SCENE_RETURN = 0x714326;
    const DEVICE_INIT = 0x714670;
    const WINDOW_EVENT=0x6bc3c0, STAGE_EVENT=0x6ca6d0, INPUT_TRANSFER=0x6c9b80;
    const WINDOW_VTABLE=0xa7bb4c, MODE_A_SLOT=0xaecaa0, MODE_B_SLOT=0xaec9f0;
    const KEY_ENTER=13, KEYDOWN=0x100, KEYUP=0x101;
    const SELECT_START=0x6648e0, SELECT_SYNC=0x6869f0, REGISTRY_RESET=0x63c920;
    const SELECT_REGISTER=0x616ff0, BUTTON_UPDATE=0x691c40, BUTTON_HIT=0x6919c0;
    const STAGE_SLOT=0xaeca50, BUTTON_SLOT=0xaec9d4, POINT_SLOT=0xaec9e0;
    const SELECT_STRIDE=0x588, STAGE_STRIDE=0x8fc, MAX_CHOICES=16, MAX_BUTTONS=256;
    const WINDOW_SLOT = 0xaeca70, SYSTEM_SLOT = 0xaeca44, DEVICE_SLOT = 0x4e35ca0;
    const ORIGINS = new Map([[0x554168, 19], [0x55575d, 26],
        [0x663ede, 26], [0x664f61, 26], [0x66515b, 26], [0x66499d,15]]);
    // Full native instruction spans, including source joins rather than the
    // method prologues alone. No unverified rebasing of absolute operands.
    const SITES = [
        [OWNER_CONSTRUCT, '538bdc83ec08'], [SCHEDULER, '538bdc83ec08'], [PUSH, '558bec6aff'],
        [COPY, '558bec5153'], [POLL, '558bec6aff'],
        [STOCK, '83790c027518'], [POP, 'a194caae00'], [MESSAGE, '558bec5153'],
        [0x63992d, '8bcbe83c0b0000'],
        [0x64fc6c, '8d81c0690300a3accaae00'],
        [0x64fccf, '8d8170740600a394caae00'],
        [0x689f19, '8b0d94caae005181c158010000e8750100008d450850e86c000000'],
        [0x68a084, '81875c010000a8feffff'],
        [0x55414b, 'c78530feffff130000008d8530feffff8bcc50e84df0ffffe8885d1300'],
        [0x554198, 'c68571ffffff01eba4'],
        [0x555739, 'c78540feffff1a000000b9200000008d8540fefffff3a58bcc50e858daffffe893471300'],
        [0x663eba, 'c785a0fcffff1a000000b9200000008d85a0fcfffff3a58bcc50e8d7f2eeffe812600200'],
        [0x664f3b, 'c785c0fcffff1a000000b9200000008d85c0fcffff8bf3f3a58bcc50e854e2eeffe88f4f0200'],
        [0x665135, 'c78540fdffff1a000000b9200000008d8540fdffff8bf3f3a58bcc50e85ae0eeffe8954d0200'],
        [0x63aa70, '83f8137563e8e658ffff84c07412'],
        [0x63aa90, '8b0daccaae00ba000400006a026a02e87c3d010083c40884c00f85db040000'],
        [0x63aaaf, '8b0daccaae00ba090200006a026a00e85d3d010083c40884c00f84880b0000'],
        [0x63af8a, 'e8c1f00400e925f5ffff'],
        [0x63ac59, '83f81a7512e81db2040084c00f84eb090000'],
        [0x685f04, '8bcfe8d501000084c00f84dd000000'],
        [0x685fa0, 'e8ab400000'],
        [0x686182, '8b0daccaae00ba0a0400006a026a02e88a86fcff83c40884c00f85f3010000'],
        [0x64ec5b, 'c745d40d0000005051b98449e404c745d858000000e8db010000'],
        [0x64e2ff, '83790c020f94c0eb08'], [0x64e238, 'e853b30700eb0a'],
        [0xa91c00, '010000000d0000005800000004020000'],
        [0xa5cdac, '5848a700'], [0xa5cdc8, '1c49a700'],

        // Per-key admission, owned ordinary Windows message, raw staging
        // production and effective input transfer. Only physical Enter.
        [POLL_KEYS, '558bec6aff'],
        [0x64e84c, 'a144caae0080b8cc00000000740432dbeb1ea1a0caae0080b86801000000740432dbeb0ca1f0c9ae00807802000f94c3'],
        [0x64e949, 'e8f2abf0ff8ad38bcee829f7ffff83c414'],
        [0x64e2cc, '8b4dec8d0452c1e00581c13801000003c883ff030f876bffffffff24bd04e46400837904010f94c0'],
        [0x64e318, '84db7413a194caae0080bc108e030000000f8522ffffff'],
        [0x64e414, '9ae36400bde2640038e2640041e26400'],
        [0x564628, 'a194caae00c684018e03000001'],
        [0x56464c, 'a194caae00c684018e03000000'],
        [0x64fcc4, '8d8120740600a3f0c9ae00'],
        [0x64fe8a, '8d81a0150800a3a0caae00'],
        [0x638958, 'ff159c14a2008b0d70caae003b41040f94c08883f06f0600ff150414a2008bf085f674798b0d70caae003b71047509c683f16f060001'],
        [0x64f009, 'e8e20e0000'], [0x64ff16, 'c7014cbba700'],
        [WINDOW_VTABLE, 'b0a46d00c0c36b00'],
        [WINDOW_EVENT, '538bdc83ec08'],
        [0x6bc409, '8b43108b730850ff730c898548ffffff56e8b1e20000'],
        [STAGE_EVENT, '558bec83e4f8'],
        [0x6ca717, 'ff75108d8e80c20000ff750ce8b8f1ffff'],
        [0x6ca6ff, 'ff75108d8e80c20000ff750ce870f2ffff'],
        [0x6ca81c, '17a76c00ffa66c0012a86c0012a86c0017a76c00ffa66c00'],
        [0x6c98e3, '8b550c568bf1f7c200000040757b8b450883ec088d0c40c1e10503cee81cfaffff'],
        [0x6c9985, '8b5d0c56578bf9f7c3000000400f84810000008b750883ec088d0c76c1e10503cfe8d5f9ffff'],
        [0x6c9320, '83790400c701010000007507c741040100000083790c007507c7410c01000000'],
        [0x6c9389, '83790800535657894c241cc701000000007507c741080100000083790c017507c7410c02000000'],
        [0x638abb, 'e890170900'], [INPUT_TRANSFER, '558bec83e4f8'],
        [0x6ca66e, '0fbf45f48bcf8987808201000fbf45f68987848201000fbf45f88987888201000fbf45fa89878c8201000fb645f28987908201000fb645f3898794820100e8cff4ffff'],
        [0x6c9dbf, '8d8e38010000c7863001000000000000c7863401000000000000e832faffff'],
        [0x6ca0c0, '83bf40c10000018d4ff48b873cc1000089017559c70101000000837ff8007507c747f801000000833f007506c70701000000c74704000000008d4714c7470800000000ba020000000f1f840000000000c740f8000000008d4004c740fc00000000c740040000000083ea0175e383bf44c1000001750883ec08e842f2ffff'],
        [0x6ca238, 'e863f8ffff'],
        [0x6c9b22, 'c740fc000000008d4060c740a000000000c740a400000000c740f00000000083ea0175dc'],
        [0x6ca250, '558bec81ec2c020000'],

        // Original SEL_BTN start/sync, fresh private native registration,
        // and actual ordinary pointing hit. No title or action claim.
        [0x64fe7f,'8d81cc140800a350caae00'],
        [0x64fdb3,'8d81247d0600a3d4c9ae00'],
        [0x64fc77,'8d8160ec0400a3e0c9ae00'],
        [0x552aa8,'a150caae00ff318b52648b88a400000081c1c80d0000e81d1e1100'],
        [SELECT_START,'558bec6aff'],
        [0x664939,'ff750c8bcfe85de6f5ff'],
        [0x664977,'81ec580100008945fc8d8598feffffc78598feffff0f0000008bcc50e818e8eeffe853550200'],
        [0x63b368,'83f80f7512e87eb6040084c00f84dc020000e93af1ffff'],
        [SELECT_SYNC,'a150caae008b88a40000008b819c0f000083e800741a83e801740d83e801751a8a81a30f0000eb0e8a81a20f0000eb068a81a10f000084c07543'],
        [0x686a2a,'a194caae0056578b805c0100002d5801000050e85e3500008b3d94caae008bb75c0100008d4ed4e8dacbecff8d4eb8e8d2c5eaff81875c010000a8feffffb0015f5ec332c0c3'],
        [REGISTRY_RESET,'558bec83ec08'],
        [0x63c929,'8b86507d06003b86547d060074068986547d0600'],
        [0x638f81,'8bcbe898390000'],
        [SELECT_REGISTER,'558bec5356'],
        [0x63ca45,'8b8e70150800680000008081c1fc080000e895a5fdff'],
        [0x63cabb,'8b8e04da08005081c1fc080000e823a5fdff'],
        [0x6170ae,'807902000f85d2000000a1a0caae0080b868010000000f85c0000000a194caae0080b87f030000000f85ae00000080bea4060000000f84a100000083be78060000000f8f9400000083be90060000000f8f8700000080bed006000000757e8b867405000033db8b8e700500002bc1c1f80369c051482ee085c07e6133ff0f1f440000'],
        [0x617130,'83bc0fa802000001752e8d91c80200008b0dd4c9ae0083c12c03d78955088b41043b41087408891083410404eb0a8d55085250e8e8e2f1ff'],
        [0x638fa8,'8d8b247d0600e88d8c0500'],
        [BUTTON_UPDATE,'558bec83ec14'],
        [0x691cf2,'8b5dfc8b3c9f833fff7558'],
        [0x691d0f,'8907a1ac41e3044050e83316edff'],
        [0x691e21,'8b55f485d20f88820000008b0d44caae003b51087d778b45f885c078703b410c7d6b8b463033db8b4e2c2bc1a9fcffffff7e5aff75f88b3c998bcf52e85efbffff'],
        [0x691e62,'84c07435a144caae0080b8c8000000007427833eff74128b47303b46047f0a75188b47343b46087c108b0789068b47308b4f34894604894e08'],
        [BUTTON_HIT,'538bdc83ec08'],
        [0x6919ee,'807a38008b7b0c8955e8897dd4894df07425394a147f133b4a1c7d0e397a187f093b7a207d04b001eb0232c08845fb84c00f845b010000'],
        [0x691ae4,'8b723c8975cc85f60f848e000000'],
        [0x691b80,'394a047f133b4a0c7d0e397a087f093b7a107d04b001eb0232c08b4dfc'],
        // Normal main-loop render, actual backbuffer acquisition, target
        // selection, final scaled composite and nonempty render submission.
        [RENDER, '538bdc83ec08'], [BACKBUFFER, '538bdc83ec08'],
        [TARGET, '538bdc83ec08'], [COMPOSITE, '558bec568bf1'],
        [DRAW, '538bdc83ec08'], [END_SCENE_RETURN, '807dbb000f95c0'],
        [DEVICE_INIT, '538bdc83ec08'], [0x647133, 'b9a05ce304e833d50c00'],
        [0x714a38, 'ff514085c0790a'],
        [0x714a6d, 'ff51408bf885ff795b'],
        [0x714ad1, '8b168b4dd0890e'],
        [0x6203c2, '80ba99010000000f84d1020000e84cf8ffff84c00f84c402000080bd67feffff000f85b7020000'],
        [0x7142e0, '8bf885ff791e'],
        [0x64fc4b, '8d81a8010000a370caae00'],
        [0x64fca3, '8d81286f0600a344caae00'],
        [0x656e4d, '8b0d70caae00e8188efcff'],
        [0x61fcb1, '8b3d70caae00'], [0x61fcdd, 'e89e370f00'],
        [0x7135b5, '8d55b4c745b4000000008b01526a006a006a0051ff5048'],
        [0x71364a, '8b45b4518bcc89018bcee8070d00008bc6'],
        [0x6203e9, 'ffb7681b0000e89c320f00'],
        [0x7137ac, '8b01526a0051ff90940000008bf085f6795a'],
        [0x620675, 'e836220000'], [0x6228eb, '8d8e90000000e8aa180f00'],
        [0x7141de, '8bc18945b48db0481a00008b063b46047507b001e936010000'],
        [0x7142d3, '8b0151c645bb00ff90a4000000'],
        [0x714304, '8b4db481c1cc190000568b018b4008ffd08845bba1a05ce304508b08ff91a8000000807dbb000f95c0'],
        [0x620724, 'b0018b4df4'],
    ];
    let listeners = [], installed = false, owner = 0, serial = 0;
    let frames = new Map(), creations = new Map(), push = null, pendingPop = null, sched = null;
    let last = null, receipt = null, visitSerial=0;
    let hostAttempt=null, lastArmedGeneration=0, armSerial=0, messageExtra=null;
    let enterEdge = null, windowVisit = null;
    let selectionStart=null, selectionCycle=null, selectionCatalog=null;
    let render = null, frameSerial = 0, frameReceipt = null;
    let procOneFlow=null, procOneStatic=null, procOneSeedCount=0, procOneSeedKey=null;
    // One bounded historical receipt, never a current portable offer.
    // The local epoch changes on a witnessed native source lifecycle loss.
    let procOneEpoch=0, procOneIdentity=null, procOneReceipt=null;
    let type20Poll=null;
    const procOneConflict=()=>({load:0,branch:0,handler:0,site:0,target:0,reason:'conflict',hit:false});
    const u32 = a => ptr(a).readU32(), u8 = a => ptr(a).readU8();
    const reg = (inv, r) => inv.context[r].toUInt32();
    const ret = inv => inv.returnAddress.toUInt32();
    const al = value => value.toUInt32() & 255;
    const flags = a => [u8(a + 0x140), u8(a + 0x141), u8(a + 0x142)];
    function data(address, length) {
        if (!Number.isInteger(address) || (address & 3) || address < 0x10000 ||
                address > 0x80000000-length || !Number.isInteger(length) || length <= 0) return false;
        // The enclosing owner can be in writable static storage, not just
        // heap. Validate the actual data mapping rather than excluding the
        // entire PE image (which includes a large writable data region).
        const range = Process.findRangeByAddress(ptr(address));
        return range && range.protection.startsWith('rw') &&
            address >= range.base.toUInt32() && address+length <= range.base.toUInt32()+range.size;
    }
    const same = (a, b) => a && b && a.owner === b.owner && a.depth === b.depth &&
        a.type === b.type && a.flags.every((v, i) => v === b.flags[i]);
    const validFlag = v => v === 0 || v === 1;
    function core() {
        const proc = u32(PROC_SLOT), base = proc - PROC_OFFSET, input = u32(INPUT_SLOT);
        if (!data(base, PROC_OFFSET + 0x164) || input !== base + INPUT_OFFSET ||
                !data(input, 0x138 + 14 * 0x60)) throw Error();
        const type = u32(proc), f = flags(proc);
        const begin = u32(proc + 0x158), end = u32(proc + 0x15c), cap = u32(proc + 0x160);
        if (type >= 0x35 || !f.every(validFlag) || end < begin || cap < end ||
                (end - begin) % STRIDE || (cap - begin) % STRIDE ||
                (cap - begin) / STRIDE > 128 ||
                (begin === 0 ? end !== 0 || cap !== 0 : !data(begin, Math.max(cap - begin, 4))))
            throw Error();
        return {owner: base, proc, input, type, flags: f, depth: (end - begin) / STRIDE, end};
    }
    function retire() {
        owner = 0; frames.clear(); creations.clear(); push = null; pendingPop = null;
        if (sched) sched.bad = true;
        last = null; receipt = null; enterEdge=null; windowVisit=null; hostAttempt=null;
        retireProcOneReceipt();
        selectionStart=null; selectionCycle=null; selectionCatalog=null;
    }
    function retireFrom(depth) {
        for (const key of frames.keys()) if (key >= depth) frames.delete(key);
        for (const key of creations.keys()) if (key >= depth) creations.delete(key);
        if (enterEdge && enterEdge.scope.core.depth >= depth) enterEdge=null;
        // A qualifying synchronous POP keeps its consumed host attempt
        // until that enclosing native method returns.
        if (hostAttempt && hostAttempt.scope.core.depth>=depth && hostAttempt.phase!=='consumed')
            hostAttempt=null;
        if (selectionCycle && selectionCycle.scope.core.depth >= depth) selectionCycle=null;
        if (selectionCatalog && selectionCatalog.scope.core.depth >= depth) selectionCatalog=null;
    }
    // Inline native pops share COPY but decrement the vector afterwards.
    // Do not see a temporarily copied parent as a fresh completed wait.
    function reconcile() {
        const c = core();
        if (owner && owner !== c.owner) { retire(); frameReset(); }
        owner = c.owner;
        if (pendingPop) {
            if (pendingPop.owner !== c.owner || c.depth !== pendingPop.depth - 1 ||
                    c.type !== pendingPop.parentType) { retire(); return null; }
            retireFrom(c.depth + 1);
            pendingPop = null;
        }
        return c;
    }
    function active(c) {
        if (!c || !c.depth) return null;
        const s = frames.get(c.depth);
        return s && same(s.core, c) ? s : null;
    }
    function currentScheduler(inv, c) {
        return sched && !sched.bad && inv.threadId === sched.thread &&
            c && c.owner === sched.owner;
    }
    function guarded(fn) {
        return function (...args) {
            try { fn.apply(this, args); } catch (_) { retire(); }
        };
    }
    function hook(address, enter, leave) {
        listeners.push(Interceptor.attach(ptr(address),
            {onEnter: guarded(enter), onLeave: guarded(leave)}));
    }
    // Source-only reverse of the actually observed original proc type 1.
    // Capture bounded original scheduler instructions before inline hooks
    // modify them, then seed pointer identity at its actual dispatch loop.
    // An independently executed marker confirms the isolated type-1 path.
    function prepareProcOne(m,diskWindow) {
        // Keep absence distinct from a decoded but not yet executed source
        // route. All failure facts have zero addresses, never inferred code.
        const unavailable=reason=>({staticFlow:{load:0,branch:0,handler:0,site:0,target:0,reason}});
        try {
            if(typeof SiglusProcOneSource==='undefined'||typeof Instruction==='undefined')
                return unavailable('source_api');
            const p=SiglusProcOneSource;
            const makePlan=(map,targetInText,markerAllowed)=>{
                const observed={};
                const staticFlow=p.resolve(map,{},targetInText,null,observed);
                return {p,map,targetInText,markerAllowed,staticFlow,
                    branchWitness:p.branchWitness(map,staticFlow,observed),
                    directCandidates:staticFlow.handler?[]:p.directTypeCandidates(map,targetInText)};
            };
            // The exact held PE source is independent of native callback
            // scheduling and executable page admission. Keep the existing
            // live text decoder as a fallback, not as a scope gate.
            const pins=SITES.filter(([a,h])=>a>=p.START&&a+h.length/2<=p.END);
            const disk=p.fileDecoder(diskWindow,m,pins);
            let diskReason=disk&&disk.reason;
            if(disk&&disk.decode){
                const map=p.capture(disk.decode);
                if(map.has(p.LOOP)){
                    const plan=makePlan(map,disk.targetInText,disk.markerAllowed);
                    // This source-only candidate uses existing ordinary
                    // hooks, only from the held code verified in memory.
                    type20Poll=p.type20Poll(plan,disk,diskWindow,m.path,PUSH,POLL);
                    return plan;
                }
                diskReason='source_decode';
            }
            const text=p.textSection(m);
            if(!text)return unavailable(diskReason||'source_section');
            const decode=a=>{
                if(!p.inCode(a)||a+16>p.END)return null;
                const r=Process.findRangeByAddress(ptr(a));
                if(!r||r.protection!=='r-x'||a+16>r.base.toUInt32()+r.size)return null;
                const i=Instruction.parse(ptr(a));
                return {address:i.address.toUInt32(),next:i.next.toUInt32(),mnemonic:i.mnemonic,operands:i.operands,
                    effects:p.effects(i)};
            };
            const map=p.capture(decode);
            if(!map.has(p.LOOP))return unavailable(diskReason||'source_decode');
            const targetInText=a=>a>=text.start&&a<text.end;
            return makePlan(map,targetInText,true);
        }catch(_){return unavailable('source_decode');}
    }
    function markProcOne(plan,flow,flush=false) {
        const marker=flow.target?flow.site:flow.handler;
        if(!marker||marker===plan.p.LOOP||!plan.map.has(marker))return;
        const br=plan.branchRuntime, old=br&&br.markers.get(marker);
        if(old){old.flows.add(flow);return;}
        // A branch-conditioned route may add one downstream marker, but
        // never overlap the already owned successor/loop patches.
        const span=br&&plan.p.checkedMarkerSpan(plan.map,marker,br.occupied);
        if(br&&!span)return;
        const flows=new Set([flow]);let listener=null;
        try {
            listener=Interceptor.attach(ptr(marker),function () {
                try {
                    if(!sched||sched.bad||sched.thread!==this.threadId||push||pendingPop)return;
                    const now=core(),s=sched.procOne;
                    if(s&&currentScheduler(this,now)&&flows.has(s.flow)&&
                            same(s.core,now)&&s.core.end===now.end)s.hit=true;
                }catch(_){}
            });
            listeners.push(listener);
            if(flush)Interceptor.flush();
            if(br){br.occupied.push(span);br.markers.set(marker,{flows});}
        }catch(_){
            if(listener){
                const at=listeners.indexOf(listener);
                if(at>=0)listeners.splice(at,1);
                try{listener.detach();}catch(_){}
            }
        }
    }
    function retireProcOneReceipt(){
        procOneIdentity=null;procOneReceipt=null;
    }
    function sameProcOneIdentity(row){
        return procOneIdentity&&same(procOneIdentity.core,row.core)&&
            procOneIdentity.core.end===row.core.end&&
            procOneIdentity.creation===row.procCreation&&
            procOneIdentity.generation===row.procGeneration;
    }
    function sameProcOneFlow(a,b){
        return a.load===b.load&&a.branch===b.branch&&a.handler===b.handler&&
            a.site===b.site&&a.target===b.target&&a.reason===b.reason;
    }
    function closeProcOneReceipt(row,conflict){
        if(row.core.type!==1){retireProcOneReceipt();return;}
        if(!sameProcOneIdentity(row)){
            retireProcOneReceipt();
            if(procOneEpoch>=Number.MAX_SAFE_INTEGER)return;
            procOneIdentity={core:row.core,creation:row.procCreation,generation:row.procGeneration};
            ++procOneEpoch;
        }
        row.procOneEpoch=procOneEpoch;
        const actual=row.procOne;
        // Only a source marker from this genuinely closed native visit
        // can produce a receipt. Static unknown never fabricates one.
        if(!conflict&&(!actual||!actual.hit))return;
        if(procOneReceipt){
            if(procOneReceipt.source.reason==='conflict')return;
            if(!conflict&&sameProcOneFlow(procOneReceipt.source,actual))return;
            conflict=true;
        }
        procOneReceipt={epoch:procOneEpoch,visit:row.visit,
            source:conflict?procOneConflict():{...actual},delivered:false};
    }
    function forgetProcOneBranch(){
        // A real nested push/copy/pop can restore the same raw type, flags
        // and vector end. It must not restore a source witness.
        if(sched){
            sched.procOneDirectPending=null;
            sched.procOneDirect=null;
            sched.procOneDirectConflict=false;
        }
        if(sched&&sched.procOneBranch){
            sched.procOneBranch=null;
            if(sched.procOne&&sched.procOne.conditioned)sched.procOne=null;
        }
    }
    function installProcOneDirect(plan){
        let installed=0;
        for(const candidate of plan.directCandidates||[]){
            const attached=[];
            try{
                attached.push(Interceptor.attach(ptr(candidate.load.start),function(){
                    try{
                        if(!sched||sched.bad||sched.thread!==this.threadId||push||pendingPop)return;
                        sched.procOneDirectPending=null;
                        const c=core(),expected=c&&c[candidate.role];
                        if(!currentScheduler(this,c)||c.type!==1||
                                reg(this,candidate.reg)!==expected)return;
                        // No guest register or field value is retained:
                        // only equality with the existing owned pointer.
                        sched.procOneDirectPending={candidate,core:c};
                    }catch(_){forgetProcOneBranch();}
                }));
                attached.push(Interceptor.attach(ptr(candidate.marker.start),function(){
                    try{
                        if(!sched||sched.bad||sched.thread!==this.threadId||push||pendingPop)return;
                        const pending=sched.procOneDirectPending;
                        if(!pending||pending.candidate!==candidate)return;
                        sched.procOneDirectPending=null;
                        const c=core();
                        if(!currentScheduler(this,c)||!same(pending.core,c)||pending.core.end!==c.end)return;
                        // Two different actual type paths in the same
                        // unretired visit cannot borrow one source proof.
                        if(sched.procOneDirect&&
                                sched.procOneDirect.candidate!==candidate){
                            sched.procOneDirectConflict=true;
                            sched.procOneDirect=null;
                        }else if(!sched.procOneDirectConflict)
                            sched.procOneDirect={candidate,core:c};
                    }catch(_){forgetProcOneBranch();}
                }));
                listeners.push(...attached);
                installed++;
            }catch(_){
                for(const listener of attached)try{listener.detach();}catch(_){}
            }
        }
        return installed>0;
    }
    function installProcOneBranch(plan){
        const w=plan.branchWitness;
        if(!w)return null;
        const runtime={w,occupied:w.spans.slice(),markers:new Map(),
            seeds:new Map(),results:new Map(),listeners:[]};
        plan.branchRuntime=runtime;
        try{
            for(const successor of [w.fallthrough,w.taken]){
                const listener=Interceptor.attach(ptr(successor),function(){
                    try{
                        const q=sched&&sched.procOneBranch;
                        if(!q||q.runtime!==runtime||q.done||sched.bad||
                                this.threadId!==sched.thread||push||pendingPop)return;
                        const c=core();
                        if(!currentScheduler(this,c)||!same(q.core,c)||q.core.end!==c.end||c.type!==1){
                            forgetProcOneBranch();return;
                        }
                        // The exact deterministic prefix ran from a fresh
                        // owned LOOP. Its first actual branch successor is
                        // the only choice for this loop visit.
                        q.done=true;
                        const key=q.key+':'+successor;
                        let flow=runtime.results.get(key);
                        if(!flow){
                            if(runtime.results.size>=6)return;
                            const observed={site:w.site,successor,used:false};
                            flow=plan.p.resolve(plan.map,q.seeds,plan.targetInText,observed);
                            if(!observed.used)return;
                            runtime.results.set(key,flow);
                            if(flow.handler)markProcOne(plan,flow,true);
                        }
                        sched.procOne={core:c,flow,hit:false,refined:true,conditioned:true};
                    }catch(_){forgetProcOneBranch();}
                });
                runtime.listeners.push(listener);listeners.push(listener);
            }
            return runtime;
        }catch(_){
            for(const listener of runtime.listeners){
                const at=listeners.indexOf(listener);
                if(at>=0)listeners.splice(at,1);
                try{listener.detach();}catch(_){}
            }
            plan.branchRuntime=null;
            return null;
        }
    }
    function procOneBranchLoop(plan,runtime,c,seeds,key){
        // Every actual loop entrance retires earlier successor/marker
        // evidence, even within one enclosing scheduler invocation.
        forgetProcOneBranch();
        let state=runtime.seeds.get(key);
        if(!state){
            if(runtime.seeds.size>=3){
                sched.procOne={core:c,flow:plan.staticFlow,hit:false,refined:false};
                return;
            }
            const proof={};
            const flow=plan.p.resolve(plan.map,seeds,plan.targetInText,null,proof);
            const branch=plan.p.branchWitness(plan.map,flow,proof);
            state={flow,eligible:plan.p.sameWitness(runtime.w,branch)};
            runtime.seeds.set(key,state);
            if(flow.handler)markProcOne(plan,flow,true);
        }
        sched.procOne={core:c,flow:state.flow,hit:false,refined:true};
        if(state.eligible){
            sched.procOneBranch={runtime,core:c,seeds,key,done:false};
        }
    }
    function installProcOne(plan) {
        if(!plan)return;
        const {p,map,targetInText,staticFlow}=plan;
        // Even a partial static decode is useful independent of whether a
        // later actual loop callback executes. It can never infer a hit.
        procOneStatic=staticFlow;
        if(!p||!plan.markerAllowed)return;
        if(staticFlow.handler) {
            // Prefer an independent source load: it needs only the existing
            // scheduler entry and one actual code marker, not a loop hook.
            markProcOne(plan,staticFlow);return;
        }
        // Prefer an actual independent type load and its direct callee
        // marker. This does not require resolving an unrelated earlier
        // condition or assuming that the loop entrance was reached.
        if(installProcOneDirect(plan))return;
        const runtime=installProcOneBranch(plan);
        try {
            listeners.push(Interceptor.attach(ptr(p.LOOP),function () {
                try {
                    if(!sched||sched.bad||sched.thread!==this.threadId||push||pendingPop)return;
                    if(runtime){forgetProcOneBranch();sched.procOne=null;}
                    const c=core();
                    if(!currentScheduler(this,c)||c.type!==1)return;
                    if(!runtime&&sched.procOne&&sched.procOne.refined)return;
                    // Only equality with the already verified native
                    // owner/proc pointers may seed abstract registers.
                    // No raw register value is retained or exported.
                    const seeds={};
                    for(const r of p.REGS){
                        const x=reg(this,r);
                        if(x===c.proc)seeds[r]='proc';
                        else if(x===c.owner)seeds[r]='owner';
                    }
                    const key=JSON.stringify(seeds);
                    if(runtime){procOneBranchLoop(plan,runtime,c,seeds,key);return;}
                    if(procOneFlow&&key!==procOneSeedKey&&procOneFlow.handler) {
                        // A changed register provenance may not borrow an
                        // old inferred path. Confirm the same source again.
                        if(JSON.stringify(p.resolve(map,seeds,targetInText))!==JSON.stringify(procOneFlow))return;
                    }
                    if(!procOneFlow) {
                        procOneSeedCount++;procOneSeedKey=key;
                        procOneFlow=p.resolve(map,seeds,targetInText);
                        markProcOne(plan,procOneFlow,true);
                    }
                    sched.procOne={core:c,flow:procOneFlow,hit:false,refined:true};
                    // A later genuine visit may supply a missing live seed.
                    if(!procOneFlow.handler&&procOneSeedCount<3)procOneFlow=null;
                }catch(_){forgetProcOneBranch();}
            }));
        }catch(_){
            if(runtime){
                for(const listener of runtime.listeners){
                    const at=listeners.indexOf(listener);
                    if(at>=0)listeners.splice(at,1);
                    try{listener.detach();}catch(_){}
                }
                plan.branchRuntime=null;
            }
        }
    }
    function forgetType20Poll() {
        if(sched){sched.type20Open=null;sched.type20Closed=null;}
    }
    function sameType20Poll(inv,c,q) {
        return !!(q&&currentScheduler(inv,c)&&!push&&!pendingPop&&c.type===20&&
            c.end===q.creation.core.end&&same(q.creation.core,c)&&
            creations.get(c.depth)===q.creation);
    }
    function type20PollEnter(inv,c) {
        const creation=creations.get(c.depth);
        const seen=sched.type20Open;
        forgetType20Poll();
        if(seen||!creation||creation.type20Thread!==inv.threadId||
                !type20Poll.returnSites.has(ret(inv))||reg(inv,'ecx')!==c.input)return;
        const q={creation,input:c.input,msg:reg(inv,'edx')===0x40a};
        const sp=reg(inv,'esp');
        if((!q.msg&&reg(inv,'edx')!==0x400)||!sameType20Poll(inv,c,q)||
                !data(sp,12)||u32(sp+4)!==2||u32(sp+8)!==2||!enterOwner(c))return;
        const rows=enterRows(c);
        if(idle(rows.raw)&&idle(rows.effective))inv.type20Poll=sched.type20Open=q;
    }
    function installHooks() {
        // Same-address owner reinitialization cannot revive a lease.
        hook(OWNER_CONSTRUCT, function () { retire(); frameReset(); }, function () {});
        hook(SCHEDULER, function () {
            last = null;
            if (sched) { retire(); return; }
            const c = reconcile();
            if (!c || ret(this) !== 0x639934 || reg(this, 'ecx') !== c.owner) { retire(); return; }
            this.s = sched = {owner:c.owner, thread:this.threadId, bad:false, observed:null,
                poll:null, message:null, candidate:null, completed:null, enterRoute:null};
            if(c.type===1&&procOneStatic)sched.procOne={core:c,flow:procOneStatic,hit:false,
                refined:!!procOneStatic.handler};
        }, function () {
            const s = this.s;
            if (!s || sched !== s) return;
            try {
                const c = reconcile(), a = active(c);
                if (!s.bad && c && c.owner === s.owner && visitSerial<Number.MAX_SAFE_INTEGER) {
                    const observed = a && s.observed === a ? a : null;
                    last = {time:Date.now(), core:c, scope:observed, thread:s.thread, enterRoute:s.enterRoute,
                        procCreation:creations.get(c.depth),procGeneration:a?a.generation:0,
                        type20Creation:sameType20Poll(this,c,s.type20Closed)?s.type20Closed.creation:null,
                        procOne:!s.procOneDirectConflict&&s.procOneDirect&&
                            same(s.procOneDirect.core,c)&&s.procOneDirect.core.end===c.end?
                            {...s.procOneDirect.candidate.flow,hit:true}:
                            s.procOne&&same(s.procOne.core,c)&&s.procOne.core.end===c.end?
                                {...s.procOne.flow,hit:s.procOne.hit}:
                                (c.type===1&&procOneStatic?{...procOneStatic,hit:false}:null),
                        visit:++visitSerial};
                    closeProcOneReceipt(last,!!s.procOneDirectConflict);
                    if (s.completed) receipt = {time:last.time, value:s.completed};
                }
            } finally {
                // An invalid native snapshot retires this scheduler visit
                // without making the optional observer permanently unusable.
                sched = null;
            }
        });
        hook(PUSH, function () {
            forgetType20Poll();
            forgetProcOneBranch();
            retireProcOneReceipt();
            // A nested proc/modal must not park a physical proof for
            // later reuse when the old wait is exposed again.
            enterEdge=null;hostAttempt=null;
            const before = reconcile(), arg = reg(this, 'esp') + 4;
            if (!before || push || !data(arg, STRIDE)) { retire(); return; }
            const type = u32(arg), f = flags(arg);
            if (type >= 0x35 || !f.every(validFlag)) { retire(); return; }
            this.p = push = {before, arg, type, flags:f, caller:ret(this), thread:this.threadId, copied:false};
        }, function () {
            const p = this.p;
            if (!p || push !== p) return;
            const c = core();
            push = null;
            if (!p.copied || p.thread !== this.threadId || c.owner !== p.before.owner ||
                    c.depth !== p.before.depth + 1 || c.type !== p.type ||
                    !c.flags.every((v,i) => v === p.flags[i]) ||
                    u32(c.end - STRIDE) !== p.before.type) { retire(); return; }
            retireFrom(c.depth);
            // Record actual checked push/copy provenance even for an
            // unsupported proc. Its type is not an action or scene name.
            const admitted = ORIGINS.get(p.caller) === c.type;
            const creation={core:c,origin:admitted?'known':'unmapped'};
            if(c.type===20&&type20Poll&&type20Poll.creator(p.caller))creation.type20Thread=p.thread;
            creations.set(c.depth,creation);
            if (!admitted || serial >= Number.MAX_SAFE_INTEGER) return;
            if (c.type===15) {
                const w=selectionStart, now=selectorOwner(c);
                if (!w || !now || w.owner!==c.owner || w.selector!==now.selector ||
                        w.thread!==this.threadId || w.scope) return;
                w.scope={core:c,generation:++serial,scene:'native_selbtn',selector:w.selector};
                frames.set(c.depth,w.scope);
            } else frames.set(c.depth,{core:c,generation:++serial,
                scene:c.type===19?'hard_decide':'message_key_wait'});
        });
        hook(COPY, function () {
            forgetType20Poll();
            forgetProcOneBranch();
            retireProcOneReceipt();
            const c = core(), arg = u32(reg(this, 'esp') + 4);
            if (push && ret(this) === 0x689f34 && this.threadId === push.thread &&
                    arg === push.arg && c.owner === push.before.owner &&
                    c.depth === push.before.depth + 1 && c.type === push.before.type) {
                this.p = push; return;
            }
            if (!push && !pendingPop && c.depth && arg === c.end - STRIDE) {
                this.pop = {owner:c.owner, depth:c.depth, parentType:u32(arg)};
                return;
            }
            // A replacement, restore, or unexplained copy cannot retain a
            // previously witnessed wait generation.
            retire();
        }, function () {
            const c = core();
            if (this.p === push && push && c.owner === push.before.owner &&
                    c.depth === push.before.depth+1 && c.type === push.type) push.copied = true;
            else if (this.pop && c.owner === this.pop.owner &&
                    c.depth === this.pop.depth && c.type === this.pop.parentType) pendingPop = this.pop;
            else retire();
        });
        hook(MESSAGE, function () {
            const c = reconcile(), a = active(c), window = reg(this, 'ecx');
            if (!currentScheduler(this,c) || !a || a.core.type !== 26 ||
                    ret(this) !== 0x685f0b || !data(window, 0x34c)) return;
            if (sched.message) { retire(); return; }
            this.m = sched.message = {scope:a, window, keyboardPolled:false, accepted:null};
        }, function (value) {
            if (!this.m || !sched || sched.message !== this.m) return;
            const c = reconcile();
            if (!currentScheduler(this,c) || active(c) !== this.m.scope) { retire(); return; }
            const ok = al(value);
            if (ok === 0 && this.m.keyboardPolled && !this.m.accepted) sched.observed = this.m.scope;
            if (ok === 1 && this.m.accepted) sched.candidate = this.m.accepted;
            sched.message = null;
        });
        hook(POLL, function () {
            const c = reconcile(), a = active(c);
            if (!currentScheduler(this,c)) return;
            if(c.type===20){
                try{if(type20Poll)type20PollEnter(this,c);}catch(_){forgetType20Poll();}
                return;
            }
            if(!a)return;
            const hard = a.core.type === 19 && ret(this) === 0x63aaa4 && reg(this,'edx') === 0x400;
            const msg = a.core.type === 26 && ret(this) === 0x686196 &&
                reg(this,'edx') === 0x40a && sched.message && sched.message.scope === a;
            const sp = reg(this,'esp');
            if ((!hard && !msg) || reg(this,'ecx') !== c.input || !data(sp,12) ||
                    u32(sp+4) !== 2 || u32(sp+8) !== 2) return;
            if (sched.poll) { retire(); return; }
            this.q = sched.poll = {scope:a, input:c.input, msg:!!msg, consumed:null, route:false, pair:false, host:null};
        }, function (value) {
            if(this.type20Poll){
                const q=this.type20Poll;
                if(!sched||sched.type20Open!==q)return;
                sched.type20Open=null;
                try{
                    const c=reconcile();
                    if(!q.cancelled&&q.lowerIdle&&al(value)===0&&sameType20Poll(this,c,q)&&enterOwner(c)){
                        const rows=enterRows(c);
                        if(idle(rows.raw)&&idle(rows.effective))sched.type20Closed=q;
                    }
                }catch(_){forgetType20Poll();}
                return;
            }
            if (!this.q || !sched || sched.poll !== this.q) return;
            const q = this.q, c = reconcile();
            sched.poll = null;
            if (!currentScheduler(this,c) || active(c) !== q.scope) { retire(); return; }
            const ok = al(value);
            if (enterEdge && enterEdge.scope===q.scope && !q.route) {enterEdge=null;hostAttempt=null;}
            if (q.msg) sched.message.keyboardPolled = true;
            if (ok === 0 && !q.consumed) {
                if (!q.msg) sched.observed = q.scope;
                if (q.route) sched.enterRoute=q.scope;
            }
            if (ok !== 1 || !q.consumed) return;
            const evidence = {scope:q.scope, source:q.consumed, pair:q.pair, host:q.host};
            if (q.msg) sched.message.accepted = evidence;
            else sched.candidate = evidence;
        });
        hook(STOCK, function () {
            if(sched&&sched.type20Open)sched.type20Open.cancelled=true;
            const q = sched && sched.poll, c = q && reconcile(), row = reg(this,'ecx');
            if (!q || !currentScheduler(this,c) || active(c) !== q.scope ||
                    ret(this) !== 0x64e23d) return;
            // 0x400 aggregate is mouse1/Enter/X/controller; 0x40a is
            // Enter/X only. Do not translate other native aliases into
            // advance_key or certify a host-generated fresh press.
            const source = row === q.input + 0x138 + 13*0x60 ? 'enter' :
                !q.msg && row === q.input + 0x10 ? 'primary_pointer' : null;
            if (!source || u32(row+0xc) !== 2 || u32(row+4)>1 || u32(row+8)>1) return;
            const pair=source==='enter' && q.route &&
                eligibleEdge(c,q.scope,this.threadId,'transferred') &&
                idle(enterRows(c).raw) && enterRows(c).effective[0]===0 &&
                enterRows(c).effective[2]===1;
            this.stock={q,row,source,pair,host:pair&&enterEdge.host===hostAttempt&&
                validHost(q.scope,this.threadId,'up_seen')?hostAttempt:null};
        }, function (value) {
            const s = this.stock;
            if (!s || !sched || sched.poll !== s.q) return;
            if (al(value) !== 1 || u32(s.row+4) || u32(s.row+8) || u32(s.row+0xc)) return;
            if (s.q.consumed) { retire(); return; }
            s.q.consumed = s.source;
            s.q.pair = s.pair;
            if(s.host && hostAttempt===s.host) {hostAttempt.phase='consumed';s.q.host=hostAttempt;}
            if (s.source==='enter') enterEdge=null;
        });
        hook(POP, function () {
            forgetType20Poll();
            forgetProcOneBranch();
            retireProcOneReceipt();
            const c = reconcile(), a = active(c), v = sched && sched.candidate;
            if (!currentScheduler(this,c) || !a || !v || v.scope !== a) return;
            if (ret(this) !== (a.core.type === 19 ? 0x63af8f : 0x685fa5)) return;
            this.closed = {c,a,v,parentType:u32(c.end-STRIDE)};
        }, function () {
            const w = this.closed;
            if (!w || !sched) return;
            const c = reconcile();
            if (!currentScheduler(this,c) || c.depth !== w.c.depth-1 ||
                    c.type !== w.parentType || frames.has(w.c.depth) ||
                    sched.candidate !== w.v || sched.completed) { retire(); return; }
            const tagged=w.v.host&&hostAttempt===w.v.host&&
                validHost(w.a,this.threadId,'consumed');
            sched.completed={scene:w.a.scene,generation:w.a.generation,source:w.v.source,
                attribution:tagged?'host_tagged_window_pair':(w.v.pair?'native_window_pair':'native_stock_only')};
            if(tagged)sched.completed.attempt=w.v.host.id;
            hostAttempt=null;sched.candidate=null;
        });
    }

    function enterRows(c) {
        const raw=c.input+0xc280+KEY_ENTER*0x60, effective=c.input+0x138+KEY_ENTER*0x60;
        if (!data(raw,16) || !data(effective,16)) throw Error();
        const row=a=>[u32(a),u32(a+4),u32(a+8),u32(a+12)];
        const r=row(raw), e=row(effective);
        if (![r,e].every(x=>x.slice(0,3).every(validFlag) && x[3]<=2)) throw Error();
        return {raw:r,effective:e};
    }
    const rowEqual=(row,held,down,up,pair)=>row[0]===held && row[1]===down &&
        row[2]===up && row[3]===pair;
    const idle=row=>rowEqual(row,0,0,0,0);
    function normalWindow(c) {
        const window=u32(WINDOW_SLOT), system=u32(SYSTEM_SLOT), a=u32(MODE_A_SLOT), b=u32(MODE_B_SLOT);
        if (window!==c.owner+0x1a8 || system!==c.owner+0x66f28 ||
                a!==c.owner+0x815a0 || b!==c.owner+0x67420 ||
                !data(window,8) || !data(system,0xd0) || !data(a,0x16c) ||
                !data(b,4) || !data(c.proc,0x3a0) || u32(window)!==WINDOW_VTABLE) return null;
        const hwnd=u32(window+4);
        // The game's own latest GetActiveWindow and GetFocus results, plus
        // the exact ordinary per-key-disabling branch. A future host must
        // separately bind this owner to the live foreground HWND.
        if (!hwnd || u8(system+0xc8)!==1 || u8(system+0xc9)!==1 ||
                u8(system+0xcc)!==0 || u8(a+0x168)!==0 || u8(b+2)!==0) return null;
        return {window,hwnd,system};
    }
    function enterOwner(c) {
        const w=normalWindow(c);
        return w && u8(c.proc+0x38e+KEY_ENTER)===0 ? w : null;
    }
    function eligibleEdge(c,a,thread,phase) {
        const w=c && enterOwner(c), e=enterEdge;
        return !!(w && e && e.scope===a && e.thread===thread && e.phase===phase &&
            e.window===w.window && e.hwnd===w.hwnd);
    }
    function routeReady(c,a) {
        if (!a || enterEdge || !last || last.scope!==a || last.enterRoute!==a ||
                Date.now()<last.time || Date.now()-last.time>1000 || !enterOwner(c)) return false;
        const rows=enterRows(c);
        return idle(rows.raw) && idle(rows.effective);
    }
    function validHost(scope,thread,phase) {
        const h=hostAttempt, elapsed=h&&Date.now()-h.time;
        return !!(h&&h.scope===scope&&h.thread===thread&&h.phase===phase&&elapsed>=0&&elapsed<=5000);
    }
    function hostForMessage(a,w,thread,down) {
        if(!hostAttempt)return null;
        const h=hostAttempt;
        try {
            const eligible=validHost(a,thread,down?'armed':'down_seen')&&h.hwnd===w.hwnd&&
                (down||enterEdge&&enterEdge.host===h);
            // Read only the ordinary system's per-message extra information.
            // The two random host tags are not game memory nor key history.
            if(eligible&&messageExtra&&messageExtra()===(down?h.downTag:h.upTag))return h;
        }catch(_){}
        hostAttempt=null;return null; // preserve passive native observations
    }
    function armEnter(generation,hwnd,downTag,upTag) {
        if(!installed||!messageExtra||sched||push||pendingPop||windowVisit||hostAttempt||enterEdge||
                !Number.isSafeInteger(generation)||generation<=lastArmedGeneration||
                ![hwnd,downTag,upTag].every(v=>Number.isInteger(v)&&v>0&&v<0x100000000)||
                downTag===upTag||armSerial>=Number.MAX_SAFE_INTEGER)return null;
        const c=core(),a=active(c),w=enterOwner(c);
        if(!w||w.hwnd!==hwnd||!a||a.generation!==generation||!routeReady(c,a))return null;
        hostAttempt={scope:a,hwnd,thread:last.thread,downTag,upTag,phase:'armed',time:Date.now(),id:++armSerial};
        lastArmedGeneration=generation;
        return {attempt:hostAttempt.id,hwnd,thread:last.thread};
    }
    function normalPollKeys(inv,c,q) {
        const sp=reg(inv,'esp');
        if(ret(inv)!==0x64e957||reg(inv,'ecx')!==q.input||(reg(inv,'edx')&255)!==1||
                !enterOwner(c)||!data(sp,24)||u32(sp+16)!==2||u32(sp+20)!==2)return false;
        const begin=u32(sp+4),end=u32(sp+8),cap=u32(sp+12);
        const ids=q.msg?[13,88]:[1,13,88,0x204],bytes=ids.length*4;
        // Verify this invocation's actual aggregate, not the name of
        // DECIDE or an unrelated keyboard helper.
        return end-begin===bytes&&cap>=end&&cap-begin<=64&&data(begin,bytes)&&
            ids.every((v,i)=>u32(begin+i*4)===v);
    }
    function installEnterHooks() {
        hook(POLL_KEYS,function () {
            const type20=sched&&sched.type20Open;
            if(type20){
                try{
                    const c=reconcile();
                    if(!sameType20Poll(this,c,type20))return;
                    if(type20.route){type20.cancelled=true;return;}
                    if(normalPollKeys(this,c,type20)){
                        type20.route=true;this.type20Lower=type20;
                    }
                }catch(_){forgetType20Poll();}
                return;
            }
            const q=sched&&sched.poll,c=q&&reconcile();
            if(q&&currentScheduler(this,c)&&active(c)===q.scope&&!q.route&&normalPollKeys(this,c,q))
                q.route=true;
        },function (value) {
            const q=this.type20Lower;
            try{
                if(q&&sched&&sched.type20Open===q&&al(value)===0&&sameType20Poll(this,core(),q))
                    q.lowerIdle=true;
            }catch(_){forgetType20Poll();}
        });
        hook(WINDOW_EVENT,function () {
            const sp=reg(this,'esp');
            if (!data(sp,16)) { enterEdge=null;hostAttempt=null;return; }
            const msg=u32(sp+4), key=u32(sp+8), lp=u32(sp+12);
            // Focus loss, destruction, input to other controls, repeated
            // or unrelated keyboard events may not lend an Enter edge
            // to a later wait. No history of those input values is kept.
            if (msg===8 || msg===2 || msg===0x10 || msg===0x1f ||
                    (msg===6 && (key&0xffff)===0) || (msg===0x1c && key===0)) {
                enterEdge=null;hostAttempt=null;
                // A just-lost focus outranks the native focus flags from
                // the previous main-loop sample until a new poll occurs.
                if (last) last.enterRoute=null;
                selectionReset();
                return;
            }
            // TranslateMessage's ordinary Enter WM_CHAR does not mutate
            // this native staging bank (the exact jump table skips it).
            // It is not a second physical key edge.
            if (msg===0x102 && key===KEY_ENTER) return;
            if ((msg>=0x100 && msg<=0x105 && (key!==KEY_ENTER || (msg!==KEYDOWN && msg!==KEYUP))) ||
                    (msg>=0x201 && msg<=0x20e)) { enterEdge=null;hostAttempt=null;return; }
            if ((msg!==KEYDOWN && msg!==KEYUP) || key!==KEY_ENTER) return;
            if (windowVisit || sched || push || pendingPop) { enterEdge=null;windowVisit=null;hostAttempt=null;return; }
            const c=core(), a=active(c), w=enterOwner(c);
            if (!a || !w || !last || last.scope!==a || last.enterRoute!==a ||
                    this.threadId!==last.thread || Date.now()<last.time || Date.now()-last.time>1000 ||
                    reg(this,'ecx')!==w.window) { enterEdge=null;hostAttempt=null;return; }
            const r=enterRows(c).raw, down=msg===KEYDOWN;
            // Native WM_KEYDOWN's previous-state bit must be clear;
            // WM_KEYUP requires previous-state AND transition bits.
            if ((lp&0xffff)!==1 || (down ? (lp>>>30)!==0 : (lp>>>30)!==3)) {
                enterEdge=null;hostAttempt=null;return;
            }
            if (down) {
                if (enterEdge || !routeReady(c,a)) { enterEdge=null;hostAttempt=null;return; }
            } else if (!eligibleEdge(c,a,this.threadId,'down') || r[0]!==1 ||
                    (enterEdge.downTransferred ? !rowEqual(r,1,0,0,0) : !rowEqual(r,1,1,0,1))) {
                enterEdge=null;hostAttempt=null;return;
            }
            const host=hostForMessage(a,w,this.threadId,down);
            this.w=windowVisit={scope:a,thread:this.threadId,owner:c.owner,
                window:w.window,hwnd:w.hwnd,msg,key,lp,raw:r,staged:false,host};
        },function () {
            const w=this.w;
            if (!w || windowVisit!==w) return;
            windowVisit=null;
            const c=core(), a=active(c), owner=enterOwner(c);
            if (!w.staged || a!==w.scope || !owner || c.owner!==w.owner ||
                    owner.window!==w.window || owner.hwnd!==w.hwnd || this.threadId!==w.thread) {
                enterEdge=null;hostAttempt=null;return;
            }
            const r=enterRows(c).raw;
            if (w.msg===KEYDOWN && rowEqual(r,1,1,0,1)) {
                enterEdge={...w,phase:'down',downTransferred:false};
                if(w.host&&w.host===hostAttempt)hostAttempt.phase='down_seen';
            } else if (w.msg===KEYUP && eligibleEdge(c,a,this.threadId,'down') &&
                    (enterEdge.downTransferred ? rowEqual(r,0,0,1,0) : rowEqual(r,0,1,1,2))) {
                enterEdge.phase='up';
                if(w.host&&w.host===hostAttempt&&enterEdge.host===w.host)
                    hostAttempt.phase='up_seen';
                else {enterEdge.host=null;hostAttempt=null;}
            } else {enterEdge=null;hostAttempt=null;}
        });
        hook(STAGE_EVENT,function () {
            const w=windowVisit;
            if (!w || ret(this)!==0x6bc41f || this.threadId!==w.thread ||
                    w.staged || !data(reg(this,'esp'),16)) return;
            const sp=reg(this,'esp');
            if (u32(sp+4)!==w.msg || u32(sp+8)!==w.key || u32(sp+12)!==w.lp) return;
            const c=core();
            if (c.owner!==w.owner || active(c)!==w.scope ||
                    !enterRows(c).raw.every((v,i)=>v===w.raw[i])) return;
            this.w=w;
        },function () {
            const w=this.w;
            if (!w || windowVisit!==w) return;
            const c=core(), r=enterRows(c).raw;
            w.staged=c.owner===w.owner && active(c)===w.scope &&
                (w.msg===KEYDOWN ? rowEqual(r,1,1,0,1) :
                    (enterEdge && enterEdge.downTransferred ? rowEqual(r,0,0,1,0) : rowEqual(r,0,1,1,2)));
        });
        hook(INPUT_TRANSFER,function () {
            const e=enterEdge;
            if (!e || ret(this)!==0x6ca6b1) return;
            const c=core(), a=active(c), rows=enterRows(c);
            if (reg(this,'ecx')!==c.input || !eligibleEdge(c,a,this.threadId,e.phase) || windowVisit) {
                enterEdge=null;hostAttempt=null;return;
            }
            let expected=null;
            if (e.phase==='down') {
                if (!e.downTransferred && rowEqual(rows.raw,1,1,0,1) && idle(rows.effective))
                    expected='first_down';
                else if (e.downTransferred && rowEqual(rows.raw,1,0,0,0) &&
                         rows.effective[0]===1 && rows.effective[3]===1) expected='held';
            } else if (e.phase==='up') {
                if (e.downTransferred && rowEqual(rows.raw,0,0,1,0) &&
                        rows.effective[0]===1 && rows.effective[3]===1) expected='split_up';
                else if (!e.downTransferred && rowEqual(rows.raw,0,1,1,2) && idle(rows.effective))
                    expected='combined';
            }
            if (!expected) { enterEdge=null;hostAttempt=null;return; }
            this.t={edge:e,c,expected};
        },function () {
            const t=this.t;
            if (!t || enterEdge!==t.edge) return;
            const c=core(), e=t.edge, a=active(c), r=enterRows(c);
            if (!eligibleEdge(c,a,this.threadId,e.phase) || c.owner!==t.c.owner) { enterEdge=null;hostAttempt=null;return; }
            if (t.expected==='first_down' && rowEqual(r.raw,1,0,0,0) &&
                    rowEqual(r.effective,1,1,0,1)) e.downTransferred=true;
            else if (t.expected==='held' && rowEqual(r.raw,1,0,0,0) &&
                    rowEqual(r.effective,1,0,0,1)) { /* same held stock */ }
            else if (t.expected==='split_up' && idle(r.raw) && rowEqual(r.effective,0,0,1,2))
                e.phase='transferred';
            else if (t.expected==='combined' && idle(r.raw) && rowEqual(r.effective,0,1,1,2))
                e.phase='transferred';
            else enterEdge=null;
        });
    }

    // Each selection sample is an incomplete source catalog. Only native
    // registered numeric slots may appear; actual hit results are kept
    // separate from candidate geometry. No action or result receipt.
    function boundedVector(root,stride,max,capacityMax=max*4) {
        if (!data(root,12)) throw Error();
        const begin=u32(root),end=u32(root+4),cap=u32(root+8);
        if (end<begin || cap<end || (end-begin)%stride || (cap-begin)%stride ||
                (end-begin)/stride>max || (cap-begin)/stride>capacityMax ||
                (begin===0 ? end!==0 || cap!==0 : !data(begin,Math.max(cap-begin,4)))) throw Error();
        return {begin,end,cap,count:(end-begin)/stride};
    }
    function selectorOwner(c) {
        const root=u32(STAGE_SLOT), button=u32(BUTTON_SLOT), point=u32(POINT_SLOT);
        if (root!==c.owner+0x814cc || button!==c.owner+0x67d24 ||
                point!==c.owner+0x4ec60 || !data(root,0xb0) || !data(button,0x38) ||
                !data(point,8)) return null;
        const stage=boundedVector(root+0xa4,STAGE_STRIDE,16);
        if (stage.count<2) return null;
        const selector=stage.begin+0xdc8;
        return data(selector,0x208)?{selector,button,point}:null;
    }
    function selectedOwner(c,a) {
        const o=selectorOwner(c), w=normalWindow(c);
        if (!a || a.scene!=='native_selbtn' || !o || !w || o.selector!==a.selector ||
                u8(c.proc+0x37f)!==0 || u8(o.selector+0x1d8)!==1 ||
                u32(o.selector+0x1ac)!==0 || u32(o.selector+0x1c4)!==0 ||
                u8(o.selector+0x204)!==0 || !data(c.owner+0x6710c,4) ||
                u8(c.owner+0x6710c)!==1) return null;
        const width=u32(w.system+8),height=u32(w.system+0xc);
        if (!width || !height || width>8192 || height>8192) return null;
        return {...o,...w,width,height};
    }
    function selectorItems(o) {
        const v=boundedVector(o.selector+0xa4,SELECT_STRIDE,256);
        const items=[];
        for(let i=0;i<v.count;i++) {
            const item=v.begin+i*SELECT_STRIDE, type=u32(item+0x2a8);
            if(type>2)throw Error();
            items.push({slot:i,address:item+0x2c8,type});
        }
        return items;
    }
    function selectorSlots(o) {
        return selectorItems(o).filter(s=>s.type===1).map(s=>({slot:s.slot,address:s.address}));
    }
    function exactSelectorMembers(o,list,slots) {
        const items=selectorItems(o);
        return sameSlots(slots,selectorSlots(o)) && items.every(s=>list.includes(s.address)===(s.type===1));
    }
    function registry(o) {
        const v=boundedVector(o.button+0x2c,4,MAX_BUTTONS), list=[];
        for(let i=0;i<v.count;i++){
            const p=u32(v.begin+i*4);
            if(!data(p,0x40) || list.includes(p))throw Error();
            list.push(p);
        }
        return list;
    }
    const sameList=(a,b)=>a.length===b.length && a.every((v,i)=>v===b[i]);
    const sameSlots=(a,b)=>a.length===b.length && a.every((v,i)=>v.slot===b[i].slot && v.address===b[i].address);
    const i32=n=>n|0;
    function buttonShape(p) {
        // Local identity/geometry only. The mask pointer is compared as
        // an opaque lifetime value, never dereferenced or exported.
        return [...Array.from({length:14},(_,i)=>u32(p+i*4)),
            u8(p+0x38),u8(p+0x39),u32(p+0x3c)];
    }
    function hitCandidate(o,s) {
        const p=s.address, id=u32(p);
        if(id>0x7fffffff)throw Error();
        // Read only native geometry/flags; never the mask object or pixels.
        const rectangle=offset=>[0,4,8,12].map(k=>i32(u32(p+offset+k)));
        const bounds=rectangle(4),clip=u8(p+0x38),rot=u32(p+0x2c)!==0,mask=u32(p+0x3c)!==0;
        if(!validFlag(clip))throw Error();
        const sane=r=>r.every(n=>Math.abs(n)<=32768) && r[0]<r[2] && r[1]<r[3];
        let r=sane(bounds)?bounds:null;
        if(clip){
            const c=rectangle(0x14);
            if(!sane(c))r=null;
            else if(r)r=[Math.max(r[0],c[0]),Math.max(r[1],c[1]),Math.min(r[2],c[2]),Math.min(r[3],c[3])];
        }
        if(r)r=[Math.max(0,r[0]),Math.max(0,r[1]),Math.min(o.width,r[2]),Math.min(o.height,r[3])];
        if(r&&!sane(r))r=null;
        return {...s,id,shape:buttonShape(p),rect:r,hit_mode:r?(rot||mask?'native_complex':'rect'):'unavailable'};
    }
    function selectionReset() {selectionCycle=null;selectionCatalog=null;}
    function selectedContext(q,c,a,thread) {
        const o=c&&selectedOwner(c,a);
        return o && q && a===q.scope && c.owner===q.owner && o.selector===q.selector &&
            thread===q.thread ? o : null;
    }
    function installSelectorHooks() {
        hook(SELECT_START,function () {
            if(ret(this)!==0x552ac3)return;
            const c=reconcile(), o=c&&selectorOwner(c);
            if(!o || reg(this,'ecx')!==o.selector || selectionStart){selectionStart=null;return;}
            this.t=selectionStart={owner:c.owner,selector:o.selector,thread:this.threadId,scope:null};
        },function () {
            const t=this.t;
            if(!t||selectionStart!==t)return;
            selectionStart=null;
            const c=core(), a=active(c), o=selectorOwner(c);
            if(!a || a!==t.scope || !o || o.selector!==t.selector || c.owner!==t.owner)
                retire();
        });
        hook(SELECT_SYNC,function () {
            const c=reconcile(),a=active(c),o=c&&selectorOwner(c);
            if(!currentScheduler(this,c) || !a || a.scene!=='native_selbtn' || !o ||
                    o.selector!==a.selector || ret(this)!==0x63b372) return;
            const mode=u32(o.selector+0x1d4);
            if(mode>2 || u8(o.selector+0x1d9+mode)!==1)return;
            this.a=a;
        },function (value) {
            if(!this.a)return;
            const c=reconcile(),a=active(c);
            if(currentScheduler(this,c) && a===this.a && al(value)===0)sched.observed=a;
        });
        hook(REGISTRY_RESET,function () {
            selectionReset();
            if(ret(this)!==0x638f88)return;
            const c=reconcile(),a=active(c),o=c&&selectedOwner(c,a);
            if(!o || reg(this,'ecx')!==c.owner)return;
            this.q=selectionCycle={scope:a,owner:c.owner,selector:o.selector,thread:this.threadId,
                registered:false,closed:false,slots:null,visits:null};
        },function (value) {
            const q=this.q;
            if(!q||selectionCycle!==q)return;
            const c=reconcile(),a=active(c),o=selectedContext(q,c,a,this.threadId);
            if(!o || !q.registered || al(value)!==1 ||
                    !exactSelectorMembers(o,registry(o),q.slots)){
                selectionReset();return;
            }
            q.closed=true;
        });
        hook(SELECT_REGISTER,function () {
            const q=selectionCycle,c=q&&reconcile(),a=c&&active(c),o=selectedContext(q,c,a,this.threadId);
            if(!o || q.closed || ![0x63ca5b,0x63cacd].includes(ret(this)) ||
                    reg(this,'ecx')!==o.selector-0x4cc)return;
            const slots=selectorSlots(o), before=registry(o);
            if(q.registered || slots.some(s=>before.includes(s.address))){selectionReset();return;}
            this.r={q,slots,before};
        },function () {
            const r=this.r,q=selectionCycle,c=r&&q===r.q&&reconcile(),a=c&&active(c);
            const o=selectedContext(q,c,a,this.threadId);
            if(!r || !o)return;
            const after=registry(o);
            if(!sameSlots(r.slots,selectorSlots(o)) ||
                    !sameList(r.before,after.slice(0,r.before.length)) ||
                    !r.slots.every(s=>after.slice(r.before.length).includes(s.address)) ||
                    !exactSelectorMembers(o,after,r.slots)){
                selectionReset();return;
            }
            q.slots=r.slots;q.registered=true;
        });
        hook(BUTTON_UPDATE,function () {
            const q=selectionCycle,c=q&&reconcile(),a=c&&active(c),o=selectedContext(q,c,a,this.threadId);
            if(!o||!q.closed||ret(this)!==0x638fb3||reg(this,'ecx')!==o.button)return;
            if(q.visits){selectionReset();return;}
            q.list=registry(o);
            if(!exactSelectorMembers(o,q.list,q.slots)){
                selectionReset();return;
            }
            const x=i32(u32(o.point)),y=i32(u32(o.point+4));
            q.point=[x,y];q.visits=new Map();this.q=q;
        },function (value) {
            const q=this.q;
            if(!q||selectionCycle!==q)return;
            const c=reconcile(),a=active(c),o=selectedContext(q,c,a,this.threadId);
            if(!o || al(value)!==1 || !sameList(q.list,registry(o)) ||
                    !exactSelectorMembers(o,q.list,q.slots)) {selectionReset();return;}
            const ids=q.list.map(p=>u32(p));
            if(ids.some(v=>v>0x7fffffff)||new Set(ids).size!==ids.length){selectionReset();return;}
            const all=q.slots.map(s=>hitCandidate(o,s));
            const candidates=all.filter(s=>s.slot<MAX_CHOICES);
            const mask=candidates.reduce((m,s)=>m|(1<<s.slot),0);
            const checked=candidates.reduce((m,s)=>m|(q.visits.has(s.address)?(1<<s.slot):0),0);
            const match=candidates.find(s=>s.id===u32(o.button)&&q.visits.get(s.address)===true);
            // A held/decided native button is not a newly verified hover.
            const hit=match && q.visits.size===q.list.length && u32(o.button+0xc)===1 && u8(o.button+0x29)===0 &&
                u8(o.button+0x2a)===0 ? match.slot:null;
            selectionCatalog={scope:q.scope,owner:q.owner,selector:q.selector,time:Date.now(),
                candidates,all,mask,checked,hit,list:q.list,ids,shapes:q.list.map(buttonShape),point:q.point};
            selectionCycle=null;
        });
        hook(BUTTON_HIT,function () {
            const q=selectionCycle,c=q&&reconcile(),a=c&&active(c),o=selectedContext(q,c,a,this.threadId);
            if(!o||!q.visits||ret(this)!==0x691e62)return; // ordinary fresh scan, not retained press
            const p=reg(this,'ecx'),sp=reg(this,'esp');
            if(!q.list.includes(p)||q.visits.has(p)||!data(sp,12)||
                    i32(u32(sp+4))!==q.point[0]||i32(u32(sp+8))!==q.point[1]){
                selectionReset();return;
            }
            this.h={q,p};
        },function (value) {
            const h=this.h;
            if(!h||selectionCycle!==h.q)return;
            const v=al(value);
            if(v!==0&&v!==1){selectionReset();return;}
            h.q.visits.set(h.p,v===1);
        });
    }
    function selectionView(c,a) {
        const q=selectionCatalog,o=c&&selectedOwner(c,a);
        if(!q||selectionCycle)return null;
        if(!o||q.scope!==a||q.owner!==c.owner||q.selector!==o.selector||
                Date.now()<q.time||Date.now()-q.time>1000){selectionCatalog=null;return null;}
        const list=registry(o),slots=selectorSlots(o);
        // A catalog created before an owner/geometry/ID mutation cannot
        // become a new action candidate on the old generation.
        const now=slots.map(s=>hitCandidate(o,s));
        if(!sameList(q.list,list)||!sameList(q.ids,list.map(p=>u32(p)))||
                !exactSelectorMembers(o,list,slots)||
                JSON.stringify(list.map(buttonShape))!==JSON.stringify(q.shapes)||
                JSON.stringify(now)!==JSON.stringify(q.all)){selectionCatalog=null;return null;}
        const hit=q.candidates.find(s=>s.slot===q.hit);
        const pointSame=i32(u32(o.point))===q.point[0] && i32(u32(o.point+4))===q.point[1];
        const stillHit=hit && pointSame &&
            u32(o.button)===hit.id && u32(o.button+0xc)===1 && u8(o.button+0x29)===0 && u8(o.button+0x2a)===0;
        return {generation:a.generation,candidate_mask:q.mask,hit_checked_mask:pointSame?q.checked:0,
            actual_hit_slot:stillHit?q.hit:null,unmapped_slot_count:q.all.length-q.candidates.length,
            catalog_complete:false, candidates:q.candidates.map(s=>
                ({slot:s.slot,rect:s.rect,hit_mode:s.hit_mode}))};
    }
    function frameReset() { render = null; frameReceipt = null; }
    function frameOwner() {
        const base = u32(PROC_SLOT)-PROC_OFFSET, window = u32(WINDOW_SLOT),
            system = u32(SYSTEM_SLOT), device = u32(DEVICE_SLOT);
        if (!data(base, PROC_OFFSET+4) || u32(INPUT_SLOT) !== base+INPUT_OFFSET ||
                window !== base+0x1a8 || system !== base+0x66f28 ||
                !data(window,0x1b6c) || !data(device,4)) throw Error();
        return {owner:base,window,system,device};
    }
    function sameFrame(a,b) {
        return a && b && a.owner===b.owner && a.window===b.window && a.device===b.device;
    }
    function inRender(inv) {
        return render && !render.bad && inv.threadId===render.thread &&
            sameFrame(render,frameOwner());
    }
    function frameGuard(fn) {
        return function (...args) {
            try { fn.apply(this,args); } catch (_) { frameReset(); }
        };
    }
    function frameHook(address,enter,leave) {
        listeners.push(Interceptor.attach(ptr(address),
            {onEnter:frameGuard(enter),onLeave:frameGuard(leave)}));
    }
    function installRenderHooks() {
        // A replacement at the same device address still retires the
        // previous composition witness. This is the native CreateDevice
        // wrapper whose caller points ECX at the fixed device slot.
        frameHook(DEVICE_INIT,function () {
            if (reg(this,'ecx') === DEVICE_SLOT) frameReset();
        },function () {});
        frameHook(RENDER,function () {
            if (render) { render.bad=true; return; }
            if (ret(this)!==0x656e58) return; // only ordinary main-loop render
            frameReceipt=null;
            const o=frameOwner();
            // This exact branch calls GetBackBuffer, and a later scaling
            // branch restores it as the final target. No claim for the
            // other direct/intermediate target or redraw paths.
            if (reg(this,'ecx')!==o.window || u8(o.system+0x199)!==1) return;
            this.r=render={...o,thread:this.threadId,bad:false,backbuffer:0,
                target:0,scaledTarget:false,final:null,draw:null,composed:false};
        },function (value) {
            const r=this.r;
            if (!r || render!==r) return;
            const o=frameOwner();
            if (!r.bad && r.composed && !r.final && !r.draw && r.target===r.backbuffer &&
                    r.scaledTarget && sameFrame(r,o) && al(value)===1 &&
                    frameSerial<Number.MAX_SAFE_INTEGER) {
                frameReceipt={...o,time:Date.now(),sequence:++frameSerial};
            }
            render=null;
        });
        frameHook(BACKBUFFER,function () {
            if (!inRender(this) || ret(this)!==0x61fce2) return;
            const out=u32(reg(this,'esp')+4);
            if (!data(out,0x14) || render.backbuffer) { render.bad=true; return; }
            this.b={r:render,out};
        },function (value) {
            const b=this.b;
            if (!b || !inRender(this) || render!==b.r) return;
            const surface=u32(b.out);
            if (value.toUInt32()!==b.out || !data(surface,4)) { render.bad=true; return; }
            render.backbuffer=surface;
        });
        frameHook(TARGET,function () {
            if (!inRender(this)) return;
            this.t={r:render,site:ret(this),target:u32(reg(this,'esp')+4)};
        },function (value) {
            const t=this.t;
            if (!t || !inRender(this) || t.r!==render) return;
            if (al(value)!==1 || !data(t.target,4)) { render.bad=true; return; }
            render.target=t.target;
            render.scaledTarget=t.site===0x6203f4 && render.backbuffer===t.target &&
                u32(render.window+0x1b68)===t.target;
        });
        frameHook(COMPOSITE,function () {
            if (!inRender(this) || ret(this)!==0x62067a) return;
            if (render.composed || render.final || !render.scaledTarget || !render.backbuffer ||
                    reg(this,'ecx')!==render.window || render.target!==render.backbuffer) {
                render.bad=true; return;
            }
            this.f=render.final={r:render,drawn:false};
        },function (value) {
            const f=this.f;
            if (!f || !inRender(this) || render.final!==f) return;
            render.final=null;
            if (f.drawn && !render.draw && render.scaledTarget && al(value)===1) render.composed=true;
            else render.bad=true;
        });
        frameHook(DRAW,function () {
            if (!inRender(this) || !render.final || ret(this)!==0x6228f6) return;
            const renderer=reg(this,'ecx');
            if (render.draw || render.final.drawn || renderer!==render.window+0x90 || !data(renderer,0x1a50)) {
                render.bad=true; return;
            }
            const begin=u32(renderer+0x1a48), end=u32(renderer+0x1a4c);
            // Nonempty queue is checked, not read. The empty fast-return
            // 7141f0 does not execute the native BeginScene/EndScene pair.
            if (end<=begin || end-begin>4*1024*1024 || !data(begin,end-begin)) {
                render.bad=true; return;
            }
            this.d=render.draw={renderer,ended:false};
        },function (value) {
            const d=this.d;
            if (!d || !inRender(this) || render.draw!==d) return;
            render.draw=null;
            if (d.ended && al(value)===1) render.final.drawn=true;
            else render.bad=true;
        });
        // Exact post-EndScene instruction span (CMP/SETNE, not a function
        // entry). EAX is still its actual HRESULT, which the game itself
        // does not test here. Only the completed owned queued draw qualifies.
        listeners.push(Interceptor.attach(ptr(END_SCENE_RETURN),frameGuard(function () {
            if (!inRender(this) || !render.draw) return;
            const d=render.draw, ebp=reg(this,'ebp');
            if (d.ended || !data(ebp-0x4c,8) || u32(ebp-0x4c)!==d.renderer ||
                    u8(ebp-0x45)!==1 || reg(this,'eax')!==0) { render.bad=true; return; }
            d.ended=true;
        })));
    }
    function frameView() {
        try {
            const r=frameReceipt;
            if (!installed || !r || render) return null;
            if (Date.now()<r.time || Date.now()-r.time>1000 || !sameFrame(r,frameOwner())) {
                frameReceipt = null; return null;
            }
            return {sequence:r.sequence,layer:'gpu_backbuffer_composite',
                scope:'scaled_final_composite',presentation:'unobserved'};
        } catch (_) { frameReset(); return null; }
    }
    function bindMessageExtra() {
        if (messageExtra) return;
        // Normal Popen attachment can precede user32 initialization. Only
        // bind the documented, passive export; no guest calls are needed.
        try {
            messageExtra=new NativeFunction(Process.getModuleByName('user32.dll')
                .getExportByName('GetMessageExtraInfo'),'uint',[],'stdcall');
        }catch(_){messageExtra=null;}
    }
    function detach() {
        for (const h of listeners.reverse()) { try { h.detach(); } catch (_) {} }
        listeners = []; installed = false;messageExtra=null;procOneFlow=null;procOneStatic=null;procOneSeedCount=0;procOneSeedKey=null;
        type20Poll=null;
        retire(); frameReset(); sched = null;
    }
    function matches(a, hex) {
        return [...new Uint8Array(ptr(a).readByteArray(hex.length/2))]
            .map(v => v.toString(16).padStart(2,'0')).join('') === hex;
    }
    function unknown() {
        return {schema:1, scope:'unobserved', generation:0, native_receipt:null,native_enter_ready:false,native_selection:null,native_frame:frameView()};
    }
    function snapshot(procEvidence) {
            try {
                if (!installed || sched || push || pendingPop || !last ||
                        Date.now() < last.time || Date.now()-last.time>1000) return unknown();
                const c = core();
                if (!same(c, last.core)) { retire(); return unknown(); }
                const a = active(c);
                const scope = a && a === last.scope ? a : null;
                if (enterEdge && (!scope || enterEdge.scope!==scope || !enterOwner(c))) {enterEdge=null;hostAttempt=null;}
                if(hostAttempt&&(!scope||hostAttempt.scope!==scope||!enterOwner(c)||
                        Date.now()<hostAttempt.time||Date.now()-hostAttempt.time>5000))hostAttempt=null;
                const consume = receipt && Date.now() >= receipt.time &&
                    Date.now()-receipt.time <= 1000 ? receipt.value : null;
                const view={schema:1,scope:scope ? scope.scene : 'unobserved',
                    generation:scope ? scope.generation : 0,native_receipt:consume,
                    native_enter_ready:routeReady(c,scope),native_selection:selectionView(c,scope),native_frame:frameView()};
                // The existing closed scheduler and current same-owner
                // stack prove the proc type even before a portable scope
                // is admitted. Do not infer that an unwitnessed push
                // was missed at attach; it may have another origin.
                if(procEvidence) {
                    const creation=creations.get(c.depth), generation=a?a.generation:0;
                    if(creation===last.procCreation && generation===last.procGeneration) {
                        const value={type:c.type,visit:last.visit,
                            origin:creation&&same(creation.core,c)?creation.origin:'unwitnessed',generation};
                        if(c.type!==1){
                            if(c.type===20&&creation&&c.end===creation.core.end&&
                                    creation===last.type20Creation)
                                value.type20_poll='ordinary_decide_poll';
                            procEvidence.value=value;
                        }
                        else if(last.procOneEpoch===procOneEpoch&&c.end===last.core.end&&sameProcOneIdentity(last)){
                            value.source_epoch=procOneEpoch;
                            procEvidence.source=last.procOne;
                            // Deliver the immutable actual source with its
                            // own closed visit before moving to newer
                            // visits. Never label a newer static visit hit.
                            const r=procOneReceipt;
                            if(r&&r.epoch===procOneEpoch&&(!r.delivered||r.visit===last.visit)){
                                value.visit=r.visit;procEvidence.source=r.source;r.delivered=true;
                            }
                            procEvidence.value=value;
                        }
                    }
                }
                return view;
            } catch (_) { retire(); return unknown(); }
        }
    // Frida Python exports_sync converts snake_case attributes to camelCase
    // on the wire; the RPC keys must use those names.
    rpc.exports = {
        install(expectedPath, sha256, diskWindow, _data) {
            if (installed || listeners.length) return false;
            try {
                const m = Process.mainModule;
                if (Process.platform !== 'windows' || Process.arch !== 'ia32' ||
                        Process.pointerSize !== 4 || !m || m.base.toUInt32() !== IMAGE_BASE ||
                        m.size !== IMAGE_SIZE || typeof expectedPath !== 'string' ||
                        m.path.toLowerCase() !== expectedPath.toLowerCase() ||
                        !/\\siglusengine\.exe$/i.test(expectedPath) || sha256 !== SHA256 ||
                        SITES.some(([a,h]) => !matches(a,h))) return false;
                // Optional documented Win32 message metadata, only used
                // for a separately armed ordinary host injection.
                bindMessageExtra();
                const procOnePlan=prepareProcOne(m,diskWindow);
                installHooks(); installEnterHooks(); installSelectorHooks(); installRenderHooks();
                // First commit the existing verified hooks, independently
                // of an optional source marker. A source-only attach/flush
                // failure must not discard the ordinary original adapter.
                Interceptor.flush();
                const ordinaryCount=listeners.length;
                installed = true;
                try {
                    installProcOne(procOnePlan);
                    if(listeners.length!==ordinaryCount)Interceptor.flush();
                }catch(_){
                    while(listeners.length>ordinaryCount){
                        try{listeners.pop().detach();}catch(_){}
                    }
                }
                return true;
            } catch (_) { detach(); return false; }
        },
        sample(_data) { return snapshot(); },
        liveSample(_data) {
            const procEvidence={value:null,source:null}, view=snapshot(procEvidence);
            let enterGate=null;
            if (view.native_enter_ready) bindMessageExtra();
            if (messageExtra && view.native_enter_ready) {
                try {
                    const c=core(),a=active(c),w=enterOwner(c);
                    if(w&&a&&a.generation===view.generation&&routeReady(c,a))
                        enterGate={hwnd:w.hwnd,thread:last.thread};
                }catch(_){enterGate=null;}
            }
            return {view,visit:last&&view.scope!=='unobserved'?last.visit:0,enter_gate:enterGate,
                native_proc:procEvidence.value,native_proc1:procEvidence.source};
        },
        armEnter(generation,hwnd,downTag,upTag,_data) {
            try{return armEnter(generation,hwnd,downTag,upTag);}
            catch(_){retire();return null;}
        },
        close(_data) { detach(); return true; }
    };
})();

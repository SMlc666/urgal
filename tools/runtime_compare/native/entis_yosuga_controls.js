// Loaded beside entis_yosuga_title.js, reusing its pinned native VM poll decoder.
// Only this profile owns the compiled Entis ESprite layout. No route coordinates,
// invoking guest methods, command injection, or raw memory in public receipts.
'use strict';
(() => {
    const QVT = BASE + 0x12ac08, WVT = BASE + 0x12ae60;
    const BUTTON = BASE + 0x12daa8, MSGVT = BASE + 0x12abbc;
    const ALIASES = new Map(TITLE_COMMANDS.map(([name, size, hex]) => [hex.slice(0, size*4), name]));
    // Existing authored Title command ID, independently matched against
    // the live EButtonSprite and actual queue producer/consumer. The legacy
    // diagnostic's two-command profile remains unchanged.
    ALIASES.set('490044005f0053005400410052005400','new_game');
    const MAX_NODES = 384, MAX_DEPTH = 16, FRESH_MS = 1000;
    const byte = a => new Uint8Array(ptr(a).readByteArray(1))[0];
    const i32 = a => u32(a) | 0;
    const f32 = a => ptr(a).readFloat();
    const signed32 = n => Number.isSafeInteger(n) && n >= -0x80000000 && n <= 0x7fffffff;
    const reg = (invocation, name) => invocation.context[name].toUInt32();
    const tid = invocation => invocation.threadId;
    const native = (address, rva) => address === BASE + rva;
    const hex = data => Array.from(data, b => b.toString(16).padStart(2, '0')).join('');
    const validTime = row => row && Date.now() - row.time >= 0 && Date.now() - row.time <= FRESH_MS;

    function qOwner(q) {
        if (!bounded(q, 0x1c4) || u32(q) !== QVT || u32(q + 0x16c) !== MSGVT)
            throw Error();
        const w = u32(q + 0x1b8);
        if (!bounded(w, 0x560) || u32(w) !== WVT || u32(w + 0x55c) !== q)
            throw Error();
        return w;
    }
    function descriptor(address, required = false) {
        // Read only the bounded Sprite command identifier or typed queue ID.
        const count = u32(address + 8), cap = u32(address + 12), data = u32(address + 4);
        if (count > 128 || count > cap || (required && !count) ||
            (count && !bounded(data, count * 2))) throw Error();
        return count ? hex(new Uint8Array(ptr(data).readByteArray(count * 2))) : '';
    }
    function command(address) {
        if (!bounded(address, 0x2c) || !native(u32(address), 0x12af20)) throw Error();
        const leaf = descriptor(address + 4, true), full = descriptor(address + 0x14, true);
        return {alias: ALIASES.get(leaf) ?? null,leaf,full,
                notification:i32(address+0x24),parameter:i32(address+0x28),
                signature: [leaf, full, u32(address + 0x24), u32(address + 0x28)].join(':')};
    }
    function commandDigest(raw) {
        // Only a bounded technical ESprite/WndSpriteCmd identifier, never
        // game text, leaves the original profile as an opaque digest.
        try{
            const bytes=new Uint8Array(raw.length/2);
            for(let i=0;i<bytes.length;++i)bytes[i]=parseInt(raw.slice(i*2,i*2+2),16);
            const value=Checksum.compute('sha256',bytes.buffer);
            return typeof value==='string'&&/^[0-9a-f]{64}$/.test(value)?value:null;
        }catch(_){return null;}
    }
    function buttonIdentity(raw) {
        const digest=raw&&commandDigest(raw);
        // Existing shared action-name maximum is 64 characters.
        return digest?'b.'+digest.slice(0,62):null;
    }
    function attachedButtonPath(chain, sender) {
        try {
            // Q::PushCommand (45b580) seeds the sender ID, then
            // prefixes every nonempty actual attached Sprite ID from
            // that same sender through its ancestors, excluding Q.
            let full=sender;
            if(!full||chain.length<2)return null;
            for(let i=chain.length-1;i>0;--i){
                const node=chain[i];
                if(!baseSprite(node)||u32(node+8)!==chain[i-1]||
                    !native(u32(node+0x12c),0x129708))return null;
                const part=descriptor(node+0x12c);
                if(i===chain.length-1&&part!==sender)return null;
                if(part)full=part+'5c00'+full;
                if(full.length>128*4)return null;
            }
            return full;
        }catch(_){return null;}
    }
    function commandFields(row, action) {
        const id=commandDigest(row.leaf),full=commandDigest(row.full);
        if(!id||!full)return null;
        const fields={id_sha256:id,full_id_sha256:full,
            notification:row.notification,parameter:row.parameter};
        if(pathIdentityEnabled){
            const control=commandDigest(action.identity);
            if(!control||buttonIdentity(action.identity)!==action.name)return null;
            fields.control_sha256=control;
        }
        return fields;
    }
    function successorRefusal(ctx, reason) {
        const advancing=activeStoryAdvance();
        if(advancing?.waitRetired&&!advancing.failed&&advancing.binding.ctx===ctx)
            advancing.successorProblem=reason;
        else if(modalAttempt?.consumed&&!modalAttempt.completed&&!modalAttempt.failed&&modalAttempt.ctx===ctx)
            modalAttempt.successorProblem=reason;
        else if(attempt?.consumed&&!attempt.completed&&!attempt.failed&&attempt.ctx===ctx)
            attempt.successorProblem=reason;
        throw Error();
    }
    function typedState(ctx, q, callback) {
        let scene=null,key,titleKey,w,modalFrame=null,modalOwner=null,starter=null,story=null,storyEpoch=0;
        // 0x484a0 receives the actual native W in ECX and the interpreter
        // as its first stack argument (saved in EDI). Its two helper
        // callers load W+0x55c; bind the reciprocal Q to that receiver,
        // not to a guessed or previously focused window.
        try { w=qOwner(q); }
        catch (_) { successorRefusal(ctx,'successor_callback_unverified'); }
        if (callback.w!==w || callback.ctx!==ctx)
            successorRefusal(ctx,'successor_callback_unverified');
        if (windowPoll(ctx, {continuation: TITLE_POLL})) {
            scene = {scene:'title', modal_depth:0, modal_kind:'none'};
            const title=nativeTitleFrame(ctx);
            titleKey=[ctx,title.frame,title.boundary].join(':');
            key=[ctx,q,title.frame,title.boundary].join(':');
            starter=titleStarting(ctx,title);
        } else {
            // The immediate typed modal caller must retain the accepted
            // persistent Title frame. Its *own* actual native W/Q is
            // separately proved above. A script modal need not reuse the
            // title's native Window; neither identity implies the other.
            if (!attempt?.consumed || attempt.failed || attempt.ctx!==ctx)
                successorRefusal(ctx,'successor_lineage_unverified');
            titleKey=attempt.titleKey;
            let owner;
            // Classify the actual live successor. A normal Story transfer
            // leaves Title, but the previously accepted Starting frame
            // must remain live independently of that returned Title.
            if (windowPoll(ctx,{continuation:DIALOGUE_POLL_CONTINUATION})) {
                if(!attempt.titleFrameRetired||attempt.starterRetired)
                    successorRefusal(ctx,'successor_lineage_unverified');
                try {story=storyWaitPoll(ctx,q,attempt.starter);}
                catch (_) {successorRefusal(ctx,'successor_lineage_unverified');}
                if(!story)successorRefusal(ctx,'successor_lineage_unverified');
                scene={scene:'story_wait',modal_depth:0,modal_kind:'none'};
                const advancing=activeStoryAdvance();
                if(advancing?.waitRetired) {
                    if(advancing.failed||!keyScriptConsumed(advancing))
                        successorRefusal(ctx,'successor_lineage_unverified');
                    storyEpoch=advancing.nextEpoch;
                } else storyEpoch=attempt.storyEpoch;
                owner=[story.key,story.scenario,storyEpoch].join(':');
            } else {
                if(attempt.titleFrameRetired)successorRefusal(ctx,'successor_lineage_unverified');
                let modal;
                try {modal=titleModalPoll(ctx,titleKey);}
                catch(error) {
                    const reason=['successor_modal_poll_unverified','successor_modal_frame_unverified'].includes(error.message)
                        ? error.message:'successor_lineage_unverified';
                    successorRefusal(ctx,reason);
                }
                scene={scene:'front_modal',modal_depth:1,modal_kind:modal.scene};
                owner=modal.owner;modalFrame=modal.frame;modalOwner=modal.owner;
            }
            const advancing=scene.scene==='story_wait'?activeStoryAdvance():null;
            const target=advancing?.waitRetired?advancing:attempt;
            key=[titleKey,owner,w,q].join(':');
            const prior=target.successor;
            if(prior) {
                if(prior.retired||prior.q!==q||prior.w!==w||prior.key!==key)
                    successorRefusal(ctx,'successor_owner_unverified');
            } else {
                const same=w===target.w&&q===target.q,distinct=w!==target.w&&q!==target.q;
                // A fresh successor can retain its actual live native pair
                // or independently prove an entirely distinct reciprocal
                // pair; a half-recycled or retired same pair never qualifies.
                if(same&&target.ownerRetired)successorRefusal(ctx,'successor_owner_retired');
                if(!same&&!distinct)successorRefusal(ctx,'successor_owner_unverified');
            }
        }
        return {q,w,ctx,key,titleKey,modalFrame,modalOwner,starter,story,storyEpoch,state:scene};
    }
    function baseSprite(node) {
        const vt = u32(node);
        // Even a derived/unknown container is traversable only when these
        // exact inherited functions prove the base facet and child ABI.
        return bounded(node, 0x150) && vt >= BASE && vt < BASE + 0x1d0000 &&
            native(u32(vt + 0x10), 0xb4310) && native(u32(vt + 0x60), 0x58780) &&
            native(u32(vt + 0xe8), 0x59650);
    }
    // 0x4b46b0 converts parent-space integer points to Sprite-local
    // coordinates using both the affine matrix and the origin. Invert
    // that exact relation for a candidate, one ancestor at a time; do
    // not call a guest method or inspect the hit image's pixel contents.
    function transform(node) {
        const tx=i32(node+0x20), ty=i32(node+0x24),
              ox=i32(node+0x28), oy=i32(node+0x2c),
              a=f32(node+0xa0), b=f32(node+0xa4),
              c=f32(node+0xa8), d=f32(node+0xac);
        const det=a*d-b*c;
        if (![a,b,c,d,det].every(Number.isFinite) || det===0) throw Error();
        const ia=Math.fround(d/det), ib=Math.fround(-b/det),
              ic=Math.fround(-c/det), id=Math.fround(a/det);
        if (![ia,ib,ic,id].every(Number.isFinite)) throw Error();
        return {tx,ty,ox,oy,a,b,c,d,ia,ib,ic,id};
    }
    // The native conversion calls x87 FISTP (default nearest/even).
    // The math only nominates an interior integer candidate; actual
    // callback/hit proof remains authoritative, including abnormal FP modes.
    function roundPoint(n) {
        if (!Number.isFinite(n)) throw Error();
        const floor=Math.floor(n);
        const rounded=n-floor===.5 ? floor+(Math.abs(floor)%2) : Math.round(n);
        if (!signed32(rounded)) throw Error();
        return rounded;
    }
    function forward(frame, point) {
        const x=point.x-frame.ox, y=point.y-frame.oy;
        if (!signed32(x) || !signed32(y)) throw Error();
        const result={x:frame.tx+roundPoint(frame.a*x+frame.c*y),
                      y:frame.ty+roundPoint(frame.b*x+frame.d*y)};
        if (!signed32(result.x) || !signed32(result.y)) throw Error();
        return result;
    }
    function inverse(frame, point) {
        const dx=point.x-frame.tx, dy=point.y-frame.ty;
        if (!signed32(dx) || !signed32(dy)) throw Error();
        // 0x4b46b0 stores both inverse coefficients and pixel deltas as f32.
        const x=Math.fround(dx), y=Math.fround(dy);
        const result={x:frame.ox+roundPoint(frame.ia*x+frame.ic*y),
                      y:frame.oy+roundPoint(frame.ib*x+frame.id*y)};
        if (!signed32(result.x) || !signed32(result.y)) throw Error();
        return result;
    }
    function buttonPoint(node,chain) {
        try {
            // The real EButton +0x70 (0xc6920) chooses the hit image or
            // ordinary image, then tests its local width and height. Its
            // optional alternate hit texture is valid only for the
            // native fallback styles/flag. Only dimensions are read.
            let image=u32(node+0x228) || u32(node+0x20c);
            if (!image && ([3,4].includes(u32(node+0x22c)) || (byte(node+0x230)&1)))
                image=u32(node+0x14);
            if (!image || !bounded(image,0x20)) return null;
            const width=u32(image+0x18), height=u32(image+0x1c);
            if (!width || !height || width>0x7fffffff || height>0x7fffffff) return null;
            const frames=chain.map(transform);
            let point={x:Math.floor(width/2),y:Math.floor(height/2)};
            for (let i=frames.length-1;i>=0;--i) point=forward(frames[i],point);
            if (point.x<=0 || point.x>=799 || point.y<=0 || point.y>=599) return null;
            // An unlucky narrow/rotated integer point may quantize outside
            // the source extent. Do not publish it as an enabled offer.
            let local=point;
            for (const frame of frames) local=inverse(frame,local);
            if (local.x<0 || local.x>=width || local.y<0 || local.y>=height) return null;
            return point;
        } catch (_) { return null; }
    }
    function tree(q, state, starter) {
        const seen = new Set(), found = new Map(), modalRows=[];
        const coverage = {unmapped_buttons:0, unverified_subtrees:0, other_leaves:0};
        function addOffer(alias,node,chain,leaf,path,identity) {
            if(alias==='new_game' && !starter)alias=null;
            if(!alias){++coverage.unmapped_buttons;return;}
            // Observe eligible rows before geometry so an unprojectable
            // duplicate cannot become a false unique leaf.
            const point=buttonPoint(node,chain);
            const candidate=point?{name:alias,node,chain,leaf,path,identity,...point}:null;
            if(found.has(alias)){
                if(found.get(alias))++coverage.unmapped_buttons;
                found.set(alias,null);++coverage.unmapped_buttons;
            }else{
                found.set(alias,candidate);
                if(!candidate)++coverage.unmapped_buttons;
            }
        }
        function visit(node, parent, depth, ancestors) {
            if (depth > MAX_DEPTH || seen.size >= MAX_NODES || seen.has(node))
                throw Error();
            seen.add(node);
            if (!baseSprite(node)) { ++coverage.unverified_subtrees; return; }
            if (parent && u32(node + 8) !== parent) throw Error();
            if (!byte(node + 0x140) || parent && (!byte(node + 0x0c) || u32(node + 0x48) >= 256)) return;
            const chain = [...ancestors, node];
            const button = u32(node) === BUTTON;
            if (button) {
                const units=u32(node+0x134);
                // The retained named modal uses current typed EButton
                // identities, not a hand-authored list of modal commands.
                // The complete raw ID remains local to the profile.
                let leaf=null;
                // EButton constructor c6410 -> b80f0 -> 58490
                // initializes its owned Sprite ID as 129708 at 5849a.
                // 129518 is the script's temporary lexical descriptor,
                // not the live Sprite ID written by setter 586c0.
                if(state.scene==='front_modal'&&units>0&&units<=128&&native(u32(node+0x12c),0x129708)){
                    try{leaf=descriptor(node+0x12c,true);}catch(_){}
                }
                const path=pathIdentityEnabled&&leaf?attachedButtonPath(chain,leaf):null;
                if(pathIdentityEnabled&&state.scene==='front_modal')
                    modalRows.push({node,chain,leaf,path});
                else{
                    const alias=state.scene==='title'&&[8,9,11].includes(units)
                        ?ALIASES.get(descriptor(node+0x12c)):buttonIdentity(leaf);
                    addOffer(alias,node,chain,leaf,path,leaf);
                }
            }
            const count = u32(node+0xdc), array = u32(node+0xd8);
            if (count > MAX_NODES || count && !bounded(array, count*4)) throw Error();
            if (!count && !button) ++coverage.other_leaves;
            for (let i=0; i<count; ++i) {
                const entry = u32(array+i*4);
                if (!bounded(entry, 8)) throw Error();
                const child = u32(entry+4);
                if (!bounded(child, 4)) throw Error();
                visit(child,node,depth+1,chain);
            }
        }
        visit(q,0,0,[]);
        // A unique eligible leaf is the independently observed cross-engine
        // control identity. Full native ancestry is still required, retained
        // in the local lease, and compared in the actual command receipt.
        // Only genuine repeated leaves need their distinct attached paths.
        const leaves=new Map();
        for(const {leaf} of modalRows)if(leaf)leaves.set(leaf,(leaves.get(leaf)??0)+1);
        for(const {node,chain,leaf,path} of modalRows){
            const plain=leaf&&!leaf.match(/.{4}/g).some(unit=>unit==='5c00'||unit==='2f00');
            const identity=path?(plain&&leaves.get(leaf)===1?leaf:path):null;
            addOffer(buttonIdentity(identity),node,chain,leaf,path,identity);
        }
        const offers=[...found.values()].filter(Boolean).sort((a,b)=>a.name.localeCompare(b.name));
        // Leave one slot for an independently discovered native key.
        if(offers.length>95){coverage.unmapped_buttons+=offers.length-95;offers.length=95;}
        return {offers,coverage};
    }

    let installed = [], lastPoll = null, snapshot = null, generation = 0, attempt = null, retired = false;
    let keyAttempt=null, modalAttempt=null, storyOutputObserverAvailable=false, semanticGlyphEnabled=false;
    let pathIdentityEnabled=false;
    const messages = new Map(), callbacks = new Map(), polls = new Map(), waits = new Map();
    // The actual installer returns its own closed, fixed failure stage. No
    // exception strings, process paths, memory bytes or addresses leave it.
    const HOOK_STAGE = {
        0x5b050:'message', 0x5c040:'mutex',
        0x5c071:'wait_entry', 0x5c077:'wait_return',
        0x5c09f:'wait_other_entry', 0x5c0a5:'wait_other_return',
        0x5b0d8:'post_lock', 0xc6920:'hit',
        0xc6a30:'hover', 0xc6b70:'down', 0xc6c00:'up',
        0x5b580:'produce', 0x5b718:'produce', 0x484a0:'callback', 0x5bcc0:'poll',
        0x5bebb:'pop', 0x48663:'copyback', 0x46c10:'owner_retire', 0xa31a0:'frame_retire',
        0xb62b0:'tree_attach', 0xb6320:'tree_detach',
        0x586c0:'id_change', 0x58740:'enable_change'
    };
    let installStage = 'module';
    const attach = (rva, handler) => {
        installStage=HOOK_STAGE[rva] ?? 'unexpected_site';
        installed.push(Interceptor.attach(ptr(BASE+rva), handler));
    };
    function invalidate() { snapshot = null; ++generation; }
    function pointerAttempt() {
        // The Title action remains the semantic ancestry. An independent
        // current modal pointer lease cannot overwrite that accepted owner.
        return modalAttempt&&!modalAttempt.completed?modalAttempt:
            attempt&&!attempt.completed?attempt:null;
    }
    function refuse() { invalidate(); const a=pointerAttempt()??attempt;if(a)a.failed=true; }
    function activeStoryAdvance(){
        return keyAttempt?.name==='advance'&&!keyAttempt.completed?keyAttempt:null;
    }
    function keyScriptConsumed(a){return a.downNative&&a.predicate&&a.flushed;}
    function keyReceiptClosed(a){return a.down&&a.up&&keyScriptConsumed(a);}
    function storyOutputTarget() {
        const advancing=activeStoryAdvance();
        if(advancing?.waitRetired&&keyScriptConsumed(advancing)&&!advancing.failed) return advancing;
        return attempt?.consumed&&attempt.titleFrameRetired&&!attempt.starterRetired&&
            !attempt.completed&&!attempt.failed ? attempt:null;
    }
    function visibleStoryGlyph(state, first) {
        try {
            const {sprite,total}=state.story, canvas=sprite+0x118;
            if(first>=total||total>4096||!native(u32(canvas),0x12c498)||
                !native(u32(sprite+0x730),0x12c664) || total>u32(sprite+0x73c))return false;
            const visible=node=>bounded(node,0x58)&&native(u32(u32(node)+0x10),0xb4310)&&
                !!byte(node+0xc)&&u32(node+0x48)<256;
            const visited=new Set();
            let node=canvas;
            while(node!==state.q){
                if(visited.size>=16||visited.has(node)||!visible(node))return false;
                visited.add(node);node=u32(node+8);
            }
            if(qOwner(node)!==state.w||!visible(node))return false;
            const glyphs=u32(sprite+0x734);
            if(!bounded(glyphs,total*4))return false;
            // The rendered glyph Sprite is not the input-buffer string.
            // Inspect only its verified live facet/bitmap header, no pixels.
            for(let i=first;i<Math.min(total,first+256);++i){
                const glyph=u32(glyphs+i*4);
                if(!bounded(glyph,0xc0)||!native(u32(glyph),0x12c434)||
                   u32(glyph+8)!==canvas||!visible(glyph))continue;
                const image=u32(glyph+0x14);
                if(bounded(image,0x20)&&i32(image+0x18)>0&&i32(image+0x1c)>0)return true;
            }
            return false;
        }catch(_){return false;}
    }
    function matchingStoryOutput(state,page) {
        const story=state.story;
        return page && page.scope===story.messageGeneration && story.shown &&
            story.total===page.total && story.revealed===page.total &&
            page.units===dialogueInputUnits(story.sprite);
    }
    function fullyRevealedOutput(state,page) {
        return matchingStoryOutput(state,page) && visibleStoryGlyph(state,page.first);
    }
    // A closed ordinary OutputMessage with an empty qualified font
    // producer is positive evidence of a missing glyph projection, never
    // visible text. It can support a *provisional* semantic wait only;
    // the independent live InputFilter still has to offer its real key.
    function matchingEmptyStoryOutput(state,empty) {
        const story=state.story;
        return Boolean(story&&empty&&empty.layout==='empty'&&empty.ctx===state.ctx&&empty.sprite===story.sprite&&
            empty.scope===story.messageGeneration&&empty.first===0&&empty.total===0&&empty.units>0&&
            story.shown&&story.total===0&&story.revealed===0&&dialogueInputUnits(story.sprite)===empty.units);
    }
    function semanticStoryOffer(s,target) {
        return Boolean(s?.proof?.emptyOutput&&target?.emptyOutput===s.proof.emptyOutput&&
            matchingEmptyStoryOutput(s,s.proof.emptyOutput)&&s.offers.some(o=>o.name==='advance'&&o.key));
    }
    function nextStoryFilterScope(a,scope) {
        return Boolean(a?.name==='advance'&&!a.completed&&!a.failed&&a.waitRetired&&keyReceiptClosed(a)&&
            a.successor&&!a.successor.retired&&scope.scene==='story_wait'&&scope.key===a.successor.key&&
            scope.key!==a.scope.key&&scope.storyEpoch===a.nextEpoch);
    }
    function storyUnreadyReason(state,target) {
        const story=state.story;
        // Only fixed distinctions of the already closed native wait.
        // Neither a nonempty input header nor an output call is text,
        // visible glyphs, or an accepted successor.
        if(story.shown&&!story.total) {
            const units=dialogueInputUnits(story.sprite);
            if(units===null)return 'successor_story_empty_latch';
            if(!units)return 'successor_story_empty_input';
            if(target.emptyOutput?.scope===story.messageGeneration&&target.emptyOutput.units===units) {
                if(target.emptyOutput.layout==='empty')return target.emptyOutput.layoutReason?
                    'successor_story_'+target.emptyOutput.layoutReason:'successor_story_empty_font_layout';
                if(target.emptyOutput.layout==='positive')return 'successor_story_empty_after_font_glyphs';
                return 'successor_story_empty_after_output';
            }
            return 'successor_story_empty_input_present';
        }
        if(story.shown&&story.total===story.revealed) {
            if(matchingStoryOutput(state,target.page))return 'successor_story_glyph_visibility_unverified';
            return storyOutputObserverAvailable?'successor_story_ready_unwitnessed':'successor_story_output_observer_unavailable';
        }
        return 'successor_story_unready';
    }
    function discardStoryOutput(target) {
        const page=target.page,empty=target.emptyOutput;
        target.output=null;target.page=null;target.emptyOutput=null;
        if(empty&&lastPoll?.proof?.emptyOutput===empty){lastPoll=null;invalidate();}
        if(page && target.reveal?.page===page) {
            target.reveal.invalid=true;target.reveal.ready=false;
            if(lastPoll?.proof?.page===page){lastPoll=null;invalidate();}
        }
    }
    function noteIdle(state) {
        let proof=null;
        if (state.state.scene!=='title') {
            const advancing=state.story?activeStoryAdvance():null;
            const target=advancing?.waitRetired?advancing:attempt;
            // This is the first *closed* typed idle helper, not merely a
            // candidate on entry. Lease the exact successor Window/frame.
            if (!target.successor)
                target.successor={q:state.q,w:state.w,key:state.key,retired:false,
                    frames:state.story?.frames??[state.modalFrame]};
            if (state.story) {
                // The prompt latch alone is not a new text generation.
                // Require positive same-instance pending -> reveal, or a
                // closed native output proved before the first ready poll.
                const {shown,total,revealed}=state.story, prior=target.reveal;
                if(semanticGlyphEnabled&&!prior&&matchingEmptyStoryOutput(state,target.emptyOutput)) {
                    // Keep this closed owner only inside the adapter until
                    // a later independently closed getter/predicate and
                    // locked view admit an actual ordinary input offer.
                    proof={target,emptyOutput:target.emptyOutput};
                    target.successorProblem=storyUnreadyReason(state,target);
                } else {
                    if (!total || revealed>total || (prior && (prior.invalid || total!==prior.total || revealed<prior.last ||
                        (shown && revealed!==total) || (prior.ready && !shown)))) {
                        if (prior) {prior.invalid=true; prior.ready=false;}
                        lastPoll=null; invalidate();
                        target.successorProblem=!total&&shown?storyUnreadyReason(state,target):'successor_story_unready'; return;
                    }
                    if (!prior && !shown && revealed<total)
                        target.reveal={total,last:revealed,ready:false};
                    else if (!prior && fullyRevealedOutput(state,target.page))
                        target.reveal={total,last:revealed,ready:true,page:target.page};
                    else if (prior) {
                        prior.last=revealed;
                        prior.ready=shown && revealed===total &&
                            (!prior.page || prior.page===target.page&&fullyRevealedOutput(state,prior.page));
                    }
                    if (!target.reveal?.ready) {
                        lastPoll=null; invalidate();
                        target.successorProblem=!prior?storyUnreadyReason(state,target):'successor_story_unready'; return;
                    }
                    if(target.reveal.page)proof={target,page:target.reveal.page};
                }
            }
            if(!proof?.emptyOutput)target.successorProblem=null;
        }
        if (lastPoll && (state.q!==lastPoll.q || state.w!==lastPoll.w ||
            state.ctx!==lastPoll.ctx || state.key!==lastPoll.key ||
            state.starter?.key!==lastPoll.starter?.key)) invalidate();
        lastPoll={...state,proof,time:Date.now()};
        settleFilterIdle(state);
    }
    function retireWindow(w) {
        // The complete Window teardown enters with ECX=W, before releasing
        // Q or clearing W+0x55c. Never retain a poll or a lease across that
        // lifetime, even if an allocator subsequently recycles both pointers.
        const observed = snapshot?.w === w || lastPoll?.w === w;
        if (lastPoll?.w === w) lastPoll = null;
        for(const [n,b] of filterOwners) if(b.w===w) retireFilter(n);
        for(const [n,p] of deferredFilters) if(p.w===w) retireFilter(n);
        for (const [thread,p] of polls)
            if (p.state?.w === w) polls.delete(thread);
        if (attempt?.successor?.w===w) attempt.successor.retired=true;
        if(modalAttempt?.w===w&&!modalAttempt.completed){
            modalAttempt.ownerRetired=true;if(!modalAttempt.consumed)modalAttempt.failed=true;
        }
        const advancing=activeStoryAdvance();
        if(advancing?.w===w)advancing.ownerRetired=true;
        if(advancing?.successor?.w===w)advancing.successor.retired=true;
        if (attempt?.w === w) {
            attempt.ownerRetired=true;
            if (!attempt.consumed && !attempt.completed) refuse();
            else if (observed) invalidate();
        } else if (observed) invalidate();
    }
    function retiringScriptFrame(stack) {
        // a31a0 operates on the actual interpreter stack at ctx+0x10,
        // and decreases the live frame count before disposing the top.
        // An exact accepted Title/modal frame cannot reappear at a reused
        // address after this native lifetime boundary.
        const ctx=stack-0x10;
        if(attempt?.ctx!==ctx&&lastPoll?.ctx!==ctx&&snapshot?.ctx!==ctx&&
            !Array.from(polls.values()).some(p=>p.state?.ctx===ctx))return;
        try {
            const count=u32(ctx+0x64), frames=u32(ctx+0x60);
            if(!count||count>128||!bounded(frames,count*4))return;
            const frame=u32(frames+(count-1)*4);
            filterFrameLeave(ctx,frame);
            const namesFrame=state=>state?.ctx===ctx &&
                ((state.state.scene!=='story_wait'&&Number(state.titleKey.split(':')[1])===frame)||
                 state.starter?.frame===frame||state.modalFrame===frame||state.story?.frames.includes(frame));
            const observed=namesFrame(snapshot)||namesFrame(lastPoll);
            if(namesFrame(lastPoll))lastPoll=null;
            for(const [thread,p] of polls)if(namesFrame(p.state))polls.delete(thread);
            if(attempt?.ctx===ctx&&!attempt.completed) {
                if(!attempt.titleFrameRetired&&Number(attempt.titleKey.split(':')[1])===frame) {
                    attempt.titleFrameRetired=true;
                    if(!attempt.consumed)refuse();else invalidate();
                }
                if(attempt.starter?.frame===frame) {
                    attempt.starterRetired=true;
                    if(!attempt.consumed)refuse();else invalidate();
                }
            }
            if(attempt?.ctx===ctx&&attempt.successor?.frames.includes(frame)) {
                attempt.successor.retired=true;invalidate();
            }
            const modal=modalAttempt;
            if(modal?.ctx===ctx&&!modal.completed){
                if(Number(modal.titleKey.split(':')[1])===frame){
                    attempt.titleFrameRetired=true;modal.failed=true;invalidate();
                }
                if(modal.modalFrame===frame){
                    modal.modalRetired=true;if(!modal.consumed)modal.failed=true;invalidate();
                }
            }
            const advancing=activeStoryAdvance();
            for(const target of [attempt,advancing]){
                if(target?.page?.ctx===ctx&&target.page.frames.includes(frame) ||
                    target?.emptyOutput?.ctx===ctx&&target.emptyOutput.frames.includes(frame) ||
                    target?.output?.ctx===ctx&&target.output.before.frames.includes(frame))
                    discardStoryOutput(target);
            }
            if(advancing?.binding.ctx===ctx&&advancing.successor?.frames.includes(frame)) {
                advancing.successor.retired=true;invalidate();
            }
            if(observed)invalidate();
        } catch (_) {refuse();}
    }
    function current() {
        return !retired && validTime(lastPoll) && validTime(snapshot) &&
            snapshot.key === lastPoll.key && snapshot.q === lastPoll.q &&
            snapshot.w === lastPoll.w && snapshot.ctx === lastPoll.ctx &&
            snapshot.starter?.key===lastPoll.starter?.key ? snapshot : null;
    }
    function bindings(offers) {
        return JSON.stringify(offers.map(o => [o.name,o.node,o.chain,o.path,o.identity,o.x,o.y]));
    }
    function lockedSnapshot(message) {
        if (!validTime(lastPoll) || lastPoll.q !== message.q || lastPoll.w !== qOwner(message.q)) return;
        const proof=lastPoll.proof;
        if(proof) {
            // The retained script objects and emitted glyph must still
            // be live when the fresh owned/locked window view is admitted.
            const {story,ctx,q}=lastPoll;
            let fresh=null;
            try{fresh=dialogueWaitView(ctx,q,story.owner,story.scenario);}catch(_){}
            const live=fresh&&fresh.key===story.key?{...lastPoll,story:{...story,...fresh}}:null;
            if(!live || (proof.emptyOutput?
                proof.target.emptyOutput!==proof.emptyOutput||!matchingEmptyStoryOutput(live,proof.emptyOutput):
                proof.target.page!==proof.page||!fullyRevealedOutput(live,proof.page))){
                lastPoll=null;invalidate();return;
            }
        }
        const {offers,coverage} = tree(message.q,lastPoll.state,lastPoll.starter);
        const keyOffer=filterOffer({...lastPoll,hwnd:message.hwnd});
        if(proof?.emptyOutput&&!keyOffer) {invalidate();return;}
        if (keyOffer) offers.push(keyOffer);
        if(proof?.emptyOutput)proof.target.successorProblem=null;
        const signature = bindings(offers.filter(o=>!o.key)) + JSON.stringify(coverage) +
            JSON.stringify(keyOffer?keyOfferIdentity(keyOffer):[]);
        if (!snapshot || snapshot.key !== lastPoll.key || snapshot.q !== message.q ||
            snapshot.hwnd !== message.hwnd || snapshot.signature !== signature) ++generation;
        snapshot = {...lastPoll, hwnd:message.hwnd, offers, coverage, signature, generation,
                    empty:u32(message.q+0x1a8) === 0, time:Date.now()};
        const a=pointerAttempt();
        if (a && !a.produced && a.generation !== generation) refuse();
    }
    function active(invocation, msg) {
        const m = messages.get(tid(invocation)),a=pointerAttempt();
        return m?.locked && m.msg === msg && a && !a.failed &&
            m.q === a.q && m.hwnd === a.hwnd && m.x===a.x && m.y===a.y ? m : null;
    }

    // Actual native InputFilter is independent of the EButton dispatch.
    // The normal Window wrapper calls its attached filter before Q. No
    // script command insertion, dynamic guest calls or fixed button index.
    const FVT=BASE+0x12b270, NVT=BASE+0x12b248, RVT=BASE+0x129664;
    // Admit ordinary, unmodified numeric physical keys only. Scene
    // identity never specifies which key the original actually binds.
    // The exact live terminal query and independent successor do that.
    const ordinaryVK=vk=>[8,9,13,27,32,45,46].includes(vk)||
        vk>=0x21&&vk<=0x28||vk>=0x30&&vk<=0x39||
        vk>=0x41&&vk<=0x5a||vk>=0x70&&vk<=0x7b;
    const keyToken=vk=>({13:'enter',27:'escape',32:'space'}[vk]??
        'vk_'+vk.toString(16).padStart(2,'0'));
    const MAX_FILTERS=64;
    const filterMaps=new Map(), filterOwners=new Map(), filterReads=new Map(), mapEpochs=new Map(),
        filterLoads=new Map(), filterOuter=new Map(), keyEvents=new Map(), filterEvents=new Map(), flushes=new Map();
    const deferredFilters=new Map();
    let filterIdle=null, filterPending=null, filterEpoch=0, filterAvailable=false, deferredAvailable=false;
    const sameFilter=(a,b)=>a && b && a.f===b.f && a.n===b.n && a.w===b.w && a.q===b.q &&
        a.r===b.r && a.hwnd===b.hwnd && a.ctx===b.ctx && a.epoch===b.epoch;
    function filterClass(n) {
        if (!bounded(n-0x1c,0x564) || u32(n-0x1c)!==FVT || u32(n)!==NVT) throw Error();
        return n-0x1c;
    }
    function filterOpenTarget(f) {
        const n=f+0x1c;
        if (filterClass(n)!==f || !native(u32(f+0x504),0x129c68) || u32(f+0x508)!==1) throw Error();
        const w=u32(f+0x520),mode=u32(f+0x55c);
        if(!bounded(w,0x58c)||u32(w)!==WVT||![1,2].includes(mode))throw Error();
        return {f,n,w,mode};
    }
    function filterReceiver(f,ctx,epoch,attaching=false) {
        const {n,w,mode}=filterOpenTarget(f);
        const q=u32(w+0x55c),r=u32(q+0x170);
        if (qOwner(q)!==w || !bounded(r,0x14) || u32(r)!==RVT ||
            u32(n+4)!==r || u32(r+8)!==n || (!attaching&&!u32(r+4)) ||
            !(mode===1 && !u32(n+8) && !u32(q+0x1b4) ||
              mode===2 && u32(n+8)===q && u32(q+0x1b4)===n)) throw Error();
        return {f,n,w,q,r,hwnd:u32(r+4),ctx,epoch};
    }
    function liveDeferred(p) {
        return deferredFilters.get(p.n)===p&&mapEpochs.get(p.n)===p.mapEpoch&&filterMaps.get(p.n)===p.map;
    }
    function claimDeferredFilter(f,ctx) {
        const n=f+0x1c,p=deferredFilters.get(n),s=lastPoll;
        if(!p?.attached||p.ctx!==ctx||!liveDeferred(p)||!validTime(s)||
            s.ctx!==ctx||s.q!==p.attached.q||s.w!==p.w||u32(p.w+0x588)||
            filterOwners.size>=MAX_FILTERS||filterOpenTarget(f).mode!==p.mode)return null;
        const b=filterReceiver(f,ctx,++filterEpoch);
        if(b.q!==p.attached.q||b.r!==p.attached.r)return null;
        b.deferred=true;deferredFilters.delete(n);filterOwners.set(n,b);
        return b;
    }
    function ownedFilter(binding) {
        if (!sameFilter(filterOwners.get(binding.n),binding) ||
            !sameFilter(filterReceiver(binding.f,binding.ctx,binding.epoch),binding)) throw Error();
        return binding;
    }
    function slot(binding, bank, index) {
        ownedFilter(binding);
        const n=binding.n, count=u32(n+0x30), array=u32(n+0x2c);
        if (!(bank>=0 && bank<count && count<=64 && index>=0 && index<36) || !bounded(array,count*4)) throw Error();
        const cells=u32(array+bank*4);
        if (!bounded(cells,0x90)) throw Error();
        return cells+index*4;
    }
    function numericMapping(n) {
        // Source load finishes while detached. No guest method call or
        // arbitrary string payload read. Only one unique direct empty-key
        // terminal physical mapping is admitted; alias chains stay unknown.
        filterClass(n);
        if (u32(n+4) || u32(n+8) || !native(u32(n+0x14),0x1296d8)) throw Error();
        const array=u32(n+0x18), count=u32(n+0x1c), capacity=u32(n+0x20);
        if (!count || count>256 || count>capacity || !bounded(array,count*4)) throw Error();
        const rows=[];
        for(let i=0;i<count;++i) {
            const row=u32(array+i*4);
            if (!bounded(row,0x20)) throw Error();
            rows.push({row,code:[u32(row),u32(row+4),u32(row+8)]});
        }
        const same=(a,b)=>a.every((value,i)=>value===b[i]);
        const empty=r=>native(u32(r+0xc),0x129708) && u32(r+0x14)===0;
        const mappings=[];
        for(const {row,code} of rows) {
            const [type,device,vk]=code;
            if(type!==0||device!==0||!ordinaryVK(vk)||
                rows.filter(x=>same(x.code,code)).length!==1)continue;
            const output=u32(row+0x1c);
            if(!bounded(output,0x1c)||!empty(row)||!empty(output))continue;
            const dest=[u32(output),u32(output+4),u32(output+8)];
            if(dest[0]!==2||dest[1]>=64||dest[2]>=36||rows.some(x=>same(x.code,dest)))continue;
            mappings.push({vk,key:keyToken(vk),bank:dest[1],index:dest[2]});
        }
        return mappings.length?mappings.sort((a,b)=>a.vk-b.vk):null;
    }
    function retireFilter(n, dropMap=false) {
        filterOwners.delete(n);
        deferredFilters.delete(n);
        if (dropMap) {filterMaps.delete(n);if(mapEpochs.has(n)||mapEpochs.size<MAX_FILTERS)mapEpochs.set(n,++filterEpoch);}
        if(filterPending&&[...filterPending.records.values()].some(i=>i.binding.n===n))filterPending=null;
        if (filterIdle?.binding.n===n) {filterIdle=null;invalidate();}
        // A closed source filter is not proof that the physical release or
        // the logical count were cleared. Only complete existing receipts
        // survive its close; every other case is explicitly unknown.
        if (keyAttempt?.binding.n===n && !keyAttempt.completed &&
            !(keyAttempt.down && keyAttempt.up && keyAttempt.predicate && keyAttempt.flushed)) keyAttempt.failed=true;
    }
    function storyInputScope(binding,s) {
        const st=s.story,ctx=binding.ctx,depth=u32(ctx+0x64),frames=u32(ctx+0x60),used=u32(ctx+0x34);
        const advancing=activeStoryAdvance(),next=advancing?.waitRetired&&advancing.successor?.key===s.key;
        const target=next?advancing:attempt;
        const semantic=s.proof?.emptyOutput&&target?.emptyOutput===s.proof.emptyOutput&&
            matchingEmptyStoryOutput(s,s.proof.emptyOutput);
        if(!st||!attempt||(!attempt.completed&&!semantic)||attempt.starterRetired||target?.successor?.retired||
            (next&&(!semantic||!keyReceiptClosed(advancing)))||
            depth<2||depth>128||!bounded(frames,depth*4)||used>4096)return null;
        const lineage=st.lineage,wait=lineage[lineage.length-1];
        let index=-1;
        for(let i=0;i<depth;++i)if(u32(frames+i*4)===wait.frame) {
            if(index!==-1)return null;index=i;
        }
        if(index<1||!native(u32(wait.frame),0x12cc54)||u32(wait.frame+0x3c)!==wait.boundary||
            used<=wait.boundary+3||typedContinuation(ctx,wait.boundary)!==wait.resume)return null;
        const seen=new Set([wait.frame]);
        let child={...wait,index};
        for(let i=lineage.length-2;i>=0;--i) {
            const earlier=nativeNamedParent(ctx,child.index,child.boundary,seen),expected=lineage[i];
            if(earlier.frame!==expected.frame||earlier.boundary!==expected.boundary||
                typedContinuation(ctx,earlier.boundary)!==expected.resume)return null;
            child=earlier;
        }
        if(child.index!==attempt.starter.index||child.frame!==attempt.starter.frame)return null;
        // A direct wait query may run in actual empty lexical scopes. A
        // different named overlay/helper is not presumed to be Advance.
        let top=wait.frame,boundary=wait.boundary;
        for(let i=index+1;i<depth;++i){
            const frame=namedObject(u32(frames+i*4),0x52cc54,0x40),next=u32(frame+0x3c);
            if(seen.has(frame)||next<boundary||next>used||!native(u32(frame+0x2c),0x129518)||
                u32(frame+0x34)!==0)return null;
            seen.add(frame);top=frame;boundary=next;
        }
        const view=dialogueWaitView(ctx,binding.q,st.owner,st.scenario),a=activeStoryAdvance();
        // The actual query and positive branch belong to the currently
        // ready native wait, not to a guessed key/scene. The real flush
        // after a consumed predicate may legitimately have lowered the
        // prompt latch; the same typed owner still has to be live.
        if(view.key!==st.key||((!a?.predicate||next)&&
            (!view.shown||(!view.total&&!semantic)||view.revealed!==view.total)))return null;
        if(semantic&&!matchingEmptyStoryOutput({...s,story:{...st,...view}},s.proof.emptyOutput)&&
            (!a?.predicate||next))return null;
        return {scene:'story_wait',key:s.key,titleKey:s.titleKey,ctx,top,boundary,frames:[...seen],
            waitFrame:st.waitFrame,starterFrame:st.starterFrame,loopFrame:st.loopFrame,storyEpoch:s.storyEpoch};
    }
    function inputScope(binding) {
        ownedFilter(binding);
        const s=lastPoll;
        if(!validTime(s)||s.ctx!==binding.ctx||s.q!==binding.q||s.w!==binding.w)return null;
        if(s.state.scene==='story_wait')return storyInputScope(binding,s);
        if(s.state.scene!=='front_modal'||!s.modalOwner||
            attempt?.titleFrameRetired||attempt?.successor?.retired)return null;
        const [modal,mb,mr]=s.modalOwner.split(':').map(Number),
              [expectedCtx,title,tb]=s.titleKey.split(':').map(Number);
        const ctx=binding.ctx,depth=u32(ctx+0x64),frames=u32(ctx+0x60),used=u32(ctx+0x34);
        if(expectedCtx!==ctx||depth<2||depth>128||!bounded(frames,depth*4)||used>4096||mb>used)return null;
        let modalIndex=-1;
        for(let i=0;i<depth;++i)if(u32(frames+i*4)===modal) {
            if(modalIndex!==-1)return null;modalIndex=i;
        }
        if(modalIndex<1||modal!==s.modalFrame||!native(u32(modal),0x12cc54)||
            u32(modal+0x3c)!==mb||typedContinuation(ctx,mb)!==mr||
            wideCompare(modal+0x2c,s.state.modal_kind==='config'?'ConfigWindow::run':'LoadSaveWindow::run'))return null;
        const seen=new Set([modal]),parent=nativeNamedParent(ctx,modalIndex,mb,seen);
        if(parent.frame!==title||parent.boundary!==tb||wideCompare(title+0x2c,'Title')||
            typedContinuation(ctx,tb)!==TITLE_RETURN_TO_STARTING)return null;
        // Unlike the logical port stack, actual native anonymous blocks
        // can appear in the active getter/conditional's current frame
        // chain. Validate their depths, never read them as return values.
        let top=modal,boundary=mb;
        for(let i=modalIndex+1;i<depth;++i) {
            const frame=namedObject(u32(frames+i*4),BASE+0x12cc54,0x40),next=u32(frame+0x3c);
            if(seen.has(frame)||next<boundary||next>used||!native(u32(frame+0x2c),0x129518))return null;
            if(u32(frame+0x34)>0) {
                if(next<=boundary)return null;
                typedContinuation(ctx,next);
            }
            seen.add(frame);top=frame;boundary=next;
        }
        return {scene:s.state.scene,key:s.key,titleKey:s.titleKey,modalFrame:modal,titleFrame:title,ctx,top,boundary,frames:[...seen]};
    }
    function filterFrameLeave(ctx,frame) {
        // A read is leased to its exact actual current frame through the
        // immediate conditional; any real Leave (including empty scope)
        // invalidates a not-yet-closed predicate or callback.
        for(const [thread,q] of filterReads)if(q.b.ctx===ctx&&q.scope.frames.includes(frame))filterReads.delete(thread);
        for(const [thread,q] of filterOuter)if(q.b.ctx===ctx&&q.scope.frames.includes(frame))filterOuter.delete(thread);
        for(const [thread,f] of flushes)if(f.a.binding.ctx===ctx&&f.scope.frames.includes(frame))flushes.delete(thread);
        const i=filterIdle,a=keyAttempt;
        const retired=i=>i.binding.ctx===ctx&&[i.scope.titleFrame,i.scope.modalFrame,i.scope.waitFrame,i.scope.starterFrame,i.scope.loopFrame].includes(frame);
        if(filterPending&&[...filterPending.records.values()].some(retired))filterPending=null;
        if(i&&retired(i)) {
            filterIdle=null;invalidate();
        }
        if(a?.binding.ctx===ctx&&!a.completed) {
            if(a.name==='advance') {
                if(frame===a.scope.starterFrame||frame===a.scope.loopFrame)a.failed=true;
                if(frame===a.scope.waitFrame&&!a.waitRetired) {
                    if(keyScriptConsumed(a))a.waitRetired=true;else a.failed=true;
                    filterIdle=null;invalidate();
                }
            } else {
                if(frame===a.scope.titleFrame)a.failed=true;
                if(frame===a.scope.modalFrame) {
                    if(keyScriptConsumed(a))a.modalRetired=true;else a.failed=true;
                    invalidate();
                }
            }
        }
    }
    const GET_PUSHED='4700650074004a006f00790042007500740074006f006e00500075007300680065006400';
    const FLUSH_PUSHED='46006c007500730068004a006f00790042007500740074006f006e00500075007300680065006400';
    function methodCall(ctx,name) {
        const image=scriptImage(ctx), resume=contextPc(ctx), units=name.length/4;
        const prefix='0802', length=(units.toString(16).padStart(2,'0'))+'000000';
        return [2,3].some(argc=>resume>=10+units*2 &&
            matches(image+resume-10-units*2,prefix+argc.toString(16).padStart(2,'0')+'000000'+length+name)) ? resume : null;
    }
    function typedIntAt(ctx,used,index) {
        const n=u32(ctx+0x34), values=u32(ctx+0x30);
        if(n!==used||index<0||index>=n||n>4096||!bounded(values,n*4))throw Error();
        const value=u32(values+index*4);
        if(!native(u32(value),0x129da0)||u32(value+4)!==4)throw Error();
        return {value,integer:u32(value+0x1c)};
    }
    function stackInt(ctx,expected,used,index) {
        const {value,integer}=typedIntAt(ctx,used,index);
        if(integer!==expected)throw Error();
        return value;
    }
    const topInt=(ctx,expected,used)=>stackInt(ctx,expected,used,used-1);
    function sameReadScope(q) {
        const scope=inputScope(q.b);
        return Boolean(scope&&scope.key===q.scope.key&&scope.top===q.scope.top&&scope.boundary===q.scope.boundary);
    }
    const predicateKind=q=>q.test?'greater_zero':'direct';
    function filterIdleIdentity(i) {
        return JSON.stringify([i.scope.key,i.binding.n,i.binding.epoch,
            i.mapping.bank,i.mapping.index,i.mapping.vk,i.resume,i.predicateKind]);
    }
    function recordFilterIdle(q) {
        // Only a closed zero getter and its exact direct or >0 predicate
        // contribute one logical navigation candidate. A later closed
        // same-scope Window poll settles the complete observed interval.
        const i={binding:q.b,mapping:q.mapping,scope:q.scope,resume:q.resume,predicateKind:predicateKind(q),time:Date.now()};
        if(!filterPending||!validTime(filterPending)||filterPending.key!==i.scope.key)
            filterPending={key:i.scope.key,records:new Map(),time:i.time};
        const identity=filterIdleIdentity(i);
        if(filterPending.records.size<2||filterPending.records.has(identity))filterPending.records.set(identity,i);
        filterPending.time=i.time;
        // Other queried slots, receivers or consuming branches are
        // deliberately ambiguous. Never publish a heuristic last getter.
        if(filterIdle&&(filterIdleIdentity(filterIdle)!==identity||filterPending.records.size>1)){
            filterIdle=null;invalidate();
        }
    }
    function settleFilterIdle(s) {
        if(filterPending){
            const pending=filterPending;filterPending=null;
            if(pending.key===s.key&&validTime(pending))
                filterIdle=pending.records.size===1?[...pending.records.values()][0]:null;
        }
        if(filterIdle?.scope.key!==s.key)filterIdle=null;
    }
    function filterOffer(s) {
        try {
            const i=filterIdle;
            if (!filterAvailable || !validTime(i) || i.scope.key!==s.key || i.binding.hwnd!==s.hwnd ||
                s.state.scene!==i.scope.scene ||
                !sameFilter(filterOwners.get(i.binding.n),i.binding) ||
                u32(slot(i.binding,i.mapping.bank,i.mapping.index))!==0) return null;
            return {name:s.state.scene==='front_modal'?'cancel_request':'advance',key:i.mapping.key,
                binding:i.binding,mapping:i.mapping,scope:i.scope,resume:i.resume,predicateKind:i.predicateKind};
        } catch (_) {return null;}
    }
    function keyOfferIdentity(o) {return [o.name,o.key,o.binding.n,o.binding.epoch,o.mapping.bank,o.mapping.index,o.scope.key,o.resume,o.predicateKind];}
    function installInputFilter() {
        // Optional capability: a refused native filter hook never turns an
        // unknown keyboard action into a pass or disables valid EButtons.
        const hooks=[];
        const listen=(rva,h)=>hooks.push(Interceptor.attach(ptr(BASE+rva),h));
        const outer=inv=>filterOuter.get(tid(inv));
        const failKey=()=>{if(keyAttempt && !keyAttempt.completed) keyAttempt.failed=true;};
        try {
            if (!native(u32(RVT+0x10),0x42c0) || !native(u32(NVT+0x10),0x4c90) ||
                !native(u32(BASE+0x129eb0+7*4),0x1c5d0)) throw Error();
            listen(0x5fc0,{
                onEnter() {try {
                    const n=reg(this,'ecx');filterClass(n);
                    const pending=filterLoads.get(n);retireFilter(n,true);
                    if(pending){pending.invalid=true;return;}
                    if(filterLoads.size>=MAX_FILTERS||!mapEpochs.has(n))return;
                    this.load={n,epoch:mapEpochs.get(n),thread:tid(this),invalid:false};
                    filterLoads.set(n,this.load);
                } catch (_) {}},
                onLeave(result) {try {
                    const l=this.load;
                    if(!l||filterLoads.get(l.n)!==l)return;filterLoads.delete(l.n);
                    if(l.invalid||result.toInt32()!==0||mapEpochs.get(l.n)!==l.epoch||
                        filterMaps.size>=MAX_FILTERS)return;
                    const map=numericMapping(l.n);if(map)filterMaps.set(l.n,map);
                } catch (_) {}}
            });
            // Native map mutation/reset invalidates before change; no
            // unsupported concurrent map read or presumed alias remapping.
            for(const rva of [0x6f10,0x7110,0x6850]) listen(rva,function(){
                try {const n=reg(this,'ecx');filterClass(n);
                    const pending=filterLoads.get(n);
                    // A real detached reload may invoke its own synchronous
                    // mutation helpers. Its final successful return, not the
                    // intermediate rows, is the admissible complete map.
                    if(pending&&pending.thread===tid(this))return;
                    if(pending)pending.invalid=true;
                    retireFilter(n,true);
                } catch (_) {}
            });
            listen(0x4fd30,function(){try{
                const n=reg(this,'ecx')+0x1c;filterClass(n);retireFilter(n,true);
                const pending=filterLoads.get(n);if(pending)pending.invalid=true;
                mapEpochs.delete(n);
            }catch(_){}});
            listen(0x509e0,{
                onEnter(args){try{this.f=reg(this,'ecx');filterClass(this.f+0x1c);this.ctx=args[0].toUInt32();retireFilter(this.f+0x1c);}catch(_){this.f=null;}},
                onLeave(result){try {
                    if(this.f===null||result.toInt32()!==0||filterOwners.size>=MAX_FILTERS)return;
                    const t=filterOpenTarget(this.f),map=filterMaps.get(t.n),mapEpoch=mapEpochs.get(t.n);
                    if(!map)return;
                    if(deferredAvailable&&!u32(t.w+0x55c)&&u32(t.w+0x588)===t.f&&
                        !u32(t.n+4)&&!u32(t.n+8)&&Number.isInteger(mapEpoch)&&
                        bounded(this.ctx,0xc0)&&deferredFilters.size<MAX_FILTERS){
                        // Open can succeed before the Window creates Q.
                        // This is not yet a working input receiver.
                        deferredFilters.set(t.n,{...t,ctx:this.ctx,map,mapEpoch,attached:null});return;
                    }
                    const b=filterReceiver(this.f,this.ctx,++filterEpoch);filterOwners.set(b.n,b);
                } catch (_) {}}
            });
            listen(0x50b20,function(){try{const n=reg(this,'ecx')+0x1c;filterClass(n);retireFilter(n);}catch(_){}});
            listen(0x42c0,{
                onEnter(args) {
                    const a=keyAttempt;
                    if(!a || a.failed || a.completed || !a.permitted) return;
                    try {
                        const b=ownedFilter(a.binding), msg=args[0].toUInt32(), vk=args[1].toUInt32();
                        if(reg(this,'ecx')!==b.r || ![0x100,0x101,0x104,0x105].includes(msg)) return;
                        if(![0x100,0x101].includes(msg)||vk!==a.mapping.vk)throw Error();
                        this.key={a,b,msg,translated:false,closed:false};keyEvents.set(tid(this),this.key);
                    } catch (_) {failKey();}
                },
                onLeave(){const k=this.key;
                    if(!k || keyEvents.get(tid(this))!==k) return;
                    keyEvents.delete(tid(this));
                    if(!k.translated || !k.closed || k.a!==keyAttempt || k.a.failed) {failKey();return;}
                    if(k.msg===0x100) k.a.down=true;else k.a.up=true;
                }
            });
            listen(0x4c90,{
                onEnter(args){const k=keyEvents.get(tid(this));if(!k)return;
                    try {const event=args[0].toUInt32();
                        if(reg(this,'ecx')!==k.b.n || u32(event)!==k.b.hwnd ||
                            u32(event+4)!==k.msg || u32(event+8)!==k.a.mapping.vk) throw Error();
                        this.k=k;filterEvents.set(tid(this),k);
                    }catch(_){failKey();}},
                onLeave(){if(this.k && filterEvents.get(tid(this))===this.k){filterEvents.delete(tid(this));this.k.closed=true;}}
            });
            listen(0x5710,{
                onEnter(args){const k=filterEvents.get(tid(this));if(!k)return;
                    try {const input=args[0].toUInt32(), isDown=(args[1].toUInt32()&255)!==0;
                        if(!native(this.returnAddress.toUInt32(),0x4ebb) || k.translated ||
                            reg(this,'ecx')!==k.b.n || isDown!==(k.msg===0x100) ||
                            u32(input)!==0 || u32(input+4)!==0 || u32(input+8)!==k.a.mapping.vk) throw Error();
                        this.k=k;this.cell=slot(k.b,k.a.mapping.bank,k.a.mapping.index);
                        this.before=u32(this.cell);
                        if(isDown ? this.before!==0 || k.a.down : !(this.before>>>31) || !k.a.down) throw Error();
                    } catch (_) {failKey();}},
                onLeave(result){const k=this.k;if(!k || k.a.failed)return;
                    try {const after=u32(this.cell), expected=k.msg===0x100?0x80000001:(this.before&0x7fffffff);
                        if(!(result.toUInt32()&255) || after!==expected || slot(k.b,k.a.mapping.bank,k.a.mapping.index)!==this.cell) throw Error();
                        k.translated=true;if(k.msg===0x100) k.a.downNative=true;
                    }catch(_){failKey();}}
            });
            listen(0x51310,{
                onEnter(args){try {const f=reg(this,'ecx'),ctx=args[0].toUInt32(),
                    b=filterOwners.get(f+0x1c)??claimDeferredFilter(f,ctx);
                    if(!b || b.ctx!==ctx)return;const scope=inputScope(b), resume=methodCall(ctx,GET_PUSHED);
                    if(!scope||resume===null)return;
                    const mappings=filterMaps.get(b.n);
                    if(!mappings?.length)return;
                    this.query={b,scope,resume,used:u32(ctx+0x34),mappings,mapping:null,count:null};
                    filterOuter.set(tid(this),this.query);
                }catch(_){}},
                onLeave(result){const q=this.query;if(!q || outer(this)!==q)return;filterOuter.delete(tid(this));
                    try {if(result.toInt32()!==0 || q.count===null || !q.mapping) return;
                        const scope=inputScope(q.b);if(!scope||scope.key!==q.scope.key||scope.top!==q.scope.top||scope.boundary!==q.scope.boundary||contextPc(q.b.ctx)!==q.resume)return;
                        q.value=topInt(q.b.ctx,q.count,q.used+1);q.time=Date.now();filterReads.set(tid(this),q);
                    }catch(_){}}
            });
            listen(0x7950,{
                onEnter(args){const q=outer(this);if(!q)return;
                    try {
                        if(!native(this.returnAddress.toUInt32(),0x5136e)||reg(this,'ecx')!==q.b.n)return;
                        const index=args[0].toUInt32(),bank=args[1].toUInt32(),a=keyAttempt;
                        const mapping=q.mappings.find(m=>m.index===index&&m.bank===bank&&
                            (!a||a.completed||a.mapping.vk===m.vk||nextStoryFilterScope(a,q.scope)));
                        if(!mapping||q.mapping)return;
                        q.mapping=mapping;this.q=q;this.cell=slot(q.b,bank,index);
                    }catch(_){}},
                onLeave(result){try {if(this.q&&outer(this)===this.q){const state=u32(this.cell),count=state&0x7fffffff;
                    if(result.toUInt32()===count&&(count===1||state===0))this.q.count=count;}}catch(_){}}
            });
            listen(0x1c5d0,{
                onEnter(){const q=filterReads.get(tid(this));if(!q)return;filterReads.delete(tid(this));
                    try {const ctx=q.b.ctx,pc=contextPc(ctx),image=scriptImage(ctx),
                        test=q.test??{resume:q.resume,value:q.value,count:q.count};
                        if(!validTime(q)||reg(this,'ecx')!==ctx||!sameReadScope(q)||
                            q.comparePhase&&q.comparePhase!=='compared'||
                            pc!==test.resume+1||topInt(ctx,test.count,q.used+1)!==test.value||byte(image+test.resume)!==7) return;
                        const flag=byte(image+pc),rel=ptr(image+pc+1).readS32(),next=pc+5;
                        if(![0,1].includes(flag)||!csxOffset(next+rel))return;
                        this.branch={q,next:(test.count!==0)===(flag!==0)?next+rel:next};
                    }catch(_){}},
                onLeave(result){try {const x=this.branch;if(!x)return;const {q,next}=x,ctx=q.b.ctx,scope=inputScope(q.b);
                    if(result.toInt32()!==0||contextPc(ctx)!==next||u32(ctx+0x34)!==q.used||!scope||scope.key!==q.scope.key||scope.top!==q.scope.top||scope.boundary!==q.scope.boundary)return;
                    if(q.count===0&&(!keyAttempt||keyAttempt.completed||nextStoryFilterScope(keyAttempt,q.scope)))recordFilterIdle(q);
                    const a=keyAttempt;
                    if(q.count===1&&a&&!a.completed&&!a.failed&&a.downNative&&!a.predicate&&sameFilter(a.binding,q.b)&&
                        a.mapping.vk===q.mapping.vk&&a.scope.key===q.scope.key&&a.resume===q.resume&&
                        a.predicateKind===predicateKind(q))a.predicate=true;
                }catch(_){}}
            });
            listen(0x513c0,{
                onEnter(args){const a=keyAttempt;
                    try {
                        if(!a||a.failed||!a.predicate||a.flushed||reg(this,'ecx')!==a.binding.f||args[0].toUInt32()!==a.binding.ctx)return;
                        const scope=inputScope(a.binding),resume=methodCall(a.binding.ctx,FLUSH_PUSHED);
                        if(!scope||scope.key!==a.scope.key||resume===null)return;
                        this.flush={a,scope,resume,used:u32(a.binding.ctx+0x34),closed:false};flushes.set(tid(this),this.flush);
                    }catch(_){}},
                onLeave(result){const f=this.flush;if(!f||flushes.get(tid(this))!==f)return;flushes.delete(tid(this));
                    try {
                        if(result.toInt32()===0&&f.closed&&f.a===keyAttempt&&!f.a.failed) {
                            const scope=inputScope(f.a.binding);
                            if(!scope||scope.key!==f.scope.key||scope.top!==f.scope.top||scope.boundary!==f.scope.boundary||
                                contextPc(f.a.binding.ctx)!==f.resume)throw Error();
                            topInt(f.a.binding.ctx,1,f.used+1);f.a.flushed=true;
                        }
                    }catch(_){failKey();}}
            });
            listen(0x7990,{
                onEnter(args){const f=flushes.get(tid(this));if(!f)return;const a=f.a;
                    try {const index=args[1].toUInt32();if(!native(this.returnAddress.toUInt32(),0x5141f)||reg(this,'ecx')!==a.binding.n||
                        args[0].toUInt32()!==a.mapping.bank||(index!==a.mapping.index&&index<36))return;
                        this.f=f;this.cell=slot(a.binding,a.mapping.bank,a.mapping.index);this.before=u32(this.cell);
                        if((this.before&0x7fffffff)!==1)throw Error();
                    }catch(_){failKey();}},
                onLeave(result){try {if(this.f&&this.f.a===keyAttempt&&!keyAttempt.failed&&result.toInt32()===1&&
                    u32(this.cell)===(this.before&0x80000000)>>>0)this.f.closed=true;}catch(_){failKey();}}
            });
            Interceptor.flush();installed.push(...hooks);filterAvailable=true;
        } catch (_) {let clean=true;for(const h of hooks)try{h.detach();}catch(_){clean=false;}
            filterAvailable=false;if(!clean)throw Error();}
    }
    function installFilterPositiveComparison() {
        // An authored press count is often tested as > 0 rather than
        // consumed directly as a Boolean. Use the verified native opcode
        // dispatcher, not a guessed handler RVA or a game callsite.
        const hooks=[];
        const handler=opcode=>{
            const mod=Process.mainModule,address=u32(BASE+0x129eb0+opcode*4);
            const range=Process.findRangeByAddress(ptr(address));
            if(!range||range.protection!=='r-x'||address<BASE||address>=BASE+mod.size||
                address<range.base.toUInt32()||address>=range.base.toUInt32()+range.size)throw Error();
            return address;
        };
        const drop=(inv,q)=>{if(filterReads.get(tid(inv))===q)filterReads.delete(tid(inv));};
        try {
            if(!filterAvailable||!native(u32(BASE+0x129eb0+4*4),0x1bf40)||
                !native(u32(BASE+0x129eb0+7*4),0x1c5d0))return;
            const load=handler(2),compare=handler(14);
            if(load===compare||native(load,0x1c5d0)||native(compare,0x1c5d0))return;
            const current=(inv,opcode,address,phase)=>{
                const q=filterReads.get(tid(inv));if(!q)return null;
                try {
                    if(q.comparePhase!==phase||!validTime(q)||reg(inv,'ecx')!==q.b.ctx||
                        handler(opcode)!==address||!sameReadScope(q)||!csxOffset(q.resume+9))throw Error();
                    return q;
                }catch(_){drop(inv,q);return null;}
            };
            const closed=(inv,phase,result)=>{
                const q=inv.comparison;
                return q&&filterReads.get(tid(inv))===q&&q.comparePhase===phase&&
                    validTime(q)&&result.toInt32()===0&&sameReadScope(q)?q:null;
            };
            // The ordinary immediate Int-zero load is a separate closed
            // native callback. Never accept a later arbitrary stack zero.
            hooks.push(Interceptor.attach(ptr(load),{
                onEnter(){const q=current(this,2,load,undefined);if(!q)return;
                    try {const ctx=q.b.ctx,image=scriptImage(ctx);
                        if(contextPc(ctx)!==q.resume+1||!matches(image+q.resume,'02000400000000')||
                            topInt(ctx,q.count,q.used+1)!==q.value)throw Error();
                        q.comparePhase='loading';this.comparison=q;
                    }catch(_){drop(this,q);}},
                onLeave(result){const seen=this.comparison;if(!seen)return;
                    try {const q=closed(this,'loading',result),ctx=seen.b.ctx;
                        if(!q||contextPc(ctx)!==q.resume+7||stackInt(ctx,q.count,q.used+2,q.used)!==q.value)throw Error();
                        q.zero=topInt(ctx,0,q.used+2);if(q.zero===q.value)throw Error();
                        q.comparePhase='loaded';
                    }catch(_){drop(this,seen);}}
            }));
            hooks.push(Interceptor.attach(ptr(compare),{
                onEnter(){const q=current(this,14,compare,'loaded');if(!q)return;
                    try {const ctx=q.b.ctx,image=scriptImage(ctx);
                        if(contextPc(ctx)!==q.resume+8||!matches(image+q.resume+7,'0e04')||
                            stackInt(ctx,q.count,q.used+2,q.used)!==q.value||topInt(ctx,0,q.used+2)!==q.zero)throw Error();
                        q.comparePhase='comparing';this.comparison=q;
                    }catch(_){drop(this,q);}},
                onLeave(result){const seen=this.comparison;if(!seen)return;
                    try {const q=closed(this,'comparing',result),ctx=seen.b.ctx;
                        if(!q||contextPc(ctx)!==q.resume+9)throw Error();
                        const {value,integer:count}=typedIntAt(ctx,q.used+1,q.used);
                        // The verified native Int truth primitive accepts
                        // nonzero, not a presumed port Boolean bit pattern.
                        if((count!==0)!==(q.count===1))throw Error();
                        q.test={resume:q.resume+9,value,count};q.comparePhase='compared';
                    }catch(_){drop(this,seen);}}
            }));
            Interceptor.flush();installed.push(...hooks);
        }catch(_){let clean=true;for(const hook of hooks)try{hook.detach();}catch(_){clean=false;}
            if(!clean)throw Error();}
    }
    function installDeferredFilter() {
        // The same typed F may be parked in W+0x588 by a normal
        // successful OpenFilter, then attached by native Window creation.
        // Keep this optional branch independent of the immediate Open.
        const paths=[
            [1,0x5be0,'568b742408578bf9',[[0x46a20,'e8bbf1fbff'],[0x46bcf,'e80cf0fbff']]],
            [2,0x5c30,'538b5c24085657',[[0x46a31,'e8faf1fbff'],[0x46bef,'e83cf0fbff']]]
        ];
        const hooks=[];
        try{
            if(!filterAvailable||!native(u32(NVT+0x18),0x5a20)||!matches(BASE+0x5a20,'8b515833c0')||
                !matches(BASE+0x5ca0,'538bd95533ed')||
                !paths.every(([,rva,head,sites])=>matches(BASE+rva,head)&&sites.every(([where,call])=>matches(BASE+where,call))))return;
            const listen=(rva,h)=>hooks.push(Interceptor.attach(ptr(BASE+rva),h));
            for(const [mode,rva,,sites] of paths)listen(rva,{
                onEnter(args){try{
                    const n=reg(this,'ecx'),p=deferredFilters.get(n);
                    if(!p||p.attached||p.mode!==mode||!liveDeferred(p)||
                        !sites.some(([where])=>native(this.returnAddress.toUInt32(),where+5))||
                        u32(p.w+0x588)!==p.f||u32(n+4)||u32(n+8))return;
                    const t=filterOpenTarget(p.f),q=u32(t.w+0x55c),r=u32(q+0x170),bound=args[0].toUInt32();
                    if(t.w!==p.w||t.mode!==mode||qOwner(q)!==p.w||!bounded(r,0x14)||u32(r)!==RVT||
                        (mode===1?(bound!==r||u32(p.w+0x558)!==r):bound!==q))return;
                    this.deferred={p,q,r};
                }catch(_){}},
                onLeave(result){try{
                    const a=this.deferred;
                    if(!a||result.toInt32()!==0||!liveDeferred(a.p)||u32(a.p.w+0x588)!==a.p.f||
                        filterOpenTarget(a.p.f).mode!==mode)return;
                    const b=filterReceiver(a.p.f,a.p.ctx,0,true);
                    if(b.q===a.q&&b.r===a.r)a.p.attached={q:a.q,r:a.r};
                }catch(_){}}
            });
            // Either ordinary lower detach invalidates a queued/attached
            // receipt, even if the same addresses appear again.
            for(const rva of [0x5a20,0x5ca0])listen(rva,function(){
                const n=reg(this,'ecx');
                if(deferredFilters.has(n)||filterOwners.get(n)?.deferred)retireFilter(n);
            });
            Interceptor.flush();installed.push(...hooks);deferredAvailable=true;
        }catch(_){
            let clean=true;for(const hook of hooks)try{hook.detach();}catch(_){clean=false;}
            if(!clean)throw Error();
        }
    }
    function installStoryOutput() {
        const vt=BASE+0x12c5a8, hooks=[];
        try {
            if(!native(u32(vt+0xb0),0x7f560)||!native(u32(vt+0xb8),0x80fb0)||!native(u32(vt),0x83440)||
               !matches(BASE+0x7f560,'6aff6839075000')||!matches(BASE+0x80fb0,'83ec105355')||
               !matches(BASE+0x83440,'568bf1e8f8b9ffff')||!matches(BASE+0x8273b,'ff92b0000000'))return;
            const listen=(rva,callback)=>hooks.push(Interceptor.attach(ptr(BASE+rva),callback));
            listen(0x7f560,{
                onEnter(){
                    const target=storyOutputTarget();
                    if(!target||this.returnAddress.toUInt32()!==BASE+0x82741)return;
                    try{
                        const ctx=reg(this,'edi'),sprite=reg(this,'ecx');
                        if(ctx!==attempt.ctx)return;
                        const before=storyOutputOwner(ctx,attempt.starter,sprite);
                        if(!before)return;
                        discardStoryOutput(target);
                        if(before.shown)return;
                        const units=dialogueInputUnits(sprite);
                        if(units===null)return;
                        target.output=this.submission={target,ctx,sprite,before,units,thread:tid(this)};
                    }catch(_){}
                },
                onLeave(){
                    const a=this.submission;
                    if(!a||a.target!==storyOutputTarget()||a.target.output!==a)return;
                    a.target.output=null;
                    try{
                        const after=storyOutputOwner(a.ctx,attempt.starter,a.sprite),units=dialogueInputUnits(a.sprite);
                        if(!after||after.shown||after.messageGeneration!==a.before.messageGeneration||
                           units===null||units<=a.units)return;
                        const page={scope:after.messageGeneration,ctx:a.ctx,sprite:a.sprite,
                            frames:after.frames,first:a.before.total,total:after.total,units};
                        if(!a.before.total&&!after.total){
                            // The actual closed OutputMessage appended input
                            // yet left the vector empty. Not a display proof.
                            a.target.emptyOutput={...page,layout:!a.layoutPending&&!a.layoutInvalid?a.layout:null,
                                layoutReason:!a.layoutPending&&!a.layoutInvalid?a.layoutReason:null};return;
                        }
                        if(after.total<=a.before.total||after.total>4096||after.revealed>after.total)return;
                        // Closed actual submission, not merely the script
                        // calling OutputMessage or its text string growing.
                        a.target.page=page;
                    }catch(_){}
                }
            });
            for(const rva of [0x80fb0,0x83440])listen(rva,function(){
                const sprite=reg(this,'ecx');
                for(const target of [attempt,activeStoryAdvance()]){
                    if(target?.page?.sprite===sprite||target?.emptyOutput?.sprite===sprite||
                        target?.output?.sprite===sprite)discardStoryOutput(target);
                }
            });
            Interceptor.flush();installed.push(...hooks);storyOutputObserverAvailable=true;
        }catch(_){
            let clean=true;for(const hook of hooks)try{hook.detach();}catch(_){clean=false;}
            if(!clean)throw Error();
        }
    }
    function installStoryFontProducer() {
        // One actual embedded font-layout receiver, called from the
        // normal MessageSprite producer within the witnessed OutputMessage.
        const rendererVT=BASE+0x12d100,vectorVT=BASE+0x12d0e8;
        let hook, stagesAvailable=false;
        const fontStageReason=(p,consumed,count)=>{
            const s=p.stages;
            if(!s||s.invalid||!s.done||s.select===null||s.metrics===null||s.units===null||
                s.queryCount!==s.units||consumed<0||consumed>s.units||
                s.grayPending||s.appendPending||s.geometry!==null||s.appends!==count||count)return null;
            // These are conservative observed native distinctions, not a
            // substitute for glyph output or a claim about missing fonts.
            if(!s.units&&!consumed&&!s.rows&&!s.images&&!s.blocked)return 'font_input_empty';
            if(s.blocked&&!s.rows&&!s.images&&!consumed)return 'font_geometry_limit';
            if(!s.dc)return 'font_gdi_dc_unavailable';
            if(!s.font||!s.select)return 'font_gdi_select_failed';
            if(!s.metrics)return 'font_gdi_metrics_failed';
            if(s.images&&!s.imageOK)return 'font_bitmap_gdi_error';
            if(s.images===s.imageOK&&s.imageOK&&!s.appends)return 'font_bitmap_not_inserted';
            if(s.units&&!s.positiveQueries&&!s.images&&consumed===s.units)return 'font_query_nonpositive';
            return null;
        };
        try {
            if(!storyOutputObserverAvailable||!native(u32(rendererVT+0x10),0xb21f0)||
                !matches(BASE+0xb21f0,'558bec6aff686d345000')||!matches(BASE+0x8025d,'ff5210'))return;
            const vectorView=renderer=>{
                if(!bounded(renderer,0x10)||u32(renderer)!==rendererVT)throw Error();
                const v=u32(renderer+0xc);
                if(!bounded(v,0x14)||u32(v)!==vectorVT)throw Error();
                const count=u32(v+8),capacity=u32(v+0xc);
                if(count>4096||count>capacity||capacity>65536||
                    (capacity&&!bounded(u32(v+4),capacity*4)))throw Error();
                return {v,count};
            };
            hook=Interceptor.attach(ptr(BASE+0xb21f0),{
                onEnter(){
                    let a;
                    try{
                        a=storyOutputTarget()?.output;
                        if(!a||a.thread!==tid(this)||!native(this.returnAddress.toUInt32(),0x80260)||
                            reg(this,'ecx')!==a.sprite+0x6d0)return;
                        if(a.layoutPending||a.layoutInvalid){a.layoutInvalid=true;return;}
                        const renderer=reg(this,'ecx'),before=vectorView(renderer);
                        if(before.count)throw Error(); // no old temporary entries
                        a.layoutPending=this.layout={a,renderer,vector:before.v};
                        if(stagesAvailable)this.layout.stages={frame:null,select:null,metrics:null,units:null,
                            queryCount:0,positiveQueries:0,geometry:null,rows:0,blocked:false,
                            grayPending:false,images:0,imageOK:0,appends:0,appendPending:null,done:false};
                    }catch(_){if(a)a.layoutInvalid=true;}
                },
                onLeave(result){
                    const p=this.layout;
                    if(!p||p.a!==storyOutputTarget()?.output||p.a.layoutPending!==p)return;
                    const a=p.a;a.layoutPending=null;
                    if(a.layoutInvalid)return;
                    try{
                        const after=vectorView(p.renderer);
                        if(after.v!==p.vector)throw Error();
                        // Temporary vector entries are consumed by the later
                        // MessageSprite copy/conversion. No glyph is read.
                        a.layout=after.count>0||a.layout==='positive'?'positive':'empty';
                        const reason=fontStageReason(p,result.toInt32(),after.count);
                        a.layoutReason=a.layoutReasonSeen?(a.layoutReason===reason?reason:null):reason;
                        a.layoutReasonSeen=true;
                    }catch(_){a.layoutInvalid=true;}
                }
            });
            Interceptor.flush();installed.push(hook);
            // Optional, exact call-return/geometry evidence for this same
            // producer; losing it must not veto the qualified layout result.
            const more=[];
            try{
                const sites=[
                    [0xb234c,'8b4e04898548ffffff'],[0xb2366,'85c074098b9578feff'],
                    [0xb2387,'8b45e08d0cc5000000'],[0xb2413,'3b45cc7e038945cc8b'],
                    [0xb24c8,'8a464c84c075108b56'],[0xb24ed,'8b55ec84c08b462c89'],
                    [0xb2810,'83f8ff0f8423010000'],[0xb295d,'83f8ff0f84a1010000'],
                    [0xb2bf7,'8b55c433ff575257e8']
                ];
                const calls=[[0xb2346,'ff15a0905200'],[0xb2360,'ff1584905200'],
                    [0xb280d,'ff5650'],[0xb295a,'ff5650'],[0xb2afe,'ff521c']];
                if(!native(u32(rendererVT+0x1c),0xb3260)||!matches(BASE+0xb3260,'568b710c576a008b7e')||
                    !sites.concat(calls).every(([rva,hex])=>matches(BASE+rva,hex)))return;
                const current=inv=>{
                    const p=storyOutputTarget()?.output?.layoutPending;
                    if(!p||p.a.thread!==tid(inv)||!p.stages||p.stages.invalid||p.stages.done)return null;
                    return p;
                };
                const listen=(rva,fn)=>more.push(Interceptor.attach(ptr(BASE+rva),function(){
                    const p=current(this);
                    if(!p)return;
                    const s=p.stages;
                    try{
                        if(reg(this,'esi')!==p.renderer)return;
                        const frame=reg(this,'ebp');
                        if(s.frame!==null&&s.frame!==frame)throw Error();
                        fn(s,p,this,frame);
                    }catch(_){s.invalid=true;}
                }));
                listen(0xb234c,(s,p,inv,frame)=>{
                    if(s.frame!==null||!bounded(p.renderer,0x5c))throw Error();
                    s.frame=frame;
                    const previous=reg(inv,'eax');
                    s.dc=!!u32(p.renderer+4);s.font=!!u32(p.renderer+8);
                    s.select=previous!==0&&previous!==0xffffffff;
                });
                listen(0xb2366,(s,p,inv)=>{
                    if(s.select===null||s.metrics!==null)throw Error();
                    s.metrics=reg(inv,'eax')!==0;
                });
                listen(0xb2387,(s,p,inv,frame)=>{
                    if(s.metrics===null||s.units!==null||!bounded(frame-0x20,4))throw Error();
                    s.units=u32(frame-0x20);
                    if(s.units>4096||reg(inv,'eax')!==s.units)throw Error();
                });
                // Actual combined return from the ordinary gray size
                // query, or its mono fallback; not the terminator query.
                listen(0xb2413,(s,p,inv)=>{
                    if(s.units===null||++s.queryCount>s.units||s.geometry!==null||s.rows)throw Error();
                    if((reg(inv,'eax')|0)>0)++s.positiveQueries;
                });
                listen(0xb24c8,(s,p)=>{
                    if(!s.units||s.queryCount!==s.units||s.geometry!==null||s.blocked)throw Error();
                    // Exact signed branch operands in 0x4b24cf..24e7;
                    // positive admission is confirmed at the real body.
                    const r=p.renderer,vertical=!!byte(r+0x4c);
                    const blocks=vertical?((i32(r+0x28)+i32(r+0x30))|0)<0:i32(r+0x2c)>i32(r+0x1c);
                    s.geometry=blocks?'blocked':'pass';
                });
                listen(0xb24ed,s=>{
                    if(s.geometry!=='pass'||s.rows>=4096)throw Error();
                    s.geometry=null;++s.rows;
                });
                const bitmap=(gray)=>(s,p,inv)=>{
                    if(!s.rows||s.geometry!==null||s.appendPending||s.blocked||s.images>=4096)throw Error();
                    const failed=reg(inv,'eax')===0xffffffff;
                    if(gray){
                        if(s.grayPending)throw Error();
                        if(failed){s.grayPending=true;return;}
                    }else s.grayPending=false;
                    ++s.images;if(!failed)++s.imageOK;
                };
                listen(0xb2810,bitmap(true));listen(0xb295d,bitmap(false));
                // 0x4b3260 increments this exact temporary vector by one.
                // The native append's normal return is sufficient; never
                // inspect its entry argument, glyph or bitmap memory.
                more.push(Interceptor.attach(ptr(BASE+0xb3260),{
                    onEnter(){const p=current(this);
                        if(!p||!native(this.returnAddress.toUInt32(),0xb2b01)||reg(this,'ecx')!==p.renderer)return;
                        const s=p.stages;
                        try{
                            const before=vectorView(p.renderer);
                            if(s.grayPending||s.appendPending||s.appends>=s.imageOK||
                                before.v!==p.vector||before.count!==s.appends)throw Error();
                            s.appendPending=this.append={p,count:before.count};
                        }catch(_){s.invalid=true;}
                    },
                    onLeave(){const a=this.append,p=current(this);
                        if(!a||p!==a.p||p.stages.appendPending!==a)return;
                        const s=p.stages;s.appendPending=null;
                        try{
                            const after=vectorView(p.renderer);
                            if(after.v!==p.vector||after.count!==a.count+1)throw Error();
                            ++s.appends;
                        }catch(_){s.invalid=true;}
                    }
                }));
                listen(0xb2bf7,s=>{
                    if(s.units===null||s.queryCount!==s.units||s.grayPending||s.appendPending)throw Error();
                    if(s.geometry==='pass')throw Error();
                    s.blocked=s.geometry==='blocked';s.geometry=null;s.done=true;
                });
                Interceptor.flush();installed.push(...more);stagesAvailable=true;
            }catch(_){let clean=true;for(const h of more)try{h.detach();}catch(_){clean=false;}
                if(!clean)throw Error();}
        }catch(_){if(hook)try{hook.detach();}catch(_){throw Error();}}
    }
    function install(path,glyphDomain=false,pathButtons=false) {
        installStage = 'module';
        try {
            if(typeof glyphDomain!=='boolean')return 'refused:module';
            semanticGlyphEnabled=glyphDomain;
            const mod = Process.mainModule;
            const norm = value => value.replace(/^\\\\\?\\/, '').toLowerCase();
            if (installed.length || Process.platform !== 'windows' || Process.arch !== 'ia32' ||
                mod.base.toUInt32() !== BASE || norm(mod.path) !== norm(path)) return 'refused:module';
            installStage='module_extent';
            if (mod.size <= 0x12daa8+0xe8) return 'refused:module_extent';
            installStage='module_sites';
            if (!SITES.every(([a,h])=>matches(a,h))||typeof pathButtons!=='boolean'||
                pathButtons&&!matches(BASE+0x5b580,'64a1000000006aff6856ed4f00')) return 'refused:module_sites';
            pathIdentityEnabled=pathButtons;
            for (const [stage,address,target] of [
                ['message_vtable',MSGVT+0x1c,0x46240], ['mutex_vtable',QVT+0xf4,0x5c040],
                ['picker_vtable',QVT+0xe8,0x59650], ['button_hit_vtable',BUTTON+0x70,0xc6920],
                ['button_down_vtable',BUTTON+0x84,0xc6b70], ['button_up_vtable',BUTTON+0x88,0xc6c00]
            ]) {
                installStage=stage;
                if (!native(u32(address),target)) return 'refused:'+stage;
            }
            attach(0x5b050, {
                onEnter(args) {
                    try {
                        const q = reg(this,'ecx') - 0x16c;
                        qOwner(q);
                        const packed=args[3].toUInt32();
                        const m = {q, hwnd:u32(args[0].toUInt32()+4), msg:args[1].toUInt32(),
                            x:packed<<16>>16, y:packed>>16, locked:false, hit:false, previous:messages.get(tid(this))};
                        this.message = m; messages.set(tid(this),m);
                    } catch (_) { this.message = null; }
                },
                onLeave() {
                    if (this.message && messages.get(tid(this)) === this.message) {
                        if (this.message.previous) messages.set(tid(this),this.message.previous);
                        else messages.delete(tid(this));
                    }
                }
            });
            // The lock wrapper's return code is insufficient. Capture the
            // actual checked mutex argument and WAIT_OBJECT_0 at the two
            // native Win32 wait sites within this matching invocation.
            attach(0x5c040, {
                onEnter() {
                    const m = messages.get(tid(this));
                    if (m && this.returnAddress.toUInt32() === BASE+0x5b0d8 && reg(this,'ecx') === m.q) {
                        this.lock = {m, mutex:u32(m.q+0x180), called:false, ok:false};
                        waits.set(tid(this),this.lock);
                    }
                },
                onLeave() {
                    if (this.lock && waits.get(tid(this)) === this.lock) {
                        this.lock.m.waited = this.lock.called && this.lock.ok;
                        waits.delete(tid(this));
                    }
                }
            });
            for (const [before,after] of [[0x5c071,0x5c077],[0x5c09f,0x5c0a5]]) {
                attach(before,function () {
                    const w=waits.get(tid(this));
                    if (w) w.called = !!w.mutex && u32(reg(this,'esp')) === w.mutex &&
                        reg(this,'esi') === w.m.q;
                });
                attach(after,function () {
                    const w=waits.get(tid(this));
                    if (w) w.ok = w.called && reg(this,'eax') === 0 &&
                        u32(w.m.q+0x180) === w.mutex && reg(this,'esi') === w.m.q;
                });
            }
            attach(0x5b0d8,function () {
                const m=messages.get(tid(this));
                if (!m || !m.waited || reg(this,'esi') !== m.q || reg(this,'ebx') !== m.q+0x16c ||
                    reg(this,'ebp') !== m.msg) return;
                try {
                    m.locked=true;
                    lockedSnapshot(m);
                    const a=pointerAttempt();
                    if (a && !a.failed && [0x200,0x201,0x202].includes(m.msg)) {
                        const s=current();
                        if (!s || s.generation!==a.generation || m.q!==a.q ||
                            m.hwnd!==a.hwnd || !s.empty) refuse();
                    }
                } catch (_) { refuse(); }
            });
            attach(0xc6920,{
                onEnter() {
                    const m=messages.get(tid(this)),a=pointerAttempt();
                    if (m?.locked && a && !a.failed && m.q===a.q && m.hwnd===a.hwnd &&
                        reg(this,'ecx')===a.node) this.hitMessage=m;
                },
                onLeave(result) {
                    if (this.hitMessage && (result.toUInt32() & 255) !== 0)
                        this.hitMessage.hit=true;
                }
            });
            for (const [rva,msg,phase,next,needHit] of [
                [0xc6a30,0x200,'moving','hover',true],
                [0xc6b70,0x201,'press_allowed','down_entered',true],
                [0xc6c00,0x202,'release_allowed','released',false]]) {
                attach(rva,{
                    onEnter() {
                        const m=active(this,msg),a=pointerAttempt();
                        if (!m||!a) return;
                        if (reg(this,'ecx')!==a.node) { if (msg!==0x200) refuse(); return; }
                        if (msg===0x200 && ['hover','press_allowed'].includes(a.phase) && m.hit) return;
                        if (a.phase!==phase || needHit&&!m.hit) { refuse(); return; }
                        // An ordinary native release checks the committed
                        // enabled button state +0x238==6 before sending its
                        // command. A stale or interrupted hold is not a click.
                        if (msg===0x202) {
                            try {
                                if (!byte(a.node+0x140) || u32(a.node+0x238)!==6 ||
                                    qOwner(a.q)!==a.w) throw Error();
                            } catch (_) { refuse(); return; }
                        }
                        this.controlAttempt=a;
                        this.controlMessage=m;
                        this.controlNode=reg(this,'ecx');
                        a.phase=next;
                    },
                    onLeave(result) {
                        const a=this.controlAttempt;
                        if (!a || a!==pointerAttempt() || a.failed || msg===0x200) return;
                        try {
                            // c6b70 does not enter state six until its call
                            // to c76e0 commits the actual state at c779b.
                            // RPC polling can occur during the native call:
                            // expose held only on its successful same-owner
                            // return, inside the still-locked mouse message.
                            if (active(this,msg)!==this.controlMessage ||
                                this.controlNode!==a.node || !(result.toUInt32()&255)) throw Error();
                            if (msg===0x201) {
                                if (a.phase!=='down_entered' || !byte(a.node+0x140) ||
                                    u32(a.node+0x238)!==6 || qOwner(a.q)!==a.w ||
                                    current()?.generation!==a.generation) throw Error();
                                a.phase='held';
                            } else {
                                if (a.phase!=='released') throw Error();
                                a.releaseClosed=true;
                            }
                        } catch (_) { refuse(); }
                    }
                });
            }
            // The path-aware offer identifies an actual attached native
            // sender, not the text copied into the eventual command. Bind
            // that sender at the ordinary producer's real entry and close
            // the callback before granting an independent consumer receipt.
            if(pathIdentityEnabled)attach(0x5b580,{
                onEnter(args){
                    const m=active(this,0x202),a=pointerAttempt();
                    if(!m||a!==modalAttempt)return;
                    try{
                        if(reg(this,'ecx')!==a.q||args[0].toUInt32()!==a.node||
                            a.phase!=='released'||a.sourceProducer||a.produced||
                            attachedButtonPath(a.chain,a.leaf)!==a.path)throw Error();
                        this.producer={a,m};a.sourceProducer=this.producer;
                    }catch(_){refuse();}
                },
                onLeave(){
                    const p=this.producer;
                    if(!p||p.a!==modalAttempt||p.a.failed)return;
                    try{
                        if(p.a.sourceProducer!==p||active(this,0x202)!==p.m||
                            !p.a.produced||p.a.producerClosed)throw Error();
                        p.a.producerClosed=true;
                    }catch(_){refuse();}
                }
            });
            // At the real append continuation ESI is the producer record and
            // EDI is Q. Its complete (including full ID) typed signature
            // stays in the process and must match the consumed result.
            attach(0x5b718,function () {
                const m=active(this,0x202),a=pointerAttempt();
                if (!m || !a || reg(this,'edi')!==a.q) return;
                try {
                    const row=command(reg(this,'esi'));
                    const identity=a===modalAttempt?
                        (pathIdentityEnabled?a.sourceProducer?.m===m&&a.sourceProducer.a===a&&
                            !a.producerClosed&&buttonIdentity(a.identity)===a.name:
                            row.leaf===a.leaf&&buttonIdentity(row.leaf)===a.name):
                        row.alias===a.name&&row.signature.endsWith(':0:0');
                    if (a.phase!=='released' || a.produced || !identity ||
                        u32(a.q+0x1a8)!==1) throw Error();
                    a.produced=row.signature;
                } catch (_) { refuse(); }
            });
            // Scope native output and copyback to one actual Window.GetCommand
            // invocation, including its true consuming queue removal.
            attach(0x484a0,{
                onEnter(args) {
                    this.callback={previous:callbacks.get(tid(this))};
                    try {
                        // Native Window receiver and interpreter argument;
                        // both are retained locally for this exact call.
                        this.callback.w=reg(this,'ecx');
                        this.callback.ctx=args[0].toUInt32();
                    } catch (_) {}
                    callbacks.set(tid(this),this.callback);
                },
                onLeave() {
                    const c=this.callback;
                    if (!c || callbacks.get(tid(this))!==c) { refuse(); return; }
                    if (c.previous) callbacks.set(tid(this),c.previous); else callbacks.delete(tid(this));
                    const a=pointerAttempt();
                    if (c.receipt && c.receipt===a && c.copyback && !a.failed &&
                        !a.ownerRetired && c.w===a.w && c.ctx===a.ctx) {
                        a.consumed=true;
                        if(a===modalAttempt)a.command=c.command;
                        invalidate(); lastPoll=null;
                    } else if (c.receipt) refuse();
                    // Never refresh an idle helper's old observation on
                    // this outer callback's potentially much later close.
                }
            });
            attach(0x5bcc0,{
                onEnter(args) {
                    const c=callbacks.get(tid(this));
                    if (!c || ![BASE+0x485d5,BASE+0x48615].includes(this.returnAddress.toUInt32())) return;
                    try {
                        this.poll={c, q:reg(this,'ecx'), ctx:reg(this,'edi'),
                            output:args[0].toUInt32(),
                            // Original callers SETNE DL then push EDX;
                            // the queue reads AL, not its upper 24 bits.
                            consume:(args[2].toUInt32()&255)!==0, popped:false};
                        this.poll.state=typedState(this.poll.ctx,this.poll.q,c);
                        polls.set(tid(this),this.poll);
                    } catch (_) {
                        if (lastPoll?.ctx===reg(this,'edi')) { lastPoll=null; invalidate(); }
                        this.poll=null;
                    }
                },
                onLeave(result) {
                    const p=this.poll;
                    if (!p || polls.get(tid(this))!==p) return;
                    polls.delete(tid(this));
                    try {
                        const after=typedState(p.ctx,p.q,p.c);
                        if (callbacks.get(tid(this))!==p.c || after.key!==p.state.key ||
                            after.titleKey!==p.state.titleKey || after.w!==p.state.w ||
                            after.starter?.key!==p.state.starter?.key) throw Error();
                        // Native Window.GetCommand loops around this helper
                        // on its >=1000ms timeout path; a closed empty wait
                        // result4 is independently observable before that
                        // outer callback returns. A matching later locked
                        // message is still required to admit a live view.
                        if (result.toInt32()===4 && !p.popped && !p.c.receipt) {
                            noteIdle(after); return;
                        }
                        const a=pointerAttempt();
                        if (result.toInt32()!==0 || !a || a.failed || a.ownerRetired ||
                            a.q!==p.q || a.w!==after.w || a.ctx!==p.ctx || a.titleKey!==after.titleKey ||
                            !p.consume || !p.popped || !a.produced || a.consumed || p.c.receipt)throw Error();
                        const origin=a===modalAttempt?
                            after.state.scene==='front_modal'&&after.key===a.originKey&&after.modalFrame===a.modalFrame:
                            after.state.scene==='title'&&a.starter?.key===after.starter?.key;
                        const row=command(p.output);
                        if(!origin||row.signature!==a.produced)throw Error();
                        if(a===modalAttempt){
                            if(pathIdentityEnabled&&!a.producerClosed)throw Error();
                            p.c.command=commandFields(row,a);
                            if(!p.c.command)throw Error();
                        }
                        p.c.receipt=a;
                        // The successful queue result retires any older
                        // idle observation, but consumption is not closed
                        // until the outer copyback and callback return.
                        invalidate(); lastPoll=null;
                    } catch (_) { refuse(); lastPoll=null; }
                }
            });
            attach(0x5bebb,function () {
                const p=polls.get(tid(this));
                if (p && reg(this,'ebx')===p.q) p.popped=true;
            });
            attach(0x48663,function () {
                const c=callbacks.get(tid(this)),a=pointerAttempt();
                if (c?.receipt && c.receipt===a && reg(this,'edi')===a.ctx &&
                    c.w===a.w && c.ctx===a.ctx)
                    c.copyback=true;
            });
            // Real Window teardown entry (vtable +0xb4), not the two-byte
            // indirect CALL at 0x46c7c that Frida could not relocate in run
            // #650. The prologue has six ordinary position-independent bytes
            // and ECX is the complete W, before its Q is released.
            installStage='owner_retire';
            if (!native(u32(WVT+0xb4),0x46c10) ||
                !matches(BASE+0x46c10,'53568bf133db')) throw Error();
            attach(0x46c10,function () { retireWindow(reg(this,'ecx')); });
            installStage='frame_retire';
            if(!matches(BASE+0xa31a0,'51568bf18b4654'))throw Error();
            attach(0xa31a0,function(){retiringScriptFrame(reg(this,'ecx'));});
            // These four native Sprite function entries receive the parent
            // or the subject Sprite in ECX before a relevant tree mutation.
            for (const rva of [0xb62b0,0xb6320,0x586c0,0x58740])
                attach(rva,function () {
                    const subject=reg(this,'ecx'), s=snapshot;
                    if (s && (subject===s.q || subject===s.w ||
                        s.offers.some(o=>o.chain?.includes(subject)))) {
                        const a=pointerAttempt();
                        if (a && !a.produced) refuse(); else invalidate();
                    }
                });
            installStage='flush';
            Interceptor.flush();
            installInputFilter();
            installFilterPositiveComparison();
            installDeferredFilter();
            installStoryOutput();
            installStoryFontProducer();
            return 'ready';
        } catch (_) {
            let stage=installStage;
            for (const hook of installed) {
                try { hook.detach(); } catch (_) { stage='cleanup'; }
            }
            installed=[]; retired=true; return 'refused:'+stage;
        }
    }
    Object.assign(rpc.exports,{
        controlsinstall: install,
        controlssnapshot() {
            const s=current();
            const a=pointerAttempt();
            if (!s || !s.empty || a&&!a.failed ||
                keyAttempt && !keyAttempt.failed && !keyAttempt.completed) return null;
            const row={generation:s.generation, hwnd:s.hwnd, state:s.state, coverage:s.coverage,
                offers:s.offers.map(({name,x,y,key})=>key?{name,key}:{name,x,y})};
            if(semanticGlyphEnabled&&s.state.scene==='story_wait')row.glyph_presence=s.proof?.emptyOutput&&semanticStoryOffer(s,attempt)?'absent':
                visibleStoryGlyph(s,s.proof?.page?.first??0)?'present':'unverified';
            return row;
        },
        controlsbegin(gen,name,hwnd) {
            const s=current(), o=s?.offers.find(o=>o.name===name);
            if (!s || !s.empty || !o || gen!==s.generation || hwnd!==s.hwnd ||
                pointerAttempt() || keyAttempt && !keyAttempt.completed) return false;
            if(o.key) {
                modalAttempt=null;
                const fresh=filterOffer(s);if(!fresh||JSON.stringify(keyOfferIdentity(fresh))!==JSON.stringify(keyOfferIdentity(o)))return false;
                keyAttempt={...o,w:s.w,q:s.q,generation:gen,completed:false,failed:false,permitted:false,
                    down:false,downNative:false,up:false,predicate:false,flushed:false,
                    modalRetired:false,waitRetired:false,ownerRetired:false,nextEpoch:s.storyEpoch+1,
                    successor:null,reveal:null,successorProblem:null};
                return true;
            }
            if(s.state.scene==='front_modal'){
                if(!o.leaf||!attempt?.completed||attempt.failed||attempt.titleFrameRetired||
                    attempt.successor?.retired||attempt.successor?.key!==s.key||
                    attempt.successor.q!==s.q||attempt.successor.w!==s.w)return false;
                keyAttempt=null;
                modalAttempt={...o,q:s.q,w:s.w,ctx:s.ctx,titleKey:s.titleKey,
                    originKey:s.key,modalFrame:s.modalFrame,hwnd,generation:gen,phase:'moving',
                    failed:false,completed:false,consumed:false,produced:null,releaseClosed:false,
                    ownerRetired:false,modalRetired:false,command:null,successorProblem:null};
                return true;
            }
            if(s.state.scene!=='title')return false;
            keyAttempt=null;modalAttempt=null;
            attempt={...o,q:s.q,w:s.w,ctx:s.ctx,titleKey:s.titleKey,titleViewKey:s.key,starter:s.starter,
                hwnd,generation:gen,phase:'moving',failed:false,completed:false,
                consumed:false,produced:null,releaseClosed:false,ownerRetired:false,titleFrameRetired:false,
                starterRetired:false,storyEpoch:0,successor:null,reveal:null,successorProblem:null};
            return true;
        },
        controlskeypermit(gen) {
            const a=keyAttempt,s=current();
            if(!a||a.failed||a.completed||a.permitted||a.generation!==gen||s?.generation!==gen)return false;
            const fresh=filterOffer(s);if(!fresh||JSON.stringify(keyOfferIdentity(fresh))!==JSON.stringify(keyOfferIdentity(a)))return false;
            a.permitted=true;return true;
        },
        controlspermit(gen,phase) {
            const a=pointerAttempt();
            if (!a || a.failed || a.generation!==gen || current()?.generation!==gen ||
                a.phase!==phase || !['hover','held'].includes(phase)) return false;
            a.phase=phase==='hover'?'press_allowed':'release_allowed'; return true;
        },
        controlscommand(gen,nextGen) {
            const a=modalAttempt,s=current();
            return a?.completed&&!a.failed&&a.command&&a.generation===gen&&s?.empty&&
                s.generation===nextGen&&a.nextGeneration===nextGen&&s.key===a.nextKey&&
                s.ctx===a.ctx&&s.titleKey===a.titleKey?a.command:null;
        },
        controlsresult(gen) {
            if(modalAttempt?.generation===gen){
                const a=modalAttempt,s=current();
                if(a.failed)return 'refused';
                if(!a.completed&&a.consumed&&a.releaseClosed&&a.command&&s?.empty&&s.generation!==gen&&
                    s.ctx===a.ctx&&s.titleKey===a.titleKey&&!attempt.titleFrameRetired){
                    const same=s.state.scene==='front_modal'&&s.key===a.originKey&&
                        s.w===a.w&&s.q===a.q&&!a.ownerRetired&&!a.modalRetired;
                    const returned=s.state.scene==='title'&&a.modalRetired&&s.key!==a.originKey&&
                        (s.w===attempt.w&&s.q===attempt.q&&!attempt.ownerRetired||
                         s.w!==attempt.w&&s.q!==attempt.q);
                    if(same||returned){a.completed=true;a.nextGeneration=s.generation;a.nextKey=s.key;}
                }
                if(a.completed)return 'accepted';
                if(a.phase!=='released')return a.phase;
                if(!a.releaseClosed)return 'release_open';
                if(!a.produced)return 'release_closed';
                if(!a.consumed)return 'produced';
                if(a.successorProblem)return a.successorProblem;
                return 'consumed';
            }
            if(keyAttempt?.generation===gen){
                const a=keyAttempt,s=current();if(a.failed)return 'refused';
                if(a.name==='advance') {
                    const next=a.successor;
                    if(keyReceiptClosed(a)&&a.waitRetired&&next&&!next.retired&&(a.reveal?.ready||semanticStoryOffer(s,a))&&s?.empty&&
                        s.generation!==gen&&s.state.scene==='story_wait'&&s.storyEpoch===a.nextEpoch&&
                        s.key===next.key&&s.w===next.w&&s.q===next.q&&s.key!==a.scope.key) {
                        a.completed=true;
                        // Retain the independently verified replacement as
                        // the current wait for another ordinary lease.
                        attempt.successor=next;attempt.storyEpoch=a.nextEpoch;attempt.reveal=a.reveal;attempt.page=a.page;
                        attempt.emptyOutput=a.emptyOutput;
                    }
                } else if(keyReceiptClosed(a)&&a.modalRetired&&s?.empty&&s.generation!==gen&&s.state.scene==='title'&&
                    s.titleKey===a.scope.titleKey&&s.key!==a.scope.key&&
                    (s.w===attempt.w&&s.q===attempt.q&&!attempt.ownerRetired ||
                     s.w!==attempt.w&&s.q!==attempt.q)) a.completed=true;
                if(a.completed)return 'accepted';
                if(!a.down)return 'key_receive_pending';
                if(!a.up)return 'key_release_pending';
                if(!a.predicate)return 'key_predicate_pending';
                if(!a.flushed)return 'key_flush_pending';
                if(a.name==='advance') {
                    if(!a.waitRetired)return 'key_wait_retire_pending';
                    if(a.successor?.retired)return 'successor_owner_retired';
                    if(a.successorProblem)return a.successorProblem;
                    if(a.successor&&!s)return 'successor_poll_only';
                    if(s&&!s.empty)return 'successor_queue_busy';
                }
                return 'consumed';
            }
            if (!attempt || attempt.generation!==gen || attempt.failed) return 'refused';
            const s=current();
            const successor=attempt.successor;
            if (!attempt.completed && attempt.consumed && attempt.releaseClosed &&
                successor && !successor.retired && s && s.empty && s.ctx===attempt.ctx &&
                s.q===successor.q && s.w===successor.w && s.key===successor.key &&
                s.titleKey===attempt.titleKey && ['front_modal','story_wait'].includes(s.state.scene) &&
                (s.state.scene==='story_wait'
                    ? attempt.titleFrameRetired && !attempt.starterRetired && (attempt.reveal?.ready||semanticStoryOffer(s,attempt))
                    : !attempt.titleFrameRetired) &&
                s.key!==attempt.titleViewKey && s.generation!==gen) attempt.completed=true;
            if (attempt.completed) return 'accepted';
            // Existing receipt progression, not separate observations.
            // Remain in a closed vocabulary even when the 45s wait expires.
            if (attempt.phase!=='released') return attempt.phase;
            if (!attempt.releaseClosed) return 'release_open';
            if (!attempt.produced) return 'release_closed';
            if (!attempt.consumed) return 'produced';
            // Finite distinctions of the same native receipt: a logical
            // modal poll is not yet an independently locked empty view.
            if (successor?.retired) return 'successor_owner_retired';
            if (validTime(lastPoll) && lastPoll.ctx===attempt.ctx && lastPoll.titleKey===attempt.titleKey) {
                if (lastPoll.state.scene==='title' && lastPoll.q===attempt.q &&
                    lastPoll.w===attempt.w && !attempt.ownerRetired) return 'successor_title_poll';
                if (successor && lastPoll.q===successor.q && lastPoll.w===successor.w && lastPoll.key===successor.key) {
                    if(!s&&lastPoll.proof?.emptyOutput&&attempt.successorProblem)return attempt.successorProblem;
                    if (!s) return 'successor_poll_only';
                    if (!s.empty) return 'successor_queue_busy';
                }
            }
            if (attempt.successorProblem) return attempt.successorProblem;
            if (attempt.ownerRetired && !successor) return 'successor_owner_retired';
            return 'consumed';
        }
    });
})();

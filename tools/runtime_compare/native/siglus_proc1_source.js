// Passive exact-image source decoding of the original scheduler only.
// No guest calls, script/VM values, resources, key material or raw bytes
// are exported. The actual type-1 path must be isolated from a proc-type
// load, not inferred from the Rust port's unrelated enum order.
'use strict';
const SiglusProcOneSource=(()=>{
    const START=0x63a470, LOOP=0x63a4b9, END=0x63b657, SLOT=0xaeca94, OFFSET=0x67470;
    const REGS=['eax','ebx','ecx','edx','esi','edi','ebp','esp'];
    const inCode=a=>Number.isInteger(a)&&a>=START&&a<END;
    const num=x=>typeof x==='number'?x:typeof x==='bigint'?Number(x):
        x&&typeof x.toNumber==='function'?x.toNumber():NaN;
    const direct=i=>{
        const o=i.operands[0],n=o&&o.type==='imm'?num(o.value):NaN;
        return Number.isSafeInteger(n)&&n>=0&&n<0x100000000?n:0;
    };
    const conditional=n=>/^(j(e|z|ne|nz|a|nbe|ae|nb|nc|b|c|nae|be|na|g|nle|ge|nl|l|nge|le|ng|s|ns|o|no))$/.test(n);

    // Pinned Frida 17.25.2 exposes cs_regs_access through regsAccessed;
    // regsWritten alone contains only the implicit register list.
    // Preserve only decoded control groups and complete written registers.
    function effects(i) {
        try {
            const r=i.regsAccessed,groups=i.groups;
            if(!r||!Array.isArray(r.read)||!Array.isArray(r.written)||
                    !Array.isArray(groups)||[...r.read,...r.written,...groups].some(x=>typeof x!=='string'))
                return null;
            return {written:r.written.slice(),groups:groups.slice()};
        }catch(_){return null;}
    }
    // Check only technical PE section metadata. The exact scheduler
    // interval must lie in one non-overlapping raw-backed non-writable
    // executable code section. A section's arbitrary name is not identity.
    function textSection(m) {
        try {
            const base=m.base.toUInt32(), u8=a=>ptr(a).readU8(), u16=a=>u8(a)|u8(a+1)<<8,
                u32=a=>ptr(a).readU32();
            if(base!==0x400000||u16(base)!==0x5a4d)return null;
            const off=u32(base+0x3c);
            if(off<0x40||off>0x1000)return null;
            const pe=base+off,n=u16(pe+6),opt=u16(pe+20),optional=pe+24,table=optional+opt;
            if(u32(pe)!==0x4550||u16(pe+4)!==0x14c||u16(optional)!==0x10b||
                    n<1||n>32||opt<0x70||opt>0x1000||table+n*40>base+0x10000||
                    u32(optional+28)!==base||u32(optional+56)!==m.size)return null;
            const headers=u32(optional+60),sections=[];
            if(headers<table+n*40-base||headers>9033216)return null;
            for(let i=0;i<n;i++){
                const p=table+i*40,rva=u32(p+12),vsize=u32(p+8),rawSize=u32(p+16),rawAt=u32(p+20);
                sections.push({start:base+rva,end:base+rva+vsize,rawSize,rawAt,flags:u32(p+36)});
            }
            const code=sections.filter(s=>s.start<=START&&s.end>=END);
            if(code.length!==1)return null;
            const s=code[0],{start,end,rawSize,rawAt,flags}=s;
            if(start<base+headers||end>base+m.size||!(flags&0x20)||!(flags&0x20000000)||
                    !(flags&0x40000000)||(flags&0x80000000)||rawAt<headers||rawAt+rawSize>9033216||
                    END-start>rawSize)return null;
            if(sections.some(o=>o!==s&&((o.end>o.start&&o.start<end&&start<o.end)||
                       (o.rawSize&&o.rawAt<rawAt+rawSize&&rawAt<o.rawAt+o.rawSize))))return null;
            // Verify continuous RX coverage of the entire source window,
            // not merely its endpoints. A writable/gapped live fragment
            // cannot authorize an optional inline marker.
            for(let at=START;at<END;){
                const r=Process.findRangeByAddress(ptr(at));
                if(!r||r.protection!=='r-x')return null;
                const b=r.base.toUInt32(),limit=b+r.size;
                if(!Number.isSafeInteger(limit)||b>at||limit<=at||limit>0x100000000)return null;
                at=Math.min(limit,END);
            }
            return {start,end,rawAt,rawSize};
        }catch(_){}
        return null;
    }
    // The held exact PE file provides the one approved .text window.
    // Decode its bytes in ordinary writable scratch, never execute them.
    // Capstone reports relative branch targets at the scratch VA; translate
    // only genuine x86 relative direct-control opcodes, not absolute
    // immediates or any memory operands, back to their original image VA.
    function fileDecoder(source,m,pins) {
        const refusal=reason=>({reason});
        try {
            if(source&&Object.keys(source).join(',')==='reason'&&
                    ['source_header','source_image','source_section','source_raw'].includes(source.reason))
                return refusal(source.reason);
            if(!source)return null;
            if(!['code,end,start','code,end,raw,start'].includes(Object.keys(source).sort().join(','))||
                    !Number.isInteger(source.start)||!Number.isInteger(source.end)||
                    source.start<m.base.toUInt32()||source.start>START||
                    source.end<END||source.end>m.base.toUInt32()+m.size||
                    !Array.isArray(source.code)||source.code.length!==END-START||
                    source.code.some(x=>!Number.isInteger(x)||x<0||x>255))return refusal('source_raw');
            // The held raw source must agree with the independent exact
            // scheduler prologue and type 19/26/15 branch pins. The caller
            // supplies the existing verified SITES, not newly guessed bytes.
            const anchors=[0x63a470,0x63aa70,0x63ac59,0x63b368];
            if(!Array.isArray(pins)||!anchors.every(a=>pins.some(([at])=>at===a))||
                    pins.some(([at,hex])=>{
                        const off=at-START;
                        if(typeof hex!=='string'||!(/^(?:[0-9a-f]{2})+$/).test(hex)||
                           off<0||off+hex.length/2>source.code.length)return true;
                        for(let i=0;i<hex.length;i+=2)
                            if(source.code[off+i/2]!==parseInt(hex.slice(i,i+2),16))return true;
                        return false;
                    }))return refusal('source_pin');
            const scratch=Memory.alloc(source.code.length);
            scratch.writeByteArray(source.code);
            const base=scratch.toUInt32();
            if(base+source.code.length>0x100000000)return refusal('source_decode');
            const decode=a=>{
                // Pinned Frida Instruction.parse supplies 16 bytes to Capstone
                // even though x86's decoded width is at most 15.
                if(!inCode(a)||a+16>END)return null;
                const off=a-START, at=scratch.toUInt32()+off, i=Instruction.parse(ptr(at));
                const next=i.next.toUInt32()-at;
                if(i.address.toUInt32()!==at||next<1||next>15||a+next>END)return null;
                let operands=i.operands;
                const o=operands[0];
                if(o&&o.type==='imm'&&(conditional(i.mnemonic)||i.mnemonic==='jmp'||i.mnemonic==='call')){
                    const b=source.code[off], b2=source.code[off+1];
                    const short=i.mnemonic==='jmp'?b===0xeb:
                        (conditional(i.mnemonic)&&b>=0x70&&b<=0x7f);
                    const near=i.mnemonic==='call'?b===0xe8:(i.mnemonic==='jmp'?b===0xe9:
                        conditional(i.mnemonic)&&b===0x0f&&b2>=0x80&&b2<=0x8f);
                    const prefix=conditional(i.mnemonic)&&near?2:1, n=num(o.value);
                    if(!Number.isSafeInteger(n)||(!short&&!near)||next!==(short?2:prefix+4))return null;
                    // Verify the signed displacement directly, independently
                    // of the decoder's relocated absolute branch target.
                    const d=off+prefix, rel=short?(source.code[d]<<24)>>24:
                        (source.code[d]|source.code[d+1]<<8|source.code[d+2]<<16|source.code[d+3]<<24);
                    const target=(a+next+rel)>>>0;
                    if(target!==((n>>>0)-base+START)>>>0)return null;
                    operands=[{...o,value:target},...operands.slice(1)];
                }
                return {address:a,next:a+next,mnemonic:i.mnemonic,operands,effects:effects(i)};
            };
            // A file-derived route is independent static source only. A
            // native marker is permitted only if the live exact nonwritable
            // .text section and all approved scheduler bytes also agree.
            let markerAllowed=false;
            const text=textSection(m);
            if(text&&source.start===text.start&&source.end===text.end){
                try {
                    const live=new Uint8Array(ptr(START).readByteArray(END-START));
                    markerAllowed=live.length===source.code.length&&live.every((v,i)=>v===source.code[i]);
                }catch(_){}
            }
            const raw=source.raw, callerLayout=markerAllowed&&raw&&
                Object.keys(raw).sort().join(',')==='offset,size'&&
                raw.offset===text.rawAt&&raw.size===text.rawSize?text:null;
            return {decode,targetInText:a=>a>=source.start&&a<source.end,markerAllowed,callerLayout};
        }catch(_){return refusal('source_decode');}
    }
    // Cache original instructions before the dispatch-loop inline marker
    // can replace any bytes. Follow only static branches *within* the fixed
    // scheduler; no callee is followed, no indirect target is dereferenced.
    function capture(read) {
        const map=new Map(), queue=[LOOP,START], queued=new Set(queue);
        const enqueue=a=>{if(inCode(a)&&!queued.has(a)){queue.push(a);queued.add(a);}};
        while(queue.length&&map.size<384) {
            const at=queue.shift();let i;
            try{i=read(at);}catch(_){continue;}
            if(!i||i.address!==at||!Number.isInteger(i.next)||i.next<=at||i.next>END||
                    i.next-at>15||!Array.isArray(i.operands))continue;
            map.set(at,i);
            if(i.mnemonic==='jmp'){enqueue(direct(i));continue;}
            if(conditional(i.mnemonic)){enqueue(i.next);enqueue(direct(i));continue;}
            if(/^(ret|iret|int|sys|ud2|hlt|loop)/.test(i.mnemonic))continue;
            enqueue(i.next);
        }
        return map;
    }
    const numbers=f=>Array.from({length:53},(_,i)=>f(i)>>>0), all=()=>numbers(i=>i);
    function resolve(map,seeds,targetInText,observed=null,witness=null,start=LOOP,type=1) {
        if(type!==1&&type!==20)throw Error();
        // All branches share the previous finite 96-instruction budget.
        // Unknown conditions are overapproximated, not guessed. A handler
        // survives only if every possible continuation proves the same
        // exact type load, isolating branch, handler and stopping instruction.
        let budget=96;
        const initial={at:start,remaining:Array.from({length:53},(_,i)=>i),
            regs:new Map(Object.entries(seeds).filter(([r,v])=>REGS.includes(r)&&(v==='proc'||v==='owner'))),
            flags:null,load:0,branch:0,handler:0,seen:new Set()};
        const reg=o=>o&&o.type==='reg'&&o.size===4&&REGS.includes(o.value)?o.value:null;
        const alias=x=>{
            if(REGS.includes(x))return x;
            if(/^[abcd][xlh]$/.test(x))return 'e'+x[0]+'x';
            if(/^(si|di|bp|sp)$/.test(x))return 'e'+x;
            return null;
        };
        const arithmetic=(a,b,n)=>{
            const v=n==='sub'||n==='cmp'?(a-b)>>>0:n==='add'?(a+b)>>>0:
                n==='and'||n==='test'?(a&b)>>>0:n==='or'?(a|b)>>>0:(a^b)>>>0;
            const cf=n==='sub'||n==='cmp'?a<b:n==='add'?a+b>0xffffffff:false;
            const of=n==='sub'||n==='cmp'?!!((a^b)&(a^v)&0x80000000):
                n==='add'?!!((~(a^b))&(a^v)&0x80000000):false;
            return {v,z:v===0,s:!!(v&0x80000000),c:cf,o:of};
        };
        const condition=(f,n)=>{
            if(!f)return null;
            if(f.c===null&&['ja','jnbe','jae','jnb','jnc','jb','jc','jnae','jbe','jna'].includes(n))return null;
            if(['je','jz'].includes(n))return f.z;
            if(['jne','jnz'].includes(n))return !f.z;
            if(['ja','jnbe'].includes(n))return !f.c&&!f.z;
            if(['jae','jnb','jnc'].includes(n))return !f.c;
            if(['jb','jc','jnae'].includes(n))return f.c;
            if(['jbe','jna'].includes(n))return f.c||f.z;
            if(['jg','jnle'].includes(n))return !f.z&&f.s===f.o;
            if(['jge','jnl'].includes(n))return f.s===f.o;
            if(['jl','jnge'].includes(n))return f.s!==f.o;
            if(['jle','jng'].includes(n))return f.z||f.s!==f.o;
            if(n==='js')return f.s;if(n==='jns')return !f.s;
            if(n==='jo')return f.o;if(n==='jno')return !f.o;
            return null;
        };
        // One bounded semantic classification for the first blocked
        // instruction of the unambiguous source walk, before a type load. No instruction bytes, opStr, immediates,
        // absolute addresses, guest register values or resource data leave
        // the runner. The canonical decoder mnemonic and operand shapes
        // identify the next real source operation, not an action offer.
        function firstOpcode(i) {
            if(!i)return 'opcode';
            const raw=typeof i.mnemonic==='string'?i.mnemonic.replace(/ /g,'_'):'',
                mnemonic=/^[a-z][a-z0-9_]{0,24}$/.test(raw)&&!/[\r\n]/.test(raw)?raw:'other';
            const e=i.effects&&Array.isArray(i.effects.groups)&&Array.isArray(i.effects.written)?i.effects:null,
                groups=e&&e.groups;
            const group=!e?0:harmlessGroups(groups)?1:
                groups.some(x=>['jump','call','ret','int','iret','privilege','branch_relative'].includes(x))?2:3;
            let writes=0;
            if(e)for(const r of e.written){
                const a=REGS.indexOf(alias(r));
                writes|=a>=0?1<<a:r==='eflags'||r==='flags'?0x100:0x200;
            }
            const role=r=>{const n=REGS.indexOf(alias(r));return n>=0?'abcdefgh'[n]:r?'x':'n';};
            const width=new Map([[1,'1'],[2,'2'],[4,'4'],[8,'8'],[10,'a'],[16,'b'],[32,'c'],[64,'d']]);
            const shape=o=>{
                const k=o&&o.type==='reg'?'r':o&&o.type==='mem'?'m':o&&o.type==='imm'?'i':'x';
                const access=o&&o.access==='r'?'r':o&&o.access==='w'?'w':
                    o&&o.access==='rw'?'b':o&&o.access===''?'0':'x';
                const v=k==='m'&&o.value, b=k==='r'?role(o.value):v?role(v.base):k==='i'?'n':'x';
                const mode=v?(v.index?(v.segment?'b':'1'):(v.segment?'s':'0')):k==='x'||k==='m'?'x':'0';
                // Only a displacement category; never the actual numeric
                // displacement, immediate, or absolute memory address.
                const off=v?num(v.disp):NaN;
                const disp=v?(!v.base?'a':!Number.isSafeInteger(off)?'x':off===0?'z':
                    off<0&&off>=-64?'s':off>0&&off<=64?'p':'l'):k==='x'||k==='m'?'x':'z';
                return k+(width.get(o&&o.size)||'x')+access+b+mode+disp;
            };
            const ops=i.operands.slice(0,3).map(shape);
            if(i.operands.length>3)ops.push('x');
            return 'opcode_'+mnemonic+'_m'+group+writes.toString(16).padStart(3,'0')+
                '_o'+(ops.length?ops.join('_'):'0');
        }
        const clone=(s,at,remaining)=>({...s,at,remaining,regs:new Map(s.regs),seen:new Set(s.seen)});
        const result=(s,site,reason,target=0)=>({load:s.load,branch:s.branch,handler:s.handler,
            site:inCode(site)?site:0,target,reason:reason==='opcode'&&inCode(site)&&
                !s.load&&!s.branch&&!s.handler&&!target?firstOpcode(map.get(site)):reason});
        const sameResult=(a,b)=>a.load===b.load&&a.branch===b.branch&&a.handler===b.handler&&
            a.site===b.site&&a.target===b.target&&a.reason===b.reason;
        // A local variable store is not a write to the witnessed proc or
        // its global slot. Other explicit or implicit memory destinations
        // cannot be dropped based on an opcode name or register metadata.
        const stackLocal=(o,s)=>o&&o.type==='mem'&&o.value&&
            ['ebp','esp'].includes(o.value.base)&&!o.value.index&&
            !['proc','owner'].includes(s.regs.get(o.value.base))&&
            (!o.value.segment||['ss','ds'].includes(o.value.segment));
        // Narrow non-control, non-string, non-I/O x86 operations. When we
        // lack a value model, their exact decoded register writes can only
        // destroy previous abstract facts; no unmodelled value is invented.
        const dataOp=/^(mov|movzx|movsx|lea|xchg|bswap|neg|not|shl|sal|shr|sar|rol|ror|rcl|rcr|imul|mul|adc|sbb|bt|btc|btr|bts|cdq|cwd|cbw|cwde|lahf|sahf|inc|dec|add|sub|and|or|xor)$/;
        const conditionalData=/^(cmov|set)(e|z|ne|nz|a|nbe|ae|nb|nc|b|c|nae|be|na|g|nle|ge|nl|l|nge|le|ng|s|ns|o|no|p|pe|np|po)$/;
        const harmlessGroups=groups=>Array.isArray(groups)&&groups.every(g=>['cmov','mode32','not64bitmode'].includes(g));
        // Legacy IA-32 MOVAPS m128 -> XMM is a read-only load of a vector
        // we do not model. The pinned decoder marks exactly SSE1, WRITE
        // on the XMM destination and READ on the memory source. It writes
        // neither a general register nor flags, and never the stack/memory.
        // Do not read the referenced memory or generalize to store, AVX,
        // unknown register, segment or incompatible decoder metadata.
        function ordinaryMovapsLoad(i) {
            if(i.mnemonic!=='movaps'||i.operands.length!==2)return false;
            const [dst,src]=i.operands,e=i.effects,v=src&&src.value;
            if(!dst||dst.type!=='reg'||dst.size!==16||dst.access!=='w'||
                    typeof dst.value!=='string'||dst.value.length!==4||!/^xmm[0-7]$/.test(dst.value)||
                    !src||src.type!=='mem'||src.size!==16||src.access!=='r'||
                    !v||typeof v!=='object'||!e||!Array.isArray(e.groups)||
                    e.groups.length!==1||e.groups[0]!=='sse1'||
                    !Array.isArray(e.written)||e.written.length!==1||e.written[0]!==dst.value)
                return false;
            const base=v.base,index=v.index,segment=v.segment,disp=num(v.disp);
            if((base!==undefined&&!REGS.includes(base))||
                    (index!==undefined&&(!REGS.includes(index)||index==='esp'))||
                    (segment!==undefined&&!['ds','ss'].includes(segment))||
                    ![1,2,4,8].includes(v.scale)||
                    !Number.isSafeInteger(disp)||disp< -0x80000000||disp>0xffffffff)
                return false;
            // The absolute form in the observed scheduler is aligned by
            // the instruction's static address. For a based address only
            // normal continuation can be proved; no runtime value is read.
            return base!==undefined||index!==undefined||(disp&15)===0;
        }
        function dropEffects(i,s) {
            if(!dataOp.test(i.mnemonic)&&!conditionalData.test(i.mnemonic))return 'opcode';
            const e=i.effects;
            if(!e||!Array.isArray(e.written)||!harmlessGroups(e.groups))return 'opcode';
            for(const o of i.operands){
                if(!o||!['reg','mem','imm'].includes(o.type)||!['','r','w','rw'].includes(o.access))
                    return 'opcode';
                if((o.type==='reg'||o.type==='mem')&&!['r','w','rw'].includes(o.access))return 'opcode';
                if(o.type==='mem'&&o.access.includes('w'))return 'write';
                if(o.type==='reg'&&o.access.includes('w')&&!e.written.some(r=>alias(r)&&alias(r)===alias(o.value)))
                    return 'opcode';
            }
            // A decoder cannot omit the ordinary implicit destination
            // of one-operand multiply/sign-extension/flags transfer.
            const implicit={cdq:['edx'],cwd:['edx'],cbw:['eax'],cwde:['eax'],lahf:['eax'],sahf:['eflags']};
            let expected=implicit[i.mnemonic]||[];
            if(['mul','imul'].includes(i.mnemonic)&&i.operands.length===1)
                expected=i.operands[0].size===1?['eax']:['eax','edx'];
            if(expected.some(w=>!e.written.some(r=>w==='eflags'?
                    r==='eflags'||r==='flags':alias(r)===w)))return 'opcode';
            for(const r of e.written){
                if(r==='eflags'||r==='flags')continue;
                const a=alias(r);if(!a)return 'opcode';
                s.regs.delete(a);
            }
            // Forget flags even for an operation which may preserve them.
            // A later fully modelled cmp/test must reestablish a condition.
            s.flags=null;
            return null;
        }
        function walk(s,allowObserved=true) {
            let site=s.at;
            while(budget>0){
                --budget;site=s.at;
                if(!inCode(site))return result(s,site,'bounds');
                const i=map.get(site);if(!i)return result(s,site,'decode');
                const key=site+':'+s.remaining.join(',');
                if(s.seen.has(key))return result(s,site,'loop');s.seen.add(key);
                const n=i.mnemonic,[dst,src]=i.operands,d=reg(dst);
                const val=(o,low=false)=>{
                    if(!o)return null;
                    if(o.type==='reg'){
                        const a=s.regs.get(reg(o)||alias(o.value));
                        if(o.size===4&&REGS.includes(o.value))return a||null;
                        if(!low||!Array.isArray(a)||!alias(o.value)||
                                !(o.size===1&&/^[abcd][lh]$/.test(o.value)||o.size===2&&/^(?:[abcd]x|si|di|bp|sp)$/.test(o.value)))return null;
                        const shift=/^[abcd]h$/.test(o.value)?8:0,mask=o.size===1?0xff:0xffff;
                        return a.map(v=>(v>>>shift)&mask);
                    }
                    if(o.type==='imm'){const n=num(o.value);return Number.isSafeInteger(n)?numbers(()=>n):null;}
                    if(o.type!=='mem'||!(o.size===4||low&&[1,2].includes(o.size))||o.value.index||
                            (o.value.segment&&o.value.segment!=='ds'))return null;
                    const off=num(o.value.disp),b=s.regs.get(o.value.base);
                    if(!o.value.base&&off===SLOT&&o.size===4)return 'proc';
                    // The observed enum is 0..52. Its low byte/word is
                    // equivalent only at the independently proven type field.
                    if((b==='proc'&&off===0)||(b==='owner'&&off===OFFSET)){
                        if(!s.load)s.load=site;return all();
                    }
                    return null;
                };
                const address=o=>{
                    if(!o||o.type!=='mem'||o.value.index||
                            (o.value.segment&&o.value.segment!=='ds'))return null;
                    const off=num(o.value.disp),b=s.regs.get(o.value.base);
                    if(b==='owner'&&off===OFFSET)return 'proc';
                    if(b==='proc'&&off===0)return 'proc';
                    return null;
                };
                if(conditional(n)){
                    const choices=s.remaining.map(x=>s.flags?condition(s.flags[x],n):null);
                    const actual=choices[s.remaining.indexOf(type)];
                    const routes=actual===null?[false,true]:[actual];
                    const advance=take=>{
                        const at=take?direct(i):i.next;
                        const remaining=s.remaining.filter((_,j)=>choices[j]===null||choices[j]===take);
                        const next=clone(s,at,remaining);
                        if(inCode(at)&&s.load&&remaining.length===1&&remaining[0]===type&&!next.handler){
                            next.branch=site;next.handler=at;
                        }
                        return next;
                    };
                    if(routes.length===1){
                        const next=advance(routes[0]);if(!inCode(next.at))return result(s,site,'bounds');
                        s=next;continue;
                    }
                    // One independently witnessed, same-visit ordinary
                    // pre-type branch can choose its actual continuation.
                    // It does NOT exclude a single possible proc value:
                    // only later type-derived conditions may isolate the type.
                    if(allowObserved&&observed&&!observed.used&&!s.load&&!s.branch&&!s.handler&&
                            observed.site===site&&[i.next,direct(i)].includes(observed.successor)&&
                            inCode(observed.successor)){
                        observed.used=true;
                        s=clone(s,observed.successor,s.remaining.slice());
                        continue;
                    }
                    // The type itself does not determine this condition.
                    // Require both possible paths to independently establish
                    // exactly the same handler. One unknown/conflicting path
                    // must not borrow the proof of the other.
                    const outcomes=routes.map(take=>{
                        const next=advance(take);
                        return inCode(next.at)?walk(next,false):result(next,site,'bounds');
                    });
                    if(outcomes[0].handler&&sameResult(outcomes[0],outcomes[1]))return outcomes[0];
                    if(allowObserved&&witness&&!s.load&&!s.branch&&!s.handler)
                        witness.branch={site,fallthrough:i.next,taken:direct(i),
                            prefix:[...s.seen].map(k=>Number(k.split(':',1)[0]))};
                    return result(s,site,'condition');
                }
                if(n==='jmp'){
                    const dest=direct(i);if(!inCode(dest))return result(s,site,dest?'bounds':'indirect');
                    s.at=dest;continue;
                }
                if(n==='call'){
                    const dest=direct(i);
                    if(s.handler&&dest&&targetInText(dest))return result(s,site,'call',dest);
                    return result(s,site,s.handler?'indirect':'call_before');
                }
                if(n.startsWith('ret'))return result(s,site,'return');
                if(n==='movaps'){
                    if(!ordinaryMovapsLoad(i))return result(s,site,'opcode');
                    // Only the untracked XMM destination changes; preserve
                    // the existing integer register and condition facts.
                    s.at=i.next;continue;
                }
                // Do not treat a decoder-reported control/system group as
                // one of the ordinary data operations modelled below.
                if(i.effects&&!harmlessGroups(i.effects.groups))return result(s,site,'opcode');
                if(n==='mov'&&d)s.regs.set(d,val(src));
                else if((n==='movzx'||n==='movsx')&&d&&src&&[1,2].includes(src.size)){
                    const a=val(src,true),bits=src.size*8;
                    s.regs.set(d,Array.isArray(a)?a.map(v=>n==='movsx'?
                        ((v<<(32-bits))>>(32-bits))>>>0:v>>>0):null);
                }
                else if(n==='lea'&&d)s.regs.set(d,address(src));
                else if(n==='nop'){}
                else if(n==='push')s.regs.delete('esp');
                else if(n==='pop'&&d){s.regs.delete(d);s.regs.delete('esp');}
                else if(['cmp','test','add','sub','and','or','xor'].includes(n)){
                    let a=val(dst),b=val(src);
                    if(n==='xor'&&d&&d===reg(src))a=b=numbers(()=>0);
                    // Model only full-width integer flags; for partial
                    // registers, comparisons remain unknown, not widened.
                    const full=dst&&dst.size===4&&(src&&src.type==='imm'||src&&src.size===4);
                    s.flags=full&&Array.isArray(a)&&Array.isArray(b)?a.map((v,j)=>arithmetic(v,b[j],n)):null;
                    if(n!=='cmp'&&n!=='test'){
                        if(!d){
                            if(dst&&dst.type==='reg'){
                                const fail=dropEffects(i,s);if(fail)return result(s,site,fail);
                            }else return result(s,site,'write');
                        }else s.regs.set(d,s.flags?s.flags.map(f=>f.v):null);
                    }
                } else if((n==='inc'||n==='dec')&&d){
                    const a=s.regs.get(d),old=s.flags;
                    s.flags=Array.isArray(a)?a.map((v,j)=>({...arithmetic(v,1,n==='inc'?'add':'sub'),
                        c:old?old[j].c:null})):null;
                    s.regs.set(d,s.flags?s.flags.map(f=>f.v):null);
                } else if(n==='mov'&&stackLocal(dst,s)){} // existing local stack store
                else {
                    const fail=dropEffects(i,s);if(fail)return result(s,site,fail);
                }
                s.at=i.next;
            }
            return result(s,site,'limit');
        }
        return walk(initial);
    }
    // Frida's pinned IA-32 backend relocates whole decoded instructions
    // through its five-byte near redirect. Reject interior entries and
    // overlapping optional patches rather than guessing a safe location.
    const overlaps=(a,b)=>a.start<b.end&&b.start<a.end;
    function patchSpan(map,start) {
        if(!inCode(start)||!map.has(start))return null;
        const inside=new Set();let end=start;
        while(end-start<5){
            const i=map.get(end);
            if(!i||i.address!==end||!inCode(end)||i.next<=end||i.next>end+15||i.next>END||
                    /^(endbr|ret|iret|int|sys|ud2|hlt|loop)/.test(i.mnemonic))return null;
            inside.add(end);end=i.next;
            if(i.mnemonic==='jmp'&&end-start<5)return null;
        }
        for(const [a,i] of map){
            if(a<start&&i.next>start||a>=start&&a<end&&!inside.has(a))return null;
            if(conditional(i.mnemonic)||i.mnemonic==='jmp'||i.mnemonic==='call'){
                const to=direct(i);if(to>start&&to<end)return null;
            }
        }
        return {start,end};
    }
    function branchWitness(map,flow,observed) {
        const q=observed&&observed.branch;
        if(!q||flow.reason!=='condition'||flow.site!==q.site||flow.load||flow.branch||
                flow.handler||flow.target||!Array.isArray(q.prefix)||q.prefix.at(-1)!==q.site||
                q.prefix[0]!==LOOP||new Set(q.prefix).size!==q.prefix.length)return null;
        const i=map.get(q.site);
        if(!i||!conditional(i.mnemonic)||i.next!==q.fallthrough||direct(i)!==q.taken||
                q.fallthrough===q.taken)return null;
        const prefix=[];
        for(const at of q.prefix){
            const row=map.get(at);
            if(!row||row.address!==at||row.next<=at||row.next>END)return null;
            prefix.push({start:at,end:row.next});
        }
        const loop=patchSpan(map,LOOP), fall=patchSpan(map,q.fallthrough),
            taken=patchSpan(map,q.taken);
        if(!loop||!fall||!taken||overlaps(fall,taken))return null;
        // The ordinary scheduler entry has its independently pinned
        // prologue. Both successors must also be new relative to the
        // actual deterministic loop prefix, not an earlier visit site.
        const occupied=[{start:START,end:START+16},loop];
        if([fall,taken].some(s=>[...prefix,...occupied].some(p=>overlaps(s,p))))return null;
        return {site:q.site,fallthrough:q.fallthrough,taken:q.taken,prefix:q.prefix.slice(),
            spans:[...occupied,fall,taken]};
    }
    function sameWitness(a,b){
        return !!(a&&b&&a.site===b.site&&a.fallthrough===b.fallthrough&&a.taken===b.taken&&
            a.prefix.length===b.prefix.length&&a.prefix.every((v,i)=>v===b.prefix[i]));
    }
    function checkedMarkerSpan(map,at,occupied){
        const span=patchSpan(map,at);
        return span&&!occupied.some(s=>overlaps(span,s))?span:null;
    }
    // Begin at an independently decoded actual type-field read, rather
    // than making every unrelated preamble condition part of the type
    // proof. A candidate's pointer role is still only proven when its
    // actual instruction executes with the current owned native pointer.
    function directTypeRoot(i) {
        if(!['mov','movzx','movsx'].includes(i.mnemonic)||i.operands.length!==2)return null;
        const [dst,src]=i.operands,e=i.effects,v=src&&src.value;
        if(!dst||dst.type!=='reg'||dst.size!==4||!REGS.includes(dst.value)||dst.access!=='w'||
                !src||src.type!=='mem'||src.access!=='r'||
                !(i.mnemonic==='mov'?src.size===4:[1,2].includes(src.size))||
                !v||!REGS.includes(v.base)||v.index||
                (v.segment!==undefined&&v.segment!=='ds')||
                !e||!Array.isArray(e.groups)||e.groups.some(g=>!['mode32','not64bitmode'].includes(g))||
                !Array.isArray(e.written)||e.written.length!==1||e.written[0]!==dst.value)return null;
        const off=num(v.disp),role=off===0?'proc':off===OFFSET?'owner':null;
        return role?{reg:v.base,role}:null;
    }
    function directTypeCandidates(map,targetInText,type=1,wantedTarget=0) {
        const result=[],occupied=[{start:START,end:START+16}];
        for(const [at,i] of map){
            if(result.length>=6)break;
            const root=directTypeRoot(i);
            if(!root)continue;
            const flow=resolve(map,{[root.reg]:root.role},targetInText,null,null,at,type);
            if(flow.load!==at||!flow.branch||!flow.handler||!flow.target||flow.reason!=='call'||
                    wantedTarget&&flow.target!==wantedTarget)continue;
            const load=checkedMarkerSpan(map,at,occupied);
            if(!load)continue;
            const marker=checkedMarkerSpan(map,flow.site,[...occupied,load]);
            if(!marker)continue;
            occupied.push(load,marker);
            result.push({...root,flow,load,marker});
        }
        return result;
    }
    // A candidate input call need not be the first direct call of an
    // isolated handler. Walk only the existing bounded scheduler CFG.
    // A return edge following a call is a possible local continuation, not
    // a proof that the helper returned or that a particular path executed.
    function pollAfterPrelude(map,targetInText,staticFlow,poll) {
        const roots=[staticFlow];
        for(const [at,i] of map){
            const root=directTypeRoot(i);
            if(!root)continue;
            const f=resolve(map,{[root.reg]:root.role},targetInText,null,null,at,20);
            if(f.load===at)roots.push(f);
        }
        const qualified=roots.filter(f=>f.load&&f.branch&&f.handler&&map.has(f.handler));
        const handlers=new Set(qualified.map(f=>f.handler));
        // No patch-span selection can hide a second possible type root:
        // unlike the marker installer, inspect all independently proven roots.
        if(handlers.size!==1)return [];
        const handler=qualified[0].handler;
        if(handler===START||handler===LOOP||!qualified.some(f=>
                f.reason==='call'&&f.target!==poll&&f.target&&targetInText(f.target)))return [];

        function walk(seeds,stop,admit) {
            const pending=seeds.slice(),seen=new Set(),sites=new Set();
            const enqueue=at=>{if(inCode(at)&&!seen.has(at)&&!stop.has(at))pending.push(at);};
            while(pending.length){
                const at=pending.pop();
                if(seen.has(at)||stop.has(at)||!inCode(at))continue;
                const i=map.get(at);
                if(!i||i.address!==at||i.next<=at||i.next>END||i.next-at>15)return null;
                seen.add(at);
                const n=i.mnemonic,dest=direct(i);
                if(!n.startsWith('ret')&&n!=='jmp'&&!inCode(i.next))return null;
                if(n==='call'){
                    // Do not follow a callee or invent its register/flag
                    // effects. Both local and indirect/unqualified calls
                    // can create a new unknown entry into this scheduler.
                    if(inCode(dest)||!dest||!targetInText(dest)||i.next!==at+5)return null;
                    if(admit&&dest===poll){
                        sites.add(i.next);
                        if(sites.size>4)return null;
                    }
                    enqueue(i.next);
                }else if(conditional(n)){
                    if(!inCode(dest)||!inCode(i.next))return null;
                    enqueue(i.next);enqueue(dest);
                }else if(n==='jmp'){
                    if(!inCode(dest))return null;
                    enqueue(dest);
                }else if(n.startsWith('ret')){
                    continue;
                }else{
                    const e=i.effects;
                    if(/^(iret|int|sys|ud2|hlt|loop|j|xbegin|xabort)/.test(n)||
                            !e||!Array.isArray(e.groups)||!Array.isArray(e.written)||
                            e.groups.some(g=>['jump','call','ret','int','iret','privilege','branch_relative'].includes(g))||
                            e.written.some(r=>r==='eip'||r==='ip'))return null;
                    enqueue(i.next);
                }
            }
            return {seen,sites};
        }
        // A local call also reachable without entering the isolated handler
        // is shared/foreign source and cannot borrow its type-20 proof.
        // An incomplete/indirect CFG stays unknown, not a guessed dominator.
        const outside=walk([START,LOOP],new Set([handler]),false);
        if(!outside)return [];
        const inside=walk([handler],outside.seen,true);
        if(!inside)return [];
        const visited=[...outside.seen,...inside.seen].sort((a,b)=>a-b);
        for(let i=1;i<visited.length;i++)if(map.get(visited[i-1]).next>visited[i])return [];
        return [...inside.sites];
    }
    // Bounded exact structural proof, not a guess by original enum or
    // an action name. The runtime still has to join the actual caller.
    function type20Poll(plan,disk,source,path,push,poll) {
        if(!disk.callerLayout)return null;
        const staticFlow=resolve(plan.map,{},disk.targetInText,null,null,LOOP,20);
        // An unknown pre-type condition must not be chosen or presumed.
        // Independently decoded actual type-field roots can still prove a
        // candidate site. The native return witnesses only that call site,
        // not which predecessor, load or preamble ran before it.
        const flows=[staticFlow,...directTypeCandidates(plan.map,disk.targetInText,20,poll).map(q=>q.flow)];
        const returnSites=new Set();
        for(const flow of flows){
            const site=plan.map.get(flow.site);
            if(flow.handler&&flow.reason==='call'&&flow.target===poll&&site&&
                    site.address===flow.site&&site.next===site.address+5)returnSites.add(site.next);
        }
        if(!returnSites.size)
            for(const site of pollAfterPrelude(plan.map,disk.targetInText,staticFlow,poll))
                returnSites.add(site);
        if(!returnSites.size)return null;
        const layout=disk.callerLayout;
        let external=null;
        const directPush=(bytes,start)=>bytes.length===5&&bytes[0]===0xe8&&
            ((start+5+(bytes[1]|bytes[2]<<8|bytes[3]<<16|bytes[4]<<24))>>>0)===push;
        return {returnSites, creator(returnSite) {
            const start=returnSite-5;
            if(!Number.isSafeInteger(start)||start<layout.start||returnSite>layout.end||
                    returnSite-layout.start>layout.rawSize)return false;
            const inside=start>=START&&returnSite<=END;
            if(!inside&&(typeof File==='undefined'||external&&external.address!==start))return false;
            try{
                const r=Process.findRangeByAddress(ptr(start));
                if(!r||r.protection!=='r-x'||r.base.toUInt32()>start||
                        returnSite>r.base.toUInt32()+r.size)return false;
                // At most one actually witnessed external caller instruction
                // for this process. The host still holds its exact-image
                // deny-write/delete lease; no raw bytes or address leave.
                if(!inside&&!external)external={address:start,checked:false,ok:false};
                if(!directPush(new Uint8Array(ptr(start).readByteArray(5)),start))return false;
                if(inside)return directPush(source.code.slice(start-START,returnSite-START),start);
                if(external.checked)return external.ok;
                external.checked=true;
                const image=new File(path,'rb');
                let ok=false;
                try{
                    image.seek(layout.rawAt+start-layout.start,File.SEEK_SET);
                    ok=directPush(new Uint8Array(image.readBytes(5)),start);
                }finally{image.close();}
                return external.ok=ok;
            }catch(_){return false;}
        }};
    }
    return {START,LOOP,END,REGS,inCode,textSection,fileDecoder,capture,resolve,effects,
        branchWitness,sameWitness,checkedMarkerSpan,directTypeCandidates,type20Poll};
})();

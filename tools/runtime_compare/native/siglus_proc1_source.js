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
            return {start,end};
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
            if(Object.keys(source).sort().join(',')!=='code,end,start'||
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
                return {address:a,next:a+next,mnemonic:i.mnemonic,operands};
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
            return {decode,targetInText:a=>a>=source.start&&a<source.end,markerAllowed};
        }catch(_){return refusal('source_decode');}
    }
    // Cache original instructions before the dispatch-loop inline marker
    // can replace any bytes. Follow only static branches *within* the fixed
    // scheduler; no callee is followed, no indirect target is dereferenced.
    function capture(read) {
        const map=new Map(), queue=[LOOP], queued=new Set(queue);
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
    function resolve(map,seeds,targetInText) {
        const regs=new Map(Object.entries(seeds).filter(([r,v])=>REGS.includes(r)&&(v==='proc'||v==='owner')));
        let at=LOOP,remaining=Array.from({length:53},(_,i)=>i),flags=null;
        let load=0,branch=0,handler=0,site=LOOP,target=0,reason='limit';
        const seen=new Set();
        const reg=o=>o&&o.type==='reg'&&o.size===4&&REGS.includes(o.value)?o.value:null;
        const val=(o,here)=>{
            if(!o)return null;
            if(o.type==='reg')return regs.get(reg(o))||null;
            if(o.type==='imm'){const n=num(o.value);return Number.isSafeInteger(n)?numbers(()=>n):null;}
            if(o.type!=='mem'||o.size!==4||o.value.index||
                    (o.value.segment&&o.value.segment!=='ds'))return null;
            const d=num(o.value.disp),b=regs.get(o.value.base);
            if(!o.value.base&&d===SLOT)return 'proc';
            if((b==='proc'&&d===0)||(b==='owner'&&d===OFFSET)){if(!load)load=here;return all();}
            return null;
        };
        const address=o=>{
            if(!o||o.type!=='mem'||o.value.index)return null;
            const d=num(o.value.disp),b=regs.get(o.value.base);
            if(b==='owner'&&d===OFFSET)return 'proc';
            if(b==='proc'&&d===0)return 'proc';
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
        for(let step=0;step<96;step++){
            site=at;
            if(!inCode(at)){reason='bounds';break;}
            const i=map.get(at);if(!i){reason='decode';break;}
            const key=at+':'+remaining.join(',');
            if(seen.has(key)){reason='loop';break;}seen.add(key);
            const n=i.mnemonic,[dst,src]=i.operands,d=reg(dst);
            if(conditional(n)){
                const choices=flags&&remaining.map(x=>condition(flags[x],n));
                if(!choices||choices.some(x=>x===null)){reason='condition';break;}
                const next=choices[remaining.indexOf(1)]?direct(i):i.next;
                remaining=remaining.filter((_,j)=>choices[j]===choices[remaining.indexOf(1)]);
                if(!inCode(next)){reason='bounds';break;}
                if(load&&remaining.length===1&&!handler){branch=at;handler=next;}
                at=next;continue;
            }
            if(n==='jmp'){
                const dest=direct(i);if(!inCode(dest)){reason=dest?'bounds':'indirect';break;}
                at=dest;continue;
            }
            if(n==='call'){
                const dest=direct(i);
                if(handler&&dest&&targetInText(dest)){target=dest;reason='call';}
                else reason=handler?'indirect':'call_before';
                break;
            }
            if(n.startsWith('ret')){reason='return';break;}
            if(n==='mov'&&d)regs.set(d,val(src,at));
            else if(n==='lea'&&d)regs.set(d,address(src));
            else if(n==='push'||n==='nop'){} // these do not alter dispatch flags
            else if(n==='pop'&&d)regs.delete(d);
            else if(['cmp','test','add','sub','and','or','xor'].includes(n)){
                let a=val(dst,at),b=val(src,at);
                if(n==='xor'&&d&&d===reg(src))a=b=numbers(()=>0);
                flags=Array.isArray(a)&&Array.isArray(b)?a.map((v,j)=>arithmetic(v,b[j],n)):null;
                if(n!=='cmp'&&n!=='test'){
                    if(!d){reason='write';break;}
                    regs.set(d,flags?flags.map(f=>f.v):null);
                }
            } else if((n==='inc'||n==='dec')&&d){
                const a=regs.get(d),old=flags;
                flags=Array.isArray(a)?a.map((v,j)=>({...arithmetic(v,1,n==='inc'?'add':'sub'),
                    c:old?old[j].c:null})):null;
                regs.set(d,flags?flags.map(f=>f.v):null);
            } else if(n==='mov'&&dst&&dst.type==='mem'&&
                      ['ebp','esp'].includes(dst.value.base)&&!dst.value.index){} // local stack store only
            else {reason='opcode';break;}
            at=i.next;
        }
        return {load,branch,handler,site:inCode(site)?site:0,target,reason};
    }
    return {START,LOOP,END,REGS,inCode,textSection,fileDecoder,capture,resolve};
})();

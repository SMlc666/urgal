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
    // Check only technical PE section metadata. The complete original
    // scheduler interval must lie in the exact non-writable executable
    // .text mapping. Never inspect any other section or game payload.
    function textSection(m) {
        try {
            const base=m.base.toUInt32(), u8=a=>ptr(a).readU8(), u16=a=>u8(a)|u8(a+1)<<8,
                u32=a=>ptr(a).readU32();
            if(base!==0x400000||u16(base)!==0x5a4d)return null;
            const off=u32(base+0x3c);
            if(off<0x40||off>0x1000)return null;
            const pe=base+off,n=u16(pe+6),opt=u16(pe+20),table=pe+24+opt;
            if(u32(pe)!==0x4550||u16(pe+4)!==0x14c||u16(pe+24)!==0x10b||
                    n<1||n>32||opt<0x70||opt>0x1000||table+n*40>base+0x10000)return null;
            for(let i=0;i<n;i++){
                const p=table+i*40;
                if([46,116,101,120,116,0,0,0].some((ch,j)=>u8(p+j)!==ch))continue;
                const start=base+u32(p+12),end=start+u32(p+8),flags=u32(p+36);
                if(start<base||end>base+m.size||start>START||end<END||
                        !(flags&0x20)||!(flags&0x20000000)||!(flags&0x40000000)||(flags&0x80000000))return null;
                const executable=a=>{
                    const r=Process.findRangeByAddress(ptr(a));
                    return !!r&&r.protection==='r-x'&&a>=r.base.toUInt32()&&a<r.base.toUInt32()+r.size;
                };
                return executable(START)&&executable(END-1)?{start,end}:null;
            }
        }catch(_){}
        return null;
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
    return {START,LOOP,END,REGS,inCode,textSection,capture,resolve};
})();

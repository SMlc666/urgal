// Generated x86/native memory and callback controls through the real passive
// profile, no original process or media. The fixture independently authors
// the reverse-documented signatures and native stack operations.
'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const vm = require('node:vm');
const PROC_SOURCE = readFileSync(join(__dirname,'native/siglus_proc1_source.js'),'utf8');
const SOURCE = PROC_SOURCE+'\n'+readFileSync(join(__dirname,'native/siglus_spss_wait.js'),'utf8');
const SHA = '0d67787ca9abbadbdd8133a2e991e8d7f68d52d0311faa2ac2454cb4ceda8208';
const PATH = 'C:\\test\\SiglusEngine.exe';
const BASE=0x10000000, PROC=BASE+0x67470, INPUT=BASE+0x369c0;
const VECTOR=0x20000000, ARG=0x21000000, SP=0x22000000, WIN=0x23000000, STRIDE=0x158;
const WINDOW=BASE+0x1a8, SYSTEM=BASE+0x66f28, DEVICE=0x24000000,
    SURFACE=0x25000000, QUEUE=0x26000000, OUT=0x27000000, EBP=0x28000100;
const RAW_ENTER=INPUT+0xc280+13*0x60, EFFECTIVE_ENTER=INPUT+0x138+13*0x60,
    KEY_IDS=0x29000000, MODE_A=BASE+0x815a0, MODE_B=BASE+0x67420, HWND=0x010203;
const STAGES=0x2a000000, SELECTOR=STAGES+0xdc8, CHOICES=0x2b000000,
    REGISTERED=0x2c000000, OTHER_BUTTON=0x2d000000, STAGE_ROOT=BASE+0x814cc,
    BUTTON_STATE=BASE+0x67d24, POINT=BASE+0x4ec60, CHOICE_STRIDE=0x588;
const CODE = {
    0x64eed0:'538bdc83ec08', 0x63a470:'538bdc83ec08', 0x689ef0:'558bec6aff',
    0x689fa0:'558bec5153', 0x64e820:'558bec6aff', 0x6c9590:'83790c027518',
    0x68a050:'a194caae00', 0x6860e0:'558bec5153',
    0x63992d:'8bcbe83c0b0000', 0x64fc6c:'8d81c0690300a3accaae00',
    0x64fccf:'8d8170740600a394caae00', 0x689f19:'8b0d94caae005181c158010000e8750100008d450850e86c000000',
    0x68a084:'81875c010000a8feffff',
    0x55414b:'c78530feffff130000008d8530feffff8bcc50e84df0ffffe8885d1300',
    0x554198:'c68571ffffff01eba4',
    0x555739:'c78540feffff1a000000b9200000008d8540fefffff3a58bcc50e858daffffe893471300',
    0x663eba:'c785a0fcffff1a000000b9200000008d85a0fcfffff3a58bcc50e8d7f2eeffe812600200',
    0x664f3b:'c785c0fcffff1a000000b9200000008d85c0fcffff8bf3f3a58bcc50e854e2eeffe88f4f0200',
    0x665135:'c78540fdffff1a000000b9200000008d8540fdffff8bf3f3a58bcc50e85ae0eeffe8954d0200',
    0x63aa70:'83f8137563e8e658ffff84c07412', 0x63aa90:'8b0daccaae00ba000400006a026a02e87c3d010083c40884c00f85db040000',
    0x63aaaf:'8b0daccaae00ba090200006a026a00e85d3d010083c40884c00f84880b0000',
    0x63af8a:'e8c1f00400e925f5ffff', 0x63ac59:'83f81a7512e81db2040084c00f84eb090000',
    0x685f04:'8bcfe8d501000084c00f84dd000000', 0x685fa0:'e8ab400000',
    0x686182:'8b0daccaae00ba0a0400006a026a02e88a86fcff83c40884c00f85f3010000',
    0x64ec5b:'c745d40d0000005051b98449e404c745d858000000e8db010000',
    0x64e2ff:'83790c020f94c0eb08', 0x64e238:'e853b30700eb0a',
    0xa91c00:'010000000d0000005800000004020000',
    0xa5cdac:'5848a700',0xa5cdc8:'1c49a700',

    0x64e080:'558bec6aff',
    0x64e84c:'a144caae0080b8cc00000000740432dbeb1ea1a0caae0080b86801000000740432dbeb0ca1f0c9ae00807802000f94c3',
    0x64e949:'e8f2abf0ff8ad38bcee829f7ffff83c414',
    0x64e2cc:'8b4dec8d0452c1e00581c13801000003c883ff030f876bffffffff24bd04e46400837904010f94c0',
    0x64e318:'84db7413a194caae0080bc108e030000000f8522ffffff',
    0x64e414:'9ae36400bde2640038e2640041e26400',
    0x564628:'a194caae00c684018e03000001',0x56464c:'a194caae00c684018e03000000',
    0x64fcc4:'8d8120740600a3f0c9ae00',0x64fe8a:'8d81a0150800a3a0caae00',
    0x638958:'ff159c14a2008b0d70caae003b41040f94c08883f06f0600ff150414a2008bf085f674798b0d70caae003b71047509c683f16f060001',
    0x64f009:'e8e20e0000',0x64ff16:'c7014cbba700',0xa7bb4c:'b0a46d00c0c36b00',
    0x6bc3c0:'538bdc83ec08',0x6bc409:'8b43108b730850ff730c898548ffffff56e8b1e20000',
    0x6ca6d0:'558bec83e4f8',
    0x6ca717:'ff75108d8e80c20000ff750ce8b8f1ffff',
    0x6ca6ff:'ff75108d8e80c20000ff750ce870f2ffff',
    0x6ca81c:'17a76c00ffa66c0012a86c0012a86c0017a76c00ffa66c00',
    0x6c98e3:'8b550c568bf1f7c200000040757b8b450883ec088d0c40c1e10503cee81cfaffff',
    0x6c9985:'8b5d0c56578bf9f7c3000000400f84810000008b750883ec088d0c76c1e10503cfe8d5f9ffff',
    0x6c9320:'83790400c701010000007507c741040100000083790c007507c7410c01000000',
    0x6c9389:'83790800535657894c241cc701000000007507c741080100000083790c017507c7410c02000000',
    0x638abb:'e890170900',0x6c9b80:'558bec83e4f8',
    0x6ca66e:'0fbf45f48bcf8987808201000fbf45f68987848201000fbf45f88987888201000fbf45fa89878c8201000fb645f28987908201000fb645f3898794820100e8cff4ffff',
    0x6c9dbf:'8d8e38010000c7863001000000000000c7863401000000000000e832faffff',
    0x6ca0c0:'83bf40c10000018d4ff48b873cc1000089017559c70101000000837ff8007507c747f801000000833f007506c70701000000c74704000000008d4714c7470800000000ba020000000f1f840000000000c740f8000000008d4004c740fc00000000c740040000000083ea0175e383bf44c1000001750883ec08e842f2ffff',
    0x6ca238:'e863f8ffff',
    0x6c9b22:'c740fc000000008d4060c740a000000000c740a400000000c740f00000000083ea0175dc',
    0x6ca250:'558bec81ec2c020000',

    0x64fe7f:'8d81cc140800a350caae00',0x64fdb3:'8d81247d0600a3d4c9ae00',
    0x64fc77:'8d8160ec0400a3e0c9ae00',
    0x552aa8:'a150caae00ff318b52648b88a400000081c1c80d0000e81d1e1100',
    0x6648e0:'558bec6aff',0x664939:'ff750c8bcfe85de6f5ff',
    0x664977:'81ec580100008945fc8d8598feffffc78598feffff0f0000008bcc50e818e8eeffe853550200',
    0x63b368:'83f80f7512e87eb6040084c00f84dc020000e93af1ffff',
    0x6869f0:'a150caae008b88a40000008b819c0f000083e800741a83e801740d83e801751a8a81a30f0000eb0e8a81a20f0000eb068a81a10f000084c07543',
    0x686a2a:'a194caae0056578b805c0100002d5801000050e85e3500008b3d94caae008bb75c0100008d4ed4e8dacbecff8d4eb8e8d2c5eaff81875c010000a8feffffb0015f5ec332c0c3',
    0x63c920:'558bec83ec08',0x63c929:'8b86507d06003b86547d060074068986547d0600',
    0x638f81:'8bcbe898390000',0x616ff0:'558bec5356',
    0x63ca45:'8b8e70150800680000008081c1fc080000e895a5fdff',
    0x63cabb:'8b8e04da08005081c1fc080000e823a5fdff',
    0x6170ae:'807902000f85d2000000a1a0caae0080b868010000000f85c0000000a194caae0080b87f030000000f85ae00000080bea4060000000f84a100000083be78060000000f8f9400000083be90060000000f8f8700000080bed006000000757e8b867405000033db8b8e700500002bc1c1f80369c051482ee085c07e6133ff0f1f440000',
    0x617130:'83bc0fa802000001752e8d91c80200008b0dd4c9ae0083c12c03d78955088b41043b41087408891083410404eb0a8d55085250e8e8e2f1ff',
    0x638fa8:'8d8b247d0600e88d8c0500',0x691c40:'558bec83ec14',
    0x691cf2:'8b5dfc8b3c9f833fff7558',0x691d0f:'8907a1ac41e3044050e83316edff',
    0x691e21:'8b55f485d20f88820000008b0d44caae003b51087d778b45f885c078703b410c7d6b8b463033db8b4e2c2bc1a9fcffffff7e5aff75f88b3c998bcf52e85efbffff',
    0x691e62:'84c07435a144caae0080b8c8000000007427833eff74128b47303b46047f0a75188b47343b46087c108b0789068b47308b4f34894604894e08',
    0x6919c0:'538bdc83ec08',
    0x6919ee:'807a38008b7b0c8955e8897dd4894df07425394a147f133b4a1c7d0e397a187f093b7a207d04b001eb0232c08845fb84c00f845b010000',
    0x691ae4:'8b723c8975cc85f60f848e000000',
    0x691b80:'394a047f133b4a0c7d0e397a087f093b7a107d04b001eb0232c08b4dfc',
    0x61fc70:'538bdc83ec08',0x713480:'538bdc83ec08',0x713690:'538bdc83ec08',
    0x6228b0:'558bec568bf1',0x7141a0:'538bdc83ec08',0x714326:'807dbb000f95c0',
    0x714670:'538bdc83ec08',0x647133:'b9a05ce304e833d50c00',0x714a38:'ff514085c0790a',
    0x714a6d:'ff51408bf885ff795b',0x714ad1:'8b168b4dd0890e',
    0x6203c2:'80ba99010000000f84d1020000e84cf8ffff84c00f84c402000080bd67feffff000f85b7020000',
    0x7142e0:'8bf885ff791e',
    0x64fc4b:'8d81a8010000a370caae00',0x64fca3:'8d81286f0600a344caae00',
    0x656e4d:'8b0d70caae00e8188efcff',0x61fcb1:'8b3d70caae00',0x61fcdd:'e89e370f00',
    0x7135b5:'8d55b4c745b4000000008b01526a006a006a0051ff5048',
    0x71364a:'8b45b4518bcc89018bcee8070d00008bc6',
    0x6203e9:'ffb7681b0000e89c320f00',0x7137ac:'8b01526a0051ff90940000008bf085f6795a',
    0x620675:'e836220000',0x6228eb:'8d8e90000000e8aa180f00',
    0x7141de:'8bc18945b48db0481a00008b063b46047507b001e936010000',
    0x7142d3:'8b0151c645bb00ff90a4000000',
    0x714304:'8b4db481c1cc190000568b018b4008ffd08845bba1a05ce304508b08ff91a8000000807dbb000f95c0',
    0x620724:'b0018b4df4'
};
const unknown = {schema:1,scope:'unobserved',generation:0,native_receipt:null,native_enter_ready:false,native_selection:null,native_frame:null};
function fixture(options={}) {
    const mem=new Map(), hooks=new Map(), heldReads=[], type20LiveReads=[]; let now=1000,extraInfo=0,diskWindow=null,pastSourceBound=0,flushes=0;
    function bytes(a,buf){Buffer.from(buf).forEach((v,i)=>mem.set(a+i,v));}
    const byte=(a,v)=>mem.set(a,v&255);
    const word=(a,v)=>{const b=Buffer.alloc(4);b.writeUInt32LE(v>>>0);bytes(a,b);};
    const read=(a,n)=>Buffer.from(Array.from({length:n},(_,i)=>{
        assert(mem.has(a+i),'unmapped generated read: '+(a+i).toString(16));return mem.get(a+i);
    }));
    const u32=a=>read(a,4).readUInt32LE();
    function ptr(a){return {toUInt32:()=>a>>>0,readU32:()=>u32(a),readU8:()=>read(a,1)[0],
        readByteArray:n=>{
            if(options.type20External&&[0x501040,0x501080].includes(a))type20LiveReads.push([a,n]);
            return Uint8Array.from(read(a,n)).buffer;
        }};}
    for(const [a,h] of Object.entries(CODE)) bytes(+a,Buffer.from(h,'hex'));
    if(options.badSite) byte(options.badSite,0);
    if(options.procOne){
        const base=0x400000,pe=base+0x80,section=pe+24+0xe0;
        word(base,0x5a4d);word(base+0x3c,0x80);word(pe,0x4550);
        word(pe+4,0x0001014c);word(pe+20,0xe0);word(pe+24,0x10b);
        word(pe+24+28,base);word(pe+24+56,0x4c11000);word(pe+24+60,0x400);
        bytes(section,Buffer.from(options.renamedCode?[67,79,68,69,0,0,0,0]:[46,116,101,120,116,0,0,0]));
        word(section+8,0x300000);word(section+12,0x1000);
        word(section+16,0x300000);word(section+20,options.badLiveRaw?0x40:0x400);
        word(section+36,options.writableText?0xe0000020:0x60000020);
    }
    word(0xaeca94,PROC);word(0xaecaac,INPUT);
    word(0xaeca70,WINDOW);word(0xaeca44,SYSTEM);word(0x4e35ca0,DEVICE);
    word(0xaecaa0,MODE_A);word(0xaec9f0,MODE_B);word(WINDOW,0xa7bb4c);word(WINDOW+4,HWND);
    byte(SYSTEM+0xc8,1);byte(SYSTEM+0xc9,1);byte(SYSTEM+0xcc,0);
    byte(MODE_A+0x168,0);byte(MODE_B+2,0);byte(PROC+0x38e+13,0);
    const setRow=(a,row)=>row.forEach((v,i)=>word(a+i*4,v));
    const readRow=a=>[0,4,8,12].map(i=>u32(a+i));
    setRow(RAW_ENTER,[0,0,0,0]);setRow(EFFECTIVE_ENTER,[0,0,0,0]);
    word(0xaeca50,STAGE_ROOT);word(0xaec9d4,BUTTON_STATE);word(0xaec9e0,POINT);
    const vec=(a,b,count,stride,cap=count)=>{
        word(a,b);word(a+4,b+count*stride);word(a+8,b+cap*stride);
    };
    vec(STAGE_ROOT+0xa4,STAGES,2,0x8fc,4);
    vec(SELECTOR+0xa4,CHOICES,4,CHOICE_STRIDE,8);vec(BUTTON_STATE+0x2c,REGISTERED,0,4,64);
    byte(PROC+0x37f,0);byte(BASE+0x6710c,1);word(SYSTEM+8,640);word(SYSTEM+0xc,480);
    byte(SELECTOR+0x1d8,1);word(SELECTOR+0x1ac,0);word(SELECTOR+0x1c4,0);
    byte(SELECTOR+0x204,0);word(SELECTOR+0x1d4,2);byte(SELECTOR+0x1db,1);
    const buttonPtr=i=>CHOICES+i*CHOICE_STRIDE+0x2c8;
    const types=[1,0,1,2];
    function hitRect(p,rect,opts={}){
        word(p,opts.id??0xffffffff);rect.forEach((v,i)=>word(p+4+i*4,v));
        (opts.clip??[0,0,640,480]).forEach((v,i)=>word(p+0x14+i*4,v));
        byte(p+0x38,opts.clip?1:0);byte(p+0x39,0);
        word(p+0x24,0);word(p+0x28,0);word(p+0x2c,opts.rotation??0);
        word(p+0x30,0);word(p+0x34,0);word(p+0x3c,opts.mask??0);
    }
    for(const [i,t] of types.entries()){
        word(CHOICES+i*CHOICE_STRIDE+0x2a8,t);
        hitRect(buttonPtr(i),[10,20+i*80,110,60+i*80]);
    }
    hitRect(buttonPtr(2),[20,180,120,220],{clip:[30,160,100,200],mask:0x7abc1234});
    hitRect(OTHER_BUTTON,[200,300,250,350],{id:80});
    word(BUTTON_STATE,0xffffffff);word(BUTTON_STATE+0xc,0);byte(BUTTON_STATE+0x29,0);byte(BUTTON_STATE+0x2a,0);
    word(POINT,70);word(POINT+4,190);
    byte(SYSTEM+0x199,1);word(WINDOW+0x1b68,SURFACE);
    word(WINDOW+0x90+0x1a48,QUEUE);word(WINDOW+0x90+0x1a4c,QUEUE+16);
    word(PROC+0x158,VECTOR);word(PROC+0x15c,VECTOR);
    word(PROC+0x160,VECTOR+16*STRIDE);
    const flags=(a,f)=>f.forEach((v,i)=>byte(a+0x140+i,v));
    function proc(type,f=[0,0,0]){word(PROC,type);flags(PROC,f);}
    proc(18);
    const ranges=[[BASE,0x90000],[VECTOR,16*STRIDE],[ARG,0x2000],[SP,0x2000],[WIN,0x1000],
        [DEVICE,0x1000],[SURFACE,0x1000],[QUEUE,0x1000],[OUT,0x1000],[EBP-0x100,0x1000],[KEY_IDS,0x1000],
        [STAGES,0x8fc*4],[CHOICES,0x588*256],[REGISTERED,0x1000],[OTHER_BUTTON,0x1000]];
    if(options.procOne){
        if(options.tornRx||options.gappedRx){
            ranges.push([0x401000,0x63ac00-0x401000,'r-x'],
                        [0x63ad00,0x701000-0x63ad00,'r-x']);
            if(options.tornRx)ranges.push([0x63ac00,0x100,'rwx']);
        }else ranges.push([0x401000,0x300000,options.writableText?'rwx':'r-x']);
    }
    const Process={platform:'windows',arch:'ia32',pointerSize:4,
        mainModule:{base:ptr(0x400000),size:0x4c11000,path:PATH},
        findRangeByAddress:a=>{const n=a.toUInt32(),r=ranges.find(([p,s])=>p<=n&&n<p+s);
            return r ? {base:ptr(r[0]),size:r[1],protection:r[2]||'rw-'}:null;}};
    if(!options.noTagApi)Process.getModuleByName=name=>{
        assert.equal(name,'user32.dll');return {getExportByName:fn=>{
            assert.equal(fn,'GetMessageExtraInfo');return ptr(0x30000000);
        }};
    };
    Object.assign(Process,options.process||{});
    const v={ptr,Process,rpc:{},Date:{now:()=>now},
        NativeFunction:function(address,kind,args,abi){
            assert.equal(address.toUInt32(),0x30000000);assert.equal(kind,'uint');
            assert.equal(args.length,0);assert.equal(abi,'stdcall');
            return ()=>extraInfo;
        },
        Interceptor:{attach(p,f){const a=p.toUInt32();hooks.set(a,f);
            if(options.failAttach===a) {hooks.delete(a);throw Error('generated attach failure');}
            return {detach:()=>hooks.delete(a)};},flush(){
                ++flushes;
                if((options.optionalFlushFailure&&hooks.size>25)||flushes===options.optionalFlushFailureAt)
                    throw Error('generated optional flush failure');
            }}};
    if(options.procOne&&!options.noInstructionAPI) {
        const map=new Map(),reg=x=>({type:'reg',size:4,value:x}),
            imm=n=>({type:'imm',size:4,value:{toNumber:()=>n}}),
            mem=(disp,base)=>({type:'mem',size:4,value:{disp,base}}),
            add=(a,len,mnemonic,...operands)=>map.set(a,{address:ptr(a),next:ptr(a+len),mnemonic,operands});
        // Independent generated x86 source. Only the loader rooted in
        // the verified proc pointer may isolate numeric type 1.
        if(options.noTypeLoad){
            add(0x63a4b9,5,'mov',reg('eax'),imm(1));
            add(0x63a4be,2,'nop');
        }else if(options.liveSeed){
            add(0x63a4b9,5,'nop');
            add(0x63a4be,2,'mov',reg('eax'),mem(0,'eax'));
        }else{
            add(0x63a4b9,5,'mov',reg('eax'),mem(0xaeca94));
            add(0x63a4be,2,'mov',reg('eax'),mem(0,'eax'));
        }
        add(0x63a4c0,2,'test',reg('eax'),reg('eax'));
        add(0x63a4c2,2,'je',imm(0x63a4f0));
        add(0x63a4c4,3,'cmp',reg('eax'),imm(1));
        add(0x63a4c7,2,'jne',imm(0x63a4e0));
        add(0x63a4c9,1,'push',reg('ebx'));
        add(0x63a4ca,5,'call',imm(options.nonTextTarget?0x401:0x650010));
        add(0x63a4cf,1,'ret');add(0x63a4e0,1,'ret');add(0x63a4f0,1,'ret');
        if(options.nearSourceEnd){
            add(0x63a4b9,5,'jmp',imm(0x63b648));
            add(0x63b648,1,'ret');
        }

        if(options.type20) {
            map.clear();
            const start=0x63a470, creator=0x63a495, loop=0x63a4b9;
            add(start,6,'nop');add(start+6,5,'jmp',imm(creator));
            add(creator,5,'call',imm(options.wrongType20Creator?0x650010:0x689ef0));
            add(creator+5,1,'ret');
            add(loop,5,'mov',reg('eax'),mem(0xaeca94));
            add(loop+5,2,'mov',reg('eax'),mem(0,'eax'));
            add(loop+7,3,'cmp',reg('eax'),imm(options.wrongType20Branch?19:20));
            add(loop+10,2,'jne',imm(loop+18));
            add(loop+12,5,'call',imm(options.wrongType20Consumer?0x650010:0x64e820));
            add(loop+17,1,'ret');add(loop+18,1,'ret');
            if(options.type20Preamble){
                for(const at of [loop+5,loop+7,loop+10,loop+12,loop+17,loop+18])map.delete(at);
                add(loop,5,'nop');add(loop+5,2,'test',reg('ecx'),reg('ecx'));
                add(loop+7,2,'je',imm(loop+0x30));add(loop+0x30,1,'ret');
                const dst=reg('eax'),src=mem(0,'esi');
                if(!options.type20NoTypeMetadata)Object.assign(dst,{access:'w'}),Object.assign(src,{access:'r'});
                add(loop+9,2,'mov',dst,src);
                if(!options.type20NoTypeMetadata)
                    Object.assign(map.get(loop+9),{regsAccessed:{read:['esi'],written:['eax']},groups:[]});
                add(loop+11,3,'cmp',reg('eax'),imm(20));
                add(loop+14,2,'jne',imm(loop+22));
                add(loop+16,5,'call',imm(0x64e820));
                add(loop+21,1,'ret');add(loop+22,1,'ret');
            }
        }
        if(options.type20Helper){
            // Generated scheduler where the isolated type-20 handler has a
            // real direct prelude CALL before its ordinary input consumer.
            // All addresses are fixture-only; no original instructions.
            map.clear();
            const start=0x63a470,creator=0x63a495,loop=0x63a4b9;
            add(start,6,'nop');add(start+6,5,'jmp',imm(creator));
            add(creator,5,'call',imm(0x689ef0));add(creator+5,1,'ret');
            const root=(at,pollTarget=0x64e820,branchTarget=null)=>{
                const dst={...reg('eax'),access:'w'},src={...mem(0,'esi'),access:'r'};
                add(at,2,'mov',dst,src);
                Object.assign(map.get(at),{regsAccessed:{read:['esi'],written:['eax']},groups:[]});
                add(at+2,3,'cmp',reg('eax'),imm(20));
                add(at+5,2,'jne',imm(branchTarget??at+18));
                add(at+7,5,'call',imm(0x650010));
                add(at+12,5,'call',imm(pollTarget));
                add(at+17,1,'ret');add(at+18,1,'ret');
            };
            // A second entry into the same candidate call is foreign; a
            // skipped call is unreachable; two type roots are ambiguous.
            if(options.type20Helper==='ambiguous'){
                add(loop,2,'test',reg('ecx'),reg('ecx'));
                add(loop+2,2,'je',imm(loop+0x30));
                root(loop+4);root(loop+0x30);
            }else{
                root(loop,options.type20Helper==='wrongTarget'?0x650020:0x64e820,
                    options.type20Helper==='foreign'?loop+12:null);
                if(options.type20Helper==='unreachable'){
                    add(loop+12,2,'jmp',imm(loop+24));
                    add(loop+14,5,'call',imm(0x64e820));add(loop+19,1,'ret');
                    add(loop+24,1,'ret');
                }
                if(options.type20Helper==='indirect'){
                    add(loop+12,2,'jmp',reg('eax'));
                    add(loop+14,5,'call',imm(0x64e820));add(loop+19,1,'ret');
                }
                if(options.type20Helper==='bounds'){
                    // Another possible route leaves the admitted scheduler.
                    add(loop+18,5,'jmp',imm(0x650020));
                }
                if(options.type20Helper==='localCall'){
                    // A foreign local CALL can enter the same native site.
                    // The bounded walk does not follow or model such calls.
                    add(loop+18,5,'call',imm(loop+12));add(loop+23,1,'ret');
                }
                if(options.type20Helper==='foreignIndirect'){
                    add(loop+18,2,'call',reg('eax'));add(loop+20,1,'ret');
                }
                if(options.type20Helper==='interior'){
                    add(loop+18,2,'jmp',imm(loop+13));
                    add(loop+13,1,'ret'); // interior alternate decoder entry
                }
            }
            for(const i of map.values())if(!i.regsAccessed&&!['jmp','call','je','jne','ret'].includes(i.mnemonic))
                Object.assign(i,{regsAccessed:{read:[],written:i.mnemonic==='cmp'||i.mnemonic==='test'?['eflags']:[]},groups:[]});
        }
        if(options.effectPrelude){
            map.clear();
            const at=0x63a4b9, written=options.badEffectMetadata?[]:['edx'];
            add(at,2,'bswap',{...reg('edx'),access:'rw'});
            Object.assign(map.get(at),{regsAccessed:{read:['edx'],written},groups:[]});
            add(at+2,5,'mov',reg('eax'),mem(0xaeca94));
            add(at+7,2,'mov',reg('eax'),mem(0,'eax'));
            add(at+9,3,'cmp',reg('eax'),imm(1));
            add(at+12,2,'jne',imm(at+20));
            add(at+14,5,'call',imm(0x650010));
            add(at+19,1,'ret');add(at+20,1,'ret');
        }
        if(options.movapsPrelude){
            map.clear();
            const at=0x63a4b9,dst={type:'reg',size:16,value:'xmm0',access:'w'},
                src={type:'mem',size:16,value:{disp:0x500000,scale:1},access:'r'};
            add(at,7,'movaps',dst,src);
            Object.assign(map.get(at),{regsAccessed:{read:[],written:['xmm0']},groups:['sse1']});
            if(options.movapsMutate)options.movapsMutate(map.get(at));
            add(at+7,5,'mov',reg('eax'),mem(0xaeca94));
            add(at+12,2,'mov',reg('eax'),mem(0,'eax'));
            add(at+14,3,'cmp',reg('eax'),imm(1));
            add(at+17,2,'jne',imm(at+25));
            add(at+19,5,'call',imm(0x650010));
            add(at+24,1,'ret');add(at+25,1,'ret');
        }

        if(options.branchPrelude){
            map.clear();
            const at=0x63a4b9,fall=at+9,taken=options.overlapBranch?fall+2:at+0x30;
            add(at,5,'nop');add(at+5,2,'test',reg('ecx'),reg('ecx'));
            add(at+7,2,'je',imm(taken));
            for(const [base,target] of [[fall,0x650010],[taken,0x650020]]){
                add(base,5,'mov',reg('eax'),mem(0xaeca94));
                add(base+5,2,'mov',reg('eax'),mem(0,'eax'));
                add(base+7,3,'cmp',reg('eax'),imm(1));
                add(base+10,2,'jne',imm(base+18));
                add(base+12,5,'call',imm(target));
                add(base+17,1,'ret');add(base+18,1,'ret');
            }
            if(options.branchNoType)add(fall,5,'nop'),add(fall+5,2,'nop');
        }

        if(options.directPrelude){
            map.clear();
            const at=0x63a4b9, first=at+10, second=0x63a495;
            add(at,5,'nop');add(at+5,2,'test',reg('ecx'),reg('ecx'));
            add(at+7,2,'je',imm(at+0x40));add(at+0x40,1,'ret');
            add(at+9,1,'stosb'); // unrelated unmodelled instruction
            add(0x63a470,6,'nop');add(0x63a476,5,'jmp',imm(second));
            for(const [load,role,target] of [[first,'esi',0x650010],[second,'ecx',0x650020]]){
                const src={...mem(role==='esi'?0:0x67470,role),access:'r'},
                    dst={...reg('eax'),access:'w'};
                add(load,role==='esi'?2:6,'mov',dst,src);
                Object.assign(map.get(load),{regsAccessed:{read:[role],written:['eax']},groups:[]});
                const cmp=load+(role==='esi'?2:6);
                add(cmp,3,'cmp',reg('eax'),imm(1));add(cmp+3,2,'jne',imm(cmp+11));
                add(cmp+5,5,'call',imm(target));add(cmp+10,1,'ret');add(cmp+11,1,'ret');
            }
            if(options.directMutate)options.directMutate(map,first,second);
        }
        const scratchBase=0x31000000, originalBase=0x63a470, originalEnd=0x63b657;
        if(options.diskSource){
            const code=new Array(originalEnd-originalBase).fill(0x90);
            for(const [at,h] of Object.entries(CODE)){
                if(+at>=originalBase&&+at+h.length/2<=originalEnd)
                    Buffer.from(h,'hex').forEach((x,j)=>code[+at-originalBase+j]=x);
            }
            const at=0x63a4b9;
            if(options.effectPrelude){
                // Independent synthetic instruction bytes; only the actual
                // decoded relative control operands are used by fileDecoder.
                Buffer.from('0fca a194caae00 8b00 83f801'.replace(/ /g,''),'hex')
                    .forEach((b,j)=>code[at-originalBase+j]=b);
            }
            if(options.movapsPrelude){
                // Public synthetic legacy MOVAPS xmm0,[aligned generated
                // address], followed by the generated native proc load.
                Buffer.from('0f280500005000 a194caae00 8b00 83f801'.replace(/ /g,''),'hex')
                    .forEach((b,j)=>code[at-originalBase+j]=b);
            }
            const relatives=options.type20Helper?
                [...map.values()].flatMap(i=>{
                    const at=i.address.toUInt32(),len=i.next.toUInt32()-at, op=i.operands[0];
                    if(op&&op.type==='imm'&&['jmp','call','je','jne'].includes(i.mnemonic))
                        return [[at,({jmp:len===2?0xeb:0xe9,call:0xe8,je:0x74,jne:0x75})[i.mnemonic],
                            op.value.toNumber(),len]];
                    if(['jmp','call'].includes(i.mnemonic)&&op&&op.type==='reg'){
                        code[at-originalBase]=0xff;code[at-originalBase+1]=i.mnemonic==='jmp'?0xe0:0xd0;
                    }
                    return [];
                }):
                options.type20?
                [[0x63a476,0xe9,0x63a495,5],
                 [0x63a495,0xe8,options.wrongType20Creator?0x650010:0x689ef0,5],
                 ...(options.type20Preamble?[[at+7,0x74,at+0x30,2],[at+14,0x75,at+22,2],
                     [at+16,0xe8,0x64e820,5]]:[[at+10,0x75,at+18,2],
                     [at+12,0xe8,options.wrongType20Consumer?0x650010:0x64e820,5]])]:
                options.directPrelude?[[at+7,0x74,at+0x40,2],[0x63a476,0xe9,0x63a495,5],
                [at+15,0x75,at+23,2],[at+17,0xe8,0x650010,5],
                [0x63a49e,0x75,0x63a4a6,2],[0x63a4a0,0xe8,0x650020,5]]:
                options.branchPrelude?[[at+7,0x74,at+0x30,2],
                ...[at+9,at+0x30].flatMap((base,i)=>[[base+10,0x75,base+18,2],
                    [base+12,0xe8,0x650010+i*0x10,5]])]:
                options.movapsPrelude?[[at+17,0x75,at+25,2],[at+19,0xe8,0x650010,5]]:
                options.effectPrelude?[[at+12,0x75,at+20,2],[at+14,0xe8,0x650010,5]]:
                [[0x63a4c2,0x74,0x63a4f0,2],[0x63a4c7,0x75,0x63a4e0,2],
                 [0x63a4ca,0xe8,options.nonTextTarget?0x401:0x650010,5]];
            for(const [a,b,target,len] of relatives){
                const disp=target-a-len;
                code[a-originalBase]=b;
                for(let j=1;j<len;j++)code[a-originalBase+j]=(disp>>>(8*(j-1)))&255;
            }
            if(options.diskWrongRel)code[0x63a4c2-originalBase+1]^=1;
            if(options.nearSourceEnd){
                const disp=0x63b648-0x63a4b9-5;
                code[0x63a4b9-originalBase]=0xe9;
                for(let j=1;j<5;j++)code[0x63a4b9-originalBase+j]=(disp>>>(8*(j-1)))&255;
            }
            bytes(originalBase,code);
            if(options.diskMismatch)byte(0x63a4ca,options.type20?0x91:0x90);
            diskWindow={start:0x401000,end:0x701000,code};
            if(options.type20)diskWindow.raw={offset:options.type20External==='badLayout'?0x500:0x400,size:0x300000};
            if(options.type20External){
                const callBytes=at=>{
                    const raw=Buffer.alloc(5);
                    raw[0]=0xe8;raw.writeInt32LE(0x689ef0-at-5,1);
                    return raw;
                };
                const outside=[0x501040,0x501080];
                for(const at of outside)bytes(at,callBytes(at));
                if(options.type20External==='badLive')byte(outside[0],0x90);
                v.File=class {
                    static SEEK_SET=0;
                    constructor(path,mode){assert.equal(path,PATH);assert.equal(mode,'rb');}
                    seek(offset,whence){assert.equal(whence,0);this.offset=offset;}
                    readBytes(count){
                        assert.equal(count,5);
                        const at=this.offset-0x400+0x401000;
                        assert(outside.includes(at));
                        heldReads.push([this.offset,count]);
                        const raw=callBytes(at);
                        if(options.type20External==='badFile')raw[0]=0x90;
                        return Uint8Array.from(raw).buffer;
                    }
                    close(){}
                };
            }
            if(options.diskBadRange)diskWindow.end=0x63a470;
            if(options.diskBadPin)diskWindow.code=code.map((b,i)=>i===options.diskBadPin-originalBase?b^1:b);
            if(options.diskFailure)diskWindow={reason:options.diskFailure};
            v.Memory={alloc:n=>{
                assert.equal(n,code.length);
                return {toUInt32:()=>scratchBase,writeByteArray:data=>assert.deepEqual(Array.from(data),code)};
            }};
        }
        v.Instruction={parse:p=>{
            const at=p.toUInt32(), disk=at>=scratchBase&&at<scratchBase+originalEnd-originalBase,
                a=disk?at-scratchBase+originalBase:at;
            if(a<originalBase||a+16>originalEnd){pastSourceBound++;throw Error('outside decoder input');}
            const i=map.get(a);if(!i||options.noSourceDecode&&!disk)throw Error('generated undecoded source');
            if(!disk)return i;
            const relocated=i.operands.map(o=>({...o}));
            if(['je','jne','jmp','call'].includes(i.mnemonic)&&relocated[0].type==='imm'){
                const target=relocated[0].value.toNumber()-originalBase+scratchBase;
                relocated[0]={...relocated[0],value:{toNumber:()=>target>>>0}};
            }
            return {...i,address:ptr(at),next:ptr(at+i.next.toUInt32()-a),operands:relocated};
        }};
    }
    vm.createContext(v);vm.runInContext(SOURCE,v);
    const api=v.rpc.exports;
    const plain=o=>JSON.parse(JSON.stringify(o));
    function call(at,r,regs={},thread=11) {
        const h=hooks.get(at);assert(h);
        const inv={threadId:thread,returnAddress:ptr(r),context:Object.fromEntries(
            Object.entries({eax:0,ebx:0,ecx:0,edx:0,esi:0,edi:0,ebp:0,esp:SP,...regs}).map(([k,n])=>[k,ptr(n)]))};
        if(typeof h==='function'){h.call(inv);return ()=>{};}
        h.onEnter.call(inv);return (value=0)=>h.onLeave.call(inv,ptr(value));
    }
    function scheduler(thread=11,receiver=BASE){return call(0x63a470,0x639934,{ecx:receiver},thread);}
    function nativePush(type,caller,opts={}) {
        const f=opts.flags||[0,0,0], before=u32(PROC), end=u32(PROC+0x15c);
        word(ARG,type);flags(ARG,f);
        const close=call(0x689ef0,caller,{esp:ARG-4});
        word(end,before);flags(end,[0,1,2].map(i=>read(PROC+0x140+i,1)[0]));
        word(PROC+0x15c,end+STRIDE);
        word(SP+4,opts.copyArg||ARG);
        const copied=call(0x689fa0,0x689f34);
        proc(type,opts.postFlags||f);copied();
        if(opts.tornDepth)word(PROC+0x15c,end);
        close();
    }
    function nativePop(caller,{inline=false,noDecrement=false,wrongCopy=false}={}) {
        const end=u32(PROC+0x15c), prev=end-STRIDE;
        const finish=inline?()=>{}:call(0x68a050,caller);
        word(SP+4,wrongCopy ? ARG : prev);
        const copied=call(0x689fa0,inline?0x685e4c:0x68a068);
        proc(u32(prev),[0,1,2].map(i=>read(prev+0x140+i,1)[0]));copied();
        if(!noDecrement)word(PROC+0x15c,prev);
        finish();
    }
    function poll({message=false,source='',ok=source?1:0,sourceThread=11,
                   stockRet=1,clear=true,stockValue=2,site,id,wrongOwner=false,args=2,
                   low=false,lowIds,lowMode=1,lowSite,lowThread=11,lowReturn,nativeStock=false}={}) {
        word(SP+4,args);word(SP+8,2);
        const p=call(0x64e820,site??(message?0x686196:0x63aaa4),
            {ecx:wrongOwner?INPUT+4:INPUT,edx:id??(message?0x40a:0x400)});
        let lowClose=()=>{};
        if(low){
            const ids=lowIds|| (message?[13,88]:[1,13,88,0x204]);
            ids.forEach((v,i)=>word(KEY_IDS+i*4,v));
            word(SP+4,KEY_IDS);word(SP+8,KEY_IDS+ids.length*4);
            word(SP+12,KEY_IDS+ids.length*4);word(SP+16,2);word(SP+20,2);
            lowClose=call(0x64e080,lowSite??0x64e957,{ecx:INPUT,edx:lowMode},lowThread);
        }
        if(source){
            const row=source==='enter'?INPUT+0x138+13*0x60:
                source==='primary_pointer'?INPUT+0x10:
                INPUT+0x138+88*0x60;
            if(!nativeStock){word(row+4,1);word(row+8,1);word(row+0xc,stockValue);}
            const used=call(0x6c9590,0x64e23d,{ecx:row},sourceThread);
            if(clear){word(row+4,0);word(row+8,0);word(row+0xc,0);}
            used(stockRet);
        }
        lowClose(lowReturn??ok);p(ok);
    }
    const message=(value,opts={})=>{const close=call(0x6860e0,opts.site??0x685f0b,{ecx:opts.window??WIN});
        if(!opts.skipPoll)poll({message:true,...opts});close(value);};
    function nativeFrame(opts={}) {
        const r=call(0x61fc70,opts.renderSite??0x656e58,{ecx:opts.window??WINDOW});
        if(!opts.noBackbuffer){
            word(SP+4,OUT);
            const b=call(0x713480,opts.backSite??0x61fce2);
            word(OUT,opts.surface??SURFACE);b(opts.backReturn??OUT);
        }
        if(!opts.noTarget){
            word(SP+4,opts.target??SURFACE);
            const t=call(0x713690,opts.targetSite??0x6203f4);
            t(opts.targetReturn??1);
        }
        const f=call(0x6228b0,opts.compositeSite??0x62067a,{ecx:WINDOW});
        if(!opts.noDraw){
            const d=call(0x7141a0,opts.drawSite??0x6228f6,{ecx:opts.renderer??WINDOW+0x90});
            if(!opts.noEndScene){
                word(EBP-0x4c,opts.endReceiver??WINDOW+0x90);
                byte(EBP-0x45,opts.drawFlag??1);
                call(0x714326,0,{ebp:EBP,eax:opts.endResult??0},opts.endThread??11)();
            }
            d(opts.drawReturn??1);
            if(opts.duplicateDraw){
                const again=call(0x7141a0,0x6228f6,{ecx:WINDOW+0x90});again(1);
            }
        }
        f(opts.compositeReturn??1);
        if(opts.lateTarget){
            word(SP+4,SURFACE);const t=call(0x713690,0x620102);t(1);
        }
        r(opts.renderReturn??1);
    }
    // Independently author actual normal window message→staging edge→transfer.
    // Transfer copies raw held/down/up to the effective bank and clears
    // staging edge flags, as the original native instruction sequence does.
    function enterEvent(down,opts={}){
        const msg=opts.msg??(down?0x100:0x101), key=opts.key??13,
            lp=opts.lp??(down?0x001c0001:0xc01c0001);
        word(SP+4,msg);word(SP+8,key);word(SP+12,lp);extraInfo=opts.tag??0;
        const end=call(0x6bc3c0,0,{ecx:opts.window??WINDOW},opts.thread??11);
        if(!opts.noStage){
            const staged=call(0x6ca6d0,opts.stageSite??0x6bc41f,{},opts.stageThread??11);
            if(!opts.noWrite){
                const r=readRow(RAW_ENTER);
                const after=down?[1,r[1]||1,r[2],r[3]||1]:
                    [0,r[1],r[2]||1,r[3]===1?2:r[3]];
                setRow(RAW_ENTER,opts.raw??after);
            }
            staged();
        }
        end();
    }
    function transfer(opts={}){
        const finish=call(0x6c9b80,opts.site??0x6ca6b1,{ecx:opts.receiver??INPUT},opts.thread??11);
        const r=readRow(RAW_ENTER), before=readRow(EFFECTIVE_ENTER);
        let e=[r[0],0,0,before[3]===2?0:before[3]];
        if(r[1]){e[0]=1;e[1]=1;if(!e[3])e[3]=1;}
        if(r[2]){e[0]=0;e[2]=1;if(e[3]===1)e[3]=2;}
        setRow(EFFECTIVE_ENTER,opts.effective??e);
        setRow(RAW_ENTER,opts.raw??[r[0],0,0,0]);finish();
    }
    function selectStart(opts={}){
        const done=scheduler();
        const start=call(0x6648e0,opts.site??0x552ac3,{ecx:opts.selector??SELECTOR});
        nativePush(15,opts.pushSite??0x66499d);start();
        call(0x6869f0,opts.syncSite??0x63b372)();done();
    }
    function selectSync(opts={}){
        const done=scheduler();call(0x6869f0,opts.site??0x63b372)(opts.value??0);done();
    }
    function registerSelection(opts={}){
        const done=call(0x63c920,opts.resetSite??0x638f88,{ecx:opts.owner??BASE});
        vec(BUTTON_STATE+0x2c,REGISTERED,0,4,64);
        const list=opts.before??[OTHER_BUTTON];
        list.forEach((p,i)=>word(REGISTERED+i*4,p));word(BUTTON_STATE+0x30,REGISTERED+list.length*4);
        if(!opts.noRegister){
            const finish=call(0x616ff0,opts.site??0x63ca5b,{ecx:opts.receiver??SELECTOR-0x4cc});
            list.push(...(opts.slots??[buttonPtr(0),buttonPtr(2)]));
            list.forEach((p,i)=>word(REGISTERED+i*4,p));
            word(BUTTON_STATE+0x30,REGISTERED+list.length*4);finish();
        }
        done(opts.result??1);
    }
    function buttonUpdate(opts={}){
        const u=call(0x691c40,opts.site??0x638fb3,{ecx:opts.receiver??BUTTON_STATE});
        const count=(u32(BUTTON_STATE+0x30)-REGISTERED)/4;
        const list=Array.from({length:count},(_,i)=>u32(REGISTERED+i*4));
        // Native ID assignment precedes actual hit visits. The expected
        // test result is independent of the observer's rectangle logic.
        for(const [i,p] of list.entries())word(p,opts.duplicateId?77:(80+i));
        for(const p of list){
            if(opts.skip===p)continue;
            word(SP+4,opts.wrongPoint?71:u32(POINT));word(SP+8,u32(POINT+4));
            const checked=call(0x6919c0,opts.hitSite??0x691e62,{ecx:p},opts.thread??11);
            checked((opts.hits??[buttonPtr(2)]).includes(p)?1:0);
        }
        const hit=opts.selected??buttonPtr(2);
        word(BUTTON_STATE,list.includes(hit)?u32(hit):0xffffffff);
        word(BUTTON_STATE+0xc,opts.phase??1);byte(BUTTON_STATE+0x29,opts.pressed??0);
        byte(BUTTON_STATE+0x2a,opts.decided??0);u(opts.result??1);
    }
    return {api,hooks,heldReads,type20LiveReads,word,byte,proc,call,scheduler,nativePush,nativePop,poll,message,nativeFrame,
        enterEvent,transfer,setRow,readRow,selectStart,selectSync,registerSelection,buttonUpdate,buttonPtr,hitRect,
        sample:()=>plain(api.sample(null)),live:()=>plain(api.liveSample(null)),arm:(g,h,d,u)=>plain(api.armEnter(g,h,d,u,null)),advance:n=>now+=n,install:()=>api.install(PATH,SHA,diskWindow),pastSourceBound:()=>pastSourceBound};
}
function hardReady(f,caller=0x554168) {
    const done=f.scheduler();f.nativePush(19,caller);f.poll();done();
}
function messageReady(f) {
    let close=f.scheduler();
    f.nativePush(26,0x663ede);f.nativePush(25,0x663f29);close();
    assert.deepEqual(f.sample(),unknown); // reveal is not a key wait
    close=f.scheduler();f.nativePop(0,{inline:true});f.message(0);close();
}
function receipt(scene,generation,source) {
    return {...unknown,native_receipt:{scene,generation,source,attribution:'native_stock_only'}};
}
test('Frida Python exports_sync dispatches the actual camelCase RPC keys',()=>{
    const f=fixture();
    // Python install/sample/close are unchanged; live_sample and arm_enter
    // enter the script as liveSample and armEnter in the pinned binding.
    assert.deepEqual(Object.keys(f.api).sort(),['armEnter','close','install','liveSample','sample']);
    assert.deepEqual(f.live(),{view:unknown,visit:0,enter_gate:null,native_proc:null,native_proc1:null});
    assert.equal(f.arm(1,HWND,123,456),null); // no observed and armed native wait
});
test('closed native proc reports actual unmapped creation and preattached wait without portable actions',()=>{
    const f=fixture();assert(f.install());
    let d=f.scheduler();f.nativePush(14,0x6645fc);d();
    const first=f.live();assert.deepEqual(first.view,unknown);
    assert.deepEqual(first.native_proc,{type:14,visit:1,origin:'unmapped',generation:0});
    assert.deepEqual(f.live().native_proc,first.native_proc);
    d=f.scheduler();d();
    assert.deepEqual(f.live().native_proc,{type:14,visit:2,origin:'unmapped',generation:0});
    assert.equal(f.arm(1,HWND,123,456),null);
    // A replacement with the same native type/stack depth outside the
    // closed scheduler cannot borrow the previous visit's provenance.
    f.nativePop(0,{inline:true});f.nativePush(14,0x6645fc);
    assert.equal(f.live().native_proc,null);
    d=f.scheduler();d();assert.deepEqual(f.live().native_proc,{type:14,visit:3,origin:'unmapped',generation:0});
    f.advance(1001);assert.equal(f.live().native_proc,null);
    const attached=fixture();
    attached.proc(19);attached.word(VECTOR,18);attached.word(PROC+0x15c,VECTOR+STRIDE);
    assert(attached.install());d=attached.scheduler();attached.poll();d();
    assert.deepEqual(attached.live().native_proc,{type:19,visit:1,origin:'unwitnessed',generation:0});
    assert.deepEqual(attached.live().view,unknown);
    const actual=fixture();assert(actual.install());hardReady(actual);
    assert.deepEqual(actual.live().native_proc,{type:19,visit:1,origin:'known',generation:1});
    actual.call(0x64eed0,0x6b1730,{ecx:BASE})();assert.equal(actual.live().native_proc,null);
    const torn=fixture();assert(torn.install());d=torn.scheduler();
    torn.nativePush(19,0x554168,{tornDepth:true});d();
    assert.equal(torn.live().native_proc,null);
});
test('type-1 native source is isolated by actual proc-type loads and witnessed in the closed scheduler',()=>{
    const f=fixture({procOne:true});assert(f.install());assert(!f.hooks.has(0x63a4b9));
    // A preattached, unrecognized native proc remains non-actionable.
    // The generated source uses a real type load and two comparisons;
    // native marker execution is supplied independently.
    f.proc(1);
    let done=f.scheduler();
    assert(f.hooks.has(0x63a4ca));f.call(0x63a4ca,0,{},12)();done();
    const first=f.live();assert.deepEqual(first.view,unknown);
    assert.deepEqual(first.native_proc1,{load:0x63a4be,branch:0x63a4c7,handler:0x63a4c9,
        site:0x63a4ca,target:0x650010,reason:'call',hit:false});
    done=f.scheduler();f.call(0x63a4ca,0)();done();
    assert.deepEqual(f.live().native_proc1,{...first.native_proc1,hit:true});
    assert.equal(f.live().native_proc.type,1);
    assert.equal(f.arm(1,HWND,123,456),null);
    f.advance(1001);assert.equal(f.live().native_proc1,null);
});
test('type-1 probe refuses constant guesses, non-text targets, wrong proc and writable source',()=>{
    const f=fixture({procOne:true,noTypeLoad:true});assert(f.install());f.proc(1);
    let done=f.scheduler();f.call(0x63a4b9,0)();done();
    assert.equal(f.live().native_proc1.handler,0);
    assert.equal(f.live().native_proc1.reason,'call_before');assert(!f.hooks.has(0x63a4ca));
    const other=fixture({procOne:true});assert(other.install());other.proc(2);
    done=other.scheduler();other.call(0x63a4ca,0)();done();assert.equal(other.live().native_proc1,null);
    const writable=fixture({procOne:true,writableText:true});assert(writable.install());
    assert(!writable.hooks.has(0x63a4b9));
    const target=fixture({procOne:true,nonTextTarget:true});assert(target.install());target.proc(1);
    done=target.scheduler();
    assert(!target.hooks.has(0x63a4ca));target.call(0x63a4c9,0)();done();
    const r=target.live().native_proc1;
    assert.equal(r.target,0);assert.equal(r.reason,'indirect');assert.equal(r.hit,true);
    const live=fixture({procOne:true,liveSeed:true});assert(live.install());live.proc(1);
    assert(live.hooks.has(0x63a4b9));done=live.scheduler();
    live.call(0x63a4b9,0,{eax:PROC})();live.call(0x63a4ca,0)();done();
    assert.equal(live.live().native_proc1.hit,true); // exact live proc pointer seed
});
test('a closed actual type 1 retains static source even without an inner-loop callback, never a fabricated hit',()=>{
    const expected=(reason)=>({load:0,branch:0,handler:0,site:0,target:0,reason,hit:false});
    for(const [options,reason] of [
        [{procOne:true,noInstructionAPI:true},'source_api'],
        [{procOne:true,writableText:true},'source_section'],
        [{procOne:true,noSourceDecode:true},'source_decode']
    ]){
        const f=fixture(options);assert(f.install());assert(!f.hooks.has(0x63a4b9));f.proc(1);
        f.scheduler()();assert.deepEqual(f.live().native_proc1,expected(reason));
        assert.equal(f.live().native_proc.type,1);assert.deepEqual(f.live().view,unknown);
        assert.equal(f.arm(1,HWND,123,456),null);
        f.proc(2);f.scheduler()();assert.equal(f.live().native_proc1,null);
    }
    const partial=fixture({procOne:true,noTypeLoad:true});
    assert(partial.install());partial.proc(1);partial.scheduler()();
    assert.equal(partial.live().native_proc1.reason,'call_before');
    assert.equal(partial.live().native_proc1.handler,0);
    assert.equal(partial.live().native_proc1.hit,false);

    const live=fixture({procOne:true,liveSeed:true});assert(live.install());live.proc(1);
    live.scheduler()();assert.equal(live.live().native_proc1.reason,'condition');
    assert.equal(live.live().native_proc1.hit,false);
    const done=live.scheduler();live.call(0x63a4b9,0,{eax:PROC})();live.call(0x63a4ca,0)();done();
    assert.equal(live.live().native_proc1.hit,true);

    // Entry and final closed native type can differ. Static facts are
    // independent of that runtime transition and cannot borrow its hit.
    const late=fixture({procOne:true});assert(late.install());late.proc(2);
    const ended=late.scheduler();late.proc(1);ended();
    assert.equal(late.live().native_proc1.reason,'call');
    assert.equal(late.live().native_proc1.hit,false);
});
test('held exact file source relocates direct branches independently, and only equal RX live text permits a marker',()=>{
    const expected={load:0x63a4be,branch:0x63a4c7,handler:0x63a4c9,
        site:0x63a4ca,target:0x650010,reason:'call',hit:false};
    for(const options of [{writableText:true},{diskMismatch:true},{tornRx:true},{gappedRx:true}]){
        const f=fixture({procOne:true,diskSource:true,noSourceDecode:true,...options});
        assert(f.install());f.proc(1);f.scheduler()();
        assert.deepEqual(f.live().native_proc1,expected);
        assert(!f.hooks.has(0x63a4ca));assert.deepEqual(f.live().view,unknown);
        assert.equal(f.arm(1,HWND,123,456),null);
    }
    const exact=fixture({procOne:true,diskSource:true,noSourceDecode:true});assert(exact.install());
    exact.proc(1);let done=exact.scheduler();exact.call(0x63a4ca,0,{},12)();done();
    assert.deepEqual(exact.live().native_proc1,expected);
    done=exact.scheduler();exact.call(0x63a4ca,0)();done();
    assert.deepEqual(exact.live().native_proc1,{...expected,hit:true});
    const malformed=fixture({procOne:true,diskSource:true,diskBadRange:true,noSourceDecode:true});
    assert(malformed.install());malformed.proc(1);malformed.scheduler()();
    assert.equal(malformed.live().native_proc1.reason,'source_raw');
    assert(!malformed.hooks.has(0x63a4ca));
    const wrong=fixture({procOne:true,diskSource:true,diskWrongRel:true,noSourceDecode:true});
    assert(wrong.install());wrong.proc(1);wrong.scheduler()();
    assert.equal(wrong.live().native_proc1.reason,'decode');
    assert.equal(wrong.live().native_proc1.handler,0);
    assert(!wrong.hooks.has(0x63a4ca));
});
test('renamed unique code section and existing independent source pins identify the same bounded scheduler',()=>{
    for(const diskSource of [false,true]){
        const f=fixture({procOne:true,renamedCode:true,diskSource,noSourceDecode:diskSource});
        assert(f.install());f.proc(1);let done=f.scheduler();
        assert(f.hooks.has(0x63a4ca));f.call(0x63a4ca,0)();done();
        assert.equal(f.live().native_proc1.handler,0x63a4c9);
        assert.equal(f.live().native_proc1.target,0x650010);
        assert.equal(f.live().native_proc1.hit,true);
    }
    // Every known source span within the approved scheduler window must
    // agree independently; a valid technical file section is not enough.
    for(const at of Object.keys(CODE).map(Number).filter(a=>a>=0x63a470&&a+CODE[a].length/2<=0x63b657)){
        const bad=fixture({procOne:true,diskSource:true,diskBadPin:at,noSourceDecode:true});
        assert(bad.install());bad.proc(1);bad.scheduler()();
        assert.equal(bad.live().native_proc1.reason,'source_pin');
        assert.equal(bad.live().native_proc1.handler,0);assert.equal(bad.live().native_proc1.hit,false);
        assert(!bad.hooks.has(0x63a4ca));
    }
    for(const reason of ['source_header','source_image','source_section','source_raw']){
        const refused=fixture({procOne:true,diskSource:true,diskFailure:reason,noSourceDecode:true});
        assert(refused.install());refused.proc(1);refused.scheduler()();
        assert.deepEqual(refused.live().native_proc1,{load:0,branch:0,handler:0,site:0,target:0,reason,hit:false});
        assert.deepEqual(refused.live().view,unknown);
    }
    const liveBad=fixture({procOne:true,renamedCode:true,badLiveRaw:true});
    assert(liveBad.install());liveBad.proc(1);liveBad.scheduler()();
    assert.equal(liveBad.live().native_proc1.reason,'source_section');
    assert(!liveBad.hooks.has(0x63a4ca));
});
test('optional source marker attachment or final flush failure preserves all twenty-five ordinary hooks',()=>{
    for(const options of [
        {failAttach:0x63a4ca},
        {optionalFlushFailure:true},
        {liveSeed:true,failAttach:0x63a4b9},
    ]){
        const f=fixture({procOne:true,diskSource:true,...options});
        assert(f.install());assert.equal(f.hooks.size,25);
        f.proc(1);f.scheduler()();
        assert.equal(f.live().native_proc1.reason,options.liveSeed?'condition':'call');
        assert.equal(f.live().native_proc1.hit,false);
        assert.deepEqual(f.live().view,unknown);
        assert.equal(f.arm(1,HWND,123,456),null);
    }
    const later=fixture({procOne:true,diskSource:true,liveSeed:true,optionalFlushFailureAt:3});
    assert(later.install());assert.equal(later.hooks.size,26);later.proc(1);
    const done=later.scheduler();later.call(0x63a4b9,0,{eax:PROC})();done();
    assert.equal(later.hooks.size,26);assert(!later.hooks.has(0x63a4ca));
    assert.equal(later.live().native_proc1.reason,'call');
    assert.equal(later.live().native_proc1.hit,false);assert.deepEqual(later.live().view,unknown);
});
test('the pinned decoder never receives its sixteen-byte lookahead beyond the approved source window',()=>{
    for(const diskSource of [false,true]){
        const f=fixture({procOne:true,diskSource,nearSourceEnd:true});assert(f.install());
        f.proc(1);f.scheduler()();
        assert.equal(f.pastSourceBound(),0);
        assert.equal(f.live().native_proc1.reason,'decode');
        assert.equal(f.live().native_proc1.handler,0);assert.equal(f.live().native_proc1.hit,false);
    }
});
test('exact admission, reject wrong digest, path, architecture and source span; detach partial installation',()=>{
    const a=fixture();assert.equal(a.api.install(PATH,'0'.repeat(64),null),false);
    assert.equal(a.api.install('C:\\other\\SiglusEngine.exe',SHA,null),false);
    assert.equal(a.install(),true);assert.equal(a.hooks.size,25);
    assert.equal(a.api.close(null),true);assert.equal(a.hooks.size,0);
    for (const options of [{badSite:0x55414b},{badSite:0x714326},{process:{arch:'x64'}},{failAttach:0x6860e0}]){
        const f=fixture(options);assert.equal(f.install(),false);assert.equal(f.hooks.size,0);
    }
});
test('hard wait creation, actual Enter stock cleared and ordinary pop closes same origin',()=>{
    const f=fixture();assert(f.install());hardReady(f);
    assert.deepEqual(f.sample(),{...unknown,scope:'hard_decide',generation:1});
    const done=f.scheduler();f.poll({source:'enter'});f.nativePop(0x63af8f);done();
    assert.deepEqual(f.sample(),receipt('hard_decide',1,'enter'));
    const next=f.scheduler();f.nativePush(19,0x554168);f.poll();next();
    assert.equal(f.sample().generation,2);
    assert.equal(f.sample().native_receipt.generation,1); // never a receipt for the new wait
});
test('hard pointer stock admitted only from actual DECIDE helper',()=>{
    const f=fixture();assert(f.install());hardReady(f);
    const done=f.scheduler();f.poll({source:'primary_pointer'});f.nativePop(0x63af8f);done();
    assert.deepEqual(f.sample(),receipt('hard_decide',1,'primary_pointer'));
});
test('unsupported input command, stale state, skip, alternate controller, wrong physical stock and wrong thread never manufacture a receipt',()=>{
    const scenarios=[
        f=>{f.nativePush(19,0x553db0);f.poll({source:'enter'});f.nativePop(0x63af8f);},
        f=>f.nativePop(0x63af8f), // skip branch with no DECIDE stock
        f=>{f.poll({site:0x63aac3,id:0x209,source:'enter'});f.nativePop(0x63aad3);},
        f=>{f.poll({source:'x'});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',sourceThread:12});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',clear:false});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',stockValue:1});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',stockRet:0});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',ok:0});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',wrongOwner:true});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter',args:1});f.nativePop(0x63af8f);},
        f=>{f.poll({source:'enter'});}, // successful poll but no actual pop
        f=>{f.poll({source:'enter'});f.nativePop(0x63aad3);}, // wrong completion caller
        f=>{f.poll({source:'enter'});f.nativePop(0x63af8f,{noDecrement:true});},
        f=>{f.poll({source:'enter'});f.nativePop(0x63af8f,{wrongCopy:true});},
    ];
    for(const [i,scenario] of scenarios.entries()){
        const f=fixture();assert(f.install());if(i>0)hardReady(f);
        const done=f.scheduler();scenario(f);done();
        assert.equal(f.sample().native_receipt,null,'scenario '+i);
    }
});
test('message wait under reveal then live original keyboard poll and owner pop; distinct semantic domain',()=>{
    const f=fixture();assert(f.install());messageReady(f);
    assert.deepEqual(f.sample(),{...unknown,scope:'message_key_wait',generation:1});
    const done=f.scheduler();f.message(1,{source:'enter'});f.nativePop(0x685fa5);done();
    assert.deepEqual(f.sample(),receipt('message_key_wait',1,'enter'));
});
test('message skip/wheel or no live owner, wrong helper, X, pointer and wrong closure cannot represent Enter consumption',()=>{
    const scenarios=[
        f=>{f.message(1,{skipPoll:true});f.nativePop(0x685fa5);},
        f=>{f.nativePop(0,{inline:true});}, // missing message owner path
        f=>{f.message(1,{source:'enter',site:0x685f10});f.nativePop(0x685fa5);},
        f=>{f.message(1,{source:'enter',window:0});f.nativePop(0x685fa5);},
        f=>{f.message(1,{source:'x'});f.nativePop(0x685fa5);},
        f=>{f.message(1,{source:'primary_pointer'});f.nativePop(0x685fa5);},
        f=>{f.message(0,{source:'enter'});f.nativePop(0x685fa5);},
        f=>{f.message(1,{source:'enter'});f.nativePop(0x63af8f);},
        f=>{f.message(1,{source:'enter'});},
    ];
    for(const [i,scenario] of scenarios.entries()){
        const f=fixture();assert(f.install());messageReady(f);
        const done=f.scheduler();scenario(f);done();
        assert.equal(f.sample().native_receipt,null,'scenario '+i);
    }
});
test('owner reconstruction, wrong stack owner, unverified copy, malformed capacity and stale sample retire evidence',()=>{
    const checks=[
        f=>f.call(0x64eed0,0x6b1730,{ecx:BASE})(),
        f=>f.word(0xaecaac,INPUT+4),
        f=>f.word(PROC+0x160,VECTOR+16*STRIDE+4),
        f=>f.word(PROC+0x15c,VECTOR+2*STRIDE),
        f=>{const d=f.scheduler(11,BASE+4);d();},
        f=>f.advance(1001),
    ];
    for(const [i,alter] of checks.entries()){
        const f=fixture();assert(f.install());hardReady(f);alter(f);
        assert.deepEqual(f.sample(),unknown,'alter '+i);
    }
    for(const opts of [{copyArg:ARG+4},{tornDepth:true},{postFlags:[0,1,0]}]){
        const f=fixture();assert(f.install());const d=f.scheduler();
        f.nativePush(19,0x554168,opts);f.poll();d();assert.deepEqual(f.sample(),unknown);
    }
});

function frame(sequence) {
    return {sequence,layer:'gpu_backbuffer_composite',scope:'scaled_final_composite',
        presentation:'unobserved'};
}
test('normal render completed on actual acquired native GPU backbuffer; independent semantic result',()=>{
    const f=fixture();assert(f.install());f.nativeFrame();
    assert.deepEqual(f.sample(),{...unknown,native_frame:frame(1)});
    hardReady(f);f.nativeFrame();
    assert.deepEqual(f.sample(),{...unknown,scope:'hard_decide',generation:1,native_frame:frame(2)});
    f.nativeFrame({endResult:0x8876086c});
    assert.deepEqual(f.sample(),{...unknown,scope:'hard_decide',generation:1});
    f.nativeFrame();assert.equal(f.sample().native_frame.sequence,3);
    f.advance(1001);assert.deepEqual(f.sample(),unknown);
});
test('wrong/absent target, skipped native queue, EndScene failure and invalid completion cannot claim normal rendered frame',()=>{
    const scenarios=[
        [null,{renderSite:0x6bc54b}], // redraw/Present is not the normal render call
        [null,{window:WINDOW+4}],
        [f=>f.byte(SYSTEM+0x199,0),{}],
        [null,{noBackbuffer:true}], [null,{backSite:0x61fce3}],
        [null,{backReturn:OUT+4}], [null,{surface:0}],
        [null,{noTarget:true}], [null,{target:DEVICE}],
        [null,{targetSite:0x620402}], [null,{targetReturn:0}],
        [f=>f.word(WINDOW+0x1b68,DEVICE),{}],
        [null,{compositeSite:0x62067b}], [null,{noDraw:true}],
        [null,{drawSite:0x6228f7}], [null,{renderer:WINDOW+0x94}],
        [f=>f.word(WINDOW+0x90+0x1a4c,QUEUE),{}],
        [null,{noEndScene:true}], [null,{endResult:0x8876086c}],
        [null,{endReceiver:WINDOW}], [null,{drawFlag:0}], [null,{endThread:12}],
        [null,{drawReturn:0}], [null,{compositeReturn:0}],
        [null,{renderReturn:0}], [null,{duplicateDraw:true}], [null,{lateTarget:true}],
    ];
    for(const [i,[alter,opts]] of scenarios.entries()){
        const f=fixture();assert(f.install());if(alter)alter(f);f.nativeFrame(opts);
        assert.deepEqual(f.sample(),unknown,'frame scenario '+i);
    }
});
test('frame identity cannot survive changed device or owner recreation and detached hook',()=>{
    for(const mutate of [f=>f.word(0x4e35ca0,SURFACE),
        f=>f.word(0xaeca70,WINDOW+4),
        f=>f.call(0x714670,0x64713d,{ecx:0x4e35ca0})(),
        f=>f.call(0x64eed0,0x6b1730,{ecx:BASE})(),
        f=>f.api.close(null)]){
        const f=fixture();assert(f.install());f.nativeFrame();
        assert.deepEqual(f.sample().native_frame,frame(1));mutate(f);
        assert.deepEqual(f.sample(),unknown);
    }
});

test('an observed device mismatch remains retired even when the numeric pointer is reused',()=>{
    const f=fixture();assert(f.install());f.nativeFrame();
    assert.deepEqual(f.sample().native_frame,frame(1));
    f.word(0x4e35ca0,SURFACE);assert.equal(f.sample().native_frame,null);
    f.word(0x4e35ca0,DEVICE);assert.equal(f.sample().native_frame,null);
    f.nativeFrame();assert.deepEqual(f.sample().native_frame,frame(2));
});

test('malformed scheduler-exit snapshot retires the old wait but can witness a newly created wait',()=>{
    const f=fixture();assert(f.install());hardReady(f);
    assert.equal(f.sample().generation,1);
    const broken=f.scheduler();f.word(PROC+0x160,VECTOR+16*STRIDE+4);broken();
    assert.deepEqual(f.sample(),unknown);
    f.word(PROC+0x160,VECTOR+16*STRIDE);
    hardReady(f);assert.deepEqual(f.sample(),{...unknown,scope:'hard_decide',generation:2});
});

function hardEnterReady(f,options={}){
    const done=f.scheduler();f.nativePush(19,0x554168);f.poll({low:true,...options});done();
}
function msgEnterReady(f,options={}){
    let done=f.scheduler();f.nativePush(26,0x663ede);f.nativePush(25,0x663f29);done();
    done=f.scheduler();f.nativePop(0,{inline:true});f.message(0,{low:true,...options});done();
}
function consumeEnter(f,msg=false,opts={}){
    const done=f.scheduler();
    if(msg)f.message(1,{low:true,source:'enter',nativeStock:true,...opts});
    else f.poll({low:true,source:'enter',nativeStock:true,...opts});
    f.nativePop(msg?0x685fa5:0x63af8f);done();
}
test('native Enter eligibility requires exact actual lower poll, live main window and enabled idle key',()=>{
    for(const ready of [hardEnterReady,msgEnterReady]){
        const f=fixture();assert(f.install());ready(f);assert.equal(f.sample().native_enter_ready,true);
        f.byte(PROC+0x38e+13,1);assert.equal(f.sample().native_enter_ready,false);
        f.byte(PROC+0x38e+13,0);f.byte(SYSTEM+0xc9,0);
        assert.equal(f.sample().native_enter_ready,false);
    }
    const invalid=[
        [f=>f.byte(PROC+0x38e+13,1),{}],
        [f=>f.byte(SYSTEM+0xc8,0),{}],[f=>f.byte(SYSTEM+0xc9,0),{}],
        [f=>f.byte(SYSTEM+0xcc,1),{}],[f=>f.byte(MODE_A+0x168,1),{}],
        [f=>f.byte(MODE_B+2,1),{}],[f=>f.word(WINDOW,0),{}],
        [f=>f.word(WINDOW+4,0),{}],[f=>f.setRow(RAW_ENTER,[1,0,0,0]),{}],
        [f=>f.setRow(EFFECTIVE_ENTER,[0,0,1,2]),{}],
        [null,{low:false}],[null,{lowMode:0}],[null,{lowThread:12}],
        [null,{lowSite:0x64e9a6}],[null,{lowIds:[1,88,13,0x204]}],
    ];
    for(const [i,[alter,opt]] of invalid.entries()){
        const f=fixture();assert(f.install());if(alter)alter(f);hardEnterReady(f,opt);
        assert.equal(f.sample().native_enter_ready,false,'eligibility '+i);
    }
});
test('fresh normal Enter down and up through distinct and same native input transfers',()=>{
    for(const message of [false,true])for(const split of [false,true]){
        const f=fixture();assert(f.install());(message?msgEnterReady:hardEnterReady)(f);
        assert.equal(f.sample().native_enter_ready,true);
        f.enterEvent(true);assert.equal(f.sample().native_enter_ready,false);
        f.enterEvent(true,{msg:0x102,noStage:true}); // normal TranslateMessage Enter
        if(split){
            f.transfer();assert.deepEqual(f.readRow(EFFECTIVE_ENTER),[1,1,0,1]);
            // Real wait remains blocked at the next scheduler visit.
            const d=f.scheduler();if(message)f.message(0,{low:true});else f.poll({low:true});d();
            f.transfer();assert.deepEqual(f.readRow(EFFECTIVE_ENTER),[1,0,0,1]);
        }
        f.enterEvent(false);f.transfer();
        assert.deepEqual(f.readRow(EFFECTIVE_ENTER),[0,split?0:1,1,2]);
        consumeEnter(f,message);
        const out=f.sample();
        assert.deepEqual(out.native_receipt,{scene:message?'message_key_wait':'hard_decide',
            generation:1,source:'enter',attribution:'native_window_pair'});
        assert.equal(out.native_enter_ready,false);
    }
});
test('unsupported, contaminated or incomplete Enter event chain never upgrades stock-only receipt',()=>{
    const checks=[
        f=>{}, // no ordinary message at all
        f=>{f.enterEvent(false);f.transfer();}, // release only
        f=>{f.enterEvent(true,{lp:0x401c0001});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true,{window:WINDOW+4});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true,{thread:12});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true,{stageSite:0x5dcc58});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true,{noStage:true});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true,{noWrite:true});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true);f.enterEvent(true,{lp:0x401c0001});f.enterEvent(false);f.transfer();},
        f=>{f.enterEvent(true);f.enterEvent(false,{lp:0x401c0001});f.transfer();},
        f=>{f.enterEvent(true);f.enterEvent(false,{stageThread:12});f.transfer();},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer({site:0x63992d});},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer({effective:[0,0,1,1]});},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer();f.transfer();},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer();f.byte(SYSTEM+0xc9,0);},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer();f.byte(PROC+0x38e+13,1);},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer();f.word(WINDOW+4,HWND+1);},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer();
            f.enterEvent(false,{msg:8,noStage:true});},
        f=>{f.enterEvent(true);f.enterEvent(false);f.transfer();
            f.enterEvent(false,{key:88,noStage:true});},
    ];
    for(const [i,alter] of checks.entries()){
        const f=fixture();assert(f.install());hardEnterReady(f);alter(f);
        // Independently produced accepted stock is still possible; it is
        // not proof of this particular fresh native window-message chain.
        f.setRow(EFFECTIVE_ENTER,[0,1,1,2]);
        consumeEnter(f);
        const r=f.sample().native_receipt;
        assert.equal(r?.attribution,'native_stock_only','edge case '+i);
    }
});

test('focus loss invalidates stale ready flags; nested proc and observed disabled gate retire a parked pair',()=>{
    const f=fixture();assert(f.install());hardEnterReady(f);
    f.enterEvent(false,{msg:8,noStage:true});
    assert.equal(f.sample().native_enter_ready,false);
    const fresh=f.scheduler();f.poll({low:true});fresh();assert.equal(f.sample().native_enter_ready,true);
    for(const alter of [
        g=>{const d=g.scheduler();g.nativePush(25,0x663f29);g.nativePop(0,{inline:true});g.poll({low:true});d();},
        g=>{g.byte(PROC+0x38e+13,1);assert.equal(g.sample().native_enter_ready,false);g.byte(PROC+0x38e+13,0);},
        g=>{g.byte(PROC+0x38e+13,1);const d=g.scheduler();g.poll({low:true});d();g.byte(PROC+0x38e+13,0);},
    ]){
        const g=fixture();assert(g.install());hardEnterReady(g);g.enterEvent(true);g.transfer();alter(g);
        g.enterEvent(false);g.transfer();g.setRow(EFFECTIVE_ENTER,[0,0,1,2]);consumeEnter(g);
        assert.equal(g.sample().native_receipt?.attribution,'native_stock_only');
    }
});

function registeredSelection(f,reg={},update={}){
    f.selectStart();f.registerSelection(reg);f.buttonUpdate(update);f.selectSync();
}
test('actual fresh selector registration keeps sparse original slots and only real native hover qualifies',()=>{
    const f=fixture();assert(f.install());f.selectStart();
    assert.deepEqual(f.sample(),{...unknown,scope:'native_selbtn',generation:1});
    f.registerSelection();f.buttonUpdate();f.selectSync();
    const v=f.sample();
    assert.equal(v.scope,'native_selbtn');assert.equal(v.native_receipt,null);
    assert.deepEqual(v.native_selection,{generation:1,candidate_mask:5,hit_checked_mask:5,
        actual_hit_slot:2,unmapped_slot_count:0,catalog_complete:false,candidates:[
            {slot:0,rect:[10,20,110,60],hit_mode:'rect'},
            {slot:2,rect:[30,180,100,200],hit_mode:'native_complex'},
        ]});
    f.word(POINT,75);assert.equal(f.sample().native_selection.actual_hit_slot,null);
    // A new registration/actual manager scan at a changed point can settle.
    f.registerSelection();f.buttonUpdate({hits:[],selected:OTHER_BUTTON});f.selectSync();
    assert.equal(f.sample().native_selection.actual_hit_slot,null);
    assert.equal(f.sample().native_selection.candidate_mask,5);
});
test('registry or hit source, disabled/read/foreign objects, partial scan and stale owner cannot manufacture selector hover',()=>{
    const scenarios=[
        [null,{noRegister:true},{}],[null,{resetSite:0x638f89},{}],
        [null,{site:0x63ca5c},{}],[null,{receiver:SELECTOR},{}],
        [null,{result:0},{}],
        [f=>f.word(CHOICES+0x2a8,2),{},{}], // registration no longer matches ON set
        [null,{slots:[CHOICES+0x2c8]},{}],
        [null,{slots:[CHOICES+0x2c8,CHOICES+0x2c8]},{}],
        [null,{before:[CHOICES+0x2c8]},{}], // stale ID pointer before source registration
        [null,{}, {site:0x638fb4}],[null,{}, {receiver:BUTTON_STATE+4}],
        [null,{}, {hitSite:0x691dcd}],[null,{}, {wrongPoint:true}],
        [null,{}, {thread:12}],[null,{}, {duplicateId:true}],
        [null,{}, {skip:OTHER_BUTTON}], // incomplete actual hit scan
        [null,{}, {hits:[]}],[null,{}, {selected:OTHER_BUTTON}],
        [null,{}, {phase:2}],[null,{}, {pressed:1}],[null,{}, {decided:1}],
        [null,{}, {result:0}],
    ];
    for(const [i,[alter,reg,upd]] of scenarios.entries()){
        const f=fixture();assert(f.install());if(alter)alter(f);registeredSelection(f,reg,upd);
        const out=f.sample();
        assert.equal(out.native_selection?.actual_hit_slot??null,null,'selector '+i);
        assert.equal(out.native_receipt,null);
    }
    for(const [i,change] of [
        g=>g.word(CHOICES+0x588*2+0x2c8+4,25),
        g=>g.word(CHOICES+0x588*2+0x2c8,999),
        g=>g.word(STAGE_ROOT+0xa4,STAGES+4),
        g=>g.byte(SYSTEM+0xc9,0),g=>g.advance(1001),
        g=>g.enterEvent(false,{msg:8,noStage:true}),
    ].entries()){
        const g=fixture();assert(g.install());registeredSelection(g);
        assert.equal(g.sample().native_selection.actual_hit_slot,2);change(g);
        assert.equal(g.sample().native_selection,null,'stale selector '+i);
    }
});
test('unidentified selector creation, unknown native wait and same-type direct restore do not acquire a catalog',()=>{
    for(const opts of [{site:0x552a6c},{selector:SELECTOR+4},{pushSite:0x6645fc}]){
        const f=fixture();assert(f.install());f.selectStart(opts);f.registerSelection();f.buttonUpdate();f.selectSync();
        assert.deepEqual(f.sample(),unknown);
    }
    const f=fixture();assert(f.install());registeredSelection(f);assert.equal(f.sample().native_selection.actual_hit_slot,2);
    const done=f.scheduler();f.nativePop(0,{inline:true});done();
    assert.equal(f.sample().native_selection,null);
});

test('native slots outside current shared vocabulary remain explicit incomplete, never compress another slot',()=>{
    const f=fixture();assert(f.install());
    f.word(SELECTOR+0xa8,CHOICES+17*CHOICE_STRIDE);
    f.word(SELECTOR+0xac,CHOICES+24*CHOICE_STRIDE);
    for(let i=4;i<17;i++){
        f.word(CHOICES+i*CHOICE_STRIDE+0x2a8,i===16?1:0);
        f.hitRect(f.buttonPtr(i),[300,10,400,40]);
    }
    registeredSelection(f,{slots:[f.buttonPtr(0),f.buttonPtr(2),f.buttonPtr(16)]},
        {hits:[f.buttonPtr(16)],selected:f.buttonPtr(16)});
    const r=f.sample().native_selection;
    assert.equal(r.candidate_mask,5);assert.equal(r.unmapped_slot_count,1);
    assert.deepEqual(r.candidates.map(s=>s.slot),[0,2]);
    assert.equal(r.actual_hit_slot,null);assert.equal(r.catalog_complete,false);
});

test('one-shot local host tags bind actual native ordinary Enter receipt and independent visit generation',()=>{
    for(const message of [false,true])for(const split of [false,true]){
        const f=fixture();assert(f.install());(message?msgEnterReady:hardEnterReady)(f);
        const initial=f.live();assert(initial.visit>0);assert.equal(f.live().visit,initial.visit);
        assert.deepEqual(initial.enter_gate,{hwnd:HWND,thread:11});
        assert.equal(f.arm(1,HWND+1,1234,5678),null);
        const lease=f.arm(1,HWND,1234,5678);
        assert.deepEqual(lease,{attempt:1,hwnd:HWND,thread:11});
        assert.equal(f.arm(1,HWND,2345,6789),null);
        f.enterEvent(true,{tag:1234});f.enterEvent(true,{msg:0x102,noStage:true});
        if(split)f.transfer();
        f.enterEvent(false,{tag:5678});f.transfer();consumeEnter(f,message);
        assert.deepEqual(f.live().view.native_receipt,{scene:message?'message_key_wait':'hard_decide',
            generation:1,source:'enter',attribution:'host_tagged_window_pair',attempt:lease.attempt});
        hardEnterReady(f);const next=f.live();assert(next.visit>initial.visit);
        assert.equal(next.view.generation,2);assert.equal(next.view.native_receipt.attempt,1);
    }
});
test('host tags cannot attribute unarmed, foreign, missing, contaminated or expired native input',()=>{
    const controls=[
        [false,1234,5678],
        [true,1111,5678],[true,1234,1111],[true,0,0],[true,5678,1234],
        [true,1234,5678,f=>f.advance(5001)],
        [true,1234,5678,f=>f.enterEvent(true,{msg:0x100,key:88,noStage:true})],
        [true,1234,5678,f=>f.enterEvent(false,{msg:8,noStage:true})],
    ];
    for(const [i,[armed,down,up,alter]] of controls.entries()){
        const f=fixture();assert(f.install());hardEnterReady(f);
        if(armed)assert(f.arm(1,HWND,1234,5678));
        f.enterEvent(true,{tag:down});f.enterEvent(false,{tag:up});f.transfer();
        if(alter)alter(f);
        consumeEnter(f);
        const r=f.sample().native_receipt;
        assert.notEqual(r?.attribution,'host_tagged_window_pair','tag case '+i);
        assert.equal(r?.attempt,undefined);
    }
    const missing=fixture({noTagApi:true});assert(missing.install());hardEnterReady(missing);
    assert.equal(missing.arm(1,HWND,1234,5678),null);
    assert.equal(missing.live().enter_gate,null);
    const equal=fixture();assert(equal.install());hardEnterReady(equal);
    assert.equal(equal.arm(1,HWND,1234,1234),null);
});


test('decoded register effects preserve only a real subsequent type proof in both live and held source',()=>{
    const at=0x63a4b9;
    for(const diskSource of [false,true]){
        const f=fixture({procOne:true,effectPrelude:true,diskSource,noSourceDecode:diskSource});
        assert(f.install());f.proc(1);let done=f.scheduler();
        f.call(at+14,0,{},12)();done();
        const expected={load:at+7,branch:at+12,handler:at+14,site:at+14,
            target:0x650010,reason:'call',hit:false};
        assert.deepEqual(f.live().native_proc1,expected); // different native thread
        done=f.scheduler();f.call(at+14,0)();done();
        assert.deepEqual(f.live().native_proc1,{...expected,hit:true});
        assert.deepEqual(f.live().view,unknown); // source proof is not an action offer
        const bad=fixture({procOne:true,effectPrelude:true,badEffectMetadata:true,diskSource,
            noSourceDecode:diskSource});
        assert(bad.install());bad.proc(1);bad.scheduler()();
        assert.deepEqual(bad.live().native_proc1,{load:0,branch:0,handler:0,site:at,
            target:0,reason:'opcode_bswap_m1000_or4bd0z',hit:false});
        assert(!bad.hooks.has(at+14));
    }
});

test('unknown conditions require identical isolated type source on every possible route',()=>{
    const p=vm.runInNewContext(PROC_SOURCE+'\nSiglusProcOneSource;',{}), at=p.LOOP, join=at+0x20;
    const r=(value,size=4,access='r')=>({type:'reg',size,value,access}),
        imm=value=>({type:'imm',size:4,value,access:''}),
        m=(disp,base,size=4,access='r')=>({type:'mem',size,value:{disp,base},access}),
        map=new Map(), add=(a,next,mnemonic,operands=[],written=[],groups=[])=>
            map.set(a,{address:a,next,mnemonic,operands,effects:{written,groups}}),
        run=(seeds={})=>JSON.parse(JSON.stringify(p.resolve(map,seeds,a=>a>=0x400000&&a<0x701000)));
    add(at,at+1,'test',[r('ecx'),r('ecx')]);
    add(at+1,at+2,'je',[imm(at+4)]);
    add(at+2,join,'bswap',[r('edx',4,'rw')],['edx']);
    add(at+4,join,'nop');
    add(join,join+1,'mov',[r('eax',4,'w'),m(0xaeca94)]);
    add(join+1,join+2,'movzx',[r('eax',4,'w'),m(0,'eax',1)],['eax']);
    add(join+2,join+3,'cmp',[r('eax'),imm(1)]);
    add(join+3,join+4,'jne',[imm(join+8)]);
    add(join+4,join+5,'call',[imm(0x650010)]);
    add(join+8,join+9,'ret');
    assert.deepEqual(run(),{load:join+1,branch:join+3,handler:join+4,site:join+4,
        target:0x650010,reason:'call'});
    add(at+4,at+5,'ret');
    assert.deepEqual(run(),{load:0,branch:0,handler:0,site:at+1,target:0,reason:'condition'});
    add(at+4,at+5,'jmp',[imm(at+4)]); // one possible route never proves the source
    assert.equal(run().handler,0);assert.equal(run().reason,'condition');
    add(at+4,join,'xchg',[r('eax',4,'rw'),m(0,'esi',4,'rw')],['eax']);
    assert.equal(run({esi:'proc'}).handler,0);assert.equal(run({esi:'proc'}).reason,'condition');
    add(at,join,'xchg',[r('eax',4,'rw'),m(0,'esi',4,'rw')],['eax']);
    assert.equal(run({esi:'proc'}).reason,'write');
    add(at,join,'mov',[m(0,'esi',1,'w'),imm(0)],[]);
    assert.equal(run({esi:'proc'}).reason,'write');
    add(at,join,'stosb',[],['edi']); // implicit memory destination, not a pure data op
    assert.equal(run().reason,'opcode_stosb_m1020_o0');
    add(at,join,'bswap',[r('edx',4,'rw')],['edx'],['jump']);
    assert.equal(run().reason,'opcode_bswap_m2008_or4bd0z');
    add(at,join,'setssbsy',[],[],[]); // not a conditional SETcc
    assert.equal(run().reason,'opcode_setssbsy_m1000_o0');
    add(at,join,'cdq',[],[]); // implicit EDX destination must be present
    assert.equal(run({edx:'proc'}).reason,'opcode_cdq_m1000_o0');
    add(at,join,'cdq',[],['edx']);
    assert.equal(run({edx:'proc'}).reason,'call'); // fresh independent type load later
    add(at,join,'bswap',[r('edx',4,'rw')],['edx']);
    map.get(at).effects=null;assert.equal(run().reason,'opcode_bswap_m0000_or4bd0z');
    add(at,join,'mov',[r('eax',4,'w'),r('cr0')],['eax'],['privilege']);
    assert.equal(run().reason,'opcode_mov_m2001_or4wa0z_r4rx0z');
    // Only the first unmodelled instruction is classified. The mnemonic,
    // operand shapes and complete-write register class contain no values.
    for(const [disp,constant] of [[-4,0x12345678],[-7,0xabcdef01]]){
        add(at,join,'mov',[m(disp,'ebx',1,'w'),imm(constant)]);
        map.get(at).effects=null;
        const unresolved=run();
        assert.deepEqual(unresolved,{load:0,branch:0,handler:0,site:at,target:0,
            reason:'opcode_mov_m0000_om1wb0s_i40n0z'});
    }
    add(at,join,'rep movsd',[{...m(0,'edi',4,'w'),value:{base:'edi',disp:0,segment:'es'}},
        m(-4,'esi',4,'r')],['edi','esi','ecx','eflags']);
    assert.equal(run().reason,'opcode_rep_movsd_m1134_om4wfsz_m4re0s');
    add(at,at+1,'nop');add(at+1,join,'stosb',[],['edi']);
    assert.deepEqual(run(),{load:0,branch:0,handler:0,site:at+1,target:0,
        reason:'opcode_stosb_m1020_o0'});
    // An unresolved branch cannot select a later classification from only
    // one possible path. A real type load before an opcode also retains
    // the old plain reason rather than a new pre-type-load detail.
    add(at,at+1,'test',[r('ecx'),r('ecx')]);
    add(at+1,at+2,'je',[imm(at+4)]);
    add(at+2,join,'stosb',[],['edi']);add(at+4,join,'nop');
    assert.deepEqual(run(),{load:0,branch:0,handler:0,site:at+1,target:0,reason:'condition'});
    add(at,at+1,'mov',[r('eax',4,'w'),m(0xaeca94)]);
    add(at+1,at+2,'mov',[r('eax',4,'w'),m(0,'eax')]);
    add(at+2,join,'stosb',[],['edi']);
    assert.deepEqual(run(),{load:at+1,branch:0,handler:0,site:at+2,target:0,reason:'opcode'});
    // A partial register's decoded write must kill its full pointer alias.
    for(const [name,size] of [['al',1],['ah',1],['ax',2]]){
        add(at,at+1,'mov',[r(name,size,'w'),imm(0)],[name]);
        add(at+1,join+1,'nop');
        const lost=run({eax:'proc'});
        assert.equal(lost.load,0);assert.equal(lost.handler,0);assert.equal(lost.reason,'condition');
    }
    // No preexisting flags may survive an unmodelled write.
    add(at,at+1,'mov',[r('eax',4,'w'),m(0xaeca94)]);
    add(at+1,at+2,'mov',[r('eax',4,'w'),m(0,'eax')]);
    add(at+2,at+3,'cmp',[r('eax'),imm(1)]);
    add(at+3,join+3,'bswap',[r('edx',4,'rw')],['edx']);
    const flagsLost=run();
    assert.equal(flagsLost.handler,0);assert.equal(flagsLost.reason,'condition');
    // Both possible paths can isolate real type 1, yet they disagree on
    // the handler. The common source must not choose either one.
    map.clear();
    add(at,at+1,'mov',[r('eax',4,'w'),m(0xaeca94)]);
    add(at+1,at+2,'mov',[r('eax',4,'w'),m(0,'eax')]);
    add(at+2,at+3,'test',[r('ecx'),r('ecx')]);
    add(at+3,at+4,'je',[imm(at+9)]);
    add(at+4,at+5,'cmp',[r('eax'),imm(1)]);
    add(at+5,at+6,'jne',[imm(at+14)]);
    add(at+6,at+7,'call',[imm(0x650010)]);
    add(at+9,at+10,'cmp',[r('eax'),imm(1)]);
    add(at+10,at+11,'jne',[imm(at+14)]);
    add(at+11,at+12,'call',[imm(0x650020)]);
    add(at+14,at+15,'ret');
    const conflict=run();
    assert.deepEqual(conflict,{load:at+1,branch:0,handler:0,site:at+3,target:0,reason:'condition'});
    // If the type has already genuinely been isolated before an unknown
    // condition, later distinct calls cannot manufacture a common callee.
    add(at+2,at+3,'cmp',[r('eax'),imm(1)]);
    add(at+3,at+4,'jne',[imm(at+14)]);
    add(at+4,at+5,'test',[r('ecx'),r('ecx')]);
    add(at+5,at+6,'je',[imm(at+11)]);
    const later=run();
    assert.deepEqual(later,{load:at+1,branch:at+3,handler:at+4,site:at+5,target:0,reason:'condition'});
});


test('the observed legacy MOVAPS read-only XMM load permits independent real type proof',()=>{
    const at=0x63a4b9;
    for(const diskSource of [false,true]){
        const f=fixture({procOne:true,movapsPrelude:true,diskSource,noSourceDecode:diskSource});
        assert(f.install());f.proc(1);let done=f.scheduler();
        f.call(at+19,0,{},12)();done();
        const expected={load:at+12,branch:at+17,handler:at+19,site:at+19,
            target:0x650010,reason:'call',hit:false};
        assert.deepEqual(f.live().native_proc1,expected);
        done=f.scheduler();f.call(at+19,0)();done();
        assert.deepEqual(f.live().native_proc1,{...expected,hit:true});
        assert.deepEqual(f.live().view,unknown);
        for(const mutate of [
            i=>{i.regsAccessed.written.push('eax');},
            i=>{i.regsAccessed.written.push('eflags');},
            i=>{i.regsAccessed.written.push('esp');},
            i=>{i.regsAccessed.written=['xmm1'];},
            i=>{i.regsAccessed.written=[];},
            i=>{delete i.regsAccessed;},
            i=>{i.groups=['sse2'];},
            i=>{i.groups.push('jump');},
            i=>{i.operands[0].value='xmm8';i.regsAccessed.written=['xmm8'];},
            i=>{i.operands[0].size=8;},
            i=>{i.operands[0].access='rw';},
            i=>{i.operands[1].size=4;},
            i=>{i.operands[1].access='rw';},
            i=>{i.operands.reverse();i.operands[0].access='w';i.operands[1].access='r';},
            i=>{i.operands[1].type='reg';i.operands[1].value='xmm1';},
            i=>{i.operands[1].value.scale=3;},
            i=>{i.operands[1].value.index='esp';},
            i=>{i.operands[1].value.base='xmm1';},
            i=>{i.operands[1].value.segment='fs';},
            i=>{i.operands[1].value.disp=0x500011;},
            i=>{i.operands[1].value.disp=NaN;},
        ]){
            const bad=fixture({procOne:true,movapsPrelude:true,movapsMutate:mutate,diskSource,
                noSourceDecode:diskSource});
            assert(bad.install());bad.proc(1);bad.scheduler()();
            const f=bad.live().native_proc1;
            assert.equal(f.site,at);assert.equal(f.load,0);assert.equal(f.handler,0);
            assert.equal(f.hit,false);assert(f.reason.startsWith('opcode_movaps_'));
            assert(!bad.hooks.has(at+19));assert.deepEqual(bad.live().view,unknown);
        }
    }
});

test('ordinary vector load preserves independent integer register and flag provenance',()=>{
    const p=vm.runInNewContext(PROC_SOURCE+'\nSiglusProcOneSource;',{}),at=p.LOOP;
    const r=(value,size=4,access='r')=>({type:'reg',size,value,access}),
        imm=value=>({type:'imm',size:4,value,access:''}),
        mem=(disp,base,size=4,access='r')=>({type:'mem',size,value:{disp,base,scale:1},access}),
        map=new Map(), add=(a,next,mnemonic,operands=[],written=[],groups=[])=>
            map.set(a,{address:a,next,mnemonic,operands,effects:{written,groups}}),
        run=()=>JSON.parse(JSON.stringify(p.resolve(map,{},a=>a>=0x400000&&a<0x701000)));
    add(at,at+1,'mov',[r('eax',4,'w'),mem(0xaeca94)]);
    // The helper is semantic, not tied to the actual observed source VA.
    add(at+1,at+2,'movaps',[r('xmm2',16,'w'),mem(16,'ecx',16,'r')],['xmm2'],['sse1']);
    add(at+2,at+3,'mov',[r('eax',4,'w'),mem(0,'eax')]);
    add(at+3,at+4,'cmp',[r('eax'),imm(1)]);
    add(at+4,at+5,'movaps',[r('xmm3',16,'w'),{...mem(0x500000,undefined,16,'r'),
        value:{disp:0x500000,scale:2}}],['xmm3'],['sse1']); // absent index: SIB scale is immaterial
    add(at+5,at+6,'jne',[imm(at+8)]);
    add(at+6,at+7,'call',[imm(0x650010)]);
    add(at+8,at+9,'ret');
    assert.deepEqual(run(),{load:at+2,branch:at+5,handler:at+6,site:at+6,target:0x650010,reason:'call'});
    map.get(at+4).effects.written.push('eflags');
    assert.deepEqual(run(),{load:at+2,branch:0,handler:0,site:at+4,target:0,reason:'opcode'});
});

test('actual pre-type branch successor requires fresh loop owner, thread and independent type load',()=>{
    const at=0x63a4b9,fall=at+9,taken=at+0x30,condition={load:0,branch:0,handler:0,site:at+7,
        target:0,reason:'condition',hit:false};
    const expected=(base,hit)=>({load:base+5,branch:base+10,handler:base+12,site:base+12,
        target:base===fall?0x650010:0x650020,reason:'call',hit});
    for(const diskSource of [false,true]){
        const f=fixture({procOne:true,branchPrelude:true,diskSource,noSourceDecode:diskSource});
        assert(f.install());f.proc(1);f.scheduler()();
        assert.deepEqual(f.live().native_proc1,condition);
        assert(f.hooks.has(fall));assert(f.hooks.has(taken));
        let done=f.scheduler();f.call(fall,0)();done(); // no authentic LOOP
        assert.deepEqual(f.live().native_proc1,condition);
        done=f.scheduler();f.call(at,0)();f.call(fall,0,{},12)();done(); // foreign successor
        assert.deepEqual(f.live().native_proc1,condition);
        for(const base of [fall,taken,fall]){
            done=f.scheduler();f.call(at,0)();f.call(base,0)();done();
            assert.deepEqual(f.live().native_proc1,expected(base,false));
            done=f.scheduler();f.call(at,0)();f.call(base,0)();f.call(base+12,0,{},12)();done();
            assert.deepEqual(f.live().native_proc1,expected(base,false));
            done=f.scheduler();f.call(at,0)();f.call(base,0)();f.call(base+12,0)();done();
            assert.deepEqual(f.live().native_proc1,expected(base,true));
            assert.deepEqual(f.live().view,unknown);
            // Independent route controls use a fresh actual owner lifecycle.
            f.call(0x64eed0,0x6b1730,{ecx:BASE})();
        }
        // A second real LOOP invalidates even a previously hit marker.
        done=f.scheduler();f.call(at,0)();f.call(fall,0)();f.call(fall+12,0)();
        f.call(at,0)();f.call(fall+12,0)();done();
        assert.deepEqual(f.live().native_proc1,condition);
        // A native push / copy restoring the same visible type must not
        // retain the actual successor observation across its generation.
        done=f.scheduler();f.call(at,0)();f.call(fall,0)();
        f.nativePush(1,0x554168);f.nativePop(0,{inline:true});f.call(fall+12,0)();done();
        assert.deepEqual(f.live().native_proc1,condition);
        const noType=fixture({procOne:true,branchPrelude:true,branchNoType:true,diskSource,
            noSourceDecode:diskSource});
        assert(noType.install());noType.proc(1);done=noType.scheduler();noType.call(at,0)();noType.call(fall,0)();done();
        const q=noType.live().native_proc1;
        assert.equal(q.load,0);assert.equal(q.branch,0);assert.equal(q.handler,0);assert.equal(q.hit,false);
        assert.deepEqual(noType.live().view,unknown);
        const failed=fixture({procOne:true,branchPrelude:true,failAttach:taken,diskSource,
            noSourceDecode:diskSource});
        assert(failed.install());assert(!failed.hooks.has(fall));assert(!failed.hooks.has(taken));
        failed.proc(1);failed.scheduler()();assert.deepEqual(failed.live().native_proc1,condition);
        assert.deepEqual(failed.live().view,unknown);
    }
});
test('branch witness accepts only exact disjoint whole instruction relocation spans',()=>{
    const p=vm.runInNewContext(PROC_SOURCE+'\nSiglusProcOneSource;',{}), at=p.LOOP,
        fall=at+9,taken=at+0x30;
    const r=value=>({type:'reg',size:4,value}),imm=value=>({type:'imm',size:4,value}),
        m=(disp,base)=>({type:'mem',size:4,value:{disp,base}}),
        make=(mutate=()=>{})=>{
            const map=new Map(),add=(a,len,mnemonic,...operands)=>
                map.set(a,{address:a,next:a+len,mnemonic,operands});
            add(at,5,'nop');add(at+5,2,'test',r('ecx'),r('ecx'));
            add(at+7,2,'je',imm(taken));
            for(const [base,target] of [[fall,0x650010],[taken,0x650020]]){
                add(base,5,'mov',r('eax'),m(0xaeca94));
                add(base+5,2,'mov',r('eax'),m(0,'eax'));
                add(base+7,3,'cmp',r('eax'),imm(1));
                add(base+10,2,'jne',imm(base+18));
                add(base+12,5,'call',imm(target));
                add(base+17,1,'ret');add(base+18,1,'ret');
            }
            mutate(map,add);return map;
        };
    const target=a=>a>=0x400000&&a<0x701000;
    function witness(map){
        const proof={},flow=p.resolve(map,{},target,null,proof);
        return p.branchWitness(map,flow,proof);
    }
    const map=make(),q=witness(map);assert(q);assert.equal(q.site,at+7);
    assert.equal(q.fallthrough,fall);assert.equal(q.taken,taken);
    assert(p.sameWitness(q,witness(map)));
    assert(!p.checkedMarkerSpan(map,fall,q.spans));
    assert(p.checkedMarkerSpan(map,fall+12,q.spans));
    for(const successor of [fall,taken]){
        const o={site:at+7,successor,used:false};
        const f=p.resolve(map,{},target,o);
        assert(o.used);assert.equal(f.load,successor+5);assert.equal(f.branch,successor+10);
        assert.equal(f.handler,successor+12);
    }
    const bad={site:at+7,successor:fall+1,used:false};
    assert.equal(p.resolve(map,{},target,bad).handler,0);assert.equal(bad.used,false);
    const wrong={site:at+8,successor:fall,used:false};
    assert.equal(p.resolve(map,{},target,wrong).handler,0);assert.equal(wrong.used,false);
    const speculative={site:fall+10,successor:fall+12,used:false};
    assert.equal(p.resolve(map,{},target,speculative).handler,0);assert.equal(speculative.used,false);
    for(const mutate of [
        (_map,add)=>add(at+7,2,'je',imm(fall+2)), // overlapping successor
        (_map,add)=>add(at+7,2,'je',imm(at)), // prior prefix
        (_map,add)=>add(at+0x80,5,'jmp',imm(fall+2)), // external alternate entry
        (_map,add)=>add(fall+1,2,'nop'), // incompatible decode boundary
        (_map,add)=>add(fall,4,'endbr32'),
        (_map,add)=>add(fall,1,'ret'),
        (_map,add)=>add(fall,2,'jmp',imm(fall+5)),
        (_map,add)=>add(fall,2,'nop'), // insufficient whole instruction span
    ])assert.equal(witness(make(mutate)),null);
});

test('independent actual type load and callee bypass unrelated source preamble, not native execution',()=>{
    const at=0x63a4b9,first=at+10,second=0x63a495,mark1=first+7,mark2=second+11,
        condition={load:0,branch:0,handler:0,site:at+7,target:0,reason:'condition',hit:false},
        expected=(base,cmp,mark,target)=>({load:base,branch:cmp+3,handler:mark,site:mark,
            target,reason:'call',hit:true});
    for(const diskSource of [false,true]){
        const f=fixture({procOne:true,directPrelude:true,diskSource,noSourceDecode:diskSource});
        assert(f.install());f.proc(1);f.scheduler()();
        assert.deepEqual(f.live().native_proc1,condition);
        assert(f.hooks.has(first));assert(f.hooks.has(mark1));
        assert(f.hooks.has(second));assert(f.hooks.has(mark2));
        assert(!f.hooks.has(at)); // no dependency on unrelated LOOP/condition
        let done=f.scheduler();f.call(mark1,0)();done();
        assert.deepEqual(f.live().native_proc1,condition);
        for(const [base,mark,register,value,cmp,target] of [
            [first,mark1,'esi',PROC,first+2,0x650010],
            [second,mark2,'ecx',BASE,second+6,0x650020],
        ]){
            done=f.scheduler();f.call(base,0,{[register]:value+4})();f.call(mark,0)();done();
            assert.deepEqual(f.live().native_proc1,condition);
            done=f.scheduler();f.call(base,0,{[register]:value},12)();f.call(mark,0)();done();
            assert.deepEqual(f.live().native_proc1,condition);
            done=f.scheduler();f.call(base,0,{[register]:value})();f.call(mark,0,{},12)();done();
            assert.deepEqual(f.live().native_proc1,condition);
            done=f.scheduler();f.call(base,0,{[register]:value})();f.call(mark,0)();done();
            assert.deepEqual(f.live().native_proc1,expected(base,cmp,mark,target));
            assert.deepEqual(f.live().view,unknown);
            done=f.scheduler();f.call(mark,0)();done(); // no retired visit borrow
            assert.deepEqual(f.live().native_proc1,condition);
            f.call(0x64eed0,0x6b1730,{ecx:BASE})();
        }
        done=f.scheduler();f.call(first,0,{esi:PROC})();f.nativePush(1,0x554168);
        f.nativePop(0,{inline:true});f.call(mark1,0)();done();
        assert.deepEqual(f.live().native_proc1,condition);
        done=f.scheduler();f.call(first,0,{esi:PROC})();f.call(mark1,0)();
        f.call(second,0,{ecx:BASE})();f.call(mark2,0)();done();
        const conflict={load:0,branch:0,handler:0,site:0,target:0,reason:'conflict',hit:false};
        assert.deepEqual(f.live().native_proc1,conflict); // two actual distinct candidates
        assert.deepEqual(f.live().native_proc1,conflict); // same closed visit is immutable
        const partial=fixture({procOne:true,directPrelude:true,failAttach:mark1,diskSource,
            noSourceDecode:diskSource});
        assert(partial.install());assert(!partial.hooks.has(first));assert(partial.hooks.has(second));
        partial.proc(1);done=partial.scheduler();partial.call(second,0,{ecx:BASE})();partial.call(mark2,0)();done();
        assert.deepEqual(partial.live().native_proc1,expected(second,second+6,mark2,0x650020));
        assert.deepEqual(partial.live().view,unknown);
    }
});
test('independent type markers require exact read metadata and disjoint relocation spans',()=>{
    const first=0x63a4b9+10;
    for(const mutate of [
        (m,a)=>{m.get(a).operands[1].access='rw';},
        (m,a)=>{m.get(a).operands[1].value.index='eax';},
        (m,a)=>{m.get(a).operands[1].value.disp=4;},
        (m,a)=>{m.get(a).operands[1].value.segment='fs';},
        (m,a)=>{m.get(a).operands[0].size=2;},
        (m,a)=>{m.get(a).regsAccessed.written.push('eflags');},
        (m,a)=>{m.get(a).groups=['jump'];},
        (m,a)=>{delete m.get(a).regsAccessed;},
        (m,a)=>{m.get(a+2).operands[1].value={toNumber:()=>2};},
        (m,a)=>{m.get(a+5).operands[0].value={toNumber:()=>a+3};}, // alternate-entry/interior
    ]){
        const f=fixture({procOne:true,directPrelude:true,directMutate:mutate});
        assert(f.install());assert(!f.hooks.has(first));
        assert(f.hooks.has(0x63a495)); // independent valid source still available
        f.proc(1);f.scheduler()();
        assert.equal(f.live().native_proc1.hit,false);assert.deepEqual(f.live().view,unknown);
    }
});

test('a closed actual type source witness must survive a newer unrelated static visit before the first live read',()=>{
    const at=0x63a4b9,first=at+10,mark=first+7;
    const f=fixture({procOne:true,directPrelude:true});assert(f.install());f.proc(1);
    f.scheduler()();const initial=f.live();
    let done=f.scheduler();f.call(first,0,{esi:PROC})();f.call(mark,0)();done();
    f.scheduler()(); // no RPC between the actual witness and the later unknown
    const observed=f.live();
    assert.deepEqual(observed.native_proc1,{load:first,branch:first+5,handler:mark,site:mark,
        target:0x650010,reason:'call',hit:true});
    assert.equal(observed.native_proc.visit,initial.native_proc.visit+1);
    assert.deepEqual(observed.view,unknown);
});

test('actual historical source is delivered at its own visit, conflicts and lifecycle changes do not borrow it',()=>{
    const first=0x63a4c3,mark1=first+7,second=0x63a495,mark2=second+11;
    const actual={load:first,branch:first+5,handler:mark1,site:mark1,target:0x650010,reason:'call',hit:true};
    const conflict={load:0,branch:0,handler:0,site:0,target:0,reason:'conflict',hit:false};
    for(const diskSource of [false,true]){
        const make=()=>{const f=fixture({procOne:true,directPrelude:true,diskSource,noSourceDecode:diskSource});
            assert(f.install());f.proc(1);return f;};
        const hit=(f,other=false)=>{const done=f.scheduler();
            f.call(other?second:first,0,other?{ecx:BASE}:{esi:PROC})();
            f.call(other?mark2:mark1,0)();done();};
        let f=make();f.scheduler()();const initial=f.live().native_proc;
        hit(f);hit(f);f.scheduler()();
        let row=f.live();
        assert.deepEqual(row.native_proc1,actual);
        assert.equal(row.native_proc.visit,initial.visit+1);
        assert.equal(row.native_proc.source_epoch,initial.source_epoch);
        assert.deepEqual(row.view,unknown);
        row=f.live();
        assert.equal(row.native_proc.visit,initial.visit+3); // latest closed visit
        assert.equal(row.native_proc1.hit,false);assert.deepEqual(row.view,unknown);

        f=make();f.scheduler()();const base=f.live().native_proc;
        hit(f);hit(f,true);f.scheduler()();
        row=f.live();assert.deepEqual(row.native_proc1,conflict);
        assert.equal(row.native_proc.visit,base.visit+2);
        assert.equal(row.native_proc.source_epoch,base.source_epoch);
        row=f.live();assert.equal(row.native_proc.visit,base.visit+3);
        assert.equal(row.native_proc1.hit,false);

        f=make();f.scheduler()();const life=f.live().native_proc;
        hit(f);let done=f.scheduler();
        f.nativePush(1,0x554168);f.nativePop(0,{inline:true});done();
        row=f.live();assert.equal(row.native_proc.type,1);
        assert(row.native_proc.source_epoch>life.source_epoch);
        assert.equal(row.native_proc1.hit,false);assert.deepEqual(row.view,unknown);
        hit(f);f.call(0x64eed0,0x6b1730,{ecx:BASE})();f.scheduler()();
        row=f.live();assert(row.native_proc.source_epoch>life.source_epoch);
        assert.equal(row.native_proc1.hit,false);

        f=make();f.scheduler()();f.live();
        done=f.scheduler();f.call(first,0,{esi:PROC})();f.call(mark1,0)();
        assert.equal(f.live().native_proc,null); // not a closed visit
        done();assert.deepEqual(f.live().native_proc1,actual);
    }
});

test('type20 only reports an actual ordinary idle input consumer after the exact verified creation',()=>{
    const creator=0x63a49a, site=0x63a4b9+17;
    const setup=(opts={})=>{
        const f=fixture({type20:true,procOne:true,diskSource:true,noSourceDecode:true,...opts});
        assert(f.install());
        return f;
    };
    const run=(f,opts={})=>{
        const done=f.scheduler();
        f.poll({site,low:true,...opts});
        done();
        const raw=f.live();
        assert.deepEqual(raw.view,unknown);
        assert.equal(raw.native_proc.type,20);
        assert.equal(raw.native_proc.origin,'unmapped');
        assert.equal(raw.native_proc.generation,0);
        assert.equal(raw.native_proc1,null);
        return raw.native_proc.type20_poll;
    };
    let f=setup();
    f.nativePush(20,creator);
    let first=run(f);
    assert.equal(first,'ordinary_decide_poll');
    assert.deepEqual(run(f),first);
    for(const opts of [
        {site:site+1},{low:false},{id:0x403},{args:1},{wrongOwner:true},
        {lowIds:[1,13,99,0x204]},{lowThread:12},{lowReturn:1},{ok:1},{source:'enter',ok:0},
    ]) {
        assert.equal(run(f,opts),undefined);
    }
    f.nativePop(0,{inline:true});f.nativePush(20,creator);
    assert.equal(run(f,{low:false}),undefined);
    assert.equal(run(f),'ordinary_decide_poll');
    assert.equal(f.arm(1,HWND,3,6),null);
    for(const [opts,at] of [
        [{wrongType20Creator:true},creator],[{wrongType20Branch:true},creator],
        [{wrongType20Consumer:true},creator],[{diskMismatch:true},creator],
        [{diskSource:false,noSourceDecode:false},creator],[{},creator+1],
        [{},0x554168],
    ]) {
        f=setup(opts);f.nativePush(20,at);
        const result=run(f);
        assert.equal(result,undefined,JSON.stringify([opts,at]));
    }
});

test('type20 admits the actual ordinary consumer after a verified isolated prelude, not foreign paths',()=>{
    const at=0x63a4b9,creator=0x63a49a;
    const use=(mode,site,options={})=>{
        const f=fixture({type20:true,type20Helper:mode,procOne:true,diskSource:true,noSourceDecode:true});
        assert(f.install());f.nativePush(20,creator);
        const done=f.scheduler();f.poll({site,low:true,...options});done();
        const row=f.live();
        assert.deepEqual(row.view,unknown);
        assert.equal(row.native_proc.type,20);
        assert.equal(row.native_proc.origin,'unmapped');
        assert.equal(row.native_proc.generation,0);
        assert.equal(f.arm(1,HWND,3,6),null);
        return row.native_proc.type20_poll;
    };
    assert.equal(use('valid',at+17),'ordinary_decide_poll');
    assert.equal(use('valid',at+12),undefined); // first helper return, not POLL
    assert.equal(use('valid',at+17,{low:false}),undefined);
    assert.equal(use('valid',at+17,{wrongOwner:true}),undefined);
    assert.equal(use('valid',at+17,{ok:1}),undefined);
    assert.equal(use('foreign',at+17),undefined);
    assert.equal(use('unreachable',at+19),undefined);
    assert.equal(use('indirect',at+19),undefined);
    assert.equal(use('wrongTarget',at+17),undefined);
    assert.equal(use('bounds',at+17),undefined);
    assert.equal(use('localCall',at+17),undefined);
    assert.equal(use('foreignIndirect',at+17),undefined);
    assert.equal(use('interior',at+17),undefined);
    assert.equal(use('ambiguous',at+4+17),undefined);
    assert.equal(use('ambiguous',at+0x30+17),undefined);
});

test('type20 creator can validate only one witnessed external same-image instruction in place',()=>{
    const a=0x501040,b=0x501080,site=0x63a4b9+17;
    for(const mode of ['exact','badFile','badLive','badLayout']){
        const f=fixture({type20:true,procOne:true,diskSource:true,noSourceDecode:true,type20External:mode});
        assert(f.install());
        const use=caller=>{
            f.nativePush(20,caller);
            const finish=f.scheduler();f.poll({site,low:true});finish();
            const row=f.live();
            assert.deepEqual(row.view,unknown);
            f.nativePop(0,{inline:true});
            return row.native_proc.type20_poll;
        };
        assert.deepEqual(f.heldReads,[]);
        assert.equal(use(a+5),mode==='exact'?'ordinary_decide_poll':undefined);
        assert.equal(use(a+5),mode==='exact'?'ordinary_decide_poll':undefined);
        // A second outside caller is not independently inspected.
        assert.equal(use(b+5),undefined);
        assert(f.type20LiveReads.every(([address,n])=>address===a&&n===5));
        assert.deepEqual(f.heldReads,['exact','badFile'].includes(mode)?[[0x100440,5]]:[]);
    }
});

test('type20 requires a uniquely decoded consumer even with an unknown earlier condition',()=>{
    const at=0x63a4b9;
    for(const type20NoTypeMetadata of [false,true]){
        const f=fixture({type20:true,type20Preamble:true,type20NoTypeMetadata,
            procOne:true,diskSource:true,noSourceDecode:true});
        assert(f.install());f.nativePush(20,0x63a49a);
        let done=f.scheduler();f.poll({site:at+17,low:true});done();
        assert.equal(f.live().native_proc.type20_poll,undefined); // wrong actual return site
        done=f.scheduler();f.poll({site:at+21,low:true});done();
        const row=f.live();
        assert.deepEqual(row.view,unknown);
        assert.equal(row.native_proc.type20_poll,type20NoTypeMetadata?undefined:'ordinary_decide_poll');
    }
});

"""Asset-free generated Gum controls of the exact-build passive Hy source."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest

SCRIPT = Path(__file__).with_name("native") / "hy_sr_audio_transport.js"

# Fake heap, register context and return values, no original or sample bytes.
FIXTURE = r"""
const fs=require('fs'), vm=require('vm');
const cells=new Map(), hooks=new Map(), rows=[];
const F=0x710000, S=0x711000, UI=0x712000, BG=0x713000, BG2=0x714000, KEY=0x715004, STACK=0x716000;
const PATH='C:\\Fixtures\\SR.exe';
function bytes(p,a){a.forEach((b,i)=>cells.set(p+i,b));}
function word(p,v){const b=Buffer.alloc(4);b.writeUInt32LE(v>>>0);bytes(p,[...b]);}
function ptr(p){return {toUInt32:()=>p>>>0,readU8:()=>cells.get(p)||0,
    readU32:()=>Buffer.from(Array.from({length:4},(_,i)=>cells.get(p+i)||0)).readUInt32LE(),
    readByteArray:n=>Uint8Array.from(Array.from({length:n},(_,i)=>cells.get(p+i)||0))};}
const anchors=[[0x419280,'55 8b ec 83 c4 cc 53 56 57'],[0x4173b4,'55 8b ec 83 c4 d0 53 56 57'],
 [0x4b1d6c,'53 8b d8 51 88 14 24'],[0x4b1df8,'53 8b d8 8a 43 24 84'],[0x4b2d24,'53 8b d8 56 51 88 14 24 8a'],
 [0x4b2e80,'55 8b ec 83 c4 d8 53 56 57'],[0x4b1438,'51 8a 50 24 84 d2 75'],[0x4b144b,'ff 50 24 85 c0 7d 04 33 c0 5a c3'],[0x4b0cd2,'89 58 38 85 db 74'],
 [0x4b1d99,'ff 51 30 85 c0 7d 05 33 c0'],[0x4b1de7,'ff 51 30 85 c0 7d 05 33 c0'],[0x4b2e21,'ff 51 30 85 c0 7d 04 33 c0'],
 [0x4b1e1a,'ff 51 48 85 c0 7d 04 33 c0'],[0x4b1e3a,'ff 51 48 85 c0 7d 04 33 c0'],[0x4b2ef0,'ff 51 48 85 c0 7d 15 33 c0'],
 [0x41932c,'ff 51 3c 88 45 d3'],[0x4193c3,'ff 51 3c 88 45 d3'],[0x4174dc,'ff 51 3c 88 45 d3'],
 [0x4b1db5,'ff 52 40 8b c3 e8'],[0x4b2d4c,'ff 52 40 8b c3 e8']];
for(const [p,hex] of anchors)bytes(p,hex.split(' ').map(x=>parseInt(x,16)));
for(const [v,size,play,stop] of [[0x5c3618,0x70,0x4b1d6c,0x4b1df8],[0x5c36bc,0x78,0x4b1d6c,0x4b1df8],
 [0x5c34d0,0x250,0x4b2d24,0x4b2e80],[0x5c3574,0x258,0x4b2d24,0x4b2e80]]) {
 word(v-0x4c,v);word(v-0x28,size);word(v+0x3c,play);word(v+0x40,stop);
}
word(0x5dc740,0x58155c);word(0x58155c,F);word(F,0x58369c);word(F+0x4d4,S);word(S,0x5c33a4);
function obj(p,v,offset,com){word(p,v);word(p+0x38,S);word(p+0x3c,com);bytes(p+0x24,[1]);word(F+offset,p);}
obj(UI,0x5c3618,0x41c,0x730000);obj(BG,0x5c34d0,0x3a4,0x731000);obj(BG2,0x5c34d0,0x3a8,0x732000);
function key(s){word(KEY-4,s.length);bytes(KEY,[...Buffer.from(s,'ascii')]);}key('SysSEFixture.adp');
const scope={ptr,Process:{platform:'windows',arch:'ia32',mainModule:{base:ptr(0x400000),size:0x251000,path:PATH}},
    Interceptor:{attach(p,c){let at=p.toUInt32();
        if(mode==='strict_attach_missing' && at===0x4b2d24)return null;
        if(mode==='strict_attach_throw' && at===0x4b2d24)throw Error('private attach');
        hooks.set(at,c);return {detach:()=>hooks.delete(at)};},
        flush(){if(mode==='strict_flush')throw Error('private flush');}}};
vm.createContext(scope);vm.runInContext(fs.readFileSync(process.argv[1],'utf8'),scope);
const mode=process.argv[2];
const strict=mode.startsWith('strict_');
const native=scope.hySrAudioTransport(thread=>thread===7?F:0,row=>rows.push(row),strict);
if(mode==='wrong_anchor')bytes(0x4b1d99,[0x90]);
if(mode==='wrong_vmt')word(0x5c3618+0x3c,0x4b1df8);
if(mode==='strict_status_unavailable'){bytes(0x4b1438,[0]);word(0x5c3618+0x40,0);}
const installed=!!native.install(PATH);
if(!installed){console.log(JSON.stringify({installed,hookCount:hooks.size,rows}));process.exit(0);}
function enter(at,eax,edx=0,ecx=0,ret=0,thread=7,esp=STACK){
 const h=hooks.get(at), inv={context:{eax:ptr(eax),edx:ptr(edx),ecx:ptr(ecx),esp:ptr(esp)},
       threadId:thread,returnAddress:ptr(ret)};h.onEnter.call(inv);return [h,inv];
}
function leave(pair,value){pair[0].onLeave.call(pair[1],ptr(value));}
function call(at,eax,edx,ecx,ret,value=1,thread=7){leave(enter(at,eax,edx,ecx,ret,thread),value);}
function uiStart(value=1,inner=false,ret=0x4193c6){const q=enter(0x419280,F,KEY,0,0x442e71);
 const p=enter(0x4b1d6c,UI,0,0,ret);if(inner)call(0x4b1df8,UI,0,0,0x4b1db8);leave(p,value);leave(q,1);}
function bgmStart(index=0,track=10,value=1,inner=true){const receiver=index?BG2:BG;
 const q=enter(0x4173b4,F,index,track,0x4177be),p=enter(0x4b2d24,receiver,1,0,0x4174df);
 if(inner)call(0x4b2e80,receiver,0,0,0x4b2d4f);leave(p,value);leave(q,1);
 word(F+0x3bc,index);word(F+0x3b4,track);}
function status(hr,bits,ret,validFrame=true){const p=enter(0x4b1438,BG,0,0,0x4179a7);
 word(STACK-4,bits);enter(0x4b144e,hr,0,0,0,7,validFrame?STACK-4:STACK);leave(p,ret);}
let views=[];
if(mode==='repeat_install')views.push(native.install(PATH));
if(mode==='strict_status_unavailable')uiStart(1,false);
if(mode==='strict_manager_missing'){word(F+0x4d4,0);const q=enter(0x419280,F,KEY,0,0x442e71);leave(q,1);}
if(mode==='ui_success')uiStart(1,true);
if(mode==='ui_request_only'){const q=enter(0x419280,F,KEY,0,0x442e71);leave(q,1);}
if(mode==='ui_failed')uiStart(0,true);
if(mode==='ui_reused')uiStart(1,false,0x41932f);
if(mode==='ui_unverified'){key('fixture/not_audio.adp');uiStart();}
if(mode==='ui_unbound_caller')uiStart(1,false,0x123456);
if(mode==='foreign_scope'){call(0x4b1d6c,UI,0,0,0x4193c6,1,22);word(UI+0x38,0x7f0000);call(0x4b1d6c,UI,0,0,0x4193c6);}
if(mode==='binding_changed'){const p=enter(0x4b1d6c,UI,0,0,0x4193c6);word(UI+0x3c,0x740000);leave(p,1);}
if(mode==='maintenance'){word(F+0x41c,0);word(F+0x3a0,UI);call(0x4b1d6c,UI,0,0,0x41948d);}
if(mode==='unmapped'){word(F+0x41c,0);call(0x4b1d6c,UI,0,0,0x41932f);}
if(mode==='bgm_status'){
 bgmStart();views.push(native.bgmSlot('before',7,0));status(0,1,1);views.push(native.bgmSlot('before',7,0));
 views.push(native.bgmSlot('before',7,native.revision()));status(0xffffffff,0,0);views.push(native.bgmSlot('after',7,0));
 status(0,2,0);views.push(native.bgmSlot('after',7,0));status(0,1,1,false);views.push(native.bgmSlot('after',7,0));
 status(0,0,0);views.push(native.bgmSlot('after',7,0));call(0x4b2e80,BG,0,0,0x417606);
 word(F+0x3a4,0);word(F+0x3b4,0);views.push(native.bgmSlot('after',7,0));}
if(mode==='bgm_failed'){bgmStart(0,10,0);status(0,1,1);views.push(native.bgmSlot('after',7,0));}
if(mode==='bgm_replaced'){bgmStart();status(0,1,1);word(F+0x3b4,11);views.push(native.bgmSlot('after',7,0));}
if(mode==='bgm_status_alias'){bgmStart();status(0,1,1);word(F+0x3a8,BG);views.push(native.bgmSlot('after',7,0));}
console.log(JSON.stringify({installed,hookCount:hooks.size,rows,views}));
"""


@unittest.skipUnless(shutil.which("node"), "requires Node generated native hook controls")
class HyAudioTransportTests(unittest.TestCase):
    def run_case(self, mode):
        result = subprocess.run(["node", "-e", FIXTURE, str(SCRIPT), mode], capture_output=True,
                                text=True, timeout=5, check=True)
        self.assertLess(len(result.stdout), 4096)
        return json.loads(result.stdout)

    def test_ui_transport_is_qualified_not_request_and_internal_stop(self):
        expected = [{"kind": "play", "channel": "ui_se", "source": "syssefixture"}]
        for mode in ("ui_success", "ui_reused"):
            with self.subTest(mode=mode):
                r = self.run_case(mode)
                self.assertTrue(r["installed"])
                self.assertEqual(r["hookCount"], 8)
                self.assertEqual(r["rows"], expected)
        self.assertEqual(self.run_case("ui_request_only")["rows"], [])
        self.assertEqual(self.run_case("ui_failed")["rows"], [
            {"kind":"unverified", "channel":"ui_se", "reason":"play_refused"}])

    def test_unverified_source_not_path_and_unique_owned_binding(self):
        for mode in ("ui_unverified", "ui_unbound_caller"):
            self.assertEqual(self.run_case(mode)["rows"], [{"kind":"play","channel":"ui_se","source":"unverified"}])
        for mode in ("foreign_scope", "maintenance"):
            self.assertEqual(self.run_case(mode)["rows"], [])
        self.assertEqual(self.run_case("binding_changed")["rows"], [
            {"kind":"unverified","channel":"ui_se","reason":"binding_changed"}])
        self.assertEqual(self.run_case("unmapped")["rows"], [
            {"kind":"play","channel":"unmapped","source":"unverified"}])

    def test_bgm_status_is_fresh_actual_query_or_verified_null_current_slot(self):
        r = self.run_case("bgm_status")
        self.assertEqual(r["rows"], [{"kind":"play","channel":"bgm","source":"track10"},
                                      {"kind":"stop","channel":"bgm","source":"unverified"}])
        self.assertEqual(r["views"], [None, {"phase":"before","source":"track10"}, None,
                                      None, None, None, {"phase":"after","source":"none"},
                                      {"phase":"after","source":"none"}])
        self.assertEqual(self.run_case("bgm_failed")["views"], [None])
        self.assertEqual(self.run_case("bgm_replaced")["views"], [None])
        self.assertEqual(self.run_case("bgm_status_alias")["views"], [None])

    def test_wrong_code_or_type_refuses_before_attaching_any_hook(self):
        for mode in ("wrong_anchor", "wrong_vmt"):
            self.assertEqual(self.run_case(mode), {"installed":False,"hookCount":0,"rows":[]})
        self.assertEqual(self.run_case("repeat_install")["views"], [False])

    def test_strict_start_scope_is_independent_of_status_and_optional_partial_install(self):
        r=self.run_case("strict_status_unavailable")
        self.assertTrue(r["installed"])
        self.assertEqual(r["hookCount"],4)
        self.assertEqual(r["rows"],[{"kind":"play","channel":"ui_se","source":"syssefixture"}])
        for fault in ("strict_attach_missing","strict_attach_throw","strict_flush"):
            with self.subTest(fault=fault):
                self.assertEqual(self.run_case(fault),{"installed":False,"hookCount":0,"rows":[]})
        self.assertEqual(self.run_case("strict_manager_missing")["rows"],
                         [{"kind":"unverified","channel":"ui_se","reason":"request_scope"}])

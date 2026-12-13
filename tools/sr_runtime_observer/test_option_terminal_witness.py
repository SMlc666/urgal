"""Synthetic Option ownership evidence; no game assets or captures."""
import copy
import io
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from option_terminal_witness import (
    Blocked, COLUMNS, Image, Mismatch, PHASES, SCREENS, assess, compare, main,
    mask_refs, members, np, read_rgb, replay, score,
)

GOOD=((.01,.98,.01),(.98,.01,.99),(.30,.57,.38),(.56,.35,.60))
def fixture():
    t=1
    rows=[]
    for label in PHASES:
        row_label=label.lstrip("!")
        if label.startswith("!"):
            rows.append([row_label,t,t+1]); t += 20
        else:
            title_v, config_v, early_v, pointer_v = GOOD
            vals={
                "title":[title_v], "open_mixed":[early_v],
                "pointer_moved":[pointer_v], "config_visible":[pointer_v, config_v],
                "config_settled":[config_v]*10, "config_after_unowned_input":[config_v]*10,
                "fresh_return_down_config":[config_v], "close_mixed":[early_v],
                "title_again":[early_v,title_v], "title_no_reopen":[title_v]*18,
            }[label]
            for values in vals:
                rows.append([label,t,t+1,*values]); t += 62
    return {"score_columns":COLUMNS, "area":110_000,"samples":rows}
def outcome(doc):
    try: assess(members(doc)[1])
    except Blocked: return 2
    except Mismatch: return 1
    return 0
def change(doc,role,idx,values):
    [x for x in doc["samples"] if x[0]==role][idx][3:]=values
def alter(fn):
    d=fixture(); fn(d); return outcome(d)
class Test(unittest.TestCase):
    def test_clean(self): self.assertEqual(outcome(fixture()),0)
    def test_press_after_stable(self):
        self.assertEqual(alter(lambda d:change(d,"config_visible",0,GOOD[1])),2)
    def test_release_triggers_action(self):
        self.assertEqual(alter(lambda d:change(d,"config_after_unowned_input",2,GOOD[0])),1)
    def test_held_down_remounted_title(self):
        def bounce(d):
            i=next(i for i,r in enumerate(d["samples"]) if r[0]=="config_visible")
            r=d["samples"][i]; d["samples"].insert(i+1,[r[0],r[2]+2,r[2]+3,*GOOD[0]])
        self.assertEqual(alter(bounce),1)
    def test_fresh_down_acts(self):
        self.assertEqual(alter(lambda d:change(d,"fresh_return_down_config",0,GOOD[2])),1)
    def test_fresh_release_swallowed(self):
        self.assertEqual(alter(lambda d:change(d,"close_mixed",0,GOOD[1])),1)
    def test_reopen(self):
        self.assertEqual(alter(lambda d:change(d,"title_no_reopen",8,GOOD[1])),1)
    def test_rebound_before_title_settle(self):
        self.assertEqual(alter(lambda d:change(d,"title_again",0,GOOD[1])),1)
    def test_doubled_down(self):
        def dup(d):
            i=next(i for i,x in enumerate(d["samples"]) if x[0]=="early_return_down")
            row=d["samples"][i]; d["samples"].insert(i+1,[row[0],row[2]+1,row[2]+2])
        self.assertEqual(alter(dup),2)
    def test_omitted_press(self):
        def cut(d): d["samples"]=[r for r in d["samples"] if r[0]!="early_return_down"]
        self.assertEqual(alter(cut),2)
    def test_reordered_role(self):
        def swap(d):
            r=d["samples"]; i=next(i for i,x in enumerate(r) if x[0]=="close_mixed")
            r[i][0],r[i+1][0]=r[i+1][0],r[i][0]
        self.assertEqual(alter(swap),2)
    def test_truncated_terminal_dwell(self):
        self.assertEqual(alter(lambda d:d["samples"].__delitem__(slice(-3,None))),2)
    def test_excessive_dwell_gap(self):
        def create(d):
            i=next(i for i,r in enumerate(d["samples"]) if r[0]=="title_no_reopen")
            for row in d["samples"][i+2:]:
                row[1]+=500; row[2]+=500
        self.assertEqual(alter(create),2)
    def test_metric_data_faked_role(self):
        self.assertEqual(alter(lambda d:change(d,"open_mixed",0,[float("nan"),.8,.2])),2)
    def test_bad_png_size_and_score_pins(self):
        side=io.BytesIO()
        Image.new("RGB",(639,480)).save(side,format="PNG"); side.seek(0)
        fake=unittest.mock.Mock(); fake.is_file.return_value=True; fake.is_symlink.return_value=False
        fake.stat.return_value.st_size=100; fake.name='fixture.png'
        real=Image.open
        with patch.object(Image,"open",lambda path:real(side)):
            self.assertRaises(Blocked,read_rgb,fake)
        shape=(480,640,3); black=np.zeros(shape,dtype=np.int16); white=black+255
        mask=np.max(np.abs(black-white),axis=2)>90
        np.testing.assert_array_equal(score(black,mask,black[mask],white[mask]),[0,1,0])
        np.testing.assert_array_equal(score(white,mask,black[mask],white[mask]),[1,0,1])
    def test_cross_runtime_replay_and_original_block(self):
        class Fake:
            def __init__(self,name): self.name=name
            def samefile(self,other): return self.name==other.name
        good=members(fixture())[1]
        o=(0,Fake("orig"),good,{"open_mixed":"a","close_mixed":"b"})
        p=(1,Fake("port"),good,{"open_mixed":"c","close_mixed":"a"})
        self.assertRaises(Blocked,compare,o,p)
        wrong=copy.deepcopy(good)
        wrong["config_after_unowned_input"][-1][3:]=GOOD[0]
        self.assertRaisesRegex(Blocked,"original baseline",compare,
            (0,Fake("orig"),wrong,{"open_mixed":"a","close_mixed":"b"}),
            (1,Fake("port"),good,{"open_mixed":"c","close_mixed":"d"}))
    def test_cli_replays_real_pngs_and_blocks_tampering(self):
        with TemporaryDirectory() as temp:
            cli = []
            archives = {}
            for name, low, high in (("original", 0, 255), ("port", 25, 210)):
                folder = Path(temp)/name
                folder.mkdir()
                title_ref, config_ref = folder/"title-ref.png", folder/"config-ref.png"
                Image.new("RGB", (640,480), (low,)*3).save(title_ref)
                Image.new("RGB", (640,480), (high,)*3).save(config_ref)
                mask,tit,cfg = mask_refs(title_ref,config_ref)
                area = int(mask.sum())
                doc = fixture()
                doc["area"] = area
                for role in SCREENS:
                    for row in (r for r in doc["samples"] if r[0]==role):
                        n = round(row[5]*area)
                        im = np.full((480,640,3),low,dtype=np.uint8)
                        source = np.full((area,3),low,dtype=np.uint8)
                        source[:n,:] = high
                        im[mask] = source
                        row[3:] = list(score(im.astype(np.int16),mask,tit,cfg))
                    Image.fromarray(im).save(folder/(role+".png"))
                (folder/"metrics.json").write_text(json.dumps(doc))
                archives[name]=folder
                cli += ["--"+name,str(folder),"--"+name+"-title",str(title_ref),
                        "--"+name+"-config",str(config_ref)]
            with patch("sys.stdout",new=io.StringIO()), patch("sys.stderr",new=io.StringIO()):
                self.assertEqual(main(cli),0)
                p = archives["port"]/"open_mixed.png"
                p.write_bytes((archives["original"]/p.name).read_bytes())
                self.assertEqual(main(cli),2)
                p.unlink()
                self.assertEqual(main(cli),2)
                manifest = archives["original"]/"metrics.json"
                manifest.write_text('{"area":1,'+manifest.read_text()[1:])
                self.assertEqual(main(cli),2)
    def test_cli_routes_0_1_2(self):
        fixture_args=sum((["--"+r+suffix,"fake"] for r in ("original","port")
                           for suffix in ("","-title","-config")),[])
        with patch.dict(replay.__globals__, {"replay":lambda *k:None,
                                            "compare":lambda *k:None}):
            self.assertEqual(main(fixture_args),0)
        for exc,expect in [(Mismatch("wrong"),1),(Blocked("missing"),2)]:
            with patch.dict(replay.__globals__, {"replay":lambda *k:None,
                                                "compare":unittest.mock.Mock(side_effect=exc)}):
                self.assertEqual(main(fixture_args),expect)
if __name__ == '__main__':
    unittest.main(verbosity=2)

import copy
import unittest
from joined_trace import EXE_SHA, OPENING, check

class JoinedTraceTest(unittest.TestCase):
    def setUp(self):
        self.c={"run":"1"*20,"exe_sha256":EXE_SHA,
                "vm":[dict(target_pid=42,source="sr_vm",profile="opening",seq=i,exe_sha256=EXE_SHA,event=e,
                           site=s,host_monotonic_ns=i*100,pc=56) for i,(e,s) in enumerate(OPENING,1)],
                "frames":[dict(host_monotonic_ns=i,frame_sha256="a"*64) for i in (330,450)],
                "mix":[dict(host_monotonic_ns=351,block=1,frames=4410,rate=44100,nonzero_samples=12,sha256="b"*64)]}
        self.c["vm"][2].update(alias="a01",script_id=1,return_byte=1,script_checksum=0x306B85E3,halted=0)

    def test_joined(self):
        r=check(self.c)
        self.assertEqual((r["first_batch_pc"],r["post_load_frames"],r["post_load_nonzero_mix_blocks"]),(56,2,1))
        self.assertFalse(r["first_click_wait"])

    def test_reject_partial_or_mismatched_run(self):
        for key,index,field,value in [
            ("vm",1,"target_pid",17),("vm",1,"source","other"),("vm",2,"return_byte",0),
            ("frames",1,"host_monotonic_ns",20),("mix",0,"host_monotonic_ns",20),
            ("mix",0,"nonzero_samples",0),("mix",0,"block",4)]:
            with self.subTest(key=key,field=field):
                c=copy.deepcopy(self.c)
                c[key][index][field]=value
                with self.assertRaises(ValueError):
                    check(c)

if __name__=="__main__":
    unittest.main()

"""Generated port projection/assembly controls; no protected execution."""
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from hosted_opening import read_report
from hosted_story_clear_pair import Projection, paired, published, STAGE
from opening_escape_stable import NS_MS
from opening_letter_route import State
from opening_story_clear import LABEL

NONCE = "0123456789abcdef0123456789abcdef"


class ClearPairTests(unittest.TestCase):
    def test_projection_rejects_cross_process_torn_and_stale_samples(self):
        now = 10_000 * NS_MS
        with TemporaryDirectory() as folder:
            path = Path(folder)/"letter-state"
            state = Projection(path, NONCE, wall=lambda: now)

            def report(seq, payload, *, nonce=NONCE, age=0):
                path.write_text(f"{nonce} {seq} {payload}")
                os.utime(path, ns=(now,now-age*NS_MS))

            report(10,"clear")
            self.assertIsNone(state.read(True))  # No authorized pre-click typed wait.
            report(11,"wait 444 300 240")
            self.assertEqual(state.read(), State(444,"wait",(300,240)))
            for seq,value,kwargs in ((12,"clear",{"nonce":"0"*32}),
                                      (11,"clear",{}),(10,"clear",{}),
                                      (12,"clear",{"age":121}),
                                      (12,"clear",{"age":-1})):
                report(seq,value,**kwargs)
                self.assertIsNone(state.read(True))
            report(12,"clear")
            self.assertEqual(state.read(True),LABEL)
            self.assertEqual(state.read(True),LABEL)  # Same fresh displayed epoch is admissible.
            report(13,"other")
            self.assertIsNone(state.read(True))
            report(12,"clear")
            self.assertIsNone(state.read(True))  # No replay after turnover.
            path.unlink()
            target=Path(folder)/"unowned"
            target.write_text(f"{NONCE} 14 clear")
            path.symlink_to(target)
            self.assertIsNone(state.read(True))

    def test_interval_order_overlap_not_run_and_bounded_publication(self):
        def side(down, up, relation):
            return {"status":"OBSERVED","stage":STAGE,"erase":{
                "first_sample_from_down_ms":down,"first_sample_from_up_ms":up,"relation":relation}}
        original = side([60,73], [0,13], "after_release")
        port = side([4,15], [-56,-45], "held")
        sides = {"original":original, "port":port}
        expected = paired(sides)
        self.assertEqual(expected["down_sample_order"], "port_earlier")
        self.assertEqual(expected["up_sample_order"], "port_earlier")
        overlap = paired(dict(sides, port=side([51,60], [-9,0], "held")))
        self.assertEqual(overlap["down_sample_order"],"overlap")
        self.assertEqual(overlap["up_sample_order"],"overlap")
        refused = paired(dict(sides, port={"status":"NOT_RUN","stage":"story_clear_optical_unobserved","expected_pc":444}))
        self.assertEqual(refused["status"],"NOT_RUN")
        self.assertNotIn("down_sample_order",refused)
        with TemporaryDirectory() as folder:
            path=Path(folder)/"report.json"
            for row,accepted in ((expected,True),(refused,True),(dict(expected, down_sample_order="overlap"),False),
                                 (dict(expected, nonce=NONCE),False),(original,False)):
                path.write_text(json.dumps(row))
                self.assertEqual(published(2,path,read_report),row if accepted else None)
                self.assertIsNone(published(0,path,read_report))

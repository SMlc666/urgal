import io
import json
import unittest

from bind_hy_letter_profile import bind_port_tree
from compare import compare, load_profile, Refused
from normalize_observation import project


class HyProfileProjectionTests(unittest.TestCase):
    def test_same_wait_stream_can_test_different_checkpoints(self):
        tree = "0123456789abcdef0123456789abcdef01234567"
        template = bind_port_tree(tree)

        def stream(*rows):
            return io.BytesIO(b"".join(json.dumps(row).encode() + b"\n" for row in rows))

        def header(p, side):
            return dict(p[side], schema=1, status="ready")

        def rows(p, side, earlier=0):
            rule = p["state_maps"][side]["rules"][0]
            kind = rule["source"]
            fields = dict(rule["where"])
            if side == "left":
                fields.update({key:(0 if field_kind == "int" else False) for key,field_kind in p["state_maps"][side]["sources"][kind].items()
                               if key not in fields})
                pc = "after_pc"
            else:
                pc = "pc"
            return [header(p, side),
                    {"event": kind, "t_us": earlier, "fields": dict(fields, **{pc: 98})},
                    {"event": kind, "t_us": 500, "fields": fields},
                    {"event": kind, "t_us": 900, "fields": dict(fields, **{pc: 790})},
                    {"end": True}]

        raw = {side: rows(template, side) for side in ("left", "right")}

        def run(p):
            p = load_profile(stream(p))
            l, r = (project(p, side, stream(*raw[side])) for side in ("left", "right"))
            self.assertEqual(l[1]["t_us"], 0)
            self.assertEqual(r[1]["t_us"], 0)
            self.assertEqual(compare(p, stream(*l), stream(*r))["status"], "pass")

        run(template)
        template["state_maps"]["left"]["rules"][0]["where"]["after_pc"] = 790
        template["state_maps"]["right"]["rules"][0]["where"]["pc"] = 790
        run(template)

        raw["right"][3]["t_us"] = 321
        with self.assertRaisesRegex(Refused, "trace_clock"):
            project(load_profile(stream(template)), "right", stream(*raw["right"]))

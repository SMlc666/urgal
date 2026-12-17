import io
import json
import unittest

from compare import Refused, load_profile, normalize_state


class ProfileMappingTests(unittest.TestCase):
    def profile_data(self):
        return {
            "schema": 1, "id": "fixture_route",
            "left": {"adapter":"native_fixture_v1","fingerprint":"example-native"},
            "right": {"adapter":"port_fixture_v1","fingerprint":"example-port"},
            "events": {"dialogue.waiting":{"fields":{"style":"str","pc":"int"}}},
            "route": [{"expect":"dialogue.waiting","where":{"style":"letter"}}],
            "state_maps":{"left":{
                "sources":{"vm.wait":{"pc":"int","novel":"bool","ready":"bool"}},
                "rules":[{"source":"vm.wait","where":{"pc":134,"novel":True,"ready":True},
                          "emit":"dialogue.waiting","copy":{"pc":"pc"},"values":{"style":"letter"}}]
            }}
        }

    def parse(self,data):
        return load_profile(io.BytesIO(json.dumps(data).encode()))

    def state(self, pc=134, ready=True):
        return {"event":"vm.wait","t_us":350,"fields":{"pc":pc,"novel":True,"ready":ready}}

    def test_route_conditions_are_data_and_preserve_timing(self):
        data=self.profile_data()
        self.assertEqual(normalize_state(self.parse(data),"left",self.state()),{
            "event":"dialogue.waiting","t_us":350,"fields":{"style":"letter","pc":134}})
        route=data["state_maps"]["left"]["rules"][0]
        route["where"]["pc"]=790
        self.assertIsNone(normalize_state(self.parse(data),"left",self.state()))
        self.assertIsNone(normalize_state(self.parse(data),"left",self.state(790,False)))
        self.assertEqual(normalize_state(self.parse(data),"left",self.state(790))["fields"]["pc"],790)

    def test_ambiguous_fields_or_rule_are_refused(self):
        data=self.profile_data()
        rules=data["state_maps"]["left"]["rules"]
        rules.append(dict(rules[0]))
        with self.assertRaisesRegex(Refused,"ambiguous_state_rules"):
            normalize_state(self.parse(data),"left",self.state())
        data=self.profile_data()
        with self.assertRaisesRegex(Refused,"state_record_fields"):
            normalize_state(self.parse(data),"left",self.state(134,1))

    def test_address_or_wrong_output_schema_cannot_come_from_profile(self):
        for mutate in (lambda r:r.update(address=4660),
                       lambda r:r["copy"].update(pc="ready"),
                       lambda r:r["values"].update(style=False),
                       lambda r:r.update(then="arbitrary_action")):
            data=self.profile_data()
            mutate(data["state_maps"]["left"]["rules"][0])
            with self.assertRaises(Refused):
                self.parse(data)


if __name__ == "__main__":
    unittest.main()

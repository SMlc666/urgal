"""Direction is a fixed, strictly scoped diagnostic, not a timing disclosure."""
import unittest

import hosted_story_actor_colon as pub
import hosted_story_actor_motion as native
import opening_port_actor_passive as port
from opening_a01_first_actor import SUCCESS
from opening_actor_cadence import band_comparison


class Direction(unittest.TestCase):
    def test_only_nonempty_non_touching_period_bands_have_direction(self):
        for a,b,out in (
            ((8,10),(11,14),("DIFFERENT_IN_APERTURE","ORIGINAL_SHORTER_IN_APERTURE")),
            ((11,14),(8,10),("DIFFERENT_IN_APERTURE","PORT_SHORTER_IN_APERTURE")),
            ((8,10),(10,14),("COMPATIBLE_IN_APERTURE",None)),
            ((8,10),(7,14),("COMPATIBLE_IN_APERTURE",None)),
            ((8,10),None,("UNKNOWN",None)),
            (None,(8,10),("UNKNOWN",None)),
        ):
            with self.subTest(a=a,b=b):
                self.assertEqual(band_comparison(a,b),out)

    def test_public_receiver_accepts_only_literal_order_on_qualified_difference(self):
        base = pub.fallback()
        for r,effects in (("original",native.NOT_RUN),("port",port.PORT_UNOBSERVED)):
            base[r]={"status":"OBSERVED","stage":SUCCESS,"effects":effects}
        differ={"comparison":"DIFFERENT_IN_APERTURE","original":"QUALIFIED","port":"QUALIFIED"}
        # Historical reports remain readable but cannot claim direction.
        old=dict(base,colon=differ)
        self.assertEqual(pub.fixed(old),old)
        for value in pub.DIRECTIONS:
            new=dict(base,colon=dict(differ,direction=value))
            self.assertEqual(pub.fixed(new),new)
        for q in (dict(differ,direction="500ms"),dict(differ,direction={"original":[1,2]}),
                  dict(differ,direction=None),
                  dict(differ,comparison="COMPATIBLE_IN_APERTURE",direction="PORT_SHORTER_IN_APERTURE"),
                  dict(differ,comparison="UNKNOWN",port="NON_PERIODIC_OR_OUT_OF_RANGE",
                       direction="PORT_SHORTER_IN_APERTURE"),
                  dict(differ,direction="PORT_SHORTER_IN_APERTURE",period=[1,2])):
            with self.subTest(q=q):
                self.assertIsNone(pub.fixed(dict(base,colon=q)))
        base["port"]=pub.fallback()["port"]
        self.assertIsNone(pub.fixed(dict(base,colon=dict(differ,direction="PORT_SHORTER_IN_APERTURE"))))

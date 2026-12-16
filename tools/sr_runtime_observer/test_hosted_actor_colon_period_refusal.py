"""Synthetic cadence refusal categories; no external capture or game."""
from fractions import Fraction
import unittest

import hosted_story_actor_colon as pub
import hosted_story_actor_motion as native
import opening_port_actor_passive as port
from opening_a01_first_actor import SUCCESS
from opening_actor_cadence import PERIOD_DETAILS, PERIOD_REFUSAL, _dwell_refusal, _fixed_dwell


class PeriodRefusal(unittest.TestCase):
    def test_exact_rational_edges_have_unchanged_closed_domain_admission(self):
        def edges(times):
            return [(t,t) for t in times]
        for name,edge_rows,expected in (
            ("equal",edges([0,10,20,30]),None),
            ("same_mean_uneven",edges([0,5,20,25,40]),"NO_FEASIBLE_EQUAL_DWELL"),
            ("outside_below",edges([0,8,16,24]),"DWELL_BAND_OUTSIDE_DOMAIN"),
            ("outside_above",edges([0,14,28,42]),"DWELL_BAND_OUTSIDE_DOMAIN"),
            ("touch_floor",[(0,0),(8,10),(18,20)],"DWELL_BAND_STRADDLES_DOMAIN"),
            ("fractional_overlap",[(0,0),(9,11),(19,23)],"DWELL_BAND_STRADDLES_DOMAIN"),
            ("touch_ceiling",[(0,0),(12,13),(24,26)],"DWELL_BAND_STRADDLES_DOMAIN"),
            ("closed_boundary",edges([0,12,24,36]),None),
        ):
            with self.subTest(name=name):
                band=_fixed_dwell(edge_rows)
                self.assertEqual(_dwell_refusal(band,10,12),expected)
                old=band is not None and 10<=band[0]<=band[1]<=12
                self.assertEqual(expected is None,old)
        self.assertEqual(_fixed_dwell([(0,0),(9,11),(19,23)])[0],Fraction(19,2))

    def test_public_read_accepts_exact_optional_subset_only_for_declined_roles(self):
        base=pub.fallback()
        for r,effects in (("original",native.NOT_RUN),("port",port.PORT_UNOBSERVED)):
            base[r]={"status":"OBSERVED","stage":SUCCESS,"effects":effects}
        old={"comparison":"UNKNOWN","original":PERIOD_REFUSAL,"port":"QUALIFIED"}
        self.assertEqual(pub.fixed(dict(base,colon=old)),dict(base,colon=old))
        for kind in PERIOD_DETAILS:
            nested=dict(old,period_refusals={"original":kind})
            self.assertEqual(pub.fixed(dict(base,colon=nested)),dict(base,colon=nested))
        for details in (None, [], {}, {"original":19},{"original":["NO_FEASIBLE_EQUAL_DWELL"]},
                        {"native":"NO_FEASIBLE_EQUAL_DWELL"},{"port":"DWELL_BAND_OUTSIDE_DOMAIN"},
                        {"original":"NO_FEASIBLE_EQUAL_DWELL","period_ns":"raw"}):
            with self.subTest(details=details):
                self.assertIsNone(pub.fixed(dict(base,colon=dict(old,period_refusals=details))))
        both=dict(old,port=PERIOD_REFUSAL,
                  period_refusals={"original":"NO_FEASIBLE_EQUAL_DWELL","port":"DWELL_BAND_STRADDLES_DOMAIN"})
        self.assertEqual(pub.fixed(dict(base,colon=both)),dict(base,colon=both))
        base["original"]=pub.fallback()["original"]
        self.assertIsNone(pub.fixed(dict(base,colon=dict(old,period_refusals={"original":"NO_FEASIBLE_EQUAL_DWELL"}))))

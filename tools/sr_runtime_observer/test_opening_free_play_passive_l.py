"""Generated two-pass inputs and no-action scope checks, never original live runs."""
from dataclasses import replace
from unittest import TestCase, mock

from PIL import Image

import opening_free_play_passive_l as passive
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_free_play_first_hit import Pixels
from test_opening_free_play_pair import frame


class PassiveL(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.p = Pixels()
        g = cls.p.first
        cls.ref = passive.References(g.ref,g.staff,g.stem,g.letter,cls.p.clef,cls.p.score_atlas,cls.p.score_frame)
        clear_clef = Image.new("RGB",(64,160),(0,255,0))
        cls.left_ref = passive.References(g.ref,g.staff,g.stem,g.letter,clear_clef,cls.p.score_atlas,cls.p.score_frame)

    def new(self,role="original",*,ref=None):
        g = self.p.first
        scope = object()
        obs = passive.Observer(self.ref if ref is None else ref,g.selector.selector,scope,role,frame(30,g.selected),
                               Interval(46*NS_MS,52*NS_MS),Interval(104*NS_MS,110*NS_MS))
        return obs

    def push(self,obs,time,x=None,*,image=None,rgb565=False):
        return obs.push(passive.OwnedShot(obs.scope,obs.role,frame(
            time,image if image is not None else self.p.render(x,rgb565=rgb565),width=3)))

    def begin(self,role="original",*,rgb565=False,ref=None):
        obs = self.new(role,ref=ref)
        for t in (125,180,232,284):
            self.assertIsNone(self.push(obs,t,rgb565=rgb565))
        for t,x in ((345,629),(365,625),(385,621),(405,617),(425,613)):
            self.assertIsNone(self.push(obs,t,x,rgb565=rgb565))
        self.assertTrue(obs.qualified)
        return obs

    def through(self,obs,end,*,rgb565=False):
        for x in range(609,end-1,-4):
            t = 425+5*(613-x)
            result = self.push(obs,t,x,rgb565=rgb565)
            if result is not None:
                return result
        return obs.finish()


    def test_unseparable_authored_shape_and_zero_score_refuse_separately(self):
        g = self.p.first
        clear = Image.new("RGB",g.stem.size,g.stem.getpixel((0,0)))
        with self.assertRaisesRegex(Unobserved,"^passive_l_anchor_stencil$"):
            passive.References(g.ref,g.staff,clear,g.letter,self.p.clef,self.p.score_atlas,self.p.score_frame)
        repeated = self.p.score_atlas.copy()
        repeated.paste(repeated.crop((0,0,12,20)),(0,20))
        with self.assertRaisesRegex(Unobserved,"^passive_l_anchor_score_ones$"):
            passive.References(g.ref,g.staff,g.stem,g.letter,self.p.clef,repeated,self.p.score_frame)


    def test_sparse_authored_score_ink_beats_dense_same_background(self):
        g = self.p.first
        # The old source gate demanded 30 points and the raw .96 check
        # alone would accept this five-pixel digit change as an unchanged tile.
        points = [(x,5) for x in range(5)]
        rgb565 = [i&248 for i in range(256)]+[i&252 for i in range(256)]+[i&248 for i in range(256)]
        for name,x in (("changed_ones",123),("changed_higher",19)):
            with self.subTest(name=name):
                atlas,plate=self.p.score_atlas.copy(),self.p.score_frame.copy()
                if name=="changed_ones":
                    atlas.paste(atlas.crop((0,0,12,20)),(0,160))
                    for u,v in points:
                        old=atlas.getpixel((u,160+v))
                        atlas.putpixel((u,160+v),tuple(255-c for c in old))
                else:
                    plate.paste(atlas.crop((0,160,12,180)),(x,60))
                    for u,v in points:
                        old=plate.getpixel((x+u,60+v))
                        plate.putpixel((x+u,60+v),tuple(255-c for c in old))
                baseline=self.p.render(609)
                baseline.paste(plate,(0,300))
                baseline.paste(atlas.crop((0,0,12,20)),(123,360))
                alternative=atlas.crop((0,160,12,180))
                bad=baseline.copy()
                bad.paste(alternative,(x,360))
                tile_delta=sum(baseline.getpixel((x+u,360+v))!=bad.getpixel((x+u,360+v))
                               for u in range(12) for v in range(20))
                self.assertEqual(tile_delta,5)
                self.assertGreaterEqual((240-tile_delta)/240,.96)
                ref=passive.References(g.ref,g.staff,g.stem,g.letter,self.p.clef,atlas,plate)
                noisy=baseline.copy()
                noisy.putpixel((x,365),bad.getpixel((x,365)))  # tolerate one genuine bad cell
                for mask in (None,rgb565):
                    apply=lambda im:im if mask is None else im.point(mask)
                    self.assertEqual(ref.inspect(apply(baseline),()),None)
                    self.assertEqual(ref.inspect(apply(noisy),()),None)
                    with self.assertRaisesRegex(Unobserved,"^passive_l_zero_score$"):
                        ref.inspect(apply(bad),())
                if name=="changed_higher":
                    equal=plate.copy()
                    equal.paste(alternative,(x,60))  # optically identical high digit
                    with self.assertRaisesRegex(Unobserved,"^passive_l_anchor_score_higher$"):
                        passive._zero_score_tiles(atlas.load(),equal.load())

    def test_sparse_tie_and_full_tile_noise_are_still_refused(self):
        points=tuple((i,0,(30,30,30)) for i in range(240))
        witness=passive._ScoreTile(points,(frozenset(range(4)),))
        img=Image.new("RGB",(240,1),(30,30,30))
        img.putpixel((0,0),(200,200,200))
        self.assertTrue(witness.zero(img.load()))
        img.putpixel((1,0),(200,200,200))
        self.assertFalse(witness.zero(img.load()))  # two of four is no winner
        img=Image.new("RGB",(240,1),(30,30,30))
        for i in range(60,70):
            img.putpixel((i,0),(200,200,200))
        self.assertFalse(witness.zero(img.load()))  # whole-tile floor unchanged

    def test_same_exact_moving_l_zero_award_reaches_both_sides_and_far_bin(self):
        for role,rgb565 in (("original",True),("port",False)):
            with self.subTest(role=role):
                obs = self.begin(role,rgb565=rgb565)
                result = self.through(obs,201,rgb565=rgb565)
                self.assertEqual((result.approach,result.crossing,result.beyond_window),
                                 ("OBSERVED","SAMPLED_BOTH_SIDES","STILL_VISIBLE"))
                self.assertEqual(result.native_miss,"NOT_VERIFIED")

    def test_occlusion_at_boundary_cannot_claim_crossing_or_miss(self):
        obs = self.begin()
        self.through(obs,241)
        # Graphics that formerly supply both exact passes are gone at the
        # next bracket. Whether they are hidden or removed is not identified.
        result = self.push(obs,2305,image=self.p.render(None))
        self.assertEqual((result.approach,result.crossing,result.disappearance,result.native_miss),
                         ("OBSERVED","NOT_VERIFIED","UNRESOLVED","NOT_VERIFIED"))
        with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
            self.push(obs,2325,233)


    def test_terminal_optics_do_not_reopen_an_owned_scored_path(self):
        for fault,reason in (("none",passive.CLEAR_SUPPORT),("foreign",passive.UNKNOWN_PIXELS)):
            for role,rgb565 in (("original",True),("port",False)):
                with self.subTest(fault=fault,role=role):
                    obs=self.begin(role,rgb565=rgb565)
                    self.through(obs,205,rgb565=rgb565)
                    self.assertEqual(obs.x,205)
                    self.assertTrue(obs.beyond)
                    self.assertIsNone(obs.done)
                    image=self.p.render(None,rgb565=rgb565)
                    if fault=="foreign":
                        x,y,_=self.ref.shapes[205,0][0][0]
                        image.putpixel((x,y),tuple((128+c)%256 for c in image.getpixel((x,y))))
                    result=self.push(obs,2485,image=image)
                    self.assertEqual((result.reason,result.beyond_window,result.disappearance,result.native_miss),
                                     (reason,"STILL_VISIBLE","UNRESOLVED","NOT_VERIFIED"))
                    with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
                        self.push(obs,2510,201)  # a later image can never resume this track

    def test_generated_clef_support_losses_are_not_actual_occlusion(self):
        g=self.p.first
        clef=Image.new("RGB",(64,160),(2,2,2))  # generated full conservative occlusion
        ref=passive.References(g.ref,g.staff,g.stem,g.letter,clef,self.p.score_atlas,self.p.score_frame)
        image=self.p.render(None)
        self.assertEqual(ref.unresolved_terminal(image,205,4),passive.CLEF_SUPPORT)
        self.assertEqual(ref.unresolved_terminal(image,169,8),passive.SEARCH_FLOOR)


    def left_ready(self,role,rgb565,*,to_boundary):
        obs=self.begin(role,rgb565=rgb565,ref=self.left_ref)
        self.through(obs,205,rgb565=rgb565)
        self.assertTrue(obs.beyond)
        self.assertEqual(obs.x,205)
        if to_boundary:
            for i,x in enumerate(range(201,172,-4)):
                image=self.p.render(x,clef=False,rgb565=rgb565)
                self.assertIsNone(self.push(obs,2485+20*i,image=image))
            self.assertIsNone(self.push(obs,2640,image=self.p.render(170,clef=False,rgb565=rgb565)))
            self.assertEqual(obs.x,170)
        return obs

    def test_same_scrolling_l_reaches_exact_authored_clipped_aperture(self):
        for role,rgb565 in (("original",True),("port",False)):
            with self.subTest(role=role):
                obs=self.left_ready(role,rgb565,to_boundary=True)
                image=self.p.render(163,clef=False,rgb565=rgb565)
                result=self.push(obs,2660,image=image)
                self.assertEqual(obs.x,163)
                self.assertEqual((result.reason,result.crossing,result.beyond_window,result.disappearance,result.native_miss),
                                 ("passive_l_visible_at_left_boundary","SAMPLED_BOTH_SIDES","STILL_VISIBLE",
                                  "NOT_VERIFIED","NOT_VERIFIED"))
                with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
                    self.push(obs,2675,image=self.p.render(160,clef=False,rgb565=rgb565))

    def test_new_left_aperture_stops_foreign_or_ambiguous_candidate(self):
        for fault in ("foreign","ambiguous"):
            with self.subTest(fault=fault):
                # Build an independently distinguishable false competitor,
                # or make two different origins have the same two-pass model.
                aliases={(196,0):self.left_ref.shapes[197,0]} if fault=="ambiguous" else {}
                with mock.patch.dict(self.left_ref.shapes,aliases):
                    obs=self.left_ready("port",False,to_boundary=False)
                    self.assertIsNone(self.push(obs,2485,image=self.p.render(201,clef=False)))
                    bad=self.p.render(197,clef=False,draws=(0,) if fault=="foreign" else (0,1))
                    result=self.push(obs,2505,image=bad)
                    self.assertEqual((result.disappearance,result.native_miss),("UNRESOLVED","NOT_VERIFIED"))
                    self.assertEqual(obs.x,201)
                    with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
                        self.push(obs,2525,image=self.p.render(193,clef=False))

    def test_possible_origins_under_clip_censor_and_keep_score_gate(self):
        obs=self.left_ready("original",True,to_boundary=True)
        clipped=self.p.render(163,clef=False,rgb565=True)
        result=self.push(obs,2665,image=clipped)
        self.assertEqual((result.reason,result.disappearance),(passive.SEARCH_FLOOR,"UNRESOLVED"))
        self.assertEqual(obs.x,170)
        obs=self.left_ready("original",True,to_boundary=True)
        changed=clipped.copy()
        changed.paste(self.p.score_atlas.crop((0,60,12,80)),(123,360))
        with self.assertRaisesRegex(Unobserved,"passive_l_zero_score"):
            self.push(obs,2665,image=changed)

    def test_host_refuses_terminal_explanation_without_already_verified_beyond(self):
        from dataclasses import asdict
        import hosted_free_play_passive_l as host
        label=passive.CLEAR_SUPPORT
        bare=passive.Result("OBSERVED","SAMPLED_BOTH_SIDES","NOT_VERIFIED","UNRESOLVED",label)
        with self.assertRaises(ValueError):
            host.checked(asdict(bare),selector=host.OBSERVED)
        good=replace(bare,beyond_window="STILL_VISIBLE")
        self.assertEqual(host.checked(asdict(good),selector=host.OBSERVED)["disappearance"],"UNRESOLVED")
        with self.assertRaises(ValueError):
            host.checked(asdict(replace(good,native_miss="OBSERVED")),selector=host.OBSERVED)

    def test_frozen_and_foreign_stem_or_letter_cannot_pass(self):
        obs = self.begin()
        with self.assertRaisesRegex(Unobserved,"passive_l_frozen"):
            for t in range(445,566,20):
                self.push(obs,t,613)
        for draws in ((0,), (1,)):
            obs = self.begin()
            image = self.p.render(609,draws=draws)
            stop = self.push(obs,445,image=image)
            self.assertEqual((stop.crossing,stop.reason),("NOT_VERIFIED","passive_l_note_unresolved"))
        obs = self.begin()
        foreign = self.p.render(609,draws=(0,))
        for y in range(5,19):
            for x in range(6,18):
                if x % 4 == 0 or x + y == 20:
                    foreign.putpixel((609+x,345+y),(16,221,34))
        self.assertEqual(self.push(obs,445,image=foreign).reason,"passive_l_note_unresolved")
        obs = self.begin()
        with self.assertRaisesRegex(Unobserved,"passive_l_shifted_note"):
            self.push(obs,445,image=self.p.render(609,dy=12))

    def test_award_or_wrong_song_or_foreign_score_digit_refuse(self):
        for x in (123,19):
            obs = self.begin()
            img = self.p.render(609)
            img.paste(self.p.score_atlas.crop((0,60,12,80)),(x,360))
            with self.assertRaisesRegex(Unobserved,"passive_l_zero_score"):
                self.push(obs,445,image=img)
        obs = self.begin()
        image = self.p.render(609)
        image.paste(Image.new("RGB",(640,300),(211,12,239)),(0,0))
        with self.assertRaisesRegex(Unobserved,"passive_l_context"):
            self.push(obs,445,image=image)

    def test_missing_or_stale_capture_owner_or_role_cannot_bridge_hidden_crossing(self):
        obs = self.begin()
        self.through(obs,241)
        result = self.push(obs,2395,225)
        self.assertEqual((result.approach,result.crossing,result.reason),
                         ("OBSERVED","NOT_VERIFIED","passive_l_sample_gap"))
        for which in ("role","scope"):
            obs = self.begin()
            row = passive.OwnedShot(obs.scope,"original",frame(445,self.p.render(609),width=3))
            with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
                obs.push(replace(row,**{which: "port" if which == "role" else object()}))
        obs = self.begin()
        # A too-old frame with the correct owned appearance cannot refill a gap.
        self.assertEqual(self.push(obs,406,609).reason,"passive_l_sample_gap")
        obs = self.begin()
        with self.assertRaisesRegex(Unobserved,"passive_l_clock"):
            obs.push(passive.OwnedShot(obs.scope,obs.role,frame(445,self.p.render(609),width=43)))

    def test_capture_entry_uses_one_scope_and_closes_passive_recorder(self):
        import hosted_story_actor_motion as actor
        import native_input_trace as auth
        import opening_a01_actor_tail_bridge as bridge
        import opening_escape_x11 as transport
        import opening_first_route as owner
        import opening_x11_diagnostic as x11

        window = mock.Mock(spec=owner.OwnedOpeningWindow,role="port",depth=24,exact_focus=True,
                           display=":70",xid=101,expected_pid=150,env={})
        score = mock.Mock()
        score.done = None
        score.entry.count = 0
        score.push.side_effect = lambda row: setattr(score,"done",row)
        lease = mock.MagicMock()
        listen = lease.__enter__.return_value
        check = mock.Mock(return_value=None)
        up = Interval(104*NS_MS,110*NS_MS)
        with (mock.patch.object(auth,"owned_root_xid",return_value=50),
              mock.patch.object(transport,"recorder",return_value=lease) as record,
              mock.patch.object(x11,"_bind"),mock.patch.object(x11,"Display"),
              mock.patch.object(bridge,"_same_window") as same,
              mock.patch.object(bridge,"_app_image",return_value=self.p.render(629)) as grab,
              mock.patch.object(passive,"Observer",return_value=score) as init,
              mock.patch.object(passive.time,"monotonic_ns",side_effect=range(200*NS_MS,200*NS_MS+5)),
              mock.patch.object(passive.time,"sleep")):
            with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
                passive.capture_after_play(window,self.ref,None,passive.Played(object(),None,None,up),
                                           check,lambda:None,passive=True)
            played = passive.Played(window,None,None,up)
            self.assertIs(passive.capture_after_play(window,self.ref,None,played,check,lambda:None,passive=True),
                          score.finish.return_value)
        record.assert_called_once_with(window,factory=actor.PassiveActorInput)
        row, = score.push.call_args.args
        self.assertIs(row.scope,init.call_args.args[2])
        self.assertEqual(row.role,"port")
        self.assertEqual(same.call_count,2)
        self.assertEqual(grab.call_count,1)
        self.assertEqual(listen.check_clear.call_args_list,[mock.call(focus=True)]*2)
        listen.finish.assert_called_once()
        window.command.assert_not_called()
        window.click.assert_not_called()

    def test_strict_opt_in_and_source_bins(self):
        with self.assertRaisesRegex(Unobserved,"passive_l_owner"):
            passive.capture_after_play(mock.Mock(),None,None,None,None,None)
        self.assertEqual(passive.cursor_bin(238),(869211,869651))
        self.assertLess(passive.cursor_bin(239)[1],passive.NOTE_PCM)
        self.assertGreater(passive.cursor_bin(237)[0],passive.NOTE_PCM)
        self.assertLessEqual(passive.cursor_bin(206)[0],passive.NOTE_PCM+passive.BAD)
        self.assertGreater(passive.cursor_bin(205)[0],passive.NOTE_PCM+passive.BAD)

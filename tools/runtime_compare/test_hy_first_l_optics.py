"""Generated pixels, no original game assets used in the portable tests."""
import struct
import unittest
from unittest.mock import patch
from native.hy_first_l_optics import BgrBitmap, BPP, FIRST_PCM, FirstLOptics, ROI, X_AT_TARGET


KEY = (0, 255, 0)
LETTER = {(u, v): (232, 208, 176) for u in range(4, 15) for v in range(5, 19)
          if u < 8 or v >= 15}
STEM = {(u, v): (40, 176, 216) for u in range(17, 20) for v in range(2, 58)}
STEM.update({(u, v): (80, 152, 192) for u in range(10, 20) for v in range(57, 62)})


def staff(x, y):
    return (72 + (3*x + y) % 49, 96 + 11*(y % 7), 58 + (x + 11*y) % 65)


class Generated:
    def __init__(self, w, h, drawing):
        self.w, self.h, self.pixel = w, h, drawing


def models():
    alphabet = Generated(270, 69, lambda x,y: LETTER.get((x-162,y), KEY))
    notes = Generated(135, 132, lambda x,y: STEM.get((x-27,y-66), KEY))
    sheet = Generated(486, 180, staff)
    return FirstLOptics(alphabet, notes, sheet)


def sample(at_x):
    return (FIRST_PCM//441 + X_AT_TARGET - at_x) * 441 + 17


def packed(color, layout):
    r, g, b = color
    if layout == "rgb565le":
        return ((r>>3)<<11 | (g>>2)<<5 | b>>3).to_bytes(2,"little")
    if layout == "rgb555le":
        return ((r>>3)<<10 | (g>>3)<<5 | b>>3 | 0x8000).to_bytes(2,"little")
    return bytes((b,g,r,213))[:BPP[layout]]


def canvas(layout, poses, *, paint_staff=staff, changes=None):
    """Fixture compositor, not a screenshot or original runtime simulation."""
    rx, ry, rw, rh = ROI
    fields = {(x,y): paint_staff(x-154,y-300) for x in range(rx,rx+rw) for y in range(ry,ry+rh)}
    for px, dy, letter, stem in poses:
        for group in (stem, letter):
            for (u,v), color in group.items():
                coord = (px+u,345+dy+v)
                if coord in fields:
                    fields[coord] = color
    if changes:
        fields.update(changes)
    return b"".join(packed(fields[x,y],layout) for y in range(ry,ry+rh) for x in range(rx,rx+rw))


class AtlasOpticsTests(unittest.TestCase):
    def test_motion_is_from_pixels_in_all_four_directdraw_layouts(self):
        optics = models()
        for layout in BPP:
            wanted = [0,16,12,8,4,0]
            got = [optics.displacement(layout, canvas(layout, [(x,dy,LETTER,STEM)]), sample(x))
                   for x,dy in zip((242,239,236,233,230,227),wanted)]
            self.assertEqual(got,wanted,layout)
        # A non-profile-amplitude change in captured pixels remains measurable.
        self.assertEqual(optics.displacement("bgr24",canvas("bgr24",[(238,5,LETTER,STEM)]),sample(238)),5)

    def test_wrong_l_occurrence_stale_cropped_erased_and_missing_stem_stay_unknown(self):
        optics = models()
        variants = [
            ([(243, 0, LETTER, STEM)], 238),  # wrong horizontal occurrence for the chart cursor
            ([(238, 0, LETTER, STEM)], 234),  # held earlier pixels/advanced chart
            ([(230, 0, LETTER, STEM),(270, 0, LETTER, STEM)], 230),  # second real L is ambiguous
            ([(238, 0, LETTER,{})],238),     # same glyph, missing stem
            ([(238, 0, {}, STEM)],238),     # notes of same lane are not the letter L
            ([],238),                       # plain staff, no note
            ([(189, 0, LETTER, STEM)],189),  # would require a clipped cell
            ([(238,-1,LETTER,STEM)],238),    # negative top edge is outside this ROI
            ([(238,17,LETTER,STEM)],238),    # unsupported positive shift
        ]
        for desc, x in variants:
            data = canvas("rgb565le", desc)
            self.assertIsNone(optics.displacement("rgb565le", data, sample(x)))

    def test_partial_foreground_and_changed_background_do_not_get_score_or_flat_credit(self):
        optics=models()
        for position in ((242,350), (238,345), (257,364)):  # glyph, transparent staff, stem
            data = canvas("bgrx32",[(238,0,LETTER,STEM)],changes={position:(255,0,0)})
            self.assertIsNone(optics.displacement("bgrx32",data,sample(238)))
        data = canvas("bgr24",[(238,0,LETTER,STEM)],paint_staff=lambda _x,_y:(105,32,55))
        self.assertIsNone(optics.displacement("bgr24",data,sample(238)))
        data = canvas("bgr24",[(238,0,LETTER,STEM)])
        self.assertIsNone(optics.displacement("bgr24",data[:-3],sample(238)))
        self.assertIsNone(optics.displacement("rgba8",data,sample(238)))

    def test_late_in_bounds_overlap_is_not_the_left_crop_limit(self):
        optics = models()
        layout = "bgr24"

        # A generated pixel within the source-backed GClef rectangle, not
        # original clef art. It reaches a transparent staff cell as L moves
        # from x214 to x206, without replacing the L letter or stem.
        overlay = {(207, 345): (255, 0, 0)}
        early = [(214, 0, LETTER, STEM)]
        late = [(206, 0, LETTER, STEM)]
        self.assertEqual(optics.displacement(layout, canvas(layout, early, changes=overlay), sample(214)), 0)
        self.assertEqual(optics.displacement(layout, canvas(layout, late), 883507), 0)
        self.assertIsNone(optics.displacement(layout, canvas(layout, late, changes=overlay), 883507))

        last_left = canvas(layout, [(190, 0, LETTER, STEM)])
        first_right = canvas(layout, [(281, 0, LETTER, STEM)])
        self.assertEqual(optics.displacement(layout, last_left, 890819), 0)
        self.assertEqual(optics.displacement(layout, first_right, 850248), 0)
        with patch("native.hy_first_l_optics._rgb", side_effect=AssertionError("crop bound must precede matching")):
            self.assertIsNone(optics.displacement(layout, last_left, 890820))  # x189
            self.assertIsNone(optics.displacement(layout, first_right, 850247))  # x282

    def test_scored_bounce_flat_occlusion_crop_and_timing_remain_distinct(self):
        from compare_hy_first_l_frames import HEADER, analyze, validate
        from native.hy_sr_canvas import _frame_optics

        optics = models()
        layout = "bgr24"
        ticks = (0, 30_000, 60_000, 90_000, 120_000, 150_000, 180_000, 216_000)
        expected = (0, 16, 12, 8, 4, 0, 0, 0)
        xs = (242, 238, 234, 230, 226, 222, 218, 214)
        def run(kind):
            statuses, rows = [], []
            for seq, (at, x, dy) in enumerate(zip(ticks, xs, expected)):
                if kind == "flat":
                    dy = 0
                if kind == "crop" and seq >= 2:
                    x = 189
                elif kind == "timing" and seq >= 2:
                    at += 35_000  # Valid records, but a 65ms elapsed gap.
                # One synthetic overlay pixel changes a transparent hole.
                # Every opaque letter/stem pixel is unchanged.
                changes = {(x, 345 + dy): (255, 0, 0)} if kind == "clef_hole" and seq == 2 else None
                data = canvas(layout, [(x, dy, LETTER, STEM)], changes=changes)
                cursor = sample(x)
                matched = optics.displacement(layout, data, cursor)
                statuses.append(_frame_optics(data, cursor, matched))
                record = {"kind": "frame", "t_us": at, "seq": seq}
                if matched is not None:
                    record["note_dy"] = matched
                rows.append(record)
            def anchor(name, at, **extra):
                return {"kind": "anchor", "name": name, "t_us": at, "action_id": "first_l", **extra}
            rows[1:1] = [anchor("input_received", 20_000), anchor("judgment", 21_000, score_delta=35)]
            rows.append(anchor("window_end", rows[-1]["t_us"]))
            return analyze(validate({**HEADER, "source": "original"}, rows)), statuses

        for kind, motion, reason, second_post_status in (
                ("bounce", "observed_excursion_return", [], "matched_displaced"),
                ("flat", "observed_flat", [], "matched_zero"),
                ("clef_hole", "inconclusive", ["note_sample_unobserved"], "unmatched_clef_envelope"),
                ("crop", "inconclusive", ["note_sample_unobserved"], "left_of_aperture"),
                ("timing", "inconclusive", ["temporal_coverage_missing"], "matched_displaced")):
            with self.subTest(kind=kind):
                outcome, statuses = run(kind)
                self.assertEqual((outcome["native_outcome"], outcome["score_delta"]), ("keyed_score", 35))
                self.assertEqual((outcome["motion"], outcome["issues"]), (motion, reason))
                self.assertEqual(statuses[2], second_post_status)

    def test_failed_strict_pose_witness_distinguishes_scope_underlay_and_ambiguity(self):
        optics = models()
        x, dy = 233, 8
        good = (x, dy, LETTER, STEM)
        for layout in BPP:
            with self.subTest(layout=layout):
                exact = canvas(layout, [good])
                self.assertEqual(optics.displacement(layout, exact, sample(x)), dy)
                self.assertIsNone(optics.unmatched_witness(layout, exact, sample(x)))
                for poses, changes, expected in (
                        ([(x + 5, dy, LETTER, STEM)], None, "projected_x_mismatch"),
                        ([good], {(x, 345 + dy): (255, 0, 0)}, "transparent_underlay_changed"),
                        ([good], {(x + 4, 345 + dy + 5): (255, 0, 0)}, "opaque_unmatched_in_scope"),
                        ([(x, 17, LETTER, STEM)], None, "opaque_unmatched_in_scope"),
                        ([(x, -1, LETTER, STEM)], None, "opaque_unmatched_in_scope"),
                        ([good, (x + 35, dy, LETTER, STEM)], None, "ambiguous_pose")):
                    data = canvas(layout, poses, changes=changes)
                    self.assertIsNone(optics.displacement(layout, data, sample(x)))
                    self.assertEqual(optics.unmatched_witness(layout, data, sample(x)), expected)
                self.assertIsNone(optics.unmatched_witness(layout, exact, sample(189)))

    def test_bmp_bottom_up_bgr_stride_not_rgba(self):
        # Two 24-bit pixels per row plus nonzero padding, bottom row first.
        rgb = bytes([3,2,1,6,5,4,255,255,9,8,7,12,11,10,255,255])
        header = b"BM" + bytes(8) + struct.pack("<IIiiHHI",54,40,2,2,1,24,0) + bytes(20)
        bmp=BgrBitmap(header+rgb,(2,2))
        self.assertEqual(bmp.pixel(0,0),(7,8,9))
        self.assertEqual(bmp.pixel(1,1),(4,5,6))
        with self.assertRaises(ValueError):
            BgrBitmap(header+rgb[:-1],(2,2))


# Separate generated compositor: raster via the source machine's forward
# accumulator, not the inverse address equations used by the candidate.
_CLEF_MARKS = {(x,y): (18+x%11, 25+y%13, 21) for x in range(38,49) for y in range(50,63)
               if x+y != 101}
_CLEF_MARKS.update({(62,y): (8,9,11) for y in range(48,73)})


def _forward(source, target):
    drawn, s, d, ns, nd = {}, 0, 0, 0, 0
    span = max(source, target)
    for _ in range(span):
        drawn[d] = s
        ns += source
        nd += target
        if ns >= span:
            ns -= span
            s += 1
        if nd >= span:
            nd -= span
            d += 1
    return drawn


def _canonical(color, layout):
    value = packed(color, layout)
    if layout == "rgb555le":  # Canonical source packer does not set bit 15.
        return bytes((value[0], value[1] & 127))
    return value


def _clef_canvas(layout, notes, phase, marks, *, paint_staff=staff, changes=None):
    rx, ry, rw, rh = ROI
    fields = {(x,y): paint_staff(x-154,y-300) for x in range(rx,rx+rw) for y in range(ry,ry+rh)}
    native_key = _canonical(KEY, layout)
    for x, dy, glyph, stem in notes:
        for raw in (stem, glyph):
            for (u,v), value in raw.items():
                dst = x+u, 345+dy+v
                if dst in fields and _canonical(value, layout) != native_key:
                    fields[dst] = value

    w, h = 48+phase*8, 120+phase*20
    dx, dy = 140+(96-w)//2, 270+(240-h)//2
    for v, sv in _forward(160,h).items():
        for u, su in _forward(64,w).items():
            dst = dx+u, dy+v
            value = marks.get((su,sv), KEY)
            if dst in fields and _canonical(value, layout) != native_key:
                fields[dst] = value
    if changes:
        fields.update(changes)
    return b"".join(_canonical(fields[x,y],layout) for y in range(ry,ry+rh) for x in range(rx,rx+rw))


class StagedClefCompositorTests(unittest.TestCase):
    @staticmethod
    def model(marks=_CLEF_MARKS, *, glyph=LETTER, stem=STEM, paint_staff=staff):
        from native.hy_first_l_optics import ClefCompositedFirstL
        return ClefCompositedFirstL(
            Generated(270,69,lambda x,y: glyph.get((x-162,y), KEY)),
            Generated(135,132,lambda x,y: stem.get((x-27,y-66), KEY)),
            Generated(486,180,paint_staff),
            Generated(64,160,lambda x,y: marks.get((x,y), KEY)),
        )

    def test_exact_composite_restores_pixel_proof_without_changing_the_strict_matcher(self):
        match, strict = self.model(), models()
        for layout in BPP:
            with self.subTest(layout=layout):
                for phase in (2, 3, 4, 5, 6):
                    # The synthetic stroke reaches the full cell's letter at
                    # each lawful GREAT-family phase, with disjoint clef ink.
                    x = (212+phase*4)-7
                    data = _clef_canvas(layout, [(x,0,LETTER,STEM)], phase, _CLEF_MARKS)
                    self.assertIsNone(strict.displacement(layout,data,sample(x)))
                    self.assertEqual(match.probe(layout,data,sample(x)),("matched_overwrite",0))
                data = _clef_canvas(layout, [(229,12,LETTER,STEM)], 6, _CLEF_MARKS)
                self.assertEqual(match.probe(layout,data,sample(229)),("matched_overwrite",12))

    def test_no_note_illegal_phase_and_nonmatching_pixels_do_not_supply_dy(self):
        match = self.model()
        x, layout = 229, "bgr24"
        pose = [(x,0,LETTER,STEM)]
        read = lambda frame: match.probe(layout,frame,sample(x))
        self.assertEqual(read(_clef_canvas(layout, [], 6, _CLEF_MARKS)),("no_note_composite",None))
        for phase in (0,1):
            self.assertEqual(read(_clef_canvas(layout, pose, phase, _CLEF_MARKS)),("unverified",None))
        for changed in ({(233,350):(8,9,12)},   # One incorrect clef colour.
                        {(247,364):(255,0,0)},  # Unexplained visible stem corruption.
                        {(230,345):(255,0,0)},  # Unexplained transparent staff pixel.
                        {(193,395):(255,0,0)}): # Unknown overlay in the phase witness area.
            self.assertEqual(read(_clef_canvas(layout,pose,6,_CLEF_MARKS,changes=changed)),("unverified",None))
        wrong_x = _clef_canvas(layout,[(230,0,LETTER,STEM)],6,_CLEF_MARKS)
        self.assertEqual(read(wrong_x),("unverified",None))
        other_l = _clef_canvas(layout,pose+[(270,0,LETTER,STEM)],6,_CLEF_MARKS)
        self.assertEqual(read(other_l),("ambiguous",None))
        data = _clef_canvas(layout,pose,6,_CLEF_MARKS)
        self.assertEqual(match.probe(layout,data,sample(189)),("outside_aperture",None))
        self.assertEqual(match.probe(layout,data,sample(236)),("outside_clef",None))
        self.assertEqual(match.probe(layout,data[:-1],sample(x)),("unverified",None))

    def test_packed_aliases_and_missing_independent_support_remain_unknown(self):
        layout, x = "rgb565le", 229
        pose = [(x,0,LETTER,STEM)]
        # Non-identical 24-bit green still becomes the exact green key on
        # the packed 16-bit source. In RGB888 these are real opaque texels.
        alias_ink = {p: ((1,254,1) if p[0] == 62 else rgb) for p,rgb in _CLEF_MARKS.items()}
        model = self.model(alias_ink)
        data = _clef_canvas(layout,pose,6,alias_ink)
        self.assertEqual(model.probe(layout,data,sample(x)),("unverified",None))
        data = _clef_canvas("bgr24",pose,6,alias_ink)
        self.assertEqual(model.probe("bgr24",data,sample(x)),("matched_overwrite",0))
        for group_missing in ([(x,0,LETTER,{})], [(x,0,{},STEM)]):
            data = _clef_canvas(layout,group_missing,6,_CLEF_MARKS)
            self.assertEqual(self.model().probe(layout,data,sample(x)),("unverified",None))

        # Opaque mismatch overlaps at the correct authored location but no
        # independent clef phase is visible anywhere outside that note.
        no_witness = {p:rgb for p,rgb in _CLEF_MARKS.items() if p[0] == 62}
        data = _clef_canvas(layout,pose,6,no_witness)
        self.assertEqual(self.model(no_witness).probe(layout,data,sample(x)),("unverified",None))

    def test_native_atlas_keys_cascade_and_fully_hidden_note_cannot_be_proved(self):
        glyph, stem = dict(LETTER), dict(STEM)
        glyph[17,5] = (1,254,1) # Packed key alias in front of a real stem texel.
        stem[22,25] = (1,254,1) # Packed key alias on a bare staff texel.
        match = self.model(glyph=glyph, stem=stem)
        for layout in BPP:
            rendered = _clef_canvas(layout, [(229,0,glyph,stem)], 6, _CLEF_MARKS)
            self.assertEqual(match.probe(layout,rendered,sample(229)),("matched_overwrite",0))

        # A letter-shaped pattern already present in the stem pass does
        # not prove that any L glyph was submitted or remains visible.
        coincident = {**STEM, **LETTER}
        without_l = _clef_canvas("bgr24",[(229,0,{},coincident)],6,_CLEF_MARKS)
        with_l = _clef_canvas("bgr24",[(229,0,LETTER,coincident)],6,_CLEF_MARKS)
        self.assertEqual(without_l,with_l)
        self.assertEqual(self.model(stem=coincident).probe("bgr24",without_l,sample(229)),
                         ("unverified",None))

        # Ink from a known overlay covers even the last visible note pixel.
        # A matching no-note model doesn't imply absence underneath it.
        wall = {(x,y):(8,9,11) for y in range(160) for x in range(64) if x or y}
        actual = _clef_canvas("bgr24",[(190,0,LETTER,STEM)],6,wall)
        self.assertEqual(self.model(wall).probe("bgr24",actual,sample(190)),("no_note_composite",None))

    def test_recovery_requires_the_measured_optical_pose_not_clock_or_score(self):
        from compare_hy_first_l_frames import HEADER, analyze, validate

        staged, strict = self.model(), models()
        layout = "bgr24"
        def sequence(use_model, mutate=False):
            rows = []
            for i, (t,x,dy,phase) in enumerate(((0,242,0,2), (30000,240,16,6),
                    (60000,238,12,6), (90000,237,8,6), (120000,235,4,6),
                    (150000,229,0,6), (180000,226,0,2), (210000,223,0,2))):
                if i == 1:
                    rows += [dict(kind="anchor",name="input_received",action_id="first_l",t_us=20000),
                             dict(kind="anchor",name="judgment",action_id="first_l",t_us=25000,score_delta=35)]
                changes = {(233,350):(8,9,12)} if mutate and i == 5 else None
                crop = _clef_canvas(layout, [(x,dy,LETTER,STEM)], phase, _CLEF_MARKS, changes=changes)
                optical = strict.displacement(layout,crop,sample(x))
                if use_model and optical is None:
                    status, optical = staged.probe(layout,crop,sample(x))
                    self.assertEqual(status,"unverified" if mutate else "matched_overwrite")
                row = dict(kind="frame",seq=i,t_us=t)
                if optical is not None:
                    row["note_dy"] = optical
                rows.append(row)
            rows.append(dict(kind="anchor",name="window_end",action_id="first_l",t_us=210000))
            return analyze(validate({**HEADER,"source":"original"},rows))

        before = sequence(False)
        self.assertEqual((before["motion"],before["issues"]),("inconclusive",["note_sample_unobserved"]))
        after = sequence(True)
        self.assertEqual(after["motion"],"observed_excursion_return")
        corrupt = sequence(True,mutate=True)
        self.assertEqual((corrupt["motion"],corrupt["issues"]),("inconclusive",["note_sample_unobserved"]))

    def test_wrong_draw_order_and_indistinguishable_phase_refused(self):
        match, layout = self.model(), "bgr24"
        x = 229
        here = [(x,0,LETTER,STEM)]
        # Restore the authored letter over the clef, as if it had been drawn
        # last. This is not the authored full game canvas composition.
        note_ink = {(x+u,345+v):c for group in (STEM,LETTER) for (u,v),c in group.items()}
        frame = _clef_canvas(layout, here, 6, _CLEF_MARKS, changes=note_ink)
        self.assertEqual(match.probe(layout,frame,sample(x)),("unverified",None))

        # Two phase model entries with identical actual visible support are
        # observationally indistinguishable. Inject this only at the model
        # boundary to verify that an alias never qualifies an exact return.
        groups,seeds,base,ink,background = match._references(layout)
        frame = _clef_canvas(layout, here, 6, _CLEF_MARKS)
        with patch.object(match,"_references",return_value=(
            groups,seeds,base,{**ink,5:ink[6]},{**background,5:background[6]},
        )):
            self.assertEqual(match.probe(layout,frame,sample(x)),("ambiguous",None))


class OptionalClefLoadTests(unittest.TestCase):
    def test_exact_pack_base_and_separately_pinned_clef_or_unmodified_optics(self):
        import ctypes as C
        import hashlib
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from types import SimpleNamespace

        from native import hy_first_l_optics as optics

        def bmp(width, height):
            rgb = bytes((0,255,0))*width
            body = (rgb + bytes(-len(rgb) % 4))*height
            return (b"BM" + struct.pack("<II",54+len(body),0)
                    + struct.pack("<IIiiHHI",54,40,width,height,1,24,0) + bytes(20) + body)

        def digest(data):
            return hashlib.sha256(data).hexdigest()

        atlas = tuple(bmp(*size) for _,size,_ in optics.IMAGES)
        # Realistically shaped references with enough differing L/stem ink
        # for the old loader. This is synthetic, not an original asset pin.
        atlas = list(atlas)
        for i,(w,h,ox,oy,drawn) in enumerate(((270,69,162,0,LETTER),(135,132,27,66,STEM))):
            image = bytearray(atlas[i])
            pitch = (w*3+3)&~3
            for (u,v),(r,g,b) in drawn.items():
                p = 54 + (h-1-oy-v)*pitch + (ox+u)*3
                image[p:p+3] = bytes((b,g,r))
            atlas[i] = bytes(image)
        manifest = tuple((len(blob),size,digest(blob)) for blob,(_,size,_) in zip(atlas,optics.IMAGES,strict=True))
        clef = bmp(64,160)

        class Feed:
            def __init__(self, content, length=None):
                self.content, self.length, self.calls = content, length, []

            def __call__(self, _path, out, size):
                self.calls.append(out)
                C.memmove(out,self.content,min(len(self.content),size))
                return self.length

        with TemporaryDirectory() as d:
            root = Path(d).resolve()
            seed = b"generated pack pin canary"
            (root/"SR.pak").write_bytes(seed)
            libpath = root/"test-helper.dll"
            libpath.touch()
            for enabled,pin,length,payload,success in (
                    (True,None,len(clef),clef,False),                         # Dormant.
                    (False,digest(clef),len(clef),clef,False),                # Not keyed.
                    (True,digest(clef),len(clef),clef,True),
                    (True,digest(clef),len(clef),clef[:-1]+b"x",False),      # Wrong hash.
                    (True,digest(clef),optics.CLEF_MAX_BYTES+1,clef,False),  # Bad ABI size.
                    (True,digest(clef),0,clef,False),                        # Member unavailable.
                    (True,digest(bmp(63,160)),len(bmp(63,160)),bmp(63,160),False), # Wrong shape.
            ):
                with self.subTest(enabled=enabled,pin_set=pin is not None,length=length,payload_size=len(payload)):
                    base_feed, clef_feed = Feed(b"".join(atlas),1),Feed(payload,length)
                    backend = SimpleNamespace(UrgalHyFirstLRefs=base_feed)
                    if enabled and pin is not None:
                        backend.UrgalHyFirstLClef = clef_feed
                    with (patch.object(optics.C,"CDLL",return_value=backend),
                          patch.object(optics,"PACK_SIZE",len(seed)),
                          patch.object(optics,"PACK_DIGEST",digest(seed)),
                          patch.object(optics,"IMAGES",manifest),
                          patch.object(optics,"CLEF_SHA256",pin)):
                        result = optics.load_optics(root,libpath,keyed_observation=enabled)
                    self.assertIsInstance(result,optics.FirstLOptics)
                    self.assertEqual(result.clef_composite is not None,success)
                    self.assertEqual(len(clef_feed.calls),int(enabled and pin is not None))
                    self.assertTrue(all(not any(bytes(buf)) for buf in base_feed.calls+clef_feed.calls))

            # A valid new member cannot substitute for *any* original atlas pin.
            broken_feed = Feed(bytes(sum(map(len,atlas))),1)
            untouched_clef = Feed(clef,len(clef))
            backend = SimpleNamespace(UrgalHyFirstLRefs=broken_feed,UrgalHyFirstLClef=untouched_clef)
            with (patch.object(optics.C,"CDLL",return_value=backend),
                  patch.object(optics,"PACK_SIZE",len(seed)),patch.object(optics,"PACK_DIGEST",digest(seed)),
                  patch.object(optics,"IMAGES",manifest),patch.object(optics,"CLEF_SHA256",digest(clef))):
                with self.assertRaisesRegex(ValueError,"canvas_reference_pin"):
                    optics.load_optics(root,libpath,keyed_observation=True)
            self.assertFalse(untouched_clef.calls)


if __name__ == "__main__":
    unittest.main()

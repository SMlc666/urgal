"""Optional Album optical diagnostic; no timing, I/O, or acceptance change.

A live caller would still need independently owned/ordered Album captures.
This compares known type-0 appearance, not game state or screen scanout.
"""
from opening_album_exit import _delta, _rgb, _samples
from opening_escape_stable import Unobserved

WEIGHTS = range(4,128,4)
# Restrict evidence to informative early phases; don't model native's
# separate midpoint specialization or the later Wait/Noise controller.
EARLY = range(16,49,4)
SHIFTS = (3,2,3)
NATIVE_MODELS = ("packed","present565")
MAX_CODES = (31,63,31)


def _expand(code,s):
    return code*255//((1<<(8-s))-1)


def _encoded(c):
    return tuple(x>>s for x,s in zip(c,SHIFTS))


def _expand565(c):
    return tuple(_expand(x,s) for x,s in zip(c,SHIFTS))


def _pixel(a,b,w,model):
    if model=="packed":
        # Pinned scalar 565 routine uses signed floor on each native lane.
        return _expand565(tuple(x+((y-x)*w>>7) for x,y in zip(_encoded(a),_encoded(b))))
    mixed=tuple((x*(128-w)+y*w)>>7 for x,y in zip(a,b))
    return _expand565(_encoded(mixed)) if model=="present565" else mixed


def _predict(a,lo,hi,w,model):
    if model=="present565":
        # A seen RGB565 endpoint may have been quantized after composition:
        # admit every RGB8 source in its encoding bin, not just the
        # canonical decoded color used by the capture.
        lower=tuple((x>>s)<<s for x,s in zip(a,SHIFTS))
        upper=tuple(x+((1<<s)-1) for x,s in zip(lower,SHIFTS))
    else:
        lower=upper=a
    return _pixel(lower,lo,w,model),_pixel(upper,hi,w,model)


def _inside(actual,bounds):
    lo,hi=bounds
    return all(a-2<=c<=b+2 for c,a,b in zip(actual,lo,hi))


def _phase(held,frame,pts,models):
    a,g=_samples(held,pts),_samples(frame,pts)
    pairs=[(x,y) for x,y in zip(a,g) if max(x)>=120]
    if len(pairs)<120:
        return {}
    if models==NATIVE_MODELS and any(
            _expand565(_encoded(p)) != p for pair in pairs for p in pair):
        return {}
    n=len(pairs)
    # Dark background region is independent of the Wait atlas. Test the
    # stationary source too: tolerance cannot turn it into a changed fade.
    if sum(_delta(x,y)<=2 for x,y in pairs)*100>=97*n:
        return {}
    fits={}
    for model in models:
        for w in WEIGHTS:
            count=sum(_inside(y,_predict(x,(0,0,0),(0,0,0),w,model)) for x,y in pairs)
            if count*100>=97*n:
                fits.setdefault(w,set()).add(model)
    return fits


def _heading(held,frame,points,authored,w,models):
    before,seen = _samples(held,points),_samples(frame,points)
    diagnoses=set()
    for model in models:
        lit=dark=separated=0
        for x,y,b in zip(before,seen,authored):
            if model in NATIVE_MODELS:
                if any(_expand565(_encoded(p)) != p for p in (x,y)):
                    continue
                # Don't assume the original source atlas's conversion
                # agrees exactly with the RGB8 reference. Allow one
                # quantized destination code either side for every lane.
                codes=_encoded(b)
                lower_codes=tuple(max(0,i-1) for i in codes)
                upper_codes=tuple(min(cap,i+1) for i,cap in zip(codes,MAX_CODES))
                if model=="present565":
                    lo=tuple(i<<s for i,s in zip(lower_codes,SHIFTS))
                    hi=tuple(((i+1)<<s)-1 for i,s in zip(upper_codes,SHIFTS))
                else:
                    lo,hi=_expand565(lower_codes),_expand565(upper_codes)
            else:
                lo=hi=b
            on=_predict(x,lo,hi,w,model)
            off=_predict(x,(0,0,0),(0,0,0),w,model)
            if max(l-z for l,z in zip(on[0],off[1]))<=4:
                continue
            separated+=1
            fits_on=_inside(y,on)
            fits_off=_inside(y,off)
            lit+=fits_on and not fits_off
            dark+=fits_off and not fits_on
        if separated<40 or separated*100<85*len(points):
            return None
        if lit*100>=90*separated:
            diagnoses.add("lit")
        elif dark*100>=90*separated:
            diagnoses.add("dark")
        else:
            return None
    return diagnoses.pop() if len(diagnoses)==1 else None


def classify(ref, original_held, original_frame, port_held, port_frame):
    """Return a fixed class; never export a frame, weight, or timestamp."""
    try:
        oh,of,ph,pf=map(_rgb,(original_held,original_frame,port_held,port_frame))
    except (Unobserved, AttributeError):
        return "weight_unverified"
    # Exclude the ENTIRE destination atlas rectangle, not just bright ink.
    pts=[p for p in ref.points if not (384<=p[0]<624 and 392<=p[1]<464)]
    native=_phase(oh,of,pts,NATIVE_MODELS)
    port=_phase(ph,pf,pts,("rgb888",))
    if not native or not port:
        return "weight_unverified"
    if len(native)!=1 or len(port)!=1:
        return "weight_ambiguous"
    a,b=next(iter(native)),next(iter(port))
    if a!=b:
        return "different_weight"
    if a not in EARLY:
        return "weight_unverified"
    n=_heading(oh,of,ref.word,ref.waitword,a,native[a])
    p=_heading(ph,pf,ref.word,ref.waitword,b,port[b])
    return {("lit","lit"):"both_heading",("dark","lit"):"original_heading_absent",
            ("lit","dark"):"port_heading_absent",("dark","dark"):"both_heading_absent"}.get(
                (n,p),"heading_unverified")

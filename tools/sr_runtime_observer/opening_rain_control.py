"""Opt-in sensitivity replay; never edits captures or runs the game."""
import opening_pair as pair


def freeze_rain_tiles(samples, refs, bracket):
    """Freeze only the motion detector's viewport tiles, not the entire scene."""
    reference = None
    previous = 0
    for ns, image in samples:
        if refs.observe(image)[0] == "rain":
            if reference is None:
                reference = [image.crop(tile) for tile in pair.TILES]
                bracket.extend((previous, ns))
            else:
                image = image.copy()
                for tile, still in zip(pair.TILES, reference):
                    image.paste(still, tile[:2])
        previous = ns
        yield ns, image


def detect(port, refs, *, manifest_version=1):
    """Run only after the undisturbed independent visual pair passed."""
    earliest = []

    def analyze(samples, refs):
        return pair.measure(freeze_rain_tiles(samples, refs, earliest), refs, first_wait_only=True)

    try:
        pair.inspect(port, "port", refs, analyze=analyze, manifest_version=manifest_version)
    except (ValueError, TypeError, KeyError, IndexError, OSError, RecursionError) as err:
        if type(err) is ValueError and str(err) == "rain.static" and len(earliest) == 2:
            return {"status": "DETECTED", "first": "rain.static",
                    "rain_onset_bounds_ms": [round(t / 1e6) for t in earliest]}
        return {"status": "NOT_RUN"}
    return {"status": "MISSED"}

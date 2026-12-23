"""Trusted bindings for the owned, asset-free Hy choice and its recorded path."""
from contextlib import contextmanager
from functools import partial
from pathlib import Path

from compare import load_profile
from generated_explorer_pipe import generated_port
from owned_explorer_pipe import _check
from reference_replay import replay_recorded_reference

SITES = {
    "title": frozenset({"none"}),
    "choice_wait": frozenset({"fork", "crossing"}),
    "story_wait": frozenset({"approach", "bridge", "shelter"}),
}


def choice_profile():
    with Path(__file__).with_name("profiles").joinpath("hy_sr_generated_choices.json").open("rb") as stream:
        return load_profile(stream)


def _admit(fields):
    return (type(fields) is dict and set(fields) == {"scene", "site"}
            and type(fields["scene"]) is str and type(fields["site"]) is str
            and fields["site"] in SITES.get(fields["scene"], ()))


def _ready(fields):
    _check(_admit(fields))
    return {"event": "scene.ready", "t_us": 0, "fields": dict(fields)}


def start_choice_port(profile, sessions, *, fixture_case=0):
    # The local probe chooses one of three owned fixture cases. The record
    # supplies neither this selector nor the canonical site/launch tables.
    _check(profile == choice_profile())
    return generated_port("hy_choice", _ready, profile, fixture_case, sessions)


def replay_choice_recording(stream, *, expected_sha256, sessions, continuous=False):
    profile = choice_profile()
    start = partial(start_choice_port, profile, sessions)

    @contextmanager
    def start_closed():
        with start() as port:
            yield port
        # A malformed action can kill the child without its normal X/EOF
        # receipt. That is not a clean close for earlier provisional rows.
        _check(port._closed)

    return replay_recorded_reference(
        profile, stream, start_closed if continuous else start,
        source="generated_fixture", expected_sha256=expected_sha256,
        admit_state=lambda row: _admit(row["fields"]),
        required_initial={"scene": "title", "site": "none"}, continuous=continuous,
    )

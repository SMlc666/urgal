"""Write the independent Hy first-letter profile for an already verified port tree."""
import argparse
import json
from pathlib import Path
import re

from native.hy_sr_codepage import ADAPTER

TEMPLATE = Path(__file__).with_name("profiles") / "hy_sr_letter_r1.template.json"


def bind_port_tree(tree, *, advance=False, adapted=False):
    if type(tree) is not str or re.fullmatch(r"[0-9a-f]{40}", tree) is None:
        raise ValueError("expected a verified Git tree SHA")
    if adapted and not advance:
        raise ValueError("compatibility experiment requires the two-wait route")
    profile = json.loads(TEMPLATE.read_text(encoding="utf-8"))
    profile["right"]["fingerprint"] = tree
    if advance:
        profile["id"] = "hy_sr_letter_to_message_r1"
        profile["route"].append({"expect": "dialogue.waiting", "where": {"style": "message"}})
        left = profile["state_maps"]["left"]["rules"]
        first = left[0]["where"]
        left.append({"source": "hy.vm.dispatch", "where": {
            **{key: first[key] for key in (
                "before_alias", "before_script", "before_crc", "before_kind", "before_halted",
                "before_pending", "after_alias", "after_script", "after_crc", "after_kind",
                "after_halted", "after_pending", "yielded",
            )},
            "before_pc": 172, "after_pc": 174, "message_finished": True,
            "message_controls_known": True, "message_panel_visible": True,
            "message_text_visible": True, "message_wait_visible": True,
        }, "emit": "dialogue.waiting", "values": {"style": "message"}})
        right = profile["state_maps"]["right"]["rules"]
        right.append({"source": "hy.wait.presented",
                      "where": {**right[0]["where"], "pc": 174, "presentation": "message"},
                      "emit": "dialogue.waiting", "values": {"style": "message"}})
    if adapted:
        profile["id"] = "hy_sr_letter_to_message_ja_jp_compat_v1"
        profile["left"]["adapter"] = ADAPTER
    return profile


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("verified_port_tree")
    args = cli.parse_args()
    try:
        print(json.dumps(bind_port_tree(args.verified_port_tree), indent=2))
    except ValueError:
        cli.error("a verified 40-character lowercase Git tree SHA is required")


if __name__ == "__main__":
    main()

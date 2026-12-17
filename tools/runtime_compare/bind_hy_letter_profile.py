"""Write the independent Hy first-letter profile for an already verified port tree."""
import argparse
import json
from pathlib import Path
import re

TEMPLATE = Path(__file__).with_name("profiles") / "hy_sr_letter_r1.template.json"


def bind_port_tree(tree):
    if type(tree) is not str or re.fullmatch(r"[0-9a-f]{40}", tree) is None:
        raise ValueError("expected a verified Git tree SHA")
    profile = json.loads(TEMPLATE.read_text(encoding="utf-8"))
    profile["right"]["fingerprint"] = tree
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

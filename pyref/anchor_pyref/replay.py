"""Recording to observations to ``anchor-replay`` to metrics: ``make replay``.

Stub from BOOT-02: ``REF-05`` implements it (PLAN.md Section 8).
"""

import argparse
import sys
from collections.abc import Sequence

TASK = "REF-05"


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m anchor_pyref.replay")
    parser.add_argument("--clip", required=True, help="recording folder (C4)")
    parser.add_argument("--graph", required=True, help="procedure graph file (C1)")
    parser.parse_args(argv)
    print(f"make replay: not implemented yet: {TASK}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

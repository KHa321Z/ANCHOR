"""Build the mat PDF and the marker map: ``make mat``.

Stub from BOOT-02: ``AS-01`` implements it (PLAN.md Section 8).
"""

import sys
from collections.abc import Sequence

TASK = "AS-01"


def main(argv: Sequence[str] | None = None) -> int:
    print(f"make mat: not implemented yet: {TASK}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

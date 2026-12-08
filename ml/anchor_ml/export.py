"""Export one model to ONNX and Core ML with its model card (C7): ``make export``.

Stub from BOOT-02: ``ML-12`` implements it (PLAN.md Section 8).
"""

import argparse
import sys
from collections.abc import Sequence

TASK = "ML-12"


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m anchor_ml.export")
    parser.add_argument("--model", required=True, help="the model to export")
    parser.parse_args(argv)
    print(f"make export: not implemented yet: {TASK}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

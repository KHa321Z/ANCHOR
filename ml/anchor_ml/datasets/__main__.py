"""Command line of the dataset tooling: ``python -m anchor_ml.datasets --help``."""

import argparse
import os
import sys
from collections import Counter
from collections.abc import Sequence
from pathlib import Path

from anchor_ml.datasets.convert import DataError, class_names
from anchor_ml.datasets.manifest import Dataset, build, load, verify
from anchor_ml.datasets.splits import SPLITS

REPO = Path(__file__).resolve().parents[3]
ENV_ROOT = "ANCHOR_DATA_ROOT"


def counts_table(data: Dataset) -> str:
    """Images and boxes per class, for each split and source, as Markdown."""
    names = class_names(data.detector)
    lines = [
        "| Split | Source | Images | " + " | ".join(names) + " |",
        "| --- | --- |" + " ---: |" * (len(names) + 1),
    ]
    for split in SPLITS:
        cells = data.manifest["counts"][split]
        total: Counter[str] = Counter()
        for source, c in cells.items():
            total.update({"images": c["images"], **c["boxes"]})
            values = [c["images"], *(c["boxes"].get(n, 0) for n in names)]
            lines.append(
                f"| {split} | {source} | " + " | ".join(map(str, values)) + " |"
            )
        values = [total["images"], *(total[n] for n in names)]
        lines.append(f"| **{split}** | all | " + " | ".join(map(str, values)) + " |")
    return "\n".join(lines)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m anchor_ml.datasets")
    parser.add_argument("command", choices=("build", "load", "verify"))
    parser.add_argument("name", help="a spec in ml/datasets/, such as screws3")
    parser.add_argument(
        "--root",
        type=Path,
        default=os.environ.get(ENV_ROOT),
        help=f"the folder that holds data/ (default: ${ENV_ROOT})",
    )
    parser.add_argument("--specs", type=Path, default=REPO / "ml" / "datasets")
    parser.add_argument("--manifests", type=Path, default=REPO / "data-manifests")
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--pairs", type=Path, help="build: list near-duplicates here")
    args = parser.parse_args(argv)
    if args.root is None:
        parser.error(f"give --root or set {ENV_ROOT}")
    manifest = args.manifests / args.name / "manifest.json"
    try:
        if args.command == "build":
            spec = args.specs / f"{args.name}.yaml"
            _, pairs = build(spec, args.root, args.manifests, args.workers)
            if args.pairs:
                args.pairs.write_text("".join(f"{a}\t{b}\n" for a, b in pairs))
        elif args.command == "verify":
            problems = verify(manifest, args.root, args.workers)
            print("\n".join(problems) or "every file matches its hash")
            return 1 if problems else 0
        data = load(manifest, args.root)
    except DataError as e:
        print(f"{type(e).__name__}: {e}", file=sys.stderr)
        return 1
    print(f"{data.name}: {len(data.images)} images, manifest {data.manifest_hash}\n")
    print(counts_table(data))
    leaked = Counter(im.split for im in data.images if im.leaked)
    shares = ", ".join(f"{s} {leaked[s]}" for s in SPLITS)
    print(f"\nImages whose group or original is in another split: {shares}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

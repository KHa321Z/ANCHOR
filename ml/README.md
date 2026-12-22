# ml/

Datasets, training, evaluation and export of the screw detector, part detector, tool model and crop embedder (D16). Weights and data never enter git; commit manifests with hashes.

Lane: ML. Owner: H-ML. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.

## Datasets

`anchor_ml.datasets` (ML-01) builds, checks and loads the datasets listed in `ml/datasets/*.yaml`. The files lie under a data root, given by `--root` or `ANCHOR_DATA_ROOT`: the folder that holds `data/`.

```
python -m anchor_ml.datasets load screws3      # check splits, classes and labels; print counts
python -m anchor_ml.datasets verify screws3    # also check every image's hash
python -m anchor_ml.datasets build screws3     # write data-manifests/screws3/ again
```

In code: `load(Path("data-manifests/screws3/manifest.json"), root)`.

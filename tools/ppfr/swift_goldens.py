"""Expose NPZ synthetic scores as temporary JSON for the native Swift harness."""
import json
from pathlib import Path
import sys
import numpy as np

root = Path(sys.argv[1]) / "handoff/ag4/synthetic_golden_vectors"
output = []
with np.load(root / "coreml_golden_vectors.npz", allow_pickle=False) as vectors:
    for mode in ("01", "11"):
        f = vectors[f"exp{mode}_group_features"]
        w = vectors[f"exp{mode}_group_weights"]
        for index, score in enumerate(vectors[f"exp{mode}_protected_scores_vs_0"]):
            output.append(dict(name=f"{mode}_{index}", gallery_features=f[0].ravel().tolist(),
                               gallery_weights=w[0].tolist(), query_features=f[index].ravel().tolist(),
                               query_weights=w[index].tolist(), score=float(score),
                               key=vectors["slerp_explicit_key"].ravel().tolist(),
                               mask=vectors["slerp_explicit_keep_mask"].astype(bool).ravel().tolist()))
Path(sys.argv[2]).write_text(json.dumps(output), encoding="utf-8")

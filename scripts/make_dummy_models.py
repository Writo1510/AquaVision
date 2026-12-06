"""Create a DUMMY classifier so you can test the whole API before you have a real model.

The dummy ignores what is in the photo and returns arbitrary (but valid) probabilities.
It exists only to prove that upload -> quality check -> classify -> decision logic -> database
-> map all work. Delete models/classifier.onnx and models/labels.json when your real model is ready.

Run from the project folder:   python scripts/make_dummy_models.py
"""
import json
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

MODELS = Path(__file__).resolve().parent.parent / "models"
MODELS.mkdir(exist_ok=True)

LABELS = ["Pterois volitans", "Pterois miles", "Amphiprion ocellaris", "Chelonia mydas", "other_marine_organism"]
SIZE = 224
n = len(LABELS)

rng = np.random.default_rng(7)
W = (rng.normal(size=(3, n)) * 4).astype(np.float32)   # maps mean R,G,B -> class scores
B = np.zeros(n, dtype=np.float32)

nodes = [
    helper.make_node("GlobalAveragePool", ["input"], ["gap"]),
    helper.make_node("Flatten", ["gap"], ["flat"], axis=1),
    helper.make_node("Gemm", ["flat", "W", "B"], ["logits"]),
]
graph = helper.make_graph(
    nodes, "dummy_classifier",
    [helper.make_tensor_value_info("input", TensorProto.FLOAT, ["batch", 3, SIZE, SIZE])],
    [helper.make_tensor_value_info("logits", TensorProto.FLOAT, ["batch", n])],
    [numpy_helper.from_array(W, "W"), numpy_helper.from_array(B, "B")],
)
model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 13)])
model.ir_version = 8  # keeps it loadable by older onnxruntime versions
onnx.checker.check_model(model)

onnx.save(model, str(MODELS / "classifier.onnx"))
(MODELS / "labels.json").write_text(json.dumps(LABELS, indent=2), encoding="utf-8")
print("Wrote models/classifier.onnx and models/labels.json (DUMMY - random-ish predictions).")
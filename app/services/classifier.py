"""Species classifier (ONNX). Outputs calibrated top-k probabilities for one crop.

IMPORTANT: preprocessing here (square resize + ImageNet mean/std) must match how you trained.
Change SIZE_DEFAULT / MEAN / STD / the resize if your training pipeline differs.
The model is assumed to output raw logits.

Species listed together in models/merge_groups.json are reported as one class (probabilities summed).
"""
import json

import cv2
import numpy as np
import onnxruntime as ort

from .. import merge
from ..config import OTHER_LABEL, settings

MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)
SIZE_DEFAULT = 224


class Classifier:
    def __init__(self) -> None:
        self.session = None
        self.labels: list[str] = []
        self.supported: list[str] = []   # labels the app can name (merged, without "other")
        self.size = SIZE_DEFAULT
        if settings.classifier_path.exists() and settings.labels_path.exists():
            self.labels = json.loads(settings.labels_path.read_text(encoding="utf-8-sig"))
            self.session = ort.InferenceSession(
                str(settings.classifier_path), providers=["CPUExecutionProvider"])
            inp = self.session.get_inputs()[0]
            self.input_name = inp.name
            if isinstance(inp.shape[2], int):
                self.size = inp.shape[2]
            n_out = self.session.get_outputs()[0].shape[-1]
            if isinstance(n_out, int) and n_out != len(self.labels):
                raise RuntimeError(
                    f"labels.json has {len(self.labels)} entries but the model outputs {n_out} classes.")
            self.supported = self._supported_labels()

    def _supported_labels(self) -> list[str]:
        out: list[str] = []
        for label in self.labels:
            name = merge.canonical(label)
            if name != OTHER_LABEL and name not in out:
                out.append(name)
        return out

    @property
    def loaded(self) -> bool:
        return self.session is not None

    def predict(self, rgb_crop: np.ndarray, top_k: int) -> list[tuple[str, float]]:
        x = cv2.resize(rgb_crop, (self.size, self.size), interpolation=cv2.INTER_AREA)
        x = (x.astype(np.float32) / 255.0 - MEAN) / STD
        x = np.transpose(x, (2, 0, 1))[None].astype(np.float32)

        logits = self.session.run(None, {self.input_name: x})[0][0].astype(np.float64)
        logits = logits / settings.temperature
        logits -= logits.max()
        probs = np.exp(logits)
        probs /= probs.sum()

        # Add up the probabilities of merged species (e.g. both lionfish -> one class)
        merged: dict[str, float] = {}
        for i, p in enumerate(probs):
            name = merge.canonical(self.labels[i])
            merged[name] = merged.get(name, 0.0) + float(p)
        return sorted(merged.items(), key=lambda kv: -kv[1])[:top_k]
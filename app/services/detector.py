"""One-class 'organism' detector (YOLOv8 / YOLO11 exported to ONNX), run on CPU.

Expected ONNX output shape: (1, 4 + num_classes, N) with boxes as (cx, cy, w, h) in input pixels.
That is what `yolo export format=onnx` produces for YOLOv8 / YOLO11 detection models.
"""
import cv2
import numpy as np
import onnxruntime as ort

from ..config import settings


class Detector:
    def __init__(self) -> None:
        self.session = None
        self.imgsz = 640
        if settings.detector_path.exists():
            self.session = ort.InferenceSession(
                str(settings.detector_path), providers=["CPUExecutionProvider"])
            inp = self.session.get_inputs()[0]
            self.input_name = inp.name
            if isinstance(inp.shape[2], int):
                self.imgsz = inp.shape[2]

    @property
    def loaded(self) -> bool:
        return self.session is not None

    def _letterbox(self, rgb: np.ndarray):
        h, w = rgb.shape[:2]
        r = min(self.imgsz / h, self.imgsz / w)
        nh, nw = int(round(h * r)), int(round(w * r))
        resized = cv2.resize(rgb, (nw, nh), interpolation=cv2.INTER_LINEAR)
        canvas = np.full((self.imgsz, self.imgsz, 3), 114, dtype=np.uint8)
        top, left = (self.imgsz - nh) // 2, (self.imgsz - nw) // 2
        canvas[top:top + nh, left:left + nw] = resized
        return canvas, r, left, top

    def detect(self, rgb: np.ndarray) -> list[tuple[list[float], float]]:
        """Return [(box_xyxy, confidence)] in original-image pixels."""
        h, w = rgb.shape[:2]
        if not self.loaded:
            # No detector yet: treat the whole image as one organism so the rest of the pipeline can be tested.
            return [([0.0, 0.0, float(w), float(h)], 1.0)]

        canvas, r, left, top = self._letterbox(rgb)
        blob = np.transpose(canvas.astype(np.float32) / 255.0, (2, 0, 1))[None]
        out = self.session.run(None, {self.input_name: blob})[0]   # (1, 4+nc, N)
        pred = out[0].T                                            # (N, 4+nc)

        scores = pred[:, 4:].max(axis=1)
        keep = scores >= settings.detector_conf
        pred, scores = pred[keep], scores[keep]
        if len(pred) == 0:
            return []

        cx, cy, bw, bh = pred[:, 0], pred[:, 1], pred[:, 2], pred[:, 3]
        x1 = np.clip((cx - bw / 2 - left) / r, 0, w)
        y1 = np.clip((cy - bh / 2 - top) / r, 0, h)
        x2 = np.clip((cx + bw / 2 - left) / r, 0, w)
        y2 = np.clip((cy + bh / 2 - top) / r, 0, h)

        xywh = [[float(a), float(b), float(c - a), float(d - b)] for a, b, c, d in zip(x1, y1, x2, y2)]
        idx = cv2.dnn.NMSBoxes(xywh, scores.astype(float).tolist(),
                               settings.detector_conf, settings.detector_iou)
        idx = np.array(idx).flatten()[: settings.max_detections]

        results = []
        for i in idx:
            if (x2[i] - x1[i]) < 8 or (y2[i] - y1[i]) < 8:
                continue
            results.append(([round(float(x1[i]), 1), round(float(y1[i]), 1),
                             round(float(x2[i]), 1), round(float(y2[i]), 1)], float(scores[i])))
        return results
# Exporting your models to ONNX

## Detector (Ultralytics YOLOv8 / YOLO11, trained in Colab)
```bash
yolo export model=best.pt format=onnx imgsz=640 opset=12 simplify=True
# rename best.onnx -> models/detector.onnx
```

## Classifier (PyTorch) - adapt to your own model class
```python
import torch, json
model = ...            # your trained classifier, loaded with weights
model.eval()
size = 224             # use the size you trained at
dummy = torch.randn(1, 3, size, size)
torch.onnx.export(model, dummy, "classifier.onnx", opset_version=17,
                  input_names=["input"], output_names=["logits"],
                  dynamic_axes={"input": {0: "batch"}, "logits": {0: "batch"}})

# class names IN THE SAME ORDER as the model's output indices
json.dump(class_names, open("labels.json", "w"), indent=2)
```
Put `classifier.onnx` and `labels.json` in `models/`. Add an `other_marine_organism` class to
`class_names` only if you trained one; otherwise the backend falls back to it via the confidence threshold.
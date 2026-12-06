"""Create a synthetic 'underwater-looking' test photo (no real animal in it) at test_images/test.jpg.
It is only for checking that the API accepts an upload and passes the image-quality gate.
Run from the project folder:   python scripts/make_test_image.py
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

out = Path(__file__).resolve().parent.parent / "test_images"
out.mkdir(exist_ok=True)

rng = np.random.default_rng(1)
h, w = 600, 800
y = np.linspace(0, 1, h)[:, None]
img = np.zeros((h, w, 3), dtype=np.float32)
img[..., 0] = 20 + 40 * y            # red falls off with depth
img[..., 1] = 90 + 60 * (1 - y)
img[..., 2] = 150 + 50 * (1 - y)
for _ in range(25):                  # soft blobs for texture
    cx, cy, r = rng.integers(0, w), rng.integers(0, h), rng.integers(20, 90)
    yy, xx = np.ogrid[:h, :w]
    mask = (xx - cx) ** 2 + (yy - cy) ** 2 < r ** 2
    img[mask] += rng.normal(0, 30, 3)
img += rng.normal(0, 12, img.shape)  # sensor-like noise so the image is not 'too smooth'
img = np.clip(img, 0, 255).astype(np.uint8)
Image.fromarray(img).filter(ImageFilter.GaussianBlur(0.6)).save(out / "test.jpg", quality=92)
print("Wrote test_images/test.jpg")
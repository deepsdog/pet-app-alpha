"""Downloads the photos of sel.csv from the Open Images bucket, at most 640 px."""
import io
import os
import urllib.request
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor

import pandas as pd
from PIL import Image

URL = "https://open-images-dataset.s3.amazonaws.com/{}/{}.jpg"


def get(photo):
    split, name = photo
    out = f"img/{name}.jpg"
    if os.path.exists(out):
        return 1
    for _ in range(3):
        try:
            im = Image.open(io.BytesIO(urllib.request.urlopen(URL.format(split, name), timeout=20).read()))
            im.draft("RGB", (640, 640))
            im = im.convert("RGB")
            im.thumbnail((640, 640), Image.BICUBIC)
            im.save(out, quality=88)
            return 1
        except OSError:
            pass
    return 0


def batch(photos):
    with ThreadPoolExecutor(12) as pool:
        return sum(pool.map(get, photos))


if __name__ == "__main__":
    os.makedirs("img", exist_ok=True)
    S = pd.read_csv("sel.csv")
    todo = list(zip(S.split, S.id))
    with ProcessPoolExecutor() as pool:
        print(sum(pool.map(batch, [todo[k::16] for k in range(16)])), "of", len(todo))

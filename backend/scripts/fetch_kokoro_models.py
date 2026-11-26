"""Download the Kokoro ONNX model assets used by backend/tts.py.

Fetches the official int8 quantized release (model-files-v1.0) into
backend/models/. Run once on the server before enabling /api/tts:

    python -m backend.scripts.fetch_kokoro_models

Assets (all Apache-2.0/MIT, offline after download):
  - kokoro-v1.0.int8.onnx  ~88 MB  Kokoro-82M quantized model
  - voices-v1.0.bin        ~27 MB  voice style embeddings
  - config.json                    tokenizer vocabulary (used if present)
"""

from __future__ import annotations

import pathlib
import sys
import urllib.request

BASE = "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"
FILES = {
    "kokoro-v1.0.int8.onnx": 88_000_000,
    "voices-v1.0.bin": 27_000_000,
    "config.json": 100_000,
}
OUT_DIR = pathlib.Path(__file__).resolve().parent.parent / "models"


def _download(name: str, url: str, expected: int) -> None:
    dest = OUT_DIR / name
    if dest.exists() and dest.stat().st_size > expected * 0.9:
        print(f"  {name}: already present ({dest.stat().st_size / 1e6:.1f} MB), skipping")
        return
    tmp = dest.with_suffix(dest.suffix + ".part")
    print(f"  {name}: downloading {url.split('/')[-1]} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "vigil-kokoro-fetcher"})
    with urllib.request.urlopen(req) as resp, open(tmp, "wb") as fh:
        total = int(resp.headers.get("Content-Length", 0))
        done = 0
        while True:
            chunk = resp.read(1 << 20)
            if not chunk:
                break
            fh.write(chunk)
            done += len(chunk)
            pct = f"{done / total * 100:.0f}%" if total else f"{done / 1e6:.1f} MB"
            sys.stdout.write(f"\r    {pct}")
            sys.stdout.flush()
    sys.stdout.write("\n")
    tmp.replace(dest)
    print(f"  {name}: done ({dest.stat().st_size / 1e6:.1f} MB)")


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    print(f"Saving Kokoro model assets to {OUT_DIR}")
    for name, expected in FILES.items():
        url = f"{BASE}/{name}"
        # config.json ships inside the repo tarball, not the release assets;
        # skip it quietly if the URL 404s.
        if name == "config.json":
            try:
                _download(name, url, expected)
            except Exception as exc:  # noqa: BLE001
                print(f"  {name}: unavailable in release ({exc}). The tokenizer "
                      f"falls back to its built-in vocabulary; not required.")
            continue
        _download(name, url, expected)
    print("Done. Models are in", OUT_DIR)


if __name__ == "__main__":
    main()
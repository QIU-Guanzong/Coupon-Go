"""Re-pack binary APK assets as base64 text (developer tool).

Source: the local Coupon GO! 1.2.6 APK unpack under research/ (or override via env).
Run from anywhere:
    python3 apps/mobile/tools/pack_assets.py
Writes apps/mobile/assets-packed/*.b64 + manifest.json.
Only .png/.gif/.ttf image & font files are packed. Never pack secrets.
"""
import base64
import hashlib
import json
import os
import textwrap

HERE = os.path.dirname(os.path.abspath(__file__))
MOBILE = os.path.dirname(HERE)
WORKSPACE_ROOT = os.path.normpath(os.path.join(MOBILE, "..", "..", ".."))
LOCAL_RESEARCH_ASSETS = os.path.join(
    WORKSPACE_ROOT, "research", "coupon-go-1.2.6-20261114", "packaged-assets"
)
OUT = os.path.join(MOBILE, "assets-packed")


def _default_src() -> str:
    if os.path.isdir(LOCAL_RESEARCH_ASSETS):
        return LOCAL_RESEARCH_ASSETS
    return os.path.expanduser("~/workspace/coupon-go-apk/packaged-assets")


SRC = os.environ.get("COUPON_GO_PACKAGED_ASSETS", _default_src())
EXTRA = os.environ.get(
    "COUPON_GO_SPLASH_GIF",
    os.path.join(SRC, "splash.gif")
    if os.path.isfile(os.path.join(SRC, "splash.gif"))
    else os.path.expanduser(
        "~/workspace/coupon-go-apk/xapk/apk_unzip/res/drawable-mdpi-v4/"
        "src_assets_images_splash.gif"
    ),
)

manifest = []


def add(src_path, target):
    with open(src_path, "rb") as fh:
        data = fh.read()
    b64 = base64.b64encode(data).decode("ascii")
    out_path = os.path.join(OUT, target + ".b64")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(textwrap.wrap(b64, 60)) + "\n")
    manifest.append(
        {
            "target": target,
            "source": os.path.basename(src_path),
            "bytes": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
        }
    )


def main():
    has_splash = False
    for name in sorted(os.listdir(SRC)):
        p = os.path.join(SRC, name)
        if not os.path.isfile(p):
            continue
        if name.lower() == "splash.gif":
            has_splash = True
        if name.lower().endswith(".ttf"):
            add(p, f"fonts/{name}")
        else:
            add(p, f"images/{name}")
    if not has_splash and os.path.isfile(EXTRA):
        add(EXTRA, "images/splash.gif")
    with open(os.path.join(OUT, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(
            {
                "assets": manifest,
                "total_files": len(manifest),
                "total_bytes": sum(m["bytes"] for m in manifest),
            },
            f,
            indent=2,
        )
    print(f"packed {len(manifest)} files, "
          f"{sum(m['bytes'] for m in manifest)} bytes")


if __name__ == "__main__":
    main()

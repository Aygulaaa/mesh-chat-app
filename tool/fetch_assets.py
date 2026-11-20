#!/usr/bin/env python3
"""Downloads the open-source sticker packs and the UI font into assets/.

Run from the project root:  python3 tool/fetch_assets.py

Sources and licenses (attribution is also shown in-app under Licenses):
  * Microsoft Fluent Emoji 3D  - MIT              github.com/microsoft/fluentui-emoji
  * Blobmoji (blob emoji)      - Apache-2.0       github.com/C1710/blobmoji
  * Plus Jakarta Sans font     - SIL OFL 1.1      github.com/tokotype/PlusJakartaSans

Stickers are bundled in the app and sent over the mesh **by id** (a few bytes),
never as images, so every phone must ship the same packs. If you change the
packs, bump `version` in packs.json.
"""
import json
import os
import re
import sys
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STICKERS = os.path.join(ROOT, "assets", "stickers")
FONTS = os.path.join(ROOT, "assets", "fonts")

FLUENT_TREE = "https://api.github.com/repos/microsoft/fluentui-emoji/git/trees/main?recursive=1"
FLUENT_RAW = "https://raw.githubusercontent.com/microsoft/fluentui-emoji/main/"
BLOB_RAW = "https://raw.githubusercontent.com/C1710/blobmoji/main/svg/emoji_u{cp}.svg"
FONT_RAW = "https://raw.githubusercontent.com/tokotype/PlusJakartaSans/master/fonts/ttf/PlusJakartaSans-{w}.ttf"

# (Fluent folder name, emoji shown in chat previews)
FLUENT_PACKS = {
    "mood": ("Mood", [
        ("Smiling face with hearts", "🥰"), ("Face blowing a kiss", "😘"),
        ("Face with tears of joy", "😂"), ("Rolling on the floor laughing", "🤣"),
        ("Grinning squinting face", "😆"), ("Smiling face with sunglasses", "😎"),
        ("Star-struck", "🤩"), ("Partying face", "🥳"), ("Hugging face", "🤗"),
        ("Pleading face", "🥺"), ("Face holding back tears", "🥹"),
        ("Loudly crying face", "😭"), ("Thinking face", "🤔"),
        ("Face with rolling eyes", "🙄"), ("Sleeping face", "😴"),
        ("Yawning face", "🥱"), ("Zany face", "🤪"), ("Winking face", "😉"),
        ("Smiling face with halo", "😇"), ("Face with hand over mouth", "🤭"),
        ("Shushing face", "🤫"), ("Exploding head", "🤯"), ("Enraged face", "😡"),
        ("Face screaming in fear", "😱"), ("Nerd face", "🤓"),
        ("Melting face", "🫠"), ("Saluting face", "🫡"), ("Hot face", "🥵"),
        ("Cold face", "🥶"), ("Upside-down face", "🙃"), ("Woozy face", "🥴"),
        ("Smiling face with open hands", "🤗"),
    ]),
    "animals": ("Cute animals", [
        ("Cat face", "🐱"), ("Cat with tears of joy", "😹"), ("Dog face", "🐶"),
        ("Bear", "🐻"), ("Panda", "🐼"), ("Koala", "🐨"), ("Rabbit face", "🐰"),
        ("Hamster", "🐹"), ("Mouse face", "🐭"), ("Fox", "🦊"),
        ("Tiger face", "🐯"), ("Lion", "🦁"), ("Pig face", "🐷"),
        ("Cow face", "🐮"), ("Monkey face", "🐵"), ("Frog", "🐸"),
        ("Penguin", "🐧"), ("Baby chick", "🐤"), ("Hatching chick", "🐣"),
        ("Duck", "🦆"), ("Owl", "🦉"), ("Unicorn", "🦄"), ("Hedgehog", "🦔"),
        ("Otter", "🦦"), ("Sloth", "🦥"), ("Seal", "🦭"), ("Turtle", "🐢"),
        ("Octopus", "🐙"), ("Whale", "🐳"), ("Dolphin", "🐬"),
    ]),
    "vibes": ("Vibes", [
        ("Red heart", "❤️"), ("Sparkling heart", "💖"), ("Two hearts", "💕"),
        ("Heart on fire", "❤️‍🔥"), ("Fire", "🔥"), ("Sparkles", "✨"),
        ("Party popper", "🎉"), ("Birthday cake", "🎂"), ("Wrapped gift", "🎁"),
        ("Balloon", "🎈"), ("Hundred points", "💯"), ("Thumbs up", "👍"),
        ("Clapping hands", "👏"), ("Folded hands", "🙏"), ("Waving hand", "👋"),
        ("Victory hand", "✌️"), ("Flexed biceps", "💪"), ("Rocket", "🚀"),
        ("Glowing star", "🌟"), ("Rainbow", "🌈"), ("Cherry blossom", "🌸"),
        ("Bouquet", "💐"), ("Hot beverage", "☕"), ("Pizza", "🍕"),
        ("Doughnut", "🍩"), ("Crown", "👑"), ("Trophy", "🏆"),
        ("Gem stone", "💎"), ("Ghost", "👻"), ("Alien", "👽"), ("Robot", "🤖"),
        ("Pile of poo", "💩"),
    ]),
}

BLOB_PACK = ("blobs", "Blobs", [
    ("1f970", "🥰"), ("1f60d", "😍"), ("1f618", "😘"), ("1f602", "😂"),
    ("1f923", "🤣"), ("1f60a", "😊"), ("1f97a", "🥺"), ("1f62d", "😭"),
    ("1f914", "🤔"), ("1f634", "😴"), ("1f973", "🥳"), ("1f60e", "😎"),
    ("1f917", "🤗"), ("1f644", "🙄"), ("1f631", "😱"), ("1f621", "😡"),
    ("1f61c", "😜"), ("1f607", "😇"), ("1f92f", "🤯"), ("1f633", "😳"),
    ("1f60b", "😋"), ("1f913", "🤓"), ("1f643", "🙃"), ("1f972", "🥲"),
    ("1f92d", "🤭"), ("1f92b", "🤫"), ("1f971", "🥱"), ("1f63b", "😻"),
    ("1f639", "😹"), ("1f63a", "😺"), ("1f640", "🙀"), ("1f63f", "😿"),
    ("1f47b", "👻"), ("1f496", "💖"),
])


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "mesh-chat-asset-fetch"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read()


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def inline_css(svg: str) -> str:
    """flutter_svg ignores <style> blocks, so shapes styled through CSS classes
    render black. Rewrite `class="x"` into plain presentation attributes."""
    rules = {}
    for block in re.findall(r"<style[^>]*>(.*?)</style>", svg, flags=re.S):
        for selectors, body in re.findall(r"([^{}]+)\{([^}]*)\}", block):
            decls = [d.split(":", 1) for d in body.split(";") if ":" in d]
            for sel in selectors.split(","):
                sel = sel.strip()
                if sel.startswith("."):
                    rules.setdefault(sel[1:], []).extend(
                        (k.strip(), v.strip()) for k, v in decls)
    if not rules:
        return svg

    def repl(m):
        attrs = {}
        for cls in m.group(1).split():
            attrs.update(rules.get(cls, []))
        return " ".join(f'{k}="{v}"' for k, v in attrs.items())

    svg = re.sub(r"<style[^>]*>.*?</style>", "", svg, flags=re.S)
    return re.sub(r'class="([^"]*)"', repl, svg)


def slug(name):
    return name.lower().replace(" ", "_").replace("-", "_")


def main():
    tree = json.loads(fetch(FLUENT_TREE))["tree"]
    by_folder = {}
    for node in tree:
        p = node["path"]
        if "/3D/" in p and (p.endswith("_3d.png") or p.endswith("_3d_default.png")):
            folder = p.split("/")[1].lower()
            # prefer the skin-tone "Default" variant when there are several
            if folder not in by_folder or "/Default/" in p:
                by_folder[folder] = p

    manifest = {"version": 1, "packs": []}
    missing = []

    for pack_id, (title, items) in FLUENT_PACKS.items():
        stickers = []
        for name, emoji in items:
            path = by_folder.get(name.lower())
            if not path:
                missing.append(name)
                continue
            sid = slug(name)
            rel = f"assets/stickers/{pack_id}/{sid}.png"
            save(os.path.join(ROOT, rel), fetch(FLUENT_RAW + urllib.parse.quote(path)))
            stickers.append({"id": sid, "emoji": emoji, "asset": rel})
            print("ok", rel)
        manifest["packs"].append({
            "id": pack_id, "title": title, "format": "png",
            "author": "Microsoft Fluent Emoji", "license": "MIT",
            "stickers": stickers,
        })

    pack_id, title, items = BLOB_PACK
    stickers = []
    for cp, emoji in items:
        rel = f"assets/stickers/{pack_id}/{cp}.svg"
        try:
            svg = fetch(BLOB_RAW.format(cp=cp)).decode("utf-8")
            save(os.path.join(ROOT, rel), inline_css(svg).encode("utf-8"))
        except Exception as e:  # noqa: BLE001
            missing.append(f"blob {cp}: {e}")
            continue
        stickers.append({"id": cp, "emoji": emoji, "asset": rel})
        print("ok", rel)
    manifest["packs"].insert(0, {
        "id": pack_id, "title": title, "format": "svg",
        "author": "Blobmoji contributors", "license": "Apache-2.0",
        "stickers": stickers,
    })

    save(os.path.join(STICKERS, "packs.json"),
         json.dumps(manifest, ensure_ascii=False, indent=1).encode())
    save(os.path.join(STICKERS, "LICENSE-fluent-emoji.txt"),
         fetch("https://raw.githubusercontent.com/microsoft/fluentui-emoji/main/LICENSE"))
    save(os.path.join(STICKERS, "LICENSE-blobmoji.txt"),
         fetch("https://raw.githubusercontent.com/C1710/blobmoji/main/LICENSE"))

    for w in ("Regular", "Medium", "SemiBold", "Bold", "ExtraBold"):
        save(os.path.join(FONTS, f"PlusJakartaSans-{w}.ttf"), fetch(FONT_RAW.format(w=w)))
    save(os.path.join(FONTS, "OFL.txt"),
         fetch("https://raw.githubusercontent.com/tokotype/PlusJakartaSans/master/OFL.txt"))

    if missing:
        print("MISSING:", missing, file=sys.stderr)
    print("done:", sum(len(p["stickers"]) for p in manifest["packs"]), "stickers")


if __name__ == "__main__":
    main()

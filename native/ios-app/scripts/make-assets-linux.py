#!/usr/bin/env python3
"""Linux replacement for native/ios-app/scripts/make-assets.sh (no sips, no CoreGraphics).
Reads/writes PNG with the standard library only; resizes with nearest-neighbour sampling."""
import hashlib, json, os, shutil, struct, sys, zlib

META = '{"info":{"version":1,"author":"poki"}}\n'

def png_bytes(w, h, rgba):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw.extend(rgba[y * w * 4:(y + 1) * w * 4])
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")

def solid(w, h, rgba=(255, 255, 255, 0)):
    return (w, h, bytearray(bytes(rgba) * (w * h)))

def read_png(path):
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not png")
    pos = 8; idat = b""; plte = None; w = h = depth = ctype = interlace = None
    while pos < len(data):
        ln = struct.unpack(">I", data[pos:pos + 4])[0]; tag = data[pos + 4:pos + 8]; body = data[pos + 8:pos + 8 + ln]; pos += 12 + ln
        if tag == b"IHDR":
            w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif tag == b"PLTE": plte = body
        elif tag == b"IDAT": idat += body
        elif tag == b"IEND": break
    if depth != 8 or interlace != 0 or ctype not in (0, 2, 3, 4, 6):
        raise ValueError("unsupported png")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    raw = zlib.decompress(idat); stride = w * channels
    rows = []; prev = bytearray(stride); p = 0
    for _ in range(h):
        f = raw[p]; line = bytearray(raw[p + 1:p + 1 + stride]); p += 1 + stride
        for i in range(stride):
            a = line[i - channels] if i >= channels else 0
            b = prev[i]
            c = prev[i - channels] if i >= channels else 0
            if f == 1: line[i] = (line[i] + a) & 255
            elif f == 2: line[i] = (line[i] + b) & 255
            elif f == 3: line[i] = (line[i] + ((a + b) >> 1)) & 255
            elif f == 4:
                pa = abs(b - c); pb = abs(a - c); pc = abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 255
        rows.append(line); prev = line
    out = bytearray(w * h * 4)
    for y, line in enumerate(rows):
        for x in range(w):
            o = (y * w + x) * 4
            if ctype == 6: out[o:o + 4] = line[x * 4:x * 4 + 4]
            elif ctype == 2: out[o:o + 3] = line[x * 3:x * 3 + 3]; out[o + 3] = 255
            elif ctype == 0: v = line[x]; out[o:o + 4] = bytes((v, v, v, 255))
            elif ctype == 4: v = line[x * 2]; out[o:o + 4] = bytes((v, v, v, line[x * 2 + 1]))
            elif ctype == 3:
                i = line[x] * 3; out[o:o + 3] = plte[i:i + 3]; out[o + 3] = 255
    return w, h, out

def resize(img, box):
    w, h, px = img; tw, th = box
    scale = min(tw / w, th / h); nw = max(1, int(round(w * scale))); nh = max(1, int(round(h * scale)))
    out = bytearray(nw * nh * 4)
    for y in range(nh):
        sy = min(h - 1, int((y + 0.5) * h / nh))
        for x in range(nw):
            sx = min(w - 1, int((x + 0.5) * w / nw))
            so = (sy * w + sx) * 4; do = (y * nw + x) * 4
            out[do:do + 4] = px[so:so + 4]
    return nw, nh, out

def fit(img, longest):
    w, h, _ = img; s = longest / max(w, h)
    return resize(img, (max(1, int(round(w * s))), max(1, int(round(h * s)))))

def save(path, img):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    w, h, px = img
    open(path, "wb").write(png_bytes(w, h, px))

def catalog(path):
    shutil.rmtree(path, ignore_errors=True); os.makedirs(path)
    open(os.path.join(path, "Contents.json"), "w").write(META)

def write_json(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write(json.dumps(obj, separators=(",", ":")) + "\n")

def imageset(dirpath, entries):
    os.makedirs(dirpath, exist_ok=True)
    write_json(os.path.join(dirpath, "Contents.json"), {"images": entries, "info": {"version": 1, "author": "poki"}})

def main(here):
    root = os.path.abspath(os.path.join(here, "..", ".."))
    icon_path = os.path.join(root, "docs", "images", "poki-app-icon.png")
    icon = read_png(icon_path)
    bear = fit(icon, 360)

    def make_bear(cat):
        imageset(os.path.join(cat, "Bear.imageset"), [{"filename": "bear@3x.png", "idiom": "universal", "scale": "3x"}])
        save(os.path.join(cat, "Bear.imageset", "bear@3x.png"), bear)

    def make_bears(cat):
        src = os.path.join(here, "Poki", "ActivityBears")
        for fn in sorted(os.listdir(src)):
            if not fn.endswith(".png"): continue
            name = fn[:-4]; img = read_png(os.path.join(src, fn))
            for suffix, longest in (("Compact", 81), ("Small", 66)):
                d = os.path.join(cat, name + suffix + ".imageset")
                imageset(d, [{"filename": "bear@3x.png", "idiom": "universal", "scale": "3x"}])
                save(os.path.join(d, "bear@3x.png"), fit(img, longest))
            d = os.path.join(cat, name + ".imageset")
            imageset(d, [{"filename": "bear@3x.png", "idiom": "universal", "scale": "3x"}])
            save(os.path.join(d, "bear@3x.png"), img)

    def make_logos(cat):
        src = os.path.join(here, "Poki", "ProviderIcons")
        if not os.path.isdir(src): return
        for fn in sorted(os.listdir(src)):
            if not fn.endswith(".svg"): continue
            d = os.path.join(cat, "Provider-" + fn[:-4] + ".imageset")
            os.makedirs(d, exist_ok=True); shutil.copyfile(os.path.join(src, fn), os.path.join(d, "logo.svg"))
            write_json(os.path.join(d, "Contents.json"), {"images": [{"filename": "logo.svg", "idiom": "universal"}], "info": {"version": 1, "author": "poki"}, "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}})

    app = os.path.join(here, "Poki", "Assets.xcassets")
    catalog(app)
    # App icon
    d = os.path.join(app, "AppIcon.appiconset"); os.makedirs(d)
    shutil.copyfile(icon_path, os.path.join(d, "icon-1024.png"))
    write_json(os.path.join(d, "Contents.json"), {"images": [{"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}, {"appearances": [{"appearance": "luminosity", "value": "dark"}], "filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], "info": {"version": 1, "author": "poki"}})
    # Accent colour
    d = os.path.join(app, "AccentColor.colorset"); os.makedirs(d)
    write_json(os.path.join(d, "Contents.json"), {"colors": [{"idiom": "universal", "color": {"color-space": "srgb", "components": {"red": "0x20", "green": "0x84", "blue": "0xFD", "alpha": "1.000"}}}], "info": {"version": 1, "author": "poki"}})
    make_bear(app)
    # In-app icon
    d = os.path.join(app, "PokiIcon.imageset")
    imageset(d, [{"filename": "icon@3x.png", "idiom": "universal", "scale": "3x"}])
    save(os.path.join(d, "icon@3x.png"), fit(icon, 192))
    make_logos(app)
    # Connector marks
    src = os.path.join(here, "Poki", "ConnectorIcons")
    if os.path.isdir(src):
        for fn in sorted(os.listdir(src)):
            if not fn.endswith(".svg") or fn.endswith("-dark.svg"): continue
            base = fn[:-4]; d = os.path.join(app, "Connector-" + base + ".imageset"); os.makedirs(d, exist_ok=True)
            shutil.copyfile(os.path.join(src, fn), os.path.join(d, "mark.svg"))
            entries = [{"filename": "mark.svg", "idiom": "universal"}]
            dark = os.path.join(src, base + "-dark.svg")
            if os.path.exists(dark):
                shutil.copyfile(dark, os.path.join(d, "mark-dark.svg"))
                entries.append({"appearances": [{"appearance": "luminosity", "value": "dark"}], "filename": "mark-dark.svg", "idiom": "universal"})
            write_json(os.path.join(d, "Contents.json"), {"images": entries, "info": {"version": 1, "author": "poki"}, "properties": {"preserves-vector-representation": True, "template-rendering-intent": "original"}})
    # Proxy app icons
    src = os.path.join(here, "Poki", "ProxyIcons")
    if os.path.isdir(src):
        for fn in sorted(os.listdir(src)):
            if not fn.endswith(".png"): continue
            d = os.path.join(app, "Proxy-" + fn[:-4] + ".imageset")
            imageset(d, [{"filename": "icon@3x.png", "idiom": "universal", "scale": "3x"}])
            shutil.copyfile(os.path.join(src, fn), os.path.join(d, "icon@3x.png"))
    make_bears(app)
    # Launch art
    launch = os.path.join(here, "Poki", "LaunchArt"); limg = os.path.join(here, "Poki", "LaunchImages")
    shutil.rmtree(limg, ignore_errors=True); os.makedirs(limg)
    shutil.copyfile(os.path.join(launch, "LaunchBackdrop.png"), os.path.join(limg, "LaunchBackdrop.png"))
    word_light = solid(900, 300, (245, 247, 250, 255)); word_dark = solid(900, 300, (255, 255, 255, 255))
    save(os.path.join(limg, "LaunchWordmark@3x.png"), word_light)
    save(os.path.join(limg, "LaunchWordmarkDark@3x.png"), word_dark)
    save(os.path.join(limg, "LaunchBear@2x.png"), fit(read_png(os.path.join(launch, "LaunchBear.png")), 300))
    ground = '"red":"0xF5","green":"0xF7","blue":"0xFA"'; ground_dark = '"red":"0x05","green":"0x07","blue":"0x0D"'
    hsh = hashlib.sha1()
    for p in (os.path.join(launch, "LaunchBackdrop.png"), os.path.join(launch, "LaunchBackdropDark.png"), os.path.join(limg, "LaunchWordmark@3x.png"), os.path.join(limg, "LaunchWordmarkDark@3x.png")):
        hsh.update(open(p, "rb").read())
    hsh.update((ground + " " + ground_dark + "\n").encode())
    version = hsh.hexdigest()[:10]
    dark = {"appearances": [{"appearance": "luminosity", "value": "dark"}]}
    d = os.path.join(app, "LaunchBackdrop-" + version + ".imageset"); os.makedirs(d, exist_ok=True)
    shutil.copyfile(os.path.join(launch, "LaunchBackdrop.png"), os.path.join(d, "light.png")); shutil.copyfile(os.path.join(launch, "LaunchBackdropDark.png"), os.path.join(d, "dark.png"))
    write_json(os.path.join(d, "Contents.json"), {"images": [{"filename": "light.png", "idiom": "universal", "scale": "1x"}, dict(dark, filename="dark.png", idiom="universal", scale="1x")], "info": {"version": 1, "author": "poki"}})
    d = os.path.join(app, "LaunchWord-" + version + ".imageset"); os.makedirs(d, exist_ok=True)
    shutil.copyfile(os.path.join(limg, "LaunchWordmark@3x.png"), os.path.join(d, "light@3x.png")); shutil.copyfile(os.path.join(limg, "LaunchWordmarkDark@3x.png"), os.path.join(d, "dark@3x.png"))
    write_json(os.path.join(d, "Contents.json"), {"images": [{"filename": "light@3x.png", "idiom": "universal", "scale": "3x"}, dict(dark, filename="dark@3x.png", idiom="universal", scale="3x")], "info": {"version": 1, "author": "poki"}})
    d = os.path.join(app, "LaunchGround-" + version + ".colorset"); os.makedirs(d, exist_ok=True)
    write_json(os.path.join(d, "Contents.json"), {"colors": [{"idiom": "universal", "color": {"color-space": "srgb", "components": {"red": "0xF5", "green": "0xF7", "blue": "0xFA", "alpha": "1.000"}}}, dict(dark, idiom="universal", color={"color-space": "srgb", "components": {"red": "0x05", "green": "0x07", "blue": "0x0D", "alpha": "1.000"}})], "info": {"version": 1, "author": "poki"}})
    sb = open(os.path.join(launch, "LaunchScreen.storyboard")).read().replace("__V__", version)
    open(os.path.join(here, "Poki", "LaunchScreen.storyboard"), "w").write(sb)
    # Widget catalogue
    widget = os.path.join(here, "PokiWidgets", "Assets.xcassets")
    catalog(widget); make_bear(widget); make_bears(widget); make_logos(widget)
    print("assets in", app, "and", widget, "launch version", version)

if __name__ == "__main__":
    main(sys.argv[1])

"""Generate RemoteLink launcher and Windows icons. Requires Pillow for development."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
S = 1024

def mark():
    image = Image.new("RGBA", (S, S))
    # Two diagonal, open links with a warm accent at the connection.
    draw = ImageDraw.Draw(image)
    def stroke(points, color, width):
        draw.line(points, fill=color, width=width, joint="curve")
        r = width // 2
        for x, y in (points[0], points[-1]):
            draw.ellipse((x-r, y-r, x+r, y+r), fill=color)
    stroke([(460, 340), (570, 230), (600, 212), (635, 212), (666, 229),
            (789, 352), (807, 383), (807, 418), (789, 449), (673, 565)],
           "#E8EAF1", 69)
    stroke([(563, 684), (453, 794), (422, 812), (387, 812), (356, 795),
            (233, 672), (215, 641), (215, 606), (233, 575), (349, 459)],
           "#A9B1C5", 69)
    stroke([(401, 623), (624, 400)], "#FA655A", 64)
    return image

def tile():
    image = Image.new("RGBA", (S, S))
    d = ImageDraw.Draw(image)
    d.rounded_rectangle((18, 18, 1006, 1006), radius=238, fill="#20232D")
    d.rounded_rectangle((23, 23, 1001, 1001), radius=233, outline="#404552", width=6)
    image.alpha_composite(mark())
    return image

def save():
    res = ROOT / "android-app/android/app/src/main/res"
    for density, size in {"mdpi":48, "hdpi":72, "xhdpi":96,
                          "xxhdpi":144, "xxxhdpi":192}.items():
        folder = res / ("mipmap-" + density)
        folder.mkdir(parents=True, exist_ok=True)
        tile().resize((size, size), Image.Resampling.LANCZOS).save(folder / "ic_launcher.png")
    drawable = res / "drawable-nodpi"
    drawable.mkdir(parents=True, exist_ok=True)
    foreground = Image.new("RGBA", (S, S))
    foreground.alpha_composite(mark().resize((650, 650), Image.Resampling.LANCZOS), (187, 187))
    foreground.resize((432, 432), Image.Resampling.LANCZOS).save(drawable / "remotelink_foreground.png")
    brand = ROOT / "branding"
    brand.mkdir(exist_ok=True)
    tile().resize((512, 512), Image.Resampling.LANCZOS).save(brand / "remotelink.png")
    tile().save(brand / "remotelink.ico", sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])

if __name__ == "__main__":
    save()

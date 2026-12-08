#!/usr/bin/env python3
"""Generates the BetterDock icon variants (SVG, 1024 canvas) and a comparison gallery.

Follows ~/projects/open-sourcing/ICON_DESIGN_SYSTEM.md: macOS squircle tile, lit rim, two-stop
colour field, one subject in frosted white, glossy black, iridescent or inset-well material.

    python3 design/icon/make.py          # writes design/icon/variants/*.svg + gallery.html
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "variants")


def squircle(cx=512, cy=512, a=412, n=5.0, steps=240):
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = cx + a * math.copysign(abs(c) ** (2 / n), c)
        y = cy + a * math.copysign(abs(s) ** (2 / n), s)
        pts.append(f"{x:.1f} {y:.1f}")
    return "M" + " L".join(pts) + "Z"


SQ = squircle()
FULL = 'filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"'


def lin(id, stops, x1=0, y1=0, x2=0, y2=1):
    s = "".join(f'<stop offset="{o}" stop-color="{c}"{"" if a is None else f" stop-opacity=\"{a}\""}/>' for o, c, a in stops)
    return f'<linearGradient id="{id}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">{s}</linearGradient>'


def frost(id, tint, shade_opacity=0.35, glow=0.45):
    """Frosted white: tinted shade inside the bottom edge, faint white glow outside."""
    return f'''<filter id="{id}" {FULL}>
  <feComponentTransfer in="SourceAlpha" result="inv"><feFuncA type="table" tableValues="1 0"/></feComponentTransfer>
  <feOffset in="inv" dy="-16"/><feGaussianBlur stdDeviation="14" result="o"/>
  <feFlood flood-color="{tint}" flood-opacity="{shade_opacity}"/><feComposite in2="o" operator="in"/>
  <feComposite in2="SourceAlpha" operator="in" result="shade"/>
  <feGaussianBlur in="SourceAlpha" stdDeviation="12" result="g"/>
  <feFlood flood-color="#FFFFFF" flood-opacity="{glow}"/><feComposite in2="g" operator="in" result="glow"/>
  <feOffset in="SourceAlpha" dy="14"/><feGaussianBlur stdDeviation="16" result="d"/>
  <feFlood flood-color="{tint}" flood-opacity=".28"/><feComposite in2="d" operator="in" result="drop"/>
  <feMerge><feMergeNode in="drop"/><feMergeNode in="glow"/><feMergeNode in="SourceGraphic"/><feMergeNode in="shade"/></feMerge>
</filter>'''


def gloss(id, rim, drop="#2A1560", blur=8, dy=12, strength=.9, drop_blur=18, drop_dy=18, drop_opacity=.45):
    """Glossy black: coloured specular rim along the top edge, soft tinted drop."""
    return f'''<filter id="{id}" {FULL}>
  <feComponentTransfer in="SourceAlpha" result="inv"><feFuncA type="table" tableValues="1 0"/></feComponentTransfer>
  <feOffset in="inv" dy="{dy}"/><feGaussianBlur stdDeviation="{blur}" result="o"/>
  <feFlood flood-color="{rim}" flood-opacity="{strength}"/><feComposite in2="o" operator="in"/>
  <feComposite in2="SourceAlpha" operator="in" result="rim"/>
  <feOffset in="SourceAlpha" dy="{drop_dy}"/><feGaussianBlur stdDeviation="{drop_blur}" result="d"/>
  <feFlood flood-color="{drop}" flood-opacity="{drop_opacity}"/><feComposite in2="d" operator="in" result="drop"/>
  <feMerge><feMergeNode in="drop"/><feMergeNode in="SourceGraphic"/><feMergeNode in="rim"/></feMerge>
</filter>'''


def shadow(id, color="#000", dy=10, blur=12, opacity=0.35):
    return f'''<filter id="{id}" {FULL}><feDropShadow dx="0" dy="{dy}" stdDeviation="{blur}" flood-color="{color}" flood-opacity="{opacity}"/></filter>'''


def inset(id, opacity=0.55):
    return f'''<filter id="{id}" {FULL}>
  <feComponentTransfer in="SourceAlpha" result="inv"><feFuncA type="table" tableValues="1 0"/></feComponentTransfer>
  <feOffset in="inv" dy="10"/><feGaussianBlur stdDeviation="12" result="o"/>
  <feFlood flood-color="#000" flood-opacity="{opacity}"/><feComposite in2="o" operator="in"/>
  <feComposite in2="SourceAlpha" operator="in" result="in"/>
  <feMerge><feMergeNode in="SourceGraphic"/><feMergeNode in="in"/></feMerge>
</filter>'''


def tile(bg, defs, body, under=""):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs>
<clipPath id="tile"><path d="{SQ}"/></clipPath>
<filter id="tileShadow" {FULL}><feDropShadow dx="0" dy="26" stdDeviation="22" flood-opacity=".2"/><feDropShadow dx="0" dy="9" stdDeviation="8" flood-opacity=".26"/></filter>
<linearGradient id="rimLight" gradientUnits="userSpaceOnUse" x1="0" y1="100" x2="0" y2="924"><stop offset="0" stop-color="#fff" stop-opacity=".8"/><stop offset=".55" stop-color="#fff" stop-opacity="0"/></linearGradient>
<linearGradient id="rimDark" gradientUnits="userSpaceOnUse" x1="0" y1="100" x2="0" y2="924"><stop offset=".45" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".3"/></linearGradient>
<radialGradient id="sheen" gradientUnits="userSpaceOnUse" cx="512" cy="40" r="620"><stop offset="0" stop-color="#fff" stop-opacity=".16"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
{defs}
</defs>
<path d="{SQ}" fill="{bg}" filter="url(#tileShadow)"/>
<g clip-path="url(#tile)">
{under}
{body}
<rect x="0" y="0" width="1024" height="1024" fill="url(#sheen)"/>
<path d="{SQ}" fill="none" stroke="url(#rimLight)" stroke-width="9"/>
<path d="{SQ}" fill="none" stroke="url(#rimDark)" stroke-width="9"/>
</g>
</svg>
'''


def rr(x, y, w, h, r, extra=""):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" {extra}/>'


def bevel(id, edge="#000", edge_opacity=0.3):
    """Cut-out glyph: darker inner edge bottom-right, thin white highlight top-left, soft drop."""
    return f'''<filter id="{id}" {FULL}>
  <feComponentTransfer in="SourceAlpha" result="inv"><feFuncA type="table" tableValues="1 0"/></feComponentTransfer>
  <feOffset in="inv" dx="-5" dy="-7"/><feGaussianBlur stdDeviation="4" result="o"/>
  <feFlood flood-color="{edge}" flood-opacity="{edge_opacity}"/><feComposite in2="o" operator="in"/>
  <feComposite in2="SourceAlpha" operator="in" result="edge"/>
  <feOffset in="inv" dx="3" dy="4"/><feGaussianBlur stdDeviation="1.5" result="h"/>
  <feFlood flood-color="#fff" flood-opacity=".9"/><feComposite in2="h" operator="in"/>
  <feComposite in2="SourceAlpha" operator="in" result="hi"/>
  <feOffset in="SourceAlpha" dy="16"/><feGaussianBlur stdDeviation="18" result="d"/>
  <feFlood flood-color="#000" flood-opacity=".45"/><feComposite in2="d" operator="in" result="drop"/>
  <feMerge><feMergeNode in="drop"/><feMergeNode in="SourceGraphic"/><feMergeNode in="edge"/><feMergeNode in="hi"/></feMerge>
</filter>'''


V = []


def variant(slug, title, family, palette, note):
    def wrap(fn):
        V.append(dict(slug=slug, title=title, family=family, palette=palette, note=note, svg=fn()))
        return fn
    return wrap


@variant("dock-well", "Dock Well", "Object", "graphite",
         "A recessed dock well in a graphite slab. Four frosted tiles sit in it; the middle one is magnified and lifts out, with a running dot underneath.")
def _():
    defs = (lin("bg", [(0, "#45474F", None), (1, "#1C1D22", None)]) + lin("well", [(0, "#141519", None), (1, "#1F2126", None)])
            + lin("hot", [(0, "#FFE15A", None), (1, "#FF9F0A", None)]) + lin("fw", [(0, "#FFFFFF", None), (1, "#E6E8EF", None)])
            + inset("in", .7) + shadow("s", "#000", 8, 8, .5) + shadow("big", "#000", 18, 18, .55)
            + '<radialGradient id="glow" gradientUnits="userSpaceOnUse" cx="512" cy="120" r="560"><stop offset="0" stop-color="#fff" stop-opacity=".09"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>')
    small = "".join(rr(cx - 44, 616, 88, 88, 26, 'fill="url(#fw)" opacity=".92" filter="url(#s)"') for cx in (272, 366, 658, 752))
    body = f'''<rect width="1024" height="1024" fill="url(#glow)"/>
{rr(196, 572, 632, 180, 90, 'fill="url(#well)" filter="url(#in)"')}
{rr(196, 574, 632, 180, 90, 'fill="none" stroke="#fff" stroke-opacity=".09" stroke-width="3"')}
{small}
{rr(412, 432, 200, 200, 58, 'fill="url(#hot)" filter="url(#big)"')}
{rr(412, 432, 200, 200, 58, 'fill="none" stroke="#fff" stroke-opacity=".45" stroke-width="4"')}
<circle cx="512" cy="704" r="11" fill="#fff" opacity=".9"/>'''
    return tile("url(#bg)", defs, body)


@variant("magnify", "Magnify", "Object", "violet",
         "Three frosted tiles on a glass shelf, the centre one magnified, like the dock under your pointer.")
def _():
    defs = (lin("bg", [(0, "#BDB3FF", None), (1, "#5634FF", None)], 0, 0, 1, 1) + lin("fw", [(0, "#FFFFFF", None), (1, "#EEE9FF", None)])
            + lin("shelf", [(0, "#FFFFFF", .42), (1, "#FFFFFF", .16)]) + frost("f", "#4A25E0", .38, .5))
    body = f'''{rr(150, 636, 724, 132, 66, 'fill="url(#shelf)"')}
{rr(150, 636, 724, 132, 66, 'fill="none" stroke="#fff" stroke-opacity=".55" stroke-width="4"')}
<g filter="url(#f)">
{rr(208, 520, 150, 150, 44, 'fill="url(#fw)"')}
{rr(666, 520, 150, 150, 44, 'fill="url(#fw)"')}
{rr(378, 330, 268, 268, 76, 'fill="url(#fw)"')}
</g>
<circle cx="512" cy="712" r="14" fill="#fff"/>'''
    return tile("url(#bg)", defs, body)


@variant("peeker", "Peeker", "Character", "lavender",
         "A glossy black app tile come to life, peeking over a frosted dock shelf that runs off both edges.")
def _():
    defs = (lin("bg", [(0, "#ECE5FF", None), (1, "#A487FF", None)]) + lin("ink", [(0, "#241A3E", None), (.45, "#0A0912", None), (1, "#1A1430", None)])
            + gloss("g", "#D2C0FF", "#6A4BD0", blur=6, dy=16, strength=.28, drop_blur=8, drop_dy=20, drop_opacity=.3) + lin("fw", [(0, "#FFFFFF", None), (1, "#F1ECFF", None)]) + shadow("sh", "#5A36D8", -10, 18, .35))
    body = f'''<g transform="rotate(-7 512 600)">
{rr(318, 300, 388, 520, 120, 'fill="url(#ink)" filter="url(#g)"')}
<ellipse cx="452" cy="478" rx="38" ry="56" fill="#fff"/><ellipse cx="584" cy="478" rx="38" ry="56" fill="#fff"/>
</g>
{rr(84, 676, 856, 400, 110, 'fill="url(#fw)" filter="url(#sh)"')}
{rr(84, 678, 856, 400, 110, 'fill="none" stroke="#fff" stroke-width="5"')}
{rr(84, 676, 856, 400, 110, 'fill="none" stroke="#B9A4FF" stroke-opacity=".35" stroke-width="2"')}'''
    return tile("url(#bg)", defs, body)


@variant("tile-eyes", "Tile Eyes", "Character", "bubblegum",
         "A frosted blob rising from the bottom whose eyes are two little magenta app tiles.")
def _():
    defs = (lin("bg", [(0, "#FFB0EE", None), (1, "#FF45D2", None)]) + lin("fw", [(0, "#FFFFFF", None), (1, "#FFEAF9", None)])
            + frost("f", "#E0179E", .4, .5) + lin("eye", [(0, "#FF5FD9", None), (1, "#E2149F", None)]))
    blob = "M150 1000C150 640 300 420 512 420C724 420 874 640 874 1000Z"
    body = f'''<path d="{blob}" fill="url(#fw)" filter="url(#f)"/>
<g transform="rotate(-8 404 640)">{rr(350, 586, 108, 108, 32, 'fill="url(#eye)"')}{rr(372, 604, 30, 30, 10, 'fill="#fff" opacity=".85"')}</g>
<g transform="rotate(8 620 640)">{rr(566, 586, 108, 108, 32, 'fill="url(#eye)"')}{rr(588, 604, 30, 30, 10, 'fill="#fff" opacity=".85"')}</g>
<path d="M486 772q26 18 52 0" fill="none" stroke="#E2149F" stroke-width="14" stroke-linecap="round"/>'''
    return tile("url(#bg)", defs, body)


@variant("b-shelf", "B on a Shelf", "Glyph", "ink",
         "An iridescent B whose base stroke runs on into a dock shelf, on near-black with a warm corner glow.")
def _():
    defs = ('<linearGradient id="ir" gradientUnits="userSpaceOnUse" x1="300" y1="260" x2="720" y2="800"><stop offset="0" stop-color="#BFE3FF"/><stop offset=".5" stop-color="#F4ECFF"/><stop offset="1" stop-color="#FFC9A3"/></linearGradient>'
            + '<radialGradient id="warm" gradientUnits="userSpaceOnUse" cx="930" cy="90" r="560"><stop offset="0" stop-color="#7A3A12" stop-opacity=".9"/><stop offset="1" stop-color="#7A3A12" stop-opacity="0"/></radialGradient>'
            + shadow("s", "#000", 12, 14, .6))
    B = "M396 282V690M396 282H548C630 282 660 330 660 382C660 440 620 478 548 478H396M396 478H566C650 478 690 528 690 584C690 650 640 690 566 690H396"
    shelf = "M282 790H742"
    under = '<rect width="1024" height="1024" fill="#0B0B0E"/><rect width="1024" height="1024" fill="url(#warm)"/>'
    g = lambda stroke, w, extra="": f'<g fill="none" stroke="{stroke}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round" {extra}><path d="{B}"/><path d="{shelf}"/></g>'
    return tile("#0B0B0E", defs, g("url(#ir)", 76, 'filter="url(#s)"') + g("#fff", 4, 'opacity=".35" transform="translate(-3 -4)"'), under)


@variant("hop", "Hop", "Glyph", "ember",
         "A white tile hopping up out of a dock shelf, cut out of black with fire-coloured light pooling at the edges.")
def _():
    defs = ('<filter id="blur" ' + FULL + '><feGaussianBlur stdDeviation="80"/></filter>'
            + lin("fw", [(0, "#FFFFFF", None), (1, "#F4F0EC", None)]) + bevel("b", "#7A1A00", .35))
    under = '''<rect width="1024" height="1024" fill="#07060A"/>
<g filter="url(#blur)"><ellipse cx="640" cy="40" rx="420" ry="150" fill="#FF2A1A"/><ellipse cx="880" cy="110" rx="200" ry="120" fill="#FF8A00"/>
<ellipse cx="200" cy="1000" rx="380" ry="160" fill="#FFC400"/><ellipse cx="620" cy="1010" rx="360" ry="140" fill="#FF3B1F"/></g>'''
    body = f'''<g filter="url(#b)" fill="url(#fw)">
{rr(210, 650, 604, 104, 52)}
<g transform="rotate(-14 512 470)">{rr(400, 330, 224, 224, 64)}</g>
</g>'''
    return tile("#07060A", defs, body, under)


@variant("dusk-dock", "Dusk Dock", "Object", "dusk",
         "A floating frosted-glass dock with four tiles, the third one lit, over an evening sky and a bank of clouds.")
def _():
    defs = (lin("bg", [(0, "#C0A2EE", None), (1, "#6A7CF0", None)], 0, 0, 1, .6) + lin("pane", [(0, "#FFFFFF", .7), (1, "#FFFFFF", .42)])
            + frost("f", "#3E3FC8", .3, .45) + lin("lit", [(0, "#FFE15A", None), (1, "#FFB020", None)]) + shadow("s", "#2A2290", 8, 10, .35)
            + '<filter id="cloud" ' + FULL + '><feGaussianBlur stdDeviation="40"/></filter>')
    under = '<g filter="url(#cloud)" fill="#fff" opacity=".42"><ellipse cx="230" cy="930" rx="280" ry="100"/><ellipse cx="760" cy="960" rx="320" ry="110"/><ellipse cx="520" cy="1010" rx="300" ry="80"/></g>'
    tiles = ""
    for i, cx in enumerate((292, 438, 586, 732)):
        fill = 'url(#lit)' if i == 2 else '#fff'
        size = 128 if i == 2 else 112
        tiles += rr(cx - size / 2, 500 - (size - 112) / 2 - (14 if i == 2 else 0), size, size, 34, f'fill="{fill}" filter="url(#s)"')
    sparkle = lambda x, y, r: f'<path d="M{x} {y - r}Q{x} {y} {x + r} {y}Q{x} {y} {x} {y + r}Q{x} {y} {x - r} {y}Q{x} {y} {x} {y - r}Z" fill="#fff" opacity=".8"/>'
    body = f'''{sparkle(250, 270, 22)}{sparkle(790, 230, 14)}{sparkle(700, 330, 8)}
{rr(178, 456, 668, 200, 70, 'fill="url(#pane)" filter="url(#f)"')}
{tiles}
<circle cx="586" cy="628" r="9" fill="#fff"/>'''
    return tile("url(#bg)", defs, body, under)


@variant("screen", "Little Screen", "Object", "chalk",
         "The tile is a display: a chalk-white bezel around a black screen with a soft glow and a tiny frosted dock at the bottom.")
def _():
    defs = (lin("bg", [(0, "#FFFFFF", None), (1, "#E9EAEE", None)]) + lin("scr", [(0, "#1C1B2A", None), (1, "#06060A", None)])
            + '<radialGradient id="wall" gradientUnits="userSpaceOnUse" cx="512" cy="300" r="460"><stop offset="0" stop-color="#6E5BFF" stop-opacity=".75"/><stop offset=".6" stop-color="#2F5BFF" stop-opacity=".25"/><stop offset="1" stop-color="#2F5BFF" stop-opacity="0"/></radialGradient>'
            + '<clipPath id="scrClip"><rect x="176" y="176" width="672" height="672" rx="118"/></clipPath>'
            + lin("pane", [(0, "#FFFFFF", .5), (1, "#FFFFFF", .26)]) + shadow("s", "#000", 6, 6, .45) + inset("in", .6))
    tiles = "".join(rr(cx - 40, 684, 80, 80, 24, f'fill="{c}" filter="url(#s)"') for cx, c in ((352, "#fff"), (458, "#fff"), (566, "#0A84FF"), (672, "#fff")))
    body = f'''<rect x="176" y="176" width="672" height="672" rx="118" fill="url(#scr)" filter="url(#in)"/>
<g clip-path="url(#scrClip)"><rect x="176" y="176" width="672" height="672" fill="url(#wall)"/></g>
{rr(276, 664, 472, 120, 44, 'fill="url(#pane)"')}
{rr(276, 664, 472, 120, 44, 'fill="none" stroke="#fff" stroke-opacity=".5" stroke-width="3"')}
{tiles}'''
    return tile("url(#bg)", defs, body)


GALLERY = """<!doctype html><html><head><meta charset="utf-8"><title>BetterDock icon variants</title>
<style>
:root{{font:15px/1.45 -apple-system,BlinkMacSystemFont,sans-serif;color:#e9e9ee;background:#0d0d10}}
body{{margin:0;padding:40px 48px 80px}}
h1{{font-size:28px;margin:0 0 4px}} p.lead{{color:#9b9ba6;margin:0 0 32px;max-width:900px}}
.grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(520px,1fr));gap:28px}}
.card{{background:#17171c;border:1px solid #26262d;border-radius:22px;padding:24px}}
.card h2{{font-size:19px;margin:0}} .tag{{display:inline-block;font-size:12px;color:#c9c9d6;background:#26262e;border-radius:99px;padding:2px 10px;margin:6px 6px 0 0}}
.card p{{color:#a7a7b3;margin:10px 0 16px}}
.row{{display:flex;align-items:flex-end;gap:18px}}
.big{{width:256px;height:256px}}
.sizes{{display:flex;align-items:flex-end;gap:14px}}
.dock{{display:flex;align-items:center;gap:14px;margin-top:18px;padding:12px 18px;border-radius:24px}}
.dock.light{{background:linear-gradient(135deg,#f3e8ff,#d7e6ff 60%,#fde7d6)}}
.dock.dark{{background:linear-gradient(135deg,#1d1b2e,#0e1726 60%,#26150f)}}
.dock .slot{{width:64px;height:64px;border-radius:15px;background:rgba(255,255,255,.18)}}
.dock.dark .slot{{background:rgba(255,255,255,.08)}}
.num{{font:700 13px ui-monospace,monospace;color:#7d7d8a}}
.wall{{display:grid;grid-template-columns:repeat(4,1fr);gap:24px;margin:8px 0 40px;padding:28px;border-radius:22px;background:#000}}
.wall img{{width:100%}}
</style></head><body>
<h1>BetterDock: icon variants</h1>
<p class="lead">Drawn to <code>~/projects/open-sourcing/ICON_DESIGN_SYSTEM.md</code> (Katya's style). Every one is original, generated from <code>design/icon/make.py</code>.
Each card shows the icon at 256, 64, 32 and 16&nbsp;px and in a light and a dark Dock. Tell Claude the number you want, or mix and match (e.g. "3, but in the ice palette").</p>
<div class="wall">{wall}</div>
<div class="grid">{cards}</div>
</body></html>"""

CARD = """<div class="card"><span class="num">#{n}</span><h2>{title}</h2>
<span class="tag">{family}</span><span class="tag">{palette}</span><p>{note}</p>
<div class="row"><img class="big" src="variants/{slug}.svg"><div class="sizes">
<img src="variants/{slug}.svg" width="64"><img src="variants/{slug}.svg" width="32"><img src="variants/{slug}.svg" width="16"></div></div>
<div class="dock light"><div class="slot"></div><img src="variants/{slug}.svg" width="64"><div class="slot"></div><div class="slot"></div></div>
<div class="dock dark"><div class="slot"></div><img src="variants/{slug}.svg" width="64"><div class="slot"></div><div class="slot"></div></div>
</div>"""

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for v in V:
        with open(os.path.join(OUT, v["slug"] + ".svg"), "w") as f:
            f.write(v["svg"])
    cards = "".join(CARD.format(n=i + 1, **v) for i, v in enumerate(V))
    wall = "".join(f'<img src="variants/{v["slug"]}.svg" title="#{i + 1} {v["title"]}">' for i, v in enumerate(V))
    with open(os.path.join(HERE, "gallery.html"), "w") as f:
        f.write(GALLERY.format(cards=cards, wall=wall))
    print(f"{len(V)} variants -> {OUT}")

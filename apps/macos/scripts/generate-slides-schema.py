#!/usr/bin/env python3
"""Regenerates the bundled slides/v1 schema and the conformance fixtures from a desk-tools checkout.

Usage: python3 -I apps/macos/scripts/generate-slides-schema.py <desk-tools checkout>

The checkout is read only. The script runs desk-tools' own page checks (build_slides.py) on the
samples and on small crafted pages, and records whether desk-tools accepts each page or stops.
SlidesNotationTests requires Dahlia's validator to reach the same verdict for every fixture.
"""

import contextlib
import copy
import io
import json
import runpy
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "Sources/DahliaRuntimeSupport/Resources/SlidesSchema.json"
VERSION = ROOT / "Sources/DahliaRuntimeSupport/Resources/SlidesSchema.version.txt"
FIXTURES = ROOT / "Tests/DahliaTests/Fixtures/SlidesConformance/fixtures.json"


def frame(*items, h=2, **extra):
    return {"type": "frame", "h": h, "items": list(items), **extra}


def label(i, x=0, y=0, w=2, h=0.5, **extra):
    return {"type": "label", "id": i, "text": i.upper(), "x": x, "y": y, "w": w, "h": h, **extra}


def slide(*body):
    return {"type": "slide", "body": list(body)}


def table(rows, **extra):
    return {"type": "table", "rows": rows, **extra}


# One page per rule. Each must be decided without measuring text, so desk-tools' verdict is stable.
CRAFTED = {
    "x outside a frame": slide({"type": "text", "text": "a", "x": 1}),
    "frame child without w": slide(frame({"type": "label", "text": "A", "x": 0, "y": 0})),
    "frame child past the right edge": slide(frame(label("a", x=12, w=1))),
    "frame child past the bottom": slide(frame(label("a", y=0.8), h=1)),
    "frame child inside": slide(frame(label("a", x=10, w=2, y=0.5), h=1)),
    "arrow to a missing id": slide(frame(label("a"), {"type": "arrow", "from": "a", "to": "b"})),
    "arrow across frames": slide(frame(label("a"), h=1), frame(label("b", x=3), {"type": "arrow", "from": "a", "to": "b"}, h=1)),
    "arrow from a body component": slide(frame(label("a"), label("b", x=4), h=1), {"type": "arrow", "from": "a", "to": "b"}),
    "arrow label side without label": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "label_side": "top"})),
    "arrow number above two digits": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "num": 100})),
    "arrow two digit number": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "num": 99})),
    "arrow label with side": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "label": "next", "label_side": "top"})),
    "arrow malformed label link": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "label": "[x](#bad/path)"})),
    "arrow with an unknown side": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a.middle", "to": "b"})),
    "arrow with one side": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a.right", "to": "b"})),
    "arrow with sides and route": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a.right", "to": "b.left", "route": "bent"})),
    "arrow with sides to a point": slide(frame(label("a"), {"type": "arrow", "from": "a.right", "to": [5, 0.25]})),
    "arrow offset on a bent route": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "route": "bent", "offset": 0.1})),
    "arrow depth without a U turn": slide(frame(label("a"), label("b", x=4), {"type": "arrow", "from": "a", "to": "b", "depth": 0.3})),
    "arrow point outside the frame": slide(frame(label("a"), {"type": "arrow", "from": "a", "to": [20, 0.25]})),
    "arrow point inside the frame": slide(frame(label("a"), {"type": "arrow", "from": "a", "to": [6, 0.25]})),
    "duplicate ids": slide(frame(label("a"), label("a", x=4))),
    "arrow inside a row": slide({"type": "row", "items": [{"type": "card", "text": "a"}, {"type": "arrow", "from": [0, 0], "to": [1, 0]}]}),
    "table row past the columns": slide(table([["a", "b"], ["c", "d", "e"]])),
    "table row missing a column": slide(table([["a", "b"], ["c"]])),
    "table empty uncovered row": slide(table([["a", "b"], []])),
    "table partly covered short row": slide(table([[{"text": "a", "rowspan": 2}, "b", "c"], ["d"]])),
    "table empty row fully covered by rowspan": slide(table([[{"text": "a", "rowspan": 2}, {"text": "b", "rowspan": 2}], []])),
    "table trailing column covered by rowspan": slide(table([["a", {"text": "b", "rowspan": 2}], ["c"]])),
    "table rowspan past the bottom": slide(table([["a", "b"], [{"text": "c", "rowspan": 2}, "d"]])),
    "table rowspan and colspan": slide(table([["a", "b", "c"], [{"text": "d", "rowspan": 2}, {"text": "e", "colspan": 2}], ["f", "g"]])),
    "table fills outside the table": slide(table([["a", "b"], ["c", "d"]], fills=[[3, 1, "PANEL"]])),
    "table fills on a covered cell": slide(table([["a", "b"], [{"text": "c", "colspan": 2}]], fills=[[2, 2, "PANEL"]])),
    "table widths count": slide(table([["a", "b"], ["c", "d"]], widths=[1, 2, 3])),
    "table header past the rows": slide(table([["a", "b"], ["c", "d"]], header=3)),
    "table align count": slide(table([["a", "b"], ["c", "d"]], align=["left"])),
    "table row_h count": slide(table([["a", "b"], ["c", "d"]], row_h=[0.4])),
    "table cell with mixed bullets": slide(table([["a", "b"], ["- c\nd", "e"]])),
    "URL image without h": slide({"type": "image", "src": "https://example.com/a.png"}),
    "URL image with h": slide({"type": "image", "src": "https://example.com/a.png", "h": 1}),
    "text with mixed bullets": slide({"type": "text", "text": "- a\nb"}),
    "text with only bullets": slide({"type": "text", "text": "- a\n\n- b"}),
    "card with mixed bullets": slide({"type": "card", "text": "- a\nb"}),
    "text alone in a filled box": slide(frame({"type": "box", "fill": "PANEL", "x": 0, "y": 0, "w": 3, "h": 1}, {"type": "text", "text": "a", "x": 0.1, "y": 0.1, "w": 2, "h": 0.5})),
    "text and label in a filled box": slide(frame({"type": "box", "fill": "PANEL", "x": 0, "y": 0, "w": 6, "h": 1.5}, {"type": "text", "text": "a", "x": 0.1, "y": 0.1, "w": 2, "h": 0.5}, label("b", x=3, y=0.1))),
    "text alone in an outlined box": slide(frame({"type": "box", "line": "RULE", "x": 0, "y": 0, "w": 3, "h": 1}, {"type": "text", "text": "a", "x": 0.1, "y": 0.1, "w": 2, "h": 0.5})),
    "box in a frame without h": slide(frame({"type": "box", "fill": "PANEL", "x": 0, "y": 0, "w": 3})),
    "middle row before other parts": slide({"type": "row", "valign": "middle", "items": [{"type": "card", "text": "a"}]}, {"type": "text", "text": "b"}),
    "middle row last": slide({"type": "text", "text": "b"}, {"type": "row", "valign": "middle", "items": [{"type": "card", "text": "a"}]}),
    "middle row inside a stack": slide({"type": "stack", "items": [{"type": "row", "valign": "middle", "items": [{"type": "card", "text": "a"}]}]}),
    "middle row inside a row": slide({"type": "row", "items": [{"type": "row", "valign": "middle", "items": [{"type": "card", "text": "a"}]}]}),
    "stat with markup": slide({"type": "stat", "value": "**12**"}),
    "card shape without num": slide({"type": "card", "text": "a", "shape": "round_rectangle"}),
    "card with two marks": slide({"type": "card", "text": "a", "num": 1, "icon": "tabler:database"}),
    "card with text and items": slide({"type": "card", "text": "a", "items": [["h", "b"]]}),
    "card item without a description": slide({"type": "card", "items": [["h", " "]]}),
    "card step with markup": slide({"type": "card", "step": 0.5, "items": [["h", "**b**"]]}),
    "card step without items": slide({"type": "card", "step": 0.5, "text": "a"}),
    "plain card with align": slide({"type": "card", "text": "A", "align": "center"}),
    "plain card with explicit left align": slide({"type": "card", "text": "A", "align": "left"}),
    "plain card with valign": slide({"type": "card", "text": "A", "valign": "top"}),
    "dark card with step": slide({"type": "card", "fill": "NAVY", "items": [["A", "B"]], "step": 0.6}),
    "red card with step": slide({"type": "card", "fill": "RED", "items": [["A", "B"]], "step": 0.6}),
    "marked card with center and middle": slide({"type": "card", "num": 1, "text": "A", "align": "center", "valign": "middle"}),
    "dark card with center and middle": slide({"type": "card", "fill": "OSS", "text": "A", "align": "center", "valign": "middle"}),
    "marked card with center": slide({"type": "card", "icon": "tabler:database", "text": "A", "align": "center"}),
    "marked card with middle": slide({"type": "card", "num": 1, "text": "A", "valign": "middle"}),
    "dark card with middle": slide({"type": "card", "fill": "NAVY_BLOCK", "text": "A", "valign": "middle"}),
    "plain card with step": slide({"type": "card", "items": [["A", "B"]], "step": 0.6}),
    "marked dark card with step": slide({"type": "card", "num": 1, "fill": "NAVY", "items": [["A", "B"]], "step": 0.6}),
    "card items with empty text": slide({"type": "card", "text": "", "items": [["A", "B"]]}),
    "card item malformed link": slide({"type": "card", "items": [["A", "[x](#bad/path)"]]}),
    "fit width on a card": slide({"type": "card", "text": "a", "w": "fit"}),
    "list item with two marks": slide({"type": "list", "items": [{"text": "a", "num": 1, "icon": "tabler:database"}]}),
    "empty list item": slide({"type": "list", "items": [{"text": "*** ***"}]}),
    "list item with bullets": slide({"type": "list", "items": ["- a"]}),
    "row widths count": slide({"type": "row", "widths": [1, 2, 3], "items": [{"type": "card", "text": "a"}, {"type": "card", "text": "b"}]}),
    "malformed page link": slide({"type": "text", "text": "[a](#a/b)"}),
    "page link": slide({"type": "text", "text": "[a](#page_01)"}),
    "apiVersion inside a component": slide({"type": "text", "text": "a", "apiVersion": "slides/v1"}),
    "id at the page top": {"type": "slide", "id": "p1", "body": []},
}


def verdict(m, page, base):
    """Runs spec_page's checks without a Deck. Returns None when desk-tools accepts the page, or its stop message."""
    try:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            kind = page.get("type", "page")
            if kind not in m["SPEC_PAGE"]:
                sys.exit(f"page: type {kind}")
            m["spec_check"](page, m["SPEC_PAGE"][kind], f"page（{kind}）")
            sp = m["SpecPage"](base, page.get("bg"))
            band = page.get("band")
            b = {"text": band} if isinstance(band, str) else band
            limit = m["BAND_BOTTOM"] - m["band_h"](b["text"], b.get("sub")) - 0.2 if band else m["Y_SRC"] - 0.08
            sp.body, sp.room = "page.body", limit
            y = m["Y_BODY"] if page.get("lead") else m["Y_BODY_NOLEAD"]
            sp.flow(page.get("body", []), m["X"], y, m["W"], m["GAP_BODY"], "page.body")
            sp.lone_text()
            for e, loc, origin, bounds in sorted(sp.arrows, key=lambda a: (bool(sp.u_ends(a[0])), sp.u_span(a[0]))):
                sp.link(e, loc, origin, bounds)
            sp.marks()
            sp.tangles()
            for k in ("source",):
                if k in page:
                    m["spec_md"](page[k], loc=f"page.{k}")
    except SystemExit as stop:
        return str(stop)
    return None


def main():
    checkout = Path(sys.argv[1]).expanduser().resolve()
    commit = subprocess.run(["git", "-C", str(checkout), "rev-parse", "HEAD"], check=True, capture_output=True, text=True).stdout.strip()
    script = checkout / "skills/build-slides/scripts/build_slides.py"
    samples = checkout / "skills/build-slides/samples/json"
    with tempfile.TemporaryDirectory() as tmp:
        # desk-tools reads its workspace settings from the current directory; keep it empty.
        out = subprocess.run([sys.executable, "-I", str(script), "schema"], check=True, capture_output=True, text=True, cwd=tmp).stdout
        schema = json.loads(out)
        sys.argv = [str(script)]
        m = runpy.run_path(str(script))
        fixtures = []
        for path in sorted(samples.glob("*.json")):
            page = json.loads(path.read_text())
            if page.get("kind") != "page" or "raw" in json.dumps(page):
                continue
            body = {k: v for k, v in page.items() if k not in ("apiVersion", "kind")}
            stop = verdict(m, copy.deepcopy(body), samples)
            fixtures.append({"name": f"sample {path.stem}", "sample": True, "accept": stop is None, "stop": stop, "page": body})
        for name, page in CRAFTED.items():
            stop = verdict(m, copy.deepcopy(page), Path(tmp))
            fixtures.append({"name": name, "sample": False, "accept": stop is None, "stop": stop, "page": page})
    SCHEMA.write_text(json.dumps(schema, ensure_ascii=False, indent=1, sort_keys=True) + "\n")
    VERSION.write_text(f"desk-tools {commit}\n")
    FIXTURES.parent.mkdir(parents=True, exist_ok=True)
    FIXTURES.write_text(json.dumps({"deskTools": commit, "fixtures": fixtures}, ensure_ascii=False, indent=1) + "\n")
    rejected = [f["name"] for f in fixtures if f["sample"] and not f["accept"]]
    print(f"desk-tools {commit}: {len(fixtures)} fixtures, {sum(f['accept'] for f in fixtures)} accept, "
          f"{sum(not f['accept'] for f in fixtures)} stop; samples stopped: {rejected or 'none'}")


if __name__ == "__main__":
    main()

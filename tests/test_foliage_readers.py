"""Every colour that a runtime reader of foliage.conf asks for is there.

The Quickshell `Colors.qml` files and Easel (through the palette.conf link
in `home/easel`) read foliage.conf by token name, one `$name = rgb(rrggbb)`
per line. A token that is renamed, removed or written in another form,
or a link left behind when the file moves, shows no error: the bar falls
back to neutral grays and Easel to libadwaita's colours, one colour at
a time.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FOLIAGE = ROOT / "home/hypr/.config/hypr/themes/foliage.conf"
EASEL_LINK = ROOT / "home/easel/.config/easel/palette.conf"
QML_READERS = sorted((ROOT / "home/hypr/.config/quickshell").glob("*/Colors.qml"))

# The bar's parser, the strictest of the readers.
TOKEN = re.compile(r"^\$([a-z0-9_]+)\s*=\s*rgb\(([0-9a-fA-F]{6})\)$")
QML_USE = re.compile(r"\btokens\.([a-z0-9_]+)")

# The tokens Easel reads: those Colors::from_file picks in
# crates/easel-render/src/colors.rs and those crates/easel-gtk/src/palette.css
# names.
EASEL_NAMES = {
    "bg_dim", "bg0", "bg1", "bg2", "bg3", "fg", "grey2",
    "red", "orange", "yellow", "green", "blue",
}


def tokens(path: Path) -> set[str]:
    lines = path.read_text().splitlines()
    return {m[1] for line in lines if (m := TOKEN.match(line.strip()))}


class FoliageReadersTest(unittest.TestCase):
    def test_quickshell_readers_find_their_tokens(self):
        defined = tokens(FOLIAGE)
        self.assertTrue(QML_READERS)
        for qml in QML_READERS:
            with self.subTest(qml.relative_to(ROOT)):
                used = set(QML_USE.findall(qml.read_text()))
                self.assertTrue(used)
                self.assertEqual(used - defined, set())

    def test_easel_link_reaches_foliage(self):
        self.assertEqual(EASEL_LINK.resolve(), FOLIAGE.resolve())
        self.assertEqual(EASEL_NAMES - tokens(EASEL_LINK), set())


if __name__ == "__main__":
    unittest.main()

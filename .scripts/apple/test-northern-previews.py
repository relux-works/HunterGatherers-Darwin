import importlib.util
import shutil
import struct
import sys
import tempfile
import unittest
from pathlib import Path


script = Path(__file__).with_name("northern-previews.py")
spec = importlib.util.spec_from_file_location("northern_previews", script)
previews = importlib.util.module_from_spec(spec)
spec.loader.exec_module(previews)


class NorthernPreviewBuildTests(unittest.TestCase):
    # Incremental builds follow the source content and discard only retired derived renditions.
    def testChangedUnchangedAndRemovedSources(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, output, cache = (root / name for name in ("source", "output", "cache"))
            original = source / "START_01.imageset" / "tile.png"
            original.parent.mkdir(parents=True)
            original.write_bytes(b"first painting")
            rendered = []

            def record(source_file, target_file):
                rendered.append(source_file.read_bytes())
                shutil.copyfile(source_file, target_file)

            def build():
                previews.prepare(source, output, cache, record)

            build()
            build()
            derived = output / "START_01.png"
            self.assertEqual(rendered, [b"first painting"])
            self.assertEqual(derived.read_bytes(), rendered[-1])
            original.write_bytes(b"second painting")
            build()
            self.assertEqual(rendered, [b"first painting", b"second painting"])
            derived.unlink()
            build()
            self.assertEqual(derived.read_bytes(), b"second painting")
            original.unlink()
            build()
            self.assertFalse(derived.exists())
            self.assertEqual(len(rendered), 3)

    @unittest.skipUnless(sys.platform == "darwin", "Requires macOS sips")
    def testRealNorthernPaintingsDownsampleOnMac(self):
        # A normal Apple build decodes the canonical source and produces a distinct 144px rendition.
        assets = script.parents[2] / "HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_TUNDRA_DETAIL"
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            ids = ["START_01", "REG_FOREST_WNE_MENHIR_TIGER_01"]
            pictures = []
            for tile in ids:
                original = assets / (tile + ".imageset") / "tile.png"
                output = root / (tile + ".png")
                previews.resample(original, output)
                self.assertEqual(struct.unpack(">II", original.read_bytes()[16:24]), (432, 432))
                pixels = output.read_bytes()
                self.assertEqual(struct.unpack(">II", pixels[16:24]), (144, 144))
                pictures.append(pixels)
            self.assertNotEqual(pictures[0], pictures[1])


if __name__ == "__main__":
    unittest.main()

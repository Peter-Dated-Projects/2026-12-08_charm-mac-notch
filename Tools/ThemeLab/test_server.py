"""Checks that the lab never loses a draft. Run: python3 Tools/ThemeLab/test_server.py"""
import tempfile
import time
import unittest
from pathlib import Path

import server


class Drafts(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        server.DRAFTS, server.THEMES, server.IMAGES, server.OUT, server.SHIPPED = (
            root / n for n in ("drafts", "themes", "images", "out", "shipped"))
        server.SHIPPED.mkdir()
        (server.SHIPPED / server.LIST).write_text('["midnight"]')

    def mark_rendered(self, version):
        (server.OUT / "draft-a").mkdir(parents=True, exist_ok=True)
        (server.OUT / "draft-a" / "version").write_text(version)

    def kept(self):
        return len(list((server.DRAFTS / "discarded").glob("*.json")))

    def test_a_stale_save_never_overwrites(self):
        first = server.save("a", {"name": "A"}, None)
        for base in (None, "old"):
            with self.assertRaises(server.Refused):
                server.save("a", {"name": "B"}, base)
        self.assertIn('"A"', (server.DRAFTS / "a.json").read_text())
        server.save("a", {"name": "B"}, first)

    def test_promote_and_discard_keep_every_file(self):
        version = server.save("a", {"name": "A"}, None)
        with self.assertRaises(server.Refused):
            server.promote("a", version, False)  # not rendered
        self.mark_rendered(version)
        server.promote("a", version, False)
        self.assertTrue((server.THEMES / "a.json").is_file())

        version = server.save("a", {"name": "A", "n": 2}, None)
        self.mark_rendered(version)
        with self.assertRaises(server.Refused):
            server.promote("a", version, False)  # would replace
        server.promote("a", version, True)
        self.assertEqual(self.kept(), 1)

        server.save("a", {"name": "A", "n": 3}, None)
        server.discard("a")
        self.assertEqual(self.kept(), 2)

    def test_unticking_removes_only_the_copies(self):
        server.THEMES.mkdir()
        server.IMAGES.mkdir()
        (server.IMAGES / "p.png").write_bytes(b"p")
        (server.THEMES / "a.json").write_text('{"file": "p.png"}')
        server.ship("a", True)
        self.assertEqual(sorted(p.name for p in server.SHIPPED.iterdir()), ["a.json", "p.png", server.LIST])
        server.ship("a", False)
        self.assertEqual([p.name for p in server.SHIPPED.iterdir()], [server.LIST])
        self.assertTrue((server.THEMES / "a.json").is_file() and (server.IMAGES / "p.png").is_file())
        for name, on in (("midnight", False), ("unpromoted", True)):
            with self.assertRaises(server.Refused):
                server.ship(name, on)

    def test_renderers_stop_only_when_no_page_is_open(self):
        lab, stopped = server.Renderers(), []
        lab.warm, lab.stop, server.IDLE = lambda: None, lambda: stopped.append(True), 0.05
        lab.opened()
        lab.opened()
        lab.closed()
        time.sleep(0.15)
        lab.closed()
        lab.opened()  # a reload, inside the grace period
        time.sleep(0.15)
        self.assertEqual(stopped, [])
        lab.closed()
        time.sleep(0.15)
        self.assertEqual(stopped, [True])

    def test_names_stay_in_their_folder(self):
        with self.assertRaises(server.Refused):
            server.save("../a", {}, None)


if __name__ == "__main__":
    unittest.main()

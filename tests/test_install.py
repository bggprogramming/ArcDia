"""Exercise installer transactions in a disposable directory with fake preferences."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import arclook as a


class Install(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        home = Path(d.name)
        self.values = dict.fromkeys(a.ON+a.OFF)
        self.values['arcUndo'] = False
        self.saved = self.values.copy()
        mocks = patch.multiple(a, HOME=home, LOCAL=home/'local', DEST=home/'local/ArcLook',
            SNAPSHOTS=home/'backups', read_prefs=lambda:self.values.copy(),
            write_prefs=self.values.update, compile_tweak=lambda **kwargs:None)
        mocks.start()
        self.addCleanup(mocks.stop)

    def test_install_then_restore(self):
        a.apply('install')
        self.assertEqual({f.name for f in a.DEST.iterdir()}, set(a.SOURCES))
        self.assertTrue(all(self.values[k] for k in a.ON))
        self.assertFalse(any(self.values[k] for k in a.OFF))
        a.apply('restore', next(a.SNAPSHOTS.iterdir()).name)
        self.assertFalse(a.DEST.exists())
        self.assertEqual(self.values, self.saved)

    def test_plan_is_read_only(self):
        a.plan()
        self.assertEqual(self.values, self.saved)
        self.assertFalse(a.SNAPSHOTS.exists())
        self.assertFalse(a.LOCAL.exists())

    def test_changed_restore_point(self):
        a.DEST.mkdir(parents=True)
        (a.DEST/'old.m').write_text('original')
        a.apply('install')
        point = next(a.SNAPSHOTS.iterdir())
        (point/'source/old.m').write_text('changed')
        before = a.inventory(a.DEST)
        with self.assertRaisesRegex(RuntimeError, 'changed'):
            a.apply('restore',point.name)
        self.assertEqual(before, a.inventory(a.DEST))

    def test_links_in_live_tree(self):
        a.DEST.mkdir(parents=True)
        (a.DEST/'redirection').symlink_to(a.HOME)
        with self.assertRaisesRegex(RuntimeError,'link'):
            a.apply('install')
        self.assertTrue((a.DEST/'redirection').is_symlink())

    def test_menu_identity(self):
        a.LOCAL.mkdir()
        (a.LOCAL/'README.md').touch()
        menu=a.LOCAL/'ArcMenuName.m'
        menu.write_text('unrelated')
        with self.assertRaises(RuntimeError):
            a.apply('install')
        menu.write_bytes((a.ROOT/'branding/ArcMenuName.m').read_bytes())
        a.apply('install')
        self.assertTrue(a.DEST.is_dir())

    def test_failure(self):
        a.DEST.mkdir(parents=True)
        (a.DEST/'original').write_bytes(b'kept')
        with patch.object(a,'compile_tweak', side_effect=[RuntimeError('failed'), None]):
            with self.assertRaisesRegex(RuntimeError,'failed'):
                a.apply('install')
        self.assertEqual((a.DEST/'original').read_bytes(), b'kept')
        self.assertEqual(self.values, self.saved)

    def test_reject_paths(self):
        for name in ['..','/tmp','../x',None]:
            with self.assertRaises(RuntimeError):
                a.apply('restore',name)
        a.DEST.symlink_to(a.HOME)
        with self.assertRaises(RuntimeError):
            a.apply('install')

    def test_do_not_enable_unknown_sources(self):
        a.LOCAL.mkdir()
        (a.LOCAL/'unknown.m').touch()
        with self.assertRaises(RuntimeError):
            a.apply('install')
        self.assertFalse(a.DEST.exists())


if __name__ == '__main__':
    unittest.main()

"""Exercise the setup assistant without touching an app, profile, or Keychain."""
import hashlib
import json
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import assistant as setup
import arclook as a
import arcbridge as bridge


class SetupTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name)
        self.dia = base/'Dia.app'
        self.plist = self.dia/'Contents/Info.plist'
        self.plist.parent.mkdir(parents=True)
        self.write_info(False)
        self.home = base/'DiaPatches'
        self.zip = base/'download.zip'
        with zipfile.ZipFile(self.zip,'w') as z:
            for name in ['diapatch','diatweaks','app-icons/icons.plist','patches.json','DiaPatches.dylib']:
                z.writestr(name, b'synthetic')
        self.actions = []
        self.prefs = dict.fromkeys(a.ON + a.OFF)
        self.stub(a, HOME=self.home, DEST=self.home/'local/ArcLook', LOCAL=self.home/'local',
                  TOOL=self.home/'bin/diapatch', SNAPSHOTS=self.home/'backups',
                  read_prefs=self.prefs.copy, write_prefs=self.prefs.update,
                  compile_tweak=lambda **kw:None, checks=lambda:iter([(True,'synthetic')]))
        self.stub(bridge, SIDEBAR=base/'sidebar.json', ARCHIVE=base/'archive.json')
        self.stub(setup, DIGEST=hashlib.sha256(self.zip.read_bytes()).hexdigest(), STATE=base/'Setup',
                  OFFICIAL=self.dia, closed=lambda:None, verify_dia=lambda app:None,
                  tool=self.run_tool, fetch=lambda path:path.write_bytes(self.zip.read_bytes()),step=lambda msg:None)

    def stub(self, module, **attrs):
        p = patch.multiple(module,**attrs)
        p.start()
        self.addCleanup(p.stop)

    def write_info(self,patched):
        self.plist.write_bytes(plistlib.dumps(dict(CFBundleIdentifier=setup.BUNDLE,DiaPatches=patched)))

    def run_tool(self, action, app):
        self.assertEqual(app,self.dia)
        self.actions.append(action)
        self.write_info(action=='install')

    def test_staged_sources_are_not_an_installed_preset(self):
        a.DEST.mkdir(parents=True)
        (a.DEST/'ArcLook.h').touch()
        state = self.home/'local-state.json'
        def catalog(features, status='ready'):
            state.write_text(json.dumps(dict(items=[dict(id='ArcLook', status=status,
                patches=[dict(key=k) for k in features])])))
        catalog(a.FEATURES)
        self.assertFalse(setup.current()['installed'])
        self.assertIsNone(setup.current()['activation'])
        self.write_info(True)
        self.assertTrue(setup.current()['installed'])
        self.assertEqual(setup.current()['activation'], 'ready')
        catalog(a.FEATURES, 'loaded')
        self.assertEqual(setup.current()['activation'], 'loaded')
        catalog(a.FEATURES, 'failed')
        self.assertIsNone(setup.current()['activation'])
        catalog(a.FEATURES[:-1])
        self.assertFalse(setup.current()['installed'])
        self.assertIsNone(setup.current()['activation'])
        state.write_bytes(b'incomplete')
        self.assertFalse(setup.current()['installed'])

    def test_setup_requires_a_separate_sidebar_decision(self):
        with patch.object(sys, 'argv', ['assistant.py','status']):
            self.assertFalse(setup.main()['installed'])
        with patch.object(sys, 'argv', ['assistant.py','install','--mode','fresh']):
            with self.assertRaisesRegex(RuntimeError, 'confirm'):
                setup.main()
        self.assertFalse(setup.current()['patched'])
        self.assertFalse(self.actions)
        self.assertFalse(a.TOOL.exists())

    def test_fresh_then_restore(self):
        initial = self.prefs.copy()
        result = setup.setup(False,'fresh')
        self.assertTrue(setup.current()['patched'])
        self.assertEqual(self.actions,['install'])
        self.assertEqual(setup.points(),[result['point']])
        self.assertEqual(plistlib.loads((self.home/'release.plist').read_bytes())['digest'],'sha256:'+setup.DIGEST)
        self.assertTrue(a.TOOL.stat().st_mode & 0o100)
        self.assertFalse((self.home/'DiaPatches.dylib').stat().st_mode & 0o077)
        a.transaction('restore',result['point'])
        self.assertEqual(self.prefs,initial)
        self.assertFalse(a.DEST.exists())
        setup.revert_official(self.dia)
        self.assertFalse(setup.current()['patched'])

    def test_corrupt_download(self):
        with patch.object(setup,'DIGEST','0000'):
            with self.assertRaisesRegex(RuntimeError,'verification'):
                setup.setup(False,'fresh')
        self.assertFalse(self.home.exists())
        self.assertFalse(self.actions)

    def test_no_replacement_of_existing_folder(self):
        self.home.mkdir()
        (self.home/'original').write_text('keep')
        with self.assertRaisesRegex(RuntimeError,'already exists'):
            setup.setup(False,'fresh')
        self.assertEqual((self.home/'original').read_text(),'keep')

    def test_stop_before_download(self):
        with patch.object(setup,'closed',side_effect=RuntimeError('running')):
            with self.assertRaisesRegex(RuntimeError,'running'):
                setup.setup(False,'fresh')
        with patch.object(setup,'verify_dia',side_effect=RuntimeError('unsigned')):
            with self.assertRaisesRegex(RuntimeError,'unsigned'):
                setup.setup(False,'fresh')
        self.assertFalse(self.home.exists())

    def test_mode_must_match_review(self):
        setup.install_tools()
        with self.assertRaisesRegex(RuntimeError,'changed'):
            setup.setup(False,'fresh')
        self.assertFalse(self.actions)

    def test_failed_build_restores_original_browser(self):
        with patch.object(a,'compile_tweak',side_effect=[RuntimeError('compile'),None]):
            with self.assertRaisesRegex(RuntimeError,'Official Dia was restored'):
                setup.setup(False,'fresh')
        self.assertEqual(self.actions,['install','uninstall'])
        self.assertFalse(setup.current()['patched'])
        self.assertFalse(a.DEST.exists())

    def test_existing_patched_browser_is_left_alone(self):
        setup.install_tools()
        self.write_info(True)
        with patch.object(a,'compile_tweak',side_effect=[RuntimeError('compile'),None]):
            with self.assertRaisesRegex(RuntimeError,'compile'):
                setup.setup(False,'patched')
        self.assertFalse(self.actions)
        self.assertTrue(setup.current()['patched'])

    def test_theme_undo_and_integrity(self):
        self.home.mkdir()
        live = self.home/'arc-themes.json'
        live.write_bytes(b'previous')
        point = a.apply('install',theme_data=b'new')
        self.assertEqual(live.read_bytes(),b'new')
        backup=a.SNAPSHOTS/point/'theme.json'
        backup.write_bytes(b'changed')
        with self.assertRaisesRegex(RuntimeError,'Theme backup changed'):
            a.apply('restore',point)
        self.assertEqual(live.read_bytes(),b'new')
        backup.write_bytes(b'previous')
        a.apply('restore',point)
        self.assertEqual(live.read_bytes(),b'previous')

    def test_theme_undo_on_first_install(self):
        self.home.mkdir()
        point=a.apply('install',theme_data=b'new')
        a.apply('restore',point)
        self.assertFalse((self.home/'arc-themes.json').exists())

    def test_private_export_no_profile_changes(self):
        from test_bridge import sample
        content=json.dumps(sample())
        bridge.SIDEBAR.write_text(content)
        one=setup.export_local(False)
        two=setup.export_local(False)
        self.assertEqual(one['links'],3)
        self.assertNotEqual(one['folder'],two['folder'])
        self.assertFalse(Path(one['folder']).stat().st_mode & 0o077)
        self.assertEqual(bridge.SIDEBAR.read_text(),content)
        self.assertFalse(self.home.exists())
        self.assertFalse(self.actions)

    def test_pending_update_and_other_tweaks(self):
        setup.install_tools()
        a.LOCAL.mkdir()
        (a.LOCAL/'unknown.m').touch()
        with self.assertRaisesRegex(RuntimeError,'Other local tweaks'):
            setup.setup(False,'staged')
        (self.home/'staged/Dia.app').mkdir(parents=True)
        with self.assertRaisesRegex(RuntimeError,'pending'):
            setup.setup(False,'staged')
        self.assertFalse(self.actions)


if __name__=='__main__':
    unittest.main()

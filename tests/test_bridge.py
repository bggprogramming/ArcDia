"""Synthetic fixtures. Never open a browser profile in tests."""
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import arcbridge as bridge


def item(key, kind, *children, **values):
    return dict(id=key, data={kind: values}, childrenIds=children)


def sample():
    group = dict(spaces=['a', dict(id='a', title='Research & <notes>',
        customInfo={'iconType': {'emoji_v2':'🎧'}},
        newContainerIDs=[{'pinned': {}}, 'root'])], items=[
            'root', item('root', 'itemContainer', 'dir'),
            item('dir', 'list', 'split', 'root', 'missing'),
            item('split', 'splitView', 'one', 'two'),
            item('one', 'tab', savedURL='https://one.example/?x=1&y=2', savedTitle='</A><script>alert(1)</script>'),
            item('two', 'tab', savedURL='https://one.example/?x=1&y=2', savedTitle='Duplicate'),
            item('bad', 'tab', savedURL='javascript:alert(1)'),
            item('orphan', 'tab', savedURL='https://lost.example/')])
    return {'sidebar': {'containers': [{'global': {}}, group]}}


class Sidebar(unittest.TestCase):
    def test_links(self):
        for url in ('data:text/html,test', 'file:///etc/passwd', 'https://user:pass@test/', 'javascript:alert(1)',
                    'https://example.test/?code=secret', 'https://test/#access_token=secret', 'https://test/?%74oken=hidden',
                    'https://[', 'https://test/\n', 'https://a\\x', None, [], 'about:blank'):
            self.assertFalse(bridge.safe_link(url))
        self.assertTrue(bridge.safe_link('https://example.test/🌏'))

    def test_archive(self):
        def row(stamp, url='https://example.test/'):
            return dict(archivedAt=stamp, sidebarItem=item('a','tab',savedURL=url,savedTitle="It's <safe>"))
        data={'items':['id',row(0),row(2678400),row(None),row(0,'https://example.test/?sig=secret')]}
        output, stats = bridge.parse_archive(data)
        self.assertEqual(stats,dict(archived_items=4, tabs=3, months=3, skipped_links=1))
        self.assertIn('2001-01',output)
        self.assertIn('2001-02',output)
        self.assertIn('Undated',output)
        self.assertNotIn('secret',output)
        self.assertIn('It&#x27;s &lt;safe&gt;',output)
        self.assertFalse(bridge.safe_link('https://example.test:65536/'))
        self.assertFalse(bridge.safe_link('https://example.test/#/login?jwt=secret'))
        with TemporaryDirectory() as root:
            source=Path(root)/'archive.json'
            source.write_text(json.dumps(data))
            target=Path(root)/'saved'
            bridge.export(source,target,True)
            self.assertEqual((target/'Arc-Archive.html').read_text(),output)
            self.assertFalse((target/'arc-themes.json').exists())

    def test_roundtrip(self):
        themes, html, stats = bridge.parse(sample())
        self.assertEqual(stats, dict(spaces=1, tabs=3, folders=1, splits=1, skipped_links=1,
                                     unresolved=1, repeated_references=1))
        self.assertEqual(themes['Research & <notes>']['icon'], '🎧')
        self.assertNotIn('<script>', html)
        self.assertNotIn('javascript:', html)
        self.assertIn('Research &amp; &lt;notes&gt;', html)
        self.assertEqual(html.count('<A HREF='), 3)
        self.assertEqual(html.count('<DL>'), html.count('</DL>'))
        self.assertIn('x=1&amp;y=2', html)
        self.assertIn('Unfiled', html)

    def test_themes(self):
        self.assertEqual(bridge.theme({'iconType': {'icon':'planet'}}), {'icon':'🪐'})
        self.assertEqual(bridge.theme({'windowTheme':[]}), {})
        color = dict(red=1.1, green=0, blue=-1)
        self.assertEqual(bridge.rgb(color), [1,0,0])
        with self.assertRaises(ValueError):
            bridge.rgb(dict(color, blue=float('nan')))
        palette = dict.fromkeys(['title','subtitle','maxContrastColor','background','focus'], color)
        gradient = {'_0': {'baseColors':[color, color]}}
        background = {'style':{'color':{'_0':{'blendedGradient':gradient}}},'contentOverBackgroundAppearance':'dark'}
        value = bridge.theme({'windowTheme':{'background':{'single':{'_0':background}},
            'semanticColorPalette':{'appearanceBased':{'dark':palette}}}})
        self.assertEqual(value['colors'], [[1,0,0],[1,0,0]])
        self.assertTrue(value['dark'])

    def test_backup_and_repeat(self):
        with TemporaryDirectory() as root:
            base = Path(root)
            source, dest = base/'source', base/'themes'
            original = json.dumps(sample())
            source.write_text(original)
            dest.write_text('prior')
            bridge.install_themes(source, dest)
            self.assertIn('already match', bridge.install_themes(source, dest))
            self.assertEqual([p.read_text() for p in base.glob('*.bak')], ['prior'])
            self.assertEqual(source.read_text(), original)
            bridge.export(source, base/'export')
            self.assertEqual((base/'export').stat().st_mode & 0o077, 0)
            with self.assertRaises(FileExistsError):
                bridge.export(source, base/'export')
            dest.unlink()
            dest.symlink_to(source)
            with self.assertRaises(ValueError):
                bridge.install_themes(source, dest)

    def test_temporary_windows_are_excluded(self):
        main = sample()['sidebar']['containers'][1]
        temp = dict(spaces=[dict(id='t', title='Transient', containerIDs=['hidden'])],
                    items=[item('hidden', 'tab', savedURL='https://transient.example/')])
        for layout in ([{'littleBrowser': {}}, temp, {'global': {}}, main, {'private': {}}, temp],
                       [main, {'littleBrowser': {}}, temp],
                       {'littleBrowser': temp, 'global': main}, {'main': main, 'incognito': temp}):
            with self.subTest(layout=type(layout).__name__):
                result = bridge.parse({'sidebar': {'containers': layout}})
                self.assertEqual(result, bridge.parse(sample()))
        with self.assertRaises(ValueError):
            bridge.parse({'sidebar': {'containers': [{'littleBrowser': {}}, temp]}})

    def test_ambiguous(self):
        data = sample()
        group = data['sidebar']['containers'][1]
        group['spaces'].append(dict(group['spaces'][1], id='b'))
        self.assertEqual(bridge.parse(data)[2]['duplicate_space_names'], 1)
        with self.assertRaises(ValueError):
            bridge.parse({'sidebar':{'containers':[]}})


if __name__ == '__main__':
    unittest.main()

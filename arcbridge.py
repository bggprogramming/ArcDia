#!/usr/bin/env python3
"""Recover Arc sidebar or archived links locally. No dependencies, network, Keychain or profile edits."""
import argparse
import collections
from datetime import datetime, timedelta
import html
import json
import math
import os
from pathlib import Path
import re
import sys
import tempfile
from urllib.parse import urlsplit, unquote

SUPPORT = Path.home() / "Library/Application Support"
SIDEBAR = SUPPORT / "Arc/StorableSidebar.json"
ARCHIVE = SUPPORT / "Arc/StorableArchiveItems.json"
THEMES = SUPPORT / "DiaPatches/arc-themes.json"
SENSITIVE = re.compile(r"(?:code|state|token|auth|access_token|refresh_token|id_token|session|sessionid|ticket|signature|x-amz-signature|key|api_key|password|passcode|auth_token|secret|client_secret|authorization|sig|jwt|oauth_token|api-key|apikey|samlresponse|x-goog-signature|reset_token|magic_link)", re.I)


def safe_link(url):
    if not isinstance(url, str) or url.strip() != url or any(ord(c) < 32 for c in url) or '\\' in url:
        return False
    try:
        u = urlsplit(url)
        _ = u.port  # Reject malformed and out-of-range port values.
        return (u.scheme in ('http', 'https') and bool(u.hostname) and u.username is None and '%' not in u.netloc
                and not any(SENSITIVE.fullmatch(unquote(part.split('=', 1)[0])) for part in re.split(r'[?&#;]',url)[1:])
                and not any(c.isspace() for c in u.netloc))
    except ValueError:
        return False


def rgb(value):
    result = []
    for key in ('red', 'green', 'blue'):
        x = value[key]
        if type(x) not in (int, float) or not math.isfinite(x):
            raise ValueError('invalid channel')
        result.append(round(min(1, max(0, x)), 7))
    return result


def theme(custom):
    result = {}
    if not isinstance(custom, dict):
        return result
    icon = custom.get('iconType')
    if isinstance(icon, dict):
        glyph = icon.get('emoji_v2') or {'planet': '🪐', 'house': '🏠', 'school': '🏫',
                                         'briefcase': '💼', 'star': '⭐'}.get(str(icon.get('icon')))
        if isinstance(glyph, str) and 0 < len(glyph) <= 24:
            result['icon'] = glyph
    try:
        window = custom['windowTheme']
        background = window['background']['single']['_0']
        gradient = background['style']['color']['_0']['blendedGradient']['_0']
        stops = [rgb(c) for c in gradient['baseColors']]
        mode = background['contentOverBackgroundAppearance']
        colors = window['semanticColorPalette']['appearanceBased'][mode]
        fields = dict(title='title', subtitle='subtitle', accent='maxContrastColor',
                      fill='background', selection='focus')
        if mode in ('light', 'dark') and 1 <= len(stops) <= 3:
            palette = {name: rgb(colors[key]) for name, key in fields.items()}
            result.update(palette, colors=stops, dark=mode == 'dark')
    except (KeyError, TypeError, ValueError, OverflowError):
        pass  # An unsupported theme can still have a useful icon.
    return result


def records(data):
    if isinstance(data, dict):
        data = data.values()
    return [i for i in data if isinstance(i, dict) and isinstance(i.get('id'), str)]


def label(value):
    return re.sub(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]', ' ', str(value))


def link_html(url, title):
    return '<DT><A HREF="' + html.escape(url) + '">' + html.escape(label(title)) + '</A>'


def parse_archive(data):
    """Arc stores seconds from 2001-01-01 UTC. Keep unknown dates recoverable."""
    records = data['items']
    if isinstance(records, dict):
        records = records.values()
    months = collections.defaultdict(list)
    counts = collections.Counter()
    for row in records:
        if not isinstance(row, dict):
            continue
        item = row.get('sidebarItem')
        if not isinstance(item, dict):
            continue
        counts['archived_items'] += 1
        tab = (item.get('data') or {}).get('tab') or {}
        url = tab.get('savedURL')
        if not safe_link(url):
            counts['skipped_links'] += 1
            continue
        seconds = row.get('archivedAt')
        month = 'Undated'
        if type(seconds) in (float, int):
            try:
                date = datetime(2001, 1, 1) + timedelta(milliseconds=math.floor(seconds * 1000))
                month = date.isoformat()[:7]
            except (OverflowError, ValueError):
                pass
        title = item.get('title') or tab.get('savedTitle') or url
        months[month].append(link_html(url, title))
        counts['tabs'] += 1
    if not counts['archived_items']:
        raise ValueError('No archive items')
    counts['months'] = len(months)
    lines = ['<!DOCTYPE NETSCAPE-Bookmark-file-1>',
             '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">',
             '<TITLE>Arc archive</TITLE>', '<H1>Arc archive</H1>', '<DL><p>']
    for name in sorted(months, reverse=True):
        lines.extend(['<DT><H3>' + name + '</H3>', '<DL><p>', *months[name], '</DL><p>'])
    lines.append('</DL><p>')
    return '\n'.join(lines) + '\n', dict(counts)


def parse(data):
    containers = data['sidebar']['containers']
    # Arc stores alternating scope markers and payloads. Temporary windows
    # have their own spaces and tabs. Keep those out of bookmarks and themes.
    if isinstance(containers, dict):
        containers = [containers['global']] if 'global' in containers else [
            v for k, v in containers.items() if k not in ('littleBrowser', 'private', 'incognito')]
    elif any(isinstance(x, dict) and 'global' in x for x in containers):
        containers = [c for i, c in enumerate(containers) if i and
                      isinstance(containers[i-1], dict) and 'global' in containers[i-1]]
    else:
        # Legacy files may have unmarked groups.
        containers = [c for i, c in enumerate(containers) if not (i and
                      isinstance(containers[i-1], dict) and
                      {'littleBrowser', 'private', 'incognito'}.intersection(containers[i-1]))]
    groups = [c for c in containers if isinstance(c, dict) and 'spaces' in c and 'items' in c]
    if not groups:
        raise ValueError('No supported sidebar containers')
    counts = collections.Counter()
    themes, lines = {}, ['<!DOCTYPE NETSCAPE-Bookmark-file-1>',
        '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">',
        '<TITLE>Arc sidebar</TITLE>', '<H1>Arc sidebar</H1>', '<DL><p>']
    def folder(name):
        lines.extend(['<DT><H3>' + html.escape(label(name)) + '</H3>', '<DL><p>'])
    def end():
        lines.append('</DL><p>')
    for group in groups:
        items = {i['id']: i for i in records(group['items'])}
        seen = set()

        def visit(key, depth=0):
            if not isinstance(key, str) or key not in items or depth > 100:
                counts['unresolved'] += 1
                return
            if key in seen:
                counts['repeated_references'] += 1
                return
            seen.add(key)
            item = items[key]
            info = item.get('data') or {}
            tab = info.get('tab')
            if isinstance(tab, dict):
                url = tab.get('savedURL')
                if not safe_link(url):
                    counts['skipped_links'] += 1
                    return
                title = str(item.get('title') or tab.get('savedTitle') or url)
                lines.append(link_html(url, title))
                counts['tabs'] += 1
                return
            grouped = 'list' in info or 'splitView' in info
            if grouped:
                split = 'splitView' in info
                counts['splits' if split else 'folders'] += 1
                folder(item.get('title') or ('Split View' if split else 'Folder'))
            for child in item.get('childrenIds', []):
                visit(child, depth+1)
            if grouped:
                end()

        for key in group.get('topAppsContainerIDs', []):
            if isinstance(key, str):
                folder('Favorites')
                visit(key)
                end()
        for space in records(group['spaces']):
            counts['spaces'] += 1
            name = str(space.get('title') or 'Space ' + str(counts['spaces']))
            if name in themes:
                counts['duplicate_space_names'] += 1
            else:
                themes[name] = theme(space.get('customInfo'))
            folder(name)
            ids = space.get('newContainerIDs') or space.get('containerIDs', [])
            if isinstance(ids, dict):
                ids = [part for k, v in ids.items() for part in ({k: {}}, v)]
            for idx, key in enumerate(ids):
                if not isinstance(key, str):
                    continue
                marker = ids[idx-1] if idx and isinstance(ids[idx-1], dict) else {}
                folder('Pinned' if 'pinned' in marker else 'Open tabs')
                visit(key)
                end()
            end()
        # Preserve detached tabs once without resurrecting stale UI containers.
        missing = [k for k, v in items.items() if k not in seen and 'tab' in v.get('data', {})]
        if missing:
            folder('Unfiled')
            for key in missing:
                visit(key)
            end()
    if not counts['spaces']:
        raise ValueError('No recognizable spaces')
    end()
    return themes, '\n'.join(lines) + '\n', dict(counts)


def export(sidebar, output, archive=False):
    data = json.loads(sidebar.read_bytes())
    if archive:
        bookmarks, counts = parse_archive(data)
        files = [('Arc-Archive.html', bookmarks)]
    else:
        themes, bookmarks, counts = parse(data)
        files = [('arc-themes.json', json.dumps(themes, ensure_ascii=False, indent=2)),
                 ('Arc-Bookmarks.html', bookmarks)]
    if output:
        output.mkdir(mode=0o700, parents=True, exist_ok=False)
        for name, body in files + [('counts.json', json.dumps(counts, indent=2))]:
            with (output / name).open('x', encoding='utf-8') as f:
                f.write(body)
    return counts


def install_themes(sidebar, target):
    themes, _, stats = parse(json.loads(sidebar.read_bytes()))
    if stats.get('duplicate_space_names'):
        raise ValueError('Two spaces have the same name. Rename one before installing themes.')
    if not target.parent.is_dir() or target.is_symlink():
        raise ValueError('Expected a local DiaPatches installation')
    old = target.read_bytes() if target.exists() else None
    new = json.dumps(themes, ensure_ascii=False, indent=2).encode()
    if old == new:
        return 'Themes already match.'
    if old is not None:
        with tempfile.NamedTemporaryFile(dir=target.parent, prefix='arc-themes-', suffix='.bak', delete=False) as f:
            f.write(old)
            backup = f.name
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as f:
        f.write(new)
    os.replace(f.name, target)
    return 'Themes installed. Relaunch Dia.' + (' Previous file saved at ' + backup if old is not None else '')


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    source = cli.add_mutually_exclusive_group()
    source.add_argument('--sidebar', type=Path, default=SIDEBAR)
    source.add_argument('--archive', nargs='?', type=Path, const=ARCHIVE, help='Recover the archive by month, optionally from a backup')
    mode = cli.add_mutually_exclusive_group()
    mode.add_argument('--export', type=Path, metavar='NEW_DIRECTORY', help='Save bookmarks, themes and counts privately')
    mode.add_argument('--install-themes', action='store_true', help='Back up and update only the ArcLook theme file')
    args = cli.parse_args()
    if args.archive and args.install_themes:
        cli.error('Only sidebar data contains themes.')
    os.umask(0o077)
    try:
        if args.install_themes:
            print(install_themes(args.sidebar, THEMES))
        else:
            print(json.dumps(export(args.archive or args.sidebar, args.export, bool(args.archive)), indent=2))
    except FileExistsError:
        cli.error('Choose a new folder. Existing exports are never overwritten.')
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
        cli.error('Cannot read this Arc file or write the destination. Check the format and permissions.')


if __name__ == '__main__':
    main()

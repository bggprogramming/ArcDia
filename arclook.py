#!/usr/bin/env python3
"""Install the ArcLook preset into an existing DiaTweaks installation."""
import argparse
import fcntl
import hashlib
import json
import os
import platform
import plistlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent
BASE = Path.home() / 'Library/Application Support'
HOME = BASE / 'DiaPatches'
LOCAL = HOME / 'local'
DEST = LOCAL / 'ArcLook'
SNAPSHOTS = HOME / 'ArcLook-backups'
TOOL = HOME / 'bin/diapatch'
DOMAIN = 'com.diapatches'
FEATURES = 'arcAddressBar arcCommandBar arcSidebar arcColors arcPageCard arcUndo'.split()
ON = FEATURES + ('localTweaks hidePinnedTabBorder hidePinnedTabCard hideRecentTabsButton '
                 'hideTabGroupBackground hideToolbar plainSelectedTab squareSidebarCorners '
                 'windowControlsInSidebar').split()
OFF = 'revealToolbarOnHover commandBar hidePeekURLBar'.split()
SOURCES = ('AddressBar.m ArcLook.h Button.m Colors.m CommandBar.m Folder.m Library.h '
           'Library.m LibraryFiles.m List.m Shared.m Sidebar.m Sources.h Sources.m Undo.m').split()


def require(test, message):
    if not test:
        raise RuntimeError(message)


def app_path():
    record = HOME / 'dia-app'
    return Path(record.read_text().strip()) if record.is_file() else Path('/Applications/Dia.app')


def checks():
    app = app_path()
    try:
        info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    except (ValueError, OSError, plistlib.InvalidFileException):
        info = {}
    yield platform.system() == 'Darwin' and platform.machine() == 'arm64' and int(platform.mac_ver()[0].split('.')[0]) >= 14, 'Apple silicon with macOS 14 or later'
    yield info.get('CFBundleIdentifier') == 'company.thebrowser.dia', 'Dia application ' + str(info.get('CFBundleShortVersionString', 'missing'))
    yield info.get('DiaPatches') is True, 'DiaTweaks has patched this copy of Dia'
    yield TOOL.is_file() and os.access(TOOL, os.X_OK), 'DiaTweaks build tool'
    yield all((ROOT / f).is_file() and not (ROOT / f).is_symlink() for f in SOURCES), 'All local source files'
    yield not (HOME / 'paused').exists(), 'DiaTweaks is not paused'
    safe = HOME / 'safe-mode.plist'
    yield not safe.exists() or not plistlib.loads(safe.read_bytes()).get('level'), 'DiaTweaks safe mode is off'
    yield shutil.which('clang') and subprocess.run(['xcrun', '--find', 'clang'], stdout=subprocess.DEVNULL).returncode == 0, 'Apple command line tools'
    probe = subprocess.run(['/usr/bin/pgrep','-x','Dia'],capture_output=True)
    yield probe.returncode == 1, ('Dia is quit' if probe.returncode in (0,1) else 'Cannot verify whether Dia is running')


def read_prefs():
    # Query only the booleans this preset owns. Never export the entire domain.
    values = {}
    for key in ON + OFF:
        result = subprocess.run(['defaults','read',DOMAIN,key], text=True, capture_output=True)
        if result.returncode:
            require('does not exist' in result.stderr, 'Could not read ' + key)
            values[key] = None
        else:
            val = result.stdout.strip().lower()
            require(val in ('0','1','true','false','yes','no'), 'Unexpected setting type for ' + key)
            values[key] = val in ('1','true','yes')
    return values


def validate_prefs(values):
    require(isinstance(values, dict) and set(values) == set(ON + OFF), 'Incomplete preference backup')
    require(all(v is None or type(v) is bool for v in values.values()), 'Invalid preference value')


def write_prefs(values):
    validate_prefs(values)
    current = read_prefs()
    for key, value in values.items():
        if current[key] == value:
            continue
        args = ['delete',DOMAIN,key] if value is None else ['write',DOMAIN,key,'-bool',str(value).lower()]
        subprocess.run(['defaults'] + args, check=True)
    require(read_prefs() == values, 'Preference verification failed')


def compile_tweak(removing=False):
    # A named build also refreshes the catalog after the source is removed.
    # It does not rebuild other local projects.
    subprocess.run([str(TOOL), 'local', 'build', 'ArcLook'], check=True)
    items = json.loads((HOME / 'local-state.json').read_text())['items']
    target = next((x for x in items if x['id'] == 'ArcLook'), {})
    if removing:
        require(not target, 'Stale ArcLook registration. Rebuild local tweaks before launching Dia.')
        return
    keys = {p['key'] for p in target.get('patches', [])}
    require(target.get('status') in ('ready','loaded') and set(FEATURES) <= keys,
            'Build did not register all six ArcLook features')


def inventory(root):
    if not root.exists():
        return {}
    require(root.is_dir() and not root.is_symlink(), 'Expected a local folder')
    files = {}
    for path in root.rglob('*'):
        require(not path.is_symlink() and (path.is_dir() or path.is_file()), 'Unexpected link or special file')
        if path.is_file():
            files[str(path.relative_to(root))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return files


def plan():
    current = read_prefs()
    print('Proposed setting changes')
    changes = 0
    for key in ON + OFF:
        desired = key in ON
        if current[key] != desired:
            changes += 1
            previous = {True:'on',False:'off',None:'default'}[current[key]]
            print('  ', key, previous, '→', 'on' if desired else 'off')
    existing = inventory(DEST)
    changed = [f for f in SOURCES if hashlib.sha256((ROOT / f).read_bytes()).hexdigest() != existing.get(f)]
    print(len(changed), 'source files to update,', changes, 'settings to change.')
    extras = set(existing) - set(SOURCES)
    if extras:
        print(len(extras), 'additional files would move to the recovery point.')
    print('No changes made.')


def save_theme(folder):
    live = HOME / 'arc-themes.json'
    require(not live.is_symlink(), 'Unexpected link in theme path')
    if not live.exists():
        return None
    require(live.is_file(), 'Expected a theme file')
    data = live.read_bytes()
    (folder / 'theme.json').write_bytes(data)
    return hashlib.sha256(data).hexdigest()


def set_theme(data):
    live = HOME / 'arc-themes.json'
    require(not live.is_symlink(), 'Unexpected link in theme path')
    if data is None:
        live.unlink(missing_ok=True)
        return
    with tempfile.NamedTemporaryFile(dir=HOME, delete=False) as out:
        out.write(data)
    os.replace(out.name, live)


def snapshot(include_theme=False):
    SNAPSHOTS.mkdir(mode=0o700, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix=time.strftime('%Y%m%d-%H%M%S-'), dir=SNAPSHOTS))
    values = read_prefs()
    manifest = inventory(DEST)
    if DEST.exists():
        shutil.copytree(DEST, folder / 'source', symlinks=True)
        require(inventory(folder / 'source') == manifest, 'Backup validation failed')
    meta = dict(settings=values, source=DEST.exists(), files=manifest)
    if include_theme:
        meta['theme'] = save_theme(folder)
    (folder / 'settings.json').write_text(json.dumps(meta))
    return folder


def swap(source):
    # Keep the last copy intact until the replacement is fully staged.
    with tempfile.TemporaryDirectory(dir=HOME) as tmp:
        staging = Path(tmp) / 'new'
        previous = Path(tmp) / 'previous'
        if source:
            shutil.copytree(source, staging, symlinks=True)
        if DEST.exists():
            DEST.rename(previous)
        try:
            if source:
                staging.rename(DEST)
        except BaseException:
            if previous.exists():
                previous.rename(DEST)
            raise


def validate_backup(folder):
    require(not (folder / 'settings.json').is_symlink(), 'Unexpected link in backup')
    meta = json.loads((folder / 'settings.json').read_text())
    validate_prefs(meta['settings'])
    require(type(meta['source']) is bool, 'Invalid rollback metadata')
    source = folder / 'source' if meta['source'] else None
    require(not source or source.is_dir(), 'Snapshot source missing')
    if source:
        require(inventory(source) == meta['files'], 'Recovery files have changed')
    theme = None
    if meta.get('theme') is not None:
        saved = folder / 'theme.json'
        require(saved.is_file() and not saved.is_symlink(), 'Theme backup missing')
        theme = saved.read_bytes()
        require(hashlib.sha256(theme).hexdigest() == meta['theme'], 'Theme backup changed')
    return meta, source, theme


def restore(folder):
    meta, source, theme = validate_backup(folder)
    swap(source)
    if 'theme' in meta:
        set_theme(theme)
    write_prefs(meta['settings'])
    compile_tweak(removing=not source)


def apply(action, backup=None, theme_data=None):
    require(not any(k in os.environ for k in ('DIAPATCH_HOME','DIATWEAKS_DOMAIN','DIAPATCH_APP')),
            'Unset DiaTweaks overrides before using the standard preset')
    require(not any(p.is_symlink() for p in (HOME, LOCAL, DEST, SNAPSHOTS)), 'Unexpected symlink in installation path')
    require(DEST.resolve() != ROOT, 'Run from your checkout outside the live tweaks folder')
    LOCAL.mkdir(mode=0o700, exist_ok=True)
    if action == 'restore':
        require(backup and Path(backup).name == backup and backup not in ('.', '..'), 'Use the backup name printed by install')
        folder = SNAPSHOTS / backup
        require(folder.is_dir() and not folder.is_symlink() and (folder / 'settings.json').is_file(), 'Backup not found')
        include_theme = 'theme' in validate_backup(folder)[0]
    else:
        include_theme = theme_data is not None
        extras = [p.name for p in LOCAL.iterdir() if not p.name.startswith('.') and p.name not in ('ArcLook','README.md')]
        menu = LOCAL / 'ArcMenuName.m'
        if ('ArcMenuName.m' in extras and not menu.is_symlink() and menu.is_file()
                and menu.read_bytes() == (ROOT / 'branding/ArcMenuName.m').read_bytes()):
            extras.remove('ArcMenuName.m')
        require(not extras or read_prefs()['localTweaks'] is True,
                'Review and enable your other local tweaks in Dia before applying this preset.')
    previous = snapshot(include_theme)
    print('Recovery point:', previous.name, flush=True)
    try:
        if action == 'restore':
            restore(folder)
        else:
            with tempfile.TemporaryDirectory(dir=HOME) as tmp:
                for f in SOURCES:
                    shutil.copy2(ROOT / f, Path(tmp) / f)
                swap(Path(tmp))
            compile_tweak()
            if include_theme:
                set_theme(theme_data)
            write_prefs({k:k in ON for k in ON + OFF})
    except BaseException:
        print('Applying previous files and preferences.', file=sys.stderr)
        restore(previous)
        raise
    print('Done. Open Dia to verify.')
    return previous.name


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('doctor','plan','install','restore'), nargs='?', default='doctor')
    parser.add_argument('backup', nargs='?')
    args = parser.parse_args()
    require(platform.system() == 'Darwin', 'This installer requires macOS.')
    require(os.geteuid() != 0, 'Run as your normal account, without sudo.')
    if args.action == 'plan':
        plan()
        return 0
    if args.action == 'doctor':
        passed = True
        for ok, label in checks():
            print('✓' if ok else '×', label)
            passed &= bool(ok)
        return 0 if passed else 1
    transaction(args.action, args.backup)
    return 0


def transaction(action, backup=None, theme_data=None):
    require(action in ('install','restore'), 'Unknown setup action')
    # Only one installer may own the live directory at once.
    require(not HOME.is_symlink(), 'Unexpected symlink in installation path')
    fd = os.open(HOME / '.arclook.lock', os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for idx, (ok, label) in enumerate(checks()):
            # Allow rollback even in safe mode or with an incomplete checkout.
            if action == 'restore' and idx in (4,5,6):
                continue
            require(ok, 'Unmet requirement — ' + label)
        return apply(action, backup, theme_data)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, RuntimeError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit('ArcLook stopped. ' + str(error))

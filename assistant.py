#!/usr/bin/env python3
"""Local helper for ArcLook Setup. Run with Apple's Python in isolated mode."""
import argparse
from contextlib import redirect_stdout
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import arclook as preset
import arcbridge as bridge
from arclook import require

VERSION = 'v1.2.5'
DIGEST = 'fdfec084cd68110ae47a9694de974d005dcd2a11217b4d52a1f42502ddd76379'
RELEASE = 'https://github.com/JaceThings/DiaTweaks/releases/download/' + VERSION + '/DiaTweaks.zip'
BUNDLE = 'company.thebrowser.dia'
STATE = preset.BASE / 'ArcLook Setup'
PROGRESS = sys.stdout
OFFICIAL = Path('/Applications/Dia.app')


def emit(**message):
    print(json.dumps(message), file=PROGRESS, flush=True)


def step(message):
    emit(progress=message)


def info(path):
    try:
        value = plistlib.loads((path / 'Contents/Info.plist').read_bytes())
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError, plistlib.InvalidFileException):
        return {}


def application():
    if (preset.HOME / 'dia-app').is_file():
        return preset.app_path()
    user = Path.home() / 'Applications/Dia.app'
    return user if not OFFICIAL.exists() and user.exists() else OFFICIAL


def closed():
    result = subprocess.run(['/usr/bin/pgrep','-x','Dia'], capture_output=True)
    require(result.returncode in (0, 1), 'macOS could not check whether Dia is open. Try again in a normal Mac session.')
    require(result.returncode == 1, 'Quit Dia with Command-Q. Your tabs will stay in Dia. Then try again.')


def current():
    app = application()
    metadata = info(app)
    is_dia = metadata.get('CFBundleIdentifier') == BUNDLE
    tool = preset.TOOL.is_file() and not preset.TOOL.is_symlink() and os.access(preset.TOOL, os.X_OK)
    patched = is_dia and metadata.get('DiaPatches') is True
    # Source files can be staged before Dia is patched. They do not show
    # that the six features actually compiled, or that a browser loaded them.
    activation = None
    if patched and (preset.DEST / 'ArcLook.h').is_file():
        try:
            catalog = json.loads((preset.HOME / 'local-state.json').read_bytes())
            activation = next((item['status'] for item in catalog['items']
                               if item.get('id') == 'ArcLook' and item.get('status') in ('ready', 'loaded')
                               and set(preset.FEATURES) <= {p['key'] for p in item['patches']}), None)
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            pass
    return dict(dia=str(app) if is_dia else '', version=str(metadata.get('CFBundleShortVersionString','')),
                patched=patched, tool=tool, sidebar=bridge.SIDEBAR.is_file(),
                archive=bridge.ARCHIVE.is_file(), points=points(), installed=activation is not None,
                activation=activation)


def points():
    base = preset.SNAPSHOTS
    if not base.is_dir() or base.is_symlink():
        return []
    folders = [p for p in base.iterdir() if re.fullmatch(r'\d{8}-\d{6}-[\w-]+',p.name)
               and p.is_dir() and not p.is_symlink() and (p/'settings.json').is_file()]
    return [p.name for p in sorted(folders, key=lambda f:f.stat().st_mtime_ns, reverse=True)]


def fetch(path):
    result = subprocess.run(['/usr/bin/curl','-q','--fail','--silent','--show-error','--location',
        '--proto','=https','--proto-redir','=https','--connect-timeout','12','--max-time','150',
        '--max-filesize','67108864','--retry','1','--output',str(path),RELEASE], capture_output=True)
    require(result.returncode == 0, 'Could not download DiaTweaks 1.2.5 from GitHub. Check your connection and try again.')


def unpack(archive, root):
    require(hashlib.sha256(archive.read_bytes()).hexdigest() == DIGEST,
            'The DiaTweaks download failed verification. No files from it were installed.')
    names = {'diatweaks','diapatch','DiaPatches.dylib','patches.json','app-icons/icons.plist'}
    with zipfile.ZipFile(archive) as z:
        require(names <= set(z.namelist()), 'Incomplete DiaTweaks release')
        for item in z.infolist():
            name = item.filename
            if name == 'app-icons/':
                continue
            require((name in names or re.fullmatch(r'app-icons/\w+\.(png|car)',name))
                    and not stat.S_ISLNK(item.external_attr >> 16), 'Unexpected file in DiaTweaks')
            binary = name in ('diapatch','diatweaks')
            target = root / 'bin' / name if binary else root / name
            target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            with target.open('xb') as out:
                out.write(z.read(item))
            target.chmod(0o700 if binary else 0o600)
    (root/'release.plist').write_bytes(plistlib.dumps(dict(tag=VERSION,digest='sha256:'+DIGEST)))


def install_tools():
    # Never merge a download with a pre-existing installation.
    home = preset.HOME
    require(not home.exists() and not home.is_symlink(), 'DiaPatches already exists. Finish or repair DiaTweaks first.')
    with tempfile.TemporaryDirectory(dir=home.parent) as folder:
        temp = Path(folder)
        archive, staged = temp/'release.zip', temp/'package'
        step('Downloading DiaTweaks 1.2.5 from GitHub…')
        fetch(archive)
        step('Checking every byte against the pinned release…')
        unpack(archive, staged)
        closed()
        require(not home.exists() and not home.is_symlink(), 'Another DiaTweaks installation just appeared. Try again.')
        staged.rename(home)


def verify_dia(app):
    require(app.is_absolute() and app.is_dir() and not app.is_symlink() and info(app).get('CFBundleIdentifier') == BUNDLE,
            'Put Dia in Applications and open it once before continuing.')
    requirement = '=anchor apple generic and certificate leaf[subject.OU] = "S6N382Y83G"'
    signed = subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict','-R',requirement,str(app)],capture_output=True)
    require(signed.returncode == 0, 'Dia could not be verified. Get a fresh copy from diabrowser.com and try again.')
    accepted = subprocess.run(['/usr/sbin/spctl','--assess','--type','execute',str(app)],capture_output=True)
    require(accepted.returncode == 0, 'macOS could not verify this Dia app. Reinstall the official version first.')


def tool(action, app):
    closed()
    require(action in ('install','uninstall') and not preset.TOOL.is_symlink() and preset.TOOL.is_file(),
            'DiaTweaks is missing or has moved.')
    subprocess.run([str(preset.TOOL),action], env=dict(os.environ,DIAPATCH_APP=str(app)),
                   stdout=sys.stderr,check=True)


def location_checks():
    home = preset.HOME
    for part in (home,home/'bin',preset.TOOL,home/'dia-app',preset.LOCAL,preset.DEST,
                 home/'DiaPatches.dylib',preset.SNAPSHOTS,home/'pristine',home/'staged',STATE):
        require(not part.is_symlink(), 'Found an unexpected linked folder or file in the installation. Review DiaTweaks first.')
    for item in ('Dia.app','DiaTweaks'):
        require(not (home/'staged'/item).exists(),'Finish the pending software update in Dia before continuing.')


def validate_local_sources():
    # DiaTweaks can compile other projects during its first install.
    if not preset.LOCAL.exists():
        return
    for item in preset.LOCAL.iterdir():
        if item.name in ('.DS_Store','README.md') and item.is_file() and not item.is_symlink():
            continue
        if item == preset.DEST:
            require(set(preset.inventory(item)) <= set(preset.SOURCES),
                    'Review extra files in the existing ArcLook folder before patching Dia.')
            continue
        if (item.name == 'ArcMenuName.m' and item.is_file() and not item.is_symlink()
                and item.read_bytes() == (preset.ROOT/'branding/ArcMenuName.m').read_bytes()):
            continue
        raise RuntimeError('Other local tweaks were found. Review them and install DiaTweaks separately first.')


def theme_bytes():
    themes, _, stats = bridge.parse(json.loads(bridge.SIDEBAR.read_bytes()))
    require(not stats.get('duplicate_space_names'), 'Two spaces share a name. Uncheck colors or rename a space in Arc.')
    require(any(themes.values()), 'No compatible colors or icons found. Uncheck colors to continue.')
    return json.dumps(themes, ensure_ascii=False,indent=2).encode()


def setup(use_theme, expected):
    location_checks()
    state = current()
    app = application()
    mode = 'patched' if state['patched'] else 'staged' if state['tool'] else 'fresh'
    require(mode == expected, 'The installation changed. Check your Mac again before continuing.')
    require(state['dia'] and app.is_absolute() and not app.is_symlink(), 'Install Dia in Applications first.')
    require(all((preset.ROOT/f).is_file() and not (preset.ROOT/f).is_symlink() for f in preset.SOURCES),
            'Setup files are missing. Download the full project again.')
    require(not state['patched'] or state['tool'], 'Repair DiaTweaks first. The current Dia app is already modified.')
    closed()
    data = theme_bytes() if use_theme else None
    if not state['patched']:
        step('Verifying the official Dia app…')
        verify_dia(app)
        validate_local_sources()
        require(os.access(app.parent,os.W_OK), 'You need write access to the folder containing Dia.')
        if not state['tool']:
            install_tools()
    try:
        if not state['patched']:
            step('Saving the official Dia app and installing DiaTweaks…')
            tool('install', app)
            require(info(app).get('DiaPatches') is True, 'DiaTweaks did not finish installing. Quit Dia and check its update settings.')
        step('Saving your settings and building all six ArcLook features…')
        closed()
        point = preset.transaction('install',theme_data=data)
    except Exception as error:
        if not state['patched'] and info(app).get('DiaPatches') is True:
            step('Returning to the official Dia app…')
            try:
                revert_official(app)
            except Exception as restore_error:
                raise RuntimeError('Setup stopped and could not restore Dia. Keep Dia closed and use the DiaTweaks Restore instructions.') from restore_error
            raise RuntimeError('ArcLook could not finish. Official Dia was restored. Check the setup guide before retrying.') from error
        raise
    return dict(point=point, dia=str(app))


def revert_official(app):
    location_checks()
    closed()
    require(info(app).get('CFBundleIdentifier') == BUNDLE and info(app).get('DiaPatches') is True,
            'Expected a DiaTweaks installation.')
    verify_dia(preset.HOME/'pristine/Dia.app')
    tool('uninstall',app)
    verify_dia(app)


def export_local(archive):
    root = STATE / 'Recovery'
    require(not STATE.is_symlink() and not root.is_symlink(),'Unexpected linked recovery folder')
    root.mkdir(mode=0o700,parents=True,exist_ok=True)
    source = bridge.ARCHIVE if archive else bridge.SIDEBAR
    private = Path(tempfile.mkdtemp(prefix='Archive-' if archive else 'Sidebar-',dir=root))
    destination = private/'Bookmarks'
    counts = bridge.export(source, destination, archive)
    return dict(folder=str(destination), links=counts.get('tabs',0), skipped=counts.get('skipped_links',0))


def main():
    os.umask(0o077)
    cli = argparse.ArgumentParser()
    cli.add_argument('action',choices=('status','sidebar','archive','install','undo','official'))
    cli.add_argument('--confirmed',action='store_true')
    cli.add_argument('--colors',action='store_true')
    cli.add_argument('--mode',choices=('fresh','staged','patched'))
    cli.add_argument('--point')
    args=cli.parse_args()
    require(platform.system()=='Darwin' and os.geteuid()!=0, 'Open Setup from your normal Mac account.')
    if args.action=='status':
        return current()
    if args.action in ('sidebar','archive'):
        return export_local(args.action=='archive')
    require(args.confirmed, 'Review and confirm the changes in ArcLook Setup first.')
    require(platform.machine()=='arm64' and int(platform.mac_ver()[0].split('.')[0])>=14, 'Requires macOS 14 or later on Apple silicon.')
    location_checks()
    STATE.mkdir(mode=0o700,exist_ok=True)
    fd=os.open(STATE/'setup.lock', os.O_WRONLY|os.O_CREAT|os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd,'a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if args.action=='install':
            return setup(args.colors,args.mode)
        if args.action=='official':
            revert_official(application())
            return {}
        require(args.point in points(),'Choose a saved recovery point.')
        closed()
        return dict(point=preset.transaction('restore',args.point))


if __name__ == '__main__':
    try:
        with redirect_stdout(sys.stderr):
            result=main()
        emit(result=result)
    except Exception as e:
        if isinstance(e, RuntimeError): reason=str(e)
        elif isinstance(e, BlockingIOError): reason='Another setup is running. Let it finish first.'
        elif isinstance(e, PermissionError): reason='macOS denied access. Check that your files are available and try again.'
        elif isinstance(e, subprocess.CalledProcessError): reason='DiaTweaks could not complete this step. Check the setup guide before retrying.'
        elif isinstance(e, (ValueError,KeyError,TypeError)): reason='Could not read this file. Check the format or leave colors off.'
        else: reason='Setup stopped. Check free space, folder permissions and the setup guide.'
        emit(error=reason)
        sys.exit(1)

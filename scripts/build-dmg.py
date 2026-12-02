"""Build and verify the drag-to-Applications DMG without Finder automation."""
import os
import platform
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "shared/dmg"))
from layout import finder_layout, render_background

import dmgbuild

root = Path(__file__).resolve().parent.parent
app = Path(sys.argv[1]).resolve()
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == 'io.github.hoonably.talk-zero'
version = info['CFBundleShortVersionString']
assert all(part.isdigit() for part in version.split('.'))
output_dir = Path(os.environ.get("APP_INSTALLER_OUTPUT_DIR", root / "dist"))
output = output_dir / f'Talk-Zero-v{version}-macos-{platform.machine()}.dmg'
output.parent.mkdir(exist_ok=True)
# Assemble outside synced folders; replace the output only after verification.
with tempfile.TemporaryDirectory(prefix='talk-zero-dmg-') as td:
    temp=Path(td)
    # Copy without Finder decoration metadata injected by file providers.
    # Verify this exact snapshot, which is the app shipped in the image.
    clean_app=temp/'payload'/app.name
    clean_app.parent.mkdir()
    subprocess.run(['ditto','--norsrc','--noextattr',str(app),str(clean_app)],check=True)
    app=clean_app
    subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
    background=temp/'background.tiff'
    render_background(background, "talk-zero")
    image=temp/output.name
    dmgbuild.build_dmg(str(image),'Install Talk Zero',settings={
        'format':'UDZO','filesystem':'HFS+',
        'files':[str(app)],'symlinks':{'Applications':'/Applications'},
        "background": str(background),
        **finder_layout(app.name),
        'show_status_bar':False,'show_pathbar':False,'show_toolbar':False,'show_sidebar':False,
        'default_view':'icon-view','include_icon_view_settings':True,'include_list_view_settings':False,
        'grid_spacing':90,'show_icon_preview':True,
    },lookForHiDPI=False)
    subprocess.run(['hdiutil','verify',str(image)],check=True)
    mount=temp/'mounted';mount.mkdir()
    subprocess.run(['hdiutil','attach','-readonly','-nobrowse','-noautoopen','-mountpoint',str(mount),str(image)],check=True,stdout=subprocess.DEVNULL)
    try:
        assert (mount/'Applications').is_symlink()
        assert os.readlink(mount/'Applications')=='/Applications'
        subprocess.run(['codesign','--verify','--deep','--strict',str(mount/app.name)],check=True)
        assert (mount/'.DS_Store').exists()
    finally:
        subprocess.run(['hdiutil','detach',str(mount)],check=True,stdout=subprocess.DEVNULL)
    # Copy via an adjacent temporary file so an existing artifact is retained
    # if creating or validating the replacement fails.
    pending=output.with_suffix('.dmg.pending')
    import shutil
    shutil.copyfile(image,pending)
    os.replace(pending,output)
print(f'DMG ready: {output}')

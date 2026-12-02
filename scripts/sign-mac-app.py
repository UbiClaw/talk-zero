"""Sign Talk Zero with the same pinned certificate locally and in CI."""
import argparse
from pathlib import Path
import subprocess

from persistent_signing import ROOT, identity, verify_app


def sign(app, *, production=False):
    framework = app / 'Contents/Frameworks/Sparkle.framework'
    if framework.is_dir():
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(framework)], check=True)
    with identity() as (fingerprint, keychain):
        command = ['codesign', '--force', '--sign', fingerprint, '--keychain', str(keychain), '--timestamp=none']
        if production:
            command += ['--entitlements', str(ROOT / 'macos/Resources/Release.entitlements')]
        subprocess.run([*command, str(app)], check=True)
    return verify_app(app)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('--production', action='store_true')
    args = parser.parse_args()
    sign(args.app.resolve(), production=args.production)

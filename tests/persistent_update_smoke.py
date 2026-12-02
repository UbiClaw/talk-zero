"""Verify the real App Management preflight across a disposable Sparkle update.

The fixtures use a fresh bundle ID and the production permission code. They
never inspect or open the user's Talk Zero or KakaoTalk installations.
"""
import argparse
from contextlib import contextmanager
import functools
import http.server
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from persistent_signing import ROOT, metadata, verify_app


def run(*arguments):
    result = subprocess.run([str(arg) for arg in arguments], capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f'{Path(arguments[0]).name}: {result.stdout}{result.stderr}')
    return result.stdout + result.stderr


@contextmanager
def local_feed(directory):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f'http://127.0.0.1:{server.server_port}/'
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


def sign(app):
    run(sys.executable, '-B', ROOT / 'scripts/sign-mac-app.py', app)


def requirement(app):
    return re.search(r'(?:# )?designated => (.+)', run('codesign', '-d', '-r-', app))[1]


def cdhash(app):
    return re.search(r'^CDHash=([a-f0-9]+)$', run('codesign', '-dvvv', app), re.M)[1]


def copy_legacy(installer, destination, cfg):
    public_feed = ROOT / 'tests/fixtures/legacy-appcast.xml'
    run('swift', ROOT / 'scripts/verify-update.swift', ROOT / cfg['public_key_file'], public_feed, installer)
    mounted = plistlib.loads(subprocess.check_output(
        ['hdiutil', 'attach', '-readonly', '-nobrowse', '-plist', str(installer)], stderr=subprocess.DEVNULL))
    volume, = [entry['mount-point'] for entry in mounted['system-entities'] if 'mount-point' in entry]
    try:
        run('ditto', Path(volume) / 'Talk Zero.app', destination)
    finally:
        run('hdiutil', 'detach', volume)
    run('codesign', '--verify', '--deep', '--strict', destination)
    old = plistlib.loads((destination / 'Contents/Info.plist').read_bytes())
    assert old['CFBundleShortVersionString'] == '1.0.3' and old['CFBundleVersion'] == '1000007'
    assert old['CFBundleIdentifier'] == cfg['bundle_identifier'] and 'cdhash' in requirement(destination)
    return old


def permission(app, result_path):
    result_path.unlink(missing_ok=True)
    run('open', '-n', '-W', app)
    deadline = time.monotonic() + 10
    while not result_path.exists() and time.monotonic() < deadline:
        time.sleep(.1)
    return json.loads(result_path.read_text())


def exercise(stage, args, base):
    cfg = json.loads((ROOT / 'scripts/release.json').read_text())
    bundle_id = cfg['bundle_identifier'] + '.permission-test.' + uuid.uuid4().hex
    current = stage / 'installed/Talk Zero Permission Test.app'
    future = stage / 'payload' / current.name
    permission_path = stage / 'permission.json'
    stub = stage / 'PermissionFixture.swift'
    stub.write_text("""import Foundation
import Darwin

@main struct PermissionFixture {
    static func main() throws {
        if CommandLine.arguments.dropFirst().first == AppManagementPermission.probeArgument {
            exit(AppManagementPermission.probeCurrentProcess().rawValue)
        }
        let result = AppManagementPermission.check()
        let plist = Bundle.main.infoDictionary!
        let data = try JSONSerialization.data(withJSONObject: [
            "build": plist["CFBundleVersion"] as! String,
            "step_one_complete": result == .allowed,
            "app_management_status": result.rawValue,
        ])
        try data.write(to: URL(fileURLWithPath: plist["PermissionFixtureResult"] as! String), options: .atomic)
    }
}
""")
    binary = stage / 'PermissionFixture'
    run('swiftc', stub, ROOT / 'macos/Sources/TalkZero/AppManagementPermission.swift', '-o', binary)
    old = {}
    framework = args.sparkle_artifacts / 'Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework'
    if args.legacy_installer:
        current.parent.mkdir()
        old = copy_legacy(args.legacy_installer, current, cfg)
        framework = current / 'Contents/Frameworks/Sparkle.framework'
    info = dict(old, CFBundleIdentifier=bundle_id, CFBundleName=current.stem,
                CFBundleDisplayName=current.stem, CFBundlePackageType='APPL',
                CFBundleExecutable=binary.name, LSUIElement=True,
                SUPublicEDKey=(ROOT / cfg['public_key_file']).read_text().strip(),
                SUFeedURL=base+'appcast.xml', SURequireSignedFeed=True,
                SUVerifyUpdateBeforeExtraction=True, SUEnableAutomaticChecks=False,
                SUAutomaticallyUpdate=False, NSAppTransportSecurity={'NSAllowsArbitraryLoads': True},
                NSAppBundlesUsageDescription='Check App Management on a disposable Talk Zero test app.',
                PermissionFixtureResult=str(permission_path))
    before = old.get('CFBundleVersion', '1')
    after = str(max(int(before) + 1, cfg['build']) if args.legacy_installer else int(before) + 1)
    for app, build, version in ((current, before, old.get('CFBundleShortVersionString', '1.0.0')),
                                 (future, after, cfg['version'])):
        executables = app / 'Contents/MacOS'
        executables.mkdir(parents=True, exist_ok=True)
        if app == current and args.legacy_installer:
            (executables / old['CFBundleExecutable']).unlink()
        shutil.copy2(binary, executables / binary.name)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps(dict(
            info, CFBundleVersion=build, CFBundleShortVersionString=version)))
        if app == current and args.legacy_installer:
            run('codesign', '--force', '--sign', '-', app)
        else:
            sign(app)
    old_requirement = requirement(current)
    new_requirement = verify_app(future)
    old_cdhash = cdhash(current)
    assert old_cdhash != cdhash(future)
    if args.legacy_installer:
        assert old_requirement != new_requirement and 'cdhash' in old_requirement
    else:
        assert old_requirement == new_requirement

    feed = stage / 'feed'
    archive = feed / 'next.dmg'
    run('hdiutil', 'create', '-quiet', '-volname', 'Talk Zero Permission Test', '-srcfolder', future.parent,
        '-format', 'UDZO', archive)
    key = args.key or Path.home() / 'Library/Application Support' / cfg['key_directory'] / 'sparkle-private-key'
    run(args.sparkle_artifacts / 'bin/generate_appcast', '--ed-key-file', key, '--download-url-prefix', base,
        '--maximum-versions', '1', '--maximum-deltas', '0', '-o', feed / 'appcast.xml', feed)
    run('swift', ROOT / 'scripts/verify-update.swift', ROOT / cfg['public_key_file'], feed / 'appcast.xml', archive)
    harness = stage / 'Harness.app'
    executable = harness / 'Contents/MacOS/UpdateHarness'
    executable.parent.mkdir(parents=True)
    shutil.copytree(framework, harness / 'Contents/Frameworks/Sparkle.framework', symlinks=True)
    (harness / 'Contents/Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=bundle_id+'.harness', CFBundleExecutable=executable.name,
        CFBundlePackageType='APPL', CFBundleVersion='1', LSBackgroundOnly=True)))
    run('swiftc', '-parse-as-library', '-F', framework.parent, '-framework', 'Sparkle', '-Xlinker',
        '-rpath', '-Xlinker', '@executable_path/../Frameworks', ROOT / 'scripts/ReleaseUpdateHarness.swift', '-o', executable)
    sign(harness)
    result = dict(certificate_sha256=metadata()['certificate_sha256'], initial_build=before,
                  updated_build=after, legacy_adhoc=bool(args.legacy_installer),
                  old_requirement=old_requirement, new_requirement=new_requirement)
    if args.permission:
        initial = permission(current, permission_path)
        assert initial == {'build': before, 'step_one_complete': False, 'app_management_status': 1}, initial
        print('Authorize this disposable app once in System Settings → Privacy & Security → App Management:',
              current.resolve(), flush=True)
        deadline = time.monotonic() + 480
        while time.monotonic() < deadline:
            authorized = permission(current, permission_path)
            if authorized['step_one_complete']:
                break
            time.sleep(3)
        else:
            raise RuntimeError('No initial App Management grant received')
        result.update(before_grant=initial, before_update=authorized)
    marker = stage / 'installed-marker'
    run(executable, current, after, marker)
    assert marker.is_file() and verify_app(current) == new_requirement
    assert cdhash(current) != old_cdhash
    result['sparkle_replacement_verified'] = True
    if args.permission:
        expected = not args.legacy_installer
        actual = permission(current, permission_path)
        assert actual == {'build': after, 'step_one_complete': expected,
                          'app_management_status': 0 if expected else 1}, actual
        result['automatic_check_after_update'] = actual
    print(json.dumps(result, indent=2), flush=True)
    if args.receipt:
        args.receipt.write_text(json.dumps(result, indent=2)+'\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sparkle-artifacts', type=Path, required=True)
    parser.add_argument('--key', type=Path)
    parser.add_argument('--legacy-installer', type=Path)
    parser.add_argument('--permission', action='store_true', help='Wait for one explicit System Settings authorization')
    parser.add_argument('--receipt', type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='release-chain-talk-zero-') as tmp:
        stage = Path(tmp).resolve()
        feed = stage / 'feed'
        feed.mkdir()
        with local_feed(feed) as base:
            exercise(stage, args, base)


if __name__ == '__main__':
    main()

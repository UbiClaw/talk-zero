"""Verify the authenticated command on fixtures without opening an auth prompt."""
import hashlib
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS = Path(__file__).resolve().parents[1] / 'scripts'


def sha(data):
    return hashlib.sha256(data).hexdigest()


@unittest.skipUnless(sys.platform == 'darwin', 'AppleScript requires macOS')
class AdministratorReplaceTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix='talk-zero-auth-test-')
        self.addCleanup(scratch.cleanup)
        root = Path(scratch.name)
        self.compiled = root / 'replace.scpt'
        subprocess.run(['/usr/bin/osacompile', '-o', str(self.compiled),
                        str(TOOLS / 'administrator-replace.applescript')], check=True)
        contents = root / "한글 & user's 앱" / 'KakaoTalk.app' / 'Contents'
        self.target = contents / 'Resources/FSMainViewController.nib'
        self.target.parent.mkdir(parents=True)
        self.info = contents / 'Info.plist'
        self.info.write_bytes(plistlib.dumps({'CFBundleIdentifier': 'com.kakao.KakaoTalkMac'}))
        self.original, self.replacement = b'original fixture', b'replacement fixture'
        self.target.write_bytes(self.original)
        self.source = root / "a source with 'quotes' and spaces.nib"
        self.source.write_bytes(self.replacement)
        self.arguments = [str(self.source), str(self.target), sha(self.original), sha(self.replacement),
                          str(self.info), sha(self.info.read_bytes())]

    def invoke(self, *options):
        # Invoke only the command builder, then exercise the exact resulting
        # command as the test user. No authorization or installed app is used.
        wrapper = '''on run argv
  set helper to load script (POSIX file (item 1 of argv))
  return do shell script (helper's replacementCommand(items 2 thru -1 of argv))
end run
'''
        return subprocess.run(['/usr/bin/osascript', '-', str(self.compiled),
                               (TOOLS / 'atomic-replace.zsh').read_text(), *self.arguments, *options],
                              input=wrapper, text=True, capture_output=True, timeout=10)

    def test_command_handles_quoted_paths_and_replaces_in_one_step(self):
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.read_bytes(), self.replacement)
        self.assertEqual(list(self.target.parent.iterdir()), [self.target])

    def test_permission_check_cleans_stage_without_replacing_target(self):
        inode = self.target.stat().st_ino
        result = self.invoke('check')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertEqual(self.target.stat().st_ino, inode)
        self.assertEqual(list(self.target.parent.iterdir()), [self.target])

    def test_unexpected_target_removal_is_not_treated_as_restore(self):
        self.target.unlink()
        result = self.invoke()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('TALK_ZERO_CONCURRENT_CHANGE', result.stderr)
        self.assertFalse(self.target.exists())

    def test_symlinked_parent_is_rejected(self):
        contents = self.info.parent
        actual = contents.with_name('RealContents')
        contents.rename(actual)
        contents.symlink_to(actual, target_is_directory=True)
        result = self.invoke()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.target.read_bytes(), self.original)

"""Offline transaction tests. No installed app, Finder, or credentials are used."""
import hashlib
import os
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts/patch-layout.zsh'


def sha(data):
    return hashlib.sha256(data).hexdigest()


class PatchSafetyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='ktc-tests-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.app = self.root / '친구 앱 폴더' / 'KakaoTalk.app'
        self.target = self.app / 'Contents/Resources/FSMainViewController.nib'
        self.target.parent.mkdir(parents=True)
        self.info = self.app / 'Contents/Info.plist'
        self.info.write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'com.kakao.KakaoTalkMac',
            'CFBundleShortVersionString': '26.9.0',
            'CFBundleVersion': '2006',
        }))
        original = bytearray((i * 37) % 256 for i in range(20831))
        original[16623], original[16629], original[16632] = 19, 4, 4
        self.original = bytes(original)
        original[16623], original[16629], original[16632] = 8, 3, 3
        self.patched = bytes(original)
        self.target.write_bytes(self.original)
        self.calls = self.root / 'calls.txt'

    def run_tool(self, mode='apply', dry=False, scenario='normal', production=False):
        # Source only exposes functions. Fixture hashes and system actions are
        # replaced inside this test process; the released script has no bypass.
        harness = r'''
source "$1"
if [[ "$9" != production ]]; then
  KTC_TEST_ORIGINAL_SHA="$2"
  KTC_TEST_PATCHED_SHA="$3"
  functions[ktc_real_catalog_value]="$functions[ktc_catalog_value]"
  ktc_catalog_value() {
    case "$1" in
      OriginalSHA256) print -r -- "$KTC_TEST_ORIGINAL_SHA" ;;
      PatchedSHA256) print -r -- "$KTC_TEST_PATCHED_SHA" ;;
      *) ktc_real_catalog_value "$@" ;;
    esac
  }
fi
KTC_BACKUP_ROOT="$4/backups"
TMPDIR="$4/"
KTC_TEST_CALLS="$4/calls.txt"
KTC_TEST_SCENARIO="$8"
functions[ktc_real_replace]="$functions[ktc_replace_verified]"
ktc_is_running() { return 1; }
if [[ "$KTC_TEST_SCENARIO" == owner-required ]]; then
  ktc_prepare_layout_owner() {
    print ownership >> "$KTC_TEST_CALLS"
    print -u2 'TALK_ZERO_OWNER_CHANGE_REQUIRED:'
    return 77
  }
fi
if [[ "$KTC_TEST_SCENARIO" == preflight ]]; then
  ktc_prepare() { print -u2 'preflight staged files'; return 1; }
fi
ktc_open_app() {
  print reopen >> "$KTC_TEST_CALLS"
  [[ "$KTC_TEST_SCENARIO" != open-failed ]]
}
ktc_quit_if_running() {
  print quit >> "$KTC_TEST_CALLS"
  if [[ "$KTC_TEST_SCENARIO" == update ]]; then
    print 'updated app resource' > "$KTC_TARGET"
  fi
  KTC_WAS_RUNNING=0
  return 0
}
ktc_replace_verified() {
  print copy >> "$KTC_TEST_CALLS"
  if [[ "$KTC_TEST_SCENARIO" == atomic || "$KTC_TEST_SCENARIO" == preflight ]]; then ktc_real_replace "$@"; return $?; fi
  if [[ "$KTC_TEST_SCENARIO" == denied ]]; then return 1; fi
  if [[ "$KTC_TEST_SCENARIO" == concurrent-missing ]]; then
    /bin/mv "$KTC_TARGET" "$KTC_STAGE/before/concurrent.nib"
    print -u2 'TALK_ZERO_CONCURRENT_CHANGE: resource changed during Finder authentication'
    return 1
  fi
  if [[ "$KTC_TEST_SCENARIO" == corrupt && "$1" == */after/* ]]; then
    print 'unrecognized resource change' > "$KTC_TARGET"
    return 1
  fi
  if [[ "$KTC_TEST_SCENARIO" == partial || "$KTC_TEST_SCENARIO" == partial-denied || "$KTC_TEST_SCENARIO" == missing ]]; then
    if [[ "$1" == */after/* ]]; then
      if [[ "$KTC_TEST_SCENARIO" == missing ]]; then
        /bin/mv "$KTC_TARGET" "$KTC_STAGE/before/interrupted.nib"
      else
        /bin/cp "$KTC_BACKUP" "$KTC_TARGET"
        /usr/bin/printf '\010' | /bin/dd of="$KTC_TARGET" bs=1 seek=16623 conv=notrunc 2>/dev/null
      fi
      return 1
    fi
    [[ "$KTC_TEST_SCENARIO" != partial-denied ]] || return 1
  fi
  /bin/cp "$1" "$KTC_TARGET"
  [[ "$KTC_TEST_SCENARIO" != reported-error ]]
}
trap ktc_cleanup EXIT
if [[ "$KTC_TEST_SCENARIO" == open-failed || "$KTC_TEST_SCENARIO" == open-after ]]; then
  ktc_main "--$6" --app "$5" --open-after
elif [[ "$7" == 1 ]]; then
  ktc_main "--$6" --app "$5" --dry-run
else
  ktc_main "--$6" --app "$5"
fi
'''
        return subprocess.run([
            '/bin/zsh', '-c', harness, 'ktc-test', str(SCRIPT),
            sha(self.original), sha(self.patched), str(self.root),
            str(self.app), mode, '1' if dry else '0', scenario,
            'production' if production else 'fixture',
        ], capture_output=True, text=True)

    def count(self, action):
        return self.calls.read_text().splitlines().count(action) if self.calls.exists() else 0

    def test_apply_and_restore_exact_roundtrip_with_one_copy_each(self):
        applied = self.run_tool()
        self.assertEqual(applied.returncode, 0, applied.stderr)
        self.assertEqual(self.target.read_bytes(), self.patched)
        self.assertEqual(self.count('copy'), 1)
        backup = self.root / 'backups' / sha(self.original) / self.target.name
        self.assertEqual(backup.read_bytes(), self.original)
        restored = self.run_tool('restore')
        self.assertEqual(restored.returncode, 0, restored.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertEqual(self.count('copy'), 2)

    def test_new_build_uses_its_own_offsets_and_restores_exactly(self):
        info = plistlib.loads(self.info.read_bytes())
        info.update(CFBundleShortVersionString='26.10.0', CFBundleVersion='2010')
        self.info.write_bytes(plistlib.dumps(info))
        original = bytearray(self.original)
        original[16683], original[16689], original[16692] = 19, 4, 4
        self.original = bytes(original)
        original[16683], original[16689], original[16692] = 8, 3, 3
        self.patched = bytes(original)
        self.target.write_bytes(self.original)

        result = self.run_tool(scenario='atomic')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.read_bytes(), self.patched)
        result = self.run_tool('restore', scenario='atomic')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_duplicate_apply_never_copies_or_quits(self):
        self.target.write_bytes(self.patched)
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.count('copy'), 0)
        self.assertEqual(self.count('quit'), 0)
        self.assertFalse((self.root / 'backups').exists())

    def test_duplicate_restore_never_copies_or_quits(self):
        result = self.run_tool('restore')
        self.assertEqual(result.returncode, 0)
        self.assertEqual(self.count('copy'), 0)
        self.assertEqual(self.count('quit'), 0)

    def test_status_has_no_side_effects(self):
        result = self.run_tool('status')
        self.assertEqual(result.returncode, 0)
        self.assertFalse(self.calls.exists())
        self.assertFalse((self.root / 'backups').exists())
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_dry_run_prepares_both_directions_without_copy_or_quit(self):
        for mode, current in [('apply', self.original), ('restore', self.patched)]:
            self.target.write_bytes(current)
            result = self.run_tool(mode, dry=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.target.read_bytes(), current)
        self.assertFalse(self.calls.exists())
        self.assertFalse((self.root / 'backups').exists())
        self.assertFalse(list(self.root.glob('talk-zero.*')))

    def test_unknown_resource_stops_before_permissions(self):
        self.target.write_bytes(b'new version')
        result = self.run_tool()
        self.assertEqual(result.returncode, 2)
        self.assertFalse(self.calls.exists())
        self.assertEqual(self.target.read_bytes(), b'new version')

    def test_production_hashes_reject_synthetic_resource(self):
        result = self.run_tool(production=True)
        self.assertEqual(result.returncode, 2)
        self.assertFalse(self.calls.exists())
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_denied_copy_is_not_retried(self):
        result = self.run_tool(scenario='denied')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.count('copy'), 1)
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_required_ownership_keeps_running_app_and_original_contents(self):
        result = self.run_tool(scenario='owner-required')
        self.assertEqual(result.returncode, 77, result.stderr)
        self.assertIn('TALK_ZERO_OWNER_CHANGE_REQUIRED:', result.stderr)
        self.assertEqual(self.calls.read_text().splitlines(), ['ownership'])
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertFalse((self.root / 'backups').exists())

    def test_failed_open_keeps_verified_patch_until_manual_restore(self):
        result = self.run_tool(scenario='open-failed')
        self.assertEqual(result.returncode, 1)
        self.assertIn('카카오톡을 자동으로 열지 못했습니다.', result.stderr)
        self.assertEqual(self.calls.read_text().splitlines(), ['quit', 'copy', 'reopen'])
        self.assertEqual(self.target.read_bytes(), self.patched)

        restored = self.run_tool('restore', scenario='open-after')
        self.assertEqual(restored.returncode, 0, restored.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertEqual(self.calls.read_text().splitlines()[-3:], ['quit', 'copy', 'reopen'])

    def test_authentication_failure_can_be_retried_without_resetting_files(self):
        denied = self.run_tool(scenario='denied')
        self.assertEqual(denied.returncode, 1)
        self.assertEqual(self.target.read_bytes(), self.original)
        retried = self.run_tool(scenario='atomic')
        self.assertEqual(retried.returncode, 0, retried.stderr)
        self.assertEqual(self.target.read_bytes(), self.patched)
        self.assertEqual(self.count('copy'), 2)

    def test_real_atomic_apply_and_restore(self):
        for mode, expected in [('apply', self.patched), ('restore', self.original)]:
            result = self.run_tool(mode, scenario='atomic')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(self.target.read_bytes(), expected)
            self.assertFalse(list(self.target.parent.glob('.talk-zero.*')))

    def test_permission_check_does_not_change_layout_or_prompt_for_an_admin(self):
        before = self.target.parent.stat().st_mtime_ns
        for value in (self.original, self.patched):
            with self.subTest(value=sha(value)):
                self.target.write_bytes(value)
                checked = self.run_tool('check-permissions', scenario='preflight')
                self.assertEqual(checked.returncode, 0, checked.stderr)
                self.assertEqual(self.target.read_bytes(), value)
        self.target.write_bytes(self.original)
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertEqual(self.target.parent.stat().st_mtime_ns, before)
        self.assertFalse(list(self.target.parent.glob('.talk-zero.*')))
        if os.geteuid() != 0:
            self.addCleanup(self.target.parent.chmod, 0o755)
            self.target.chmod(0o444)
            self.target.parent.chmod(0o555)
            for _ in range(2):
                protected = self.run_tool('check-permissions', scenario='atomic')
                self.assertEqual(protected.returncode, 1, protected.stderr)
                self.assertNotIn('TALK_ZERO_OWNER_CHANGE_REQUIRED:', protected.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertEqual(self.count('quit'), 0)
        self.assertFalse((self.root / 'backups').exists())

    def test_atomic_write_failure_keeps_the_original(self):
        if os.geteuid() == 0:
            self.skipTest('Permission check requires a non-root user')
        source = self.root / 'replacement.nib'
        source.write_bytes(self.patched)
        self.target.parent.chmod(0o555)
        try:
            result = subprocess.run([
                '/bin/zsh', str(SCRIPT.with_name('atomic-replace.zsh')),
                str(source), str(self.target), sha(self.original), sha(self.patched),
                str(self.info), sha(self.info.read_bytes()),
            ], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(self.target.read_bytes(), self.original)
            self.assertFalse(list(self.target.parent.glob('.talk-zero.*')))
        finally:
            self.target.parent.chmod(0o755)

    def test_atomic_replacement_rejects_changed_app_after_authentication(self):
        source = self.root / 'replacement.nib'
        source.write_bytes(self.patched)
        previous_info = sha(self.info.read_bytes())
        self.info.write_bytes(self.info.read_bytes() + b'\n')
        result = subprocess.run([
            '/bin/zsh', str(SCRIPT.with_name('atomic-replace.zsh')),
            str(source), str(self.target), sha(self.original), sha(self.patched),
            str(self.info), previous_info,
        ], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_missing_resource_is_restored_from_verified_backup(self):
        self.assertEqual(self.run_tool(scenario='atomic').returncode, 0)
        self.target.unlink()
        status = self.run_tool('status')
        self.assertEqual(status.returncode, 0, status.stderr)
        self.assertIn('원본 복구', status.stdout)
        denied = self.run_tool('restore', scenario='denied')
        self.assertEqual(denied.returncode, 1)
        self.assertFalse(self.target.exists())
        restored = self.run_tool('restore', scenario='atomic')
        self.assertEqual(restored.returncode, 0, restored.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_missing_resource_does_not_apply_or_trust_bad_backup(self):
        self.assertEqual(self.run_tool().returncode, 0)
        self.target.unlink()
        copies = self.count('copy')
        applied = self.run_tool('apply')
        self.assertNotEqual(applied.returncode, 0)
        self.assertEqual(self.count('copy'), copies)
        backup = self.root / 'backups' / sha(self.original) / self.target.name
        backup.write_bytes(b'corrupt backup')
        restored = self.run_tool('restore')
        self.assertNotEqual(restored.returncode, 0)
        self.assertEqual(self.count('copy'), copies)
        self.assertFalse(self.target.exists())

    def test_known_partial_write_restores_but_other_corruption_is_rejected(self):
        self.assertEqual(self.run_tool().returncode, 0)
        partial = bytearray(self.patched)
        partial[16629] = 4
        self.target.write_bytes(partial)
        state = self.run_tool('status')
        self.assertEqual(state.returncode, 0, state.stderr)
        self.assertIn('원본 복구', state.stdout)
        restored = self.run_tool('restore', scenario='atomic')
        self.assertEqual(restored.returncode, 0, restored.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)
        partial[10] ^= 1
        self.target.write_bytes(partial)
        rejected = self.run_tool('restore')
        self.assertEqual(rejected.returncode, 2)
        self.assertEqual(self.target.read_bytes(), partial)

    def test_symlinked_contents_and_resources_are_rejected(self):
        for folder in [self.app / 'Contents', self.target.parent]:
            with self.subTest(folder=folder.name):
                external = self.root / ('external-' + folder.name)
                folder.rename(external)
                folder.symlink_to(external, target_is_directory=True)
                try:
                    result = self.run_tool()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(self.count('copy'), 0)
                    self.assertEqual(self.target.read_bytes(), self.original)
                finally:
                    folder.unlink()
                    external.rename(folder)

    def test_unknown_resource_change_is_not_overwritten_even_with_unchanged_info(self):
        original_info = self.info.read_bytes()
        result = self.run_tool(scenario='corrupt')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.count('copy'), 1)
        self.assertEqual(self.count('reopen'), 0)
        self.assertEqual(self.info.read_bytes(), original_info)
        self.assertEqual(self.target.read_bytes(), b'unrecognized resource change\n')
        backup = self.root / 'backups' / sha(self.original) / self.target.name
        self.assertEqual(backup.read_bytes(), self.original)

    def test_concurrent_finder_change_never_restores_an_old_backup_into_missing_target(self):
        result = self.run_tool(scenario='concurrent-missing')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.count('copy'), 1)
        self.assertEqual(self.count('reopen'), 0)
        self.assertFalse(self.target.exists())
        backup = self.root / 'backups' / sha(self.original) / self.target.name
        self.assertEqual(backup.read_bytes(), self.original)
        self.assertIn('TALK_ZERO_CONCURRENT_CHANGE', result.stderr)

    def test_only_known_partial_or_missing_resource_is_automatically_recovered(self):
        for scenario in ['partial', 'missing']:
            with self.subTest(scenario=scenario):
                copies = self.count('copy')
                result = self.run_tool(scenario=scenario)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(self.count('copy') - copies, 2)
                self.assertEqual(self.target.read_bytes(), self.original)

    def test_failed_recovery_does_not_recreate_the_prior_partial_resource(self):
        self.assertEqual(self.run_tool().returncode, 0)
        partial = bytearray(self.original)
        partial[16629] = 3
        self.target.write_bytes(partial)
        copies = self.count('copy')
        result = self.run_tool('restore', scenario='partial')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.count('copy') - copies, 2)
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_failed_rollback_keeps_backup_and_does_not_reopen(self):
        result = self.run_tool(scenario='partial-denied')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.count('copy'), 2)
        self.assertEqual(self.count('reopen'), 0)
        partial = bytearray(self.original)
        partial[16623] = 8
        self.assertEqual(self.target.read_bytes(), partial)
        backup = self.root / 'backups' / sha(self.original) / self.target.name
        self.assertEqual(backup.read_bytes(), self.original)
        self.assertIn(str(backup), result.stderr)

    def test_denied_partial_recovery_does_not_reopen_kakao(self):
        self.assertEqual(self.run_tool().returncode, 0)
        partial = bytearray(self.original)
        partial[16623] = 8
        self.target.write_bytes(partial)
        reopens = self.count('reopen')
        result = self.run_tool('restore', scenario='denied')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.count('reopen'), reopens)
        self.assertEqual(self.target.read_bytes(), partial)

    def test_finished_copy_with_reported_error_is_not_repeated(self):
        result = self.run_tool(scenario='reported-error')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.count('copy'), 1)
        self.assertEqual(self.target.read_bytes(), self.patched)

    def test_resource_updated_during_quit_is_not_overwritten(self):
        result = self.run_tool(scenario='update')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.count('copy'), 0)
        self.assertEqual(self.target.read_bytes(), b'updated app resource\n')

    def test_restore_does_not_require_existing_backup(self):
        self.target.write_bytes(self.patched)
        result = self.run_tool('restore')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.read_bytes(), self.original)
        self.assertEqual(self.count('copy'), 1)

    def test_unverified_version_with_known_resource_stops_before_permissions(self):
        info = plistlib.loads(self.info.read_bytes())
        info['CFBundleShortVersionString'] = '27.0.0'
        self.info.write_bytes(plistlib.dumps(info))
        result = self.run_tool()
        self.assertEqual(result.returncode, 2)
        self.assertFalse(self.calls.exists())
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_unverified_build_with_known_resource_stops_before_permissions(self):
        info = plistlib.loads(self.info.read_bytes())
        info['CFBundleVersion'] = '2007'
        self.info.write_bytes(plistlib.dumps(info))
        result = self.run_tool()
        self.assertEqual(result.returncode, 2)
        self.assertFalse(self.calls.exists())
        self.assertEqual(self.target.read_bytes(), self.original)

    def test_wrong_application_is_rejected(self):
        self.info.write_bytes(plistlib.dumps({'CFBundleIdentifier': 'example.other'}))
        result = self.run_tool()
        self.assertEqual(result.returncode, 1)
        self.assertFalse(self.calls.exists())

    def test_symlink_resource_is_rejected(self):
        external = self.root / 'untouched.nib'
        external.write_bytes(self.original)
        self.target.unlink()
        self.target.symlink_to(external)
        result = self.run_tool()
        self.assertEqual(result.returncode, 1)
        self.assertFalse(self.calls.exists())
        self.assertEqual(external.read_bytes(), self.original)


if __name__ == '__main__':
    unittest.main()

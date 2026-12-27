"""Isolated guard simulations. No device, real keys, signals, or root required."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Guard(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.state = self.base / 'state'
        self.live = self.base / 'live'
        self.state.mkdir()
        self.live.mkdir()
        self.lkg = self.state / 'boot-guard-lkg'
        self.config = self.live / 'config.toml'
        self.key = self.live / 'keybox.xml'
        self.guard = self.base / 'boot-guard.sh'
        script = (ROOT / 'template/boot-guard.sh').read_text()
        script = script.replace('/data/adb/omk', str(self.state)).replace(
            '/data/misc/keystore/omk', str(self.live))
        self.assertNotIn('/data/', script)
        script = script.replace('GETPROP=/system/bin/getprop', 'GETPROP=getprop')
        self.guard.write_text(r'''
chown() { :; }
chcon() { :; }
restorecon() { :; }
sync() { :; }
kill() { exit 99; }
pkill() { :; }
getprop() { echo 1; }
sleep() { tick=$((tick + 1)); echo "$tick" >"$STATE_DIR/tick"; }
pidof() { echo "$SAMPLES" | awk -v i="$((tick + 1))" '{v=i>NF?$NF:$i; if(v!="-")print v}'; }
mv() {
  case "$*" in
    *"/live/keybox.xml")
      if [ -f "$STATE_DIR/fail" ]; then
        rm "$STATE_DIR/fail"
        return 1
      fi ;;
  esac
  command mv "$@"
}
tick=0
''' + script.replace('\nload_conf\n', '\nget_boot_id() { echo "$BOOT"; }\nload_conf\n'))
        self.write_pair('old')

    def write_pair(self, tag):
        self.config.write_text('[trust]\n# ' + tag)
        self.key.write_text(f'<AndroidAttestation><PrivateKey>{tag}</PrivateKey></AndroidAttestation>')

    def call(self, mode, code=0, samples='42', boot='A'):
        result = subprocess.run(['sh', str(self.guard), *mode.split()], timeout=10,
                                capture_output=True, text=True,
                                env=dict(os.environ, SAMPLES=samples, BOOT=boot))
        self.assertEqual(result.returncode, code, result)
        return result.stdout

    def test_missing_service(self):
        self.call('early')
        self.call('watch', samples='-')
        self.assertIn('status=tripped', self.call('status'))
        self.assertFalse((self.lkg/'current').exists())

    def test_gap_or_new_pid_restarts_window(self):
        self.call('early')
        self.call('watch', samples='42 42 - 42 43 43 43 43')
        self.assertEqual((self.state/'tick').read_text().strip(), '7')
        self.assertIn('status=healthy', self.call('status'))

    def test_late_service_gets_one_observation_window(self):
        self.call('watch', samples='- ' * 30 + '42')
        self.assertIn('status=healthy', self.call('status'))
        self.assertEqual((self.state/'tick').read_text().strip(), '33')

    def test_disabled_guard_does_not_leave_pending_boot(self):
        self.call('early')
        self.call('set-opt enabled 0')
        self.call('watch', samples='-')
        self.assertFalse((self.state/'boot-guard.pending').exists())
        self.assertIn('status=disabled', self.call('status'))

    def test_crash_loop(self):
        self.call('watch', samples='42 43 44 45 46')
        self.assertIn('keystore2_crash_loop', self.call('status'))

    def test_one_shot(self):
        conf = self.state/'gki-guard.conf'
        conf.write_text('enabled=1\nlkm=1\n')
        self.call('safe-next')
        self.call('early')
        self.call('early')
        self.call('watch')
        self.assertTrue((self.state/'boot-guard.safe_active').exists())
        self.call('early', boot='B')
        self.assertFalse((self.state/'boot-guard.safe_active').exists())
        self.assertEqual(conf.read_text(), 'enabled=1\nlkm=1\n')

    def test_no_backup(self):
        self.config.write_text('[trust]\nvb_hash = "random"\n')
        self.call('restore', 1)
        self.assertIn('random', self.config.read_text())
        self.assertFalse((self.state/'restart.keymint').exists())

    def test_partial_save_preserves_pair(self):
        self.call('snapshot')
        self.write_pair('new')
        self.key.unlink()
        self.call('snapshot', 1)
        self.call('restore')
        self.assertIn('old', self.config.read_text())
        self.assertIn('old', self.key.read_text())

    def test_lock_contention_and_recovery(self):
        self.call('snapshot')
        lock = self.lkg/'snapshot.lock'
        lock.mkdir()
        (lock/'owner').write_text(f'A {os.getpid()}\n')
        self.call('snapshot', 1)
        self.call('early', 10)
        self.assertTrue(lock.exists())
        self.call('early', boot='B')
        self.assertFalse(lock.exists())
        self.call('snapshot')

    def test_live_markers(self):
        self.call('status')
        (self.base/'disable').touch()
        self.assertIn('module_disabled=1', self.call('status'))
        self.call('check-tripped', 10)

    def test_symlink_does_not_replace_saved_pair(self):
        self.call('snapshot')
        self.key.rename(self.live/'other')
        self.key.symlink_to('other')
        self.call('snapshot', 1)
        self.call('restore', 1)
        self.assertTrue(self.key.is_symlink())
        self.assertFalse((self.state/'restart.keymint').exists())

    def test_automatic_restore(self):
        self.call('snapshot')
        self.write_pair('new')
        self.call('early')
        self.call('watch', samples='-')
        self.assertIn('old', self.config.read_text())
        self.assertIn('old', self.key.read_text())
        self.assertIn('status=tripped', self.call('status'))
        self.call('check-tripped', 10)

    def test_bad_checksum(self):
        self.call('snapshot')
        self.write_pair('new')
        self.call('snapshot')
        (self.lkg/'b/config.toml').write_text('[trust]\n# corrupt')
        self.call('restore', 1)
        self.assertIn('new', self.config.read_text())

    def test_failed_second_rename(self):
        self.call('snapshot')
        self.write_pair('new')
        (self.state/'fail').touch()
        self.call('restore', 1)
        self.assertIn('new', self.config.read_text())
        self.assertIn('new', self.key.read_text())
        self.assertFalse((self.state/'restart.keymint').exists())

    def test_interrupted_restore(self):
        self.call('snapshot')
        journal = self.lkg/'rollback'
        journal.mkdir()
        (journal/'config.toml').write_text('before')
        (journal/'keybox.xml.absent').touch()
        self.call('early')
        self.assertEqual(self.config.read_text(), 'before')
        self.assertFalse(self.key.exists())
        self.assertFalse(journal.exists())


if __name__ == '__main__':
    unittest.main()

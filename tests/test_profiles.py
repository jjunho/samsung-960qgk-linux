import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

GUI = Path(__file__).resolve().parents[1] / 'gui'
sys.path.insert(0, str(GUI))
import galaxy_profiles as profiles


class ProfileTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.config = root / 'config'
        self.mode = root / 'firmware/acpi/platform_profile'
        self.power = root / 'class/power_supply/ADP1/online'
        self.cpu = root / 'devices/system/cpu/intel_pstate'
        for folder in (self.mode.parent, self.power.parent, self.cpu):
            folder.mkdir(parents=True)
        self.power.write_text('1')
        self.mode.write_text('low-power')
        self.maximum = self.cpu / 'max_perf_pct'
        self.maximum.write_text('80')
        (self.cpu / 'min_perf_pct').write_text('8')
        (self.cpu / 'no_turbo').write_text('1')
        self.calls = []
        self.fail_cpu = False

        def dispatch(*args):
            self.calls.append(args)
            if args[0] == 'powerprofilesctl':
                self.assertEqual(args[1], 'set')
                self.mode.write_text({'power-saver': 'low-power', 'balanced': 'balanced',
                                      'performance': 'performance'}[args[2]])
                self.maximum.write_text('92')
            else:
                self.assertEqual(args[:3], ('pkexec', '--disable-internal-agent', profiles.HELPER))
                if args[3] == 'cpu' and self.fail_cpu:
                    self.fail_cpu = False
                    raise PermissionError('simulated denial')
                subprocess.run([GUI / 'samsung-960qgk-set', *args[3:]], check=True,
                               env=dict(os.environ, SYSFS_ROOT=str(root)), timeout=5)

        mock = patch.multiple(profiles, SYSFS=root, CONFIG=self.config,
                              STATUS=root / 'status', run=dispatch)
        mock.start()
        self.addCleanup(mock.stop)
        self.monitor = profiles.Monitor()
        self.settings = dict(profiles.DEFAULTS, enabled=True)

    def activate(self):
        self.config.write_text(json.dumps(self.settings))
        self.monitor.tick()
        self.monitor.tick()

    def test_login_unplug_replug_and_manual_override(self):
        self.monitor.tick()
        self.assertEqual(self.monitor.status, 'off')
        self.assertFalse(self.calls)
        self.activate()
        self.assertEqual(self.mode.read_text(), 'balanced')
        self.assertEqual(profiles.cpu_state(), ('0', '8', '100'))
        self.assertEqual(self.calls[-1][4:7], ('1', '8', '92'))
        self.maximum.write_text('75')
        self.monitor.tick()
        self.assertEqual(self.maximum.read_text(), '75')
        self.power.write_text('0')
        self.monitor.tick()
        self.assertEqual(self.maximum.read_text(), '75')
        self.monitor.tick()
        self.assertEqual(self.mode.read_text(), 'low-power')
        self.assertEqual(profiles.cpu_state(), ('1', '8', '80'))
        self.power.write_text('1')
        self.activate()
        self.assertEqual(profiles.cpu_state(), ('0', '8', '100'))
        self.maximum.write_text('75')
        self.monitor = profiles.Monitor()
        self.monitor.tick()
        self.monitor.tick()
        self.assertEqual(self.maximum.read_text().strip(), '100')

    def test_edit_quiet_disable_and_reenable(self):
        self.activate()
        self.settings['ac'] = dict(mode='quiet', turbo=False, min=12, max=63)
        self.activate()
        self.assertEqual(self.mode.read_text().strip(), 'quiet')
        self.assertEqual(profiles.cpu_state(), ('1', '12', '63'))
        self.settings['enabled'] = False
        self.calls.clear()
        self.power.write_text('0')
        self.activate()
        self.assertFalse(self.calls)
        self.settings['enabled'] = True
        self.settings['battery'] = dict(mode='performance', turbo=True, min=15, max=88)
        self.activate()
        self.assertEqual(self.mode.read_text(), 'performance')
        self.assertEqual(profiles.cpu_state(), ('0', '15', '88'))

    def test_invalid_and_missing_inputs_never_write(self):
        for text in ('{', 'null', '{"enabled": true}', '[]'):
            self.config.write_text(text)
            self.monitor.tick()
            self.assertEqual(self.monitor.status, 'invalid')
        for bad in ({'min': 90, 'max': 70}, {'max': 101}, {'turbo': 'off'}, {'mode': 'custom'}):
            self.settings['ac'] = dict(profiles.DEFAULTS['ac'], **bad)
            self.activate()
            self.assertEqual(self.monitor.status, 'invalid')
        self.settings['ac'] = profiles.DEFAULTS['ac']
        self.power.unlink()
        self.activate()
        self.assertEqual(self.monitor.status, 'unknown')
        self.assertFalse(self.calls)

    def test_rollback_and_bounded_retry(self):
        with patch('sys.stderr'):
            self.fail_cpu = True
            self.activate()
            self.assertEqual(self.monitor.status, 'error')
            self.assertEqual(self.mode.read_text(), 'low-power')
            self.assertEqual(profiles.cpu_state(), ('1', '8', '80'))
            for _ in range(5):
                self.fail_cpu = True
                self.monitor.tick()
            self.assertEqual(self.monitor.failures, 3)
            self.assertEqual(len([c for c in self.calls if c[-1] == 'balanced']), 3)

    def test_rollback_failure_preserves_original_error(self):
        def fail_every_call(*args):
            if args[0] == 'powerprofilesctl':
                self.mode.write_text('balanced')
                return
            raise PermissionError(f'denied: {args[3]}')

        with patch.object(profiles, 'run', side_effect=fail_every_call), patch('sys.stderr'):
            with self.assertRaisesRegex(PermissionError, 'denied: cpu'):
                profiles.apply_profile(self.settings['ac'])


if __name__ == '__main__':
    unittest.main()

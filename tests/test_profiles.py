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

        ppd_of_sysfs = {
            'low-power': 'power-saver',
            'quiet': 'power-saver',
            'balanced': 'balanced',
            'performance': 'performance',
        }

        def dispatch(*args):
            self.calls.append(args)
            if args[0] == 'powerprofilesctl':
                self.assertEqual(args[1], 'set')
                # Model real power-profiles-daemon: quiet and low-power both
                # map to power-saver, so requesting the already-active PPD
                # profile is a no-op that leaves sysfs unchanged.
                if ppd_of_sysfs.get(self.mode.read_text().strip()) == args[2]:
                    return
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
        self.settings = profiles.default_config()
        self.settings['enabled'] = True

    def activate(self):
        self.config.write_text(json.dumps(self.settings))
        self.monitor.tick()
        self.monitor.tick()

    def test_v1_config_migrates_to_six_presets(self):
        legacy = {
            'enabled': True,
            'battery': {'mode': 'low-power', 'turbo': False, 'min': 8, 'max': 65},
            'ac': {'mode': 'balanced', 'turbo': True, 'min': 10, 'max': 100},
        }
        self.config.write_text(json.dumps(legacy))
        loaded = profiles.load_config()
        self.assertEqual(loaded['version'], 2)
        self.assertTrue(loaded['enabled'])
        self.assertEqual(loaded['auto'], {'battery': 'balanced', 'ac': 'balanced'})
        self.assertEqual(loaded['presets']['battery']['balanced'], legacy['battery'])
        self.assertEqual(loaded['presets']['ac']['balanced'], legacy['ac'])
        self.assertEqual(loaded['presets']['battery']['economy'],
                         profiles.DEFAULT_PRESETS['battery']['economy'])
        self.assertEqual(loaded['presets']['ac']['economy'],
                         profiles.DEFAULT_PRESETS['ac']['economy'])

    def test_matching_tier_identifies_live_preset(self):
        cfg = profiles.default_config()
        self.assertEqual(profiles.matching_tier(cfg, 'battery', 'low-power', (0, 8, 55)), 'economy')
        self.assertEqual(profiles.matching_tier(cfg, 'battery', 'low-power', (0, 8, 70)), 'balanced')
        self.assertEqual(profiles.matching_tier(cfg, 'battery', 'balanced', (0, 8, 85)), 'performance')
        self.assertEqual(profiles.matching_tier(cfg, 'ac', 'quiet', (0, 8, 75)), 'economy')
        self.assertEqual(profiles.matching_tier(cfg, 'ac', 'balanced', (0, 8, 100)), 'balanced')
        self.assertEqual(profiles.matching_tier(cfg, 'ac', 'performance', (0, 10, 100)), 'performance')
        self.assertIsNone(profiles.matching_tier(cfg, 'ac', 'balanced', (1, 8, 99)))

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
        self.assertEqual(profiles.cpu_state(), ('0', '8', '70'))
        self.power.write_text('1')
        self.activate()
        self.assertEqual(profiles.cpu_state(), ('0', '8', '100'))
        self.maximum.write_text('75')
        self.monitor = profiles.Monitor()
        self.monitor.tick()
        self.monitor.tick()
        self.assertEqual(self.maximum.read_text().strip(), '100')

    def test_auto_tier_switch_edit_quiet_disable_and_reenable(self):
        self.settings['auto']['ac'] = 'economy'
        self.activate()
        self.assertEqual(self.mode.read_text().strip(), 'quiet')
        self.assertEqual(profiles.cpu_state(), ('0', '8', '75'))
        self.settings['presets']['ac']['economy'] = dict(mode='quiet', turbo=False, min=12, max=63)
        self.activate()
        self.assertEqual(self.mode.read_text().strip(), 'quiet')
        self.assertEqual(profiles.cpu_state(), ('1', '12', '63'))
        self.settings['enabled'] = False
        self.calls.clear()
        self.power.write_text('0')
        self.activate()
        self.assertFalse(self.calls)
        self.settings['enabled'] = True
        self.settings['auto']['battery'] = 'performance'
        self.activate()
        self.assertEqual(self.mode.read_text(), 'balanced')
        self.assertEqual(profiles.cpu_state(), ('0', '8', '85'))

    def test_invalid_and_missing_inputs_never_write(self):
        for text in ('{', 'null', '{"enabled": true}', '[]', '{"enabled": true, "presets": {}}'):
            self.config.write_text(text)
            self.monitor.tick()
            self.assertEqual(self.monitor.status, 'invalid')
        for bad in ({'min': 90, 'max': 70}, {'max': 101}, {'turbo': 'off'}, {'mode': 'custom'}):
            cfg = profiles.default_config()
            cfg['enabled'] = True
            cfg['presets']['ac']['balanced'] = dict(cfg['presets']['ac']['balanced'], **bad)
            self.config.write_text(json.dumps(cfg))
            self.monitor.tick()
            self.assertEqual(self.monitor.status, 'invalid')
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
                profiles.apply_profile(self.settings['presets']['ac']['balanced'])

    def test_all_pairwise_mode_transitions_including_quiet_to_low_power(self):
        modes = ('low-power', 'quiet', 'balanced', 'performance')
        for src in modes:
            for dst in modes:
                with self.subTest(src=src, dst=dst):
                    self.mode.write_text(src)
                    self.calls.clear()
                    preset = {'mode': dst, 'turbo': True, 'min': 8, 'max': 65}
                    profiles.apply_profile(preset)
                    self.assertEqual(self.mode.read_text().strip(), dst)
                    self.assertEqual(profiles.cpu_state(), ('0', '8', '65'))
                    if src == 'quiet' and dst == 'low-power':
                        self.assertIn(('powerprofilesctl', 'set', 'power-saver'), self.calls)
                        self.assertIn(
                            ('pkexec', '--disable-internal-agent', profiles.HELPER, 'profile', 'low-power'),
                            self.calls,
                        )
                    elif src == 'performance' and dst == 'quiet':
                        self.assertIn(('powerprofilesctl', 'set', 'power-saver'), self.calls)
                        self.assertIn(
                            ('pkexec', '--disable-internal-agent', profiles.HELPER, 'profile', 'quiet'),
                            self.calls,
                        )
                    elif src == 'balanced' and dst == 'low-power':
                        self.assertEqual(
                            [c for c in self.calls if c[0] == 'powerprofilesctl' or c[3] == 'profile'],
                            [('powerprofilesctl', 'set', 'power-saver')],
                        )

        # Direct set_mode also handles quiet -> low-power and rejects unknown/stale modes.
        self.mode.write_text('quiet')
        profiles.set_mode('low-power')
        self.assertEqual(self.mode.read_text().strip(), 'low-power')
        with self.assertRaises(ValueError):
            profiles.set_mode('turbo')
        with patch.object(profiles, 'run', side_effect=lambda *_a: None):
            self.mode.write_text('quiet')
            with self.assertRaisesRegex(OSError, 'Profile readback mismatch'):
                profiles.set_mode('low-power')

    def test_rollback_from_quiet_restores_low_power_despite_ppd_noop(self):
        self.mode.write_text('low-power')
        self.fail_cpu = True
        with patch('sys.stderr'):
            with self.assertRaises(PermissionError):
                profiles.apply_profile(self.settings['presets']['ac']['economy'])
        self.assertEqual(self.mode.read_text().strip(), 'low-power')
        self.assertEqual(profiles.cpu_state(), ('1', '8', '80'))


if __name__ == '__main__':
    unittest.main()

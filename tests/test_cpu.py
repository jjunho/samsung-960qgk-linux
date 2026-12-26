import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

GUI = Path(__file__).resolve().parents[1] / 'gui'
HELPER = GUI / 'samsung-960qgk-set'
sys.path.insert(0, str(GUI))


class CpuTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.cpu = self.root / 'devices/system/cpu'
        self.pstate = self.cpu / 'intel_pstate'
        self.pstate.mkdir(parents=True)
        self.env = patch.dict(os.environ, SYSFS_ROOT=tmp.name)
        self.env.start()
        self.addCleanup(self.env.stop)
        self.helper = runpy.run_path(str(HELPER))
        self.keys = self.helper['CPU_KEYS']
        for key, value in zip(self.keys, ('0', '8', '100')):
            (self.pstate / key).write_text(value)

    def test_disjoint_ranges(self):
        def check_write(rel, value):
            self.helper['write'](rel, value)
            _, low, high = self.helper['cpu_state']()
            self.assertLessEqual(int(low), int(high))

        apply = self.helper['apply_cpu']
        with patch.dict(apply.__globals__, write=check_write):
            for target in [('0', '8', '20'), ('0', '80', '90'), ('1', '10', '10')]:
                apply(target)
                self.assertEqual(self.helper['cpu_state'](), target)

    def test_partial_failure_and_silent_clamp(self):
        before = ('0', '8', '100')
        for failure in ('denied', 'clamped'):
            def write(rel, value):
                if rel.endswith('no_turbo') and value == '1':
                    if failure == 'denied':
                        raise PermissionError('denied')
                    return
                self.helper['write'](rel, value)

            change = self.helper['set_cpu']
            with patch.dict(change.__globals__, write=write), patch('sys.stderr'):
                with self.assertRaises(SystemExit):
                    change(before + ('1', '25', '70'))
            self.assertEqual(self.helper['cpu_state'](), before)

    def test_helper_ignores_sysfs_root_as_root(self):
        with patch('os.geteuid', return_value=0):
            root_helper = runpy.run_path(str(HELPER))
        self.assertEqual(root_helper['SYSFS'], '/sys')

    def check_battery(self, window):
        bat = self.root / 'class/power_supply/BAT1'
        bat.mkdir(parents=True)
        self.assertFalse(window.power_row.get_visible())
        self.assertEqual(window.health_row.get_subtitle(), 'Saúde indisponível')
        self.assertFalse(window.charge.get_visible())
        (bat / 'charge_full_design').write_text('4762000')
        (bat / 'charge_full').write_text('4800000')
        (bat / 'cycle_count').write_text('72')
        (bat / 'charge_control_end_threshold').write_text('80')
        window.refresh()
        window._read_sensors()
        self.assertEqual(window.design_row.get_subtitle(), '4.762 mAh')
        self.assertEqual(window.full_row.get_subtitle(), '4.800 mAh · 100,8% da capacidade nominal')
        self.assertEqual(window.health_row.get_subtitle(), '100% · 0% de desgaste estimado')
        self.assertEqual(window.battery_row.get_subtitle(), '72 ciclos')
        (bat / 'charge_full_design').write_text('5000000')
        (bat / 'charge_full').write_text('4315000')
        (bat / 'cycle_count').write_text('1')
        window.refresh()
        window._read_sensors()
        self.assertEqual(window.health_row.get_subtitle(), '86,3% · 13,7% de desgaste estimado')
        self.assertEqual(window.full_row.get_subtitle(), '4.315 mAh')
        self.assertEqual(window.battery_row.get_subtitle(), '1 ciclo')
        (bat / 'cycle_count').write_text('0')
        (bat / 'charge_full_design').write_text('0')
        window.refresh()
        window._read_sensors()
        self.assertNotIn('ciclo', window.battery_row.get_subtitle())
        self.assertEqual(window.health_row.get_subtitle(), 'Saúde indisponível')
        self.assertEqual(window.design_row.get_subtitle(), 'Indisponível')
        (bat / 'charge_full_design').write_text('5000000')
        (bat / 'charge_full').write_text('invalid')
        window.refresh()
        self.assertEqual(window.health_row.get_subtitle(), 'Saúde indisponível')
        self.assertEqual(window.full_row.get_subtitle(), 'Indisponível')
        for name, value in {'status': 'Discharging', 'capacity': '43', 'current_now': '862000',
                            'voltage_now': '15352000', 'charge_now': '2064000'}.items():
            (bat / name).write_text(value)
        window._read_sensors()
        self.assertTrue(window.power_row.get_visible())
        self.assertAlmostEqual(window.charge.get_fraction(), 0.43)
        self.assertEqual(window.power_row.get_title(), 'Consumo na bateria')
        self.assertEqual(window.power_value.get_label(), '13,2 W')
        self.assertEqual(window.power_row.get_subtitle(), 'Autonomia estimada: 2 h 24 min')
        (bat / 'current_now').write_text('-1202000')
        window._read_sensors()
        self.assertEqual(window.power_row.get_subtitle(), 'Autonomia estimada: 2 h 00 min')
        (bat / 'status').write_text('Charging')
        (bat / 'current_now').write_text('2042000')
        (bat / 'voltage_now').write_text('15717000')
        window._read_sensors()
        self.assertEqual(window.power_row.get_title(), 'Potência de carga')
        self.assertEqual(window.power_value.get_label(), '32,1 W')
        self.assertFalse(window.power_row.get_subtitle())
        self.assertFalse(window._discharge_samples)
        self.assertIn('43% · carregando', window.battery_row.get_subtitle())
        (bat / 'status').write_text('Discharging')
        (bat / 'current_now').write_text('0')
        window._read_sensors()
        self.assertEqual(window.power_value.get_label(), 'Indisponível')
        self.assertEqual(window.power_row.get_subtitle(), 'Autonomia indisponível')
        (bat / 'current_now').write_text('1000000')
        (bat / 'charge_now').unlink()
        window._read_sensors()
        self.assertEqual(window.power_row.get_title(), 'Consumo na bateria')
        self.assertEqual(window.power_value.get_label(), '15,7 W')
        self.assertEqual(window.power_row.get_subtitle(), 'Autonomia indisponível')
        (bat / 'status').write_text('Not charging')
        window._read_sensors()
        self.assertFalse(window.power_row.get_visible())

    def check_tabs(self, window, GLib):
        original_size = window.get_default_size()
        for tab, mode in (('battery', None), ('keyboard', None), ('system', None),
                          ('performance', 'manual'), ('performance', 'automatic')):
            with self.subTest(tab=tab, mode=mode):
                window.tabs.set_visible_child_name(tab)
                if mode:
                    window.performance.set_visible_child_name(mode)
                if mode == 'automatic':
                    window.editors['battery'].set_expanded(True)
                loop = GLib.MainLoop()
                GLib.timeout_add(350, loop.quit)
                loop.run()
                page = window.tabs.get_visible_child()
                self.assertEqual(window.get_default_size(), original_size)
                for adjustment in (page.get_vadjustment(), page.get_hadjustment()):
                    self.assertGreater(adjustment.get_page_size(), 0)
                    self.assertLessEqual(adjustment.get_upper(), adjustment.get_page_size())
        window.editors['battery'].set_expanded(False)
        window.performance.set_visible_child_name('manual')
        window.tabs.set_visible_child_name('battery')

    def check_keyboard(self, window, config, sensor):
        window.tabs.set_visible_child_name('keyboard')
        self.assertEqual(window.lux.get_label(), '4,1 lux')
        self.assertEqual(window._keyboard_target(), (90, False))
        self.assertFalse(window.apply_keyboard.get_sensitive())
        window.idle.set_selected(window._timeouts.index(180))
        window.als.set_active(True)
        window.refresh()
        self.assertEqual(window._keyboard_target(), (180, True))
        self.assertTrue(window.apply_keyboard.get_sensitive())
        with patch.object(window, '_run') as restart:
            window.apply_keyboard.emit('clicked')
            command, _, finished = restart.call_args.args
            self.assertEqual(command, ('systemctl', '--user', 'restart', 'samsung-kbd-backlight.service'))
            self.assertFalse(window.apply_keyboard.get_sensitive())
            finished(False)
            self.assertTrue(window.apply_keyboard.get_sensitive())
            self.assertEqual(window.apply_keyboard.get_label(), 'Tentar novamente')
            window.apply_keyboard.emit('clicked')
            restart.call_args.args[2](True)
            self.assertFalse(window.apply_keyboard.get_sensitive())
        self.assertEqual(config.read_text(), '# local\nidle_timeout_s = 180\nals_bright_lux = 220\nals = 1\n')
        (sensor / 'in_illuminance_raw').unlink()
        window._read_sensors()
        self.assertEqual(window.lux.get_label(), 'Indisponível')
        self.assertTrue(window.als.get_sensitive())
        window.tabs.set_visible_child_name('system')
        self.assertEqual(len(window.switches), 3)

    @unittest.skipUnless(os.getenv('RUN_GTK_TESTS'), 'set RUN_GTK_TESTS=1 with a GTK display')
    def test_window(self):
        gui = runpy.run_path(str(GUI / 'samsung-960qgk-settings'), run_name='GalaxyBookTest')
        Adw, GLib = gui['Adw'], gui['GLib']
        Adw.init()
        window = gui['SettingsWindow']
        undo = str(self.root / 'cpu.undo')
        config = self.root / 'keyboard.conf'
        config.write_text('# local\nidle_timeout_s = 90\nals_bright_lux = 220')
        keyboard = self.root / gui['KBD']
        keyboard.mkdir(parents=True)
        (keyboard / 'brightness').write_text('2')
        sensor = self.root / 'bus/iio/devices/iio:device3'
        sensor.mkdir(parents=True)
        (sensor / 'name').write_text('als')
        (sensor / 'in_illuminance_raw').write_text('4057')
        (sensor / 'in_illuminance_scale').write_text('0.001')
        zone = self.root / 'class/thermal/thermal_zone7'
        zone.mkdir(parents=True)
        (zone / 'type').write_text('x86_pkg_temp')
        (zone / 'temp').write_text('53000')
        fan = self.root / 'class/hwmon/hwmon0'
        fan.mkdir(parents=True)
        (fan / 'name').write_text('acpi_fan')
        (fan / 'fan1_input').write_text('0')
        profile = self.root / gui['PROFILE']
        profile.parent.mkdir(parents=True)
        profile.write_text('low-power')
        for index, value in enumerate(('2000000', '3000000', 'invalid')):
            policy = self.cpu / 'cpufreq' / f'policy{index}'
            policy.mkdir(parents=True)
            (policy / 'scaling_cur_freq').write_text(value)

        run = subprocess.run

        def fake_pkexec(args, **kwargs):
            self.assertEqual(args[:3], ['pkexec', gui['HELPER'], 'cpu'])
            return run([str(HELPER), *args[2:]], **kwargs)

        def submit(button):
            self.assertTrue(button.get_sensitive())
            button.emit('clicked')
            self.assertFalse(w.apply_cpu.get_sensitive())
            self.assertFalse(w.restore_cpu.get_sensitive())
            deadline = GLib.get_monotonic_time() + 5_000_000
            while w._cpu_busy and GLib.get_monotonic_time() < deadline:
                GLib.MainContext.default().iteration(False)
                GLib.usleep(5000)
            self.assertFalse(w._cpu_busy)

        with patch.dict(window.__init__.__globals__, CPU_UNDO=undo, KBD_CONFIG=config), \
                patch.multiple(gui['profiles'], CONFIG=self.root / 'presets.json',
                               STATUS=self.root / 'status'), \
                patch('subprocess.run', side_effect=fake_pkexec) as calls:
            w = window(None)
            w.present()
            self.assertIsNotNone(w._monitor_id)
            self.check_battery(w)
            self.assertEqual(w.tabs.get_visible_child_name(), 'battery')
            self.assertEqual(w.tabs.get_pages().get_n_items(), 4)
            self.check_tabs(w, GLib)
            self.check_keyboard(w, config, sensor)
            w.tabs.set_visible_child_name('performance')
            self.assertEqual(w.temperature.get_label(), '53 °C')
            self.assertEqual(w.frequency.get_label(), '2.500 MHz')
            self.assertEqual(w.fan.get_label(), '0 RPM')
            self.assertEqual(w.performance.get_visible_child_name(), 'manual')
            self.assertIn('Desativada', w.automatic.get_subtitle())
            self.assertEqual(w.profile_row.get_selected_item().get_string(), 'Econômico')
            self.assertEqual(w.profile_row.get_subtitle(), 'Ventoinha desligada')
            profile.write_text('balanced')
            w.refresh()
            self.assertFalse(w.profile_row.get_subtitle())
            profile.write_text('performance')
            w._read_sensors()
            self.assertEqual(w.profile_row.get_selected_item().get_string(), 'Desempenho')
            calls.assert_not_called()
            profile.write_text('balanced')
            w._read_sensors()
            self.assertEqual(w.profile_row.get_selected_item().get_string(), 'Equilibrado')
            calls.assert_not_called()
            self.assertFalse(w.automatic.get_active())
            self.assertFalse(w.save_profiles.get_sensitive())
            w.performance.set_visible_child_name('automatic')
            battery = w.editors['battery']
            battery.set_expanded(True)
            self.assertEqual(battery.mode.get_subtitle(), 'Ventoinha desligada')
            battery.mode.set_selected(1)
            self.assertFalse(battery.mode.get_subtitle())
            battery.turbo.set_active(True)
            battery.low.set_value(82)
            self.assertFalse(w.save_profiles.get_sensitive())
            self.assertFalse(w.automatic.get_sensitive())
            battery.low.set_value(12)
            battery.high.set_value(74)
            w.editors['ac'].set_expanded(True)
            self.assertFalse(battery.get_expanded())
            w.editors['ac'].high.set_value(95)
            self.assertTrue(w.save_profiles.get_sensitive())
            w.save_profiles.emit('clicked')
            self.assertTrue(w.automatic.get_sensitive())
            w.automatic.set_active(True)
            saved = gui['profiles'].load_config()
            self.assertTrue(saved['enabled'])
            self.assertEqual(saved['battery'], dict(mode='quiet', turbo=True, min=12, max=74))
            self.assertEqual(saved['ac']['max'], 95)
            (self.root / 'status').write_text('battery')
            w._read_sensors()
            self.assertIn('Na bateria', w.automatic.get_subtitle())
            w.performance.set_visible_child_name('manual')
            self.assertTrue(w.turbo.get_active())
            self.assertFalse(w.restore_cpu.get_sensitive())
            w.turbo.set_active(False)
            w.cpu_min.set_value(80)
            w.cpu_max.set_value(60)
            self.assertFalse(w.apply_cpu.get_sensitive())
            w.cpu_min.set_value(20)
            w.refresh()
            self.assertEqual(w._cpu_target(), (1, 20, 60))
            calls.assert_not_called()
            submit(w.apply_cpu)
            self.assertEqual(gui['read_cpu_settings'](), (1, 20, 60))
            w.close()
            self.assertIsNone(w._monitor_id)
            w = window(None)
            self.assertTrue(w.automatic.get_active())
            self.assertEqual(w.editors['battery'].values(), saved['battery'])
            w.editors['battery'].low.set_value(99)
            self.assertTrue(w.automatic.get_sensitive())
            w.automatic.set_active(False)
            self.assertFalse(gui['profiles'].load_config()['enabled'])
            self.assertEqual(gui['profiles'].load_config()['battery'], saved['battery'])
            submit(w.restore_cpu)
            self.assertEqual(gui['read_cpu_settings'](), (0, 8, 100))
            self.assertFalse(w.restore_cpu.get_sensitive())
            self.assertEqual(calls.call_count, 2)
            w.turbo.set_active(False)
            (self.pstate / 'max_perf_pct').write_text('90')
            w.refresh()
            self.assertEqual(w._cpu_target(), (1, 8, 90))
            (self.pstate / 'max_perf_pct').write_text('80')
            submit(w.apply_cpu)
            self.assertEqual(gui['read_cpu_settings'](), (1, 8, 80))
            submit(w.restore_cpu)
            self.assertEqual(gui['read_cpu_settings'](), (0, 8, 80))
            w.cpu_max.set_value(65)
            (self.pstate / 'max_perf_pct').write_text('75')
            submit(w.apply_cpu)
            self.assertEqual(w._cpu_target(), (0, 8, 75))
            dialog = w.get_visible_dialog()
            self.assertEqual(dialog.get_heading(), 'Os ajustes da CPU mudaram')
            self.assertIn('Os ajustes da CPU mudaram', dialog.get_extra_child().get_child().get_child().get_text())
            dialog.force_close()
            self.assertFalse(w.restore_cpu.get_sensitive())
            self.assertFalse(w.apply_cpu.get_sensitive())
            (self.pstate / 'max_perf_pct').unlink()
            (zone / 'temp').unlink()
            w.refresh()
            w._read_sensors()
            self.assertFalse(w.turbo.get_sensitive())
            self.assertEqual(w.temperature.get_label(), 'Indisponível')
            profile.unlink()
            w.refresh()
            self.assertFalse(w.profile_row.get_sensitive())
            self.assertEqual(w.profile_row.get_subtitle(), 'Perfil indisponível')
            self.assertIsNone(w.profile_row.get_selected_item())
            profile.write_text('low-power')
            w.refresh()
            self.assertTrue(w.profile_row.get_sensitive())
            self.assertEqual(w.profile_row.get_subtitle(), 'Ventoinha desligada')
            error = 'samsung-960qgk-set: <detalhes> & texto\n' + 'x' * 600 + '\nFim da mensagem.'
            w._run_done(1, error, '', None)
            dialog = w.get_visible_dialog()
            text = dialog.get_extra_child().get_child().get_child()
            self.assertTrue(text.get_selectable())
            self.assertTrue(text.get_wrap())
            self.assertEqual(text.get_text(), error)
            dialog.force_close()
            w.destroy()


if __name__ == '__main__':
    unittest.main()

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
        self.assertTrue(window.health_badge.has_css_class('success'))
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
        self.assertTrue(window.charge.has_css_class('charge-mid'))
        self.assertEqual(window.power_value.get_label(), '13,2 W')
        self.assertEqual(window.power_row.get_subtitle(), 'Autonomia estimada: 2 h 24 min')
        (bat / 'current_now').write_text('-1202000')
        window._read_sensors()
        self.assertEqual(window.power_row.get_subtitle(), 'Autonomia estimada: 2 h 00 min')
        (bat / 'status').write_text('Charging')
        (bat / 'current_now').write_text('0')
        window._read_sensors()
        self.assertFalse(window.power_row.get_visible())
        (bat / 'current_now').write_text('2042000')
        (bat / 'voltage_now').write_text('15717000')
        window._read_sensors()
        self.assertTrue(window.power_row.get_visible())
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

    def spin_loop(self, GLib, ms=250):
        loop = GLib.MainLoop()
        GLib.timeout_add(ms, loop.quit)
        loop.run()

    def check_adaptive_layout(self, window, GLib, Gtk):
        # Wide layout (>= 900sp): 2-column desktop layout, both preset groups visible
        window.set_default_size(1100, 720)
        self.spin_loop(GLib, 350)
        self.assertEqual(window._layout_mode, 'wide')
        self.assertFalse(window.switcher_bar.get_reveal())
        self.assertEqual(window._column_boxes[0].get_orientation(), Gtk.Orientation.HORIZONTAL)
        self.assertFalse(window.source_toggle.get_visible())
        self.assertTrue(window.preset_groups['battery'].get_visible())
        self.assertTrue(window.preset_groups['ac'].get_visible())
        for tab in ('battery', 'performance', 'keyboard', 'system'):
            with self.subTest(layout='wide', tab=tab):
                window.tabs.set_visible_child_name(tab)
                self.spin_loop(GLib, 200)
                page = window.tabs.get_visible_child()
                hadj = page.get_hadjustment()
                self.assertGreater(hadj.get_page_size(), 0)
                self.assertLessEqual(hadj.get_upper(), hadj.get_page_size())

        # Medium layout (561-899sp): 1-column layout, header switcher, single preset group
        window.set_default_size(680, 640)
        self.spin_loop(GLib, 350)
        self.assertEqual(window._layout_mode, 'medium')
        self.assertFalse(window.switcher_bar.get_reveal())
        self.assertEqual(window._column_boxes[0].get_orientation(), Gtk.Orientation.VERTICAL)
        self.assertTrue(window.source_toggle.get_visible())
        for tab in ('battery', 'performance', 'keyboard', 'system'):
            with self.subTest(layout='medium', tab=tab):
                window.tabs.set_visible_child_name(tab)
                self.spin_loop(GLib, 200)
                page = window.tabs.get_visible_child()
                hadj = page.get_hadjustment()
                self.assertGreater(hadj.get_page_size(), 0)
                self.assertLessEqual(hadj.get_upper(), hadj.get_page_size())

        # Narrow layout (<= 560sp): bottom switcher bar, 2x2 sensors, zero overflow
        window.set_default_size(390, 540)
        self.spin_loop(GLib, 350)
        self.assertEqual(window._layout_mode, 'narrow')
        self.assertTrue(window.switcher_bar.get_reveal())
        self.assertEqual(window._column_boxes[0].get_orientation(), Gtk.Orientation.VERTICAL)
        for tab in ('battery', 'performance', 'keyboard', 'system'):
            with self.subTest(layout='narrow', tab=tab):
                window.tabs.set_visible_child_name(tab)
                self.spin_loop(GLib, 200)
                page = window.tabs.get_visible_child()
                hadj = page.get_hadjustment()
                self.assertGreater(hadj.get_page_size(), 0)
                self.assertLessEqual(hadj.get_upper(), hadj.get_page_size())

        window.set_default_size(940, 640)
        self.spin_loop(GLib, 300)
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
        self.assertEqual(window.sys_pl1.get_label(), '28 W')
        self.assertEqual(window.sys_nvme.get_label(), 'Automático')
        self.assertTrue(window.sys_nvme.has_css_class('success'))

    @unittest.skipUnless(os.getenv('RUN_GTK_TESTS'), 'set RUN_GTK_TESTS=1 with a GTK display')
    def test_window(self):
        with patch.dict(os.environ, {'LC_ALL': 'pt_BR.UTF-8'}, clear=False):
            gui = runpy.run_path(str(GUI / 'samsung-960qgk-settings'), run_name='GalaxyBookTest')
        Adw, GLib, Gtk = gui['Adw'], gui['GLib'], gui['Gtk']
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
        adp = self.root / 'class/power_supply/ADP1'
        adp.mkdir(parents=True)
        (adp / 'online').write_text('1')
        for rail in ('intel-rapl:0', 'intel-rapl-mmio:0'):
            rdir = self.root / 'class/powercap' / rail
            rdir.mkdir(parents=True)
            (rdir / 'constraint_0_power_limit_uw').write_text('28000000')
        nvme = self.root / 'bus/pci/devices/0000:01:00.0/power'
        nvme.mkdir(parents=True)
        (nvme.parent / 'class').write_text('0x010802')
        (nvme / 'control').write_text('auto')
        profile = self.root / gui['PROFILE']
        profile.parent.mkdir(parents=True)
        profile.write_text('balanced')
        for index, value in enumerate(('2000000', '3000000', 'invalid')):
            policy = self.cpu / 'cpufreq' / f'policy{index}'
            policy.mkdir(parents=True)
            (policy / 'scaling_cur_freq').write_text(value)

        run = subprocess.run

        def fake_pkexec(args, **kwargs):
            self.assertEqual(args[:3], ['pkexec', gui['HELPER'], 'cpu'])
            return run([str(HELPER), *args[2:]], **kwargs)

        ppd_of_sysfs = {
            'low-power': 'power-saver',
            'quiet': 'power-saver',
            'balanced': 'balanced',
            'performance': 'performance',
        }

        def fake_profile_run(*args):
            if args[0] == 'powerprofilesctl':
                if ppd_of_sysfs.get(profile.read_text().strip()) == args[2]:
                    return
                profile.write_text({'power-saver': 'low-power', 'balanced': 'balanced',
                                    'performance': 'performance'}[args[2]])
            else:
                run([str(HELPER), *args[3:]], check=True,
                    env=dict(os.environ, SYSFS_ROOT=str(self.root)), timeout=5)

        def wait_while(predicate):
            deadline = GLib.get_monotonic_time() + 5_000_000
            while predicate() and GLib.get_monotonic_time() < deadline:
                GLib.MainContext.default().iteration(False)
                GLib.usleep(5000)
            self.assertFalse(predicate())

        def submit(button):
            self.assertTrue(button.get_sensitive())
            button.emit('clicked')
            self.assertFalse(w.apply_cpu.get_sensitive())
            self.assertFalse(w.restore_cpu.get_sensitive())
            wait_while(lambda: w._cpu_busy)

        with patch.dict(window.__init__.__globals__, CPU_UNDO=undo, KBD_CONFIG=config), \
                patch.multiple(gui['profiles'], SYSFS=self.root,
                               CONFIG=self.root / 'presets.json',
                               STATUS=self.root / 'status',
                               run=fake_profile_run), \
                patch('subprocess.run', side_effect=fake_pkexec) as calls:
            w = window(None)
            w.present()
            self.assertIsNotNone(w._monitor_id)
            self.check_battery(w)
            self.assertEqual(w.tabs.get_visible_child_name(), 'battery')
            self.assertEqual(w.tabs.get_pages().get_n_items(), 4)
            self.check_adaptive_layout(w, GLib, Gtk)
            self.check_keyboard(w, config, sensor)

            # Performance tab: telemetry + 1-click 2x3 presets
            w.tabs.set_visible_child_name('performance')
            w._read_sensors()
            self.assertEqual(w.temperature.get_label(), '53 °C')
            self.assertEqual(w.frequency.get_label(), '2.500 MHz')
            self.assertEqual(w.fan.get_label(), '0 RPM')
            self.assertTrue(w.fan.has_css_class('success'))
            self.assertEqual(w.pl1_label.get_label(), '28 W')
            self.assertTrue(w.pl1_label.has_css_class('tone-info'))
            self.assertTrue(w.sys_pl1.has_css_class('tone-info'))
            self.assertEqual(w.tier_toggle.get_active_name(), 'balanced')
            self.assertTrue(w.tier_toggle.has_css_class('tier-balanced'))
            self.assertTrue(w.source_pill.has_css_class('source-ac'))
            self.assertIn('Na tomada', w.active_summary.get_label())

            # Thermal PL1 throttling shows warning identically on Performance and System tabs
            for rail in ('intel-rapl:0', 'intel-rapl-mmio:0'):
                (self.root / 'class/powercap' / rail / 'constraint_0_power_limit_uw').write_text('10000000')
            w._read_sensors()
            self.assertTrue(w.pl1_label.has_css_class('warning'))
            self.assertTrue(w.sys_pl1.has_css_class('warning'))
            for rail in ('intel-rapl:0', 'intel-rapl-mmio:0'):
                (self.root / 'class/powercap' / rail / 'constraint_0_power_limit_uw').write_text('28000000')
            w._read_sensors()
            self.assertTrue(w.pl1_label.has_css_class('tone-info'))
            self.assertTrue(w.sys_pl1.has_css_class('tone-info'))

            # Hot CPU switches temperature color to error
            (zone / 'temp').write_text('92000')
            w._read_sensors()
            self.assertTrue(w.temperature.has_css_class('error'))
            (zone / 'temp').write_text('53000')
            w._read_sensors()
            self.assertFalse(w.temperature.has_css_class('error'))

            # External profile change (e.g. Fn+F11) syncs without writing
            profile.write_text('performance')
            w._read_sensors()
            self.assertEqual(w.profile_row.get_selected_item().get_string(), 'Desempenho')
            calls.assert_not_called()

            # 1-click preset on AC -> Economy (quiet, 8-75%)
            w.tier_toggle.set_active_name('economy')
            wait_while(lambda: w._preset_busy)
            self.assertEqual(profile.read_text().strip(), 'quiet')
            self.assertEqual(gui['read_cpu_settings'](), (0, 8, 75))
            self.assertEqual(w.tier_toggle.get_active_name(), 'economy')

            # Switch to battery -> 1-click Economy (low-power, 8-55%)
            (adp / 'online').write_text('0')
            w._read_sensors()
            w.tier_toggle.set_active_name('economy')
            wait_while(lambda: w._preset_busy)
            self.assertEqual(profile.read_text().strip(), 'low-power')
            self.assertEqual(gui['read_cpu_settings'](), (0, 8, 55))
            self.assertTrue(w.tier_toggle.has_css_class('tier-economy'))
            self.assertTrue(w.source_pill.has_css_class('source-battery'))

            # Manual EC selector: quiet -> low-power succeeds despite PPD power-saver collision
            w.profile_row.set_selected(1)  # quiet
            wait_while(lambda: w._profile_busy)
            self.assertEqual(profile.read_text().strip(), 'quiet')
            w.profile_row.set_selected(0)  # low-power
            wait_while(lambda: w._profile_busy)
            self.assertEqual(profile.read_text().strip(), 'low-power')

            # Automatic AC/battery switching controls
            self.assertFalse(w.automatic.get_active())
            self.assertIn('Desativada', w.automatic.get_subtitle())
            w.automatic.set_active(True)
            w.auto_rows['battery'].set_selected(0)  # economy
            w.auto_rows['ac'].set_selected(2)       # performance
            saved = gui['profiles'].load_config()
            self.assertTrue(saved['enabled'])
            self.assertEqual(saved['auto'], {'battery': 'economy', 'ac': 'performance'})

            # Customize all 6 presets subpage (NavigationView)
            w.customize_row.emit('activated')
            self.assertEqual(w.nav.get_visible_page(), w.presets_page)
            w.source_toggle.set_active_name('battery')
            w.preset_editors['economy'].high.set_value(60)
            self.assertTrue(w.save_presets.get_sensitive())
            w.save_presets.emit('clicked')
            self.assertFalse(w.save_presets.get_sensitive())
            self.assertEqual(gui['profiles'].load_config()['presets']['battery']['economy']['max'], 60)
            w.reset_presets.emit('clicked')
            self.assertEqual(w.preset_editors['economy'].high.get_value(), 55)
            w.save_presets.emit('clicked')
            w.nav.pop()
            self.assertEqual(w.nav.get_visible_page(), w.main_page)

            # Manual CPU controls + undo + conflict handling
            (adp / 'online').write_text('1')
            profile.write_text('balanced')
            for k, v in zip(('no_turbo', 'min_perf_pct', 'max_perf_pct'), ('0', '8', '100')):
                (self.pstate / k).write_text(v)
            w.refresh()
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
            submit(w.restore_cpu)
            self.assertEqual(gui['read_cpu_settings'](), (0, 8, 100))

            # Stale CPU state conflict dialog
            w.cpu_max.set_value(65)
            (self.pstate / 'max_perf_pct').write_text('75')
            submit(w.apply_cpu)
            dialog = w.get_visible_dialog()
            self.assertEqual(dialog.get_heading(), 'Os ajustes da CPU mudaram')
            dialog.force_close()

            # Missing sensors/profile graceful fallback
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

            # Error dialog scroll/selectability & localized backend errors
            self.assertEqual(
                gui['translate_error']('Profile readback mismatch'),
                'O perfil aplicado não corresponde ao estado lido no sistema.',
            )
            error = 'samsung-960qgk-set: <detalhes> & texto\n' + 'x' * 600 + '\nFim da mensagem.'
            w._run_done(1, error, '', None)
            dialog = w.get_visible_dialog()
            text = dialog.get_extra_child().get_child().get_child()
            self.assertTrue(text.get_selectable())
            self.assertTrue(text.get_wrap())
            self.assertEqual(text.get_text(), error)
            dialog.force_close()

            # About dialog via window action (menu -> About Galaxy Book)
            w.about_action.activate(None)
            about = w.get_visible_dialog()
            self.assertIsInstance(about, Adw.AboutDialog)
            self.assertEqual(about.get_application_name(), 'Galaxy Book')
            self.assertEqual(about.get_version(), gui['APP_VERSION'])
            self.assertEqual(about.get_website(), gui['APP_URL'])
            self.assertIn('Platform profile:', about.get_debug_info())
            self.assertIn('PL1:', about.get_debug_info())
            about.force_close()
            w.destroy()

            # Verify English and Korean locales render cleanly via .po/.mo
            for loc, expected_tab, expected_tier in (
                ('en_US.UTF-8', 'Battery', 'Economy'),
                ('ko_KR.UTF-8', '배터리', '절전'),
            ):
                with patch.dict(os.environ, {'LC_ALL': loc}, clear=False):
                    loc_gui = runpy.run_path(str(GUI / 'samsung-960qgk-settings'), run_name='GalaxyBookLocaleTest')
                lw = loc_gui['SettingsWindow'](None)
                self.assertEqual(lw.tabs.get_page(lw.tabs.get_child_by_name('battery')).get_title(), expected_tab)
                self.assertEqual(lw.tier_toggle.get_toggle(0).get_label(), expected_tier)
                lw.destroy()


if __name__ == '__main__':
    unittest.main()

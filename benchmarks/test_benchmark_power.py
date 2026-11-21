import unittest

from benchmark_power import verify_mac_power


class BenchmarkPowerTest(unittest.TestCase):
    def test_nominal_ac(self):
        source = "Now drawing from 'AC Power'\n -InternalBattery-0 40%; charging;"
        self.assertEqual(verify_mac_power(source, False, 0, "")["source"], "AC Power")

    def test_desktop_ac(self):
        self.assertEqual(verify_mac_power("Now drawing from 'AC Power'", False, 0, "")["thermal"], "nominal")

    def test_rejects_unstable_conditions(self):
        ac = "Now drawing from 'AC Power'"
        for source, low_power, thermal in [
            ("Now drawing from 'Battery Power'", False, 0),
            (ac + "\n 3%; discharging;", False, 0),
            (ac, True, 0),
            (ac, False, 2),
            ("", False, 0),
        ]:
            with self.subTest(source=source, low_power=low_power, thermal=thermal):
                with self.assertRaises(RuntimeError):
                    verify_mac_power(source, low_power, thermal, "")

    def test_reported_cpu_limit(self):
        with self.assertRaisesRegex(RuntimeError, "CPU performance limit"):
            verify_mac_power("Now drawing from 'AC Power'", False, 0, "CPU_Speed_Limit = 50")

    def test_power_loss_invalidates_finished_sample(self):
        from pathlib import Path
        from unittest.mock import patch
        from compare_pairs import measure

        with patch("compare_pairs.check_power", side_effect=[{}, RuntimeError("power lost")]), \
             patch("compare_pairs.subprocess.check_output", return_value="135") as run:
            with self.assertRaisesRegex(RuntimeError, "power lost"):
                measure(Path("lexer"), 1, [], 135)
            run.assert_called_once()

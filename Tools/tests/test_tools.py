"""Tests for the Python tools. Run: python3 -m unittest discover -s Tools/tests -v"""
import io
import json
import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "Tools", "PacketDecoder"))
sys.path.insert(0, os.path.join(ROOT, "Tools", "MockTreadmill"))
sys.path.insert(0, os.path.join(ROOT, "Tools", "Diagnostics"))

import ftms  # noqa: E402
import mock_treadmill  # noqa: E402
import analyze_export  # noqa: E402

with open(os.path.join(ROOT, "Shared", "TestFixtures", "ftms_fixtures.json")) as f:
    FIXTURES = json.load(f)


class FixtureVectors(unittest.TestCase):
    def test_treadmill_data_vectors(self):
        self.assertGreaterEqual(len(FIXTURES["treadmillData"]), 15)
        for v in FIXTURES["treadmillData"]:
            with self.subTest(v["name"]):
                data = ftms.hex_to_bytes(v["hex"])
                if "expectError" in v:
                    with self.assertRaises(ftms.FTMSParseError) as cm:
                        ftms.parse_treadmill_data(data)
                    self.assertEqual(cm.exception.kind, v["expectError"])
                    continue
                p = ftms.parse_treadmill_data(data)
                exp = v["expected"]
                self.assertEqual(p["truncated"], v.get("expectTruncated"))
                self.assertEqual(p["flags"], exp["flags"])
                self.assertEqual(p["unknownFlags"], exp.get("unknownFlags", 0))
                self.assertEqual(p["trailingByteCount"], exp.get("trailingByteCount", 0))
                for key in ftms.TREADMILL_FIELDS:
                    if key in exp:
                        self.assertIsNotNone(p[key], key)
                        self.assertAlmostEqual(p[key], exp[key], places=9, msg=key)
                    else:
                        self.assertIsNone(p[key], f"{key} should be absent")
                for key in exp:
                    self.assertIn(key, ftms.TREADMILL_FIELDS + ["flags", "unknownFlags", "trailingByteCount"])

    def test_other_characteristics(self):
        for v in FIXTURES["fitnessMachineFeature"]:
            f = ftms.parse_features(ftms.hex_to_bytes(v["hex"]))
            for k, want in v["expected"].items():
                self.assertEqual(f[k], want, k)
        for v in FIXTURES["supportedSpeedRange"]:
            r = ftms.parse_speed_range(ftms.hex_to_bytes(v["hex"]))
            for k, want in v["expected"].items():
                self.assertAlmostEqual(r[k], want, places=9)
        for v in FIXTURES["supportedInclinationRange"]:
            r = ftms.parse_inclination_range(ftms.hex_to_bytes(v["hex"]))
            for k, want in v["expected"].items():
                self.assertAlmostEqual(r[k], want, places=9)
        for v in FIXTURES["fitnessMachineStatus"]:
            self.assertEqual(ftms.parse_status(ftms.hex_to_bytes(v["hex"])), v["expected"])
        for v in FIXTURES["ftmsAdvertisementServiceData"]:
            a = ftms.parse_advertisement_service_data(ftms.hex_to_bytes(v["hex"]))
            for k, want in v["expected"].items():
                self.assertEqual(a[k], want)


class EncoderAndMock(unittest.TestCase):
    def test_encode_round_trip(self):
        fields = {"instantaneousSpeedKmh": 12.34, "totalDistanceMeters": 4250, "inclinationPercent": -2.5,
                  "rampAngleDegrees": None, "elapsedTimeSeconds": 1530, "heartRateBpm": 150}
        p = ftms.parse_treadmill_data(ftms.encode_treadmill_data(fields))
        for k, v in fields.items():
            self.assertEqual(p[k], v, k)

    def test_fragmentation_respects_20_bytes(self):
        fields = {"instantaneousSpeedKmh": 10.0, "averageSpeedKmh": 9.0, "totalDistanceMeters": 5000,
                  "inclinationPercent": 1.0, "rampAngleDegrees": 0.5, "positiveElevationGainMeters": 12.0,
                  "negativeElevationGainMeters": 0.0, "heartRateBpm": 150, "elapsedTimeSeconds": 900,
                  "remainingTimeSeconds": 900}
        frags = ftms.fragment_treadmill_data(fields)
        self.assertGreater(len(frags), 1)
        self.assertTrue(all(len(f) <= 20 for f in frags))
        decoded = [ftms.parse_treadmill_data(f) for f in frags]
        self.assertTrue(all(d["moreData"] for d in decoded[:-1]))
        self.assertEqual(decoded[-1]["instantaneousSpeedKmh"], 10.0)
        merged = {}
        for d in decoded:
            merged.update({k: v for k, v in d.items() if v is not None and k in ftms.TREADMILL_FIELDS})
        for k, v in fields.items():
            if v is not None:
                self.assertEqual(merged[k], v, k)

    def test_mock_workout_matches_swift_profile(self):
        samples = list(mock_treadmill.simulate())
        self.assertEqual(len(samples), 1800)
        # Same expectation as WorkoutSimulatorTests.testThirtyMinuteWorkoutShape in Swift.
        self.assertAlmostEqual(samples[-1]["distanceMeters"], 4983, delta=50)
        self.assertEqual(max(s["speedKmh"] for s in samples), 12.5)
        self.assertEqual(max(s["inclinePercent"] for s in samples), 4.0)
        for s in samples:
            for n in s["notifications"]:
                self.assertLessEqual(len(n), 20)

    def test_mock_dropout(self):
        samples = list(mock_treadmill.simulate(dropouts=[(600, 20)]))
        self.assertTrue(all(not s["notifications"] for s in samples[600:620]))
        self.assertTrue(samples[620]["notifications"])


class Analyzer(unittest.TestCase):
    def test_analyse_simulated_export(self):
        import datetime as dt
        samples = list(mock_treadmill.simulate(dropouts=[(600, 20)]))
        export = mock_treadmill.build_export(samples, dt.datetime(2026, 1, 1, 7, 0, 0))
        report = analyze_export.analyse(json.loads(json.dumps(export)))
        self.assertIn("SIMULATED DATA", report)
        self.assertIn("FTMS treadmill (0x1826 with Treadmill Data 0x2ACD)", report)
        self.assertIn("Decode errors: **0**", report)
        self.assertIn("Gaps > 3 s: 1", report)
        self.assertIn("Speed: min 0.80, max 12.50", report)
        self.assertIn("FTMS advertisers found: 1", report)

    def test_analyse_proprietary_gatt(self):
        export = {"schemaVersion": 1, "isSimulated": True, "devices": [], "events": [],
                  "connectedDevice": {"name": "X", "services": [
                      {"uuid": "6E400001-B5A3-F393-E0A9-E50E24DCCA9E", "isPrimary": True, "characteristics": [
                          {"uuid": "6E400003-B5A3-F393-E0A9-E50E24DCCA9E", "properties": ["notify"],
                           "descriptors": [], "valueHex": None, "isNotifying": False}]}]}}
        report = analyze_export.analyse(export)
        self.assertIn("PROPRIETARY", report)
        self.assertIn("separate protocol adapter", report)

    def test_cli_decoder(self):
        out = subprocess.run([sys.executable, os.path.join(ROOT, "Tools", "PacketDecoder", "ftms_decode.py"),
                              "0C04D2049A10000A00FF7FFA05"], capture_output=True, text=True, check=True).stdout
        self.assertIn("speed=12.34km/h distance=4250m incline=1.0% elapsed=1530s", out)


class RealCapture(unittest.TestCase):
    def test_t3_packet_truncated_to_20_bytes_keeps_leading_fields(self):
        full = ftms.hex_to_bytes("BE17E10000000000000000FF7F00000000000100FFFFFF00141E00FF7F0000")
        p = ftms.parse_treadmill_data(full[:20])
        self.assertEqual(p["truncated"], "expendedEnergy")
        self.assertEqual(p["instantaneousSpeedKmh"], 2.25)
        self.assertIsNone(p["elapsedTimeSeconds"])
        self.assertIn("TRUNCATED at expendedEnergy (20 bytes)", ftms.describe("2ACD", full[:20]))

    def test_t3_force_sentinel(self):
        p = ftms.parse_treadmill_data(ftms.hex_to_bytes("BE17E10000000000000000FF7F00000000000100FFFFFF00141E00FF7F0000"))
        self.assertIsNone(p["forceOnBeltNewtons"])
        self.assertEqual(p["powerOutputWatts"], 0)


class SwiftParity(unittest.TestCase):
    def test_describe_matches_swift_format(self):
        # Same string asserted by Swift DiagnosticsTests.testRecorderDecodesKnownCharacteristics
        self.assertEqual(ftms.describe("2ACD", ftms.hex_to_bytes("0C04D2049A10000A00FF7FFA05")),
                         "flags=0x040C speed=12.34km/h distance=4250m incline=1.0% elapsed=1530s")


if __name__ == "__main__":
    unittest.main()

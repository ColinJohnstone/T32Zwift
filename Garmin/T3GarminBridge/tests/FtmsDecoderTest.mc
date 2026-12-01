import Toybox.Lang;
import Toybox.Test;

// Connect IQ unit tests. Build with `monkeyc --unit-test` and run with
// `monkeydo <prg> fr970 -t` (see Documentation/LOCAL_TESTING.md).

(:test)
function ftmsSharedFixtureVectors(logger as Test.Logger) as Boolean {
    var vectors = FixtureVectors.treadmillData();
    var failures = 0;
    for (var i = 0; i < vectors.size(); i++) {
        var v = vectors[i];
        var name = v[0];
        var got = FtmsDecoder.parseTreadmillData(v[1]);
        var expected = v[3];

        if (v[2]) {
            if (got != null) {
                logger.error(name + ": expected the packet to be rejected");
                failures++;
            }
            continue;
        }
        if (got == null) {
            logger.error(name + ": rejected unexpectedly");
            failures++;
            continue;
        }

        var keys = expected.keys();
        for (var k = 0; k < keys.size(); k++) {
            var key = keys[k];
            if (!got.hasKey(key)) {
                logger.error(name + "." + key + " missing");
                failures++;
                continue;
            }
            if (key.equals("truncated")) {
                if (!got[key].equals(expected[key])) {
                    logger.error(name + ": truncated at " + got[key] + ", expected " + expected[key]);
                    failures++;
                }
                continue;
            }
            var d = got[key] - expected[key];
            if (d < 0) {
                d = -d;
            }
            if (d > 0.001) {
                logger.error(name + "." + key + " = " + got[key].toString() + ", expected " + expected[key].toString());
                failures++;
            }
        }

        var gotKeys = got.keys();
        for (var k = 0; k < gotKeys.size(); k++) {
            var key = gotKeys[k];
            if (expected.hasKey(key)) {
                continue;
            }
            if ((key.equals("unknownFlags") || key.equals("trailingByteCount")) && got[key] == 0) {
                continue;
            }
            logger.error(name + ": unexpected field " + key);
            failures++;
        }
    }
    logger.debug(vectors.size().toString() + " vectors, " + failures.toString() + " failures");
    return failures == 0;
}

(:test)
function paceAndFormatting(logger as Test.Logger) as Boolean {
    Test.assertMessage(Fmt.pace(330.0).equals("5:30"), "330 s -> 5:30");
    Test.assertMessage(Fmt.pace(359.6).equals("6:00"), "rounds to 6:00, not 5:60");
    Test.assertMessage(Fmt.pace(null).equals("--:--"), "null pace");
    Test.assertMessage(Fmt.duration(3725).equals("1:02:05"), "duration h:mm:ss");
    Test.assertMessage(Fmt.duration(125).equals("2:05"), "duration m:ss");
    Test.assertMessage(Fmt.decimal(4.256, 2).equals("4.26"), "decimal");

    var m = new TreadmillMetrics();
    m.ingest([0x00, 0x00, 0xB0, 0x04]b, 0); // 12.00 km/h
    var pace = m.paceSecPerKm();
    Test.assertMessage(pace != null && pace > 299.9 && pace < 300.1, "12 km/h -> 300 s/km");
    m.ingest([0x00, 0x00, 0x00, 0x00]b, 1000); // belt stopped
    Test.assertMessage(m.paceSecPerKm() == null, "no pace when stopped");
    return true;
}

(:test)
function stalenessAndRejection(logger as Test.Logger) as Boolean {
    var m = new TreadmillMetrics();
    Test.assertMessage(m.isStale(0), "stale before any packet");
    m.ingest([0x00, 0x00, 0xE8, 0x03]b, 10000);
    Test.assertMessage(!m.isStale(12999), "fresh within 3 s");
    Test.assertMessage(m.isStale(13001), "stale after 3 s");
    Test.assertMessage(!m.ingest([0x04, 0x00, 0xE8]b, 14000), "packet cut before any field is rejected");
    Test.assertMessage(m.packetsRejected == 1 && m.packetsOk == 1, "counters");
    Test.assertMessage(m.speedKmh > 9.99 && m.speedKmh < 10.01, "rejected packet did not change speed");
    return true;
}

(:test)
function t3PacketTruncatedTo20Bytes(logger as Test.Logger) as Boolean {
    // First 20 bytes of a real Life Fitness T3 notification (31 bytes on a large-MTU link).
    var m = new TreadmillMetrics();
    var ok = m.ingest([0xBE, 0x17, 0xE1, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x7F,
                       0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00]b, 1000);
    Test.assertMessage(ok, "truncated T3 packet accepted");
    Test.assertMessage(m.packetsTruncated == 1 && m.lastTruncated.equals("expendedEnergy"), "truncation recorded");
    Test.assertMessage(m.speedKmh > 2.24 && m.speedKmh < 2.26, "speed from the complete part");
    Test.assertMessage(m.inclinePct != null && m.inclinePct == 0.0, "incline from the complete part");
    return true;
}

(:test)
function stuckTreadmillDistanceFallsBackToCalculated(logger as Test.Logger) as Boolean {
    // 10 km/h for 120 s while the treadmill keeps reporting 0 m (flags: speed + distance).
    var m = new TreadmillMetrics();
    for (var s = 0; s <= 120; s++) {
        m.ingest([0x04, 0x00, 0xE8, 0x03, 0x00, 0x00, 0x00]b, s * 1000);
    }
    Test.assertMessage(m.distanceIgnored && m.distanceIsCalculated, "switched to calculated distance");
    Test.assertMessage(m.distanceM > 330.0 && m.distanceM < 337.0, "~333 m integrated");
    return true;
}

(:test)
function advertParserRecognisesT3(logger as Test.Logger) as Boolean {
    // Flags AD, FTMS service data (available treadmill), name "Treadmill", manufacturer 0x0330.
    var adv = [0x02, 0x01, 0x06,
               0x06, 0x16, 0x26, 0x18, 0x01, 0x01, 0x00,
               0x0A, 0x09, 0x54, 0x72, 0x65, 0x61, 0x64, 0x6D, 0x69, 0x6C, 0x6C,
               0x05, 0xFF, 0x30, 0x03, 0x83, 0x02]b;
    Test.assertMessage(AdvertParser.ftmsMachine(adv) == 1, "FTMS service data -> treadmill");
    Test.assertMessage(AdvertParser.companyId(adv) == 0x0330, "company id");
    var bike = [0x06, 0x16, 0x26, 0x18, 0x01, 0x20, 0x00]b;
    Test.assertMessage(AdvertParser.ftmsMachine(bike) == 0, "indoor bike is not a treadmill");
    var uuidOnly = [0x03, 0x03, 0x26, 0x18]b;
    Test.assertMessage(AdvertParser.ftmsMachine(uuidOnly) == 2, "FTMS UUID listed");
    var nameOnly = [0x0A, 0x09, 0x54, 0x72, 0x65, 0x61, 0x64, 0x6D, 0x69, 0x6C, 0x6C]b;
    Test.assertMessage(AdvertParser.ftmsMachine(nameOnly) == -1, "no FTMS info");
    Test.assertMessage(AdvertParser.companyId(nameOnly) == null, "no manufacturer data");
    var malformed = [0x09, 0xFF, 0x30]b;
    Test.assertMessage(AdvertParser.ftmsMachine(malformed) == -1 && AdvertParser.companyId(malformed) == null, "malformed is safe");
    return true;
}

(:test)
function distancePreferenceAndIntegration(logger as Test.Logger) as Boolean {
    // No distance reported: integrate 10 km/h for 60 s = 166.7 m, marked calculated.
    var m = new TreadmillMetrics();
    for (var s = 0; s <= 60; s++) {
        m.ingest([0x00, 0x00, 0xE8, 0x03]b, s * 1000);
    }
    Test.assertMessage(m.distanceIsCalculated, "integrated distance is marked calculated");
    Test.assertMessage(m.distanceM > 166.0 && m.distanceM < 167.4, "integrated distance ~166.7 m");

    // Distance reported: treadmill value wins.
    m.ingest([0x04, 0x00, 0xE8, 0x03, 0x9A, 0x10, 0x00]b, 61000); // 4250 m
    Test.assertMessage(!m.distanceIsCalculated && m.distanceM == 4250.0, "reported distance preferred");

    // Distance going backwards = new treadmill session.
    m.ingest([0x04, 0x00, 0xE8, 0x03, 0x05, 0x00, 0x00]b, 62000); // 5 m
    Test.assertMessage(m.sessionResets == 1 && m.distanceM == 5.0, "session reset");
    return true;
}

(:test)
function demoWarmupDistance(logger as Test.Logger) as Boolean {
    // First 300 s of the demo workout (warm-up at 8 km/h) through the real decoder.
    var demo = new DemoSource();
    var m = new TreadmillMetrics();
    for (var s = 0; s < 300; s++) {
        m.ingest(demo.next(), s * 1000);
    }
    logger.debug("demo warm-up distance " + m.distanceM.toString());
    return m.packetsOk == 300 && m.packetsRejected == 0
        && m.distanceM >= 650.0 && m.distanceM <= 660.0
        && m.inclinePct > 0.99 && m.inclinePct < 1.01
        && m.elapsedS == 300;
}

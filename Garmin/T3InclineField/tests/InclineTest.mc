import Toybox.Lang;
import Toybox.Test;

// Same vector as InclineBroadcast tests in the Mac app (testInclineBroadcastEncoding).
(:test)
function inclinePayloadDecodes(logger as Test.Logger) as Boolean {
    var v = InclineProtocol.parseIncline([0x03, 0xE7, 0xFF, 0xC5, 0x03]b);
    Test.assertMessage(v != null && v > -2.51 && v < -2.49, "-2.5 %");
    var up = InclineProtocol.parseIncline([0x03, 0x32, 0x00, 0x00, 0x00]b);
    Test.assertMessage(up != null && up > 4.99 && up < 5.01, "5.0 %");
    Test.assertMessage(InclineProtocol.parseIncline([0x02, 0x00, 0x00, 0xC5, 0x03]b) == null, "incline flag off -> null");
    Test.assertMessage(InclineProtocol.parseIncline([0x01, 0x00]b) == null, "malformed -> null");
    return true;
}

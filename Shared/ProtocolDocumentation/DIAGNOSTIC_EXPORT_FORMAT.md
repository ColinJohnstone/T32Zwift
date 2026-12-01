# Diagnostic export format (schema version 1)

Written by the Mac app (`DiagnosticExporter.json`, `macOS/T3GarminBridge/Diagnostics/DiagnosticExport.swift`)
and by the mock treadmill (`Tools/MockTreadmill/mock_treadmill.py --format export`).
Read by `Tools/Diagnostics/analyze_export.py`. CI checks Swift → Python compatibility
on every push.

```jsonc
{
  "schemaVersion": 1,
  "tool": "T3GarminBridge-macOS",          // or "MockTreadmill-python"
  "appVersion": "0.1.0",
  "exportedAt": "2026-12-02T18:04:11.532Z", // all timestamps: UTC, millisecond precision
  "host": "macOS Version 15.1 (Build ...)", // OS only, never the Mac's name
  "isSimulated": false,                     // true if ANY simulated data is included
  "notes": "3 non-FTMS device(s) omitted from export",
  "devices": [                              // scan results (FTMS + connected device by default)
    {
      "id": "8C1F...-UUID",                 // CoreBluetooth identifier: random per Mac, not the MAC address
      "name": "Life Fitness ...",
      "rssi": -58,
      "firstSeen": "...", "lastSeen": "...",
      "advertisement": {
        "localName": "...",
        "serviceUUIDs": ["1826"],           // 16-bit SIG UUIDs are normalised to 4 hex digits
        "serviceDataHex": {"1826": "010100"},
        "manufacturerDataHex": "....",
        "txPowerLevel": 4,
        "isConnectable": true
      }
    }
  ],
  "connectedDevice": {
    "id": "...", "name": "...",
    "services": [
      {"uuid": "1826", "isPrimary": true, "characteristics": [
        {"uuid": "2ACD", "properties": ["notify"], "descriptors": ["2902"], "valueHex": "0C04...", "isNotifying": true}
      ]}
    ],
    "identifiedProtocol": {"ftmsTreadmill": {}},
    "deviceInformation": {"Manufacturer Name String": "..."},
    "features": {"machineFeatures": 5693, "targetSettingFeatures": 3},
    "speedRange": {"minimum": 0.8, "maximum": 16.0, "increment": 0.1},
    "inclinationRange": {"minimum": 0.0, "maximum": 15.0, "increment": 0.5}
  },
  "events": [
    {"id": 41, "timestamp": "...", "kind": "notification", "characteristic": "2ACD",
     "hex": "0C04D2049A10000A00FF7FFA05",
     "decoded": "flags=0x040C speed=12.34km/h distance=4250m incline=1.0% elapsed=1530s"}
  ]
}
```

`kind` is one of `state, scan, connect, disconnect, discovery, read, notification, subscribe, error, info`.
Keys whose value would be null are omitted by the Swift encoder.

The CSV export (`Export CSV`) has one row per event:
`id,timestamp,kind,characteristic,characteristic_name,hex,decoded,message`.

Privacy defaults: the Serial Number String (0x2A25) is never read, the host name
is never included, and devices that do not advertise FTMS are left out unless
**Settings → Include non-FTMS devices in exports** is on.

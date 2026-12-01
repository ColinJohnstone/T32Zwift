#!/usr/bin/env python3
"""Decode FTMS characteristic values from the command line.

Examples:
  python3 Tools/PacketDecoder/ftms_decode.py 0C04D2049A10000A00FF7FFA05
  python3 Tools/PacketDecoder/ftms_decode.py --uuid 2ACC 3D16000003000000
  python3 Tools/PacketDecoder/ftms_decode.py --json 0000E803
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ftms  # noqa: E402


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("hex", nargs="+", help="characteristic value(s) as hex")
    ap.add_argument("--uuid", default="2ACD", help="characteristic UUID (default 2ACD Treadmill Data)")
    ap.add_argument("--json", action="store_true", help="print full decoded Treadmill Data as JSON")
    args = ap.parse_args(argv)

    status = 0
    for h in args.hex:
        data = ftms.hex_to_bytes(h)
        if args.json and ftms.normalize_uuid(args.uuid) == "2ACD":
            try:
                print(json.dumps(ftms.parse_treadmill_data(data), indent=2))
            except ftms.FTMSParseError as e:
                print(f"{h}: {e.kind}: {e}", file=sys.stderr)
                status = 1
        else:
            desc = ftms.describe(args.uuid, data)
            print(f"{h}: {desc if desc is not None else 'no decoder for ' + args.uuid}")
            if desc and desc.startswith("DECODE ERROR"):
                status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())

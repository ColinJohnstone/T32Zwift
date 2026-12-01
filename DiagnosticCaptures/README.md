# Diagnostic captures

Real treadmill captures exported by the Mac app (**Diagnostics → Export JSON / Export CSV**).

> **This repository is public.** Anything committed here is visible to everyone.
> From app version 0.2 the export leaves out device serial numbers, your Mac's host
> name, and non-FTMS devices, including their entries in the scan log. **Exports from
> 0.1.0 still contain nearby devices' names in the event log, so don't commit those.**
> Open the JSON and check it before committing. To keep a capture out of git, put it in
> `DiagnosticCaptures/private/` (ignored). You can also attach the file to the
> Claude session instead of committing it.

## Naming

`YYYY-MM-DD-<what>.json`, for example `2026-12-02-t3-first-gatt-dump.json`.

## Analyse

```bash
python3 Tools/Diagnostics/analyze_export.py DiagnosticCaptures/2026-12-02-t3-first-gatt-dump.json
```

The analyser prints the advertising data, the full GATT table, the identified
protocol, the Treadmill Data fields actually sent, the notification rate,
fragmentation, gaps, and decode errors.

Once a real capture exists, representative packets from it are added to
`Shared/TestFixtures/` as regression fixtures.

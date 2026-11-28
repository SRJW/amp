# App-wide audit probes

```sh
python3 Tools/app_audit/probes.py --output docs/research/app-audit-probes.json
```

Standard-library Python, temporary SQLite in memory only. The rename scenario uses the checked-in database schema and a port of the pure FNV-1a identity function. The other probes verify source guards and illustrate the resulting state-machine/index behaviour. They do not execute Swift, AVAudioEngine, UIKit or WidgetKit, and do not touch the user's library. Source hashes are included to make the audited version explicit.

See [the complete audit](../../docs/research/app-wide-audit.md), including findings that still require native/device validation.

# AutoMix boundary audit

Run from the repository root:

```sh
python3 Tools/automix_lab/boundary_audit.py --output docs/research/automix-boundary-probes.json
```

Python standard library only. Reads the current Swift blend curves and compatibility tolerances, then computes ideal-grid beat drift and midpoint gain. It does not render audio, execute the iOS engine, estimate perceptual quality or emulate Apple's private AutoMix implementation. A missing source pattern fails explicitly so a future source change cannot silently leave this audit claiming to measure the new implementation.

Research and implementation design: [Apple Music AutoMix](../../docs/research/apple-music-automix.md). Settings inventory and proposed reorganisation: [Settings audit](../../docs/research/settings-audit.md).

#!/usr/bin/env python3
"""Arithmetic probes of amp's current blend policy, not an Apple AutoMix emulator.

Uses the checked-in Swift curve points and compatibility tolerances. No audio
quality claim: timing/power calculations assume stable, idealised beat grids.
"""
from pathlib import Path
import argparse
import json
import math
import re

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'Amp/Core/Playback/SmartBlendAutoMix.swift'


def curve(text, name):
    match = re.search(r'static let ' + name + r' = VolumeCurve\.of\((.*?)\n    \)', text, re.S)
    if not match:
        raise ValueError(f'Cannot find source curve: {name}')
    return [(float(x), float(y)) for x, y in re.findall(r'\(([0-9.]+),\s*([0-9.]+)\)', match.group(1))]


def at(points, t):
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        if x0 <= t <= x1:
            return y0 + (y1 - y0) * (t - x0) / (x1 - x0)
    raise ValueError('Progress outside curve')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    source = SOURCE.read_text()
    tolerance = re.search(r'let tolerance = candidate == incoming.periodMs \? ([0-9.]+) : ([0-9.]+)', source)
    if not tolerance:
        raise ValueError('Compatibility implementation changed; review this probe')
    direct, half_double = map(float, tolerance.groups())
    hint_fallback = re.search(r'return PulseEstimate\(periodMs: hintPeriod, phaseMs: ([0-9.]+), confidence: ([0-9.]+)\)', source)
    if not hint_fallback:
        raise ValueError('Hint fallback changed; review this probe')
    hint_phase, hint_confidence = map(float, hint_fallback.groups())
    cases = []
    for a, b in [(120, 120), (120, 128), (120, 136), (128, 92)]:
        p_a, p_b = 60000 / a, 60000 / b
        compatible = any(320 <= p <= 920 and abs(p_a - p) / min(p_a, p) <= (direct if i == 0 else half_double)
                         for i, p in enumerate([p_b, p_b * 2, p_b * .5]))
        overlap_s = 4
        cases.append(dict(outgoing_bpm=a, incoming_bpm=b, accepted_by_period_compatibility=compatible,
                          overlap_seconds=overlap_s,
                          extra_incoming_beats_after_overlap=(b - a) * overlap_s / 60,
                          eighth_beat_timestamp_difference_ms=abs(8 * p_a - 8 * p_b),
                          required_incoming_rate_to_match_outgoing=a / b))
    outgoing = curve(source, 'smoothOutgoingCurve')
    incoming = curve(source, 'smoothIncomingCurve')
    a, b = at(outgoing, .5), at(incoming, .5)
    report = dict(
        scope='Mathematical/static audit, not rendered audio or Apple implementation',
        source=str(SOURCE.relative_to(ROOT)),
        period_compatibility_tolerances=dict(direct=direct, half_double=half_double),
        tempo_cases=cases,
        midpoint_unfiltered_gain=dict(outgoing=a, incoming=b,
            uncorrelated_power_change_db=10 * math.log10(a*a + b*b),
            identical_in_phase_signal_change_db=20 * math.log10(a+b),
            qualification='Gain envelopes only. Real EQ/filtering, signal correlation and material affect the result.'),
        tempo_hint_without_audio=dict(phase_ms=hint_phase, confidence=hint_confidence,
            qualification='Static source audit of the missing-audio hint fallback, not confidence measured on musical audio.'),
    )
    rendered = json.dumps(report, indent=2, ensure_ascii=False) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered)
    print(rendered, end='')


if __name__ == '__main__':
    main()

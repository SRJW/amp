#!/usr/bin/env python3
"""Read-only source/SQLite probes. Does not launch amp or execute Swift/iOS DSP."""
from pathlib import Path
import argparse
import hashlib
import json
import re
import sqlite3

ROOT = Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text()


def method(source, name):
    match = re.search(r'    (?:private )?func ' + re.escape(name) + r'\(.*?(?=\n    (?:private )?func |\n    // MARK:|\Z)', source, re.S)
    if not match:
        raise ValueError('Source method changed: ' + name)
    return match.group()


def identity(text, basis, prime):
    value = basis
    units = text.encode('utf-16-le')
    for i in range(0, len(units), 2):
        value = ((value ^ int.from_bytes(units[i:i+2], 'little')) * prime) & ((1 << 64) - 1)
    return value - (1 << 64) if value >= 1 << 63 else value


def rename_probe():
    schema_source = read('Amp/Core/Database/LibraryDatabase.swift')
    match = re.search(r'private static let schemaV1 = """(.*?)"""', schema_source, re.S)
    if not match:
        raise ValueError('Database schema changed')
    algorithm = read('Amp/Core/Library/ArtistIdentity.swift')
    basis = int(re.search(r'offsetBasis: UInt64 = (0x[0-9A-Fa-f_]+)', algorithm).group(1).replace('_', ''), 16)
    prime = int(re.search(r'prime: UInt64 = ([0-9_]+)', algorithm).group(1).replace('_', ''))
    scanner = read('Amp/Core/Library/LibraryScanner.swift')
    assert 'IdentityHash.of("file:\\(path)")' in scanner
    assert 'DELETE FROM songs WHERE id IN' in scanner
    old = identity('file:track.mp3', basis, prime)
    new = identity('file:Album/renamed.mp3', basis, prime)
    db = sqlite3.connect(':memory:')
    db.executescript(match.group(1))

    def song(id_, path, favorite):
        values = {}
        for _, column, kind, required, default, _ in db.execute('PRAGMA table_info(songs)'):
            if required and default is None:
                values[column] = 0 if 'INT' in kind.upper() else ''
        values.update(id=id_, title='Track', artist='Artist', album='Album', file_path=path,
                      uri=path, duration_ms=120000, is_favorite=favorite)
        keys = list(values)
        db.execute('INSERT INTO songs (' + ','.join(keys) + ') VALUES (' + ','.join('?' for _ in keys) + ')',
                   [values[k] for k in keys])
    song(old, 'track.mp3', 1)
    db.execute("INSERT INTO playlists(id,name,created_at,updated_at) VALUES(1,'Owned playlist',0,0)")
    db.execute('INSERT INTO playlist_song_cross_ref VALUES(1,?,0)', (old,))
    db.execute('INSERT INTO listening_stats VALUES(?,?,?,?,?)', ('2026-11', old, 3, 90000, 1))
    db.execute("INSERT INTO track_bookmarks(song_id,position_ms,label,created_at) VALUES(?,30000,'Mark',0)", (old,))
    query = 'SELECT COUNT(*) FROM playlist_song_cross_ref p JOIN songs s ON s.id=p.song_id WHERE p.playlist_id=1'
    before = db.execute(query).fetchone()[0]
    # Model the scanner's old-path removal and new-path insertion using its actual schema.
    db.execute('DELETE FROM songs WHERE id=?', (old,))
    song(new, 'Album/renamed.mp3', 0)
    result = dict(method='Actual checked-in SQLite schema plus a Python port of the pure identity hash; not an iOS scanner run',
                  old_id=old, renamed_id=new, visible_playlist_entries_before=before,
                  visible_playlist_entries_after=db.execute(query).fetchone()[0],
                  stored_playlist_references_after=db.execute('SELECT COUNT(*) FROM playlist_song_cross_ref').fetchone()[0],
                  renamed_song_favorite=db.execute('SELECT is_favorite FROM songs WHERE id=?', (new,)).fetchone()[0],
                  stats_linked_to_new_id=db.execute('SELECT COUNT(*) FROM listening_stats WHERE song_id=?', (new,)).fetchone()[0],
                  bookmarks_linked_to_new_id=db.execute('SELECT COUNT(*) FROM track_bookmarks WHERE song_id=?', (new,)).fetchone()[0])
    assert before == 1 and result['visible_playlist_entries_after'] == 0 and old != new
    db.close()
    return result


def sleep_probe():
    source = read('Amp/Core/Playback/PlayerController.swift')
    finish = method(source, 'entryFinished')
    assert finish.index('guard entryId == state.currentEntry?.id') < finish.index('if sleepTimerEndOfTrack')
    for name in ['checkTransition', 'reevaluateTransition', 'checkGapless']:
        assert 'sleepTimerEndOfTrack' not in method(source, name), 'Sleep transition policy changed; review probe'
    engine = read('Amp/Core/Playback/AudioEngine.swift')
    completion = method(engine, 'segmentFinished')
    assert completion.index('if deck === other') < completion.index('onEntryFinished?')
    assert 'return' in completion[completion.index('if deck === other'):completion.index('onEntryFinished?')]
    return dict(method='Static guard verification and illustrative event model, not rendered audio',
                events=['A is current; end-of-track timer is armed',
                        'Automatic mix starts B before A finishes',
                        'Pending transition commits current entry B',
                        'Engine retires outgoing A without forwarding its completion as a current-entry end',
                        'Any already queued A callback is rejected by the current-entry guard before timer handling'],
                result='End-of-track stopping is not enforced at that mixed A/B boundary')


def alphabet_probe():
    source = read('Amp/Features/Library/SongAlphabetNavigation.swift')
    assert 'if result[letter] == nil { result[letter] = index }' in source
    titles = ['Zulu', 'Alpha', 'Zebra', 'Beta']
    anchors = {}
    for index, title in enumerate(titles):
        anchors.setdefault(title[0], index)
    positions = [anchors[k] for k in sorted(anchors)]
    return dict(method='Illustration of first-letter anchors for an already nonalphabetical list',
                current_order=titles, anchors=anchors, alphabetical_rail_target_rows=positions,
                monotonic=positions == sorted(positions),
                result='The Z group is split across rows 0 and 2; the alphabetical rail is not a contiguous section index')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    files = ['Amp/Core/Database/LibraryDatabase.swift', 'Amp/Core/Library/LibraryScanner.swift',
             'Amp/Core/Library/ArtistIdentity.swift', 'Amp/Core/Playback/PlayerController.swift',
             'Amp/Core/Playback/AudioEngine.swift',
             'Amp/Features/Library/SongAlphabetNavigation.swift']
    report = dict(scope='Audit evidence; no app files or user data are modified',
                  rename=rename_probe(), end_of_track_timer=sleep_probe(), alphabet=alphabet_probe(),
                  source_sha256={p: hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in files})
    data = json.dumps(report, indent=2, ensure_ascii=False) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(data)
    print(data, end='')


if __name__ == '__main__':
    main()

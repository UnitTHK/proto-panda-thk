#!/usr/bin/env python3
"""Convert a Bad Apple!! video + MIDI file into Proto Panda PBA1 binary format."""

from __future__ import annotations

import argparse
import math
import os
import struct
import subprocess
import sys
from typing import Dict, List, Optional, Tuple


NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def midi_note_name(note: int) -> str:
    return f"{NOTE_NAMES[note % 12]}{(note // 12) - 1}"


def midi_note_to_freq(note: int) -> int:
    freq = round(440.0 * (2.0 ** ((note - 69) / 12.0)))
    return max(50, min(8000, freq))


def read_vlq(data: bytes, pos: int) -> Tuple[int, int]:
    val = 0
    while True:
        b = data[pos]
        pos += 1
        val = (val << 7) | (b & 0x7F)
        if not (b & 0x80):
            return val, pos


def parse_midi(path: str) -> Tuple[int, List[Tuple[int, int]], List[List[Tuple[int, int, int, int]]]]:
    """Parse a Standard MIDI File.

    Returns (ticks_per_quarter, tempo_events, tracks) where:
      - tempo_events is list of (tick, us_per_quarter)
      - tracks is list of lists of (start_tick, end_tick, channel, note)
    """
    with open(path, "rb") as f:
        data = f.read()

    if len(data) < 14 or data[0:4] != b"MThd":
        raise ValueError(f"Invalid MIDI header in {path}")

    hdr_len = struct.unpack(">I", data[4:8])[0]
    fmt, ntrks, division = struct.unpack(">HHH", data[8:14])
    if division & 0x8000:
        raise ValueError("SMPTE MIDI timecode division is not supported")

    tpq = division
    pos = 8 + hdr_len
    tempo_events: List[Tuple[int, int]] = [(0, 500000)]
    tracks: List[List[Tuple[int, int, int, int]]] = []

    for _ in range(ntrks):
        if pos + 8 > len(data) or data[pos : pos + 4] != b"MTrk":
            raise ValueError("Missing MTrk chunk")
        trk_len = struct.unpack(">I", data[pos + 4 : pos + 8])[0]
        pos += 8
        end = pos + trk_len
        tick = 0
        running_status = 0
        active: Dict[Tuple[int, int], List[int]] = {}
        notes: List[Tuple[int, int, int, int]] = []

        while pos < end:
            delta, pos = read_vlq(data, pos)
            tick += delta
            if pos >= end:
                break

            status = data[pos]
            if status < 0x80:
                if running_status == 0:
                    raise ValueError("Invalid MIDI running status")
                status = running_status
            else:
                pos += 1
                if status < 0xF0:
                    running_status = status

            msg_type = status & 0xF0
            channel = status & 0x0F

            if msg_type == 0x90:  # Note On
                note = data[pos]
                vel = data[pos + 1]
                pos += 2
                if vel > 0:
                    active.setdefault((channel, note), []).append(tick)
                else:
                    starts = active.get((channel, note))
                    if starts:
                        s_tick = starts.pop(0)
                        if tick > s_tick:
                            notes.append((s_tick, tick, channel, note))
            elif msg_type == 0x80:  # Note Off
                note = data[pos]
                pos += 2
                starts = active.get((channel, note))
                if starts:
                    s_tick = starts.pop(0)
                    if tick > s_tick:
                        notes.append((s_tick, tick, channel, note))
            elif msg_type in (0xA0, 0xB0, 0xE0):
                pos += 2
            elif msg_type in (0xC0, 0xD0):
                pos += 1
            elif status == 0xFF:  # Meta event
                meta_type = data[pos]
                pos += 1
                mlen, pos = read_vlq(data, pos)
                if meta_type == 0x51 and mlen == 3:
                    us_per_q = (data[pos] << 16) | (data[pos + 1] << 8) | data[pos + 2]
                    tempo_events.append((tick, us_per_q))
                pos += mlen
            elif status in (0xF0, 0xF7):  # SysEx
                slen, pos = read_vlq(data, pos)
                pos += slen
            else:
                raise ValueError(f"Unsupported MIDI status byte 0x{status:02X}")

        pos = end
        tracks.append(notes)

    tempo_events.sort(key=lambda x: x[0])
    # Deduplicate tempo changes at identical ticks (keep last).
    dedup_tempo: List[Tuple[int, int]] = []
    for t, us in tempo_events:
        if dedup_tempo and dedup_tempo[-1][0] == t:
            dedup_tempo[-1] = (t, us)
        else:
            dedup_tempo.append((t, us))

    return tpq, dedup_tempo, tracks


def build_tick_to_ms(tpq: int, tempo_events: List[Tuple[int, int]]):
    segments: List[Tuple[int, float, float]] = []
    cur_tick = 0
    cur_ms = 0.0
    cur_us = tempo_events[0][1]

    for t, us in tempo_events:
        if t > cur_tick:
            cur_ms += ((t - cur_tick) / tpq) * (cur_us / 1000.0)
            cur_tick = t
        cur_us = us
        segments.append((cur_tick, cur_ms, cur_us / (tpq * 1000.0)))

    def tick_to_ms(tick: int) -> float:
        lo, hi = 0, len(segments) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if segments[mid][0] <= tick:
                lo = mid
            else:
                hi = mid - 1
        base_tick, base_ms, ms_per_tick = segments[lo]
        return base_ms + (tick - base_tick) * ms_per_tick

    return tick_to_ms


def select_melody_notes(
    tracks: List[List[Tuple[int, int, int, int]]], track_idx: Optional[int]
) -> List[Tuple[int, int, int]]:
    """Return [(start_tick, end_tick, pitch), ...] excluding percussion channel 9."""
    if track_idx is not None:
        if track_idx < 0 or track_idx >= len(tracks):
            raise ValueError(f"--track {track_idx} out of range (0..{len(tracks)-1})")
        return [(s, e, n) for (s, e, ch, n) in tracks[track_idx] if ch != 9]

    candidates = []
    for idx, trk in enumerate(tracks):
        melodic = [(s, e, n) for (s, e, ch, n) in trk if ch != 9]
        if not melodic:
            continue
        pitches = sorted(n for (_, _, n) in melodic)
        median_pitch = pitches[len(pitches) // 2]
        # Prefer active lead tracks in normal melodic register.
        score = len(melodic) * (1.5 if median_pitch >= 58 else 0.7)
        candidates.append((score, idx, melodic))

    if not candidates:
        return []
    candidates.sort(key=lambda x: x[0], reverse=True)
    return candidates[0][2]


def reduce_to_monophonic(notes_ms: List[Tuple[float, float, int]]) -> List[Tuple[float, float, int]]:
    """Sweep overlapping intervals, keeping the highest active pitch at any instant."""
    if not notes_ms:
        return []

    events: List[Tuple[float, int, int]] = []
    for s, e, p in notes_ms:
        if e > s:
            events.append((s, 1, p))
            events.append((e, -1, p))
    events.sort(key=lambda x: x[0])

    active: Dict[int, int] = {}
    mono: List[Tuple[float, float, int]] = []
    cur_pitch: Optional[int] = None
    seg_start = 0.0

    i = 0
    n_events = len(events)
    while i < n_events:
        t = events[i][0]
        while i < n_events and events[i][0] == t:
            _, kind, pitch = events[i]
            if kind == 1:
                active[pitch] = active.get(pitch, 0) + 1
            else:
                cnt = active.get(pitch, 0) - 1
                if cnt <= 0:
                    active.pop(pitch, None)
                else:
                    active[pitch] = cnt
            i += 1

        next_pitch = max(active.keys()) if active else None
        if next_pitch != cur_pitch:
            if cur_pitch is not None and t - seg_start >= 15.0:
                mono.append((seg_start, t, cur_pitch))
            cur_pitch = next_pitch
            seg_start = t

    return mono


def detect_video_audio_onset_ms(video_path: str) -> Optional[float]:
    """Detect first audible onset (ms) in the video's audio track via ffmpeg."""
    cmd = [
        "ffmpeg",
        "-v",
        "error",
        "-i",
        video_path,
        "-vn",
        "-ac",
        "1",
        "-ar",
        "8000",
        "-f",
        "s16le",
        "-",
    ]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode != 0 or not proc.stdout:
        return None

    pcm = proc.stdout
    sample_count = len(pcm) // 2
    samples = struct.unpack(f"<{sample_count}h", pcm[: sample_count * 2])

    # 10 ms windows (80 samples at 8000 Hz)
    win = 80
    for idx in range(0, len(samples) - win, win):
        peak = max(abs(s) for s in samples[idx : idx + win])
        if peak >= 600:
            return (idx / 8000.0) * 1000.0
    return None


def prepare_buzzer_notes(
    midi_path: str,
    video_duration_ms: float,
    video_audio_onset_ms: Optional[float],
    midi_offset_ms: Optional[float],
    midi_scale: float,
    track_idx: Optional[int],
) -> List[Tuple[int, int, int]]:
    tpq, tempo_events, tracks = parse_midi(midi_path)
    tick_to_ms = build_tick_to_ms(tpq, tempo_events)
    raw_notes = select_melody_notes(tracks, track_idx)
    if not raw_notes:
        return []

    notes_ms = [(tick_to_ms(s) * midi_scale, tick_to_ms(e) * midi_scale, p) for (s, e, p) in raw_notes]
    mono = reduce_to_monophonic(notes_ms)
    if not mono:
        return []

    first_note_ms = mono[0][0]
    if midi_offset_ms is not None:
        offset = midi_offset_ms
    elif video_audio_onset_ms is not None:
        offset = video_audio_onset_ms - first_note_ms
    else:
        offset = 0.0

    print(
        f"MIDI info: tpq={tpq}, tracks={len(tracks)}, mono_notes={len(mono)}, "
        f"first_note={first_note_ms:.1f}ms, audio_onset={video_audio_onset_ms}, "
        f"applied_offset={offset:.1f}ms, scale={midi_scale}"
    )

    shifted: List[Tuple[float, float, int]] = []
    for s, e, p in mono:
        ns = s + offset
        ne = e + offset
        if ne <= 0 or ns >= video_duration_ms:
            continue
        ns = max(0.0, ns)
        ne = min(video_duration_ms, ne)
        if ne - ns >= 12.0:
            shifted.append((ns, ne, p))

    packed: List[Tuple[int, int, int]] = []
    for idx, (s, e, p) in enumerate(shifted):
        dur = e - s
        if idx + 1 < len(shifted):
            gap_to_next = shifted[idx + 1][0] - s
            if gap_to_next > 30.0:
                dur = min(dur, gap_to_next - 15.0)
        if dur > 45.0:
            dur -= 15.0

        start_cs = max(0, min(65535, int(round(s / 10.0))))
        dur_ms = max(1, min(65535, int(round(dur))))
        freq_hz = midi_note_to_freq(p)
        packed.append((start_cs, dur_ms, freq_hz))

    return packed


def encode_frame_rects(bits: List[int], width: int, height: int, target_val: int) -> List[Tuple[int, int, int, int]]:
    """Greedy horizontal run + vertical merge rectangle encoder."""
    active_rects: Dict[Tuple[int, int], List[int]] = {}
    finished: List[Tuple[int, int, int, int]] = []

    for y in range(height):
        row_offset = y * width
        row_runs: List[Tuple[int, int]] = []
        x = 0
        while x < width:
            if bits[row_offset + x] == target_val:
                start_x = x
                while x < width and bits[row_offset + x] == target_val:
                    x += 1
                row_runs.append((start_x, x - start_x))
            else:
                x += 1

        next_active: Dict[Tuple[int, int], List[int]] = {}
        run_set = set(row_runs)

        for key, rect in active_rects.items():
            if key in run_set:
                rect[3] += 1
                next_active[key] = rect
            else:
                finished.append((rect[0], rect[1], rect[2], rect[3]))

        for key in row_runs:
            if key not in next_active:
                next_active[key] = [key[0], y, key[1], 1]

        active_rects = next_active

    for rect in active_rects.values():
        finished.append((rect[0], rect[1], rect[2], rect[3]))

    return finished


def decode_video_frames(
    video_path: str, width: int, height: int, fps: int, threshold: int, crop: Optional[str]
) -> Tuple[List[Tuple[int, List[Tuple[int, int, int, int]]]], List[List[int]]]:
    filters = []
    if crop:
        filters.append(f"crop={crop}")
    filters.append(f"fps={fps}")
    filters.append(f"scale={width}:{height}:flags=area")
    vf = ",".join(filters)

    cmd = [
        "ffmpeg",
        "-v",
        "error",
        "-i",
        video_path,
        "-vf",
        vf,
        "-f",
        "rawvideo",
        "-pix_fmt",
        "gray",
        "-",
    ]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    frame_size = width * height
    frames_encoded: List[Tuple[int, List[Tuple[int, int, int, int]]]] = []
    sample_bits: Dict[int, List[int]] = {}

    assert proc.stdout is not None
    idx = 0
    while True:
        buf = proc.stdout.read(frame_size)
        if not buf or len(buf) < frame_size:
            break
        bits = [1 if b >= threshold else 0 for b in buf]
        rects_white = encode_frame_rects(bits, width, height, 1)
        rects_black = encode_frame_rects(bits, width, height, 0)
        if len(rects_white) <= len(rects_black):
            frames_encoded.append((0, rects_white))
        else:
            frames_encoded.append((1, rects_black))

        if idx in (fps * 15, fps * 45, fps * 90, fps * 150):
            sample_bits[idx] = bits
        idx += 1

    stderr = proc.stderr.read().decode("utf-8", errors="replace") if proc.stderr else ""
    ret = proc.wait()
    if ret != 0:
        raise RuntimeError(f"ffmpeg failed ({ret}): {stderr}")

    return frames_encoded, [sample_bits[k] for k in sorted(sample_bits.keys())]


def print_ascii_preview(bits: List[int], width: int, height: int, label: str) -> None:
    print(f"--- {label} ---")
    for y in range(0, height, 2):
        line = []
        for x in range(width):
            top = bits[y * width + x]
            bot = bits[(y + 1) * width + x] if y + 1 < height else 0
            if top and bot:
                line.append("#")
            elif top:
                line.append("^")
            elif bot:
                line.append(".")
            else:
                line.append(" ")
        print("".join(line))


def main() -> int:
    parser = argparse.ArgumentParser(description="Convert Bad Apple!! video + MIDI to Proto Panda PBA1 binary.")
    parser.add_argument("--video", required=True, help="Input video file path")
    parser.add_argument("--midi", default=None, help="Optional input MIDI file path")
    parser.add_argument("--out", default="scripts/badapple.bin", help="Output .bin path")
    parser.add_argument("--width", type=int, default=44, help="Target frame width (default: 44)")
    parser.add_argument("--height", type=int, default=32, help="Target frame height (default: 32)")
    parser.add_argument("--fps", type=int, default=20, help="Target playback FPS (default: 20)")
    parser.add_argument("--threshold", type=int, default=128, help="Luma binarization threshold 0..255")
    parser.add_argument("--crop", default=None, help="Optional ffmpeg crop filter w:h:x:y")
    parser.add_argument("--midi-offset-ms", type=float, default=None, help="Override MIDI start offset in ms")
    parser.add_argument("--midi-scale", type=float, default=1.0, help="MIDI time scale factor")
    parser.add_argument("--track", type=int, default=None, help="Optional MIDI track index")
    args = parser.parse_args()

    frames, samples = decode_video_frames(args.video, args.width, args.height, args.fps, args.threshold, args.crop)
    if not frames:
        raise RuntimeError("No video frames decoded")

    video_duration_ms = (len(frames) / args.fps) * 1000.0
    notes: List[Tuple[int, int, int]] = []
    if args.midi:
        audio_onset = detect_video_audio_onset_ms(args.video)
        notes = prepare_buzzer_notes(
            args.midi,
            video_duration_ms,
            audio_onset,
            args.midi_offset_ms,
            args.midi_scale,
            args.track,
        )

    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "wb") as f:
        header = struct.pack(
            "<4sBBBBIHH",
            b"PBA1",
            args.width,
            args.height,
            args.fps,
            0,
            len(frames),
            len(notes),
            0,
        )
        f.write(header)
        for start_cs, dur_ms, freq_hz in notes:
            f.write(struct.pack("<HHH", start_cs, dur_ms, freq_hz))
        for bg, rects in frames:
            f.write(struct.pack("<BH", bg, len(rects)))
            for x, y, w, h in rects:
                f.write(struct.pack("<BBBB", x, y, w, h))

    file_size = os.path.getsize(args.out)
    rect_counts = [len(r) for (_, r) in frames]
    avg_rects = sum(rect_counts) / len(rect_counts)
    max_rects = max(rect_counts)

    print(
        f"Wrote {args.out}: {file_size} bytes ({file_size / 1024:.1f} KB), "
        f"{len(frames)} frames ({video_duration_ms / 1000:.2f}s @ {args.fps}fps), "
        f"{len(notes)} notes, avg_rects={avg_rects:.1f}, max_rects={max_rects}"
    )

    if notes:
        print("First 20 buzzer notes:")
        for idx, (scs, dur, freq) in enumerate(notes[:20]):
            midi_approx = round(69 + 12 * math.log2(freq / 440.0))
            print(f"  #{idx + 1:02d} t={scs * 10:5d}ms dur={dur:4d}ms freq={freq:4d}Hz (~{midi_note_name(midi_approx)})")

    sample_times = [15, 45, 90, 150]
    for st, bits in zip(sample_times, samples):
        print_ascii_preview(bits, args.width, args.height, f"Sample @ {st}s")

    return 0


if __name__ == "__main__":
    sys.exit(main())

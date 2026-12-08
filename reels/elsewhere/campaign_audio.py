"""Local soundtrack synthesis and dialogue mix for the Elsewhere campaign."""

from array import array
from math import exp, pi, sin, sqrt
from pathlib import Path
import subprocess
import wave


RATE = 44100


def score(path, duration, starts):
    length = round(duration * RATE)
    left, right = array('f', [0]) * length, array('f', [0]) * length

    def pluck(at, midi, level, pan, tail):
        frequency = 440 * 2 ** ((midi - 69) / 12)
        first = round(at * RATE)
        attack = 0.023
        a, b = sqrt(1 - pan), sqrt(pan)
        for i in range(min(round(tail * RATE), length - first)):
            t = i / RATE
            gain = level * min(t / attack, 1) * exp(-4.4 * t / tail)
            angle = 2 * pi * frequency * t
            sample = gain * (sin(angle) + .25 * sin(angle * 2.002) + .09 * sin(angle * 3.005))
            left[first + i] += sample * a
            right[first + i] += sample * b

    chords = ((50, 57, 65, 69, 76), (46, 57, 62, 65, 72),
              (53, 60, 67, 69, 77), (48, 55, 62, 64, 74))
    for bar, first in enumerate(range(0, round(duration), 4)):
        chord = chords[bar % len(chords)]
        for index, note in enumerate((0, 1, 2, 4, 3, 2, 1)):
            pluck(first + .04 + index * .55, chord[note], .08 if note == 0 else .043,
                  .36 if index % 2 else .65, 2.3 if note == 0 else 1.46)

    for at, pitch in ((starts['choice'], 81), (starts['demo'], 74), (starts['demo'] + 3.82, 84),
                      (starts['demo'] + 4.65, 88), (starts['payoff'], 77), (starts['close'], 81)):
        pluck(at, pitch, .048, .54, 1.15)
    for index in range(19):
        pluck(starts['demo'] + .84 + index * .117, 93 + index % 3, .011, .50, .09)

    pcm = array('h')
    for i, (a, b) in enumerate(zip(left, right)):
        t = i / RATE
        envelope = min(1, t / .15, (duration - t) / 1.2)
        pcm.extend((round(a * envelope * 32767), round(b * envelope * 32767)))
    with wave.open(str(path), 'wb') as audio:
        audio.setparams((2, 2, RATE, 0, 'NONE', 'not compressed'))
        audio.writeframes(pcm.tobytes())


def mix(ffmpeg, clips, config, starts, duration, temporary):
    """Mix the recorded scene dialogue and room sound with the score."""
    temporary = Path(temporary)
    soundtrack = temporary / 'score.wav'
    score(soundtrack, duration, starts)
    args = [ffmpeg, '-nostdin', '-v', 'error', '-i', str(soundtrack)]
    filters = ['[0:a]volume=0.92[score]']
    labels = ['score']

    for shot in config['shots']:
        name = shot['id']
        if 'file' not in shot:
            continue
        args += ['-ss', str(shot.get('in', 0)), '-t', str(shot['duration']), '-i', str(clips / shot['file'])]
        gain = {'hero': .96, 'choice': .91, 'payoff': .89, 'solo': .3, 'close': .85}[name]
        delay = round(starts[name] * 1000)
        fade = max(0, shot['duration'] - .18)
        filters.append(f'[{len(labels)}:a]highpass=f=82,volume={gain},afade=t=in:d=0.08,'
                       f'afade=t=out:st={fade}:d=0.18,adelay={delay}:all=1[{name}]')
        labels.append(name)

    mix_out = temporary / 'mix.wav'
    tracks = ''.join(f'[{name}]' for name in labels)
    filters.append(f'{tracks}amix=inputs={len(labels)}:duration=first:normalize=0,alimiter=limit=0.9[mix]')
    subprocess.run(args + ['-filter_complex', ';'.join(filters), '-map', '[mix]', '-t', str(duration),
                           '-ar', str(RATE), '-c:a', 'pcm_s16le', str(mix_out)], check=True)
    return mix_out

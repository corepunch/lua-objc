"""Beat-matched score, interface sound design and dialogue mix for the Elsewhere campaign."""

from array import array
from math import exp, floor, pi, sin, sqrt, tanh
from pathlib import Path
import random
import subprocess
import wave


RATE = 44100
BPM = 120
BEAT = 60 / BPM
BAR = 4 * BEAT
TAU = 2 * pi
# D minor's i-VI-III-VII, one chord per bar; the end card resolves to F.
CHORDS = ((50, 57, 62, 65, 69), (46, 53, 58, 62, 65), (53, 60, 65, 69, 72), (48, 55, 60, 64, 67))
RESOLVE = (53, 60, 65, 69, 72)
ARPEGGIO = (0, 2, 3, 4, 3, 2, 1, 2)


def frequency(midi):
    return 440 * 2 ** ((midi - 69) / 12)


class Bus:
    def __init__(self, duration):
        self.length = round(duration * RATE)
        self.left = array('f', [0]) * self.length
        self.right = array('f', [0]) * self.length
        generator = random.Random(11)
        self.noise = array('f', (generator.uniform(-1, 1) for _ in range(RATE)))

    def span(self, at, seconds):
        first = max(0, round(at * RATE))
        return first, max(0, min(round(seconds * RATE), self.length - first))

    def write(self, first, samples, pan):
        a, b = sqrt(1 - pan), sqrt(pan)
        left, right = self.left, self.right
        for i, sample in enumerate(samples):
            left[first + i] += sample * a
            right[first + i] += sample * b

    def pluck(self, at, midi, level, pan=.5, tail=.6):
        first, count = self.span(at, tail)
        step = TAU * frequency(midi) / RATE
        decay = 5 / (tail * RATE)
        self.write(first, (level * min(1, i / 60) * exp(-decay * i)
                           * (sin(step * i) + .3 * sin(2.002 * step * i) + .12 * sin(3.004 * step * i))
                           for i in range(count)), pan)

    def pad(self, at, notes, seconds, level):
        first, count = self.span(at, seconds + .6)
        attack, release = .35 * RATE, seconds * RATE
        for index, midi in enumerate(notes):
            step = TAU * frequency(midi) / RATE
            pan = .25 + .5 * index / max(1, len(notes) - 1)
            self.write(first, (level * min(1, i / attack) * (1 if i < release else exp(-(i - release) / (.2 * RATE)))
                               * (sin(step * i) + sin(1.004 * step * i) * .7) for i in range(count)), pan)

    def kick(self, at, level):
        first, count = self.span(at, .4)
        phase, samples = 0, []
        for i in range(count):
            t = i / RATE
            phase += TAU * (46 + 110 * exp(-t / .035)) / RATE
            samples.append(level * exp(-t / .16) * sin(phase) + level * .5 * exp(-t / .004) * self.noise[i])
        self.write(first, samples, .5)

    def clap(self, at, level):
        first, count = self.span(at, .24)
        noise, low = self.noise, 0
        samples = []
        for i in range(count):
            t = i / RATE
            sample = noise[(i * 7 + 3000) % RATE]
            low += .35 * (sample - low)
            bursts = sum(exp(-(t - start) / .006) for start in (0, .011, .022) if t >= start)
            samples.append(level * (sample - low) * (bursts * .5 + exp(-t / .07)))
        self.write(first, samples, .55)

    def hat(self, at, level, length=.045, pan=.62):
        first, count = self.span(at, length * 4)
        noise, low, samples = self.noise, 0, []
        for i in range(count):
            sample = noise[(i * 13 + 9000) % RATE]
            low += .55 * (sample - low)
            samples.append(level * (sample - low) * exp(-i / (length * RATE)))
        self.write(first, samples, pan)

    def bass(self, at, midi, seconds, level):
        first, count = self.span(at, seconds)
        step = TAU * frequency(midi) / RATE
        release = count - 400
        self.write(first, (level * min(1, i / 80) * (1 if i < release else (count - i) / 400) * exp(-i / (RATE * .9))
                           * (sin(step * i) + .35 * sin(2 * step * i) + .12 * sin(3 * step * i))
                           for i in range(count)), .5)

    def sweep(self, at, seconds, level, rising=True):
        """Filtered noise and a rising tone: a riser, or a reversed cymbal when it swells into a hit."""
        first, count = self.span(at, seconds)
        noise, low, phase, samples = self.noise, 0, 0, []
        for i in range(count):
            p = i / count
            shape = p ** 2.2 if rising else p ** 4
            cutoff = .02 + .6 * shape
            sample = noise[(i * 3 + 500) % RATE]
            low += cutoff * (sample - low)
            phase += TAU * (180 + 900 * p * p) / RATE
            samples.append(level * shape * (low * 1.4 + (.25 * sin(phase) if rising else 0)))
        self.write(first, samples, .5)

    def impact(self, at, level):
        self.kick(at, level)
        first, count = self.span(at, 2.2)
        noise, low, samples = self.noise, 0, []
        for i in range(count):
            t = i / RATE
            sample = noise[(i * 5 + 7000) % RATE]
            low += .25 * (sample - low)
            samples.append(level * (.5 * (sample - low) * exp(-t / .55) + .7 * sin(TAU * 41 * t) * exp(-t / .5)))
        self.write(first, samples, .5)

    def whoosh(self, at, level):
        first, count = self.span(at - .12, .3)
        noise, low, samples = self.noise, 0, []
        for i in range(count):
            p = i / count
            sample = noise[(i * 11 + 2000) % RATE]
            low += (.05 + .3 * p) * (sample - low)
            samples.append(level * sin(pi * p) ** 2 * low * 1.6)
        self.write(first, samples, .4)

    def blip(self, at, level, low, high, seconds=.07, pan=.5):
        first, count = self.span(at, seconds)
        phase, samples = 0, []
        for i in range(count):
            p = i / count
            phase += TAU * (low + (high - low) * p) / RATE
            samples.append(level * sin(phase) * (1 - p) ** 2)
        self.write(first, samples, pan)


def section(moment, starts):
    if moment < starts['choice']:
        return 'intro'
    if moment < starts['demo']:
        return 'verse'
    if moment < starts['solo']:
        return 'drop'
    if moment < starts['library']:
        return 'break'
    if moment < starts['close']:
        return 'peak'
    if moment < starts['close'] + BAR:
        return 'outro'
    return 'end'


def arrange(bus, duration, starts):
    for bar in range(floor(duration / BAR)):
        at = bar * BAR
        part = section(at, starts)
        chord = RESOLVE if part == 'end' else CHORDS[bar % len(CHORDS)]
        root = chord[0] - 12
        if part in ('intro', 'break', 'outro', 'end'):
            bus.pad(at, chord[1:], BAR if part != 'end' else BAR * .5, .022)
        if part == 'end':
            for index, midi in enumerate(chord):
                bus.pluck(at, midi + 12, .05, .2 + .15 * index, 2.4)
            bus.bass(at, root, 1.6, .12)
            continue
        sixteenths = part in ('drop', 'peak')
        steps = 16 if sixteenths else 8
        for step in range(steps):
            note = chord[ARPEGGIO[step % 8]] + 12
            moment = at + step * BAR / steps
            bus.pluck(moment, note, .03 if part == 'intro' else .034, .3 if step % 2 else .7, .32 if sixteenths else .55)
            if part == 'peak' and step % 2 == 0:
                bus.pluck(moment, note + 12, .016, .8, .25)
        for beat in range(4):
            moment = at + beat * BEAT
            if part in ('drop', 'peak') or (part in ('verse', 'outro') and beat % 2 == 0) or (part == 'intro' and beat == 0):
                bus.kick(moment, .55 if part != 'intro' else .4)
            if part in ('verse', 'drop', 'peak') and beat % 2:
                bus.clap(moment, .17)
            if part != 'intro' or bar > 0:
                bus.hat(moment + BEAT / 2, .07 if part in ('drop', 'peak') else .045)
            if part in ('drop', 'peak'):
                bus.hat(moment + BEAT / 4, .025, .02, .38)
                bus.hat(moment + 3 * BEAT / 4, .025, .02, .38)
                bus.bass(moment, root, BEAT * .45, .16)
                bus.bass(moment + BEAT / 2, root + (12 if beat % 2 else 0), BEAT * .45, .13)
            elif part in ('verse', 'outro'):
                bus.bass(moment, root, BEAT * .9, .14)
        if part == 'break':
            for step in range(8):
                bus.clap(at + BAR - BEAT * 2 + step * BEAT / 4, .05 + .02 * step)
    for step in range(4):
        bus.clap(starts['demo'] - BEAT + step * BEAT / 4, .06 + .03 * step)
    bus.sweep(starts['demo'] - 1.0, 1.0, .1)
    bus.sweep(starts['solo'], starts['library'] - starts['solo'], .26)
    bus.sweep(starts['close'] - 1.0, 1.0, .14, rising=False)
    for at, level in ((starts['demo'], .5), (starts['library'], .62), (starts['close'], .3)):
        bus.impact(at, level)


def design(bus, cues):
    """Interface sounds that land with the on-screen motion."""
    for kind, at in cues:
        if kind == 'whoosh':
            bus.whoosh(at, .11)
        elif kind == 'type':
            bus.hat(at, .03, .006, .45)
        elif kind == 'send':
            bus.blip(at, .1, 520, 1250)
        elif kind == 'reply':
            bus.blip(at, .04, 1600, 1500, .05, .6)
        elif kind == 'tick':
            bus.blip(at, .035, 2400, 2200, .03, .4)
        elif kind == 'card':
            bus.whoosh(at + .1, .06)
        elif kind == 'points':
            for index, midi in enumerate((84, 88, 91, 96)):
                bus.pluck(at + index * .06, midi, .045, .3 + .13 * index, .7)
        elif kind == 'logo':
            bus.impact(at, .55)


def score(path, duration, starts, cues, speech):
    bus = Bus(duration)
    arrange(bus, duration, starts)
    design(bus, cues)
    pcm = array('h')
    for i, (a, b) in enumerate(zip(bus.left, bus.right)):
        t = i / RATE
        # Duck the score under dialogue so every spoken line reads clearly.
        duck = max((min(1, (t - start + .12) / .12, (until + .2 - t) / .2) for start, until in speech
                    if start - .12 <= t <= until + .2), default=0)
        gain = (1 - .5 * duck) * min(1, t / .02, (duration - t) / .6)
        pcm.extend((round(tanh(a * gain * 1.2) * 30000), round(tanh(b * gain * 1.2) * 30000)))
    with wave.open(str(path), 'wb') as audio:
        audio.setparams((2, 2, RATE, 0, 'NONE', 'not compressed'))
        audio.writeframes(pcm.tobytes())


def speech_windows(config, starts):
    shots = {shot['id']: shot for shot in config['shots']}
    return [(starts[cue['shot']] + cue['at'] - shots[cue['shot']]['in'],
             starts[cue['shot']] + cue['until'] - shots[cue['shot']]['in']) for cue in config['speech']]


def mix(ffmpeg, clips, config, starts, duration, cues, temporary):
    """Mix the recorded scene dialogue and room sound with the score."""
    temporary = Path(temporary)
    soundtrack = temporary / 'score.wav'
    score(soundtrack, duration, starts, cues, speech_windows(config, starts))
    args = [ffmpeg, '-nostdin', '-v', 'error', '-i', str(soundtrack)]
    filters = ['[0:a]volume=0.9[score]']
    labels = ['score']

    for shot in config['shots']:
        name = shot['id']
        if 'file' not in shot:
            continue
        args += ['-ss', str(shot.get('in', 0)), '-t', str(shot['duration']), '-i', str(clips / shot['file'])]
        gain = {'hero': 1.0, 'choice': .96, 'payoff': .94, 'solo': .3, 'close': .8}[name]
        delay = round(starts[name] * 1000)
        fade = max(0, shot['duration'] - .08)
        filters.append(f'[{len(labels)}:a]highpass=f=82,volume={gain},afade=t=in:d=0.04,'
                       f'afade=t=out:st={fade}:d=0.08,adelay={delay}:all=1[{name}]')
        labels.append(name)

    mix_out = temporary / 'mix.wav'
    tracks = ''.join(f'[{name}]' for name in labels)
    filters.append(f'{tracks}amix=inputs={len(labels)}:duration=first:normalize=0,alimiter=limit=0.9[mix]')
    subprocess.run(args + ['-filter_complex', ';'.join(filters), '-map', '[mix]', '-t', str(duration),
                           '-ar', str(RATE), '-c:a', 'pcm_s16le', str(mix_out)], check=True)
    return mix_out

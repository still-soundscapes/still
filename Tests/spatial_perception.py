"""Offline preparation and single-blind listening; Python standard library only."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import random
import shutil
import subprocess
import sys
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[1]
STIMULI = ('continuous', 'bursts', 'speech')
CONFIDENCE = ('guessing', 'somewhat clear', 'clear')
LOCATIONS = ('inside', 'headphones', 'outside')


class Quit(Exception):
    pass


def make_trials(rng):
    def trial(stimulus, choices, target, phase):
        return dict(stimulus=stimulus, choices=list(choices), target=target,
                    file=f'{stimulus}_{target}.wav', phase=phase)
    sanity = [trial('continuous', ('front_left', 'front_right'), d, 'sanity')
              for d in ('front_left', 'front_right') for _ in range(3)]
    rng.shuffle(sanity)
    blocks = []
    for stimulus in STIMULI:
        for pair in [('front', 'back'), ('up', 'down')]:
            block = [trial(stimulus, pair, d, 'test') for d in pair for _ in range(6)]
            rng.shuffle(block)
            blocks.append(block)
    rng.shuffle(blocks)
    return sanity + [t for block in blocks for t in block]


def new_session(rng):
    return dict(version=1, trials=make_trials(rng), answers=[], controls=[],
                audio_sha256={}, reference=None, setup='')


def save_session(path, state):
    # Replace only after a complete checkpoint is safely written; never truncate old answers.
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, prefix='.checkpoint-', delete=False) as f:
        temporary = Path(f.name)
        try:
            json.dump(state, f, indent=2)
            f.flush()
            import os
            os.fsync(f.fileno())
        except BaseException:
            temporary.unlink(missing_ok=True)
            raise
    try:
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def load_session(path):
    if path.stat().st_size > 1_000_000:
        raise ValueError('Session file is too large')
    state = json.loads(path.read_text())
    try:
        expected = new_session(random.Random(0))
        if set(state) != set(expected) or state['version'] != 1:
            raise ValueError('Unknown session format')
        canonical = lambda trials: Counter(json.dumps(t, sort_keys=True) for t in trials)
        if canonical(state['trials']) != canonical(expected['trials']):
            raise ValueError('Trial definitions changed or are unbalanced')
        if any(t['phase'] != 'sanity' for t in state['trials'][:6]):
            raise ValueError('Sanity checks must come first')
        for start in range(6, 78, 12):
            block = state['trials'][start:start + 12]
            if len({(t['stimulus'], tuple(t['choices'])) for t in block}) != 1:
                raise ValueError('Trial blocks changed')
        if not isinstance(state['answers'], list) or len(state['answers']) > 78:
            raise ValueError('Invalid answer count')
        for t, a in zip(state['trials'], state['answers']):
            if set(a) != {'choice', 'confidence', 'location'} or a['choice'] not in t['choices'] or a['confidence'] not in CONFIDENCE or a['location'] not in LOCATIONS:
                raise ValueError('Invalid saved answer')
        names = list(STIMULI) + (['reference'] if state['reference'] else [])
        if not isinstance(state['controls'], list) or len(state['controls']) > len(names):
            raise ValueError('Invalid controls')
        for name, control in zip(names, state['controls']):
            if set(control) != {'name', 'location'} or control['name'] != name or control['location'] not in LOCATIONS:
                raise ValueError('Invalid control rating')
        if not isinstance(state['audio_sha256'], dict) or not isinstance(state['setup'], str):
            raise ValueError('Invalid session metadata')
        if state['reference'] is not None and not isinstance(state['reference'], str):
            raise ValueError('Invalid reference path')
    except (KeyError, TypeError, AttributeError) as e:
        raise ValueError('Malformed session') from e
    return state


def prompt(trial, number, total):
    choices = ' / '.join(f'{i + 1}: {v.replace("_", " ")}' for i, v in enumerate(trial['choices']))
    return f'{number}/{total} · {trial["stimulus"]} · {choices}'


def summary(state):
    if len(state['answers']) != len(state['trials']):
        raise ValueError('Targets and scores remain hidden until all trials are finished')
    groups = {}
    for trial, answer in zip(state['trials'], state['answers']):
        key = f'{trial["phase"]}: {trial["stimulus"]} {"/".join(trial["choices"])}'
        groups.setdefault(key, []).append((trial, answer))
    lines = ['Exploratory results; chance accuracy is 50%. Correctness does not establish externalization.']
    for label, rows in groups.items():
        n = len(rows)
        correct = sum(a['choice'] == t['target'] for t, a in rows)
        outside = sum(a['location'] == 'outside' for _, a in rows)
        guessing = sum(a['confidence'] == 'guessing' for _, a in rows)
        lines.append(f'{label}: correct {correct}/{n}; outside {outside}/{n}; guessing {guessing}/{n}')
    return '\n'.join(lines)


def validate_wav(path, channels=2, maximum_seconds=120):
    try:
        with wave.open(str(path), 'rb') as f:
            if (f.getnchannels() != channels or f.getsampwidth() != 2 or
                    f.getframerate() not in (44100, 48000, 96000) or f.getcomptype() != 'NONE' or
                    not 0 < f.getnframes() <= maximum_seconds * f.getframerate()):
                raise ValueError(f'Use {channels}-channel PCM16 WAV, 44.1/48/96 kHz, at most {maximum_seconds} seconds')
            expected = f.getnframes() * channels * 2
            if len(f.readframes(f.getnframes())) != expected:
                raise ValueError('Truncated WAV file')
    except (wave.Error, EOFError) as e:
        raise ValueError('Unsupported or damaged WAV file') from e


def play(path):
    # Fixed playback gain for all conditions, including the unmodified external reference.
    subprocess.run(['/usr/bin/afplay', '-v', '0.5', str(path)], check=True, capture_output=True)


def choose(label, values, replay=None):
    while True:
        answer = input(f'{label} ({"; ".join(f"{i + 1}={v}" for i, v in enumerate(values))}; q=quit'
                       + ('; r=replay' if replay else '') + '): ').strip().lower()
        if answer == 'q':
            raise Quit()
        if answer == 'r' and replay:
            replay()
        elif answer.isdigit() and 1 <= int(answer) <= len(values):
            return values[int(answer) - 1]
        else:
            print('Choose a listed number.')


def run_trials(folder, checkpoint, state):
    try:
        while len(state['answers']) < len(state['trials']):
            i = len(state['answers'])
            trial = state['trials'][i]
            print(prompt(trial, i + 1, len(state['trials'])))
            if input('Enter to play, q to save and quit: ').strip().lower() == 'q':
                break
            replay = lambda: play(folder / trial['file'])
            replay()
            answer = dict(choice=choose('Direction (choose even if guessing)', trial['choices'], replay),
                          confidence=choose('Confidence', CONFIDENCE),
                          location=choose('Perceived location', LOCATIONS))
            state['answers'].append(answer)
            save_session(checkpoint, state)
            print('Response saved. Take a break whenever needed.')
        if len(state['answers']) == len(state['trials']):
            print(summary(state))
    except (Quit, EOFError, KeyboardInterrupt):
        print('\nStopped. Completed responses saved; unfinished trial will repeat.')


def prepare(folder, speech_path):
    folder.mkdir(parents=True, exist_ok=False)
    if speech_path:
        validate_wav(speech_path, channels=1, maximum_seconds=8)
        shutil.copyfile(speech_path, folder / 'speech.wav')
    else:
        subprocess.run(['/usr/bin/say', '-r', '150', '-o', str(folder / 'speech.aiff'),
                        'Listen to these words. One, two, three.'], check=True, capture_output=True)
        subprocess.run(['/usr/bin/afconvert', '-f', 'WAVE', '-d', 'LEI16@48000', '-c', '1',
                        str(folder / 'speech.aiff'), str(folder / 'speech.wav')], check=True, capture_output=True)
    include = ROOT / 'Sources/NoiseDSP/include'
    subprocess.run(['clang++', '-std=c++17', '-O2', '-I', str(include), '-c',
                    str(ROOT / 'Sources/NoiseDSP/NoiseDSP.cpp'), '-o', str(folder / 'NoiseDSP.o')], check=True)
    subprocess.run(['swiftc', '-O', '-D', 'AUDIO_TESTING', '-parse-as-library',
                    '-module-cache-path', str(ROOT / '.cache/clang'), '-I', str(include),
                    str(ROOT / 'Sources/Still/SceneConfiguration.swift'),
                    str(ROOT / 'Sources/Still/LegacyDiagnostics.swift'),
                    str(ROOT / 'Sources/Still/SpatialAudioEngine.swift'),
                    str(ROOT / 'Sources/Still/AudioModel.swift'), str(ROOT / 'Tests/SpatialPerception.swift'),
                    str(folder / 'NoiseDSP.o'), '-lc++', '-o', str(folder / 'SpatialPerception')], check=True)
    subprocess.run([str(folder / 'SpatialPerception'), str(folder / 'speech.wav'), str(folder / 'audio')], check=True)
    print(f'Prepared {folder}. No audio was played. Do not inspect filenames or measurements before listening.')


def listen(folder, reference):
    audio = folder / 'audio'
    checkpoint = folder / 'session.json'
    files = sorted({t['file'] for t in make_trials(random.Random(0))} | {f'{s}_mono.wav' for s in STIMULI})
    for file in files:
        validate_wav(audio / file, maximum_seconds=10)
    hashes = {name: hashlib.sha256((audio / name).read_bytes()).hexdigest() for name in files}
    if checkpoint.exists():
        state = load_session(checkpoint)
        if reference is not None and str(reference) != state['reference']:
            raise ValueError('Cannot change reference during a session')
    else:
        state = new_session(random.SystemRandom())
        state['reference'] = str(reference) if reference else None
        state['setup'] = input('Output device, headphone mode, and notes (no secrets): ').strip()
    if state['reference']:
        reference = Path(state['reference'])
        validate_wav(reference)
        hashes['reference'] = hashlib.sha256(reference.read_bytes()).hexdigest()
    if checkpoint.exists() and hashes != state['audio_sha256']:
        raise ValueError('Audio changed since this session began; preserve results and prepare a new session')
    state['audio_sha256'] = hashes
    save_session(checkpoint, state)
    if len(state['answers']) == len(state['trials']):
        print(summary(state))
        return
    print('Pause Still/other audio. Select headphones; Spatialize Stereo OFF; mono audio OFF; balance centered.')
    print('Keep head comfortably still and volume unchanged. Start low; stop if uncomfortable.')
    print('No direction labels or correctness feedback until all trials finish. Repeats use the same sound.')
    if input('Type ready to begin playback, or anything else to stop: ').strip().lower() != 'ready':
        return
    controls = [(name, audio / f'{name}_mono.wav') for name in STIMULI]
    if reference:
        controls.append(('reference', reference))
    else:
        print('External binaural reference omitted: playback-chain positive control is NOT VERIFIED.')
    for name, path in controls[len(state['controls']):]:
        print(f'Unscored control: {name}' + (' (unchanged stereo)' if name == 'reference' else ' (centered mono)'))
        if input('Enter to play, q to quit: ').strip().lower() == 'q':
            return
        play(path)
        state['controls'].append(dict(name=name, location=choose('Perceived location', LOCATIONS, lambda: play(path))))
        save_session(checkpoint, state)
    run_trials(audio, checkpoint, state)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('prepare', help='Render and verify offline; never plays audio')
    p.add_argument('directory', type=Path)
    p.add_argument('--speech', type=Path, help='Optional dry mono PCM16 48 kHz WAV, 1–8 seconds')
    p = sub.add_parser('listen', help='Run or resume blind listening trials')
    p.add_argument('directory', type=Path)
    p.add_argument('--reference', type=Path, help='Optional known-effective binaural stereo PCM16 WAV, at most 120 seconds')
    p = sub.add_parser('report', help='Show scores only after completing all trials')
    p.add_argument('directory', type=Path)
    args = parser.parse_args()
    try:
        folder = args.directory.resolve()
        if args.command == 'prepare':
            prepare(folder, args.speech.resolve() if args.speech else None)
        elif args.command == 'listen':
            listen(folder, args.reference.resolve() if args.reference else None)
        else:
            print(summary(load_session(folder / 'session.json')))
    except (Quit, EOFError, KeyboardInterrupt):
        print('\nStopped. Completed responses remain saved.')
    except subprocess.CalledProcessError:
        print('Audio preparation/playback failed. No answer recorded for failed playback. Check local tools and audio output.', file=sys.stderr)
        return 1
    except (OSError, ValueError) as e:
        print(f'Diagnostic stopped: {e}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

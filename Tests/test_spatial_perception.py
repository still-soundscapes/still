"""No audio playback: exercise the blind runner, checkpointing and media boundary."""
import importlib.util
import io
import json
from pathlib import Path
import random
import subprocess
import tempfile
import unittest
import wave
from contextlib import redirect_stdout
from unittest.mock import patch

MODULE = Path(__file__).with_name('spatial_perception.py')


class PerceptionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.runner = None
        if MODULE.exists():
            spec = importlib.util.spec_from_file_location('spatial_perception', MODULE)
            cls.runner = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(cls.runner)

    def setUp(self):
        self.assertIsNotNone(self.runner, 'Standalone spatial perception runner is not implemented')
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def wav(self, name='audio.wav', channels=2, rate=48000):
        path = self.root / name
        with wave.open(str(path), 'wb') as f:
            f.setparams((channels, 2, rate, rate, 'NONE', 'not compressed'))
            f.writeframes(b'\x01\x00' * channels * rate)
        return path

    def test_balanced_randomized_trials(self):
        trials = self.runner.make_trials(random.Random(7))
        self.assertEqual(len(trials), 78)
        self.assertEqual(sum(t['phase'] == 'sanity' for t in trials), 6)
        for stimulus in self.runner.STIMULI:
            for pair in [('front', 'back'), ('up', 'down')]:
                selected = [t for t in trials if t['phase'] == 'test' and
                            t['stimulus'] == stimulus and t['choices'] == list(pair)]
                self.assertEqual(len(selected), 12)
                for direction in pair:
                    self.assertEqual(sum(t['target'] == direction for t in selected), 6)
        self.assertNotEqual(trials, self.runner.make_trials(random.Random(8)))

    def test_prompt_hides_target_and_file(self):
        for trial in self.runner.make_trials(random.Random(1)):
            public = self.runner.prompt(trial, 1, 78)
            other = dict(trial, target='secret-target', file='secret-path.wav')
            self.assertEqual(public, self.runner.prompt(other, 1, 78))
            self.assertNotIn('.wav', public)

    def test_checkpoint_round_trip_and_validation(self):
        state = self.runner.new_session(random.Random(3))
        path = self.root / 'session.json'
        self.runner.save_session(path, state)
        loaded = self.runner.load_session(path)
        self.assertEqual(loaded, state)
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        loaded['trials'][0]['file'] = '../escape.wav'
        path.write_text(json.dumps(loaded))
        with self.assertRaises(ValueError):
            self.runner.load_session(path)

    def test_rejects_invalid_answers_and_unbalanced_resume(self):
        state = self.runner.new_session(random.Random(3))
        path = self.root / 'session.json'
        state['answers'] = [{'choice': 'up', 'confidence': 'clear', 'location': 'outside'}]
        path.write_text(json.dumps(state))
        with self.assertRaises(ValueError):
            self.runner.load_session(path)
        state['answers'] = []
        state['trials'][0] = dict(state['trials'][1])
        state['trials'] = state['trials'][:-1]
        path.write_text(json.dumps(state))
        with self.assertRaises(ValueError):
            self.runner.load_session(path)

    def test_summary_does_not_equate_correctness_with_externalization(self):
        state = self.runner.new_session(random.Random(3))
        state['answers'] = [dict(choice=t['target'], confidence='guessing', location='inside')
                            for t in state['trials']]
        report = self.runner.summary(state)
        self.assertIn('12/12', report)
        self.assertIn('outside 0/12', report)
        self.assertIn('guessing 12/12', report)
        self.assertNotIn('PASS', report)
        state['answers'].pop()
        with self.assertRaises(ValueError):
            self.runner.summary(state)

    def test_pcm_validation(self):
        self.runner.validate_wav(self.wav())
        with self.assertRaises(ValueError):
            self.runner.validate_wav(self.wav('mono.wav', channels=1))
        with self.assertRaises(ValueError):
            self.runner.validate_wav(self.wav('rate.wav', rate=8000))
        broken = self.root / 'bad.wav'
        broken.write_text('not audio')
        with self.assertRaises(ValueError):
            self.runner.validate_wav(broken)

    def test_reference_passes_directly_to_player_and_errors_propagate(self):
        reference = self.wav('reference.wav')
        with patch.object(self.runner.subprocess, 'run') as run:
            self.runner.play(reference)
            self.assertEqual(run.call_args.args[0], ['/usr/bin/afplay', '-v', '0.5', str(reference)])
            self.assertTrue(run.call_args.kwargs['check'])
        with patch.object(self.runner.subprocess, 'run', side_effect=subprocess.CalledProcessError(1, 'afplay')):
            with self.assertRaises(subprocess.CalledProcessError):
                self.runner.play(reference)

    def test_one_answer_saved_before_quit_without_feedback(self):
        state = self.runner.new_session(random.Random(2))
        path = self.root / 'session.json'
        self.runner.save_session(path, state)
        replies = iter(['', '1', '1', '1', 'q'])
        output = io.StringIO()
        with patch.object(self.runner, 'play'), patch('builtins.input', side_effect=lambda _: next(replies)), redirect_stdout(output):
            self.runner.run_trials(self.root, path, state)
        saved = self.runner.load_session(path)
        self.assertEqual(len(saved['answers']), 1)
        self.assertEqual(saved['trials'], state['trials'])
        self.assertNotIn('correct', output.getvalue().lower())
        self.assertNotIn('.wav', output.getvalue())

    def test_play_failure_does_not_record_answer(self):
        state = self.runner.new_session(random.Random(2))
        path = self.root / 'session.json'
        self.runner.save_session(path, state)
        with patch('builtins.input', return_value=''), patch.object(self.runner, 'play', side_effect=subprocess.CalledProcessError(1, 'afplay')):
            with self.assertRaises(subprocess.CalledProcessError):
                self.runner.run_trials(self.root, path, state)
        self.assertEqual(self.runner.load_session(path)['answers'], [])

    def dataset(self):
        audio = self.root / 'audio'
        audio.mkdir()
        files = {t['file'] for t in self.runner.make_trials(random.Random(0))}
        files |= {f'{s}_mono.wav' for s in self.runner.STIMULI}
        for file in files:
            self.wav(f'audio/{file}')
        return audio

    def test_prepare_refuses_existing_directory_without_effects(self):
        marker = self.root / 'keep.txt'
        marker.write_text('existing work')
        with patch.object(self.runner.subprocess, 'run') as run:
            with self.assertRaises(FileExistsError):
                self.runner.prepare(self.root, None)
            run.assert_not_called()
        self.assertEqual(marker.read_text(), 'existing work')

    def test_media_change_blocks_resume_without_overwriting_checkpoint(self):
        audio = self.dataset()
        with patch('builtins.input', side_effect=['headphone notes', 'stop']), patch.object(self.runner, 'play') as play, redirect_stdout(io.StringIO()):
            self.runner.listen(self.root, None)
            play.assert_not_called()
        checkpoint = self.root / 'session.json'
        before = checkpoint.read_bytes()
        with (audio / 'continuous_front.wav').open('r+b') as f:
            f.seek(-1, 2)
            f.write(b'\x02')
        with self.assertRaisesRegex(ValueError, 'Audio changed'):
            self.runner.listen(self.root, None)
        self.assertEqual(before, checkpoint.read_bytes())

    def test_controls_and_reference_resume_without_replay(self):
        audio = self.dataset()
        reference = self.wav('external.wav')
        replies = ['headphones', 'ready'] + ['', '1'] * 4 + ['q']
        with patch('builtins.input', side_effect=replies), patch.object(self.runner, 'play') as play, redirect_stdout(io.StringIO()):
            self.runner.listen(self.root, reference)
            self.assertEqual([c.args[0] for c in play.call_args_list],
                             [audio / f'{s}_mono.wav' for s in self.runner.STIMULI] + [reference])
        checkpoint = self.root / 'session.json'
        state = self.runner.load_session(checkpoint)
        self.assertEqual(len(state['controls']), 4)
        self.assertEqual(state['answers'], [])
        with patch('builtins.input', side_effect=['ready', 'q']), patch.object(self.runner, 'play') as play, redirect_stdout(io.StringIO()):
            self.runner.listen(self.root, None)
            play.assert_not_called()
        self.assertEqual(state, self.runner.load_session(checkpoint))

    def test_replay_uses_identical_clip_and_saves_one_response(self):
        state = self.runner.new_session(random.Random(2))
        path = self.root / 'session.json'
        with patch('builtins.input', side_effect=['', 'r', '1', '2', '3', 'q']), patch.object(self.runner, 'play') as play, redirect_stdout(io.StringIO()):
            self.runner.run_trials(self.root, path, state)
            self.assertEqual(play.call_count, 2)
            self.assertEqual(play.call_args_list[0], play.call_args_list[1])
        saved = self.runner.load_session(path)
        self.assertEqual(len(saved['answers']), 1)
        self.assertEqual(saved['answers'][0]['confidence'], 'somewhat clear')
        self.assertEqual(saved['answers'][0]['location'], 'outside')


if __name__ == '__main__':
    unittest.main()

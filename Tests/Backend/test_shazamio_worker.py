import importlib.util
import io
import json
import subprocess
import sys
import unittest
import wave
from pathlib import Path

WORKER_PATH = Path(__file__).resolve().parents[2]/'backend/shazamio_worker.py'
spec = importlib.util.spec_from_file_location('worker', WORKER_PATH)
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)

class WorkerTests(unittest.TestCase):
    def wav(self, channels=1, rate=44100, seconds=12):
        data=io.BytesIO()
        with wave.open(data,'wb') as wav:
            wav.setnchannels(channels);wav.setsampwidth(2);wav.setframerate(rate)
            wav.writeframes(b'\0'*(rate*seconds*channels*2))
        return data.getvalue()
    def test_accepts_twelve_second_in_memory_pcm(self):
        self.assertEqual(worker.validate_audio(self.wav()),12)
    def test_rejects_wrong_format_and_short_or_oversized_chunks(self):
        for data in [self.wav(channels=2),self.wav(rate=48000),self.wav(seconds=1),b'x'*(worker.MAX_BYTES+1)]:
            with self.assertRaises(ValueError): worker.validate_audio(data)
    def test_rejects_empty_and_corrupted_non_wav_bytes(self):
        for data in [b'', b'not-a-wav-file', b'RIFF\x00\x00\x00\x00WAVE']:
            with self.assertRaises((ValueError, wave.Error, EOFError)):
                worker.validate_audio(data)
    def test_cli_handles_empty_and_corrupted_stdin_without_traceback(self):
        for payload in [b'', b'corrupted-non-wav-bytes']:
            proc = subprocess.run([sys.executable, str(WORKER_PATH)], input=payload, capture_output=True, timeout=10)
            self.assertEqual(proc.returncode, 1)
            self.assertEqual(proc.stderr, b'')
            parsed = json.loads(proc.stdout.decode('utf-8'))
            self.assertIs(parsed.get('matched'), False)
            self.assertTrue(parsed.get('error'))
    def test_no_match_never_reuses_previous_track(self):
        self.assertEqual(worker.extract_match({'track':{'title':'Song','subtitle':'Artist'},'matches':[]}),{'matched':False})
    def test_preserves_sample_offset_not_request_finish_time(self):
        result=worker.extract_match({'track':{'title':'Song','subtitle':'Artist'},'matches':[{'offset':42.25}]})
        self.assertEqual(result['offset'],42.25)
        self.assertEqual(result['title'],'Song')
    def test_truncates_oversized_metadata_fields_to_1000_chars(self):
        long_title = 'T' * 1500
        long_artist = 'A' * 1250
        result = worker.extract_match({'track': {'title': long_title, 'subtitle': long_artist}, 'matches': [{'offset': 12.5}]})
        self.assertTrue(result['matched'])
        self.assertEqual(len(result['title']), 1000)
        self.assertEqual(result['title'], 'T' * 1000)
        self.assertEqual(len(result['artist']), 1000)
        self.assertEqual(result['artist'], 'A' * 1000)
        self.assertEqual(result['offset'], 12.5)
    def test_rejects_nonfinite_and_negative_offsets(self):
        for offset in [float('nan'),float('inf'),-1,86401]:
            with self.assertRaises(ValueError): worker.extract_match({'track':{'title':'Song','subtitle':'Artist'},'matches':[{'offset':offset}]})

if __name__=='__main__': unittest.main()

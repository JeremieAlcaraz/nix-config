import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SCRIPT=Path(__file__).resolve().parents[2]/'hosts/hyacinth/scripts/test-stt-vocabulary.py'
spec=importlib.util.spec_from_file_location('stt_ab',SCRIPT)
ab=importlib.util.module_from_spec(spec);spec.loader.exec_module(ab)

class ABTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        self.audio=self.root/'fixture.ogg';self.audio.write_bytes(b'fake audio')
        self.plan={'inputs':[{'audio_sha':ab.c.sha(self.audio.read_bytes()),'duration_seconds':10}]}
        for target,value in [('RESULTS_DIR',self.root),('AUDIO',[('fixture',self.audio)])]:
            p=patch.object(ab,target,value);p.start();self.addCleanup(p.stop)

    def test_explicit_batch_rejects_paths_and_generates_only_known_silence(self):
        batch={'include_silence':True,'cases':[{'case':f'case-{i}','file':f'audio_{i:012x}.ogg','reference':'test'} for i in range(4)]}
        with patch.object(ab,'RUNTIME',self.root):
            ab.configure_batch(batch)
            self.assertEqual(len(ab.AUDIO),5)
            self.assertEqual(ab.AUDIO[-1][0],'silence')
            silence=ab.AUDIO[-1][1]
            self.assertTrue(silence.read_bytes().startswith(b'RIFF'))
            self.assertEqual(silence.stat().st_mode & 0o777,0o600)
            batch['cases'][0]['file']='../../other.ogg'
            with self.assertRaises(ab.c.SafetyError):ab.configure_batch(batch)

    def test_wer_preserves_spelling_and_silence_additions(self):
        self.assertEqual(ab.word_error_rate('Jérémie','Jérémy')['word_errors'],1)
        self.assertEqual(ab.word_error_rate('Nos chaînes','Notion')['word_errors'],2)
        self.assertEqual(ab.word_error_rate('','')['empty'],True)
        self.assertEqual(ab.word_error_rate('','Notion tâche')['added_words'],2)

    def test_batch_count_mismatch_stops_before_key(self):
        plan={**self.plan,'max_requests':10}
        with patch.object(ab,'read_audio_key') as key,self.assertRaises(ab.c.SafetyError):
            ab.run(plan,'abc','static','compiled','WHISPER-AB:abc')
        key.assert_not_called()

    def test_no_key_or_request_without_exact_confirmation(self):
        with patch.object(ab,'read_audio_key') as key,patch.object(ab,'request_transcription') as request:
            with self.assertRaises(ab.c.SafetyError): ab.run(self.plan,'abc','static','compiled','wrong')
            key.assert_not_called();request.assert_not_called()

    def test_success_two_variants_same_audio_private_output_no_transcript_in_summary(self):
        with patch.object(ab,'read_audio_key',return_value='test'),patch.object(ab,'request_transcription',return_value={'text':'PRIVATE TRANSCRIPT Sony','elapsed_seconds':1}) as request:
            report=ab.run(self.plan,'abc','static','compiled','WHISPER-AB:abc')
        self.assertEqual(request.call_count,2)
        self.assertEqual(request.call_args_list[0].args[1],request.call_args_list[1].args[1])
        self.assertEqual([x.args[2] for x in request.call_args_list],['static','compiled'])
        self.assertNotIn('PRIVATE TRANSCRIPT',json.dumps(report))
        output=Path(report['private_results_path'])
        self.assertEqual(output.stat().st_mode & 0o777,0o600)
        self.assertIn('PRIVATE TRANSCRIPT',output.read_text())
        with patch.object(ab,'read_audio_key') as key,self.assertRaises(ab.c.SafetyError):
            ab.run(self.plan,'abc','static','compiled','WHISPER-AB:abc')
        key.assert_not_called()

    def test_failure_is_recorded_privately_and_never_retried(self):
        with patch.object(ab,'read_audio_key',return_value='test'),patch.object(ab,'request_transcription',side_effect=TimeoutError('PRIVATE KEY')) as request:
            with self.assertRaises(ab.c.SafetyError): ab.run(self.plan,'abc','static','compiled','WHISPER-AB:abc')
        self.assertEqual(request.call_count,1)
        text=(self.root/'hermes-stt-850-ab-abc.json').read_text()
        self.assertNotIn('PRIVATE KEY',text)
        self.assertFalse(json.loads(text)['results'][0]['success'])

    def test_changed_audio_is_never_sent(self):
        self.audio.write_bytes(b'changed')
        with patch.object(ab,'read_audio_key',return_value='test'),patch.object(ab,'request_transcription') as request:
            with self.assertRaises(ab.c.SafetyError): ab.run(self.plan,'abc','static','compiled','WHISPER-AB:abc')
        request.assert_not_called()

    def test_key_requires_private_file_and_exact_audio_field(self):
        path=self.root/'.env';path.write_text('OTHER_KEY=ignored\nVOICE_TOOLS_OPENAI_KEY="sk-TEST-ONLY"\n');path.chmod(0o600)
        with patch.object(ab,'RUNTIME',self.root):
            self.assertEqual(ab.read_audio_key(),'sk-TEST-ONLY')
            path.chmod(0o644)
            with self.assertRaises(ab.c.SafetyError): ab.read_audio_key()

if __name__=='__main__':unittest.main()

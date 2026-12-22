"""Tests hors ligne de verify() dans chat-state.py : aucun accès à Jasmine."""
import importlib.util
import json
from pathlib import Path
import sys
import unittest
from unittest import mock

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('chat_state', HERE / 'chat-state.py')
M = importlib.util.module_from_spec(spec)
spec.loader.exec_module(M)
DEFINITIONS = M.REMOTE.split("assert sh('hostname')")[0]
HTML = b'<!doctype html><html></html>'


def verify(assistant, source, routes):
    scope = {}
    declaration = json.dumps({**M.C, 'assistant': assistant})
    with mock.patch.object(sys, 'argv', ['-', declaration, 'check']):
        exec(DEFINITIONS, scope)

    def request(path, port, body=None):
        if port == 8190:
            return routes[0 if body is None else 1], b''
        if path == '/src/assistant/AssistantRoot.tsx':
            return 200, source
        return 200, HTML  # repli de Vite pour tout chemin inconnu

    scope['request'] = request
    scope['sh'] = lambda *a, **k: 'active'
    return scope['verify']()[0]


def module(flag):
    return b'import.meta.env = {"VITE_MIMIRELATION_CHAT": "' + flag + b'"};'


class Verify(unittest.TestCase):
    def test_off(self):
        self.assertTrue(verify('off', module(b'0'), (404, 404)))
        self.assertFalse(verify('off', module(b'1'), (404, 404)))

    def test_on(self):
        self.assertTrue(verify('on', module(b'1'), (404, 401)))
        self.assertFalse(verify('on', module(b'0'), (404, 401)))

    def test_html_fallback_is_never_valid(self):
        self.assertFalse(verify('off', HTML, (404, 404)))
        self.assertFalse(verify('on', HTML, (404, 401)))


if __name__ == '__main__':
    unittest.main()

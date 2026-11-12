#!/usr/bin/env python3
"""Managed-bot lifecycle with fake Telegram and 1Password: no network, no real secrets."""
import importlib.util
import json
from pathlib import Path
import unittest

SOURCE = Path(__file__).resolve().parents[2] / 'ops/telegram/managed_bots.py'
spec = importlib.util.spec_from_file_location('managed_bots', SOURCE)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

MANAGER, BOT_TOKEN, NEW_TOKEN = 'manager:' + 'm' * 30, '42:' + 'b' * 30, '42:' + 'n' * 30


class FakeTelegram:
    def __init__(self, creator=m.OWNER_ID):
        self.creator, self.valid, self.restricted, self.calls = creator, {MANAGER, BOT_TOKEN}, False, []

    def __call__(self, token, method, params):
        self.calls.append((method, params))
        if token not in self.valid:
            return {'ok': False, 'error_code': 401}
        if method == 'getUpdates':
            if 'offset' in params:
                return {'ok': True, 'result': []}
            return {'ok': True, 'result': [
                {'update_id': 7, 'managed_bot': {'user': {'id': 1}, 'bot': {'id': 41, 'username': 'other_bot'}}},
                {'update_id': 8, 'managed_bot': {'user': {'id': self.creator}, 'bot': {'id': 42, 'username': 'Host_Pi_Bot'}}}]}
        if method == 'getManagedBotToken':
            return {'ok': True, 'result': BOT_TOKEN if BOT_TOKEN in self.valid else NEW_TOKEN}
        if method == 'getMe':
            return {'ok': True, 'result': {'id': 42, 'username': 'Host_Pi_Bot'}}
        if method == 'setManagedBotAccessSettings':
            self.restricted = params['is_access_restricted']
            return {'ok': True, 'result': True}
        if method == 'getManagedBotAccessSettings':
            return {'ok': True, 'result': {'is_access_restricted': self.restricted}}
        if method == 'replaceManagedBotToken':
            self.valid = {MANAGER, NEW_TOKEN}
            return {'ok': True, 'result': NEW_TOKEN}
        raise AssertionError(method)


class FakeOp:
    def __init__(self, existing=False):
        self.items, self.calls = ({'host-existing': {}} if existing else {}), []

    def __call__(self, args, stdin=None):
        self.calls.append(args)
        if args[0] == 'read':
            if args[1] == m.MANAGER_REF:
                return MANAGER + '\n'
            item_id = args[1].split('/')[3]
            return self.items[item_id]['credential'] + '\n'
        if args[:2] == ['item', 'get']:
            if args[2] in self.items or self.items.get('host-existing') is not None:
                return '{}'
            raise m.BotError('OP_ITEM_NOT_FOUND')
        if args[:2] == ['item', 'create']:
            doc = json.loads(stdin)
            self.items['id1'] = {f['id']: f['value'] for f in doc['fields']} | {'title': doc['title']}
            return json.dumps({'id': 'id1'})
        raise AssertionError(args)


def fleet(telegram=None, op=None):
    fake_op = op or FakeOp()

    def create_template(document):
        fake_op.items['id1'] = {f['id']: f['value'] for f in document['fields']} | {'title': document['title']}
        return json.dumps({'id': 'id1'})

    return m.Fleet(call=telegram or FakeTelegram(), op=fake_op, create=create_template,
                   sleep=lambda _: None, clock=iter(range(0, 10**6)).__next__)


class ManagedBotTests(unittest.TestCase):
    def test_provision_restricts_stores_and_hides_token(self):
        telegram, op, said = FakeTelegram(), FakeOp(), []
        result = fleet(telegram, op).provision('jasmine', 'host_pi_bot', 'Jasmine', 60, announce=lambda s, **_: said.append(s))
        self.assertEqual(result['outcome'], 'verified')
        self.assertEqual(result['bot'], {'id': 42, 'username': 'Host_Pi_Bot'})
        self.assertTrue(telegram.restricted)
        self.assertEqual(result['item']['title'], 'telegram-jasmine-pi-bot')
        self.assertEqual(op.items['id1']['credential'], BOT_TOKEN)
        self.assertIn('https://t.me/newbot/jeremie_fleet_bot/host_pi_bot?name=Jasmine', said[0])
        for text in (json.dumps(result), *said):
            self.assertNotIn(BOT_TOKEN, text)
            self.assertNotIn(MANAGER, text)
        for args in op.calls:
            self.assertFalse(any(BOT_TOKEN in a or MANAGER in a for a in args))

    def test_refuses_existing_item_before_waiting(self):
        telegram = FakeTelegram()
        with self.assertRaises(m.BotError) as e:
            fleet(telegram, FakeOp(existing=True)).provision('jasmine', 'host_pi_bot', 'Jasmine', 60, announce=lambda *a, **k: None)
        self.assertEqual(e.exception.code, 'OP_ITEM_ALREADY_EXISTS')
        self.assertEqual(telegram.calls, [])

    def test_refuses_bot_created_by_someone_else(self):
        with self.assertRaises(m.BotError) as e:
            fleet(FakeTelegram(creator=999)).provision('jasmine', 'host_pi_bot', 'Jasmine', 60, announce=lambda *a, **k: None)
        self.assertEqual(e.exception.code, 'CREATOR_IS_NOT_OWNER')

    def test_neutralize_revokes_and_discards_replacement(self):
        telegram = FakeTelegram()
        result = fleet(telegram).neutralize(42)
        self.assertEqual(result['old_token_getMe'], 401)
        self.assertNotIn(NEW_TOKEN, json.dumps(result))

    def test_rejects_invalid_names(self):
        for host in ('Jasmine', '-x', 'a b'):
            with self.assertRaises(m.BotError):
                m.item_name(host)
        with self.assertRaises(m.BotError):
            m.creation_link('not-a-username', 'x')


if __name__ == '__main__':
    unittest.main()

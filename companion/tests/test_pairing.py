import json
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import connection  # noqa: E402
import pairing  # noqa: E402
import wallofshame_companion as companion  # noqa: E402

BOT = "https://bot.example.org/shamewall/deaths"
TOKEN = "wosp_" + "a" * 43


class Reply:
    def __init__(self, status_code, data=None, text=""):
        self.status_code, self.data, self.text = status_code, data, text

    def json(self):
        if self.data is None:
            raise ValueError("no json")
        return self.data

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError(f"HTTP {self.status_code}")


class FakeStore:
    """The system's password store (Credential Manager / Keychain), in memory."""

    def __init__(self):
        self.items = {}

    def patch(self, test):
        for name, fn in (("secret_get", self.items.get), ("secret_set", self.items.__setitem__),
                         ("secret_delete", lambda k: self.items.pop(k, None))):
            p = mock.patch.object(pairing.osplat, name, fn, create=True)
            p.start()
            test.addCleanup(p.stop)


class PairingTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.store = FakeStore()
        self.store.patch(self)
        self.pairing = pairing.Pairing(self.dir.name)

    def pair(self, reply, code="k7p-q2m"):
        with mock.patch.object(pairing.requests, "post", return_value=reply) as post:
            return self.pairing.pair(BOT, code), post

    def test_code_and_routes(self):
        self.assertEqual(pairing.normalize(" k7p q2m "), "K7PQ2M")
        self.assertIsNone(pairing.normalize("O0I1LU"))
        self.assertIsNone(pairing.normalize("ABC"))
        self.assertEqual(pairing.route(BOT, "pair"), "https://bot.example.org/shamewall/pair")
        self.assertEqual(pairing.bot_origin("HTTPS://Bot.Example.org/x"), "https://bot.example.org")

    def test_pairing_keeps_the_token_in_the_password_store_only(self):
        who, post = self.pair(Reply(200, {"token": TOKEN, "guild": "BAGARRE CLUB", "name": "Alice"}))
        self.assertEqual(who, "Alice · BAGARRE CLUB")
        self.assertEqual(post.call_args.args[0], "https://bot.example.org/shamewall/pair")
        self.assertEqual(post.call_args.kwargs["json"]["code"], "K7PQ2M")
        self.assertEqual(self.store.items, {"https://bot.example.org": TOKEN})
        with open(os.path.join(self.dir.name, "pairing.json"), encoding="utf-8") as f:
            saved = f.read()
        self.assertNotIn(TOKEN, saved)
        self.assertEqual(json.loads(saved)["name"], "Alice")
        # read again after a restart
        self.assertEqual(pairing.Pairing(self.dir.name).token_for(BOT), TOKEN)

    def test_token_only_for_its_own_bot(self):
        self.pair(Reply(200, {"token": TOKEN, "guild": "G", "name": "A"}))
        self.assertEqual(self.pairing.token_for("https://bot.example.org/other/route"), TOKEN)
        self.assertIsNone(self.pairing.token_for("https://evil.example.com/shamewall/deaths"))
        self.assertIsNone(self.pairing.token_for(None))

    def test_errors_are_plain_messages(self):
        for reply, words in ((Reply(401), "expired"), (Reply(429), "Too many"), (Reply(500), "HTTP 500"),
                             (Reply(200, {"token": "not-a-token"}), "Unexpected")):
            with self.assertRaises(pairing.PairError) as caught:
                self.pair(reply)
            self.assertIn(words, str(caught.exception))
        with self.assertRaises(pairing.PairError):
            self.pairing.pair(BOT, "pas un code")
        with self.assertRaises(pairing.PairError):
            self.pairing.pair(None, "K7P-Q2M")
        self.assertFalse(self.pairing.paired())

    def test_unpair_tells_the_bot_and_forgets(self):
        self.pair(Reply(200, {"token": TOKEN, "guild": "G", "name": "A"}))
        with mock.patch.object(pairing.requests, "post", return_value=Reply(200, {"ok": True})) as post:
            self.pairing.forget()
        self.assertEqual(post.call_args.args[0], "https://bot.example.org/shamewall/unpair")
        self.assertEqual(post.call_args.kwargs["headers"]["Authorization"], f"Bearer {TOKEN}")
        self.assertEqual(self.store.items, {})
        self.assertFalse(self.pairing.paired())
        self.assertFalse(os.path.exists(os.path.join(self.dir.name, "pairing.json")))


def event(event_id):
    return {"id": event_id, "type": "level", "name": "Chamy Chan", "level": 12, "class": "MAGE",
            "guild": "", "source": "savedvariables"}


class SenderPairingTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        FakeStore().patch(self)
        self.pairing = pairing.Pairing(self.dir.name)
        for p in (mock.patch.object(companion, "log"), mock.patch.dict(companion.STATUS, {"bot": ""}),
                  mock.patch.object(companion, "PAIRING", self.pairing)):
            p.start()
            self.addCleanup(p.stop)
        self.sender = companion.Sender(dry_run=False)
        self.sender.set_code(connection.encode(BOT, "k3y"))
        self.sender.push(event("a"), None)

    def paired(self):
        with mock.patch.object(pairing.requests, "post", return_value=Reply(200, {"token": TOKEN, "guild": "G", "name": "A"})):
            self.pairing.pair(BOT, "K7PQ2M")

    def flush(self, *replies):
        with mock.patch.object(companion.requests, "post", side_effect=list(replies)) as post:
            self.sender.flush()
        return [c.kwargs["headers"]["Authorization"] for c in post.call_args_list]

    def test_guild_key_until_paired_then_the_token(self):
        self.assertEqual(self.flush(Reply(200)), ["Bearer k3y"])
        self.sender.push(event("b"), None)
        self.paired()
        self.assertEqual(self.flush(Reply(200)), [f"Bearer {TOKEN}"])

    def test_token_cut_on_the_site_falls_back_to_the_guild_key(self):
        self.paired()
        self.assertEqual(self.flush(Reply(401)), [f"Bearer {TOKEN}"])
        self.assertFalse(self.pairing.paired())
        self.assertEqual(self.flush(Reply(200)), ["Bearer k3y"])  # retried at once, with the guild key
        self.assertEqual(self.sender.queue, [])

    def test_guild_code_turned_off_asks_to_pair_once_and_keeps_the_event(self):
        asked = []
        self.sender.on_pair_needed = lambda: asked.append(1)
        self.flush(Reply(401, text="code de guilde coupé : jumelle ton compagnon"))
        self.assertEqual(len(self.sender.queue), 1)
        self.assertEqual(companion.STATUS["bot"], "guild code turned off: pair this PC")
        self.sender.queue[0][2] = 0
        self.flush(Reply(401, text="code de guilde coupé : jumelle ton compagnon"))
        self.assertEqual(asked, [1])
        self.paired()
        self.sender.paired()
        self.assertEqual(self.flush(Reply(200)), [f"Bearer {TOKEN}"])
        self.assertEqual(self.sender.queue, [])


if __name__ == "__main__":
    unittest.main()

"""Companion pairing: a 6-character code (Discord /compagnon, or the site's 🔗 page) swapped for a
personal token, so the bot knows which player sends (docs/bot-api.md, "Pairing").

- The token is kept in the system's password store (Windows Credential Manager, macOS Keychain),
  never in a plain file. pairing.json, next to the config, only says which bot it is for and the
  account's name (shown in the tray menu).
- A token is only ever sent to the bot it was made for (same scheme and host): a new connection code
  pointing elsewhere never gets it.
- Until this PC is paired, the companion keeps sending with the guild's shared code.
"""

import json
import os
import re
import socket
import threading
import time
import urllib.parse

import requests

import osplat

TOKEN_PREFIX = "wosp_"
CODE_RE = re.compile(r"^[2-9A-HJKMNP-TV-Z]{6}$")  # the bot's alphabet: no 0/O, 1/I/L, U


class PairError(Exception):
    """Pairing failed: the message is shown to the player as is."""


def normalize(code):
    """The typed code in capitals without dash or spaces, or None if it cannot be a code."""
    text = re.sub(r"[\s-]", "", str(code or "")).upper()
    return text if CODE_RE.match(text) else None


def bot_origin(url):
    """scheme://host of the bot: the token belongs to this bot only."""
    parts = urllib.parse.urlsplit(url or "")
    return f"{parts.scheme.lower()}://{parts.netloc.lower()}" if parts.scheme and parts.netloc else ""


def route(send_url, name):
    """The bot's /pair or /unpair route, next to the events route (…/deaths → …/pair)."""
    parts = urllib.parse.urlsplit(send_url)
    path = parts.path.rsplit("/", 1)[0] + "/" + name
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, "", ""))


def device_name():
    return (socket.gethostname() or "PC")[:60]


class Pairing:
    def __init__(self, data_dir, log=lambda _text: None):
        self.path = os.path.join(data_dir, "pairing.json")
        self.log = log
        self.lock = threading.Lock()
        self.token = None  # read once from the password store
        try:
            with open(self.path, encoding="utf-8") as f:
                self.info = json.load(f)
        except (OSError, ValueError):
            self.info = {}

    def paired(self):
        return bool(self.info.get("bot"))

    def account_text(self):
        if not self.paired():
            return "not paired"
        who = " · ".join(filter(None, [self.info.get("name"), self.info.get("guild")]))
        return who or "paired"

    def token_for(self, url):
        """The personal token for this bot, or None (not paired, or paired with another bot)."""
        with self.lock:
            bot = self.info.get("bot")
            if not bot or bot != bot_origin(url):
                return None
            if self.token is None:
                try:
                    self.token = osplat.secret_get(bot) or ""
                except Exception as e:  # password store unavailable: send with the guild code
                    self.log(f"pairing: could not read the token from the password store: {e}")
                    self.token = ""
            return self.token or None

    def pair(self, send_url, code):
        """Swaps the code for a token. Returns the account text; raises PairError with a message."""
        typed = normalize(code)
        if not typed:
            raise PairError("That is not a pairing code: 6 characters, like K7P-Q2M.")
        if not send_url:
            raise PairError("No connection to the bot yet: log in to WoW once in the guild, then try again.")
        try:
            r = requests.post(route(send_url, "pair"), json={"code": typed, "device": device_name()}, timeout=15)
        except requests.RequestException as e:
            raise PairError(f"The bot did not answer ({e.__class__.__name__}): try again later.") from e
        if r.status_code == 401:
            raise PairError("Unknown or expired code: get a new one with /compagnon on Discord.")
        if r.status_code == 429:
            raise PairError("Too many tries: wait 10 minutes, then get a new code.")
        if r.status_code != 200:
            raise PairError(f"The bot refused the pairing (HTTP {r.status_code}): try again later.")
        try:
            data = r.json()
            token = data["token"]
        except (ValueError, KeyError, TypeError) as e:
            raise PairError("Unexpected reply from the bot: try again later.") from e
        if not isinstance(token, str) or not token.startswith(TOKEN_PREFIX):
            raise PairError("Unexpected reply from the bot: try again later.")
        bot = bot_origin(send_url)
        try:
            osplat.secret_set(bot, token)
        except Exception as e:
            raise PairError(f"Could not save the token in the system's password store: {e}") from e
        info = {"bot": bot, "unpair": route(send_url, "unpair"), "guild": str(data.get("guild") or "")[:100],
                "name": str(data.get("name") or "")[:100], "device": device_name(), "paired_at": int(time.time())}
        with self.lock:
            self.info, self.token = info, token
            self._save()
        self.log(f"pairing: this PC is now paired ({self.account_text()})")
        return self.account_text()

    def forget(self, tell_bot=True):
        """Unpairs this PC: the bot cuts the token (if it answers), the password store forgets it."""
        with self.lock:
            bot, unpair, token = self.info.get("bot"), self.info.get("unpair"), self.token
            self.info, self.token = {}, None
            self._save()
        if not bot:
            return
        if token is None:
            try:
                token = osplat.secret_get(bot)
            except Exception:
                token = None
        if tell_bot and token and unpair and bot_origin(unpair) == bot:
            try:
                requests.post(unpair, headers={"Authorization": f"Bearer {token}"}, timeout=10)
            except requests.RequestException as e:
                self.log(f"pairing: the bot did not answer the unpairing ({e}); cut this PC on the site if needed")
        try:
            osplat.secret_delete(bot)
        except Exception as e:
            self.log(f"pairing: could not remove the token from the password store: {e}")
        self.log("pairing: this PC is no longer paired")

    def _save(self):
        if self.info:
            with open(self.path, "w", encoding="utf-8") as f:
                json.dump(self.info, f)
        elif os.path.exists(self.path):
            os.remove(self.path)

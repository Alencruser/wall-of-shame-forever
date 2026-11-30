"""Biggest crits (Crits.lua), run with lupa: the game's Combat Log tab read after a fight with the client's own
words (French here, from a real line of WoW Forever), only the player's white hits and spellbook spells, direct
hits and heals; a new record goes to the outbox, to the guildmates (banner) and the companion parses it."""

import os
import unittest

import events
from test_addon_orders import ADDON, Addon

CRIT_STUBS = r"""
ACTION_SWING = "Coup"
ACTION_SWING_DAMAGE, ACTION_SPELL_DAMAGE, ACTION_RANGE_DAMAGE = "touche", "touche", "touche"
ACTION_SPELL_HEAL, ACTION_SPELL_PERIODIC_HEAL = "soigne", "soigne"
ACTION_SPELL_PERIODIC_DAMAGE = "inflige des dégâts"
UNIT_YOU_SOURCE_POSSESSIVE, UNIT_YOU_SOURCE, UNIT_YOU_DEST = "votre", "Vous", "vous"
TEXT_MODE_A_STRING_RESULT_CRITICAL = "(Critique)"
STATE.log = {}
STATE.sent = {}
STATE.spells = { "Horion de terre", "Vague de soins", "Coup de tonnerre", "Tir" }
ChatFrame2 = {
    GetNumMessages = function() return #STATE.log end,
    GetMessageInfo = function(_, i) return STATE.log[i] end,
}
C_CombatLog = { RefilterEntries = function() end }
C_ChatInfo = { SendAddonMessage = function(_, msg) table.insert(STATE.sent, msg) end,
               RegisterAddonMessagePrefix = function() end }
function GetNumSpellTabs() return 1 end
function GetSpellTabInfo() return "Général", nil, 0, #STATE.spells end
function GetSpellBookItemName(i) return STATE.spells[i] end
function UnitName() return "Chamy Chan" end
"""


class CritsTest(unittest.TestCase):
    def setUp(self):
        self.a = Addon(orders=[])
        self.a.lua.execute(CRIT_STUBS)
        load = self.a.lua.eval("function(src, ns) assert(loadstring(src, 'Crits.lua'))('WallOfShameForever', ns) end")
        with open(os.path.join(ADDON, "Crits.lua"), encoding="utf-8") as f:
            load(f.read(), self.a.ns)
        self.a.login()
        self.a.db.discord = True
        self.a.db.connection = "swf1.test"
        self.state = self.a.g.STATE
        self.a.g.RunTimers()

    def fight(self, *lines):
        for line in lines:
            self.state.log[len(self.state.log) + 1] = line
        self.a.g.Fire("PLAYER_REGEN_ENABLED")
        self.a.g.RunTimers()

    def parse(self, line):
        crits = self.a.ns.Crits
        result = crits.ParseLine(line, crits.SpellNames())
        return () if result is None or result[0] is None else tuple(result)

    def records(self):
        return [p for p in self.a.lua_list(self.a.db.outbox) if p.split("|")[1] == "C"]

    def test_lines(self):
        # the real line (WoW Forever, French client), with colour codes like the tab's
        self.assertEqual(self.parse("|cffffffffvotre Coup touche Loup galeux 102 (Physique). (Excès de dégâts 471) "
                                    "(Critique)|r"), ("d", 102, "Coup", "Loup galeux"))
        self.assertEqual(self.parse("votre Horion de terre touche Kobold 250 (Nature). (Critique)"),
                         ("d", 250, "Horion de terre", "Kobold"))
        # the tab writes the chat timestamp at the start of its lines (seen in game, v0.9.7 fix)
        for stamp in ("11:16 ", "[11:16:02] ", "11:16 PM ", "|cff888888[11:16]|r "):
            self.assertEqual(self.parse(stamp + "votre Coup touche Loup galeux 102 (Physique). (Critique)"),
                             ("d", 102, "Coup", "Loup galeux"))
        self.assertEqual(self.parse("votre Coup de tonnerre touche Loup 80 (Physique). (Critique)"),
                         ("d", 80, "Coup de tonnerre", "Loup"))  # longest name first, not the white hit
        self.assertEqual(self.parse("votre Vague de soins soigne Lwi Zi 512. (Critique)"),
                         ("h", 512, "Vague de soins", "Lwi Zi"))
        self.assertEqual(self.parse("votre Vague de soins vous soigne 300. (Critique)"),
                         ("h", 300, "Vague de soins", "Chamy Chan"))

    def test_windfury_and_debug(self):
        # real line (shaman, WoW Forever): counted when the spellbook has it, the reason told by /wos crit if not
        line = "12:30 votre Arme Furie-des-vents touche Flagellant Pétale-de-sang 429 (Physique). (Critique)"
        self.assertEqual(self.parse(line), ())
        self.assertEqual(tuple(self.a.ns.Crits.ParseLine(line, self.a.ns.Crits.SpellNames()))[1], "not in the spellbook")
        self.state.log[len(self.state.log) + 1] = line
        self.a.g.SlashCmdList.WALLOFSHAMEFOREVER("crit")
        chat = " / ".join(str(m) for m in self.a.lua_list(self.state.chat))
        self.assertIn("not in the spellbook", chat)
        self.a.lua.execute('table.insert(STATE.spells, "Arme Furie-des-vents")')
        self.assertEqual(self.parse(line), ("d", 429, "Arme Furie-des-vents", "Flagellant Pétale-de-sang"))

    def test_lines_not_counted(self):
        self.assertEqual(self.parse("votre Horion de terre touche Kobold 120 (Nature)."), ())  # no crit
        self.assertEqual(self.parse("votre Bombe en bronze touche Kobold 300 (Feu). (Critique)"), ())  # an item
        self.assertEqual(self.parse("votre Horion de flammes inflige des dégâts Kobold 40 (Feu). (Critique)"), ())
        self.assertEqual(self.parse("Lwi Zi Coup touche Loup 200 (Physique). (Critique)"), ())  # someone else
        self.assertEqual(self.parse("Vous tue Loup galeux."), ())

    def test_record_sent_once_and_only_when_beaten(self):
        self.fight("votre Coup touche Loup galeux 102 (Physique). (Critique)",
                   "votre Horion de terre touche Kobold 250 (Nature). (Critique)",
                   "votre Vague de soins soigne Lwi Zi 512. (Critique)")
        records = self.records()
        self.assertEqual(len(records), 2)  # the best damage crit, the best heal crit
        ev = events.parse_payload(next(r for r in records if "|d|" in r), "savedvariables")
        self.assertEqual((ev["type"], ev["kind"], ev["amount"], ev["spell"], ev["target"], ev["zone"]),
                         ("crit", "d", 250, "Horion de terre", "Kobold", "Elwynn"))
        sent = self.a.lua_list(self.state.sent)
        self.assertIn("C|d|250|Horion de terre|Elwynn", sent)
        self.fight("votre Coup touche Loup 120 (Physique). (Critique)")  # lower: nothing new
        self.assertEqual(len(self.records()), 2)
        self.fight("votre Coup touche Ogre 400 (Physique). (Critique)")
        self.assertEqual(len(self.records()), 3)

    def test_guildmate_record_shows_a_banner(self):
        self.a.g.Fire("CHAT_MSG_ADDON", "WALLOFSHAME", "C|h|612|Soins supérieurs|Bois de la Pénombre", "GUILD",
                      "Lwi Zi-CAMWOWEU5Realm2PvP")
        chat = "\n".join(str(m) for m in self.a.lua_list(self.state.chat))
        self.assertIn("612", chat)
        self.assertIn("Soins supérieurs", chat)


if __name__ == "__main__":
    unittest.main()

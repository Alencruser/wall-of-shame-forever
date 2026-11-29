"""Install guide (Tutorial.lua), run with lupa: shown at the first launch only (not to players who had the addon
before), « Plus tard » brings it back, the code rules (swf1. then at least 6 characters), a code saved from the
guide without a guild, the group channel whatever the code's capitals, and a smoke run of every step."""

import os
import unittest

from test_addon_orders import ADDON, Addon

TUTO_STUBS = r"""
STATE.joined = {}
function JoinChannelByName(name, password) table.insert(STATE.joined, name .. "/" .. password) end
function LeaveChannelByName() end
function GetChannelName() return 0 end
"""


def load_tutorial(a):
    a.lua.execute(TUTO_STUBS)
    load = a.lua.eval("function(src, ns) assert(loadstring(src, 'Tutorial.lua'))('WallOfShameForever', ns) end")
    with open(os.path.join(ADDON, "Tutorial.lua"), encoding="utf-8") as f:
        load(f.read(), a.ns)
    return a


def chat(a):
    return "\n".join(str(m) for m in a.lua_list(a.g.STATE.chat))


class TutorialTest(unittest.TestCase):
    def fresh(self, guild=None, db=None):
        a = Addon(orders=[], db=db)
        a.g.STATE.guild = guild
        load_tutorial(a)
        a.login()
        return a

    def test_new_player_gets_the_guide_after_login(self):
        a = self.fresh()
        self.assertEqual(a.db.tutorial, "new")
        a.g.RunTimers()
        self.assertTrue(a.g.WallOfShameTutorial and a.g.WallOfShameTutorial.IsShown(a.g.WallOfShameTutorial))

    def test_players_who_had_the_addon_never_get_it_on_their_own(self):
        a = self.fresh(db={"members": {"Lwi Zi": {"hasAddon": True}}})
        self.assertEqual(a.db.tutorial, "done")
        a.g.RunTimers()
        self.assertIsNone(a.g.WallOfShameTutorial)

    @staticmethod
    def click(button):
        button.GetScript(button, "OnClick")(button)

    def test_every_step_renders_and_the_code_is_saved_without_a_guild(self):
        a = self.fresh()
        a.g.RunTimers()
        body = a.ns.Tutorial.body
        win = a.g.WallOfShameTutorial
        self.click(win.right)  # welcome -> group
        self.click(body.group.create)  # « Je crée le code » -> the code step
        edit = body.code.edit
        edit.SetText(edit, "swf1.abc")
        self.click(body.code.go)
        self.assertIsNone(a.db.connection)  # too short: refused, the rules say why
        edit.SetText(edit, "swf1.potes-de-lundi-42")
        self.click(body.code.go)
        self.assertEqual(a.db.connection, "swf1.potes-de-lundi-42")
        self.click(win.right)  # -> check
        self.click(body.check.test)  # test banners, no error
        self.click(win.right)  # -> done
        self.click(win.right)  # finish
        self.assertEqual(a.db.tutorial, "done")
        self.assertFalse(win.IsShown(win))

    def test_later_brings_it_back_next_login(self):
        a = self.fresh()
        a.g.RunTimers()
        win = a.g.WallOfShameTutorial
        self.click(win.left)  # « Plus tard » on the first step
        self.assertEqual(a.db.tutorial, "later")

    def test_in_a_guild_no_code_is_asked(self):
        a = self.fresh(guild="Bagarre")
        a.g.SlashCmdList.WALLOFSHAMEFOREVER("tuto")
        win = a.g.WallOfShameTutorial
        for _ in range(5):  # 4 steps forward, then « Terminer »
            self.click(win.right)
        self.assertIsNone(a.db.connection)
        self.assertEqual(a.db.tutorial, "done")

    def test_code_rules(self):
        a = self.fresh()
        valid = a.ns.ValidCode
        self.assertTrue(valid("swf1.potes-42"))
        self.assertTrue(valid("swf1.Potes_de_lundi"))
        self.assertFalse(valid("swf1.abc"))  # fewer than 6 characters after swf1.
        self.assertFalse(valid("swf1.potes de lundi"))  # space
        self.assertFalse(valid("potes-de-lundi"))
        self.assertFalse(valid("swf1.pôtes-42"))

    def test_code_saved_and_group_channel_ignores_capitals(self):
        a = self.fresh()
        self.assertTrue(a.ns.SetConnection("swf1.Potes-De-Lundi"))
        self.assertEqual(a.db.connection, "swf1.Potes-De-Lundi")
        b = self.fresh()
        b.ns.SetConnection("swf1.potes-de-lundi")
        a.g.RunTimers()
        b.g.RunTimers()
        self.assertEqual(a.lua_list(a.g.STATE.joined)[-1], b.lua_list(b.g.STATE.joined)[-1])

    def test_short_code_refused_by_the_command(self):
        a = self.fresh()
        a.g.SlashCmdList.WALLOFSHAMEFOREVER("code swf1.abc")
        self.assertIsNone(a.db.connection)
        self.assertIn("6", chat(a))


if __name__ == "__main__":
    unittest.main()

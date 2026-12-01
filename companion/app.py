"""Wall of Shame Forever companion as a background app (entry point of the .exe and the .app).

- no window: an icon near the clock (Windows) or in the menu bar (macOS), with the status, the
  log, start with the system, Quit (macOS: also Screen Recording permission and Uninstall)
- first launch: installs itself (Windows: %LOCALAPPDATA% + Settings > Apps; macOS: ~/Applications)
  and starts with the system; launching a newer copy replaces the installed one (update)
- one instance at a time
- updates: the menu says when a newer version is on GitHub, one click installs it (updater.py)
The system-specific parts are in platform_win.py and platform_mac.py (through osplat.py).
"""

import os
import sys
import threading

import osplat
import updater
from appinfo import APP, NAME

FROZEN = getattr(sys, "frozen", False)


def load_icon():
    """Bagarre Club logo (assets/icon.png, bundled by build.py)."""
    from PIL import Image
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    return Image.open(os.path.join(base, "assets", "icon.png"))


def ask_screen_permission(companion):
    """macOS: the system prompt, once, and how to give the permission."""
    if osplat.screen_capture_allowed():
        return
    flag = os.path.join(companion.DATA_DIR, "screen-permission-asked")
    osplat.request_screen_capture()
    if not os.path.exists(flag):
        open(flag, "w").close()
        osplat.message("To post your deaths and level-ups right away with a screenshot, allow the "
                       "companion in System Settings > Privacy & Security > Screen Recording, then "
                       "quit and reopen it.\n\nWithout it, events are still sent at /reload or "
                       "logout, without screenshots.")


def run():
    lock = osplat.single_instance()
    if not lock:
        osplat.message("The companion is already running: its icon is "
                       + ("in the menu bar." if sys.platform == "darwin" else "near the clock."))
        return

    import pystray
    import pairing
    import wallofshame_companion as companion

    stop = threading.Event()
    icon_ref = {}
    pair_lock = threading.Lock()

    def pair_dialog(auto=False):
        """Asks the pairing code (system window) and pairs this PC (pairing.py). One window at a time."""
        if not pair_lock.acquire(blocking=False):
            return
        try:
            intro = ("The guild's shared code is turned off: pair this PC to keep sending.\n\n" if auto else "")
            code = osplat.ask_text(intro + "Pairing code (6 characters): get one with /compagnon on Discord, "
                                   "or on the site, page Mon compagnon.")
            if not code:
                return
            sender = companion.SENDER
            try:
                who = companion.PAIRING.pair(sender.url if sender else None, code)
            except pairing.PairError as e:
                osplat.message(str(e), warning=True)
                return
            if sender:
                sender.paired()
            osplat.message(f"This PC is paired: {who}.\nWhat it sends is now in your name.")
        finally:
            pair_lock.release()
            if "icon" in icon_ref:
                icon_ref["icon"].update_menu()

    def unpair():
        companion.PAIRING.forget()
        osplat.message("This PC is no longer paired. It sends with the guild code again, if it is still open.")
        if "icon" in icon_ref:
            icon_ref["icon"].update_menu()

    def pair_clicked(_icon, _item):
        threading.Thread(target=pair_dialog, daemon=True).start()

    def unpair_clicked(_icon, _item):
        threading.Thread(target=unpair, daemon=True).start()

    # the bot says the guild code is turned off: the pairing window opens by itself
    companion.PAIR_NEEDED = lambda: threading.Thread(target=pair_dialog, kwargs={"auto": True}, daemon=True).start()
    worker = threading.Thread(target=companion_main, args=(companion, stop), daemon=True)
    worker.start()

    def open_log(_icon, _item):
        if os.path.exists(companion.LOG_PATH):
            osplat.open_path(companion.LOG_PATH)

    def toggle_startup(_icon, _item):
        osplat.set_startup(not osplat.startup_enabled())

    def allow_screen(_icon, _item):
        osplat.request_screen_capture()
        osplat.open_screen_capture_settings()

    def uninstall(icon, _item):
        if osplat.uninstall(current_instance=True):
            icon.stop()

    def quit_app(icon, _item):
        icon.stop()

    def install_update(_icon, _item):
        updater.install_async()

    def toggle_auto_update(_icon, _item):
        updater.set_auto(not updater.auto_enabled())

    def check_updates(_icon, _item):  # one click: check, and install what it finds
        updater.check_async(manual=True, then_install=True)

    # same layout as the TrollDiscord tray: status lines, actions, Quit
    menu = pystray.Menu(
        pystray.MenuItem(lambda _i: f"Status: {companion.STATUS['wow']}", None, enabled=False),
        pystray.MenuItem(lambda _i: f"Bot: {companion.STATUS['bot']}", None, enabled=False),
        pystray.MenuItem(lambda _i: f"Account: {companion.PAIRING.account_text()}", None, enabled=False),
        pystray.MenuItem(lambda _i: companion.STATUS["last"] or "Nothing sent yet", None, enabled=False),
        pystray.MenuItem(lambda _i: companion.STATUS["screen"], None, enabled=False,
                         visible=lambda _i: bool(companion.STATUS["screen"])),
        pystray.Menu.SEPARATOR,
        pystray.MenuItem("Allow screen recording…", allow_screen,
                         visible=lambda _i: bool(companion.STATUS["screen"])),
        pystray.MenuItem("Pair this PC…", pair_clicked, visible=lambda _i: not companion.PAIRING.paired()),
        pystray.MenuItem("Unpair this PC", unpair_clicked, visible=lambda _i: companion.PAIRING.paired()),
        pystray.MenuItem("Open log", open_log),
        pystray.MenuItem(osplat.STARTUP_LABEL, toggle_startup, checked=lambda _i: osplat.startup_enabled(),
                         visible=FROZEN),
        pystray.MenuItem("Uninstall…", uninstall, visible=FROZEN and osplat.UNINSTALL_IN_MENU),
        pystray.Menu.SEPARATOR,
        pystray.MenuItem(lambda _i: updater.menu_text() or "-", install_update,
                         enabled=lambda _i: updater.clickable(),
                         visible=lambda _i: FROZEN and bool(updater.menu_text())),
        pystray.MenuItem("Check for updates and install", check_updates, visible=FROZEN),
        pystray.MenuItem("Install updates automatically", toggle_auto_update,
                         checked=lambda _i: updater.auto_enabled(), visible=FROZEN),
        pystray.Menu.SEPARATOR,
        pystray.MenuItem("Quit", quit_app),
    )
    icon = pystray.Icon(APP, load_icon(), NAME, menu)
    icon_ref["icon"] = icon

    def refresh():  # tooltip and menu follow the status
        while not stop.wait(3):
            icon.title = f"{NAME}\n{companion.STATUS['wow']}\n{companion.STATUS['bot']}"[:127]
            icon.update_menu()

    threading.Thread(target=refresh, daemon=True).start()
    osplat.watch_quit(icon.stop)  # another instance (update, uninstall) asks us to stop
    notified = {"state": "", "version": ""}

    def update_changed():  # menu at once, and a notification for what the user should know
        try:
            icon.update_menu()
            state, version = updater.STATUS["state"], updater.STATUS["version"]
            new = state != notified["state"] and (
                state in ("uptodate", "failed", "error")  # results of a click
                or (state == "downloading" and updater.STATUS["auto"])  # updating by itself
                or (state == "available" and (updater.STATUS["manual"] or version != notified["version"])))
            notified["state"] = state
            if new:
                if state == "available":
                    notified["version"] = version
                if icon.HAS_NOTIFICATION:
                    text = (f"Updating to v{version} automatically, the companion restarts"
                            if state == "downloading" else updater.menu_text().replace(" - click to", ": menu >"))
                    icon.notify(text, NAME)
        except Exception:  # a notification is a bonus: never stop the updater for it
            pass

    updater.start(companion.DATA_DIR, log=companion.log, on_change=update_changed, stop=stop)
    if FROZEN:
        threading.Thread(target=ask_screen_permission, args=(companion,), daemon=True).start()
    icon.run()
    stop.set()
    worker.join(timeout=5)


def companion_main(companion, stop):
    try:
        companion.main(stop)
    except Exception as e:  # keep the icon, show the problem in the menu and the log
        companion.STATUS["wow"] = f"error: {e}"[:80]
        companion.log(f"error: {e!r}")


def main():
    if "--uninstall" in sys.argv:
        return osplat.uninstall()
    if osplat.needs_install():
        return osplat.install(quiet=updater.QUIET_FLAG in sys.argv)
    run()


if __name__ == "__main__":
    main()

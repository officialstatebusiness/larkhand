"""The small camera window. The tracker page comes from Larkhand's own folder and can't reach the internet;
pictures from the camera stay in this window and are never kept."""
import json
import os
import time
from urllib.parse import unquote, urlsplit

from gi.repository import Gdk, Gio, GLib, Gtk, Soup, WebKit2

from .dialogs import gesture_words
from .hands import HandCore, Notches, start_script
from .runner import Problem

ORIGIN = "larkhand://app"
POLICY = ("default-src 'none'; script-src larkhand: 'wasm-unsafe-eval'; worker-src larkhand:; frame-src larkhand:; connect-src larkhand:; "
          "style-src 'unsafe-inline'; media-src blob: mediastream:")
TYPES = {".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm"}


def web_root():
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    return next((p for p in (os.path.join(here, "Web"), os.path.join(os.path.dirname(here), "Web")) if os.path.isdir(p)), None)


def served(root, address):
    """The file behind an address of the page, or None when it isn't inside the page's own folder."""
    u = urlsplit(address)
    path = os.path.realpath(os.path.join(root, unquote(u.path).lstrip("/")))
    return path if u.netloc == "app" and path.startswith(os.path.realpath(root) + os.sep) and os.path.isfile(path) else None


class Hands(Gtk.Window):
    def __init__(self, settings, screen, act, check=False, message=None):
        super().__init__(title="Larkhand hands", resizable=False, default_width=240, default_height=204, icon_name="larkhand")
        self.settings, self.screen, self.act, self.check, self.message = settings, screen, act, check, message
        self.root, self.wheel, self.clock, self.finished = web_root(), Notches(), 0, False
        monitor = Gdk.Display.get_default().get_primary_monitor() or Gdk.Display.get_default().get_monitor(0)
        g, k = monitor.get_geometry(), monitor.get_scale_factor() if screen.moves_windows else 1
        double = Gtk.Settings.get_default().get_property("gtk-double-click-time") / 1000
        self.core = HandCore(settings, gesture_words(settings), (g.x * k, g.y * k, g.width * k, g.height * k), double)
        self.set_keep_above(True)
        self.stick()
        self.set_accept_focus(False)   # never takes the keyboard
        self.set_focus_on_map(False)
        self.set_skip_taskbar_hint(True)
        area = monitor.get_workarea()
        self.move(area.x + area.width - 264, area.y + area.height - 250)
        self.status = Gtk.Label(xalign=0, margin=4, ellipsize=3)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.web = self._page()
        self.web.set_size_request(240, 180)
        box.pack_start(self.web, True, True, 0)
        box.pack_end(self.status, False, False, 0)
        self.add(box)
        self.connect("delete-event", lambda *_: self.act("stop Hands are off.") or True)
        self.web.load_uri(ORIGIN + "/tracker.html")

    def _page(self):
        context = WebKit2.WebContext.new_ephemeral()
        context.register_uri_scheme("larkhand", self._serve)
        context.get_security_manager().register_uri_scheme_as_secure("larkhand")
        context.get_security_manager().register_uri_scheme_as_cors_enabled("larkhand")
        manager = WebKit2.UserContentManager()
        manager.connect("script-message-received::kv", self._heard)
        manager.register_script_message_handler("kv")
        web = WebKit2.WebView(web_context=context, user_content_manager=manager)
        web.set_background_color(Gdk.RGBA(0, 0, 0, 1))
        s = web.get_settings()
        s.set_enable_media_stream(True)
        s.set_enable_developer_extras(False)
        web.connect("permission-request", self._permission)
        web.connect("decide-policy", self._policy)
        web.connect("context-menu", lambda *_: True)
        web.connect("create", lambda *_: None)
        web.connect("load-changed", self._loaded)
        web.connect("web-process-terminated", lambda *_: self.act("stop Hand tracking stopped."))
        return web

    def _serve(self, request):
        path = served(self.root, request.get_uri()) if self.root else None
        if path is None:
            request.finish_error(GLib.Error.new_literal(Gio.io_error_quark(), "Not found", Gio.IOErrorEnum.NOT_FOUND))
            return
        answer = WebKit2.URISchemeResponse.new(Gio.File.new_for_path(path).read(None), os.path.getsize(path))
        answer.set_content_type(TYPES.get(os.path.splitext(path)[1], "application/octet-stream"))
        headers = Soup.MessageHeaders.new(Soup.MessageHeadersType.RESPONSE)
        headers.append("Content-Security-Policy", POLICY)
        headers.append("Cache-Control", "no-store")
        answer.set_http_headers(headers)
        request.finish_with_response(answer)

    def _permission(self, _web, request):
        camera = isinstance(request, WebKit2.UserMediaPermissionRequest) and request.get_property("is-for-video-device") \
            and not request.get_property("is-for-audio-device")
        (request.allow if camera else request.deny)()
        return True

    def _policy(self, _web, decision, kind):
        if kind == WebKit2.PolicyDecisionType.RESPONSE:
            return False
        ours = kind == WebKit2.PolicyDecisionType.NAVIGATION_ACTION and \
            decision.get_navigation_action().get_request().get_uri().startswith(ORIGIN + "/")
        (decision.use if ours else decision.ignore)()
        return True

    def _loaded(self, web, event):
        if event == WebKit2.LoadEvent.FINISHED and not self.finished:
            script = start_script(self.settings, self.check)
            if hasattr(web, "evaluate_javascript"):
                web.evaluate_javascript(script, -1, None, None, None, None)
            else:
                web.run_javascript(script, None, None)

    def _heard(self, _manager, result):
        if self.finished:
            return
        m = json.loads((result.get_js_value() if hasattr(result, "get_js_value") else result).to_json(0))
        if self.message:
            self.message(m)
        self._do(self.core.take(m, time.monotonic(), self.screen.mouse()))
        if self.status.get_text() != self.core.status():
            self.status.set_text(self.core.status())
        if self.core.moving() and not self.clock:
            self.clock = GLib.timeout_add(15, self._step)

    def _step(self):
        self._do(self.core.step(time.monotonic(), self.screen.mouse()))
        if self.core.moving() and not self.finished:
            return True
        self.clock = 0
        return False

    def _do(self, actions):
        for action in actions:
            a = action.split(" ")
            try:
                if a[0] == "move":
                    self.screen.move(int(a[1]), int(a[2]))
                elif a[0] in ("down", "up"):
                    self.screen.button("left", a[0] == "down")
                elif a[0] == "click":
                    self.screen.click(a[1])   # two quick clicks become a double click by themselves
                elif a[0] == "scroll":
                    x, y = self.wheel.read(int(a[1]), int(a[2]))
                    self.screen.wheel(y, -x)
                else:
                    self.act(action)
            except Problem as p:
                self.status.set_text(str(p))

    def finish(self):
        """Ends the page, which turns the camera off."""
        if self.finished:
            return
        self._do(self.core.let_go())
        self.finished = True
        if self.clock:
            GLib.source_remove(self.clock)
            self.clock = 0
        self.web.try_close()
        self.web.destroy()
        self.destroy()

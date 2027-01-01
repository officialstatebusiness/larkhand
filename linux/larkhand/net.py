"""The only place Larkhand goes online: weather and "read the page", and only when asked."""
import http.client
import time
import urllib.error
import urllib.request

from .runner import Problem

MOST, TIME = 2000000, 10


class _SafeOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not newurl.startswith("https://"):
            raise Problem("I only read pages with a safe (https) address.")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch(url):
    if not url.startswith("https://"):
        raise Problem("I only read pages with a safe (https) address.")
    try:
        ask = urllib.request.Request(url, headers={"User-Agent": "Larkhand"})
        with urllib.request.build_opener(_SafeOnly).open(ask, timeout=TIME) as answer:
            until, kept = time.monotonic() + TIME, b""
            while len(kept) < MOST and time.monotonic() < until:
                part = answer.read1(65536)
                if not part:
                    break
                kept += part
        return kept.decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        raise Problem("That site answered with an error (%d)." % e.code)
    except (OSError, ValueError, http.client.HTTPException):
        raise Problem("I couldn't reach that. Check the internet connection.")

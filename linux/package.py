#!/usr/bin/env python3
"""Makes build/Larkhand-linux.tar.gz. The same source always gives the same file, and it names no user."""
import gzip
import os
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
TOP = "larkhand-linux"
RUN = {"install.sh", "uninstall.sh", "bin/larkhand"}


def files():
    yield "LICENSE", os.path.join(ROOT, "LICENSE")
    for name in ("install.sh", "uninstall.sh", "bin/larkhand"):
        yield name, os.path.join(HERE, name)
    for name in ("commands.json", "words.json"):
        yield "shared/" + name, os.path.join(ROOT, "shared", name)
    for folder, ends in (("share", (".desktop", ".svg")), ("larkhand", (".py",))):
        for f in sorted(os.listdir(os.path.join(HERE, folder))):
            if f.endswith(ends):
                yield folder + "/" + f, os.path.join(HERE, folder, f)
    for here, inner, names in os.walk(os.path.join(ROOT, "Web")):
        inner.sort()
        for f in sorted(names):
            if not f.startswith("."):
                full = os.path.join(here, f)
                yield os.path.relpath(full, ROOT).replace(os.sep, "/"), full


def build(out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as raw, gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as z:
        with tarfile.open(fileobj=z, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for name, path in files():
                info = tarfile.TarInfo(TOP + "/" + name)
                info.size, info.mode = os.path.getsize(path), 0o755 if name in RUN else 0o644
                with open(path, "rb") as f:
                    tar.addfile(info, f)
    return out


if __name__ == "__main__":
    path = build(os.path.join(ROOT, "build", "Larkhand-linux.tar.gz"))
    print("%s (%d KB)" % (os.path.relpath(path, ROOT), os.path.getsize(path) // 1024))

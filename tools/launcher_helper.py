#!/usr/bin/env python3
"""Hilfsbefehle für tools/build_launcher.sh (Einstellung setzen, zippen).

Wird nur von build_launcher.sh aufgerufen. Braucht nur die Python-Standardbibliothek.
"""
import argparse
import json
import os
import re
import zipfile


def _read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def _write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def _section_bounds(text, section):
    m = re.search(r"^\[%s\][ \t]*$" % re.escape(section), text, re.M)
    if not m:
        return None
    nxt = re.compile(r"^\[", re.M).search(text, m.end())
    return m.end(), (nxt.start() if nxt else len(text))


def set_setting(project_file, section, key, value):
    """Setzt key=value (als Godot-String) in [section] einer project.godot."""
    text = _read(project_file)
    line = "%s=%s" % (key, json.dumps(value))
    bounds = _section_bounds(text, section)
    if not bounds:
        _write(project_file, text.rstrip("\n") + "\n\n[%s]\n\n%s\n" % (section, line))
        return
    start, end = bounds
    body = text[start:end]
    key_re = re.compile(r"^%s=.*$" % re.escape(key), re.M)
    if key_re.search(body):
        body = key_re.sub(lambda _: line, body, count=1)
    else:
        body = "\n" + line + body
    _write(project_file, text[:start] + body + text[end:])


def get_setting(project_file, section, key):
    text = _read(project_file)
    bounds = _section_bounds(text, section)
    if not bounds:
        return ""
    km = re.search(r"^%s=(.*)$" % re.escape(key), text[bounds[0]:bounds[1]], re.M)
    return json.loads(km.group(1)) if km else ""


def make_zip(out, prefix, files):
    """Packt Dateien flach (optional unter prefix/) in ein Zip. Ausführbare Dateien behalten +x."""
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for path in files:
            name = os.path.basename(path)
            arcname = (prefix + "/" + name) if prefix else name
            info = zipfile.ZipInfo.from_file(path, arcname)
            info.compress_type = zipfile.ZIP_DEFLATED
            mode = 0o755 if name.endswith((".x86_64", ".exe")) else 0o644
            info.external_attr = (0o100000 | mode) << 16
            with open(path, "rb") as f:
                z.writestr(info, f.read(), compresslevel=9)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("set-setting")
    p.add_argument("file"); p.add_argument("section"); p.add_argument("key"); p.add_argument("value")
    p = sub.add_parser("set-setting-file")
    p.add_argument("file"); p.add_argument("section"); p.add_argument("key"); p.add_argument("value_file")
    p = sub.add_parser("get-setting")
    p.add_argument("file"); p.add_argument("section"); p.add_argument("key")
    p = sub.add_parser("zip")
    p.add_argument("out"); p.add_argument("--prefix", default=""); p.add_argument("files", nargs="+")
    args = parser.parse_args()

    if args.cmd == "set-setting":
        set_setting(args.file, args.section, args.key, args.value)
    elif args.cmd == "set-setting-file":
        set_setting(args.file, args.section, args.key, _read(args.value_file))
    elif args.cmd == "get-setting":
        print(get_setting(args.file, args.section, args.key))
    elif args.cmd == "zip":
        make_zip(args.out, args.prefix, args.files)


if __name__ == "__main__":
    main()

"""Exécute le jeu dans le simulateur Roblox (LuaJIT via lupa) et joue une partie complète.

Installation (une fois) :  python3 -m pip install lupa
Usage :                    python3 tools/simulateur/run.py [variante ...]
Variantes :                default, styles, external, mobile  (toutes si aucune n'est donnée)
Code de sortie 0 = tout est passé.
"""
import os
import sys
import time

import lupa.luajit21 as lj

HERE = os.path.dirname(os.path.abspath(__file__))


def load_files(root):
    src = os.path.join(root, "src")
    files = []
    for dirpath, _, names in os.walk(src):
        for name in sorted(names):
            if name.endswith(".lua"):
                path = os.path.join(dirpath, name)
                rel = os.path.relpath(path, src).replace(os.sep, "/")
                with open(path, encoding="utf-8") as fh:
                    files.append({"rel": rel, "src": fh.read()})
    return files


def run(root, variant):
    lua = lj.LuaRuntime(unpack_returned_tuples=True)
    with open(os.path.join(HERE, "roblox_mock.lua"), encoding="utf-8") as fh:
        mock_src = fh.read()
    with open(os.path.join(HERE, "scenario.lua"), encoding="utf-8") as fh:
        scenario_src = fh.read()
    M = lua.execute(mock_src)
    files = lua.table_from([lua.table_from(f) for f in load_files(root)])
    scenario = lua.eval("function(src, ...) local fn = assert(loadstring(src, '@scenario.lua')) return fn(...) end")
    report, failures = scenario(scenario_src, M, files, variant)
    return report, int(failures)


def main():
    root = os.path.dirname(os.path.dirname(HERE))
    variants = sys.argv[1:] or ["default", "styles", "external", "mobile"]
    total = 0
    for variant in variants:
        start = time.time()
        report, failures = run(root, variant)
        total += failures
        print(f"######## Variante : {variant}  ({time.time() - start:.1f} s réelles)")
        print(report)
        print()
    sys.exit(1 if total else 0)


if __name__ == "__main__":
    main()

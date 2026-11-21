#!/usr/bin/env python3
"""
Génère les fichiers Roblox à partir du dossier src/.

Usage :  python3 tools/build_rbxmx.py
Sortie :
  build/SlimeEggs.rbxlx              lieu complet : s'ouvre directement dans Roblox Studio
  build/ReplicatedStorage.rbxmx      } modèles à insérer dans un lieu existant
  build/ServerScriptService.rbxmx    } (clic droit sur le service > "Insert from File...")
  build/StarterPlayerScripts.rbxmx   }

Convention des noms de fichiers (identique à Rojo) :
  Nom.server.lua  -> Script
  Nom.client.lua  -> LocalScript
  Nom.lua         -> ModuleScript
  dossier/        -> Folder

ReplicatedStorage reçoit aussi un dossier vide Assets/{TreeModels, EggMeshes} où l'on
dépose les modèles 3D importés (voir docs/05-assets-externes.md).
"""

from pathlib import Path
import sys
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
OUT = ROOT / "build"

TARGETS = {
    "ReplicatedStorage": SRC / "ReplicatedStorage",
    "ServerScriptService": SRC / "ServerScriptService",
    "StarterPlayerScripts": SRC / "StarterPlayer" / "StarterPlayerScripts",
}

# Dossiers vides ajoutés à ReplicatedStorage
ASSET_FOLDERS = {"Assets": ["TreeModels", "EggMeshes"]}

HEADER = (
    '<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
    'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
    'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
    '<Meta name="ExplicitAutoJoints">true</Meta><External>null</External><External>nil</External>'
)
FOOTER = "</roblox>"

_ref = 0


def next_ref():
    global _ref
    _ref += 1
    return f"RBX{_ref:08X}"


def cdata(text):
    # Un "]]>" dans le code couperait le CDATA : on le découpe proprement.
    return "<![CDATA[" + text.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def item(cls, name, children=""):
    return (
        f'<Item class="{cls}" referent="{next_ref()}"><Properties>'
        f'<string name="Name">{escape(name)}</string></Properties>{children}</Item>'
    )


def script_item(path: Path):
    name = path.name
    if name.endswith(".server.lua"):
        cls, name = "Script", name[: -len(".server.lua")]
    elif name.endswith(".client.lua"):
        cls, name = "LocalScript", name[: -len(".client.lua")]
    elif name.endswith(".lua"):
        cls, name = "ModuleScript", name[: -len(".lua")]
    else:
        return ""
    source = path.read_text(encoding="utf-8")
    props = [f'<string name="Name">{escape(name)}</string>']
    if cls != "ModuleScript":
        props.append('<bool name="Disabled">false</bool>')
    props.append(f'<ProtectedString name="Source">{cdata(source)}</ProtectedString>')
    return f'<Item class="{cls}" referent="{next_ref()}"><Properties>' + "".join(props) + "</Properties></Item>"


def build_children(folder: Path):
    for child in sorted(folder.iterdir(), key=lambda p: (p.is_file(), p.name)):
        if child.is_dir():
            yield item("Folder", child.name, "".join(build_children(child)))
        elif child.suffix == ".lua":
            yield script_item(child)


def asset_folders():
    out = []
    for name, subfolders in ASSET_FOLDERS.items():
        out.append(item("Folder", name, "".join(item("Folder", sub) for sub in subfolders)))
    return "".join(out)


def contents(target_name):
    body = "".join(build_children(TARGETS[target_name]))
    if target_name == "ReplicatedStorage":
        body += asset_folders()
    return body


def write(name, xml):
    OUT.mkdir(exist_ok=True)
    out = OUT / name
    out.write_text(xml, encoding="utf-8")
    print(f"OK  {out.relative_to(ROOT)}  ({out.stat().st_size // 1024} Ko)")
    return out


def main():
    for folder in TARGETS.values():
        if not folder.exists():
            print(f"Dossier manquant : {folder}", file=sys.stderr)
            sys.exit(1)

    # Modèles à insérer dans un lieu existant
    for name in TARGETS:
        write(f"{name}.rbxmx", HEADER + contents(name) + FOOTER)

    # Lieu complet (les services absents, comme Workspace ou Lighting, sont créés par Studio)
    place = (
        HEADER
        + item("ReplicatedStorage", "ReplicatedStorage", contents("ReplicatedStorage"))
        + item("ServerScriptService", "ServerScriptService", contents("ServerScriptService"))
        + item("StarterPlayer", "StarterPlayer", item("StarterPlayerScripts", "StarterPlayerScripts", contents("StarterPlayerScripts")))
        + FOOTER
    )
    write("SlimeEggs.rbxlx", place)


if __name__ == "__main__":
    main()

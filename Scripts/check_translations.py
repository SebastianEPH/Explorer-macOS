#!/usr/bin/env python3
"""Textos de la interfaz sin traducir, claves repetidas y formatos (%@, %lld) que no cuadran.
Uso: python3 Scripts/check_translations.py   (también lo corre Scripts/test.sh)"""
import glob, os, re, sys

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
STRING = r'"((?:[^"\\]|\\.)*)"'
VIEWS = r'(?:Text|Button|Toggle|Label|Menu|Section|Picker|TextField|LabeledContent|CommandMenu|TableColumn|SecureField|Stepper|DisabledReason|\.help|\.alert|SettingsPreviewBox\(title: |String\(localized: )'
# Iguales en todos los idiomas o ejemplos de las vistas previas.
SAME = {"PNG", "JPEG", "px", "smb://server/share", "Proyecto", "Proyectos", "Descargas", "Informe.pdf", "Vacaciones.jpg",
        "Fotos.zip", "NVMe 2TB", "English", "Español", "AirDrop", ", systemImage: "}

def shape(key):  # «\(x)» y «%@» valen lo mismo para comparar
    out, i = "", 0
    while i < len(key):
        if key[i:i + 2] == "\\(":
            depth, i = 0, i + 1
            while i < len(key):
                depth += {"(": 1, ")": -1}.get(key[i], 0)
                i += 1
                if depth == 0: break
            out += "%?"
        else:
            out += key[i]; i += 1
    return re.sub(r"%(?:\d+\$)?(?:lld|ld|d|@|\.\d+f|f)", "%?", out).replace("%%", "%")

problems, known = [], {}
for match in re.finditer(r"^\s*" + STRING + r"\s*=\s*" + STRING + r"\s*;", open("Localization/es.lproj/Localizable.strings", encoding="utf8").read(), re.M):
    key, value = match.groups()
    if key in known: problems.append(f"repetida: {key}")
    known[key] = value
    formats = [sorted(re.sub(r"\d+\$", "", f) for f in re.findall(r"%(?:\d+\$)?(?:lld|ld|d|@|\.\d+f|f)", text)) for text in (key, value)]
    if formats[0] != formats[1]: problems.append(f"formato distinto: {key} → {value}")
shapes = {shape(key) for key in known}

for path in sorted(glob.glob("Sources/**/*.swift", recursive=True)):
    for number, line in enumerate(open(path, encoding="utf8"), 1):
        code = re.sub(r"\s//.*$", "", line)
        texts = re.findall(VIEWS + r"\(?\s*" + STRING, code)
        texts += re.findall(r"case [^\n]*?: " + STRING + r"\s*$", code)  # propiedades que devuelven un texto
        texts += [t for t in re.findall(r"[?:] " + STRING, code) if " " in t and re.match(r"[A-Z“]", t) and "Text(" in code]
        for text in texts:
            if text.count("(") > text.count(")"): continue  # comillas dentro de «\\(…)»: no se puede leer así
            if text in SAME or not re.search("[A-Za-z]{2}", shape(text).replace("%?", "")): continue
            if not re.search(r"[ A-Z“]", text) or shape(text) in shapes: continue
            problems.append(f"sin traducir: {os.path.basename(path)}:{number}  {text}")

for problem in dict.fromkeys(problems): print("  ✘ " + problem)
print(f"Traducciones: {len(known)} textos" + ("" if problems else ", todo bien"))
sys.exit(1 if problems else 0)

#!/usr/bin/env python3
"""Garde-fou anti-code mort pour les sources Swift de Kixou Control.

Liste les vues, types, routes et fonctions sans référence dans le code de
l'app. Les déclarations des dossiers vendored (SideInstaller/ios-app et le
code amont de LiveContainer) sont ignorées, mais leurs fichiers compilés
comptent comme références. La colle Kixou de LiveContainer
(LiveContainerStore.swift, LiveContainerView.swift) reste analysée.
Code de sortie : 1 si un symbole orphelin est trouvé, 0 sinon.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "ios" / "KixouControl"
WIDGETS = ROOT / "ios" / "KixouWidgets"
VENDORED = tuple(
    (APP / path).resolve()
    for path in (
        "SideInstaller/ios-app",
        "SideStore",
        "LiveContainer/SideStoreSupport",
        "LiveContainer/LiveContainer",
        "LiveContainer/LiveContainerSwiftUI",
        "LiveContainer/litehook",
        "LiveContainer/TweakLoader",
    )
)

# Méthodes exigées par UIKit, SwiftUI, Codable, XCTest ou appelées par le système.
SKIP_FUNCTIONS = {
    "body",
    "callAsFunction",
    "deinit",
    "description",
    "dismantleUIView",
    "encode",
    "decode",
    "errorDescription",
    "get",
    "getSnapshot",
    "getTimeline",
    "hash",
    "metadataOutput",
    "init",
    "main",
    "makeBody",
    "makeCoordinator",
    "makeUIView",
    "netService",
    "netServiceBrowser",
    "netServiceDidResolveAddress",
    "observeValue",
    "set",
    "setUp",
    "setUpWithError",
    "tearDown",
    "tearDownWithError",
    "timeline",
    "updateUIView",
    "webViewWebContentProcessDidTerminate",
}

# Symboles utilisés par le système sans être nommés dans le code de l'app.
ALLOWLIST = {
    "KixouControlApp",  # @main
    "NightModeIntent",  # AppIntent découvert par le système (Shortcuts)
}

DECL_RE = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:public |internal |private |fileprivate |final |open |nonisolated )*"
    r"(struct|class|enum|protocol|actor|typealias)\s+(\w+)"
)
FUNC_RE = re.compile(
    r"^[ \t]*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?P<prefix>(?:public |internal |private |fileprivate |open |final |static |class |"
    r"mutating |nonmutating |nonisolated |override |convenience |required )*)"
    r"func\s+(?P<name>\w+)\s*[<(]"
)
ROUTE_ENUM_RE = re.compile(r"\benum\s+(\w*Route\w*)\b[^{]*\{")


def strip_comments(text: str) -> str:
    """Retire les commentaires Swift en gardant les chaînes intactes."""
    out: list[str] = []
    i = 0
    n = len(text)
    state = "code"
    while i < n:
        if state == "line":
            if text[i] == "\n":
                state = "code"
                out.append("\n")
            i += 1
            continue
        if state == "block":
            if text.startswith("*/", i):
                state = "code"
                i += 2
            else:
                i += 1
            continue
        if state == "multi":
            if text.startswith('"""', i):
                out.append('"""')
                i += 3
                state = "code"
            else:
                out.append(text[i])
                i += 1
            continue
        if state == "string":
            out.append(text[i])
            if text[i] == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if text[i] == '"':
                state = "code"
            i += 1
            continue
        if text.startswith('"""', i):
            out.append('"""')
            i += 3
            state = "multi"
            continue
        if text[i] == '"':
            out.append('"')
            i += 1
            state = "string"
            continue
        if text.startswith("//", i):
            state = "line"
            i += 2
            continue
        if text.startswith("/*", i):
            state = "block"
            i += 2
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


def swift_files(base: Path, include_vendored: bool = False) -> list[Path]:
    result = []
    for path in sorted(base.rglob("*.swift")):
        resolved = path.resolve()
        if not include_vendored and any(resolved == vendored or vendored in resolved.parents for vendored in VENDORED):
            continue
        result.append(path)
    return result


def route_cases(body: str) -> list[str]:
    cases: list[str] = []
    for line in body.splitlines():
        stripped = line.strip()
        if not stripped.startswith("case "):
            continue
        declaration = stripped[5:].split("//", 1)[0]
        for item in declaration.split(","):
            name = re.match(r"\s*(\w+)", item)
            if name:
                cases.append(name.group(1))
    return cases


def enum_body(text: str, start: int) -> str:
    depth = 0
    for index in range(start, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start + 1 : index]
    return text[start + 1 :]


def main() -> int:
    sources = swift_files(APP) + swift_files(WIDGETS)
    ref_paths = swift_files(APP, include_vendored=True) + swift_files(WIDGETS)
    raw = {path: path.read_text(encoding="utf-8", errors="ignore") for path in ref_paths}
    texts = {path: strip_comments(text) for path, text in raw.items()}
    all_code = "\n".join(texts.values())

    def occurrences(name: str) -> int:
        return len(re.findall(r"\b" + re.escape(name) + r"\b", all_code))

    orphans: list[tuple[str, str, Path]] = []
    seen_types: set[str] = set()
    seen_funcs: set[str] = set()
    seen_cases: set[tuple[str, str]] = set()

    for path in sources:
        text = texts[path]
        lines = text.splitlines()
        rel = path.relative_to(ROOT)

        # Types, vues et routes.
        for index, line in enumerate(lines):
            decl = DECL_RE.match(line)
            if not decl:
                continue
            kind, name = decl.groups()
            if name in ALLOWLIST or name.startswith("_"):
                continue
            context = "\n".join(lines[max(0, index - 3) : index + 1])
            if "@main" in context or "@UIApplicationMain" in context:
                continue
            if name not in seen_types:
                seen_types.add(name)
                if occurrences(name) <= 1:
                    orphans.append((kind, name, rel))

        # Cases des enums de routes.
        for match in ROUTE_ENUM_RE.finditer(text):
            body = enum_body(text, match.end() - 1)
            for case_name in route_cases(body):
                key = (match.group(1), case_name)
                if key in seen_cases:
                    continue
                seen_cases.add(key)
                if not re.search(r"\.\s*" + re.escape(case_name) + r"\b", all_code):
                    orphans.append(("route", f"{match.group(1)}.{case_name}", rel))

        # Fonctions sans appelant (hors méthodes système/protocole).
        for index, line in enumerate(lines):
            func = FUNC_RE.match(line)
            if not func:
                continue
            name = func.group("name")
            prefix = func.group("prefix")
            if name in SKIP_FUNCTIONS or name.startswith("test") or name in seen_funcs:
                continue
            if "override" in prefix:
                continue
            context = "\n".join(lines[max(0, index - 2) : index + 1])
            if "@objc" in context or "@IBAction" in context:
                continue
            seen_funcs.add(name)
            if occurrences(name) <= 1:
                orphans.append(("func", name, rel))

    for kind, name, rel in sorted(orphans, key=lambda item: (item[0], item[1])):
        print(f"{kind}: {name} ({rel})")
    print(f"Symboles orphelins : {len(orphans)}")
    return 1 if orphans else 0


if __name__ == "__main__":
    sys.exit(main())

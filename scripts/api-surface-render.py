#!/usr/bin/env python3
"""Renders the symbol graph of one module as sorted, toolchain-neutral text (scripts/api-surface.sh, Appendix C-29).

Input: the folder `swift-symbolgraph-extract -minimum-access-level public -skip-synthesized-members` wrote for the
module (`<Module>.symbols.json`, plus `<Module>@<Other>.symbols.json` for its extensions of other modules' types).
Output: one line per public declaration, spelled as Swift declares it (attributes such as `@MainActor`, `@escaping`,
`@Sendable`, `async`, `throws`, accessors and default arguments included), availability as an `@available` prefix,
conformances and protocol roles as a trailing comment. Members are indented under their type; extensions of other
modules' types are grouped under `extension <Module>.<Type>`. Members a foreign protocol extension contributes
(`::SYNTHESIZED::`), `package` and internal declarations are left out; implicit marker protocols (`Copyable`,
`Escapable`, `SendableMetatype`, `BitwiseCopyable`) are not listed. Members are sorted, so declaration order in the
sources does not matter — except for enum cases, which keep their declaration order (the symbol graph's order): it fixes
implicit raw values, `Comparable` order and `allCases` (`DeliveryRung`, `Weekday`, §4.2). A conformance this module
gives a type of another module is listed as `extension <USR>  // conforms to …`. Raw values, extension constraints and
public names that start with `_` (which the symbol graph treats as internal) are not in the graph: the Core tests pin
the raw values, and `scripts/api-surface.sh` refuses underscored public names.
"""
import glob
import json
import os
import sys

# `--undocumented <folder> <module>` (SPEC §2.2, §14 "every public declaration has a DocC comment", P10): lists the
# public declarations written in the module's sources that carry no doc comment, one per line, and exits 1 when there
# is any. Members the compiler synthesizes (Codable's `init(from:)`, `init(rawValue:)`) have no source location and
# are not declarations to document; the graphs are extracted with `-skip-inherited-docs`, so a protocol witness
# needs its own comment.
undocumented_mode = len(sys.argv) > 1 and sys.argv[1] == "--undocumented"
if undocumented_mode:
    sys.argv.pop(1)
folder, module = sys.argv[1], sys.argv[2]
MARKERS = {"Copyable", "Escapable", "SendableMetatype", "BitwiseCopyable"}
KIND_RANK = {
    "swift.associatedtype": 0, "swift.typealias": 1, "swift.enum.case": 2, "swift.init": 3,
    "swift.type.property": 4, "swift.property": 5, "swift.type.subscript": 6, "swift.subscript": 7,
    "swift.type.method": 8, "swift.method": 9, "swift.func.op": 10, "swift.func": 11, "swift.var": 12,
    "swift.protocol": 13, "swift.enum": 14, "swift.struct": 15, "swift.class": 16, "swift.actor": 17,
}

symbols, relationships, order = {}, [], {}
for path in sorted(glob.glob(os.path.join(folder, "*.symbols.json"))):
    graph = json.load(open(path))
    for symbol in graph["symbols"]:
        usr = symbol["identifier"]["precise"]
        if "::SYNTHESIZED::" not in usr and symbol.get("accessLevel") in ("public", "open"):
            symbols[usr] = symbol
            order[usr] = len(order)
    relationships += graph["relationships"]

if undocumented_mode:
    missing = []
    for usr, symbol in symbols.items():
        location = symbol.get("location")
        if not location:
            continue
        lines = symbol.get("docComment", {}).get("lines", [])
        if not any(line.get("text", "").strip() for line in lines):
            path = location["uri"].split("/Sources/", 1)[-1]
            missing.append(f"{path}:{location['position']['line'] + 1}: {'.'.join(symbol['pathComponents'])}")
    for entry in sorted(missing):
        print(f"undocumented public declaration: {entry}")
    sys.exit(1 if missing else 0)


def name_of(usr, fallback):
    if usr in symbols:
        return ".".join(symbols[usr]["pathComponents"])
    return (fallback or usr).split(".")[-1]


parent, foreign_parent, conformances, roles, foreign_conformances = {}, {}, {}, {}, set()
for r in relationships:
    source, target, kind = r["source"], r["target"], r["kind"]
    if source not in symbols:
        if kind == "conformsTo" and "::SYNTHESIZED::" not in source:
            protocol = name_of(target, r.get("targetFallback"))
            if protocol not in MARKERS:
                foreign_conformances.add((source, protocol))
        continue
    if kind in ("memberOf", "requirementOf", "optionalRequirementOf") and target in symbols:
        parent[source] = target
    if kind == "memberOf" and target not in symbols:
        foreign_parent[source] = r.get("targetFallback", target)
    if kind == "conformsTo":
        protocol = name_of(target, r.get("targetFallback"))
        if protocol not in MARKERS:
            conformances.setdefault(source, set()).add(protocol)
    elif kind == "requirementOf":
        roles.setdefault(source, set()).add("requirement")
    elif kind == "optionalRequirementOf":
        roles.setdefault(source, set()).add("optional requirement")
    elif kind == "defaultImplementationOf":
        roles.setdefault(source, set()).add("default implementation")

# A default implementation is linked to the requirement it implements, not to the protocol: its parent is the type
# whose path is the symbol's path minus its last component, when that type is one of the module's own.
TYPE_KINDS = {"swift.protocol", "swift.enum", "swift.struct", "swift.class", "swift.actor"}
by_path = {tuple(s["pathComponents"]): u for u, s in symbols.items() if s["kind"]["identifier"] in TYPE_KINDS}
for usr, symbol in symbols.items():
    owner = by_path.get(tuple(symbol["pathComponents"][:-1]))
    if usr not in parent and owner is not None:
        parent[usr] = owner
        foreign_parent.pop(usr, None)


def availability(symbol):
    parts = []
    for item in symbol.get("availability", []):
        domain = item.get("domain", "*")
        if item.get("isUnconditionallyUnavailable"):
            parts.append(f"@available({domain}, unavailable)")
            continue
        for key, label in (("introduced", ""), ("deprecated", "deprecated: "), ("obsoleted", "obsoleted: ")):
            if key in item:
                v = item[key]
                version = ".".join(str(v[k]) for k in ("major", "minor", "patch") if k in v)
                parts.append(f"@available({domain}, {label}{version})" if label else f"@available({domain} {version}, *)")
        if item.get("isUnconditionallyDeprecated"):
            parts.append(f"@available({domain}, deprecated)")
    return " ".join(sorted(parts))


def line(usr):
    symbol = symbols[usr]
    declaration = " ".join("".join(f["spelling"] for f in symbol.get("declarationFragments", [])).split())
    text = " ".join(part for part in (availability(symbol), declaration) if part)
    notes = []
    if usr in conformances:
        notes.append("conforms to " + ", ".join(sorted(conformances[usr])))
    notes += sorted(roles.get(usr, ()))
    return text + ("  // " + "; ".join(notes) if notes else "")


children = {}
for usr in symbols:
    if usr in parent:
        children.setdefault(parent[usr], []).append(usr)


def sort_key(usr):
    kind = symbols[usr]["kind"]["identifier"]
    return (KIND_RANK.get(kind, 99), order[usr] if kind == "swift.enum.case" else 0, line(usr))


def render(usrs, depth, out):
    for usr in sorted(usrs, key=sort_key):
        out.append("  " * depth + line(usr))
        render(children.get(usr, []), depth + 1, out)


out = [f"module {module}"]
render([u for u in symbols if u not in parent and u not in foreign_parent], 0, out)
for extended in sorted(set(foreign_parent.values())):
    out.append(f"extension {extended}")
    render([u for u, p in foreign_parent.items() if p == extended], 1, out)
for source, protocol in sorted(foreign_conformances):
    out.append(f"extension {source}  // conforms to {protocol}")
print("\n".join(out))

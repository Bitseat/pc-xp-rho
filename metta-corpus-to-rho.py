#!/usr/bin/env python3
"""Convert a propositional calculus corpus from MeTTa to f1r3lang.

    python3 metta-corpus-to-rho.py propositional-calculus-reversed-arguments.metta

writes propositional-calculus-reversed-arguments.rho, a program publishing
each assertion of the corpus on the public name of its index, like the
indexed atoms of the MeTTa space:

    (MkIndexed I (MkAxiom LABEL AXIOM))
        @("propositional-calculus-reversed-arguments", I)!(("MkAxiom", "LABEL", AXIOM))
    (MkIndexed I (MkTheorem LABEL PROOF THEOREM))
        @("propositional-calculus-reversed-arguments", I)!(("MkTheorem", "LABEL", PROOF, THEOREM))

Symbols become strings and expressions lists, as pc-xp.rho expects.
"""

import re
import sys
from pathlib import Path


def parse(tokens):
    """Parse the S-expression at the head of a token iterator."""
    token = next(tokens)
    if token != "(":
        return token
    items = []
    while (item := parse(tokens)) != ")":
        items.append(item)
    return items


def rho(term):
    if isinstance(term, list):
        return "[" + ", ".join(map(rho, term)) + "]"
    if re.search(r'["\\`]', term):
        raise ValueError(f"symbol needs escaping: {term}")
    return f'"{term}"'


def assertion(record):
    match record:
        case ["MkAxiom", label, axiom]:
            return f'("MkAxiom", {rho(label)}, {rho(axiom)})'
        case ["MkTheorem", label, proof, theorem]:
            return f'("MkTheorem", {rho(label)}, {rho(proof)}, {rho(theorem)})'
    raise ValueError(f"unexpected assertion: {record}")


def main(source):
    source = Path(source)
    entries = {}
    for line in source.read_text(encoding="utf-8").splitlines():
        if line.startswith("(MkIndexed"):
            _, index, record = parse(iter(re.findall(r"[()]|[^\s()]+", line)))
            entries[int(index)] = assertion(record)
    if sorted(entries) != list(range(len(entries))):
        raise ValueError("indices are not 0, 1, 2, ...")
    name = source.stem
    target = source.with_suffix(".rho")
    target.write_text(
        f"// {target.name}, generated from\n"
        f"// {source.name} by {Path(__file__).name}.\n"
        f"// It publishes the assertion of index I on the public name\n"
        f'// @("{name}", I):\n'
        f'// ("MkAxiom", LABEL, AXIOM) or ("MkTheorem", LABEL, PROOF, THEOREM).\n'
        + " |\n".join(f'@("{name}", {i})!({entries[i]})' for i in range(len(entries)))
        + "\n",
        encoding="utf-8",
    )
    print(f"{target}: {len(entries)} assertions")


if __name__ == "__main__":
    for path in sys.argv[1:]:
        main(path)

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

Each assertion also comes with its matcher, on the same line: its
conclusion compiled into Rholang patterns, as PeTTa compiles the atoms of a
space into Prolog clauses, so that matching a term with it takes one step of
the interpreter instead of one per symbol.  The greek letters are the
variables of the conclusion, the other symbols constants:

    @("match", CORPUS, LABEL)!(ret, TERM, FRAME, GROUND, LINEAR)

replies the bindings {(GREEK, Nil): [SUBTERM, FRAME], ...} that make the
conclusion equal to TERM; Nil if no substitution of the variables of both can
make them equal; else "unify": then TERM, whose variables are tuples (NAME,
FRAME), may unify with the conclusion, which the matcher does not decide.
GROUND tells whether TERM has no variables, LINEAR whether none of them
occurs twice.  A variable of the conclusion that occurs twice is matched
with subterms of TERM that may unify only if their root symbols do.

A matcher that finds variables of TERM where the conclusion has symbols
hands TERM, if LINEAR, to the two-way matcher of the conclusion, on
@("match2", CORPUS, LABEL): it also binds the variables of TERM found in
place of the arguments of the conclusion, or of the whole conclusion, and
replies [BINDINGS, ENTRIES], ENTRIES being ((NAME, FRAME), [SUBTERM, FRAME])
for each of them; else "unify".  As none of them occurs twice, binding them
cannot make a cycle.

The hypotheses of a theorem, which have no variables, have matchers too, on
@("match-hyp", CORPUS, LABEL) for the label of the hypothesis in the
proof's λ: they reply {} if TERM equals the hypothesis, else "unify" if
TERM may unify with it, else Nil.
"""

import itertools
import re
import sys
from pathlib import Path

# The symbols that become variables when an assertion is added to the
# knowledge bases, the greeks of pc-xp-parallel.rho.
GREEKS = ["𝜑", "𝜓", "𝜒", "𝜃", "𝜏", "𝜂", "𝜁", "𝜎", "𝜌", "𝜇", "𝜆", "𝜅"]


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


def matcher(corpus, record):
    """The matcher of the conclusion of an assertion."""
    label, statement = record[1], record[-1]
    if isinstance(statement, list) and statement[:1] == ["->"]:
        conclusion = statement[-1]
    else:
        conclusion = statement
    first, equal = {}, []

    def strict(term):
        if isinstance(term, list):
            return "[" + ", ".join(map(strict, term)) + "]"
        if term not in GREEKS:
            return rho(term)
        variable = f"v{len(first) + len(equal)}"
        if term in first:
            equal.append(f"{first[term]} == {variable}")
        else:
            first[term] = variable
        return variable

    def relaxed(term, operator=False):
        # The structure of the conclusion, where TERM may have a variable.
        if term in GREEKS:
            return "_"
        if isinstance(term, list):
            inner = "[" + ", ".join([relaxed(term[0], True)] + [relaxed(t) for t in term[1:]]) + "]"
        else:
            inner = rho(term)
        return inner if operator else f"({inner} \\/ (_, _))"

    cases = [f"{strict(conclusion)} => "]
    bindings = "{" + ", ".join(f"({rho(g)}, Nil): [{v}, fr]" for g, v in first.items()) + "}"
    if equal:
        # Whether the subterms of each pair have the same root symbol, or
        # one is a variable.
        pairs = [e.split(" == ") for e in equal]
        checks = " | ".join(
            f"match [{a}, {b}] {{ [(_, _), _] => c{i}!(true)  [_, (_, _)] => c{i}!(true)  "
            f"[[h ...x], [k ...y]] => c{i}!(h == k and x.length() == y.length())  "
            f"[x, y] => c{i}!(x == y) }}"
            for i, (a, b) in enumerate(pairs))
        joined = " & ".join(f"@b{i} <- c{i}" for i in range(len(pairs)))
        fits = " and ".join(f"b{i}" for i in range(len(pairs)))
        names = ", ".join(f"c{i}" for i in range(len(pairs)))
        cases[0] += (f'if ({" and ".join(equal)}) ret!({bindings}) else if (ground) ret!(Nil) '
                     f'else new {names} in {{ {checks} | '
                     f'for ({joined}) {{ if ({fits}) ret!("unify") else ret!(Nil) }} }}')
    else:
        cases[0] += f"ret!({bindings})"
    if conclusion not in GREEKS:
        cases.append(f'{relaxed(conclusion)} => if (linear) '
                     f'@("match2", "{corpus}", {rho(label)})!(*ret, g, fr, ground, linear) '
                     f'else ret!("unify")')
        cases.append("_ => ret!(Nil)")
    return (f'contract @("match", "{corpus}", {rho(label)})(ret, @g, @fr, @ground, @linear) = '
            f'{{ match g {{ {"  ".join(cases)} }} }}')


def two_way_matcher(corpus, record):
    """The two-way matcher of the conclusion of an assertion, for TERM with
    variables, none twice: it matches the arguments of the conclusion's
    operator either with subterms of TERM, as the matcher, or, those that
    are not variables of the conclusion, with variables of TERM; or the
    whole conclusion with TERM, if TERM is a variable.  It replies
    [BINDINGS, ENTRIES], the bindings of the variables of the conclusion and
    the bindings of the variables of TERM ((NAME, FRAME), [SUBTERM, FRAME]),
    that make them equal; else "unify".  Matching deeper variables of TERM
    would take a case for each combination of their places, so they are
    left to unification."""
    label, statement = record[1], record[-1]
    if isinstance(statement, list) and statement[:1] == ["->"]:
        conclusion = statement[-1]
    else:
        conclusion = statement
    if not isinstance(conclusion, list):
        return []
    operator, arguments = conclusion[0], conclusion[1:]

    def term(t):
        # A subterm of the conclusion, its variables those of FRAME.
        if isinstance(t, list):
            return "[" + ", ".join(map(term, t)) + "]"
        return f"({rho(t)}, Nil)" if t in GREEKS else rho(t)

    cases = [f"(_, _) => ret!([{{}}, [(g, [{term(conclusion)}, fr])]])"]
    structural = [i for i, a in enumerate(arguments) if a not in GREEKS]
    for n in range(1, len(structural) + 1):
        for variables in itertools.combinations(structural, n):
            first, equal = {}, []

            def strict(t):
                if isinstance(t, list):
                    return "[" + ", ".join(map(strict, t)) + "]"
                if t not in GREEKS:
                    return rho(t)
                variable = f"v{len(first) + len(equal)}"
                if t in first:
                    equal.append(f"{first[t]} == {variable}")
                else:
                    first[t] = variable
                return variable

            patterns = [f"(w{i}, u{i})" if i in variables else strict(a)
                        for i, a in enumerate(arguments)]
            bindings = "{" + ", ".join(f"({rho(g)}, Nil): [{v}, fr]" for g, v in first.items()) + "}"
            entries = "[" + ", ".join(f"((w{i}, u{i}), [{term(arguments[i])}, fr])"
                                      for i in variables) + "]"
            reply = f"ret!([{bindings}, {entries}])"
            if equal:
                reply = f'if ({" and ".join(equal)}) {reply} else ret!("unify")'
            cases.append(f'[{", ".join([rho(operator)] + patterns)}] => {reply}')
    cases.append('_ => ret!("unify")')
    return [f'contract @("match2", "{corpus}", {rho(label)})(ret, @g, @fr, @ground, @linear) = '
            f'{{ match g {{ {"  ".join(cases)} }} }}']


def hypothesis_matchers(corpus, record):
    """The matchers of the hypotheses of a theorem."""
    if record[0] != "MkTheorem":
        return []
    proof, statement = record[2], record[3]
    if not (isinstance(proof, list) and proof[:1] == ["λ"]
            and isinstance(statement, list) and statement[:1] == ["->"]
            and len(proof) == len(statement)):
        return []

    def relaxed(term, operator=False):
        if isinstance(term, list):
            inner = "[" + ", ".join([relaxed(term[0], True)] + [relaxed(t) for t in term[1:]]) + "]"
        else:
            inner = rho(term)
        return inner if operator else f"({inner} \\/ (_, _))"

    return [f'contract @("match-hyp", "{corpus}", {rho(label)})(ret, @g, @fr, @ground, @linear) = '
            f'{{ match g {{ {rho(h)} => ret!({{}})  {relaxed(h)} => ret!("unify")  _ => ret!(Nil) }} }}'
            for label, h in zip(proof[1:-1], statement[1:-1])]


def main(source):
    source = Path(source)
    entries = {}
    for line in source.read_text(encoding="utf-8").splitlines():
        if line.startswith("(MkIndexed"):
            _, index, record = parse(iter(re.findall(r"[()]|[^\s()]+", line)))
            entries[int(index)] = (assertion(record), record)
    if sorted(entries) != list(range(len(entries))):
        raise ValueError("indices are not 0, 1, 2, ...")
    name = source.stem
    target = source.with_suffix(".rho")
    target.write_text(
        f"// {target.name}, generated from\n"
        f"// {source.name} by {Path(__file__).name}.\n"
        f"// It publishes the assertion of index I on the public name\n"
        f'// @("{name}", I):\n'
        f'// ("MkAxiom", LABEL, AXIOM) or ("MkTheorem", LABEL, PROOF, THEOREM),\n'
        f'// and on the same line its matchers (see {Path(__file__).name}).\n'
        + " |\n".join(" | ".join([f'@("{name}", {i})!({entries[i][0]})', matcher(name, entries[i][1])]
                                  + two_way_matcher(name, entries[i][1])
                                  + hypothesis_matchers(name, entries[i][1]))
                      for i in range(len(entries)))
        + "\n",
        encoding="utf-8",
    )
    print(f"{target}: {len(entries)} assertions")


if __name__ == "__main__":
    for path in sys.argv[1:]:
        main(path)

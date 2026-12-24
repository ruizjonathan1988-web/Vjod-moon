#!/usr/bin/env python3
"""Bilan lisible d'un `flutter test --file-reporter json:…`.

Écrit une ligne par test en échec (fichier, nom, première cause), les tests les
plus lents, puis le total. Sert à la suite complète de « Verif perso ».
"""
import json
import sys


def lire(chemin):
    suites, tests, erreurs, fins, bloques = {}, {}, {}, {}, {}
    dites = {}
    try:
        lignes = open(chemin, encoding="utf-8", errors="replace").read().splitlines()
    except OSError as e:
        print(f"::error::Bilan impossible : {e}")
        return None
    for ligne in lignes:
        try:
            e = json.loads(ligne)
        except ValueError:
            continue
        if not isinstance(e, dict):
            continue
        genre = e.get("type")
        if genre == "suite":
            suites[e["suite"]["id"]] = e["suite"].get("path") or "?"
        elif genre == "testStart":
            t = e["test"]
            tests[t["id"]] = (t["name"], suites.get(t["suiteID"], "?"), e.get("time", 0))
            bloques[t["id"]] = True
        elif genre == "error":
            erreurs.setdefault(e["testID"], []).append(
                (e.get("error", ""), e.get("stackTrace", ""))
            )
        elif genre == "print" and "EXCEPTION CAUGHT" in e.get("message", ""):
            dites.setdefault(e["testID"], []).append(e["message"])
        elif genre == "testDone":
            fins[e["testID"]] = e
            bloques.pop(e["testID"], None)
    # Un test d'écran écrit sa vraie raison à part et ne laisse ici que « See
    # exception logs above ».
    for ident, messages in dites.items():
        if any("See exception logs above" in erreur for erreur, _ in erreurs.get(ident, [])):
            erreurs[ident] = [(cause(m), "") for m in messages]
    return tests, erreurs, fins, bloques


def cause(message):
    """Le début d'une exception de Flutter, sans son cadre ni ses lignes vides."""
    lignes = [l.rstrip() for l in message.splitlines()]
    return "\n".join(l for l in lignes if l and "EXCEPTION CAUGHT" not in l and set(l) != {"═"})


def court(chemin):
    i = chemin.find("/test/")
    return chemin[i + 1:] if i >= 0 else chemin


def main():
    lu = lire(sys.argv[1])
    if lu is None:
        return 1
    tests, erreurs, fins, bloques = lu
    rates, passes, sautes, durees = [], 0, 0, []
    for ident, fin in fins.items():
        nom, suite, debut = tests.get(ident, ("?", "?", 0))
        if fin.get("hidden") and fin.get("result") == "success":
            continue
        durees.append((fin.get("time", 0) - debut, court(suite), nom))
        if fin.get("skipped"):
            sautes += 1
        elif fin.get("result") == "success":
            passes += 1
        else:
            rates.append((court(suite), nom, erreurs.get(ident, [])))
    for suite, nom, errs in sorted(rates):
        print(f"RATE | {suite} | {nom}")
        for erreur, pile in errs[:2]:
            for ligne in (erreur or "").splitlines()[:14]:
                print(f"     > {ligne[:260]}")
            for ligne in (pile or "").splitlines()[:6]:
                print(f"       {ligne[:200]}")
    for ident in bloques:
        nom, suite, _ = tests[ident]
        print(f"BLOQUE | {court(suite)} | {nom}")
    print("--- les plus lents")
    for duree, suite, nom in sorted(durees, reverse=True)[:12]:
        print(f"LENT {duree / 1000:.1f} s | {suite} | {nom}")
    print(f"BILAN {passes} passés, {len(rates)} ratés, {sautes} sautés, {len(bloques)} sans fin")
    if rates:
        fichiers = sorted({r[0] for r in rates})
        print(f"::error::{len(rates)} tests ratés dans {len(fichiers)} fichiers (détail dans le journal)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

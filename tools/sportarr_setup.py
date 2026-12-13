#!/usr/bin/env python3
"""VJOD 5.32 — configure Sportarr sur la seedbox Ultra.cc en une fois.

Ce que fait le script (sans rien écraser de ce qui existe déjà) :
  1. lit la clé d'API de Sportarr dans son config.xml ;
  2. crée le dossier ~/media/Sport et le déclare comme dossier racine ;
  3. ajoute qBittorrent comme client de téléchargement (catégorie « sportarr ») ;
  4. relie Sportarr à Prowlarr (application de type Sonarr, catégories TV et
     TV/Sport) puis lance la synchronisation des indexeurs ;
  5. prépare l'adresse publique /sportarr pour VJOD (API seulement) ;
  6. vérifie que la recherche de compétitions répond ;
  7. affiche la clé à coller dans VJOD.

Il ne redémarre jamais Jellyfin ni nginx. Lancement :  python3 sportarr_setup.py
Réglages possibles par variables d'environnement : SPORTARR_URL, SPORT_DIR,
QBIT_PORT, PROWLARR_URL.
"""

import getpass
import glob
import json
import os
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET

HOME = os.path.realpath(os.path.expanduser("~"))
SPORTARR = os.environ.get("SPORTARR_URL", "http://127.0.0.1:55346").rstrip("/")
SPORT_DIR = os.environ.get("SPORT_DIR", os.path.join(HOME, "media", "Sport"))
QBIT_PORT = int(os.environ.get("QBIT_PORT", "16941"))
PROWLARR = os.environ.get("PROWLARR_URL", "http://127.0.0.1:16924/prowlarr").rstrip("/")
NGINX_CONF = os.path.join(HOME, ".apps", "nginx", "proxy.d", "sportarr.conf")


def ok(msg):
    print("  OK   " + msg)


def info(msg):
    print("  ..   " + msg)


def warn(msg):
    print("  !!   " + msg)


def call(base, key, method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("X-Api-Key", key)
    req.add_header("Accept", "application/json")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read().decode() or "null"
            return resp.status, json.loads(raw) if raw.strip() else None
    except urllib.error.HTTPError as err:
        raw = err.read().decode(errors="replace")
        try:
            return err.code, json.loads(raw)
        except ValueError:
            return err.code, raw[:300]


def api_key_from(paths, label):
    for path in paths:
        for found in glob.glob(os.path.expanduser(path)):
            try:
                key = ET.parse(found).getroot().findtext("ApiKey")
            except (ET.ParseError, OSError):
                continue
            if key:
                return key.strip(), found
    sys.exit("Clé d'API de %s introuvable (%s)." % (label, ", ".join(paths)))


def env_file_value(path, name):
    try:
        with open(os.path.expanduser(path)) as handle:
            for line in handle:
                if line.startswith(name + "="):
                    return line.split("=", 1)[1].strip().strip('"').strip("'")
    except OSError:
        pass
    return ""


def main():
    print("\n== Sportarr pour VJOD ==\n")

    key, where = api_key_from(
        ["~/.config/sportarr/config.xml", "~/.apps/sportarr/config.xml",
         "~/.config/Sportarr/config.xml"],
        "Sportarr",
    )
    ok("clé de Sportarr lue dans " + where)

    status, data = call(SPORTARR, key, "GET", "/api/system/status")
    if status != 200 or not isinstance(data, dict):
        sys.exit("Sportarr ne répond pas sur %s (code %s). Est-il démarré ?"
                 % (SPORTARR, status))
    ok("Sportarr %s répond" % data.get("version", "?"))

    # 1. Dossier racine
    os.makedirs(SPORT_DIR, exist_ok=True)
    _, roots = call(SPORTARR, key, "GET", "/api/rootfolder")
    roots = roots if isinstance(roots, list) else []
    if any(os.path.realpath(r.get("path", "")) == os.path.realpath(SPORT_DIR)
           for r in roots):
        ok("dossier racine déjà présent : " + SPORT_DIR)
    else:
        status, data = call(SPORTARR, key, "POST", "/api/rootfolder",
                            {"path": SPORT_DIR})
        if status in (200, 201):
            ok("dossier racine ajouté : " + SPORT_DIR)
        else:
            warn("dossier racine refusé (%s) : %s" % (status, data))

    # 2. qBittorrent
    _, clients = call(SPORTARR, key, "GET", "/api/downloadclient")
    clients = clients if isinstance(clients, list) else []
    if any(str(c.get("port")) == str(QBIT_PORT) for c in clients):
        ok("qBittorrent déjà relié")
    else:
        user = env_file_value("~/opt/romarrng/romarr.env", "QBITTORRENT_USER")
        password = env_file_value("~/opt/romarrng/romarr.env",
                                  "QBITTORRENT_PASSWORD")
        if not user:
            user = input("  ?    identifiant qBittorrent [%s] : "
                         % getpass.getuser()).strip() or getpass.getuser()
        if not password:
            password = getpass.getpass("  ?    mot de passe qBittorrent : ")
        body = {
            "name": "qBittorrent", "type": 0, "host": "127.0.0.1",
            "port": QBIT_PORT, "username": user, "password": password,
            "category": "sportarr", "useSsl": False, "enabled": True,
            "priority": 1,
        }
        status, data = call(SPORTARR, key, "POST", "/api/downloadclient", body)
        if status in (200, 201):
            ok("qBittorrent relié (catégorie « sportarr »)")
        else:
            warn("qBittorrent refusé (%s) : %s" % (status, data))

    # 3. Prowlarr
    try:
        pkey, pwhere = api_key_from(
            ["~/.config/prowlarr/config.xml", "~/.config/Prowlarr/config.xml",
             "~/.apps/prowlarr/config.xml", "~/.apps/prowlarr/*/config.xml"],
            "Prowlarr",
        )
    except SystemExit as err:
        warn(str(err) + " Prowlarr sauté.")
        pkey = None
    if pkey:
        ok("clé de Prowlarr lue dans " + pwhere)
        _, apps = call(PROWLARR, pkey, "GET", "/api/v1/applications")
        apps = apps if isinstance(apps, list) else []
        def points_here(app):
            for field in app.get("fields", []):
                if field.get("name") == "baseUrl" and "55346" in str(
                        field.get("value", "")):
                    return True
            return False
        if any(points_here(a) for a in apps):
            ok("Sportarr déjà relié à Prowlarr")
        else:
            _, schema = call(PROWLARR, pkey, "GET",
                             "/api/v1/applications/schema")
            template = next((s for s in schema or []
                             if s.get("implementation") == "Sonarr"), None)
            if not template:
                warn("modèle « Sonarr » introuvable dans Prowlarr : relie "
                     "Sportarr à la main (Settings › Apps).")
            else:
                values = {
                    "prowlarrUrl": PROWLARR,
                    "baseUrl": SPORTARR,
                    "apiKey": key,
                    "syncCategories": [5000, 5040, 5045, 5060],
                    "animeSyncCategories": [],
                }
                for field in template.get("fields", []):
                    if field.get("name") in values:
                        field["value"] = values[field["name"]]
                template.update({"name": "Sportarr", "syncLevel": "fullSync",
                                 "tags": []})
                template.pop("id", None)
                status, data = call(PROWLARR, pkey, "POST",
                                    "/api/v1/applications?forceSave=true",
                                    template)
                if status in (200, 201):
                    ok("Sportarr relié à Prowlarr")
                else:
                    warn("Prowlarr a refusé (%s) : %s" % (status, data))
        call(PROWLARR, pkey, "POST", "/api/v1/command",
             {"name": "ApplicationIndexerSync"})
        info("synchronisation des indexeurs lancée")

    # 4. Adresse publique pour VJOD (l'API exige la clé ; les en-têtes
    # X-Forwarded font traiter chaque visiteur comme distant).
    if os.path.exists(NGINX_CONF):
        ok("adresse /sportarr déjà prête")
        nginx_new = False
    else:
        os.makedirs(os.path.dirname(NGINX_CONF), exist_ok=True)
        port = SPORTARR.rsplit(":", 1)[-1]
        with open(NGINX_CONF, "w") as handle:
            handle.write(
                "location ^~ /sportarr/ {\n"
                "  proxy_pass http://127.0.0.1:%s/;\n"
                "  proxy_set_header Host $host;\n"
                "  proxy_set_header X-Real-IP $remote_addr;\n"
                "  proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;\n"
                "  proxy_set_header X-Forwarded-Proto $scheme;\n"
                "}\n" % port)
        ok("adresse /sportarr préparée (" + NGINX_CONF + ")")
        nginx_new = True

    # 5. Recherche
    status, data = call(SPORTARR, key, "GET", "/api/leagues/search/ligue%201")
    if status == 200 and isinstance(data, list) and data:
        ok("recherche de compétitions : %d résultat(s) pour « ligue 1 »"
           % len(data))
    else:
        warn("la recherche de compétitions ne répond pas encore (%s)" % status)

    print("\n== À faire ensuite ==")
    if nginx_new:
        print("  - Quand personne ne regarde de film : app-nginx restart")
        print("    (coupe quelques secondes toutes les applis web).")
    print("  - Dans Jellyfin, ajoute une bibliothèque « Sport » (type Séries)")
    print("    sur le dossier : " + SPORT_DIR)
    print("  - Dans VJOD : Réglages › Intégrations › Sport, adresse déjà")
    print("    remplie, puis colle cette clé (ne la partage pas) :\n")
    print("    " + key + "\n")


if __name__ == "__main__":
    main()

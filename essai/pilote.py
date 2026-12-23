#!/usr/bin/env python3
# Conduit l'émulateur : lecteur de livres et de BD, puis mise à jour de l'appli.
import base64, io, os, re, subprocess, sys, time
import xml.etree.ElementTree as ET
from PIL import Image

API = int(os.environ['API'])
CODE = os.environ['CODE']
PKG = 'org.moonfin.androidtv'
D = '/data/local/tmp/essai'
HERE = os.path.dirname(os.path.abspath(__file__))
APKS = sys.argv[1]
bad = []


def adb(*args, timeout=120, raw=False):
    try:
        r = subprocess.run(['adb', *args], capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return b'' if raw else ''
    return r.stdout if raw else (r.stdout + r.stderr).decode(errors='replace')


def sh(command, timeout=120):
    return adb('shell', command, timeout=timeout)


def check(ok, what, detail=''):
    print(f"RESULTAT {'ok   ' if ok else 'ECHEC'} API {API} {CODE} · {what} {detail}", flush=True)
    if not ok:
        bad.append(what)
    return ok


def nodes():
    for _ in range(4):
        sh('rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml', timeout=60)
        x = sh('cat /sdcard/ui.xml')
        i = x.find('<?xml')
        if i >= 0:
            try:
                out = []
                for n in ET.fromstring(x[i:].strip()).iter('node'):
                    t = (n.get('text') or '') + ' ' + (n.get('content-desc') or '')
                    b = [int(v) for v in re.findall(r'-?\d+', n.get('bounds') or '')]
                    if len(b) == 4:
                        out.append((t.strip(), b, n.get('package') or ''))
                return out
            except ET.ParseError:
                pass
        time.sleep(1)
    return []


def dismiss(n):
    """Ferme une fenêtre d'erreur du système restée devant l'appli."""
    if not any(re.search(r"isn't responding|keeps stopping|has stopped", t) for t, _, _ in n):
        return False
    for label in (r'^Wait$', r'^Close app$', r'^OK$'):
        for t, b, _ in n:
            if re.search(label, t):
                print('fenêtre du système fermée :', [x[0] for x in n if x[0]][:1])
                tap(b)
                time.sleep(1)
                return True
    return False


def find(pattern, where=None):
    for t, b, p in (nodes() if where is None else where):
        if re.search(pattern, t):
            return t, b, p
    return None


def wait(pattern, seconds):
    end = time.time() + seconds
    while time.time() < end:
        n = nodes()
        hit = find(pattern, n)
        if hit:
            return hit
        dismiss(n)
        time.sleep(1)
    return None


def tap(b):
    sh(f'input tap {(b[0] + b[2]) // 2} {(b[1] + b[3]) // 2}')


def shot(name):
    png = adb('exec-out', 'screencap', '-p', raw=True)
    try:
        im = Image.open(io.BytesIO(png)).convert('RGB')
    except Exception as e:
        print('capture ratée', name, e)
        return None
    im.thumbnail((230, 500))
    buf = io.BytesIO()
    im.save(buf, 'JPEG', quality=45)
    print(f'IMAGE {API}-{CODE}-{name} {base64.b64encode(buf.getvalue()).decode()}', flush=True)
    return im


def start(command):
    sh(f'am force-stop {PKG}')
    sh(f"echo '{command}' > {D}/commande; chmod 644 {D}/commande")
    adb('logcat', '-c')
    sh(f'am start -n {PKG}/{PKG}.MainActivity')


def notes():
    out = []
    for line in adb('logcat', '-d', '-v', 'raw', '-s', 'flutter:I').splitlines():
        i = line.find('ESSAI ')
        if i >= 0:
            out.append(line[i + 6:])
    return out


def wait_note(text, seconds):
    end = time.time() + seconds
    while time.time() < end:
        n = notes()
        if any(text in x for x in n):
            return n
        time.sleep(1)
    return notes()


def version():
    m = re.search(r'versionCode=(\d+)', sh(f'dumpsys package {PKG}'))
    return int(m.group(1)) if m else 0


def size():
    w, h = re.findall(r'(\d+)x(\d+)', sh('wm size'))[-1]
    return int(w), int(h)


def crashed():
    log = adb('logcat', '-d', '-b', 'crash')
    return PKG in log and ('FATAL' in log or 'signal' in log)


def install(apk):
    r = adb('install', '-r', '-t', '-d', apk, timeout=400)
    return 'Success' in r or print(r)


def book():
    w, h = size()
    start('lire livre.epub')
    ok = check(wait('Chapitre numero 1', 90) is not None, 'livre : le chapitre 1 s’affiche')
    time.sleep(2)
    n = nodes()
    shot('livre')
    if not ok:
        print('\n'.join(notes()[-20:]))
        print([x[0] for x in n if x[0]][:40])
        return
    check(find('Image du livre', n) is not None, 'livre : l’image est là')
    check(find('Cadre du livre', n) is not None, 'livre : la mise en forme est là')
    still = find('Animation du livre au repos', n) is not None
    print('script du livre :', 'coupé' if still else 'lancé')
    if CODE == 'apres':
        check(still, 'livre : le livre ne lance rien')
    top = find(r'^Paragraphe 1 ', n)
    # Le bord droit avance d'un écran.
    sh(f'input tap {int(w * .92)} {h // 2}')
    time.sleep(2)
    n2 = nodes()
    top2 = find(r'^Paragraphe 1 ', n2)
    moved = top is not None and (top2 is None or top2[1][1] < top[1][1] - 50)
    check(moved, 'livre : toucher à droite avance d’un écran')
    shot('livre-avance')
    # Jusqu'au chapitre suivant, puis retour à la fin du précédent.
    one, two = r'\b1\s*/\s*2\b', r'\b2\s*/\s*2\b'
    for i in range(30):
        if find(two):
            break
        sh(f'input tap {int(w * .92)} {h // 2}')
        time.sleep(1.5)
    check(find(two) is not None, 'livre : le chapitre suivant arrive tout seul', f'({i} touches)')
    time.sleep(1)
    shot('livre-chapitre2')
    for i in range(12):
        if find(one):
            break
        sh(f'input tap {int(w * .08)} {h // 2}')
        time.sleep(1.5)
    check(find(one) is not None, 'livre : toucher à gauche revient au chapitre 1', f'({i} touches)')
    back = wait('Fin du chapitre 1', 15)
    shot('livre-retour')
    check(back is not None, 'livre : le retour se fait à la fin du chapitre')
    before = adb('exec-out', 'screencap', '-p', raw=True)
    sh(f'input tap {w // 2} {h // 2}')
    time.sleep(2)
    after = adb('exec-out', 'screencap', '-p', raw=True)
    check(before != after, 'livre : toucher au milieu montre ou cache les boutons')
    check(not crashed(), 'livre : pas de plantage')


def comic(file):
    w, h = size()
    start(f'lire {file}')
    hit = wait(r'\b1\s*(/|sur|of)\s*6\b', 60)
    n = nodes()
    im = shot('bd-' + file.replace('.', '-'))
    if not check(hit is not None, f'BD {file} : 6 pages'):
        print('\n'.join(notes()[-20:]))
        print([x[0] for x in n if x[0]][:40])
    if im is not None:
        # La page 1 est bleue (#1b4f9c).
        r, g, b = im.getpixel((im.width // 2, im.height // 3))
        check(abs(r - 0x1b) < 40 and abs(g - 0x4f) < 40 and abs(b - 0x9c) < 40, f'BD {file} : la page 1 est à l’écran', f'({r},{g},{b})')
    sh(f'input swipe {int(w * .85)} {h // 2} {int(w * .15)} {h // 2} 200')
    check(wait(r'\b2\s*(/|sur|of)\s*6\b', 15) is not None, f'BD {file} : page suivante')
    check(not crashed(), f'BD {file} : pas de plantage')


def archives():
    # Une par une : si l'une fait planter l'appli, les autres sont vues quand même.
    for f, pages in [('bd_simple.cbr', 6), ('bd_rar4.cbr', 6), ('bd_solide.cbr', 6), ('bd_brute.cbr', 6), ('bd.cbr', 6), ('bd_droits.cbr', 3)]:
        start(f'archive {f}')
        n = wait_note(f'fini archive {f}', 25)
        line = next((x for x in n if x.startswith(f'archive {f} ')), '')
        print('  ', line or ('plantage' if crashed() else 'pas de réponse'))
        good = f'archive {f} true' in line and line.count('=') == pages and 'illisible' not in line
        check(good and line.count('pages/') == pages, f'archive {f} : {pages} pages lisibles')
        if f == 'bd.cbr':
            check('été/page 01.jpg' in line and '日本.jpg' in line, 'archive : noms avec accents et japonais')
        check(not crashed(), f'archive {f} : aucun plantage')


def network():
    start('reseau')
    n = wait_note('fini reseau', 200)
    for x in n:
        if x.startswith('reseau '):
            print('  ', x)
    for site in ['api.github.com', 'github.com', 'buildbot.libretro.com', 'www.ppsspp.org', 'dolphin-emu.org']:
        got = [x for x in n if f' {site} : ' in x]
        check(len(got) == 2 and all('code' in x for x in got), f'réseau : {site} répond avec et sans l’option')


BUTTON = r'^(?i:update|install|mettre à jour|installer)$'
CANCEL = r'^(?i:cancel|annuler)$'


def installer_dialog(seconds):
    end = time.time() + seconds
    while time.time() < end:
        n = [x for x in nodes() if 'packageinstaller' in x[2]]
        hit = find(BUTTON, n)
        if hit:
            return n
        time.sleep(1)
    return None


def update():
    check(version() == 101, 'mise à jour : version de départ 101', f'({version()})')
    if API >= 26:
        print(sh(f'appops set {PKG} REQUEST_INSTALL_PACKAGES allow'))
    else:
        sh('settings put secure install_non_market_apps 1')
    # Refuser d'abord : l'appli reste ouverte et ne change pas.
    start('maj v102.apk')
    n = installer_dialog(90)
    shot('maj-question')
    if check(n is not None, 'mise à jour : Android demande la confirmation'):
        no = find(CANCEL, n)
        if no:
            tap(no[1])
            time.sleep(3)
            check(version() == 101 and PKG in sh('dumpsys activity activities | grep -i resumed'), 'mise à jour : refuser laisse VJOD ouvert')
            check(not crashed(), 'mise à jour : refuser ne fait rien planter')
    # Puis accepter.
    start('maj v102.apk')
    n = installer_dialog(90)
    if n:
        tap(find(BUTTON, n)[1])
    end = time.time() + 180
    while time.time() < end and version() != 102:
        time.sleep(2)
    if not check(version() == 102, 'mise à jour : la version 102 est installée', f'({version()})'):
        shot('maj-echec')
        print('\n'.join(notes()[-20:]))
        print([x for x in nodes() if x[0]][:30])
    # Une seconde fois, par la version qui vient d'arriver.
    time.sleep(5)
    start('maj v103.apk')
    n = installer_dialog(90)
    print('seconde mise à jour :', 'Android demande' if n else 'sans question')
    if n:
        tap(find(BUTTON, n)[1])
    end = time.time() + 180
    while time.time() < end and version() != 103:
        time.sleep(2)
    if not check(version() == 103, 'mise à jour : puis la version 103', f'({version()})'):
        shot('maj2-echec')
        print('\n'.join(notes()[-20:]))
        print([x for x in nodes() if x[0]][:30])
    start('archive bd_rar4.cbr')
    n = wait_note('fini archive', 60)
    check(any('fini archive' in x for x in n), 'mise à jour : l’appli mise à jour démarre')


def main():
    for f in sorted(os.listdir(HERE)):
        if f.endswith(('.cbr', '.cbz', '.epub')):
            adb('push', os.path.join(HERE, f), f'{D}/{f}')
    for v in (102, 103):
        adb('push', os.path.join(APKS, f'v{v}.apk'), f'{D}/v{v}.apk', timeout=300)
    sh(f'chmod 755 {D}; chmod 644 {D}/*')
    print(sh(f'ls -l {D}'))
    print(sh('dumpsys package com.android.webview | grep versionName') or sh('dumpsys webviewupdate | head -5'))
    if not check(bool(install(os.path.join(APKS, 'v101.apk'))), 'installation de départ'):
        return
    for step in (book, archives, lambda: comic('bd.cbr'), lambda: comic('bd_simple.cbr'), lambda: comic('bd_rar4.cbr'), lambda: comic('bd.cbz'), network, update):
        try:
            step()
        except Exception as e:
            check(False, f'étape interrompue : {type(e).__name__} {e}')


sh(f'mkdir -p {D}')
main()
print(f'BILAN API {API} {CODE} :', 'tout est bon' if not bad else f'{len(bad)} échec(s) : ' + ' | '.join(bad))
sys.exit(1 if bad else 0)

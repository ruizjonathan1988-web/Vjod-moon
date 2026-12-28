// Faux serveur pour les essais sur appareil simulé (.github/workflows/essais-appareils.yml).
// Titres, images et comptes inventés : rien ne vient d'un vrai serveur. Il
// répond comme un petit Jellyfin avec Seerr et des jeux, et, pour l'essai,
// prend les photos de l'écran et envoie les touches de la télécommande
// (adresses /__essai/…).
const http = require('http'), fs = require('fs'), path = require('path');
const { execFile } = require('child_process');
const W = process.env.ESSAI_WEB || path.join(__dirname, 'sans-version-web'), I = path.join(__dirname, 'images') + '/', A = path.join(__dirname, 'affiches') + '/', T = JSON.parse(fs.readFileSync(path.join(__dirname, 'titres.json')));
const U = '11111111111111111111111111111111', SV = '22222222222222222222222222222222';
const hx = s => Buffer.from(s.padEnd(16, '_')).toString('hex').slice(0, 32);
const un = h => Buffer.from(h.split('-').join(''), 'hex').toString().split('_')[0];
const tk = m => Math.round(m * 6e8);
const ud = o => ({ PlaybackPositionTicks: 0, PlayCount: 0, IsFavorite: false, Played: false, Key: 'k', ItemId: '', ...(o || {}) });
const P = { elyria4: 62, feu3: 40, phare: 24 };
const prog = (k, d) => ud({ PlaybackPositionTicks: tk(d * P[k] / 100), PlayedPercentage: P[k] });
const base = (id, x) => ({ Id: hx(id), ServerId: SV, ImageTags: { Primary: 'a' }, BackdropImageTags: ['b'], PrimaryImageAspectRatio: 0.667, LocationType: 'FileSystem', MediaType: 'Unknown', ...x });
const ms = (id, d) => [{ Id: hx(id), Name: '2160p', Container: 'mkv', Path: '/f.mkv', Protocol: 'File', Type: 'Default', Size: 9e9, Bitrate: 12e6, RunTimeTicks: tk(d), SupportsDirectPlay: true, SupportsDirectStream: true, SupportsTranscoding: true, DefaultAudioStreamIndex: 1, MediaStreams: [
  { Type: 'Video', Codec: 'hevc', Width: 3840, Height: 2160, Index: 0, DisplayTitle: '4K HEVC', VideoRange: 'SDR', IsDefault: true },
  { Type: 'Audio', Codec: 'eac3', Language: 'fre', Index: 1, DisplayTitle: 'Français', Channels: 6, IsDefault: true },
  { Type: 'Audio', Codec: 'eac3', Language: 'eng', Index: 2, DisplayTitle: 'Anglais', Channels: 6 }] }];
const ti = id => {
  const t = T[id], f = t.t === 'film', n = Object.keys(T).indexOf(id) % 9 + 1;
  const o = { Name: t.n, SortName: t.n, Type: f ? 'Movie' : 'Series', IsFolder: !f, MediaType: f ? 'Video' : 'Unknown', ProductionYear: t.y, PremiereDate: t.y + '-05-12T00:00:00Z', DateCreated: '2026-12-0' + n + 'T00:00:00Z', Genres: [t.g], GenreItems: [{ Name: t.g, Id: hx('g' + t.g.slice(0, 5)) }], Overview: t.syn, CommunityRating: Number(t.r.split(',').join('.')), CriticRating: 94, RunTimeTicks: tk(t.d),
    People: ['A. Morel', 'S. Kante', 'J. Vidal'].map((p, i) => ({ Name: p, Id: hx('p' + i), Role: ['Odile', 'Le capitaine', 'Rémi'][i], Type: 'Actor' })), Studios: [], Taglines: [], RemoteTrailers: [{ Url: 'https://example.com/x', Name: 'BA' }], ProviderIds: { Tmdb: String(1000 + Object.keys(T).indexOf(id)) }, UserData: P[id] ? prog(id, t.d) : f ? ud() : ud({ UnplayedItemCount: 5 }) };
  if (f) { o.MediaSources = ms(id, t.d); if (id === 'phare') { o.MediaSources[0].Name = '4K · FR / EN'; o.MediaSources.push({ ...ms(id, t.d)[0], Id: hx('pharehd'), Name: '1080p · FR' }); } o.MediaStreams = o.MediaSources[0].MediaStreams; } else { o.Status = 'Continuing'; o.ChildCount = t.se; o.RecursiveItemCount = 8; }
  return base(id, o);
};
const ep = (id, e) => {
  const t = T[id], k = id + e;
  return base(k, { Name: 'Épisode ' + e, Type: 'Episode', MediaType: 'Video', IndexNumber: e, ParentIndexNumber: t.se, SeriesId: hx(id), SeriesName: t.n, SeasonId: hx(id + 's'), SeasonName: 'Saison ' + t.se, SeriesPrimaryImageTag: 'a', ParentBackdropItemId: hx(id), ParentBackdropImageTags: ['b'], ParentThumbItemId: hx(id), ParentThumbImageTag: 't', PrimaryImageAspectRatio: 1.78, Overview: t.syn, RunTimeTicks: tk(t.d), MediaSources: ms(k, t.d), MediaStreams: ms(k, t.d)[0].MediaStreams, CommunityRating: 8, ProviderIds: { Tmdb: String(1000 + Object.keys(T).indexOf(id)) }, PremiereDate: t.y + '-05-12T00:00:00Z', UserData: P[k] ? prog(k, t.d) : ud({ Played: e < 4 }) });
};
const sea = id => base(id + 's', { Name: 'Saison ' + T[id].se, Type: 'Season', IsFolder: true, IndexNumber: T[id].se, SeriesId: hx(id), SeriesName: T[id].n, UserData: ud({ UnplayedItemCount: 5 }) });
const view = (k, n, c) => base(k, { Name: n, Type: 'CollectionFolder', CollectionType: c, IsFolder: true, PrimaryImageAspectRatio: 1.78, UserData: ud(), ImageTags: {} });
const V = [view('vfilms', 'Films', 'movies'), view('vseries', 'Séries', 'tvshows')];
const own = k => Object.keys(T).filter(i => T[i].s === 'srv' && (!k || T[i].t === k));
const q = l => ({ Items: l, TotalRecordCount: l.length, StartIndex: 0 });
const user = { Name: 'Alex', ServerId: SV, Id: U, HasPassword: false, HasConfiguredPassword: false, EnableAutoLogin: false, LastLoginDate: '2026-12-24T00:00:00Z',
  Configuration: { PlayDefaultAudioTrack: true, SubtitleLanguagePreference: '', DisplayMissingEpisodes: false, GroupedFolders: [], SubtitleMode: 'Default', OrderedViews: [], LatestItemsExcludes: [], MyMediaExcludes: [], HidePlayedInLatest: true, RememberAudioSelections: true, RememberSubtitleSelections: true, EnableNextEpisodeAutoPlay: true },
  Policy: { IsAdministrator: false, IsHidden: false, IsDisabled: false, EnableMediaPlayback: true, EnableAllFolders: true, EnableAllDevices: true, EnableAllChannels: true, EnableLiveTvAccess: false, EnableContentDownloading: true, EnableUserPreferenceAccess: true, SyncPlayAccess: 'CreateAndJoinGroups', AuthenticationProviderId: 'a', PasswordResetProviderId: 'b' } };
const info = { LocalAddress: 'http://localhost:8200', ServerName: 'Maison', Version: '10.11.5', ProductName: 'Jellyfin Server', OperatingSystem: '', Id: SV, StartupWizardCompleted: true };
const split = r => { const m = r.match(/^([a-z]+?)(\d+)$/); if (m && T[m[1]]) return [m[1], Number(m[2])]; if (r.endsWith('s') && T[r.slice(0, -1)]) return [r.slice(0, -1), 's']; return null; };
const find = h => { const r = un(h); if (T[r]) return ti(r); const s = split(r); if (s) return s[1] === 's' ? sea(s[0]) : ep(s[0], s[1]); return V.find(v => un(v.Id) === r) || null; };
const MT = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png', '.webp': 'image/webp', '.jpg': 'image/jpeg', '.css': 'text/css', '.svg': 'image/svg+xml' };
const seen = new Set();
const SORTIE = process.env.ESSAI_SORTIE || path.join(__dirname, 'sortie'), JOURNAL = path.join(SORTIE, 'demandes.log');
// Un vrai catalogue est long : avec ESSAI_LONG, chaque page de Films et Séries
// apporte vingt titres de plus (les mêmes affiches, d'autres numéros).
const LONG = !!process.env.ESSAI_LONG;
const longue = (all, demande, n, di) => {
  const quoi = demande.replace(/page=\d+/, '');
  let h = 0; for (const c of quoi) h = (h * 31 + c.charCodeAt(0)) % 9973;
  return { page: n, totalPages: 50, totalResults: 1000, results: Array.from({ length: 20 }, (_, k) => {
    const d = di(all[(h + k + n) % all.length]), r = h * 1000 + (n - 1) * 20 + k + 1;
    return { ...d, id: d.id + 100000 * r, title: d.title + ' ' + r, name: d.name + ' ' + r };
  }) };
};
fs.mkdirSync(SORTIE, { recursive: true });
const adb = (args, fin) => execFile('adb', args, { encoding: 'buffer', maxBuffer: 64e6, timeout: 60000 }, fin);

// Ce que l'essai demande à la machine : une photo, une touche, une taille
// d'écran (plier et déplier), ou de garder son rapport.
const essai = (quoi, g, req, j) => {
  const fini = (e, d) => { if (e) { console.error(quoi, String(e.message).slice(0, 300)); return j({ erreur: quoi }, 500); } return j({ ok: true, ...(d || {}) }); };
  if (quoi === 'photo') {
    const nom = g('nom').replace(/[^a-z0-9-]/g, '');
    return adb(['exec-out', 'screencap', '-p'], (e, png) => e ? fini(e) : fs.writeFile(path.join(SORTIE, nom + '.png'), png, fini));
  }
  if (quoi === 'touche') return adb(['shell', 'input', 'keyevent', String(Number(g('code')))], e => fini(e));
  if (quoi === 'forme') return adb(['shell', 'wm size ' + Number(g('largeur')) + 'x' + Number(g('hauteur')) + ' && wm density 320'], e => fini(e));
  if (quoi === 'rapport') { let b = ''; req.on('data', x => { b += x; }); return req.on('end', () => fs.writeFile(path.join(SORTIE, 'rapport.txt'), b, fini)); }
  if (quoi === 'mesures') { let b = ''; req.on('data', x => { b += x; }); return req.on('end', () => fs.writeFile(path.join(SORTIE, 'mesures.json'), b, fini)); }
  return j({}, 404);
};

http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x'), p = decodeURIComponent(u.pathname);
  const g = k => { for (const [a, b] of u.searchParams) if (a.toLowerCase() === k) return b; return ''; };
  const h = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' };
  if (req.method === 'OPTIONS') { res.writeHead(204, h); return res.end(); }
  const j = (o, c) => { res.writeHead(c || 200, { ...h, 'content-type': 'application/json' }); res.end(JSON.stringify(o)); };
  const none = () => { res.writeHead(404, h); res.end(); };
  const file = f => fs.readFile(f, (e, d) => { if (e) return none(); res.writeHead(200, { ...h, 'content-type': MT[path.extname(f)] || 'application/octet-stream' }); res.end(d); });
  if (p.startsWith('/t/p/')) { const f = path.basename(p); return file(f.startsWith('b-') ? I + f.slice(2, -5) + '-w.webp' : A + f); }
  if (p.startsWith('/__essai/')) return essai(p.slice(9), g, req, j);
  let m;
  if (p === '/config.json') return j({ schemaVersion: 1, defaultServerUrl: 'http://localhost:8200', discoveryProxyUrl: null, enableWebRtcScan: false, brandingName: 'VJOD', pluginMode: false, forcedServerUrl: null });
  if (p === '/') return file(W + '/index.html');
  if (fs.existsSync(W + p) && fs.statSync(W + p).isFile()) return file(W + p);
  m = p.match(/^\/Items\/([^/]+)\/Images\/([A-Za-z]+)/);
  if (m) { const r = un(m[1]), s = split(r), id = T[r] ? r : s && s[0]; if (!id) return none(); return m[2] === 'Primary' && !(s && s[1] !== 's') ? file(A + id + '.jpg') : m[2] === 'Logo' ? none() : file(I + id + '-w.webp'); }
  if (p === '/System/Info/Public' || p === '/System/Info') return j(info);
  { const GA = [['superpop','Super Cosmo','snes'],['gecko','Gecko Rush','snes'],['toit','Toits de nuit','snes'],['galaxie','Galaxie 9','snes'],['chateau','Château perdu','megadrive'],['sardine','Capitaine Sardine','gba']];
    // Une vraie collection est longue : 30 jeux par console, sur six consoles.
    const SY = [['snes', 'Super Nintendo'], ['megadrive', 'Mega Drive'], ['gba', 'Game Boy Advance'], ...(LONG ? [['nes', 'NES'], ['psx', 'PlayStation'], ['n64', 'Nintendo 64']] : [])];
    if (LONG) { const base = GA.splice(0); for (const [i] of SY) for (let k = 1; k <= 30; k++) { const b = base[k % base.length]; GA.push([b[0] + '-' + i + k, b[1] + ' ' + k, i]); } }
    if (p === '/Moonfin/Games/Libraries') return j([{ id: 'jeux', name: 'Jeux' }]);
    if (p === '/Moonfin/Games/jeux/Systems') return j(SY.map(([i, n]) => ({ id: i, name: n, core: i, gameCount: GA.filter(x => x[2] === i).length })));
    if (p === '/Moonfin/Games/jeux/Games') return j(GA.filter(x => !g('system') || x[2] === g('system')).map(x => ({ id: x[0], title: x[1], system: x[2], fileName: x[1] + '.zip', sizeBytes: 1e6 })));
    const t = p.match(/^\/Moonfin\/Games\/jeux\/Thumb\/([a-z]+)/); if (t) { const a = A + t[1] + '.jpg', b = I + t[1] + '-w.webp'; return file(fs.existsSync(a) ? a : b); } }
  if (p.startsWith('/Moonfin/') || p.startsWith('/Moonfin')) {
    fs.appendFileSync(JOURNAL, req.method + ' ' + req.url + '\n');
    if (p === '/Moonfin/Ping') return j({ installed: true, version: '2.7.0', settingsSyncEnabled: false, seerrEnabled: true, seerrUrl: 'http://seerr', jellyseerrEnabled: true, mdblistAvailable: false, tmdbAvailable: false });
    if (p === '/Moonfin/Seerr/Config') return j({ enabled: true, url: 'http://seerr', displayName: 'Seerr', variant: 'jellyseerr' });
    if (p === '/Moonfin/Seerr/Status') return j({ enabled: true, authenticated: true, url: 'http://seerr', jellyseerrUserId: 1, displayName: 'Alex', avatar: '', permissions: 1056 });
    if (p === '/Moonfin/Seerr/Validate') return j({ valid: true });
    const sp = p.replace('/Moonfin/Seerr/Api/', '');
    const kind = sp.includes('tv') ? 'serie' : 'film', all = Object.keys(T).filter(i => T[i].t === kind);
    const order = { srv: 0, iptv: 1, dem: 2, dl: 2, ask: 3 };
    const di = i => ({ id: 1000 + Object.keys(T).indexOf(i), mediaType: kind === 'film' ? 'movie' : 'tv', title: T[i].n, name: T[i].n, originalTitle: T[i].n, originalName: T[i].n, posterPath: '/' + i + '.jpg', backdropPath: '/b-' + i + '.webp', overview: T[i].syn, releaseDate: T[i].y + '-05-12', firstAirDate: T[i].y + '-05-12', voteAverage: Number(T[i].r.split(',').join('.')), genreIds: [], adult: false, mediaInfo: T[i].s === 'srv' ? { id: 1, status: 5, jellyfinMediaId: hx(i), requests: [] } : T[i].s === 'dem' ? { id: 2, status: 2, requests: [] } : T[i].s === 'dl' ? { id: 3, status: 3, requests: [] } : undefined });
    const mv = i => ({ ...di(i), posterPath: '/' + i + '.jpg', runtime: T[i].d, genres: [{ id: 1, name: T[i].g }], releaseDate: T[i].y + '-05-12', firstAirDate: T[i].y + '-05-12' });
    if (sp === 'request') { const R = [['ete', 3, 40], ['lune', 3, 0], ['maree', 2, 0], ['bois', 5, 0]]; const l = R.map(([i, st, pc], n) => ({ id: n + 1, status: 2, type: T[i].t === 'film' ? 'movie' : 'tv', createdAt: '2026-12-24T0' + (9 - n) + ':00:00Z', updatedAt: '2026-12-24T09:00:00Z', is4k: false, requestedBy: { id: 1, displayName: 'Alex' }, media: { id: n + 1, mediaType: T[i].t === 'film' ? 'movie' : 'tv', tmdbId: 1000 + Object.keys(T).indexOf(i), status: st, downloadStatus: pc ? [{ size: 100, sizeLeft: 100 - pc, status: 'downloading', timeLeft: '00:04:00', title: T[i].n, externalId: 1, mediaType: 'movie', estimatedCompletionTime: '2026-12-24T14:40:00Z', downloadId: 'x' }] : [] } })); return j({ pageInfo: { pages: 1, pageSize: 50, results: l.length, page: 1 }, results: l }); }
    { const md = sp.match(/^(movie|tv)\/(\d+)$/); if (md) { const i = Object.keys(T)[md[2] % 100000 - 1000]; if (i) return j(mv(i)); } }
    if (sp === 'status') return j({ version: '2.5.0', commitTag: 'x', updateAvailable: false, commitsBehind: 0 });
    if (sp === 'auth/me' || sp.startsWith('user/')) return j({ id: 1, email: 'a@b.c', displayName: 'Alex', username: 'Alex', jellyfinUsername: 'Alex', permissions: 1056, requestCount: 1 });
    if (sp === 'search/keyword') { let k = 0; for (const c of g('query')) k += c.charCodeAt(0); return j({ page: 1, totalPages: 1, totalResults: 1, results: [{ id: k, name: g('query') }] }); }
    if (sp.startsWith('discover/') && !sp.includes('slider')) { if (LONG) return j(longue(all, u.search, Number(g('page')) || 1, di)); const l = g('page') > 1 && u.search.length < 46 ? [] : all.sort((a, b) => order[T[a].s] - order[T[b].s]).map(di); { let hh = 0; for (const c of u.search) hh = (hh * 31 + c.charCodeAt(0)) >>> 0; if (u.search.length > 45) l.push(...l.splice(0, hh % l.length)); } return j({ page: 1, totalPages: 1, totalResults: l.length, results: l }); }
    if (LONG && sp.endsWith('/recommendations')) return j(longue(all, sp, Number(g('page')) || 1, di));
    return j({}, 404);
  }
  // Le direct : des chaînes et des émissions inventées.
  if (p.startsWith('/tv/api/')) {
    const an = Math.floor(Date.now() / 1000), im = i => 'http://localhost:8200/Items/' + hx(i) + '/Images/Backdrop';
    const pr = (t, i, d, f) => ({ t, i: i && im(i), s: an + d * 60, e: an + f * 60 });
    const CH = [[6, 'Six Étoiles', 'Le Grand Quiz', 'plateau', -45, 32, 'Le film du mercredi', 'nuit'], [61, 'Canal Virage', 'Rallye des Pins', 'rallye', -50, 21, 'Tous sur la glace', 'lune'], [12, 'Terre Vive', 'Le peuple de la savane', 'savane', -60, 14, 'Les géants du delta', 'maree'], [15, 'Info Plein Jour', 'Le journal de 21 h 30', 'journal', -8, 22, 'La météo', 'orbite'], [18, 'Petit Dino', 'Dino Cueillette', 'bois', -20, 9, 'Bonne nuit Dino', 'comete'], [21, 'Chaîne sans image', 'Une émission sans image', '', -20, 40, 'La suite', '']]
      .map(([num, name, t, i, d, f, t2, i2]) => ({ id: 'c' + num, num, name, theme: 'generales', q: 'HD', arc: 3, now: pr(t, i, d, f), next: pr(t2, i2, f, f + 90) }));
    if (p === '/tv/api/cats') return j({ cats: [{ id: 'theme:generales', label: 'Générales', kind: 'theme', n: 6 }, { id: 'theme:sport', label: 'Sport', kind: 'theme', n: 6 }] });
    if (p === '/tv/api/chans') return j({ chans: CH });
    const re = ['voisins', 'phare', 'etage', 'cendres'].map((i, n) => ({ id: 'r' + n, kind: 'replay', chan: 'six', show: T[i].n, title: T[i].n, aired: an - 86400 * (n + 1), dur: 3000, desc: T[i].syn, img: im(i), genre: 'Divertissement' }));
    if (p === '/tv/api/replay/home') return j({ mine: [], mine_new: 0, chans: [], featured: re, suggest: [] });
    if (p === '/tv/api/replay/page') return j({ hero: re.slice(0, 2), selection: re, categories: ['Divertissement'], rows: [], chans: [] });
    if (!seen.has(p)) { seen.add(p); fs.appendFileSync(JOURNAL, req.method + ' ' + req.url + '\n'); }
    return j({}, 404);
  }
  if (p === '/System/Ping') return j('Jellyfin Server');
  if (p === '/Users/Public') return j([user]);
  if (p === '/Users/AuthenticateByName') return j({ User: user, SessionInfo: { Id: 's1', UserId: U, DeviceId: 'd', Client: 'VJOD' }, AccessToken: 'maquette', ServerId: SV });
  if (p === '/Users/Me' || p === '/Users/' + U) return j(user);
  if (p === '/QuickConnect/Enabled') return j(false);
  if (p === '/Branding/Configuration') return j({ LoginDisclaimer: '', CustomCss: '', SplashscreenEnabled: false });
  if (p.endsWith('Views')) return j(q(V));
  if (p.endsWith('/Resume')) return j(q([ep('elyria', 4), ep('feu', 3), ti('phare')]));
  if (p.endsWith('/NextUp')) return j(q([ep('etage', 4)]));
  if (p.endsWith('/Latest')) return j(own(un(g('parentid')) === 'vseries' ? 'serie' : 'film').map(ti));
  m = p.match(/^\/Shows\/([^/]+)\/(Seasons|Episodes)/);
  if (m) { const id = un(m[1]); return j(q(m[2] === 'Seasons' ? [sea(id)] : [1, 2, 3, 4, 5, 6, 7, 8].map(e => ep(id, e)))); }
  if (p.endsWith('/Similar')) return j(q(own().map(ti)));
  if (p.endsWith('/LocalTrailers') || p.endsWith('/SpecialFeatures')) return j([]);
  if (p.endsWith('/Intros') || p.endsWith('/AdditionalParts') || p.endsWith('/ThemeMedia')) return j(q([]));
  if (p.startsWith('/DisplayPreferences')) return j({ Id: 'x', SortBy: 'SortName', CustomPrefs: {}, SortOrder: 'Ascending', Client: 'c' });
  if (p === '/Genres') return j(q([...new Set(Object.keys(T).map(i => T[i].g))].map(n => base('g' + n.slice(0, 5), { Name: n, Type: 'Genre', ImageTags: {}, BackdropImageTags: [] }))));
  if (p === '/Items' || p === '/Users/' + U + '/Items') {
    const ids = g('ids'); if (ids) return j(q(ids.split(',').map(find).filter(Boolean)));
    const a = un(g('parentid')), t = g('includeitemtypes'), fl = g('filters');
    if (T[a]) return j(q([sea(a)]));
    let l = own(a === 'vseries' || t === 'Series' ? 'serie' : a === 'vfilms' || t === 'Movie' ? 'film' : '');
    const lib = a === 'vfilms'; if (lib) l = Object.keys(T);
    if (t && !t.includes('Movie') && !t.includes('Series')) l = [];
    if (fl.includes('IsFavorite') || g('isfavorite') === 'true') l = l.filter(i => ['cendres', 'elyria', 'feu'].includes(i));
    if (fl.includes('IsResumable')) l = [];
    { const gi = g('genreids'); if (gi) { const y = Object.keys(T).filter(i => hx('g' + T[i].g.slice(0, 5)) === gi.split('-').join('')); if (y.length) l = y; } }
    l = l.map(i => lib ? { ...ti(i), Type: 'Movie', IsFolder: false, MediaType: 'Video', UserData: ud() } : ti(i)).sort((x, y) => x.Name.localeCompare(y.Name));
    const s = Number(g('startindex')) || 0, n = Number(g('limit')) || 100;
    return j({ Items: l.slice(s, s + n), TotalRecordCount: l.length, StartIndex: s });
  }
  m = p.match(/^(?:\/Users\/[^/]+)?\/Items\/([^/]+)$/);
  if (m) { const i = find(m[1]); return i ? j(i) : j({}, 404); }
  if (p.startsWith('/MediaSegments')) return j(q([]));
  if (p.startsWith('/Sessions') || p.startsWith('/LiveTv') || p.startsWith('/SyncPlay') || p.startsWith('/Persons') || p.startsWith('/Studios')) return req.method === 'POST' ? j({}) : j(p === '/Sessions' || p.startsWith('/SyncPlay') ? [] : q([]));
  if (!seen.has(p)) { seen.add(p); fs.appendFileSync(JOURNAL, req.method + ' ' + req.url + '\n'); }
  j({}, 404);
}).listen(8200, () => console.log('Faux serveur prêt'));

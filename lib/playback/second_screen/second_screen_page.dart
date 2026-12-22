/// La page du 2e écran envoyée aux téléphones par la télé. Une seule page,
/// sans fichier externe ; seules les photos viennent d'Internet.
///
/// Elle reçoit par WebSocket {"s": ce qui joue, "t": où en est la lecture}
/// (voir second_screen_state.dart). Tout le texte passe par textContent :
/// rien de ce qui vient d'un guide ou d'un titre n'est lu comme du HTML.
const String secondScreenPageHtml = r'''<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="no-referrer">
<meta name="theme-color" content="#0b0b0d">
<title>VJOD, 2e écran</title>
<style>
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
[hidden]{display:none!important}
html,body{margin:0;background:#0b0b0d;color:#edebe6;font-family:system-ui,sans-serif;line-height:1.4}
body{padding:env(safe-area-inset-top) 0 calc(32px + env(safe-area-inset-bottom))}
main{max-width:720px;margin:0 auto;padding:16px}
#net{background:#3a2a10;color:#f2a93b;text-align:center;padding:8px 16px;font-size:14px}
#top{display:flex;gap:14px;align-items:flex-start}
#img{width:96px;border-radius:10px;background:#1b1b20;flex:none}
#top.wide{display:block}
#top.wide #img{width:100%;margin-bottom:12px;aspect-ratio:16/9;object-fit:cover}
h1{font-size:23px;line-height:1.15;margin:0 0 4px;font-weight:800;overflow-wrap:anywhere}
#sub{color:#a9a7a2;font-size:15px}
#bar{margin-top:14px}
#track{height:4px;border-radius:2px;background:#2a2a30;overflow:hidden}
#fill{height:100%;width:0;background:#f2a93b}
#times{display:flex;justify-content:space-between;color:#a9a7a2;font-size:13px;margin-top:5px;font-variant-numeric:tabular-nums}
#text{color:#c9c7c2;font-size:15px;margin:16px 0 0;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden}
#text.open{display:block}
h2{font-size:17px;margin:26px 0 12px;font-weight:800}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(98px,1fr));gap:16px 12px;align-items:start}
.p{background:none;border:0;padding:0;color:inherit;font:inherit;text-align:left;min-width:0}
.ph{width:100%;aspect-ratio:2/3;border-radius:10px;background:#1f1f25;overflow:hidden;display:flex;align-items:center;justify-content:center;font-size:30px;font-weight:800;color:#5a5a63}
.ph img{width:100%;height:100%;object-fit:cover;display:block}
.pn{font-size:14px;font-weight:700;margin-top:7px;line-height:1.25}
.pr{font-size:13px;color:#a9a7a2;line-height:1.25;margin-top:2px}
#match{background:#16161a;border-radius:16px;padding:16px;margin-top:18px}
#mtop{display:flex;justify-content:space-between;gap:12px;color:#a9a7a2;font-size:13px}
#clock{font-weight:800;color:#edebe6}
#clock.live{color:#ff6b61}
#teams{display:grid;grid-template-columns:1fr auto 1fr;gap:12px;align-items:center;margin-top:12px}
.tm{font-size:17px;font-weight:800;line-height:1.2;overflow-wrap:anywhere}
#ta{text-align:right}
#score{font-size:32px;font-weight:800;white-space:nowrap;font-variant-numeric:tabular-nums}
#score.long{font-size:18px}
#hid{color:#f2a93b;font-size:14px;margin:12px 0 0;text-align:center}
.st{margin-top:14px}
.sl{display:flex;justify-content:space-between;font-size:14px;font-variant-numeric:tabular-nums}
.sl span:nth-child(2){color:#a9a7a2}
.sb{display:flex;gap:4px;margin-top:5px;height:5px}
.sb i{display:block;border-radius:3px;background:#2a2a30;flex:1;position:relative;overflow:hidden}
.sb b{position:absolute;top:0;bottom:0;background:#6ea8ff;border-radius:3px}
.sb i:first-child b{right:0;background:#f2a93b}
.sb i:last-child b{left:0}
table{width:100%;border-collapse:collapse;margin-top:16px;font-size:14px;font-variant-numeric:tabular-nums}
td,th{padding:5px 4px;text-align:center;font-weight:400}
th{color:#a9a7a2;font-size:12px}
td:first-child{text-align:left;font-weight:700}
.g{display:flex;gap:12px;font-size:14px;padding:7px 0;border-top:1px solid #26262c}
.g b{white-space:nowrap}
.g span:last-child{margin-left:auto;color:#a9a7a2;white-space:nowrap}
#goals{margin-top:14px}
#idle{text-align:center;padding:26vh 20px 0;color:#a9a7a2;font-size:17px}
#idle b{display:block;color:#edebe6;font-size:23px;margin-bottom:8px}
#music{margin-top:26px}
#mh{display:flex;gap:14px;align-items:center;margin-bottom:8px}
#mi{width:72px;height:72px;border-radius:10px;background:#1b1b20;flex:none}
#mn{font-weight:700;line-height:1.25;overflow-wrap:anywhere}
#ma,#mo{color:#a9a7a2;font-size:14px}
#mo{margin-bottom:10px}
.k{display:flex;width:100%;gap:12px;align-items:baseline;background:none;border:0;border-top:1px solid #26262c;padding:11px 0;color:inherit;font:inherit;text-align:left}
.k i{font-style:normal;color:#a9a7a2;width:22px;flex:none;text-align:center;font-size:14px}
.k.on,.k.on i{color:#f2a93b}
.k small{display:block;color:#a9a7a2;font-size:13px}
#ml{display:block;color:#edebe6;text-align:center;border-radius:12px;background:#2a2a30;padding:12px;margin-top:10px;font-weight:700;text-decoration:none}
#mm{display:block;width:100%;background:none;border:0;color:#f2a93b;font:inherit;padding:12px}
#sheet{position:fixed;inset:0;background:rgba(0,0,0,.72);display:flex;align-items:flex-end;justify-content:center}
#card{background:#16161a;width:100%;max-width:720px;border-radius:20px 20px 0 0;padding:20px 20px calc(24px + env(safe-area-inset-bottom));display:flex;gap:16px}
#card .ph{width:120px;flex:none;align-self:flex-start}
#cn{font-size:21px;font-weight:800;line-height:1.2}
#cr{color:#a9a7a2;margin:4px 0 16px}
#card a,#card button{display:block;width:100%;text-align:center;border:0;border-radius:12px;padding:12px;font:inherit;font-weight:700;text-decoration:none;margin-top:8px}
#card a{background:#edebe6;color:#0b0b0d}
#card button{background:#2a2a30;color:#edebe6}
#ci{flex:1;min-width:0}
</style>
</head>
<body>
<div id="net" hidden></div>
<main>
  <div id="idle"><b>Connexion à la télé…</b><span></span></div>
  <div id="on" hidden>
    <div id="top"><img id="img" alt="" hidden><div><h1 id="title"></h1><div id="sub"></div></div></div>
    <div id="bar" hidden><div id="track"><div id="fill"></div></div><div id="times"><span id="t0"></span><span id="t1"></span></div></div>
    <section id="match" hidden>
      <div id="mtop"><span id="comp"></span><span id="clock"></span></div>
      <div id="teams"><div class="tm" id="th"></div><div id="score"></div><div class="tm" id="ta"></div></div>
      <p id="hid" hidden>Score caché : tu ne regardes pas le direct, ou tu enregistres ce match.</p>
      <div id="stats"></div><div id="periods"></div><div id="goals"></div>
    </section>
    <p id="text"></p>
    <div id="people"></div>
    <section id="music" hidden>
      <h2>La bande originale</h2>
      <div id="mh"><img id="mi" alt=""><div><div id="mn"></div><div id="ma"></div></div></div>
      <div id="mo">Touche un titre pour en écouter un extrait.</div>
      <div id="mt"></div><button id="mm"></button>
      <a id="ml" target="_blank" rel="noopener noreferrer">Ouvrir dans Apple Music</a>
    </section>
  </div>
</main>
<div id="sheet" hidden><div id="card"><div class="ph" id="cp"></div><div id="ci"><div id="cn"></div><div id="cr"></div><a id="cl" target="_blank" rel="noopener noreferrer">Ses films et séries</a><button id="cx">Fermer</button></div></div></div>
<script>
(function(){
  var key=new URLSearchParams(location.search).get('k')||'';
  function $(id){return document.getElementById(id)}
  function el(tag,cls,text){var e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined&&text!==null)e.textContent=text;return e}
  function clear(e){while(e.firstChild)e.removeChild(e.firstChild);return e}
  var time={},timeAt=0,last={people:'',match:'',music:''},audio=null,on=null,lost=0;
  function photo(box,p){
    clear(box);
    var initials=p.n.split(/\s+/).map(function(w){return w[0]||''}).slice(0,2).join('').toUpperCase();
    if(!p.i){box.textContent=initials;return}
    var img=el('img');img.alt='';img.loading='lazy';
    img.onerror=function(){box.textContent=initials};
    img.src=p.i;box.appendChild(img);
  }
  function open(p){
    photo($('cp'),p);$('cn').textContent=p.n;$('cr').textContent=p.r||'';
    $('cl').href='https://www.themoviedb.org/search/person?language=fr-FR&query='+encodeURIComponent(p.n);
    $('sheet').hidden=false;
  }
  $('sheet').onclick=function(e){if(e.target===$('sheet')||e.target===$('cx'))$('sheet').hidden=true};
  $('text').onclick=function(){$('text').classList.toggle('open')};
  function group(title,list){
    var out=document.createDocumentFragment();
    if(!list.length)return out;
    out.appendChild(el('h2','',title));
    var grid=el('div','grid');
    list.forEach(function(p){
      var b=el('button','p'),ph=el('div','ph');photo(ph,p);
      b.appendChild(ph);b.appendChild(el('div','pn',p.n));if(p.r)b.appendChild(el('div','pr',p.r));
      b.onclick=function(){open(p)};grid.appendChild(b);
    });
    out.appendChild(grid);return out;
  }
  function people(list){
    var k=JSON.stringify(list);if(k===last.people)return;last.people=k;
    var guests=list.filter(function(p){return p.g}),rest=list.filter(function(p){return !p.g}),box=clear($('people'));
    box.appendChild(group('Invités de cet épisode',guests));
    box.appendChild(group('Qui joue',rest));
  }
  function quiet(){if(audio)audio.pause();if(on){on.classList.remove('on');on.firstChild.textContent=on.dataset.n}on=null}
  function listen(b,url){
    var same=on===b;quiet();if(same||!url)return;
    if(!audio){audio=new Audio();audio.onended=quiet;audio.onerror=quiet}
    on=b;b.classList.add('on');b.firstChild.textContent='■';
    audio.src=url;var p=audio.play();if(p&&p.catch)p.catch(function(){if(on===b)quiet()});
  }
  function music(m){
    var k=m?JSON.stringify(m):'';if(k===last.music)return;last.music=k;
    quiet();$('music').hidden=!m;if(!m)return;
    $('mi').hidden=!m.image;if(m.image)$('mi').src=m.image;
    $('mn').textContent=m.album;$('ma').textContent=m.artist;
    $('ml').hidden=!/^https:/.test(m.link);$('ml').href=/^https:/.test(m.link)?m.link:'#';
    var box=clear($('mt'));
    m.tracks.forEach(function(t,i){
      var b=el('button','k'),d=el('div','',t[0]);
      b.dataset.n=i+1;b.hidden=i>=6;b.appendChild(el('i','',i+1));
      if(t[1])d.appendChild(el('small','',t[1]));
      b.appendChild(d);b.disabled=!t[2];b.onclick=function(){listen(b,t[2])};box.appendChild(b);
    });
    var more=m.tracks.length-6;$('mm').hidden=more<=0;$('mm').textContent='Voir les '+m.tracks.length+' titres';
    $('mm').onclick=function(){[].forEach.call(box.children,function(b){b.hidden=false});$('mm').hidden=true};
  }
  function match(m){
    $('match').hidden=!m;if(!m){last.match='';return}
    var k=JSON.stringify(m);if(k===last.match)return;last.match=k;
    $('comp').textContent=m.comp;$('clock').textContent=m.clock;$('clock').className=m.live?'live':'';
    $('th').textContent=m.home;$('ta').textContent=m.away;
    $('score').textContent=m.score||'–';$('score').className=(m.score||'').length>7?'long':'';
    $('hid').hidden=!m.hidden;
    var box=clear($('stats'));
    m.stats.forEach(function(s){
      var d=el('div','st'),l=el('div','sl'),b=el('div','sb'),max=Math.max(s[1]+s[2],1);
      l.appendChild(el('b','',s[1]));l.appendChild(el('span','',s[0]));l.appendChild(el('b','',s[2]));
      [s[1],s[2]].forEach(function(v){var i=el('i'),f=el('b');f.style.width=(100*v/max)+'%';i.appendChild(f);b.appendChild(i)});
      d.appendChild(l);d.appendChild(b);box.appendChild(d);
    });
    box=clear($('periods'));
    if(m.periods.length){
      var t=el('table'),r=el('tr');r.appendChild(el('th'));
      m.periods.forEach(function(_,i){r.appendChild(el('th','',i+1))});t.appendChild(r);
      [m.home,m.away].forEach(function(n,side){r=el('tr');r.appendChild(el('td','',n));
        m.periods.forEach(function(p){r.appendChild(el('td','',p[side]))});t.appendChild(r)});
      box.appendChild(t);
    }
    box=clear($('goals'));
    m.goals.slice().reverse().forEach(function(g){var d=el('div','g');d.appendChild(el('b','',g[0]));d.appendChild(el('span','',g[1]));d.appendChild(el('span','',g[2]));box.appendChild(d)});
  }
  function show(s){
    $('idle').hidden=!s.idle;$('on').hidden=!!s.idle;
    if(s.idle){music(null);$('idle').firstChild.textContent='Rien ne joue à la télé';$('idle').lastChild.textContent='Lance un film, une série ou une chaîne, la page suit toute seule.';$('sheet').hidden=true;return}
    $('title').textContent=s.title;$('sub').textContent=s.sub;$('text').textContent=s.text;$('text').hidden=!s.text;
    var img=$('img');
    if(!s.image){img.hidden=true;img.removeAttribute('src')}
    else if(img.getAttribute('src')!==s.image){
      img.hidden=true;
      img.onload=function(){img.hidden=false;$('top').className=img.naturalWidth>img.naturalHeight*1.2?'wide':''};
      img.src=s.image;
    }
    people(s.people);music(s.music);match(s.match);
  }
  function hms(ms){var s=Math.max(0,Math.floor(ms/1000)),h=Math.floor(s/3600),m=Math.floor(s/60)%60;s=s%60;
    return (h?h+':'+('0'+m).slice(-2):m)+':'+('0'+s).slice(-2)}
  function tick(){
    var on=time.d>0;$('bar').hidden=!on;if(!on)return;
    var p=Math.min(time.d,time.p+(Date.now()-timeAt)*time.v);
    $('fill').style.width=(100*p/time.d)+'%';
    $('t0').textContent=time.from||hms(p);
    $('t1').textContent=time.to||(time.v?'':'En pause · ')+'reste '+hms(time.d-p);
  }
  setInterval(tick,500);
  function net(t){$('net').textContent=t;$('net').hidden=!t}
  function connect(){
    var ws=new WebSocket('ws://'+location.host+'/ws?k='+encodeURIComponent(key));
    ws.onmessage=function(e){
      var m;try{m=JSON.parse(e.data)}catch(_){return}
      lost=0;net('');
      time=m.t||{};timeAt=Date.now();
      if(m.s)show(m.s);
      tick();
    };
    ws.onclose=function(){
      lost++;time.v=0;
      net(lost<8?'Connexion perdue, je réessaie…':'La télé ne répond plus. Rouvre « 2e écran » à la télé et scanne le nouveau code.');
      setTimeout(connect,Math.min(1000*lost,10000));
    };
  }
  connect();
})();
</script>
</body>
</html>
''';

/// La page manette envoyée aux téléphones par la box (« Tout le monde
/// joue »). Une seule page, sans fichier externe : elle marche sans Internet.
///
/// Elle se connecte en WebSocket à /ws avec le code secret du QR code, et
/// envoie {"b": boutons, "x": joystick X, "y": joystick Y} à chaque
/// changement (et une fois par seconde, au cas où), ou {"m": 1} pour le
/// bouton pause.
const String phonePadPageHtml = r'''<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
<meta name="theme-color" content="#0d0f14">
<title>Manette VJOD</title>
<style>
*{box-sizing:border-box;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent}
html,body{margin:0;height:100%;background:#0d0f14;color:#fff;font-family:system-ui,sans-serif;overflow:hidden;touch-action:none}
#pad{position:fixed;inset:0;display:flex;align-items:center;justify-content:space-between;padding:4vh 5vw}
#top{position:fixed;top:0;left:0;right:0;display:flex;justify-content:space-between;align-items:flex-start;padding:2vh 3vw;pointer-events:none}
.sh{pointer-events:auto;width:24vw;height:12vh;border-radius:3vh;background:#252a36;display:flex;align-items:center;justify-content:center;font-size:4vh;font-weight:700}
#status{text-align:center;font-size:4vh;padding-top:1vh}
#status b{display:block;font-size:6vh;color:var(--c,#fff)}
#stick{position:relative;width:44vh;height:44vh;border-radius:50%;background:#1b1f29;border:.6vh solid #2c3240}
#knob{position:absolute;left:50%;top:50%;width:18vh;height:18vh;margin:-9vh 0 0 -9vh;border-radius:50%;background:#3a4256;transition:transform .05s}
#mid{display:flex;flex-direction:column;align-items:center;gap:3vh;margin-top:14vh}
#ecran{display:none;max-width:46vw;max-height:64vh;border-radius:1vh;background:#000;image-rendering:pixelated}
body.video #mid{margin-top:9vh;gap:2vh}
body.video #ecran{display:block}
body.video #boutons{flex-direction:row;gap:2vw}
body.video #status{font-size:0;padding-top:0}
body.video #status b{font-size:4.5vh}
body.video .sm{width:13vh;height:6vh}
body.video #stick{width:36vh;height:36vh}
body.video #face{transform:scale(.85)}
#boutons{display:flex;flex-direction:column;align-items:center;gap:3vh}
.sm{width:16vh;height:7vh;border-radius:4vh;background:#252a36;display:flex;align-items:center;justify-content:center;font-size:2.6vh;font-weight:600;color:#aab}
#face{position:relative;width:46vh;height:46vh}
.f{position:absolute;width:17vh;height:17vh;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:6vh;font-weight:800;color:#fff}
.on{filter:brightness(1.6);transform:scale(.94)}
#hint{display:none;position:fixed;inset:0;background:#0d0f14;align-items:center;justify-content:center;text-align:center;font-size:6vw;padding:10vw}
@media (orientation:portrait){#hint{display:flex}}
</style>
</head>
<body>
<div id="pad">
  <div id="stick"><div id="knob"></div></div>
  <div id="mid">
    <img id="ecran" alt="">
    <div id="boutons">
      <div class="sm" data-bit="2">SELECT</div>
      <div class="sm" data-bit="3">START</div>
      <div class="sm" id="menu">⏸ MENU</div>
    </div>
  </div>
  <div id="face">
    <div class="f" data-bit="9" style="left:14.5vh;top:0;background:#3d7be0">X</div>
    <div class="f" data-bit="1" style="left:0;top:14.5vh;background:#2fa86b">Y</div>
    <div class="f" data-bit="8" style="right:0;top:14.5vh;background:#d9443b">A</div>
    <div class="f" data-bit="0" style="left:14.5vh;bottom:0;background:#e0b23d">B</div>
  </div>
</div>
<div id="top">
  <div class="sh" data-bit="10">L</div>
  <div id="status">Connexion…</div>
  <div class="sh" data-bit="11">R</div>
</div>
<div id="hint">Tourne ton téléphone à l'horizontale pour jouer.</div>
<script>
(function(){
  var status=document.getElementById('status');
  var knob=document.getElementById('knob');
  var stick=document.getElementById('stick');
  var colors=['#ff5a5f','#3d9bff','#2fd07a','#ffc83d'];
  var ws=null,done=false,mask=0,sx=0,sy=0,last='';
  var touches={},stickId=null;
  function say(t,p){status.innerHTML=t;if(p)status.style.setProperty('--c',colors[(p-1)%4]);else document.body.classList.remove('video');}
  function connect(){
    // Même page à la maison (servie par l'appareil, /ws) et à distance
    // (servie par le serveur, /jouer/ws) : l'adresse suit celle de la page.
    var dir=location.pathname.replace(/[^\/]*$/,'');
    ws=new WebSocket((location.protocol==='https:'?'wss://':'ws://')+location.host+dir+'ws'+location.search);
    ws.binaryType='arraybuffer';
    ws.onmessage=function(e){
      if(typeof e.data!=='string'){
        if(new Uint8Array(e.data,0,1)[0]===65)playAudio(e.data);
        else showFrame(new Blob([e.data],{type:'image/jpeg'}));
        return;
      }
      var m={};try{m=JSON.parse(e.data)}catch(_){}
      if(m.p){say('<b>Joueur '+m.p+'</b>Regarde l\'écran !',m.p);if(navigator.vibrate)navigator.vibrate([60,40,60]);}
      else if(m.full){done=true;say('La partie est complète (4 joueurs).');}
      else if(m.attente){say('En attente du jeu…');}
      else if(m.bye){done=true;say('La partie est terminée.<br>Merci d\'avoir joué !');}
    };
    ws.onclose=function(){ws=null;if(!done){say('Connexion perdue, je réessaie…');setTimeout(connect,1000);}};
  }
  var ecran=document.getElementById('ecran'),lastUrl=null;
  function showFrame(blob){
    var url=URL.createObjectURL(blob);
    ecran.onload=function(){if(lastUrl&&lastUrl!==url)URL.revokeObjectURL(lastUrl);lastUrl=url;};
    ecran.src=url;
    if(!document.body.classList.contains('video'))document.body.classList.add('video');
  }
  // Le son du jeu (à distance) : 'A', fréquence, mono 16 bits. Le navigateur
  // n'accepte le son qu'après un premier toucher.
  var actx=null,nextT=0;
  function unlockAudio(){
    if(!actx){var C=window.AudioContext||window.webkitAudioContext;if(C)actx=new C();}
    if(actx&&actx.state==='suspended')actx.resume();
  }
  function playAudio(buf){
    if(!actx||actx.state!=='running'||buf.byteLength<7)return;
    var dv=new DataView(buf),rate=dv.getUint32(1,true),n=(buf.byteLength-5)>>1;
    if(rate<8000||rate>96000)return;
    var ab=actx.createBuffer(1,n,rate),ch=ab.getChannelData(0);
    for(var i=0;i<n;i++)ch[i]=dv.getInt16(5+2*i,true)/32768;
    var src=actx.createBufferSource();src.buffer=ab;src.connect(actx.destination);
    var now=actx.currentTime;
    // Trop de retard ou trou : on se recale juste devant.
    if(nextT<now+0.02||nextT>now+0.4)nextT=now+0.08;
    src.start(nextT);nextT+=n/rate;
  }
  function send(force){
    var msg=JSON.stringify({b:mask,x:sx,y:sy});
    if(!force&&msg===last)return;
    last=msg;
    if(ws&&ws.readyState===1)ws.send(msg);
  }
  function recompute(){
    var m=0;
    for(var id in touches){var b=touches[id];if(b!==null)m|=1<<b;}
    var pressed=m&~mask;
    mask=m;
    document.querySelectorAll('[data-bit]').forEach(function(el){
      el.classList.toggle('on',(mask>>parseInt(el.dataset.bit))&1);
    });
    if(pressed&&navigator.vibrate)navigator.vibrate(12);
    send(false);
  }
  function bitAt(x,y){
    var el=document.elementFromPoint(x,y);
    while(el&&el!==document.body){if(el.dataset&&el.dataset.bit!==undefined)return parseInt(el.dataset.bit);el=el.parentElement;}
    return null;
  }
  function moveStick(t){
    var r=stick.getBoundingClientRect();
    var dx=t.clientX-(r.left+r.width/2),dy=t.clientY-(r.top+r.height/2);
    var max=r.width/2,d=Math.sqrt(dx*dx+dy*dy);
    if(d>max){dx=dx*max/d;dy=dy*max/d;}
    knob.style.transform='translate('+dx+'px,'+dy+'px)';
    sx=Math.round(dx/max*32767);sy=Math.round(dy/max*32767);
  }
  function inStick(t){
    var r=stick.getBoundingClientRect();
    return t.clientX<r.right+r.width*0.3&&t.clientY>r.top-r.height*0.3&&t.clientX>=0&&t.clientX<window.innerWidth/2.5;
  }
  var first=true;
  document.addEventListener('touchstart',function(e){
    e.preventDefault();
    unlockAudio();
    if(first){first=false;var d=document.documentElement;
      if(d.requestFullscreen)d.requestFullscreen().then(function(){if(screen.orientation&&screen.orientation.lock)screen.orientation.lock('landscape').catch(function(){});}).catch(function(){});}
    for(var i=0;i<e.changedTouches.length;i++){
      var t=e.changedTouches[i];
      if(t.target&&t.target.id==='menu'){if(ws&&ws.readyState===1)ws.send('{"m":1}');if(navigator.vibrate)navigator.vibrate(20);continue;}
      if(stickId===null&&inStick(t)){stickId=t.identifier;moveStick(t);continue;}
      touches[t.identifier]=bitAt(t.clientX,t.clientY);
    }
    recompute();send(false);
  },{passive:false});
  document.addEventListener('touchmove',function(e){
    e.preventDefault();
    for(var i=0;i<e.changedTouches.length;i++){
      var t=e.changedTouches[i];
      if(t.identifier===stickId){moveStick(t);continue;}
      if(t.identifier in touches)touches[t.identifier]=bitAt(t.clientX,t.clientY);
    }
    recompute();send(false);
  },{passive:false});
  function end(e){
    e.preventDefault();
    for(var i=0;i<e.changedTouches.length;i++){
      var t=e.changedTouches[i];
      if(t.identifier===stickId){stickId=null;sx=0;sy=0;knob.style.transform='';continue;}
      delete touches[t.identifier];
    }
    recompute();send(false);
  }
  document.addEventListener('touchend',end,{passive:false});
  document.addEventListener('touchcancel',end,{passive:false});
  document.addEventListener('visibilitychange',function(){
    if(document.hidden){touches={};stickId=null;sx=0;sy=0;knob.style.transform='';recompute();send(true);}
  });
  setInterval(function(){send(true)},1000);
  connect();
})();
</script>
</body>
</html>
''';

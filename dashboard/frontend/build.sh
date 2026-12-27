#!/usr/bin/env bash
# Regenerate index.html from the design template + the live logic script.
# The dc-runtime reads the inline <script data-dc-script>, so the logic must be
# inlined (a src= script would have empty textContent at boot time).
set -euo pipefail
cd "$(dirname "$0")"

DP='{"accent":{"editor":"color","default":"#FF7A2E","tsType":"string","options":["#FF7A2E","#37D3C3","#8C7BF7","#37D67A"],"section":"Theme"},"density":{"editor":"enum","default":"balanced","options":["compact","balanced","spacious"],"tsType":"string","section":"Theme"},"liveData":{"editor":"boolean","default":true,"tsType":"boolean","section":"Behavior"}}'

cat > index.html <<'HEAD'
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ARK Server Manager</title>
<link rel="icon" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><clipPath id='k'><rect width='100' height='100' rx='22.4'/></clipPath><g clip-path='url(%23k)'><rect width='100' height='100' fill='%230b2a4a'/><path fill='%232cc2a2' fill-rule='evenodd' d='M50,12C67,12 78,38 78,56A28,31 0 0 1 22,56C22,38 33,12 50,12Z'/><path fill='%23ff9a1c' fill-rule='evenodd' d='M23,52L31,43L35,46L43,33L48,38L54,29L60,37L65,33L70,45L73,42L77,50L70,58L66,56L60,67L55,63L49,72L43,62L37,65L31,55L27,58Z'/><path fill='%230a0705' fill-rule='evenodd' d='M46.4,51A3.6,14 0 1 1 53.6,51A3.6,14 0 1 1 46.4,51Z'/><path fill='%230a6a60' fill-rule='evenodd' d='M35,80A3,3 0 1 1 41,80A3,3 0 1 1 35,80ZM58.4,79A3.6,3.6 0 1 1 65.6,79A3.6,3.6 0 1 1 58.4,79ZM37.4,24A2.6,2.6 0 1 1 42.6,24A2.6,2.6 0 1 1 37.4,24ZM57.6,22A2.4,2.4 0 1 1 62.4,22A2.4,2.4 0 1 1 57.6,22Z'/></g></svg>">
<style>
  /* Hide the design template until the app mounts; show a clean loader meanwhile. */
  x-dc{display:none!important}
  html,body{background:#0A0C10}
  #dc-boot{position:fixed;inset:0;z-index:9999;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px;background:#0A0C10;color:#7F8C9E;font-family:Archivo,system-ui,sans-serif}
  #dc-boot.hide{display:none}
  #dc-boot .spin{width:26px;height:26px;border-radius:50%;border:3px solid #212936;border-top-color:#FF7A2E;animation:dcspin .8s linear infinite}
  @keyframes dcspin{to{transform:rotate(360deg)}}
</style>
<script src="./vendor/react.production.min.js"></script>
<script src="./vendor/react-dom.production.min.js"></script>
<script src="./support.js"></script>
</head>
<body>
<div id="dc-boot"><div class="spin"></div><div id="dc-boot-msg">Loading ARK Control…</div></div>
HEAD

cat _template.xdc.html >> index.html
printf '<script type="text/x-dc" data-dc-script data-props=%s>\n' "'$DP'" >> index.html
cat live.dcscript.js >> index.html
cat >> index.html <<'FOOT'

</script>
<script>
// Hide the loader the moment the app mounts (#dc-root gains children). A
// MutationObserver is reliable across timings; polling + a hard fallback back it up.
(function(){
  var boot=document.getElementById('dc-boot');
  var done=false;
  function mounted(){ var r=document.getElementById('dc-root'); return r && r.children && r.children.length>0; }
  function hide(){ if(done) return; done=true; boot.classList.add('hide'); if(obs) obs.disconnect(); clearInterval(iv); }
  var obs=null;
  try{ obs=new MutationObserver(function(){ if(mounted()) hide(); }); obs.observe(document.body,{childList:true,subtree:true}); }catch(e){}
  var iv=setInterval(function(){ if(mounted()) hide(); },100);
  if(mounted()) hide();
  setTimeout(function(){ if(!done){ if(mounted()){ hide(); } else { document.getElementById('dc-boot-msg').textContent='Could not start — please refresh (⌘R).'; } } },12000);
})();
</script>
</body>
</html>
FOOT

echo "index.html: $(wc -l < index.html) lines, $(wc -c < index.html) bytes"

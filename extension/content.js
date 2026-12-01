(() => {
  const players = new Map();
  const protectedVideos = new WeakSet();
  let prefs = {small:true, decorative:true, ads:true};
  chrome.storage.local.get(prefs).then(p => { prefs=p; layout(); });
  chrome.storage.onChanged.addListener(changes => {
    for (const key of Object.keys(prefs)) if (changes[key]) prefs[key]=changes[key].newValue;
    layout();
  });
  document.addEventListener('encrypted',e=>protectedVideos.add(e.target),true);
  function attach(video) {
    if (players.has(video)) return;
    const root=document.createElement('div');
    root.style.cssText='all:initial!important;position:fixed!important;z-index:2147483647!important;pointer-events:none!important';
    const shadow=root.attachShadow({mode:'closed'});
    shadow.innerHTML='<style>:host{color-scheme:light}section{font:13px system-ui;color:#192a2b;text-align:right}button,select{font:600 13px system-ui;pointer-events:auto;cursor:pointer;padding:7px 11px;border:0;border-radius:9px}button{background:#163d38;color:white}button:disabled{opacity:.65}aside{pointer-events:auto;max-width:260px;background:white;padding:9px;border-radius:10px;margin-top:4px;box-shadow:0 3px 18px #0003}select{max-width:100%}p{margin:4px}</style><section><button type="button">🦋 Videoyu İndir</button><aside hidden><p role="status"></p><select aria-label="Kalite ve format" hidden></select> <button type="button" hidden>İndir</button></aside></section>';
    const [open,send]=shadow.querySelectorAll('button');
    const panel=shadow.querySelector('aside'), note=shadow.querySelector('p'), select=shadow.querySelector('select');
    let target, title, jobId, sequence=0;
    const reset=()=>{sequence++;panel.hidden=true; target=null; jobId=null;};
    video.addEventListener('loadstart',reset);
    const blocked=()=>video.mediaKeys || protectedVideos.has(video);
    open.onclick=async e=>{
      if (!e.isTrusted) return;
      panel.hidden=!panel.hidden;
      const current=++sequence;
      if (panel.hidden) return;
      select.hidden=send.hidden=true;
      jobId=null;
      note.textContent='Kaliteler aranıyor…';
      if (blocked()) {note.textContent='Bu video DRM ile korunuyor.';return;}
      try {
        const sources=await chrome.runtime.sendMessage({action:'sources'});
        const src=video.currentSrc || video.src;
        const page=normalizeVideoUrl(location.href);
        target=isAllowlistedUrl(page)?page:parseHttpUrl(src)?src:(sources.length===1?sources[0]:page);
        let result=await chrome.runtime.sendMessage({action:'probe',url:target});
        if (!result?.formats?.length && parseHttpUrl(src) && target!==src && !result?.protected){
          const direct=await chrome.runtime.sendMessage({action:'probe',url:src});
          if(direct?.formats?.length){target=src;result=direct;}
        }
        if (current!==sequence) return;
        if (!result?.formats?.length) throw Error(result?.error||'İndirilebilir format bulunamadı.');
        title=result.title;
        select.replaceChildren(...result.formats.map(f=>new Option(f.label,f.id)));
        note.textContent=result.formats.length===1?'Tek kalite mevcut':'Kalite ve format';select.hidden=send.hidden=false;
      } catch(err) {if(current===sequence) note.textContent=err.message;}
    };
    send.onclick=async e=>{
      if (!e.isTrusted || !target || blocked()) return;
      send.disabled=true;
      const current=sequence;
      jobId=jobId||crypto.randomUUID?.()||Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('').replace(/^(........)(....)(....)(....)(............)$/,'$1-$2-$3-$4-$5');
      try {const r=await chrome.runtime.sendMessage({action:'enqueue',url:target,format:select.value,title,jobId,quality:select.selectedOptions[0]?.text});
        if(current!==sequence)return;
        if(!r?.ok || !r.jobId){note.textContent=r?.error||'Kelebek kuyruğu görevi onaylamadı.';return;}
        note.textContent='Kelebek kuyruğuna eklendi.';
        select.hidden=send.hidden=true;
        const track=async()=>{
          if(current!==sequence || !video.isConnected)return;
          try{
            const value=await chrome.runtime.sendMessage({action:'status',jobId:r.jobId});
            if(current!==sequence)return;
            if(value?.status){
              note.textContent=value.status+(typeof value.progress==='number' && value.status==='Devam Edenler'?' · %'+Math.round(value.progress*100):'')+(value.detail?' · '+value.detail:'');
              if(!['Tamamlananlar','Tamamlandı','Yarım Kaldı','Duraklatıldı'].includes(value.status))setTimeout(track,2500);
            }else if(value?.error)note.textContent=value.error;
          }catch{if(current===sequence)note.textContent='Kelebek bağlantısı kesildi.';}
        };
        setTimeout(track,1200);
      } catch {note.textContent='Kelebek bağlantısı kesildi.';} finally {send.disabled=false;}
    };
    players.set(video,{root,reset});
    layout();
  }
  function layout() {
    for(const [v,{root}] of players) {
      if (!v.isConnected) {root.remove();players.delete(v);continue;}
      const r=v.getBoundingClientRect(), fs=document.fullscreenElement;
      const hidden=(prefs.small && (r.width<180 || r.height<95)) ||
        (prefs.decorative && v.muted && v.loop) || (prefs.ads && v.closest('.ad-showing,[data-ad-slot],.video-ad')) ||
        r.bottom<30 || r.top>innerHeight || r.width<1 || (fs && !fs.contains(v));
      root.style.setProperty('display',hidden?'none':'block','important');
      const parent=fs && fs!==v?fs:document.documentElement;
      if(root.parentNode!==parent) parent.append(root);
      root.style.setProperty('top',Math.max(4,r.top+7)+'px','important');
      root.style.setProperty('right',Math.max(4,innerWidth-r.right+7)+'px','important');
    }
  }
  function onPlay(e){if(e.target instanceof HTMLVideoElement) attach(e.target);}
  document.addEventListener('playing',onPlay,true);
  document.addEventListener('play',onPlay,true);
  document.addEventListener('fullscreenchange',layout);
  addEventListener('resize',layout);
  addEventListener('scroll',layout,true);
  let page=location.href;
  setInterval(()=>{if(!players.size)return;if(page!==location.href){page=location.href;for(const p of players.values())p.reset();}layout();},500);
})();

(() => {
  let dismissed=false;
  function route(){
    const u=new URL(location.href);
    return u.origin+u.pathname+u.search+(/^#!?\//.test(u.hash)?u.hash:'');
  }
  const topFrame=typeof window==="undefined" || window.top===window;
  let visibilityEpoch=0;
  function setVisibility(hidden){
    visibilityEpoch++;
    dismissed=hidden;
    for(const player of players.values())player.reset();
    layout();
  }
  function relay(action){
    return chrome.runtime.sendMessage({action}).catch(()=>undefined);
  }
  function dismiss(){
    setVisibility(true);
    if(!topFrame || (typeof window!=="undefined" && window.frames.length))void relay('overlay-hide');
  }
  chrome.runtime.onMessage?.addListener((m,_sender,reply)=>{
    if(m.action==='overlay-state' && topFrame){reply({dismissed});return false;}
    if(m.action==='overlay-hidden')setVisibility(true);
    if(m.action==='overlay-visible')setVisibility(false);
    return false;
  });
  if(!topFrame){
    const epoch=visibilityEpoch;
    void relay('overlay-read').then(s=>{if(epoch===visibilityEpoch && s?.dismissed)setVisibility(true);});
  }
  void chrome.runtime.sendMessage({action:'trace-state'}).catch(()=>{});
  let playerCounter=0;
  function operationId(){
    return crypto.randomUUID?.() || 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g,c=>{
      const n=crypto.getRandomValues(new Uint8Array(1))[0]&15;
      return (c==='x'?n:(n&3)|8).toString(16);
    });
  }
  const players = new Map();
  const protectedVideos = new WeakSet();
  let prefs = {small:true, decorative:true, ads:true,diagnostics:false,browserHLS:false};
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
    shadow.innerHTML='<style>:host{color-scheme:light}section{font:13px system-ui;color:#192a2b;text-align:right}button,select{font:600 13px system-ui;pointer-events:auto;cursor:pointer;padding:7px 11px;border:0;border-radius:9px}button{background:#163d38;color:white}button:disabled{opacity:.65}aside{pointer-events:auto;max-width:260px;background:white;padding:9px;border-radius:10px;margin-top:4px;box-shadow:0 3px 18px #0003}select{max-width:100%}p{margin:4px}.save{border-bottom:1px solid #cddad5;margin:0 0 9px;padding:0 0 8px;text-align:left}.save a{display:block;color:#09584d;font-weight:700;padding:5px 0}.save small{display:block;line-height:1.4}</style><section><button type="button">🦋 Videoyu İndir</button> <button type="button" aria-label="İndirme çubuğunu kapat">×</button><aside hidden><p role="status"></p><select class="source" aria-label="Video kaynağı" hidden></select><select aria-label="Kalite ve format" hidden></select> <button type="button" hidden>İndir</button><button type="button" hidden>Bu işlem için tanılama raporu oluştur</button><button type="button" hidden aria-label="Duraklat">⏸</button> <button type="button" hidden style="background:#96372e">İptal</button><div class="save" hidden><a target="_blank" rel="noopener"></a><small></small></div></aside></section>';
    const [open,close,send,report,toggle,cancel]=shadow.querySelectorAll('button');
    close.onclick=e=>{if(e.isTrusted){e.stopPropagation();browserTransfer?.abort();dismiss();}};
    const panel=shadow.querySelector('aside'), note=shadow.querySelector('p'), select=shadow.querySelector('select:not(.source)'), sourceMenu=shadow.querySelector('.source');
    let target, title, jobId, sequence=0, browserChoices, browserTransfer, browserCandidate;
    const save=shadow.querySelector('.save'), link=shadow.querySelector('.save a'), hint=shadow.querySelector('.save small');
    const managed=typeof browserMedia!=='undefined' && !!cancel;
    let watch=0, paused=false, transferred=0, streamTotal, streaming=false, tracking=false;
    const keyForVideo=()=>{
      const src=video.currentSrc || '';
      const media=src.startsWith('blob:') ? 'player'+Array.from(document.querySelectorAll('video')).indexOf(video) : parseHttpUrl(src)?.pathname;
      return route()+'|'+media;
    };
    const remember=(action,key,id)=>chrome.runtime.sendMessage({action,key,jobId:id}).catch(()=>null);
    function stopWatch(){
      ++watch;tracking=false;paused=false;streaming=false;
      if(managed)toggle.hidden=cancel.hidden=true;
    }
    function monitor(id,restore=false){
      const token=++watch,key=keyForVideo();
      tracking=true;jobId=id;
      if(!restore)void remember('watch-job',key,id);
      clearSave();panel.hidden=false;send.hidden=sourceMenu.hidden=select.hidden=true;
      let revision=0;
      async function update(action='status'){
        const n=++revision;
        toggle.disabled=cancel.disabled=action!=='status';
        const r=await chrome.runtime.sendMessage({action,jobId:id,progress:streaming?transferred:undefined,streamTotal:streaming?streamTotal:undefined}).catch(()=>null);
        if(token!==watch || revision!==n)return;
        toggle.disabled=cancel.disabled=false;
        if(!r?.status){
          note.textContent=r?.error || 'Kelebek bağlantısı kesildi. Yeniden bağlanılıyor…';
          if(r?.reason==='missing-job'){stopWatch();void remember('watch-job',key,null);return;}
        }else{
          const s=r.status;
          paused=s==='Duraklatıldı';
          const retry=paused || s==='Yarım Kaldı' || s==='Hata';
          const end=['Tamamlananlar','İptal edildi','Kesildi'].includes(s);
          const label=({'Devam Edenler':'Aktarılıyor','Tamamlananlar':'Tamamlandı','Hata':'Hata oluştu'})[s] || s;
          note.textContent=label+' · %'+Math.floor(100*(r.progress || 0))+(r.detail && r.detail!==label?' · '+r.detail:'')+(!streaming && ['Devam Edenler','İndirme Kuyruğu','Hazırlanıyor'].includes(s)?' · Sekmeyi kapatabilirsiniz.':'');
          if(end || (streaming && s!=='Aktarılıyor' && !paused)){
            if(streaming && (s==='İptal edildi'||s==='Kesildi'))browserTransfer?.abort();
            streaming=false;
          }
          if(end){stopWatch();void remember('watch-job',key,null);return;}
          toggle.hidden=cancel.hidden=false;
          toggle.disabled=s==='Durduruluyor';
          toggle.textContent=retry?'▶':'⏸';
          toggle.setAttribute('aria-label',retry?'Devam et':'Duraklat');
          toggle.onclick=e=>{if(e.isTrusted && token===watch)void update(retry?'resume':'pause')};
          cancel.onclick=e=>{if(e.isTrusted && token===watch)void update('cancel')};
        }
        setTimeout(()=>{if(token===watch && n===revision)void update()},r?.status?650:2000);
      }
      void update();
    }
    async function restoreJob(){
      if(!managed || tracking || !panel.hidden)return;
      const token=watch,key=keyForVideo();
      const last=await remember('restore-job',key);
      if(last?.jobId && watch===token && panel.hidden && key===keyForVideo())monitor(last.jobId,true);
    }
    function clearSave(){
      if(save){save.hidden=true;link.removeAttribute('href');link.removeAttribute('download');}
    }
    function showSave(src){
      const url=parseHttpUrl(src);
      if(!save || !url || url.username || url.password || blocked() || video.currentSrc!==src ||
         (location.protocol==='https:' && url.protocol!=='https:') || video.controlsList?.contains('nodownload'))return;
      // Keep the original media link in the closed shadow root. Safari owns
      // the download. No synthetic clicks, host request or queue completion.
      const local=url.origin===location.origin;
      link.href=src;
      if(local)link.download='';
      link.textContent='Safari ile kaydet · MP4 · '+video.videoHeight+'p';
      hint.textContent=local?'Bağlantıya tıkla. Safari, MP4’ü İndirilenler’e kaydeder.':'Sağ tık → Bağlantılı Dosyayı İndir veya ⌥ + tık';
      const guard=e=>{
        if(!e.isTrusted || blocked() || video.currentSrc!==src || video.controlsList?.contains('nodownload')){
          e.preventDefault();clearSave();return;
        }
        if(!local && e.type==='click' && !e.altKey && e.button===0 && !e.ctrlKey){
          e.preventDefault();
          hint.textContent='Bu bağlantıya sağ tıkla ve “Bağlantılı Dosyayı İndir”i seç. Kısayol ⌥ + tık.';
        }
        e.stopPropagation();
      };
      link.onclick=link.oncontextmenu=link.onauxclick=guard;
      hint.textContent+=' Safari’nin kendi kayıtları Kelebek’te görünmez. Yönetmek için Kelebek ile indir seçeneğini kullanın.';
      save.hidden=false;
    }
    video.addEventListener('encrypted',clearSave);
    video.addEventListener('emptied',clearSave);
    const playerId=++playerCounter;
    const played=Date.now();
    // Arm the frame observer at playback, before the user opens the download menu.
    void chrome.runtime.sendMessage({action:'trace-state'}).catch(()=>{});
    let stage, detected=[], op, traceSession, logging=false, events=[];
    function mark(stage,result,fields={}){
      if(logging && events.length<64)events.push({stage,result,playerId,at:Date.now()/1000,...fields});
    }
    function batch(){
      // Native Messaging envelopes have a 64 KiB limit. Cap diagnostic bytes independently.
      let size=0;
      return events.splice(0).filter(e=>{size+=new TextEncoder().encode(JSON.stringify(e)).length;return size<18000;});
    }
    function flush(){
      if(logging && events.length)void relayTrace();
      async function relayTrace(){try{await chrome.runtime.sendMessage({action:'trace',traceSession,jobId:op,events:batch()});}catch{}}
    }
    if(report)report.onclick=async e=>{
      if(!e.isTrusted || !logging)return;
      const r=await chrome.runtime.sendMessage({action:'trace-open',jobId:op}).catch(()=>null);
      note.textContent=r?.ok?'ZIP konumunu Kelebek penceresinde seçin.':'Kelebek bağlantısı kurulamadı. Uygulamadaki son tanılama kayıtlarını kontrol edin.';
    };
    function failure(message, reason, record=true){
      if(report)report.hidden=!logging;
      if(record)mark(stage==='Kuyruğa kabul'?'queue':stage==='Masaüstüne aktarım'?'bridge':stage==='Kaynak keşfi'?'discovery':'probe','fail',
        {reason:reason || (/eşleştir/i.test(message)?'pairing':stage==='Masaüstüne aktarım'?'connection':stage==='Kaynak keşfi'?'no-source':probeReason({error:message}))});
      flush();note.textContent=message;
      if(!prefs.diagnostics)return;
      const agent=navigator.userAgent;
      const browser=/Firefox/i.test(agent)?'Firefox':/Edg\//.test(agent)?'Edge':/Chrome/.test(agent)?'Chrome':'Safari';
      const player=(topFrame?'Sayfa':'iframe')+' / '+(video.currentSrc.startsWith('blob:')?'blob':'HTML5');
      const kinds=[...new Set(detected.map(x=>mediaKind(x.url,x.type)).filter(Boolean))];
      note.textContent+=' · '+[browser,player,stage,new Set(detected.map(x=>x.url)).size+' kaynak',kinds.join(', ') || 'biçim bilinmiyor'].join(' · ');
    }
    function recordFailure(error,attempt){
      const phase=error.phase || (attempt.directMP4?'directMP4':'mediaSegment');
      const reason=error.reason || (phase.startsWith('native')?'connection':phase.endsWith('Segment') || phase==='directMP4'?'network':'format');
      if(attempt.session){
        const {blockIndex,segmentIndex,track,videoMs,audioMs,playerMs,videoParts,audioParts}=error;
        const event={stage:phase==='directMP4'?'http':phase.startsWith('native')?'bridge':phase.endsWith('Segment')?'segment':'manifest',
          result:'fail',playerId,at:Date.now()/1000,observer:'browserAcquisition',media:attempt.directMP4?'MP4':'HLS',
          candidateUrl:attempt.url,url:error.requestUrl || (phase==='qualityManifest'?attempt.url:undefined),
          requestStage:phase,reason,...attempt.fields,http:error.http,blockIndex,segmentIndex,track,
          videoMs,audioMs,playerMs,videoParts,audioParts};
        void browserMedia.reportFailure(attempt.id,attempt.session,event,attempt.events).catch(()=>{});
      }
    }
    function browserFailure(error){
      const phase=error.phase || 'mediaSegment';
      const labels={directMP4:'Safari MP4 aktarımı tamamlanamadı',qualityManifest:'Kalite listesi açılamadı',videoPlaylist:'Video alt listesi açılamadı',
        audioPlaylist:'Ses alt listesi açılamadı',initSegment:'Başlangıç segmenti alınamadı',
        mediaSegment:'Medya segmenti alınamadı',nativeBegin:'Kelebek aktarımı başlatılamadı',
        nativeChunk:'Veri Kelebek’e aktarılamadı',nativeCommit:'Kuyruk onayı alınamadı'};
      if(error.reason==='busy'){
        failure('İki Safari aktarımı sürüyor. Biri bitince tekrar deneyin.','busy',false);
        return;
      }
      const message=error.uncertain?'Görev kaydedilmiş olabilir. Kelebek kuyruğunu kontrol edin.':error.message;
      failure((labels[phase] || 'Safari aktarımı')+' · '+message,error.reason,false);
    }
    const reset=()=>{stopWatch();clearSave();browserTransfer?.abort();sequence++;panel.hidden=true; target=null; jobId=null;};
    let sourceEpoch=0;
    // A blob player fetches the next manifest before assigning video.src. Its
    // first loadstart can arrive after play and must preserve those requests.
    let lastPlayback=video.readyState>=3?played/1000:0;
    video.addEventListener('playing',()=>{lastPlayback=Date.now()/1000;void restoreJob();});
    video.addEventListener('loadstart',()=>{
      sourceEpoch=Math.max(sourceEpoch,lastPlayback);
      lastPlayback=0;
      reset();
    });
    const blocked=()=>video.mediaKeys || protectedVideos.has(video);
    open.onclick=async e=>{
      if (!e.isTrusted || (!tracking && send.disabled && !browserTransfer?.signal.aborted)) return;
      if(tracking){panel.hidden=!panel.hidden;return;}
      if(managed)send.textContent='Kelebek ile indir';
      clearSave();panel.hidden=!panel.hidden;
      const current=++sequence;
      if (panel.hidden){browserTransfer?.abort();return;}
      sourceMenu.hidden=select.hidden=send.hidden=true;if(report)report.hidden=true;
      target=null;jobId=null;browserChoices=null;browserTransfer?.abort();
      note.textContent='Kaliteler aranıyor…';
      stage='Kaynak keşfi';detected=[];
      op=operationId();
      sourceMenu.disabled=select.disabled=send.disabled=false;
      const state=await chrome.runtime.sendMessage({action:'trace-state'}).catch(()=>null);
      if(current!==sequence)return;
      logging=state?.enabled===true;traceSession=logging?state.session:null;events=[];
      if(logging){
        const match=navigator.userAgent.match(/(Edg|Firefox|Chrome)\/([\d.]+)/) || navigator.userAgent.match(/(Version)\/([\d.]+)/);
        const browser=/Edg\//.test(navigator.userAgent)?'Edge':match?.[1]==='Version'?'Safari':match?.[1];
        const version=browser==='Edge'?navigator.userAgent.match(/Edg\/([\d.]+)/)?.[1]:match?.[2];
        mark('bridge','accepted',{browser,browserVersion:version,pageUrl:location.href,parentUrl:document.referrer,method:topFrame?'page':'frame',player:video.currentSrc.startsWith('blob:')?'blob':'HTML5'});
        events.push(...(state.http||[]).slice(-16));
      }
      if (blocked()) {failure('Bu video DRM ile korunuyor.');return;}
      if(managed && video.controlsList?.contains('nodownload')){failure('Bu video için indirmeye izin verilmiyor.');return;}
      try {
        const network=await chrome.runtime.sendMessage({action:'sources'}).catch(()=>[]);
        const early=managed && prefs.browserHLS && globalThis.__kelebekLists ?
          [...globalThis.__kelebekLists.values()].reverse().map(e=>({url:e.name,type:e.contentType||'',
            at:(performance.timeOrigin+e.responseEnd)/1000,method:'early',http:e.responseStatus})):[];
        const boundary=early.length && globalThis.__kelebekMediaBoundary ?
          Math.max(sourceEpoch,(performance.timeOrigin+globalThis.__kelebekMediaBoundary)/1000):sourceEpoch;
        const sources=[...frameResources(),...(network || []),...early].filter(x=>!boundary || x.at>=boundary);
        const src=video.currentSrc || video.src;
        const page=normalizeVideoUrl(location.href);
        const child=video.querySelector?.('source[src]')?.src;
        const candidates=mediaCandidates(page,src,child,sources);
        if(managed && /(^|\.)threads\.(net|com)$/i.test(location.hostname)){
          if(video.controlsList?.contains('nodownload')){failure('Bu video için indirmeye izin verilmiyor.');return;}
          let group=video.closest('article,[role="article"]');
          let post=page;
          for(let el=video.parentElement;el && el!==document.body;el=el.parentElement){
            const links=Array.from(el.querySelectorAll('a[href*="/post/"],a[href*="/t/"]'))
              .map(a=>parseHttpUrl(a.href)).filter(u=>u && /(^|\.)threads\.(com|net)$/i.test(u.hostname));
            if(!links.length)continue;
            if(links.every(u=>u.pathname===links[0].pathname)){group=el;post=links[0].href;}
            break;
          }
          if(/\/(post|t)\//.test(parseHttpUrl(post)?.pathname || '')){
            const info=await chrome.runtime.sendMessage({action:'probe',url:post,jobId:op,traceSession,events:batch()});
            if(current!==sequence)return;
            if(info?.protected || info?.reason==='drm'){failure(info.error || 'Bu video DRM ile korunuyor.');return;}
            if(info?.formats?.length){show(post,info);return;}
            // A public post can expose its progressive videos only to the player.
            const clips=[...new Set(Array.from(group?.querySelectorAll('video') || [video])
              .filter(v=>!v.mediaKeys && !protectedVideos.has(v) && !v.controlsList?.contains('nodownload'))
              .map(v=>v.currentSrc || v.src).filter(url=>parseHttpUrl(url)?.pathname.toLowerCase().endsWith('.mp4')))];
            if(clips.length){
              const choose=i=>show(clips[i],{title:'Threads video '+(i+1),formats:[{id:'best',label:'Oynatıcı MP4'}]});
              if(clips.length>1){
                sourceMenu.replaceChildren(...clips.map((_,i)=>new Option('Video '+(i+1),String(i))));
                sourceMenu.hidden=false;
                sourceMenu.value=String(Math.max(0,clips.indexOf(src)));
                sourceMenu.onchange=()=>{if(sequence===current)choose(Number(sourceMenu.value))};
              }
              choose(Math.max(0,clips.indexOf(src)));return;
            }
            if(!parseHttpUrl(src)){failure(info?.error || 'Threads videosuna erişilemedi.');return;}
            candidates.clear();candidates.add(src);
          }
        }
        detected=[...sources.map(x=>typeof x==='string'?{url:x}:x),...[src,child].filter(u=>parseHttpUrl(u)).map(url=>({url}))];
        if(logging){
          const seen=new Set();
          mark('discovery','ok',{count:detected.length});
          for(const x of detected){
            mark('discovery',seen.has(x.url)?'duplicate':'seen',{url:x.url,method:x.method || 'html',parent:x.parent,media:mediaKind(x.url,x.type)||'unknown',observer:'browser',requestVerb:x.requestVerb,hasReferer:x.hasReferer,hasOrigin:x.hasOrigin,hasUserAgent:x.hasUserAgent,http:x.http,afterPlayMs:Math.round((x.at || Date.now()/1000)*1000-played)});
            if(!candidates.has(x.url))mark('selection','excluded',{url:x.url,method:'manifest'});
            seen.add(x.url);
          }
        }
        if(typeof browserMedia!=='undefined'){
          // Only the current HTML5 resource can take this path. Do not
          // select another recent MP4 from the same iframe (e.g. a trailer).
          const observed=sources.find(item=>item.url===src && item.method==='network' &&
            [200,206].includes(item.http) && mediaKind(item.url,item.type)==='MP4');
          const activeMP4=observed && video.currentSrc===src && !isYouTubeUrl(page) &&
            video.videoWidth>0 && video.videoHeight>0 && Number.isFinite(video.duration) && video.duration>0;
          if(activeMP4)showSave(src);
          if(prefs.browserHLS && activeMP4 && observed.http===206){
            target=src;title='Safari videosu';browserCandidate=undefined;
            const turkish=Array.from(video.audioTracks||[]).some(t=>t.enabled && /^(tr|tur)(-|$)/i.test(t.language||''));
            browserChoices=[{directMP4:true,video:src,width:video.videoWidth,height:video.videoHeight,turkish}];
            const local=new Option('Safari · MP4 · '+video.videoHeight+'p'+(turkish?' · Türkçe':''),'0');
            const native=new Option('Kelebek · MP4 · Sekmeden bağımsız','best');
            const access=managed && await chrome.runtime.sendMessage({action:'probe',url:src,jobId:op,checkAccess:true}).catch(()=>null);
            if(current!==sequence)return;
            browserChoices[0].usePlayerRoot=access?.usePlayerRoot===true;
            select.replaceChildren(...(access?.accessible?[native]:[local]));
            note.textContent=access?.accessible?'Kelebek devralınca sekmeyi kapatabilirsiniz.':'Bu MP4 yalnızca Safari’den okunabiliyor. Sekmeyi açık tutun.';
            select.hidden=send.hidden=false;
            return;
          }
        }
        if(prefs.browserHLS && typeof browserMedia!=='undefined'){
          const verified=new Set(sources.filter(x=>((x.method==='network' && x.http===200) || x.method==='early') && mediaKind(x.url,x.type)==='HLS').map(x=>x.url));
          const urls=[...candidates].filter(url=>(browserMedia.sameOrigin(url) || verified.has(url)) &&
            (mediaKind(url)==='HLS' || sources.some(x=>x.url===url && mediaKind(url,x.type)==='HLS')));
          if(urls.length && !isYouTubeUrl(page) && (!parseHttpUrl(src) || urls.includes(src))){
            const controller=new AbortController();browserTransfer=controller;
            note.textContent='Safari HLS listeleri eşleştiriliyor…';
            let entries=await browserMedia.discover(urls.slice(0,8),urls.includes(src)?src:null,controller.signal,sources,verified);
            if(current!==sequence || controller.signal.aborted)return;
            // A frame may retain the pre-roll playlist after the main video starts.
            if(src.startsWith('blob:') && Number.isFinite(video.duration) && video.duration>0){
              const matching=entries.filter(e=>e.snapshot && Math.abs(video.duration-
                e.snapshot.lines.reduce((sum,line)=>sum+(line.startsWith('#EXTINF:')?parseFloat(line.slice(8)):0),0))<=3);
              if(matching.length)entries=entries.filter(e=>!e.snapshot || matching.includes(e));
            }
            function pick(entry){
              target=null;browserChoices=null;select.hidden=send.hidden=true;
              if(report)report.hidden=true;
              if(!entry){note.textContent='Oynatılan kaynağı seçin.';return;}
              const {url,index,choices,error}=entry;
              browserCandidate=index+1;
              if(error){
                recordFailure(error,{id:op,session:traceSession,url,fields:{candidateIndex:index+1},events:batch()});
                browserFailure(error);
                return;
              }
              target=url;browserChoices=choices;
              select.replaceChildren(...choices.map((choice,i)=>new Option((choice.height?choice.height+'p':'Özgün kalite')+(choice.turkish?' · Türkçe':''),String(i))));
              note.textContent='Liste Kelebek’e aktarıldıktan sonra sekmeyi kapatabilirsiniz.';
              if(managed && choices.some(c=>c.height && (c.audio || !c.turkish))){
                const selected=choices;
                const renditions=choices.slice(0,16).map(({video,audio,height,turkish})=>({video,audio,height,turkish}));
                note.textContent='Kelebek erişimi kontrol ediliyor…';
                chrome.runtime.sendMessage({action:'probe',url,jobId:op,traceSession,events:batch(),renditions}).then(info=>{
                  if(sequence!==current || browserChoices!==selected || tracking || send.disabled || select.disabled)return;
                  note.textContent='Liste Kelebek’e aktarıldıktan sonra sekmeyi kapatabilirsiniz.';
                  if(info?.protected || info?.reason==='drm'){
                    target=null;select.hidden=send.hidden=true;failure('Bu video DRM ile korunuyor.');return;
                  }
                  if(!info?.matches || select.value!=='0')return;
                  const label=c=>(c.height?c.height+'p':'Özgün kalite')+(c.turkish?' · Türkçe':'');
                  const options=[];
                  for(const [i,c] of choices.entries()){
                    if(info.matches[i])options.push(new Option('Kelebek · '+label(c),'desktop:'+i+':'+info.matches[i]));
                    else options.push(new Option(label(c),String(i)));
                  }
                  if(Object.keys(info.matches).length){
                    select.replaceChildren(...options);
                    note.textContent='Kelebek devralınca sekmeyi kapatabilirsiniz.';
                  }
                }).catch(()=>{if(current===sequence && browserChoices===selected)note.textContent='Liste Kelebek’e aktarıldıktan sonra sekmeyi kapatabilirsiniz.';});
              }
              select.hidden=send.hidden=false;
            }
            if(entries.length && entries.every(entry=>entry.error?.http===404)){
              for(const entry of entries){
                recordFailure(entry.error,{id:op,session:traceSession,url:entry.url,
                  fields:{candidateIndex:entry.index+1},events:batch()});
              }
              failure('Kalite listesi bulunamadı (HTTP 404). Sayfayı yenileyip videoyu oynatın ve tekrar deneyin.','http404',false);
              return;
            }
            if(entries.length===1){pick(entries[0]);return;}
            const options=entries.map((entry,i)=>{
              const heights=entry.choices?.filter(c=>c.height).map(c=>c.height+'p').join(', ');
              return new Option('HLS kaynağı '+(entry.index+1)+(heights?' · '+heights:''),String(i));
            });
            sourceMenu.replaceChildren(new Option('HLS kaynağı seçin',''),...options);
            sourceMenu.hidden=false;note.textContent='Oynatılan kaynağı seçin.';
            sourceMenu.onchange=()=>{
              if(send.disabled)return;
              op=operationId();jobId=null;
              pick(sourceMenu.value===''?null:entries[Number(sourceMenu.value)]);
            };
            return;
          }
        }
        function show(url,result,method='auto'){
          mark('selection','selected',{url,method});
          target=url;title=result.title;jobId=null;
          select.replaceChildren(...result.formats.map(f=>new Option(f.label,f.id)));
          note.textContent=result.formats.length===1?'Tek kalite mevcut':'Kalite ve format';
          select.hidden=send.hidden=false;
        }
        const options=[];
        const failures=[];
        let listReturned=false;
        const listItems=new Set();
        for(const url of candidates){
          if(options.length && url===page)break;
          stage='Masaüstüne aktarım';
          mark('bridge','sent',{url,method:listItems.has(url)?'extractor':url===page?'page':'direct'});
          const result=await chrome.runtime.sendMessage({action:'probe',url,traceSession,jobId:op,events:batch()});
          if(!result)throw Error('Kelebek yanıt vermedi.');
          stage=result.stage || 'Yerel çözümleme';
          if(current!==sequence)return;
          if(result?.protected){clearSave();throw Error(result.error);}
          if(Array.isArray(result.sources) && !listItems.has(url)){
            listReturned=true;
            for(const item of result.sources.slice(0,8)){
              if(parseHttpUrl(item) && !candidates.has(item)){
                listItems.add(item);candidates.add(item);detected.push({url:item});
              }
            }
            continue;
          }
          if(!result?.formats?.length){if(result.stage==='Masaüstüne aktarım')throw Error(result.error);
            const reason=probeReason(result);
            failures.push({reason,message:result.error,kind:url===page?'Sayfa':mediaKind(url,detected.find(x=>x.url===url)?.type)||'Kaynak'});
            mark('selection','excluded',{url,reason});continue;}
          if(url===src || (!src && url===child) || (url===page && isAllowlistedUrl(page))){show(url,result);return;}
          options.push({url,result});
        }
        if(!options.length){
          if(!failures.length){stage='Kaynak keşfi';failure('İndirilebilir kaynak gözlenmedi.');return;}
          const counts=new Map();
          for(const {reason,kind} of failures){
            const label=kind+' · '+probeReasonLabel(reason);
            counts.set(label,(counts.get(label)||0)+1);
          }
          const reasons=new Set(failures.map(f=>f.reason));
          failure('Kaynaklar elendi: '+[...counts].map(([label,n])=>n+' × '+label).join('; ')+(failures.some(f=>f.reason==='unknown' && f.message)?' · '+failures.find(f=>f.reason==='unknown' && f.message).message:''),
            reasons.size===1?failures[0].reason:'multiple');
          return;
        }
        if(options.length===1 && !listReturned){show(options[0].url,options[0].result);return;}
        note.textContent=listReturned?'Sayfadaki kaynaklardan seçim yapın. Listede fragman veya önizleme bulunabilir.':'Bu oynatıcı için video kaynağını seçin.';
        sourceMenu.replaceChildren(new Option('Kaynak seçin',''),...options.map(({url,result},i)=>{
          const quality=result.formats.find(f=>/^\d+p/.test(f.label))?.label;
          const label=[new URL(url).hostname,result.title,quality].filter(Boolean).join(' · ');
          return new Option((i+1)+'. '+label,String(i));
        }));
        sourceMenu.hidden=false;
        sourceMenu.onchange=()=>{
          if(current!==sequence)return;
          if(sourceMenu.value===''){target=null;select.hidden=send.hidden=true;return;}
          const item=options[Number(sourceMenu.value)];show(item.url,item.result,'user');
        };
      } catch(err) {if(current===sequence)failure(stage==='Masaüstüne aktarım' && !err.message.includes('Kelebek')?'Kelebek ile bağlantı kurulamadı.':err.message);}
    };
    send.onclick=async e=>{
      if (!e.isTrusted || !target || send.disabled || blocked()) return;
      send.disabled=true;stage='Kuyruğa kabul';
      if(browserChoices?.[0]?.directMP4 && video.currentSrc!==target){
        send.disabled=false;
        failure('Oynatılan video değişti. Listeyi yeniden açın.','format');
        return;
      }
      if(browserChoices && select.value!=='best' && !select.value.startsWith('desktop:')){
        const controller=new AbortController();browserTransfer=controller;
        sourceMenu.disabled=select.disabled=true;
        const selected=browserChoices[Number(select.value)];
        const choice={...selected,expectsAudio:selected.expectsAudio || video.audioTracks?.length>0 ||
          video.webkitAudioDecodedByteCount>0,
          playerDuration:Number.isFinite(video.duration) && video.duration>0 ? video.duration : null};
        if(managed){
          if(!choice.directMP4 && location.protocol==='https:'){
            choice.handoff=true;
            choice.desktopPlan=true;
            choice.retryChunkAck=true;
            choice.onBrowserOnly=reason=>{choice.fallback=reason;};
            note.textContent='İndirme listesi Kelebek’e aktarılıyor…';
          }
          choice.paused=()=>paused;
          choice.started=()=>{if(!controller.signal.aborted){streaming=true;transferred=0;streamTotal=undefined;monitor(jobId)}};
        }
        if(jobId)op=operationId();
        jobId=op;
        if(report)report.hidden=true;
        const attempt={id:op,session:traceSession,url:target,events:batch(),directMP4:choice.directMP4,
          fields:{candidateIndex:browserCandidate,height:choice?.height}};
        const current=sequence;
        const record=error=>recordFailure(error,attempt);
        try {
          await browserMedia.transfer(attempt.id,choice,controller.signal,(done,total,bytes)=>{
            if(current!==sequence)return;
            transferred=total?done/total:0;
            if(choice.directMP4 && total>0)streamTotal=total;
            if(tracking)return;
            note.textContent=choice.directMP4?
              `Safari MP4 · ${total?'%'+Math.floor(100*done/total)+' · ':''}${(bytes/1048576).toFixed(1)} MB`:
              `Safari aktarımı: ${done}/${total} segment · ${(bytes/1048576).toFixed(1)} MB`;
          },record);
          if(current!==sequence)return;
          if(managed && choice.handoff){
            note.textContent='Kelebek devraldı. Sekmeyi kapatabilirsiniz.';
            send.hidden=true;target=null;streaming=false;monitor(jobId);return;
          }
          if(managed && !tracking)return;
          note.textContent='Safari aktarımı tamamlandı. Dosya Kelebek kuyruğunda hazırlanıyor.';
          send.hidden=true;target=null;
        }catch(error){
          if(current!==sequence)return;
          if(managed && !tracking && controller.signal.aborted)return;
          if(managed){stopWatch();void remember('watch-job',keyForVideo(),null);}
          if(controller.signal.aborted)failure('Safari aktarımı iptal edildi.','cancelled',false);
          else {
            if(error.uncertain){send.hidden=true;target=null;}
            browserFailure(error);
          }
        }
        finally{if(current===sequence)send.disabled=sourceMenu.disabled=select.disabled=false;}
        return;
      }
      const sendingPage=route(),sendingKey=managed?keyForVideo():null;
      const sentSequence=sequence;
      jobId=jobId||op;mark('queue','sent',{url:target});
      const submitted=jobId;
      const match=select.value.match(/^desktop:(\d+):(.+)$/);
      const choice=match?browserChoices?.[Number(match[1])]:null;
      const metadata=choice?{matchedHLS:true,height:choice.height,width:choice.width,
        duration:Number.isFinite(video.duration)?video.duration:undefined}:{};
      try {const r=await chrome.runtime.sendMessage({action:'enqueue',url:target,safariMP4:!!browserChoices?.[0]?.directMP4,usePlayerRoot:browserChoices?.[0]?.usePlayerRoot===true,format:match?match[2]:select.value,
        title:title || 'Safari videosu',jobId,traceSession,events:batch(),quality:select.selectedOptions[0]?.text?.replace(/^Kelebek · /,''),
        expectsAudio:!!(video.audioTracks?.length || video.webkitAudioDecodedByteCount>0 || choice?.expectsAudio),...metadata});
        if(sendingPage!==route() || sequence!==sentSequence){
          if(managed && r?.ok)void remember('watch-job',sendingKey,submitted);
          return;
        }
        if(!r?.ok || typeof r.jobId!=="string" || r.jobId.replace(/-/g,"").toLowerCase()!==submitted.replace(/-/g,"").toLowerCase()){stage=r?.stage || stage;failure(r?.error||'Kelebek kuyruğu görevi onaylamadı.');return;}
        if(managed){note.textContent='Kelebek devraldı. Sekmeyi kapatabilirsiniz.';monitor(submitted);}else dismiss();
      } catch {stage='Masaüstüne aktarım';failure('Kelebek bağlantısı kesildi.');} finally {send.disabled=false;}
    };
    players.set(video,{root,reset});void restoreJob();
    layout();
  }
  function layout() {
    for(const [v,{root}] of players) {
      if (!v.isConnected) {players.get(v).reset();root.remove();players.delete(v);continue;}
      const r=v.getBoundingClientRect(), fs=document.fullscreenElement;
      const hidden=dismissed || (prefs.small && (r.width<180 || r.height<95)) ||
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
  addEventListener('pagehide',()=>{for(const player of players.values())player.reset();});
  addEventListener('scroll',layout,true);
  let page=route();
  setInterval(()=>{if(page!==route()){page=route();for(const p of players.values())p.reset();if(topFrame){setVisibility(false);if((typeof window!=="undefined" && window.frames.length))void relay('overlay-reset');}}layout();},500);
})();

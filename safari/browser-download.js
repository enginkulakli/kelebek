// Safari-only, opt-in VOD acquisition. Cross-origin media requires a browser-filtered CORS response.
const browserMedia = (() => {
  const origin = location.origin;
  const fail = (message,reason,http) => { throw Object.assign(Error(message),{reason,http}); };
  async function during(phase, action) {
    try{return await action();}
    catch(error){throw Object.assign(error,{phase:error.phase || phase});}
  }
  function link(value, base, entry=false) {
    const url = new URL(value, base);
    if (!/^https?:$/.test(url.protocol) || url.username || url.password)
      fail('Medya adresi geçerli bir HTTP veya HTTPS kaynağı değil.','unsupported');
    if(entry && url.origin!==origin)
      fail('Ana manifest bu oynatıcıyla aynı origin üzerinde değil.','cross-origin');
    if(new URL(base).protocol==='https:' && url.protocol!=='https:')
      fail('Medya isteği güvenli bağlantıdan HTTP’ye geçemez.','unsupported');
    return url.href;
  }
  async function request(url, signal, range, revalidate=false) {
    const crossOrigin=new URL(url).origin!==origin;
    const deadline=globalThis.AbortSignal?.timeout?.(45000);
    const stop=deadline && AbortSignal.any ? AbortSignal.any([signal,deadline]) : signal;
    const options={signal:stop,mode:'cors',credentials:'omit',redirect:'error',referrerPolicy:'strict-origin-when-cross-origin',
      headers:range ? {Range:`bytes=${range.start}-${range.end}`} : undefined};
    if(revalidate)options.cache='no-cache';
    const fetchMedia=async()=>{
      let response;
      try{response=await fetch(url,options);}
      catch{
        if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
        if(crossOrigin)fail('Safari bu origin’den okunabilir bir yanıt alamadı. CORS, yönlendirme veya ağ hatası olabilir.','cors-or-network');
        fail('Safari medya isteğini tamamlayamadı. Yönlendirme veya bağlantı hatası olabilir.','network');
      }
      if(crossOrigin && response.type!=='cors'){
        await response.body?.cancel();
        fail('Bu origin için Safari CORS iznini doğrulamadı.','cors-not-verified');
      }
      return response;
    };
    let response=await fetchMedia();
    if(!revalidate && [408,502,503,504].includes(response.status)){
      await response.body?.cancel();
      await new Promise(resolve=>setTimeout(resolve,300));
      response=await fetchMedia();
    }
    if (response.status !== (range ? 206 : 200)) {
      await response.body?.cancel();
      fail('Medya isteği başarısız (HTTP '+response.status+').','http',response.status);
    }
    const actual=range && response.headers.get('Content-Range')?.match(/^bytes (\d+)-(\d+)\/(\d+)$/);
    if (range && (!actual || Number(actual[1])!==range.start || Number(actual[2])!==range.end ||
                  Number(actual[3])<=range.end)) {
      await response.body?.cancel();
      fail('Sunucu istenen bayt aralığını doğrulamadı.','range');
    }
    return response;
  }
  async function playlist(url, signal, revalidate=false) {
    const response = await request(url,signal,null,revalidate).catch(error=>{error.requestUrl=url;throw error;});
    const reader=response.body.getReader(), decoder=new TextDecoder();
    let size=0, text='';
    try {
      while(true) {
        const {done,value}=await reader.read();
        if(done)break;
        size+=value.length;
        if(size>1024*1024)fail('Playlist boyutu sınırı aşıldı.');
        text+=decoder.decode(value,{stream:true});
      }
    } finally {await reader.cancel().catch(()=>{});}
    const lines=(text+decoder.decode()).split(/\r?\n/).map(x=>x.trim()).filter(Boolean);
    if(lines[0]!=='#EXTM3U')fail('Geçerli bir HLS manifesti alınamadı.');
    if(lines.some(x=>/^#EXT-X-(?:SESSION-KEY|KEY)(?=:|$)/i.test(x) && !/^#EXT-X-KEY:METHOD=NONE$/i.test(x)))
      fail('Şifreli HLS bu deneyde desteklenmiyor.','drm');
    return lines;
  }
  const attrs = line => Object.fromEntries([...line.matchAll(/([A-Z0-9-]+)=("[^"]*"|[^,]+)/g)]
    .map(([,key,val])=>[key,val.replace(/^"|"$/g,'')]));
  const isTurkish=track=>/^(tr|tur)(-|$)/i.test(track?.LANGUAGE||'');
  async function formats(raw, signal, revalidate=false) {
    const url=link(raw,location.href,true), lines=await playlist(url,signal,revalidate), choices=[];
    const children=new Set();
    const groups=lines.filter(x=>x.startsWith('#EXT-X-MEDIA:')).map(attrs).filter(x=>x.TYPE==='AUDIO');
    for(const group of groups)if(group.URI)children.add(link(group.URI,url));
    for(let i=0;i<lines.length;i++){
      if(!lines[i].startsWith('#EXT-X-STREAM-INF:'))continue;
      const a=attrs(lines[i]);
      if(!lines[i+1] || lines[i+1].startsWith('#'))fail('HLS varyantı eksik.');
      const audio=groups.filter(x=>x['GROUP-ID']===a.AUDIO);
      const video=link(lines[i+1],url);
      children.add(video);
      if(a.AUDIO && !audio.length)continue;
      if(!a.RESOLUTION && a.CODECS && /^(mp4a|ac-3|ec-3|opus|flac)/i.test(a.CODECS) && !a.CODECS.includes(','))continue;
      // Stay inside this variant's group. Prefer an explicitly labelled Turkish
      // rendition, then the declared default. Never substitute another language on failure.
      const turkish=audio.filter(isTurkish);
      const pool=turkish.length?turkish:audio;
      const track=pool.find(x=>x.DEFAULT==='YES') || pool[0];
      const part=a.RESOLUTION?.match(/^(\d+)x(\d+)$/);
      const expectsAudio=!!a.AUDIO || /(?:^|,\s*)(?:mp4a|ac-3|ec-3|opus|flac|aac)/i.test(a.CODECS||'');
      choices.push({video, audio:track?.URI?link(track.URI,url):null,expectsAudio,
                    turkish:isTurkish(track),width:Number(part?.[1]||0),
                    height:Number(part?.[2]||0), bandwidth:Number(a.BANDWIDTH)||0});
    }
    choices.sort((a,b)=>b.height-a.height || Number(b.turkish)-Number(a.turkish) || b.bandwidth-a.bandwidth);
    const unique=choices.filter((x,i)=>!choices.slice(0,i).some(y=>x.height && x.height===y.height));
    if(!unique.length && children.size)fail('Ana listede uygun görüntü ve ses grubu bulunamadı.','format');
    return {choices:unique.length?unique:[{video:url}],children,
      snapshot:lines.includes('#EXT-X-ENDLIST') && !unique.length ? {lines,at:Date.now()} : undefined};
  }

  async function discover(urls,explicit,signal,observations=[]){
    async function read(url,index,revalidate=false){
      try{return {url,index,...await during('qualityManifest',()=>formats(url,signal,revalidate))};}
      catch(error){return {url,index,error};}
    }
    const entries=await Promise.all(urls.map((url,index)=>read(url,index)));
    // A successful player GET followed by a 404 can be transient. Revalidate
    // only that exact same-frame URL, once, in playback order. Do not replay
    // credentials, change signed queries or retry denied requests or segments.
    const recent=new Map();
    for(const item of observations){
      const age=Date.now()/1000-item.at;
      if(item.method==='network' && item.http===200 && age>=0 && age<30)
        recent.set(item.url,item.at);
    }
    const missed=entries.filter(e=>e.error?.http===404 && recent.has(e.url))
      .sort((a,b)=>recent.get(a.url)-recent.get(b.url));
    if(missed.length){
      await new Promise(resolve=>setTimeout(resolve,400));
      for(const {url,index} of missed){
        if(signal.aborted || Date.now()/1000-recent.get(url)>=30)break;
        entries[index]=await read(url,index,true);
      }
    }
    // Reuse only the immutable VOD read in this discovery, keyed by its full URL.
    const observed=new Map(entries.filter(e=>e.snapshot).map(e=>[e.url,e.snapshot]));
    for(const entry of entries)for(const choice of entry.choices||[])
      choice.snapshots=[observed.get(choice.video),observed.get(choice.audio)];
    // Only exact playlist references establish parentage. Keep signed queries intact.
    const roots=entries.filter(item=>!entries.some(other=>other.children?.has(item.url)));
    const related=roots.filter(item=>item.url===explicit || item.children?.has(explicit));
    if(related.length)return related;
    if(explicit)return entries.filter(item=>item.url===explicit);
    return roots.length ? roots : entries;
  }
  function byteRange(text, previous, url) {
    if(!text)return null;
    const match=text.match(/^(\d+)(?:@(\d+))?$/);
    if(!match || (!match[2] && previous?.url!==url))fail('Belirsiz HLS bayt aralığı.');
    const size=Number(match[1]), start=match[2]?Number(match[2]):previous.end+1, end=start+size-1;
    if(size<=0 || !Number.isSafeInteger(end))fail('Geçersiz HLS bayt aralığı.');
    return {start,end,url};
  }
  async function plan(url,signal,snapshot) {
    const lines=snapshot && Date.now()-snapshot.at<30000 ? snapshot.lines : await playlist(url,signal);
    if(!lines.includes('#EXT-X-ENDLIST') || lines.some(x=>/^#EXT-X-(?:DISCONTINUITY(?=:|$)|GAP|PART:|I-FRAMES-ONLY)/.test(x)))
      fail('Yalnızca sonlu ve kesintisiz HLS listeleri destekleniyor.','unsupported');
    const parts=[],ends=[];let init=null, pendingDuration=false, rangeText=null, previous=null, duration=0;
    for(const line of lines){
      if(line.startsWith('#EXT-X-MAP:')){
        const a=attrs(line);
        if(!a.URI)fail('HLS başlangıç adresi eksik.','format');
        const original=link(a.URI,url);
        const range=byteRange(a.BYTERANGE,null,original);
        if(init || parts.length)fail('Değişen HLS başlangıç segmenti desteklenmiyor.');
        init={url:original,range}; parts.push(init);
      }else if(line.startsWith('#EXTINF:')){
        const seconds=Number(line.slice(8).split(',')[0]);
        if(pendingDuration || !Number.isFinite(seconds) || seconds<=0)fail('Geçersiz HLS parça süresi.','format');
        duration+=seconds;ends.push(duration);
        pendingDuration=true;
      }
      else if(line.startsWith('#EXT-X-BYTERANGE:'))rangeText=line.slice('#EXT-X-BYTERANGE:'.length);
      else if(!line.startsWith('#')){
        if(!pendingDuration)fail('Medya segmentinin süresi eksik.');
        const target=link(line,url), range=byteRange(rangeText,previous,target);
        parts.push({url:target,range});pendingDuration=false;rangeText=null;previous=range;
      }
    }
    if(pendingDuration || parts.length<=(init?1:0) || parts.length>10000 ||
       new Set(parts.map(p=>JSON.stringify(p))).size!==parts.length)fail('HLS segment listesi eksik veya tekrarlı.');
    return {parts,duration,ends,extension:init?'mp4':'ts'};
  }
  // An anomalous final EXTINF is not evidence of extra samples. Only defer
  // a decision when both timelines agreed up to the last segment and the
  // player independently corroborates the video. The host checks all media.
  function isolatedAudioTail(video,audio,playerDuration){
    const n=video.ends.length;
    return n>=2 && audio.ends.length===n && audio.duration>video.duration &&
      Number.isFinite(playerDuration) && Math.abs(playerDuration-video.duration)<=0.5 &&
      video.ends.slice(0,-1).every((end,i)=>Math.abs(end-audio.ends[i])<=0.25);
  }
  // The outbox contains only controlled enums, counters and anonymous IDs.
  // Never persist the live trace batch, which can contain signed media URLs.
  async function reportFailure(jobId,traceSession,event,events) {
    if(!traceSession)return;
    const key='hlsFailure:'+jobId+':'+event.at+':'+(event.candidateIndex||0);
    const {at,stage,reason,requestStage,blockIndex,segmentIndex,track,candidateIndex,height,http}=event;
    const safe={at,stage,reason,requestStage,blockIndex,segmentIndex,track,candidateIndex,height,http,
      observer:'browserAcquisition',media:'HLS',result:'fail'};
    try {
      await browser.storage.local.set({[key]:{jobId,traceSession,event:safe}});
    } catch { /* Still attempt live delivery when storage is unavailable. */ }
    const first=new TextEncoder().encode(JSON.stringify(event)).length<12000?event:safe;
    const result=await browser.runtime.sendMessage({action:'trace',jobId,traceSession,events:[first,...events]});
    if(result?.ok)await browser.storage.local.remove(key);
  }
  async function transfer(jobId, choice, signal, progress, record=()=>{}) {
    let tracks;
    try {
      tracks=await Promise.all([choice.video,choice.audio].filter(Boolean).map((url,i)=>during(i?'audioPlaylist':'videoPlaylist',()=>plan(url,signal,choice.snapshots?.[i]))));
      const duration=tracks[0].duration;
      if(tracks[1] && Math.abs(duration-tracks[1].duration)>0.75 &&
         !isolatedAudioTail(tracks[0],tracks[1],choice.playerDuration))
        await during('audioPlaylist',()=>fail('Ses ve görüntü listelerinin süreleri uyuşmuyor.','partial'));
      if(choice.playerDuration && Math.abs(duration-choice.playerDuration)>Math.max(1,Math.min(3,duration*0.002)))
        fail('Kaynak süresi oynatılan videoyla uyuşmuyor. Lütfen oynatıcıyı kontrol edin.','format');
    } catch(error){
      error.phase ||= 'videoPlaylist';
      if(!signal.aborted)record(error);
      throw error;
    }
    const total=tracks.reduce((n,t)=>n+t.parts.length,0);
    let complete=0, index=0, bytes=0;
    const relay=(action,fields={})=>during({begin:'nativeBegin',chunk:'nativeChunk',commit:'nativeCommit',abort:'nativeAbort'}[action],async()=>{
      let result;
      try {result=await browser.runtime.sendMessage({action:'browser-hls-'+action,jobId,...fields});}
      catch {fail('Safari uzantısıyla iletişim kesildi.','content-message');}
      if(!result?.ok)fail(result?.error || 'Kelebek aktarımı onaylamadı.',result?.reason || 'no-ack');
      if(typeof result.jobId!=='string' || result.jobId.toLowerCase()!==jobId.toLowerCase())
        fail('Kelebek farklı bir işlem kimliği döndürdü.','invalid-response');
      return result;
    });
    if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
    try {
      await relay('begin',{tracks:tracks.map(t=>t.extension),duration:tracks[0].duration,height:choice.height||0,
        width:choice.width||0,turkish:choice.turkish===true,
        expectsAudio:!!choice.expectsAudio || tracks.length===2});
      for(const [track,{parts,extension}] of tracks.entries()){
        for(const [partIndex,part] of parts.entries()){
          if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
          const phase=partIndex===0 && extension==='mp4'?'initSegment':'mediaSegment';
          const response=await during(phase,()=>request(part.url,signal,part.range)).catch(error=>{
            throw Object.assign(error,{requestUrl:part.url,track,segmentIndex:partIndex});
          });
          const reader=response.body.getReader();
          // HTTP readers can yield very small slices. Pack them into bounded
          // blocks, keeping a single unacknowledged block and never crossing parts.
          let size=0,used=0;
          const block=new Uint8Array(65536);
          async function flush(){
            if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
            try {await relay('chunk',{track,index,data:btoa(String.fromCharCode(...block.subarray(0,used)))});}
            catch(error){throw Object.assign(error,{track,segmentIndex:partIndex,blockIndex:index});}
            index++;
            size+=used;bytes+=used;used=0;
            progress(complete,total,bytes);
          }
          try {
            while(true){
              const {done,value}=await during(phase,()=>reader.read());
              if(done)break;
              for(let offset=0;offset<value.length;){
                const take=Math.min(value.length-offset,block.length-used);
                block.set(value.subarray(offset,offset+take),used);
                used+=take;offset+=take;
                if(used===block.length)await flush();
              }
            }
            if(used)await flush();
          }finally{await reader.cancel().catch(()=>{});}
          const length=part.range?part.range.end-part.range.start+1:Number(response.headers.get('Content-Length'));
          if(!size || (length>0 && length!==size))throw Object.assign(Error('Eksik medya segmenti alındı.'),{phase,reason:'partial'});
          progress(++complete,total,bytes);
        }
      }
      if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
      return await relay('commit',{index});
    } catch(error){
      if(!signal.aborted)record(error);
      // A rejected duplicate begin must never cancel the original owner.
      if(error.phase==='nativeBegin' && ['duplicate-job','busy','invalid-tracks','storage'].includes(error.reason))
        throw error;
      try {
        const reply=await relay('abort');
        if(reply.committed)return reply;
      } catch(abortError) {
        if(signal.aborted)record(abortError);
        // Retry cleanup only. Never replay media or enqueue a second job.
        try {await browser.storage.local.set({['hlsAbort:'+jobId]:Date.now()});} catch {}
        if(error.phase==='nativeCommit')error.uncertain=true;
      }
      throw error;
    }
  }
  return {discover,formats:(url,signal)=>during('qualityManifest',async()=>(await formats(url,signal)).choices),transfer,reportFailure,sameOrigin:url=>{try{return link(url,location.href,true)===url;}catch{return false;}}};
})();

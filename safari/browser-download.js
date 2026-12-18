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
  async function request(url, signal, range) {
    const crossOrigin=new URL(url).origin!==origin;
    const options={signal,mode:'cors',credentials:'omit',redirect:'error',referrerPolicy:'strict-origin-when-cross-origin',
      headers:range ? {Range:`bytes=${range.start}-${range.end}`} : undefined};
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
    if([408,502,503,504].includes(response.status)){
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
  async function playlist(url, signal) {
    const response = await request(url,signal);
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
    if(lines.some(x=>/^#EXT-X-(?:SESSION-KEY|KEY)(?=[:$])/i.test(x) && !/^#EXT-X-KEY:METHOD=NONE$/i.test(x)))
      fail('Şifreli HLS bu deneyde desteklenmiyor.','drm');
    return lines;
  }
  const attrs = line => Object.fromEntries([...line.matchAll(/([A-Z0-9-]+)=("[^"]*"|[^,]+)/g)]
    .map(([,key,val])=>[key,val.replace(/^"|"$/g,'')]));
  async function formats(raw, signal) {
    const url=link(raw,location.href,true), lines=await playlist(url,signal), choices=[];
    for(let i=0;i<lines.length;i++){
      if(!lines[i].startsWith('#EXT-X-STREAM-INF:'))continue;
      const a=attrs(lines[i]);
      if(!lines[i+1] || lines[i+1].startsWith('#'))fail('HLS varyantı eksik.');
      const audio=lines.filter(x=>x.startsWith('#EXT-X-MEDIA:')).map(attrs)
        .filter(x=>x.TYPE==='AUDIO' && x['GROUP-ID']===a.AUDIO);
      const track=audio.find(x=>x.DEFAULT==='YES') || audio[0];
      const part=a.RESOLUTION?.match(/x(\d+)$/);
      choices.push({video:link(lines[i+1],url), audio:track?.URI?link(track.URI,url):null,
                    height:Number(part?.[1]||0), bandwidth:Number(a.BANDWIDTH)||0});
    }
    choices.sort((a,b)=>b.height-a.height || b.bandwidth-a.bandwidth);
    const unique=choices.filter((x,i)=>!choices.slice(0,i).some(y=>x.height && x.height===y.height));
    return unique.length?unique:[{video:url}];
  }
  function byteRange(text, previous, url) {
    if(!text)return null;
    const match=text.match(/^(\d+)(?:@(\d+))?$/);
    if(!match || (!match[2] && previous?.url!==url))fail('Belirsiz HLS bayt aralığı.');
    const size=Number(match[1]), start=match[2]?Number(match[2]):previous.end+1, end=start+size-1;
    if(size<=0 || !Number.isSafeInteger(end))fail('Geçersiz HLS bayt aralığı.');
    return {start,end,url};
  }
  async function plan(url,signal) {
    const lines=await playlist(url,signal);
    if(!lines.includes('#EXT-X-ENDLIST') || lines.some(x=>/^#EXT-X-(?:DISCONTINUITY(?=[:$])|GAP|PART:|I-FRAMES-ONLY)/.test(x)))
      fail('Yalnızca sonlu ve kesintisiz HLS listeleri destekleniyor.','unsupported');
    const parts=[];let init=null, pendingDuration=false, rangeText=null, previous=null;
    for(const line of lines){
      if(line.startsWith('#EXT-X-MAP:')){
        const a=attrs(line), original=link(a.URI,url);
        const range=byteRange(a.BYTERANGE,null,original);
        if(init || parts.length)fail('Değişen HLS başlangıç segmenti desteklenmiyor.');
        init={url:original,range}; parts.push(init);
      }else if(line.startsWith('#EXTINF:'))pendingDuration=true;
      else if(line.startsWith('#EXT-X-BYTERANGE:'))rangeText=line.slice('#EXT-X-BYTERANGE:'.length);
      else if(!line.startsWith('#')){
        if(!pendingDuration)fail('Medya segmentinin süresi eksik.');
        const target=link(line,url), range=byteRange(rangeText,previous,target);
        parts.push({url:target,range});pendingDuration=false;rangeText=null;previous=range;
      }
    }
    if(pendingDuration || parts.length<=(init?1:0) || parts.length>10000 ||
       new Set(parts.map(p=>JSON.stringify(p))).size!==parts.length)fail('HLS segment listesi eksik veya tekrarlı.');
    return {parts, extension:init?'mp4':'ts'};
  }
  // The outbox contains only controlled enums, counters and anonymous IDs.
  // Never persist the live trace batch, which can contain signed media URLs.
  async function reportFailure(jobId,traceSession,event,events) {
    if(!traceSession)return;
    const key='hlsFailure:'+jobId+':'+event.at;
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
      tracks=await Promise.all([choice.video,choice.audio].filter(Boolean).map((url,i)=>during(i?'audioPlaylist':'videoPlaylist',()=>plan(url,signal))));
    } catch(error){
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
      await relay('begin',{tracks:tracks.map(t=>t.extension)});
      for(const [track,{parts,extension}] of tracks.entries()){
        for(const [partIndex,part] of parts.entries()){
          if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
          const phase=partIndex===0 && extension==='mp4'?'initSegment':'mediaSegment';
          const response=await during(phase,()=>request(part.url,signal,part.range)), reader=response.body.getReader();
          let size=0;
          try {
            while(true){
              const {done,value}=await during(phase,()=>reader.read());
              if(done)break;
              for(let offset=0;offset<value.length;offset+=65536){
                const data=value.subarray(offset,offset+65536);
                if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
                try {await relay('chunk',{track,index,data:btoa(String.fromCharCode(...data))});}
                catch(error){throw Object.assign(error,{track,segmentIndex:partIndex,blockIndex:index});}
                index++;
                size+=data.length;bytes+=data.length;
                progress(complete,total,bytes);
              }
            }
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
  return {formats:(url,signal)=>during('qualityManifest',()=>formats(url,signal)),transfer,reportFailure,sameOrigin:url=>{try{return link(url,location.href,true)===url;}catch{return false;}}};
})();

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
  async function request(url, signal, range, revalidate=false, idleManaged=false) {
    const crossOrigin=new URL(url).origin!==origin;
    const deadline=!idleManaged && globalThis.AbortSignal?.timeout?.(45000);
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
  const maxMP4Bytes=8*1024**3;
  // For a complete HTTP 200 with no declared length, verify top-level box
  // boundaries as the body streams. Never infer completeness from EOF alone.
  // The host still checks all audio/video timestamps against the player.
  function mp4Boxes(){
    const header=new Uint8Array(16), view=new DataView(header.buffer);
    let used=0,need=8,left=0,moov=false,mdat=false;
    const invalid=()=>fail('MP4 kutusu eksik veya uzunluğu doğrulanamadı.','partial',200);
    return {
      push(bytes){
        for(let offset=0;offset<bytes.length;){
          if(left){
            const n=Math.min(left,bytes.length-offset);
            left-=n;offset+=n;continue;
          }
          const take=Math.min(need-used,bytes.length-offset);
          header.set(bytes.subarray(offset,offset+take),used);
          used+=take;offset+=take;
          if(used!==need)continue;
          let length=view.getUint32(0);
          if(length===1){
            if(need===8){need=16;continue;}
            length=view.getUint32(8)*2**32+view.getUint32(12);
          }
          // A zero-sized box extends to EOF and cannot prove its own length.
          if(length<need || length>maxMP4Bytes)invalid();
          left=length-need;
          if(left && view.getUint32(4)===0x6d6f6f76)moov=true;
          if(left && view.getUint32(4)===0x6d646174)mdat=true;
          used=0;need=8;
        }
      },
      finish(){if(used || left || !moov || !mdat)invalid();}
    };
  }
  // A progressive MP4 is a single resource, not an HLS playlist. Only
  // accept browser-readable data. Never copy credentials or follow redirects.
  // The timeout covers idle time, not the length of a large download.
  async function mp4Response(part,signal,whole=false){
    const controller=new AbortController();
    let timer;
    const reset=()=>{
      clearTimeout(timer);
      timer=setTimeout(()=>controller.abort(),45000);
    };
    const stop=()=>controller.abort();
    const close=()=>{
      clearTimeout(timer);
      signal.removeEventListener('abort',stop);
      stop();
    };
    if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
    signal.addEventListener('abort',stop,{once:true});
    reset();
    try{
      const response=await fetch(part.url,{mode:'cors',credentials:'omit',redirect:'error',
        referrerPolicy:'strict-origin-when-cross-origin',signal:controller.signal,
        headers:whole?undefined:{Range:'bytes='+part.start+'-'},cache:whole?'no-store':'default'});
      if(new URL(part.url).origin!==origin && response.type!=='cors')
        fail('Safari bu MP4 için CORS izni vermedi.','cors-not-verified');
      if(![200,206].includes(response.status))
        fail('MP4 isteği başarısız (HTTP '+response.status+').','http',response.status);
      const get=name=>response.headers.get(name);
      if(!response.body || !/^(video\/mp4|application\/octet-stream)(?:;|$)/i.test(get('Content-Type')||'') ||
          (get('Content-Encoding') && get('Content-Encoding')!=='identity'))
        fail('Geçerli MP4 yanıtı alınamadı.','format');
      // A browser-readable 206 may hide Content-Range under CORS. Discard
      // that response before sending any bytes. Request the exact same URL
      // once as a whole file. Never retry an HTTP denial or a later range.
      if(response.status===206 && !part.start && !whole && get('Content-Range')===null){
        close();
        await response.body.cancel().catch(()=>{});
        return mp4Response(part,signal,true);
      }
      const length=Number(get('Content-Length'));
      let size=length,total=length;
      if(response.status===206){
        const range=get('Content-Range')?.trim().match(/^bytes +([0-9]+)-([0-9]+)\/([0-9]+)$/i);
        if(whole || !range || Number(range[1])!==part.start)
          fail('MP4 bayt aralığı doğrulanamadı.','range',206);
        size=Number(range[2])-part.start+1;
        total=Number(range[3]);
      }else if(part.start!==0 || get('Content-Range')){
        fail('Sunucu MP4 aralığını değiştirdi.','range',200);
      }
      if(response.status===200 && get('Content-Length')===null){
        clearTimeout(timer);
        return {response,size:null,total:null,boxes:mp4Boxes(),reset,idle:()=>clearTimeout(timer),close};
      }
      if(!Number.isSafeInteger(total) || total<=0 || total>maxMP4Bytes ||
         !Number.isSafeInteger(size) || size<1 || part.start+size>total ||
         (get('Content-Length')!==null && length!==size))
        fail('MP4 dosya boyutu veya aralığı geçersiz.','range',response.status);
      const etag=get('ETag');
      if(part.start && (etag!==part.etag || total!==part.total))
        fail('MP4 aktarım sırasında değişti.','partial');
      const next=part.start+size;
      // A server may cap a single range. Never concatenate two different
      // resources. Require a strong validator on every response in that case.
      if(next<total && (!/^"[^"]+"$/.test(etag||'') || size<65536))
        fail('Kısmi MP4 yanıtının devamı doğrulanamadı.','partial');
      clearTimeout(timer);
      return {response,size,total,reset,idle:()=>clearTimeout(timer),close,
        next:next<total?{...part,start:next,total,etag}:null};
    }catch(e){
      close();
      if(e.reason)throw e;
      if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
      fail('Safari MP4 yanıtını okuyamadı. Ağ veya CORS iznini kontrol edin.','cors-or-network');
    }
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
  async function formats(raw, signal, revalidate=false, currentMedia=null) {
    // iOS passes exact HTTPS media URLs observed in the active frame.
    // request() still requires a credential-free, browser-verified CORS response.
    const url=link(raw,location.href,!currentMedia?.has(raw) || !/^https:\/\//i.test(raw)), lines=await playlist(url,signal,revalidate), choices=[];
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
      choices.push({video, nativeMaster:url, nativeAudio:track?.LANGUAGE, audio:track?.URI?link(track.URI,url):null,expectsAudio,
                    turkish:isTurkish(track),width:Number(part?.[1]||0),
                    height:Number(part?.[2]||0), bandwidth:Number(a.BANDWIDTH)||0});
    }
    choices.sort((a,b)=>b.height-a.height || Number(b.turkish)-Number(a.turkish) || b.bandwidth-a.bandwidth);
    const unique=choices.filter((x,i)=>!choices.slice(0,i).some(y=>x.height && x.height===y.height));
    if(!unique.length && children.size)fail('Ana listede uygun görüntü ve ses grubu bulunamadı.','format');
    return {choices:unique.length?unique:[{video:url}],children,
      snapshot:lines.includes('#EXT-X-ENDLIST') && !unique.length ? {lines,at:Date.now()} : undefined};
  }

  async function discover(urls,explicit,signal,observations=[],currentMedia=null){
    async function read(url,index,revalidate=false){
      try{return {url,index,...await during('qualityManifest',()=>formats(url,signal,revalidate,currentMedia))};}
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
  // Some VODs contain a single anomalous final EXTINF. Let the host
  // check decoded samples against the independently confirmed video.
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
      observer:'browserAcquisition',media:event.media==='MP4'?'MP4':'HLS',result:'fail'};
    for(const name of ['videoMs','audioMs','playerMs','videoParts','audioParts'])
      if(Number.isSafeInteger(event[name]))safe[name]=event[name];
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
      if(choice.directMP4){
        if(!Number.isFinite(choice.playerDuration) || choice.playerDuration<=0)
          fail('Oynatıcı video süresini doğrulamadı.','format');
        const url=link(choice.video,location.href);
        tracks=[{extension:'mp4',duration:choice.playerDuration,parts:[{url,start:0,mp4:true}]}];
      }else tracks=await Promise.all([choice.video,choice.audio].filter(Boolean).map((url,i)=>during(i?'audioPlaylist':'videoPlaylist',()=>plan(url,signal,choice.snapshots?.[i]))));
      const duration=tracks[0].duration;
      if(tracks[1] && Math.abs(duration-tracks[1].duration)>0.75 &&
         !isolatedAudioTail(tracks[0],tracks[1],choice.playerDuration)){
        // VOD renditions can have different segment boundaries. Defer small
        // playlist-only discrepancies to full frame verification when the
        // player independently agrees with this particular video rendition.
        const delta=tracks[1].duration-duration;
        if(!Number.isFinite(choice.playerDuration) || Math.abs(choice.playerDuration-duration)>0.5 ||
           Math.abs(delta)>Math.min(30,duration*0.02))
          await during('audioPlaylist',()=>fail('Ses ve görüntü listeleri arasında '+Math.abs(delta).toFixed(2)+' sn fark var. Eşleşme doğrulanamadı.','partial'));
      }
      if(choice.playerDuration && Math.abs(duration-choice.playerDuration)>Math.max(1,Math.min(3,duration*0.002)))
        fail('Kaynak süresi oynatılan videoyla uyuşmuyor. Lütfen oynatıcıyı kontrol edin.','format');
    } catch(error){
      error.phase ||= choice.directMP4?'directMP4':'videoPlaylist';
      if(tracks?.length===2){
        error.videoMs=Math.round(tracks[0].duration*1000);
        error.audioMs=Math.round(tracks[1].duration*1000);
        if(Number.isFinite(choice.playerDuration))error.playerMs=Math.round(choice.playerDuration*1000);
        error.videoParts=tracks[0].ends.length;
        error.audioParts=tracks[1].ends.length;
      }
      if(!signal.aborted)record(error);
      throw error;
    }
    const total=tracks.reduce((n,t)=>n+t.parts.length,0);
    let complete=0, index=0, bytes=0;
    let lifetime;
    const checkpoint=async()=>{
      while(choice.paused?.() && !signal.aborted)await new Promise(resolve=>setTimeout(resolve,150));
      if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
    };
    const relay=(action,fields={})=>during({begin:'nativeBegin',chunk:'nativeChunk',commit:'nativeCommit',abort:'nativeAbort'}[action],async()=>{
      let result;
      // Release races a new click when a frame closes. Retry only an
      // explicit capacity refusal, never a lost or ambiguous begin reply.
      const replay=action==='chunk' && choice.retryChunkAck===true;
      for(const delay of action==='begin'?[0,350,1000,2000]:replay?[0,300,900,2000]:[0]){
        if(delay){
          await new Promise(resolve=>setTimeout(resolve,delay));
          if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
        }
        try {result=await browser.runtime.sendMessage({action:'browser-hls-'+action,jobId,...fields});}
        catch {
          if(!replay)fail('Safari uzantısıyla iletişim kesildi.','content-message');
          result=null;
        }
        if(replay && result==null)continue;
        if(result?.ok || result?.reason!=='busy')break;
      }
      if(replay && result==null)fail('Safari, '+(fields.index+1)+'. veri bloğunu dört denemede onaylamadı.','no-ack');
      if(!result?.ok)fail(result?.error || 'Kelebek aktarımı onaylamadı.',result?.reason || 'no-ack');
      if(typeof result.jobId!=='string' || result.jobId.toLowerCase()!==jobId.toLowerCase())
        fail('Kelebek farklı bir işlem kimliği döndürdü.','invalid-response');
      return result;
    });
    if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
    try {
      if(choice.handoff){
        const plan=tracks.map((t,i)=>({...(i===0 && (choice.iosNative || choice.desktopPlan) ? {
          playlist:choice.nativeMaster||choice.video,language:choice.nativeAudio,expectsAudio:!!choice.expectsAudio
        }:{}),ts:t.extension==='ts',urls:t.parts.map(p=>p.url),
          ranges:t.parts.map(p=>p.range?{start:p.range.start,end:p.range.end}:null)}));
        const bytes=new TextEncoder().encode(JSON.stringify(plan));
        const hosts=new Map();
        for(const t of tracks)for(const p of t.parts){
          const u=new URL(p.url);
          if(u.origin!==origin && !hosts.has(u.origin))hosts.set(u.origin,p);
        }
        // Check a real GET per CDN with browser CORS enforcement. Native checks
        // every response again. No cookies, authorization or redirects.
        // Limit concurrent probes, independently of the number of CDN hosts.
        // Reject oversized plans before starting any extra network requests.
        let reason=bytes.length>8*1024*1024?'Aktarım listesi 8 MB sınırını aşıyor.':
          hosts.size>64?'Yayın 64’ten fazla medya sunucusu kullanıyor.':'';
        const queue=hosts.entries();
        async function probeNext(){
          while(!reason){
            const next=queue.next();
            if(next.done)return;
            const [host,part]=next.value;
            const u=new URL(host);
            if(u.port || !/\.[a-z]{2,}$/i.test(u.hostname) || /\.(local|internal|localhost)$/i.test(u.hostname)){
              reason='Medya sunucusunun adresi uygulamaya aktarılamıyor.';
              return;
            }
            for(let attempt=0;attempt<2;attempt++){
              try{
                const probe=await request(part.url,signal,part.range,attempt===1);
                // The headers already established CORS and the requested range.
                // A WebKit error while discarding the body cannot undo that check.
                try{await probe.body?.cancel()}catch{}
                break;
              }catch(e){
                if(signal.aborted || e.http===401 || e.http===403){reason='Erişim reddedildi.';throw e;}
                if(!attempt && (e.reason==='cors-or-network' || e.http===404)){
                  await new Promise(resolve=>setTimeout(resolve,350));
                  continue;
                }
                reason=e.http?'Sunucu kontrolü HTTP '+e.http+' döndürdü.':
                  e.reason==='range'?'Sunucu parça aralığını doğrulamadı.':'Sunucu erişimi doğrulanamadı.';
                return;
              }
            }
          }
        }
        await Promise.all(Array.from({length:Math.min(3,hosts.size)},probeNext));
        if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
        if(reason){
          choice.handoff=false;
          choice.onBrowserOnly?.(reason);
        }else{
        const accepted=await relay('begin',{plan:true,tracks:['mp4'],duration:tracks[0].duration,height:choice.height||0,
          width:choice.width||0,turkish:choice.turkish===true,expectsAudio:!!choice.expectsAudio || tracks.length===2});
        if(choice.desktopPlan && !accepted.plan)fail('Kelebek uygulamasını güncelleyin.','unsupported');
        for(let n=0;n<bytes.length;n+=49152){
          await checkpoint();
          await relay('chunk',{track:0,index,data:btoa(String.fromCharCode(...bytes.subarray(n,n+49152)))});
          index++;
        }
        await checkpoint();
        return await relay('commit',{index});
        }
      }
      await relay('begin',{tracks:tracks.map(t=>t.extension==='ts' && choice.makeTransmuxer?'mp4':t.extension),duration:tracks[0].duration,height:choice.height||0,
        directMP4:choice.directMP4===true,
        width:choice.width||0,turkish:choice.turkish===true,
        expectsAudio:!!choice.expectsAudio || tracks.length===2});
      choice.started?.();
      try{lifetime=browser.runtime.connect?.({name:'kelebek-transfer:'+jobId});}catch{}
      for(const [track,{parts,extension}] of tracks.entries()){
        const convert=extension==='ts' && choice.makeTransmuxer?.();
        for(const [partIndex,part] of parts.entries()){
          if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
          await checkpoint();
          const phase=part.mp4?'directMP4':partIndex===0 && extension==='mp4'?'initSegment':'mediaSegment';
          let result=await during(phase,()=>part.mp4?mp4Response(part,signal):
            choice.readSegment?choice.readSegment(s=>request(part.url,s,part.range,false,true),signal,part.range,partIndex,checkpoint):
            request(part.url,signal,part.range)).catch(error=>{
            throw Object.assign(error,{requestUrl:part.url,track,segmentIndex:partIndex});
          });
          if(convert)result=await during(phase,()=>convert(result,part.range,signal));
          const file=part.mp4?result:null;
          const reader=(file?file.response:result).body.getReader();
          // HTTP readers can yield very small slices. Pack them into bounded
          // blocks, keeping a single unacknowledged block and never crossing parts.
          let size=0,used=0;
          const block=new Uint8Array(choice.readSegment?196608:65536);
          async function flush(){
            if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
            try {
              let binary='';
              for(let n=0;n<used;n+=16384)binary+=String.fromCharCode(...block.subarray(n,Math.min(n+16384,used)));
              await relay('chunk',{track,index,data:btoa(binary)});
            }
            catch(error){throw Object.assign(error,{track,segmentIndex:partIndex,blockIndex:index});}
            index++;
            size+=used;bytes+=used;used=0;
            if(file)progress(bytes,file.total,bytes);
            else progress(complete,total,bytes);
          }
          try {
            while(true){
              await checkpoint();
              file?.reset();
              const {done,value}=await during(phase,()=>reader.read());
              file?.idle();
              if(done)break;
              if(file && size+used+value.length>(file.size ?? maxMP4Bytes))
                throw Object.assign(Error('MP4 yanıtı beklenen boyutu aştı.'),{phase,reason:'partial'});
              if(file?.boxes)await during(phase,()=>file.boxes.push(value));
              for(let offset=0;offset<value.length;){
                const take=Math.min(value.length-offset,block.length-used);
                block.set(value.subarray(offset,offset+take),used);
                used+=take;offset+=take;
                if(used===block.length)await flush();
              }
            }
            if(file?.boxes)await during(phase,()=>file.boxes.finish());
            if(used)await flush();
          }finally{file?.close();await reader.cancel().catch(()=>{});}
          if(file){
            if((file.size!==null && size!==file.size) || bytes!==part.start+size)
              throw Object.assign(Error('Eksik MP4 yanıtı alındı.'),{phase,reason:'partial'});
            if(file.next)parts.push(file.next);
            continue;
          }
          const length=convert?0:part.range?part.range.end-part.range.start+1:Number(result.headers.get('Content-Length'));
          if(!size || (length>0 && length!==size))throw Object.assign(Error('Eksik medya segmenti alındı.'),{phase,reason:'partial'});
          progress(++complete,total,bytes);
        }
      }
      if(signal.aborted)fail('İndirme iptal edildi.','cancelled');
      await checkpoint();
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
    } finally {
      try{lifetime?.disconnect();}catch{}
    }
  }
  return {discover,formats:(url,signal)=>during('qualityManifest',async()=>(await formats(url,signal)).choices),transfer,reportFailure,sameOrigin:url=>{try{return link(url,location.href,true)===url;}catch{return false;}}};
})();

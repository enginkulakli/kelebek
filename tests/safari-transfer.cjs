// Offline Safari message/diagnostic tests. No network or user storage.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const {randomUUID}=require('node:crypto');
const location=new URL('https://fixture.invalid/');
const session='a'.repeat(20);
const local={pairKey:'fixture'};
let listener, onChange, respond, timer, connectPort;
const removed=[];
const delivered=[];
const browser={
  tabs:{onRemoved:{addListener(fn){removed.push(fn);}}},
  storage:{
    local:{
      get:async()=>({...local}),
      set:async value=>{Object.assign(local,value);onChange(value);},
      remove:async key=>{delete local[key];}
    },
    onChanged:{addListener(fn){onChange=fn;}}
  },
  runtime:{
    onConnect:{addListener(fn){connectPort=fn;}},
    onMessage:{addListener(fn){listener=fn;}},
    sendMessage:m=>listener(m,{tab:{id:1,url:location.href},frameId:2}),
    sendNativeMessage:async(_,envelope)=>respond(envelope.request)
  }
};
const sandbox=vm.createContext({location,browser,URL,TextDecoder,TextEncoder,btoa,clearTimeout,
  setTimeout(fn,ms){if(ms<=500)return setTimeout(fn,0);timer=fn;return 1;},
  fetch:async url=>new Response(url.endsWith('list')?'#EXTM3U\n#EXTINF:1,\npart.ts\n#EXT-X-ENDLIST':'data')
});
for(const file of ['extension/source.js','safari/block-stream.js','safari/background.js','safari/browser-download.js'])
  vm.runInContext(fs.readFileSync(file,'utf8'),sandbox);
const media=vm.runInContext('browserMedia',sandbox);
const recover=vm.runInContext('recoverTransfers',sandbox);
const transfer=(id,controller=new AbortController())=>media.transfer(id,
  {video:location.href+'list'},controller.signal,()=>{});
const ok=m=>({ok:true,jobId:m.jobId.toUpperCase()});
const pending=()=>Object.keys(local).filter(key=>key.startsWith('hlsFailure:'));

async function diagnostics(){
  const id=randomUUID();
  respond=m=>{
    if(m.action==='browser-hls-chunk'||m.action==='trace')throw Error('private');
    return ok(m);
  };
  let failure;
  try{await transfer(id);}catch(error){failure=error;}
  assert.equal(failure.phase,'nativeChunk');
  assert.equal(failure.reason,'native-message');
  assert.doesNotMatch(failure.message,/eşleştir|private/i);
  const event={stage:'bridge',result:'fail',observer:'browserAcquisition',requestStage:failure.phase,
    reason:failure.reason,at:Date.now()/1000,blockIndex:failure.blockIndex,segmentIndex:failure.segmentIndex,
    track:failure.track,url:'https://private.invalid/?token=test',data:'private'};
  await media.reportFailure(id,undefined,event,[]);
  assert.equal(pending().length,0);
  await media.reportFailure(id,session,event,[]);
  assert.equal(pending().length,1);
  assert.doesNotMatch(JSON.stringify(local[pending()[0]]),/private|token|https:/);
  assert.equal(typeof timer,'function');
  respond=m=>m.action==='trace-state'?{enabled:true,session}:{ok:false};
  await recover();
  assert.equal(pending().length,1);
  respond=m=>{
    if(m.action==='trace-state')return {enabled:true,session};
    delivered.push(m);return ok(m);
  };
  await recover();
  await recover();
  assert.equal(pending().length,0);
  assert.equal(delivered.length,1);
  assert.equal(delivered[0].jobId,id);
  const saved=delivered[0].events[0];
  assert.deepEqual([saved.requestStage,saved.reason,saved.blockIndex,saved.segmentIndex,saved.track],
                   ['nativeChunk','native-message',0,0,0]);
  respond=()=>({ok:false});
  await media.reportFailure(id,session,event,[]);
  respond=m=>{assert.equal(m.action,'trace-state');return {enabled:true,session:'b'.repeat(20)};};
  await recover();
  assert.equal(pending().length,0);
  console.log('SAFARI_FIRST_FAILURE_RECOVERY_OK');
}
async function lifecycle(){
  const active=new Set(),committed=new Set();
  const first=randomUUID(),second=randomUUID();
  let disconnected=true;
  respond=m=>{
    if(m.action==='browser-hls-abort'){
      if(disconnected)throw Error('offline');
      active.delete(m.jobId);
      return {...ok(m),committed:committed.has(m.jobId)};
    }
    if(m.action==='browser-hls-begin'){
      assert.equal(active.size,0);
      active.add(m.jobId);
    }
    if(m.action==='browser-hls-chunk' && disconnected)throw Error('offline');
    if(m.action==='browser-hls-commit'){
      active.delete(m.jobId);
      assert(!committed.has(m.jobId));
      committed.add(m.jobId);
      throw Error('lost commit reply');
    }
    return ok(m);
  };
  const errors=[];
  await assert.rejects(media.transfer(first,{video:location.href+'list'},new AbortController().signal,
    ()=>{},err=>errors.push(err)),{phase:'nativeChunk',reason:'native-message'});
  assert.equal(errors.length,1);
  assert(active.has(first));
  assert(local['hlsAbort:'+first]);
  disconnected=false;
  assert.equal((await transfer(second)).committed,true);
  assert.equal(active.size,0);
  assert.equal(committed.size,1);
  assert(!local['hlsAbort:'+first]);
  respond=m=>m.action==='browser-hls-begin'?{ok:true,jobId:randomUUID()}:ok(m);
  await assert.rejects(transfer(randomUUID()),{reason:'invalid-response',phase:'nativeBegin'});
  let aborts=0;
  respond=m=>{
    if(m.action==='browser-hls-abort')aborts++;
    return ok(m);
  };
  const controller=new AbortController();
  await assert.rejects(media.transfer(randomUUID(),{video:location.href+'list'},controller.signal,
    ()=>controller.abort()),{reason:'cancelled'});
  assert.equal(aborts,1);
  console.log('SAFARI_ABORT_AND_COMMIT_RECOVERY_OK');
}
async function ownerLifetime(){
  const active=new Set(),aborted=[],commits=[];
  let blocked=0;
  respond=m=>{
    if(m.action==='browser-hls-begin'){
      if(active.size===2){blocked++;return {reason:'busy'};}
      active.add(m.jobId);
    }
    if(m.action==='browser-hls-abort'){active.delete(m.jobId);aborted.push(m.jobId);}
    if(m.action==='browser-hls-commit'){active.delete(m.jobId);commits.push(m.jobId);}
    return ok(m);
  };
  const sender=tab=>({tab:{id:tab,url:location.href},frameId:2});
  function attach(name,tab){
    let disconnect;
    connectPort({name,sender:sender(tab),onDisconnect:{addListener(fn){disconnect=fn;}}});
    return disconnect;
  }
  const first=randomUUID(),second=randomUUID(),third=randomUUID();
  for(const [id,tab] of [[first,1],[second,2]]){
    await listener({action:'browser-hls-begin',jobId:id,tracks:['mp4']},sender(tab));
  }
  assert.equal(attach('kelebek-transfer:'+first,2),undefined);
  const drop=attach('kelebek-transfer:'+first,1);
  const nativeTimer=sandbox.setTimeout;
  sandbox.setTimeout=(fn,ms)=>ms<=2000?setTimeout(fn,0):nativeTimer(fn,ms);
  await assert.rejects(transfer(randomUUID()),{reason:'busy'});
  assert.equal(blocked,4);
  assert.deepEqual(aborted,[]);
  assert.equal(active.size,2);
  browser.runtime.connect=({name})=>({disconnect:attach(name,1)});
  const original=respond;
  respond=m=>{
    const result=original(m);
    if(result.reason==='busy')drop();
    return result;
  };
  await transfer(third);
  assert.equal(blocked,5);
  assert.deepEqual(aborted,[first]);
  assert.deepEqual(commits,[third]);
  assert.deepEqual([...active],[second]);
  removed.forEach(fn=>fn(2));
  await new Promise(resolve=>setTimeout(resolve,0));
  assert.deepEqual(aborted,[first,second]);
  assert.equal(active.size,0);
  delete browser.runtime.connect;
  sandbox.setTimeout=nativeTimer;
  console.log('SAFARI_OWNER_DISCONNECT_BUSY_RETRY_OK');
}
async function lostBlockAck(){
  const writes=new Map();
  let attempts=0;
  respond=m=>{
    if(m.action==='browser-hls-begin')return {...ok(m),replaySafe:true};
    if(m.action==='browser-hls-chunk'){
      attempts++;
      if(!writes.has(m.index)){writes.set(m.index,m.data);throw Error('ack lost');}
      assert.equal(writes.get(m.index),m.data);
    }
    return ok(m);
  };
  await transfer(randomUUID());
  assert.equal(writes.size,1);
  assert.equal(attempts,2);
  console.log('SAFARI_BLOCK_ACK_RECOVERED_ONCE');
}
async function manifests(){
  const signal=new AbortController().signal;
  let body;
  sandbox.fetch=async()=>new Response(body);
  const url=location.href+'list.m3u8';
  body='#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080,AUDIO="missing"\nv.m3u8';
  await assert.rejects(media.formats(url,signal),{reason:'format'});
  body='#EXTM3U\n#EXT-X-DISCONTINUITY\n#EXTINF:2,\npart.ts\n#EXT-X-ENDLIST';
  await assert.rejects(media.transfer(randomUUID(),{video:url},signal,()=>{}),{reason:'unsupported'});
  body=body.replace('DISCONTINUITY','DISCONTINUITY-SEQUENCE:1');
  respond=m=>ok(m);
  await media.transfer(randomUUID(),{video:url},signal,()=>{});
  console.log('SAFARI_TRACK_AND_DISCONTINUITY_OK');
}
async function transientManifest(){
  const ctrl=new AbortController();
  const urls=['audio','video','master'].map(x=>location.href+x+'.m3u8?sig=a%2Fb');
  const recent=urls.map((url,i)=>({url,method:'network',http:200,at:Date.now()/1000-i-2}));
  const calls=[];
  const lists=['#EXTM3U\n#EXTINF:1,\na.ts\n#EXT-X-ENDLIST',
    '#EXTM3U\n#EXTINF:1,\nv.ts\n#EXT-X-ENDLIST',
    '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="g",LANGUAGE="tr",URI="'+urls[0]+'"\n'+
    '#EXT-X-STREAM-INF:RESOLUTION=1920x1080,AUDIO="g"\n'+urls[1]];
  sandbox.fetch=async (url,options)=>{
    calls.push(url);
    assert.equal(options.credentials,'omit');
    assert.equal(options.redirect,'error');
    assert.equal(options.mode,'cors');
    assert(urls.includes(url));
    return options.cache==='no-cache'?new Response(lists[urls.indexOf(url)]):new Response('',{status:404});
  };
  const result=await media.discover(urls,null,ctrl.signal,recent);
  assert.deepEqual(calls,[...urls,...urls.slice().reverse()]);
  assert.equal(result.length,1);
  const [choice]=result[0].choices;
  assert.equal(choice.audio,urls[0]);
  assert.equal(choice.video,urls[1]);
  assert(choice.turkish && choice.height===1080 && choice.snapshots.every(Boolean));
  for(const [status,observation,expected] of [
    [404,recent[0],2],[404,{...recent[0],at:Date.now()/1000-60},1],
    [404,{...recent[0],url:urls[0]+'2'},1],[404,{...recent[0],method:'timing'},1],
    [401,recent[0],1],[403,recent[0],1],[410,recent[0],1]]){
    let count=0;
    sandbox.fetch=async()=>{count++;return new Response('',{status});};
    const [entry]=await media.discover([urls[0]],null,ctrl.signal,[observation]);
    assert.equal(entry.error.http,status);
    assert.equal(count,expected);
  }
  let requests=0;
  sandbox.fetch=async()=>{requests++;ctrl.abort();return new Response('',{status:404});};
  await media.discover([urls[0]],null,ctrl.signal,recent);
  assert.equal(requests,1);
  console.log('SAFARI_RECENT_GET_404_REVALIDATED_ONCE');
}
async function directMP4(){
  sandbox.AbortController=AbortController;
  const actions=[];
  const original=location.href+'feature.mp4?test=a%2Fb';
  const run=()=>media.transfer(randomUUID(),{directMP4:true,video:original,width:1920,
    height:1080,expectsAudio:true,playerDuration:90},new AbortController().signal,()=>{});
  respond=m=>{actions.push(m.action);return ok(m);};
  const body=new Uint8Array(65536);
  const range=(from,to,total,etag='"v1"')=>new Response(body,{status:206,headers:{
    'Content-Type':'video/mp4','Content-Range':'bytes '+from+'-'+to+'/'+total,'ETag':etag}});
  for(const [why,reply] of [
    ['http',()=>new Response('',{status:403})],
    ['format',()=>new Response('<html>')],
    ['range',()=>range(1,65536,65537)],
    ['partial',()=>range(0,65535,131072,'W/"weak"')],
    ['partial',n=>n===1?range(0,65535,131072):range(65536,131071,131072,'"changed"')],
    ['partial',()=>range(0,65536,65537)],
    ['range',()=>range(0,65535,9*1024**3)]
  ]){
    let requests=0;
    actions.length=0;
    sandbox.fetch=async(url,options)=>{
      assert.equal(url,original);
      assert.equal(options.credentials,'omit');
      assert.equal(options.mode,'cors');
      assert.equal(options.redirect,'error');
      assert.deepEqual(Object.keys(options.headers),['Range']);
      assert.equal(options.headers.Range,requests?'bytes=65536-':'bytes=0-');
      return reply(++requests);
    };
    await assert.rejects(run(),{reason:why,phase:'directMP4'});
    assert(!actions.includes('browser-hls-commit'));
    assert.equal(actions.at(-1),'browser-hls-abort');
    if(why==='http')assert.equal(requests,1);
  }
  sandbox.fetch=async()=>new Response(body,{headers:{'Content-Type':'video/mp4','Content-Length':'65536'}});
  await run();
  assert.equal(actions.at(-1),'browser-hls-commit');
  // Safari can expose an authorized 206 and its length but not Content-Range.
  // Do not enqueue its prefix, or infer the total from that prefix.
  const hidden=()=>new Response(body,{status:206,headers:{'Content-Type':'video/mp4','Content-Length':String(body.length)}});
  const full=()=>new Response(body,{headers:{'Content-Type':'video/mp4','Content-Length':String(body.length)}});
  for(const [response,why] of [[full,null],[hidden,'range'],[()=>new Response('',{status:403}),'http'],
      [()=>new Response(body,{headers:{'Content-Type':'video/mp4','Content-Length':'65537'}}),'partial']]){
    let requests=0;
    actions.length=0;
    sandbox.fetch=async(url,o)=>{
      assert.equal(url,original);
      assert.equal(o.credentials,'omit');
      assert.equal(o.mode,'cors');
      assert.equal(o.redirect,'error');
      assert.equal(o.headers?.Range,requests?undefined:'bytes=0-');
      assert(++requests<=2);
      if(requests===1)return hidden();
      assert(!actions.includes('browser-hls-chunk'));
      return response();
    };
    if(why)await assert.rejects(run(),{reason:why,phase:'directMP4'});
    else await run();
    assert.equal(requests,2);
    assert.equal(actions.includes('browser-hls-commit'),!why);
    assert.equal(actions.at(-1),why?'browser-hls-abort':'browser-hls-commit');
    if(!why)assert.equal(actions.filter(a=>a==='browser-hls-chunk').length,1);
  }
  // A 200 with no Content-Length must contain complete, bounded MP4 boxes.
  const box=(name,n,wide=false)=>Buffer.concat([Buffer.from([0,0,0,wide?1:8+n]),Buffer.from(name),
    wide?Buffer.from([0,0,0,0,0,0,0,16+n]):Buffer.alloc(0),Buffer.alloc(n)]);
  const bytes=Buffer.concat([box('ftyp',8),box('moov',12),box('mdat',64,true)]);
  for(const [data,valid] of [[bytes,true],[bytes.subarray(0,-1),false],[bytes.subarray(0,40),false],
      [box('mdat',20),false],[Buffer.concat([bytes,Buffer.alloc(8)]),false]]){
    actions.length=0;
    sandbox.fetch=async()=>new Response(new ReadableStream({start(c){
      for(const b of data)c.enqueue(new Uint8Array([b]));
      c.close();
    }}),{headers:{'Content-Type':'video/mp4'}});
    if(valid)await run();
    else await assert.rejects(run(),{phase:'directMP4'});
    assert.equal(actions.includes('browser-hls-commit'),valid);
  }
  console.log('SAFARI_MP4_HIDDEN_RANGE_AND_STREAM_OK');
  console.log('SAFARI_DIRECT_MP4_INTEGRITY_OK');
}
async function observedTail(){
  // Reconstruct the measured count, end times and prefix delta without live URLs.
  const signal=new AbortController().signal;
  const list=(name,step,last)=>'#EXTM3U\n'+Array.from({length:1267},(_,i)=>
    '#EXTINF:'+(i===1266?last:step)+',\n'+name+i+'.ts\n').join('')+'#EXT-X-ENDLIST';
  let audio=list('a',(7784.328-6.683+0.1024)/1266,31.125333);
  const video=list('v',(7784.328-6.683)/1266,6.683);
  let begins=0,blocks=0;
  sandbox.fetch=async url=>new Response(url.endsWith('/audio')?audio:url.endsWith('/video')?video:'sample');
  respond=m=>{
    if(m.action==='browser-hls-begin'){begins++;assert(Math.abs(m.duration-7784.328)<0.001);}
    if(m.action==='browser-hls-chunk')blocks++;
    return ok(m);
  };
  const pair={video:location.href+'video',audio:location.href+'audio',playerDuration:7784.328};
  await media.transfer(randomUUID(),pair,signal,()=>{});
  assert.equal(blocks,2534);
  await assert.rejects(media.transfer(randomUUID(),{...pair,playerDuration:null},signal,()=>{}),{reason:'partial'});
  audio=list('a',6.25,31);
  await assert.rejects(media.transfer(randomUUID(),pair,signal,()=>{}),{reason:'partial',phase:'audioPlaylist'});
  assert.equal(begins,1);
  let diagnosis;
  await assert.rejects(media.transfer(randomUUID(),pair,signal,()=>{},e=>diagnosis=e),{reason:'partial'});
  assert.equal(diagnosis.videoMs,7784328);
  assert.equal(diagnosis.audioParts,1267);
  assert(diagnosis.audioMs>diagnosis.videoMs+30000);
  // Different VOD segmentation with a bounded playlist discrepancy should
  // still reach the host for actual sample validation.
  audio='#EXTM3U\n#EXTINF:7786,\na.ts\n#EXT-X-ENDLIST';
  await media.transfer(randomUUID(),pair,signal,()=>{});
  assert.equal(begins,2);
  console.log('SAFARI_1267_TAIL_ONLY_OK');
}
diagnostics().then(lifecycle).then(ownerLifetime).then(lostBlockAck).then(manifests).then(transientManifest).then(directMP4).then(observedTail).catch(error=>{console.error(error);process.exitCode=1;});

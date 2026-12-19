// Offline Safari message/diagnostic tests. No network or user storage.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const {randomUUID}=require('node:crypto');
const location=new URL('https://fixture.invalid/');
const session='a'.repeat(20);
const local={pairKey:'fixture'};
let listener, onChange, respond, timer;
const delivered=[];
const browser={
  storage:{
    local:{
      get:async()=>({...local}),
      set:async value=>{Object.assign(local,value);onChange(value);},
      remove:async key=>{delete local[key];}
    },
    onChanged:{addListener(fn){onChange=fn;}}
  },
  runtime:{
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
  console.log('SAFARI_1267_TAIL_ONLY_OK');
}
diagnostics().then(lifecycle).then(lostBlockAck).then(manifests).then(observedTail).catch(error=>{console.error(error);process.exitCode=1;});

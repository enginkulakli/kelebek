(async()=>{
  const signal=new AbortController().signal;
  const base=location.origin+'/';
  const linked=await media.discover(['sound/entry.m3u8','picture/entry.m3u8','separate.m3u8','master.m3u8'].map(x=>base+x),
    base+'picture/entry.m3u8',signal);
  assert.equal(linked.length,1);
  assert.equal(linked[0].url,base+'separate.m3u8');
  assert.equal(linked[0].choices[0].audio,base+'sound/entry.m3u8');
  // Pass the observed native failure threshold through the real Swift writer.
  const id='00000000-0000-4000-8000-000000000099';
  const send=(action,fields={})=>browser.runtime.sendMessage({action:'browser-hls-'+action,jobId:id,...fields});
  assert((await send('begin',{tracks:['ts']})).ok);
  try {
    const data=btoa('x'.repeat(65536));
    const count=globalThis.longTest ? 8192 : 256;
    for(let index=0;index<count;index++)assert((await send('chunk',{index,track:0,data})).ok);
    assert.equal((await send('chunk',{index:count-1,track:0,data:'AQID'})).reason,'out-of-order');
  } finally {await send('abort');}
  const choices=await media.formats(location.origin+'/master.m3u8',signal);
  assert.equal(choices.map(x=>x.height).join(","),"360,240");
  await assert.rejects(media.transfer('00000000-0000-4000-8000-000000000055',
    {...choices[0],playerDuration:120},signal,()=>{}),/süresi/);
  assert.equal(media.sameOrigin('https://example.invalid/movie.m3u8'),false);
  await assert.rejects(media.formats(location.origin+'/encrypted.m3u8',signal),/Şifreli/);
  for(const [i,choice] of choices.entries()){
    await media.transfer('00000000-0000-4000-8000-00000000000'+i,choice,signal,()=>{});
  }
  const separate=await media.formats(location.origin+'/separate.m3u8',signal);
  assert.equal(separate[0].height,320);
  assert(separate[0].audio);
  await media.transfer('00000000-0000-4000-8000-000000000003',separate[0],signal,()=>{});
  const observed=base+'sync/observed.m3u8?fixture=a%2Fb';
  const player=await fetch(observed,{credentials:'omit'});
  assert.equal(player.status,200);
  await player.text();
  const [entry]=await media.discover([observed],null,signal,
    [{method:'network',at:Date.now()/1000,url:observed,http:player.status}]);
  assert(!entry.error);
  const [turkish]=entry.choices;
  assert.equal(turkish.audio,base+'sync/tur.m3u8');
  assert.equal(turkish.height,1080);
  assert.equal(turkish.width,1920);
  assert(turkish.turkish);
  await media.transfer('00000000-0000-4000-8000-000000000009',
    {...turkish,playerDuration:12},signal,()=>{});
  async function expectFailure(action,phase,http){
    let failure;
    try{await action();}catch(error){failure=error;}
    assert.equal(failure?.phase,phase);
    assert.equal(failure?.http,http);
  }
  const direct={directMP4:true,width:1920,height:1080,turkish:true,expectsAudio:true,playerDuration:12};
  await expectFailure(()=>media.transfer('00000000-0000-4000-8000-000000000010',
    {...direct,video:base+'refused.mp4'},signal,()=>{}),'directMP4',403);
  let received=0;
  await media.transfer('00000000-0000-4000-8000-000000000011',
    {...direct,video:base+'direct.mp4'},signal,(done,total,bytes)=>{
      assert(done===bytes && done>received && done<=total);
      received=done;
    });
  assert(received>1024*1024);
  await expectFailure(()=>media.formats(location.origin+'/missing.m3u8',signal),'qualityManifest',404);
  await expectFailure(()=>media.transfer('00000000-0000-4000-8000-000000000004',
    {video:location.origin+'/missing.m3u8'},signal,()=>{}),'videoPlaylist',404);
  await expectFailure(()=>media.transfer('00000000-0000-4000-8000-000000000005',
    {video:location.origin+'/missing-segment.m3u8'},signal,()=>{}),'mediaSegment',404);
  if(globalThis.verifyCrossOrigin){
    const url=await (await fetch(base+'mp4-fixture.json')).json();
    let streamed=0;
    await media.transfer('00000000-0000-4000-8000-000000000012',
      {...direct,video:url},signal,(done,total,bytes)=>{
        assert(total===null && done===bytes && done>streamed);
        streamed=done;
      });
    assert(streamed>1024*1024);
    const cors=await media.formats(location.origin+'/cors.m3u8',signal);
    await media.transfer('00000000-0000-4000-8000-000000000006',cors[0],signal,()=>{});
    const denied=await media.formats(location.origin+'/cors-denied.m3u8',signal);
    let error;
    try{await media.transfer('00000000-0000-4000-8000-000000000007',denied[0],signal,()=>{});}
    catch(e){error=e;}
    assert.equal(error?.phase,'audioPlaylist');
    assert.equal(error?.reason,'cors-or-network');
  }
  const cancel=new AbortController();
  let sent=false;
  await assert.rejects(media.transfer('00000000-0000-4000-8000-000000000002',choices[0],cancel.signal,
    (_done,_total,bytes)=>{if(bytes && !sent){sent=true;cancel.abort();}}));
  assert(sent);
  if(globalThis.longTest){
    const start=Date.now();
    let last=0,parts=0,size=0;
    const [long]=await media.formats(location.origin+'/long/list.m3u8',signal);
    await media.transfer('00000000-0000-4000-8000-000000000008',{...long,playerDuration:1800,expectsAudio:true},
      signal,(done,total,bytes)=>{
        assert(done>=last && bytes>=size);
        last=done;parts=total;size=bytes;
      });
    assert(last===parts && parts>1200);
    return JSON.stringify({parts,size,transferMs:Date.now()-start});
  }
  return 'Tarayıcı edinimi: iki kalite ve iptal test edildi.';
})

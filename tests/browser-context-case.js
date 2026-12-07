(async()=>{
  const signal=new AbortController().signal;
  const choices=await media.formats(location.origin+'/master.m3u8',signal);
  assert.deepEqual(Array.from(choices,x=>x.height),[360,240]);
  assert.equal(media.sameOrigin('https://example.invalid/movie.m3u8'),false);
  await assert.rejects(media.formats(location.origin+'/encrypted.m3u8',signal),/Şifreli/);
  for(const [i,choice] of choices.entries()){
    await media.transfer('00000000-0000-4000-8000-00000000000'+i,choice,signal,()=>{});
  }
  const separate=await media.formats(location.origin+'/separate.m3u8',signal);
  assert.equal(separate[0].height,320);
  assert(separate[0].audio);
  await media.transfer('00000000-0000-4000-8000-000000000003',separate[0],signal,()=>{});
  const cancel=new AbortController();
  let sent=false;
  await assert.rejects(media.transfer('00000000-0000-4000-8000-000000000002',choices[0],cancel.signal,
    (_done,_total,bytes)=>{if(bytes && !sent){sent=true;cancel.abort();}}));
  assert(sent);
  return 'Tarayıcı edinimi: iki kalite ve iptal test edildi.';
})

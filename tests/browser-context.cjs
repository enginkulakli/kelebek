const fs=require('node:fs'), vm=require('node:vm'), assert=require('node:assert/strict');
const [origin]=process.argv.slice(2);
const sandbox=vm.createContext({location:new URL(origin),URL,fetch,AbortController,TextDecoder,btoa,
  browser:{runtime:{sendMessage:async m=>(await fetch(origin+'/bridge',{method:'POST',body:JSON.stringify(m)})).json()}}});
vm.runInContext(fs.readFileSync('safari/browser-download.js','utf8')+'\nglobalThis.media=browserMedia;',sandbox);
(async()=>{
  const signal=new AbortController().signal;
  const choices=await sandbox.media.formats(origin+'/master.m3u8',signal);
  assert.deepEqual(Array.from(choices,x=>x.height),[360,240]);
  assert.equal(sandbox.media.sameOrigin('https://example.invalid/movie.m3u8'),false);
  await assert.rejects(sandbox.media.formats(origin+'/encrypted.m3u8',signal),/Şifreli/);
  for(const [i,choice] of choices.entries()){
    await sandbox.media.transfer('00000000-0000-4000-8000-00000000000'+i,choice,signal,()=>{});
  }
  const separate=await sandbox.media.formats(origin+'/separate.m3u8',signal);
  assert.equal(separate[0].height,320);
  assert(separate[0].audio);
  await sandbox.media.transfer('00000000-0000-4000-8000-000000000003',separate[0],signal,()=>{});
  const cancel=new AbortController();
  let sent=false;
  await assert.rejects(sandbox.media.transfer('00000000-0000-4000-8000-000000000002',choices[0],cancel.signal,
    (_done,_total,bytes)=>{if(bytes && !sent){sent=true;cancel.abort();}}));
  assert(sent);
  console.log('Tarayıcı edinimi: iki kalite ve iptal test edildi.');
})().catch(e=>{console.error(e);process.exitCode=1});

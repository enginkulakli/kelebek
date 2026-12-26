const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const inputs=process.argv.slice(2).map(p=>fs.readFileSync(p));
const player={currentSrc:'blob:sample',duration:12,isConnected:true,addEventListener(){},removeEventListener(){}};
const messages=[];
let parts;
const ctx=vm.createContext({URL,location:new URL('https://player.example/embed'),document:{querySelectorAll:()=>[player]},
  fetch:async url=>new Response(url.endsWith('.m3u8')?'#EXTM3U\n'+parts.map((_,i)=>'#EXTINF:'+12/parts.length+',\n'+i+'.ts\n').join('')+'#EXT-X-ENDLIST':parts[parseInt(new URL(url).pathname.slice(1))]),
  browser:{runtime:{sendMessage:async m=>{messages.push({...m,origin:'https://player.example'});return {ok:true,jobId:m.jobId}}}},
  AbortController,AbortSignal,TextDecoder,crypto:{randomUUID},btoa,clearTimeout,Response,Blob,setTimeout});
vm.runInContext(fs.readFileSync('build/ios-player.js','utf8'),ctx);
async function run(samples){
  messages.length=0;parts=samples;
  const api=ctx.__kelebekVOD;
  const items=await api.scan(['https://player.example/test.m3u8']);
  assert.equal(items.choices.length,1);
  api.control('start',0);
  for(let i=0;i<1000 && api.active;i++)await new Promise(r=>setTimeout(r,5));
  assert(!api.active);
  return api.message;
}
(async()=>{
  for(const bad of [Buffer.alloc(187),Buffer.alloc(188),Buffer.from([71,0,0,208,...Array(184).fill(0)])]){
    await run([bad]);
    assert.equal(messages.at(-1)?.action,'browser-hls-abort');
  }
  console.log('IOS_TS_INVALID_SCRAMBLED_ABORT_OK');
  if(!inputs.length)return;
  const note=await run(inputs);
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',note);
  assert.equal(messages[0].tracks[0],'mp4');
  const bytes=Buffer.concat(messages.slice(1,-1).map((m,i)=>{assert.equal(m.index,i);return Buffer.from(m.data,'base64')}));
  assert.equal(bytes.indexOf('ftyp'),4);
  assert.equal(bytes.lastIndexOf('ftyp'),4);
  assert(bytes.includes('avc1') && bytes.includes('mp4a'));
  fs.writeFileSync('build/tsrelay.json',JSON.stringify(messages));
  fs.writeFileSync('build/tsFixture.mp4',bytes);
  console.log('IOS_TS_RELAY_OK',inputs.length,bytes.length);
})().catch(e=>{console.error(e);process.exitCode=1});

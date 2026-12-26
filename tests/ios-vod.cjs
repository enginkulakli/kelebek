const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const raw=process.argv[2]?fs.readFileSync(process.argv[2]):Buffer.alloc(150000,5);
const split=process.argv[2]?raw.indexOf('moof')-4:16;
assert(split>0);
let manifest='#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:12,\nvideo.m4s\n#EXT-X-ENDLIST';
const player={currentSrc:'blob:test',duration:12,isConnected:true,addEventListener(){},removeEventListener(){}};
const messages=[];
const ctx=vm.createContext({URL,location:new URL('https://player.example/embed'),document:{querySelectorAll:()=>[player]},
  fetch:async url=>new Response(url.endsWith('.m3u8')?manifest:url.endsWith('init.mp4')?raw.subarray(0,split):raw.subarray(split)),
  browser:{runtime:{sendMessage:async m=>{messages.push({...m,origin:'https://player.example'});return {ok:true,jobId:m.jobId}}}},
  AbortController,AbortSignal,TextDecoder,crypto:{randomUUID},btoa,setTimeout});
vm.runInContext(fs.readFileSync('build/ios-player.js','utf8'),ctx);
(async()=>{
  const api=ctx.__kelebekVOD;
  const url=['https://player.example/test.m3u8'];
  const items=await api.scan(url);
  assert.equal(items.choices.length,1);
  api.control('start',0);
  for(let i=0;i<200 && api.active;i++)await new Promise(r=>setTimeout(r,5));
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',api.message);
  const chunks=messages.slice(1,-1).map((m,i)=>{assert.equal(m.index,i);return Buffer.from(m.data,'base64')});
  assert(Buffer.concat(chunks).equals(raw));
  if(process.argv[3])fs.writeFileSync(process.argv[3],JSON.stringify(messages));
  manifest=manifest.replace('#EXTINF','#EXT-X-KEY:METHOD=AES-128\n#EXTINF');
  assert.equal((await api.scan(url)).choices.length,0);
  player.mediaKeys={};
  assert.equal((await api.scan(url)).choices,undefined);
  console.log('IOS_HLS_FMP4_RELAY_ORDER_DRM_OK');
})().catch(e=>{console.error(e);process.exitCode=1});

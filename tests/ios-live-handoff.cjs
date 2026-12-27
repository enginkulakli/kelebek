// Opt-in network smoke test. Run ios/prepare-player.sh first.
const {execFileSync}=require('node:child_process');
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
function read(url){
  return execFileSync('curl',['-fsS','--max-time','25','--proto','=https',url],{maxBuffer:24*1024*1024});
}
async function run(url){
  const location=new URL(url),messages=[];
  const player={currentSrc:'blob:test',duration:NaN,isConnected:true,addEventListener(){},removeEventListener(){}};
  const ctx=vm.createContext({URL,location,document:{querySelectorAll:()=>[player]},
    fetch:async target=>{assert.equal(new URL(target).origin,location.origin);return new Response(read(target))},
    browser:{runtime:{sendMessage:async m=>{messages.push(m);return {ok:true,jobId:m.jobId}}}},
    AbortController,AbortSignal,TextDecoder,TextEncoder,crypto:{randomUUID},btoa,clearTimeout,Response,Blob,setTimeout});
  vm.runInContext(fs.readFileSync('build/ios-player.js','utf8'),ctx);
  const api=ctx.__kelebekVOD;
  const result=await api.scan([url]);
  assert(result.choices?.length,result.message);
  api.control('handoff',result.choices.at(-1).index);
  while(api.active)await new Promise(r=>setTimeout(r,10));
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',api.message);
  const [track]=JSON.parse(Buffer.concat(messages.slice(1,-1).map(m=>Buffer.from(m.data,'base64'))));
  assert.equal(track.playlist,url);
  const bytes=read(track.urls[0]);
  assert(bytes.length>188 && bytes[0]===0x47 && bytes[188]===0x47);
  console.log(location.host,track.urls.length,'segments, first TS bytes',bytes.length);
}
(async()=>{
  for(const url of ['https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8','https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8']){
    try{await run(url)}catch(e){console.error(url,e);process.exitCode=1}
  }
})();

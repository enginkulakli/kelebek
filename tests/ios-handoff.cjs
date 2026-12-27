const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const player={currentSrc:'blob:test',duration:12,isConnected:true,addEventListener(){},removeEventListener(){}};
const messages=[];
let attempts=0,received=0;
const manifest='#EXTM3U\n'+[0,1,2].map(n=>'#EXTINF:4,\n'+n+'.ts\n').join('')+'#EXT-X-ENDLIST';
const ctx=vm.createContext({URL,location:new URL('https://player.example/embed'),document:{querySelectorAll:()=>[player]},
  fetch:async url=>{assert(url.endsWith('.m3u8'));return new Response(manifest)},
  browser:{runtime:{sendMessage:async m=>{messages.push({...m,origin:'https://player.example'});return {ok:true,jobId:m.jobId}}}},
  AbortController,AbortSignal,TextDecoder,TextEncoder,crypto:{randomUUID},btoa,clearTimeout,Response,Blob,setTimeout});
vm.runInContext(fs.readFileSync('build/ios-player.js','utf8'),ctx);
(async()=>{
  const api=ctx.__kelebekVOD;
  await api.scan(['https://player.example/test.m3u8']);
  api.control('handoff',0);
  while(api.active)await new Promise(r=>setTimeout(r,5));
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',api.message);
  assert.equal(messages[0].plan,true);
  assert.equal(JSON.parse(Buffer.from(messages[1].data,'base64'))[0].urls.length,3);
  assert.equal(JSON.parse(Buffer.from(messages[1].data,'base64'))[0].playlist,'https://player.example/test.m3u8');
  if(process.argv[2])fs.writeFileSync(process.argv[2],JSON.stringify(messages));
  console.log('IOS_HANDOFF_PLAN_OK');
  messages.length=0;
  const master='https://player.example/master.m3u8?token=a%2Fb';
  ctx.fetch=async url=>new Response(url===master?'#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="tr",NAME="Türkçe",DEFAULT=YES,URI="tr.m3u8"\n#EXT-X-STREAM-INF:BANDWIDTH=123456,RESOLUTION=1920x1080,AUDIO="a"\nvideo.m3u8':manifest);
  await api.scan([master]);
  api.control('handoff',0);
  while(api.active)await new Promise(r=>setTimeout(r,5));
  const native=JSON.parse(Buffer.from(messages[1].data,'base64'));
  assert.equal(native.length,2);
  assert.equal(native[0].playlist,master);
  assert.equal(native[0].language,'tr');
  assert.equal(messages[0].height,1080);
  console.log('IOS_NATIVE_MASTER_AUDIO_OK');
  messages.length=0;
  const cdn=manifest.replace('0.ts','#EXT-X-BYTERANGE:1024@128\nhttps://cdn.example/track.ts');
  ctx.fetch=async (url,opts)=>{
    if(url.endsWith('.m3u8'))return new Response(cdn);
    assert.equal(opts.credentials,'omit');
    assert.equal(opts.headers.Range,'bytes=128-1151');
    return {status:206,type:'cors',headers:new Headers({'Content-Range':'bytes 128-1151/2048'})};
  };
  await api.scan(['https://player.example/cdn.m3u8']);
  api.control('handoff',0);
  while(api.active)await new Promise(r=>setTimeout(r,5));
  assert.equal(messages[0]?.plan,true,api.message);
  const track=JSON.parse(Buffer.from(messages[1].data,'base64'))[0];
  assert.deepEqual(track.ranges[0],{start:128,end:1151});
  assert.equal(track.urls[0],'https://cdn.example/track.ts');
  console.log('IOS_CORS_RANGE_PLAN_OK');
  const src='https://cdn.example/hls/k/token/movie?sig=a%2Bb';
  player.currentSrc=src;player.videoHeight=1080;player.querySelectorAll=()=>[];
  const detected=vm.runInContext(fs.readFileSync('ios/Safari/popup.js','utf8').split('async function main')[0]+';detect()',ctx);
  assert.equal(detected.items.length,0);
  assert.deepEqual([...detected.manifests],[src]);
  ctx.fetch=async()=>new Response(manifest);
  assert.equal((await api.scan([src])).choices.length,0);
  ctx.fetch=async(url,opts)=>{
    assert.equal(opts.credentials,'omit');
    assert.equal(opts.mode,'cors');
    const response=new Response(url===src?manifest:'segment');
    return Object.defineProperty(response,'type',{value:'cors'});
  };
  messages.length=0;
  assert.equal((await api.scan(detected.manifests)).choices.length,1);
  api.control('handoff',0);
  while(api.active)await new Promise(r=>setTimeout(r,5));
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',api.message);
  assert.equal(messages[0].plan,true);
  assert.equal(JSON.parse(Buffer.from(messages[1].data,'base64'))[0].urls[0],'https://cdn.example/hls/k/token/0.ts');
  player.currentSrc='blob:test';
  console.log('IOS_EXTENSIONLESS_CDN_HANDOFF_OK');
  const remote='https://media.example/live/main.m3u8?sig=x%2By';
  ctx.performance={getEntriesByType:()=>[]};
  assert.equal((await api.scan([remote])).choices.length,0);
  ctx.performance.getEntriesByType=()=>[{name:remote,responseEnd:100,initiatorType:'fetch'}];
  const observed=ctx.detect();
  assert.deepEqual([...observed.manifests],[remote]);
  ctx.fetch=async()=>new Response(manifest);
  assert.equal((await api.scan(observed.manifests)).choices.length,0);
  ctx.fetch=async (url,opts)=>{
    assert.equal(opts.credentials,'omit');
    assert.equal(opts.mode,'cors');
    assert.equal(opts.referrerPolicy,'strict-origin-when-cross-origin');
    return Object.defineProperty(new Response(url===remote?manifest:'segment'),'type',{value:'cors'});
  };
  messages.length=0;
  assert.equal((await api.scan(observed.manifests)).choices.length,1);
  api.control('handoff',0);
  while(api.active)await new Promise(r=>setTimeout(r,5));
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',api.message);
  assert.equal(messages[0].plan,true);
  delete ctx.performance;
  console.log('IOS_BLOB_OBSERVED_CDN_CORS_OK');
  const size=process.env.LONG_TEST?16*1024*1024:1024;
  ctx.fetch=async url=>{
    if(url.endsWith('.m3u8'))return new Response(manifest.replace('#EXT-X-ENDLIST','#EXTINF:1,\n3.ts\n#EXTINF:1,\n4.ts\n#EXTINF:1,\n5.ts\n#EXT-X-ENDLIST').replaceAll('EXTINF:4','EXTINF:3').replace(/\.ts/g,'.m4s').replace('#EXTM3U','#EXTM3U\n#EXT-X-MAP:URI="init.mp4"'));
    if(url.endsWith('4.m4s') && attempts++===0){
      return new Response(new ReadableStream({start(c){c.enqueue(new Uint8Array(32));c.error(new DOMException("Fetch is aborted","AbortError"))}}));
    }
    return new Response(new Uint8Array(size));
  };
  ctx.browser.runtime.sendMessage=async m=>{if(m.data)received+=Buffer.from(m.data,'base64').length;return {ok:true,jobId:m.jobId}};
  await api.scan(['https://player.example/test.m3u8']);
  api.control('start',0);
  while(api.active)await new Promise(r=>setTimeout(r,5));
  assert.equal(received,7*size,api.message);assert.equal(attempts,2);
  console.log('IOS_BODY_ABORT_RETRY_OK',received);
})();

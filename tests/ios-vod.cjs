const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const raw=process.argv[2]?fs.readFileSync(process.argv[2]):Buffer.alloc(150000,5);
const split=process.argv[2]?raw.indexOf('moof')-4:16;
assert(split>0);
let manifest='#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:12,\nvideo.m4s\n#EXT-X-ENDLIST';
const player={currentSrc:'blob:test',duration:12,isConnected:true,addEventListener(){},removeEventListener(){}};
const messages=[];
let lost=false;
const ctx=vm.createContext({URL,location:new URL('https://player.example/embed'),document:{querySelectorAll:()=>[player]},
  fetch:async url=>new Response(url.endsWith('.m3u8')?manifest:url.endsWith('init.mp4')?raw.subarray(0,split):raw.subarray(split)),
  browser:{runtime:{sendMessage:async m=>{if(m.action==='browser-hls-chunk' && m.index===1){
    if(!lost){lost=true;messages.push({...m,origin:'https://player.example'});return undefined}
    assert.equal(m.data,messages.at(-1).data);
    return {ok:true,jobId:m.jobId};
  }
  messages.push({...m,origin:'https://player.example'});return {ok:true,jobId:m.jobId}}}},
  AbortController,AbortSignal,TextDecoder,crypto:{randomUUID},btoa,clearTimeout,Response,Blob,setTimeout});
vm.runInContext(fs.readFileSync('build/ios-player.js','utf8'),ctx);
(async()=>{
  const api=ctx.__kelebekVOD;
  const url=['https://player.example/test.m3u8'];
  const items=await api.scan(url);
  assert.equal(items.choices.length,1);
  api.control('start',0);
  for(let i=0;i<200 && api.active;i++)await new Promise(r=>setTimeout(r,5));
  assert.equal(messages.at(-1)?.action,'browser-hls-commit',api.message);
  assert(lost);console.log('IOS_LOST_CHUNK_ACK_RECOVERED');
  const chunks=messages.slice(1,-1).map((m,i)=>{assert.equal(m.index,i);return Buffer.from(m.data,'base64')});
  assert(Buffer.concat(chunks).equals(raw));
  if(process.argv[3])fs.writeFileSync(process.argv[3],JSON.stringify(messages));
  manifest=manifest.replace('#EXTINF','#EXT-X-KEY:METHOD=AES-128\n#EXTINF');
  assert.equal((await api.scan(url)).choices.length,0);
  manifest='#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:12,\nvideo.m4s\n#EXT-X-ENDLIST';
  const signed='https://player.example/v.m3u8?sig=a%2Fb&x=2';
  for(const [status,observed,age,expected] of [
    [404,200,2,2],[404,0,2,1],[404,200,31,1],[404,403,1,1],[403,200,1,1],[401,200,1,1],[410,200,1,1]
  ]){
    api.confirmed.clear();
    ctx.performance={timeOrigin:Date.now()-60000,getEntriesByType:()=>[
      {name:signed,initiatorType:'fetch',responseEnd:60000-age*1000,responseStatus:observed},
      {name:signed+'3',initiatorType:'video',responseEnd:59900,responseStatus:200}
    ]};
    let calls=0;
    ctx.fetch=async (target,options)=>{
      assert.equal(target,signed);
      assert.equal(options.credentials,'omit');
      calls++;
      if(calls===2){assert.equal(options.cache,'no-cache');return new Response(manifest)}
      return new Response('',{status});
    };
    const result=await api.scan([signed]);
    assert.equal(calls,expected);
    assert.equal(result.choices.length,expected-1);
    if(status===404 && expected===1)assert.match(result.message,/404/);
  }
  delete ctx.performance;
  ctx.fetch=async()=>new Response(manifest);
  assert.equal((await api.scan([signed])).choices.length,1);
  vm.runInContext(fs.readFileSync('build/ios-player.js','utf8'),ctx);
  ctx.fetch=async (_,opts)=>opts.cache==='no-cache'?new Response(manifest):new Response('',{status:404});
  assert.equal((await ctx.__kelebekVOD.scan([signed])).choices.length,1);
  console.log('IOS_RECENT_404_ONCE_OK');
  ctx.fetch=async u=>new Response(u.includes("preroll")?manifest.replace("EXTINF:12","EXTINF:5"):manifest);
  const skipped="https://player.example/preroll.m3u8";
  assert.equal((await api.scan([skipped,url[0]])).choices.length,1);
  assert.equal((await api.scan([skipped])).choices.length,0);
  console.log("IOS_PREROLL_DURATION_OK");
  player.mediaKeys={};
  assert.equal((await api.scan(url)).choices,undefined);
  console.log('IOS_HLS_FMP4_RELAY_ORDER_DRM_OK');
})().catch(e=>{console.error(e);process.exitCode=1});

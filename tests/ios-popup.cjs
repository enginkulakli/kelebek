const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const wrap=code=>{
  let element={querySelectorAll:()=>[{href:"https://www.threads.com/@user/post/"+code}]};
  for(let i=0;i<20;i++)element={parentElement:element,querySelectorAll:()=>[]};
  return element;
};
const video={parentElement:wrap("xyz"),currentSrc:'https://media.invalid/movie.mp4?ticket=ok',videoHeight:720,querySelectorAll:()=>[]};
let message;
const reply={...video,parentElement:wrap("reply"),currentSrc:"https://media.invalid/other.mp4"};
const status={},buttons=[];
const ctx=vm.createContext({URL,location:new URL('https://www.threads.net/@foo/post/xyz'),document:{
  querySelectorAll:()=>[reply,video],createElement:()=>({}),querySelector:s=>s==='p'?status:{append:b=>buttons.push(b)}
},browser:{tabs:{query:async()=>[{id:1}]},scripting:{executeScript:async({func})=>[{result:func()}]},
  runtime:{sendNativeMessage:async(id,m)=>{message=m;return {ok:true}}}}});
vm.runInContext(fs.readFileSync('ios/Safari/popup.js','utf8'),ctx);
setImmediate(async()=>{
  const swift=fs.readFileSync("shared/RenderedPost.swift","utf8");
  const js=swift.split('let script = #"""')[1].split('"""#')[0];
  const matched=vm.runInContext("(function(code){"+js+"})('xyz')",ctx);
  assert.equal(matched.length,1);assert.equal(matched[0],video.currentSrc);
  assert.equal(buttons.length,2);
  assert.match(buttons[0].textContent,/720p/);
  await buttons[0].onclick();
  assert.equal(message.url,video.currentSrc);
  assert.match(status.textContent,/eklendi/);
  video.mediaKeys={};assert.equal(ctx.detect().items.length,0);
  delete video.mediaKeys;
  video.controlsList={contains:()=>true};assert.equal(ctx.detect().items.length,0);
  delete video.controlsList;
  ctx.location=new URL("https://player.example/");
  ctx.document.querySelectorAll=()=>[video];
  video.currentSrc="blob:test";
  ctx.performance={getEntriesByType:()=>[{initiatorType:"fetch",name:"https://example.org/v.mp4?x=1"}]};
  assert.equal(ctx.detect().items.length,1);
  ctx.performance.getEntriesByType=()=>[{initiatorType:"fetch",name:"https://example.org/v.m3u8"}];
  assert(ctx.detect().stream);
  assert.equal(ctx.detect().manifests.length,0);
  ctx.performance.getEntriesByType=()=>[{initiatorType:"fetch",name:"https://player.example/playlist.m3u8?key=a"}];
  assert.equal(ctx.detect().manifests[0],"https://player.example/playlist.m3u8?key=a");
  video.mediaKeys={};assert.equal(ctx.detect().manifests.length,0);delete video.mediaKeys;
  let observe,hide,listener;
  ctx.document.addEventListener=(key,fn)=>{listener=fn};
  ctx.document.dispatchEvent=e=>listener(e);
  ctx.CustomEvent=class {constructor(key,{detail}){this.detail=detail}};
  ctx.XMLHttpRequest=class {
    open(){}
    addEventListener(key,fn){this.load=fn}
    getResponseHeader(){return 'application/x-mpegURL; charset=utf-8'}
  };
  const response={status:200,url:"https://player.example/playlist?id=123",headers:{get:()=>"application/vnd.apple.mpegurl"}};
  const promise=Promise.resolve(response);
  ctx.window={fetch:()=>promise};
  const pageWorld=vm.createContext({window:ctx.window,location:ctx.location,document:ctx.document,
    CustomEvent:ctx.CustomEvent,XMLHttpRequest:ctx.XMLHttpRequest,URL});
  vm.runInContext(fs.readFileSync("ios/Safari/headers.js","utf8"),pageWorld);
  ctx.PerformanceObserver=class {constructor(fn){observe=fn} observe(){} disconnect(){}};
  ctx.addEventListener=(event,fn)=>{if(event==='pagehide')hide=fn};
  ctx.performance.getEntriesByType=()=>[];
  vm.runInContext(fs.readFileSync("ios/Safari/observe.js","utf8"),ctx);
  assert.equal(ctx.window.fetch(response.url),promise);
  await promise;
  assert.equal(ctx.detect().manifests.length,0);
  observe({getEntries:()=>[{name:response.url,initiatorType:'fetch',responseStatus:200}]});
  assert.equal(ctx.detect().manifests[0],response.url);
  const xhr=new ctx.XMLHttpRequest();
  xhr.open('GET');xhr.status=200;xhr.responseURL="https://player.example/other";
  observe({getEntries:()=>[{name:xhr.responseURL,initiatorType:'xmlhttprequest'}]});
  xhr.load();
  assert(ctx.detect().manifests.includes(xhr.responseURL));
  for(const [url,status] of [['https://player.example/denied',403],['https://other.example/stream',200]]){
    const req=new ctx.XMLHttpRequest();
    req.open('GET');req.status=status;req.responseURL=url;req.load();
    observe({getEntries:()=>[{name:url,initiatorType:'xmlhttprequest'}]});
    assert(!ctx.detect().manifests.includes(url));
  }
  ctx.__kelebekLists.clear();
  console.log("IOS_HEADER_TIMING_MATCH_OK");
  const early={name:'https://player.example/list?sig=a%2Fb',contentType:'application/vnd.apple.mpegurl',initiatorType:'other',responseStatus:200,responseEnd:123};
  observe({getEntries:()=>[early,{...early,name:'https://ad.example/ad.m3u8'}]});
  assert.deepEqual([...ctx.detect().manifests],[early.name]);
  video.mediaKeys={};
  assert.equal(ctx.detect().manifests.length,0);
  delete video.mediaKeys;
  hide();
  assert.equal(ctx.detect().manifests.length,0);
  ctx.performance.getEntriesByType=()=>[{name:'https://player.example/stream.m3u8',initiatorType:'other'}];
  assert.equal(ctx.detect().manifests.length,1);
  console.log('IOS_FRAME_RESOURCE_OBSERVER_OK');
  const nested={result:{items:[{url:"https://example.org/nested.mp4",title:"nested"}]}};
  ctx.browser.scripting.executeScript=async({target})=>{assert(target.allFrames);return [{result:{items:[]}},nested,nested]};
  buttons.length=0;await ctx.main();assert.equal(buttons.length,1);
  await buttons[0].onclick();assert.equal(message.url,"https://example.org/nested.mp4");
  ctx.document.querySelector=s=>s==='p'?status:{append:b=>buttons.push(b),replaceChildren:()=>{buttons.length=0}};
  const page={items:[],origin:'https://example.org',origins:['https://player.example'],embedded:true};
  const player={items:[],origin:'https://player.example',origins:[]};
  let frames=[{result:page},{result:player}];
  ctx.browser.scripting.executeScript=async()=>frames;
  ctx.browser.permissions={contains:async()=>false,request:async()=>true};
  await ctx.main();
  assert.doesNotMatch(status.textContent,/izin/);
  assert.equal(buttons.length,1);
  assert.equal(buttons[0].textContent,'Yeniden tara');
  player.local=true;
  await buttons[0].onclick();
  assert.match(status.textContent,/geçici/);
  player.stream=true;
  await buttons[0].onclick();
  assert.match(status.textContent,/HLS/);
  frames=[{result:page}];
  await ctx.main();
  assert.match(buttons[0].textContent,/player.example için izin/);
  await buttons[0].onclick();
  assert.equal(buttons.length,1);
  assert.doesNotMatch(status.textContent,/izin/);
  ctx.browser.permissions.contains=async()=>true;
  await ctx.main();
  assert.equal(buttons.length,1);
  frames.push(nested);
  await buttons[0].onclick();
  assert.equal(buttons[0].textContent,'nested');
  ctx.document.querySelectorAll=s=>s==='*'?[{shadowRoot:{querySelectorAll:k=>k==='video'?[video]:[]}}]:[];
  video.currentSrc='https://example.org/shadow.mp4';
  assert.equal(ctx.detect().items[0].url,video.currentSrc);
  const ad={...video,id:'preRollVideo_1',currentSrc:'https://example.org/ad.mp4'};
  const target={src:'https://watch.example/embed',title:'Video Player',closest:q=>q.includes('.stplayer')?{}:null};
  const trailer={src:'https://www.youtube.com/embed/trailer',title:'Fragman'};
  ctx.document.querySelectorAll=s=>s==='video'?[ad]:s==='iframe[src]'?[trailer,target]:[];
  const detected=ctx.detect();
  assert.equal(detected.items.length,0);
  assert.deepEqual([...detected.players],['https://watch.example']);
  const adFrame={frameId:5,result:{origin:'https://www.youtube.com',items:[{url:trailer.src,title:'Fragman'}]}};
  frames=[adFrame,{frameId:0,result:{...page,waiting:true}}];
  await ctx.main();
  assert.match(status.textContent,/henüz yüklenmedi/);
  frames=[adFrame,{frameId:0,result:detected},{frameId:2,result:{origin:'https://watch.example',items:[],origins:['https://inner.example']}},
          {frameId:3,result:{origin:'https://inner.example',items:nested.result.items}}];
  await buttons[0].onclick();
  assert.equal(buttons.length,1);
  assert.equal(buttons[0].textContent,'nested');
  const toggle={},hint={},query=ctx.document.querySelector;
  ctx.document.querySelector=s=>s==='#early'?toggle:s==='#hint'?hint:query(s);
  const blob={origin:'https://player.example',videoCount:1,local:true,items:[]};
  frames=[{frameId:0,result:page},{frameId:1,result:blob}];
  await ctx.main();
  assert.match(toggle.textContent,/Kullanılamıyor/);
  let scripts=[],allowed=false;
  Object.assign(ctx.browser.scripting,{
    getRegisteredContentScripts:async()=>scripts,
    registerContentScripts:async entries=>{scripts=entries},
    unregisterContentScripts:async({ids})=>{scripts=scripts.filter(x=>!ids.includes(x.id))}
  });
  ctx.browser.permissions.request=async p=>allowed && p.origins[0]==='https://player.example/*';
  ctx.browser.permissions.contains=async()=>allowed;
  await ctx.main();
  assert.match(toggle.textContent,/Kapalı/);
  await toggle.onclick();
  assert.match(hint.textContent,/verilmedi/);
  allowed=true;
  await toggle.onclick();
  assert.equal(scripts[1].world,'MAIN');
  assert.equal(scripts[1].js[0],'headers.js');
  assert.equal(scripts[0].runAt,'document_start');
  assert.equal(scripts[0].matches[0],'https://player.example/*');
  await ctx.main();
  assert.match(toggle.textContent,/Açık/);
  await toggle.onclick();
  assert.match(toggle.textContent,/Kapalı/);
  assert.equal(scripts.length,0);
  console.log('IOS_EARLY_SCAN_TOGGLE_OK');
  console.log('IOS_LAZY_PLAYER_AND_AD_FILTER_OK');
  console.log('IOS_FRAME_PERMISSION_RESCAN_OK');
  console.log('IOS_SAFARI_DETECTION_HANDOFF_DRM_OK');
});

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
  const nested={result:{items:[{url:"https://example.org/nested.mp4",title:"nested"}]}};
  ctx.browser.scripting.executeScript=async({target})=>{assert(target.allFrames);return [{result:{items:[]}},nested,nested]};
  buttons.length=0;await ctx.main();assert.equal(buttons.length,1);
  await buttons[0].onclick();assert.equal(message.url,"https://example.org/nested.mp4");
  console.log('IOS_SAFARI_DETECTION_HANDOFF_DRM_OK');
});

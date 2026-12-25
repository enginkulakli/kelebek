const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
const video={currentSrc:'https://media.invalid/movie.mp4?ticket=ok',videoHeight:720,querySelectorAll:()=>[]};
let message;
const status={},buttons=[];
const ctx=vm.createContext({URL,location:new URL('https://www.threads.net/@foo/post/xyz'),document:{
  querySelectorAll:()=>[video],createElement:()=>({}),querySelector:s=>s==='p'?status:{append:b=>buttons.push(b)}
},browser:{tabs:{query:async()=>[{id:1}]},scripting:{executeScript:async({func})=>[{result:func()}]},
  runtime:{sendNativeMessage:async(id,m)=>{message=m;return {ok:true}}}}});
vm.runInContext(fs.readFileSync('ios/Safari/popup.js','utf8'),ctx);
setImmediate(async()=>{
  assert.equal(buttons.length,2);
  assert.match(buttons[0].textContent,/720p/);
  await buttons[0].onclick();
  assert.equal(message.url,video.currentSrc);
  assert.match(status.textContent,/eklendi/);
  video.mediaKeys={};assert.equal(ctx.detect().length,0);
  delete video.mediaKeys;
  video.controlsList={contains:()=>true};assert.equal(ctx.detect().length,0);
  console.log('IOS_SAFARI_DETECTION_HANDOFF_DRM_OK');
});

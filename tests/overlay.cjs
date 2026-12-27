const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
let changePrefs, accepted=false, tick, playlist=false, chosen; const menu={replaceChildren(...items){chosen=items}}; const close={};
const listeners={}, replies=[], button={}, submit={}, panel={hidden:true}, note={};
const select={replaceChildren(...items){this.value=items[0].id;this.selectedOptions=[{text:items[0].label}]}};
const parent={append(root){root.parentNode=this;this.root=root}};
const save={},hint={},link={removeAttribute(key){delete this[key];}};
const shadow={querySelectorAll:()=>[button,close,submit],querySelector:q=>({".save":save,".save a":link,".save small":hint,aside:panel,p:note,"select:not(.source)":select,".source":menu})[q]};
const doc={documentElement:parent,addEventListener(k,fn){listeners[k]=fn},createElement(){return {style:{setProperty(k,v){this[k]=v}},attachShadow:()=>shadow,remove(){}}}};
class Video {
  constructor(){this.isConnected=true;this.currentSrc='https://media.test/deneme.mp4'}
  addEventListener(name,fn){(this.handlers??={})[name]=fn} closest(){return null} getBoundingClientRect(){return {width:640,height:360,bottom:380,top:20,right:700}}
}
const ctx=vm.createContext({crypto:require('node:crypto').webcrypto,setTimeout(){},URL,Map,WeakSet,Date,HTMLVideoElement:Video,document:doc,location:{href:'https://site.test/a'},innerWidth:900,innerHeight:600,addEventListener(){},setInterval(fn){tick=fn},Option:class{constructor(label,id){Object.assign(this,{label,id})}},chrome:{
  storage:{local:{get:async p=>p},onChanged:{addListener(fn){changePrefs=fn}}},
  runtime:{async sendMessage(m){replies.push(m);if(playlist && m.action==='probe' && m.url===ctx.location.href)return {sources:['https://authorized.test/feature.mp4']};return m.action==='sources'?[]:m.action==='probe'?{title:'Deneme',formats:[{id:'best',label:'Özgün · MP4'}]}:{ok:true,jobId:accepted?m.jobId:undefined}}}
}});
for(const f of ['source','content'])vm.runInContext(fs.readFileSync('extension/'+f+'.js','utf8'),ctx);
(async()=>{
  assert(!parent.root);
  listeners.playing({target:new Video()});
  assert.equal(parent.root.style.display,'block');
  assert.match(shadow.innerHTML,/Videoyu İndir/);
  await button.onclick({isTrusted:true});
  assert.equal(select.hidden,false);
  await submit.onclick({isTrusted:true});
  assert.equal(replies.at(-1).action,'enqueue');
  assert.equal(replies.at(-1).url,'https://media.test/deneme.mp4');
  assert.match(note.textContent,/onaylamadı/);
  accepted=true;
  await submit.onclick({isTrusted:true});
  assert.equal(replies.at(-1).jobId,replies.at(-2).jobId);
  assert.equal(parent.root.style.display,'none');
  listeners.playing({target:new Video()});tick();assert.equal(parent.root.style.display,'none');
  ctx.location.href='https://site.test/b';tick();assert.equal(parent.root.style.display,'block');
  close.onclick({isTrusted:true,stopPropagation(){}});tick();assert.equal(parent.root.style.display,'none');
  playlist=true;ctx.location.href='https://site.test/list';tick();
  const video=new Video();video.currentSrc='blob:local';listeners.playing({target:video});
  await button.onclick({isTrusted:true});assert.equal(menu.hidden,false);assert.equal(submit.hidden,true);
  assert.equal(chosen.length,2);menu.value='0';menu.onchange();await submit.onclick({isTrusted:true});
  assert.equal(replies.at(-1).url,'https://authorized.test/feature.mp4');
  // play may fire before the first loadstart even though the blob was fetched earlier.
  const urls=['one','two','three'].map(n=>'https://fixture.test/'+n+'.m3u8?sig=a%2Fb');
  const observedAt=Date.now()/1000-1;
  let valid=false;
  ctx.chrome.runtime.sendMessage=async m=>{
    replies.push(m);
    if(m.action==='sources')return urls.map(url=>({url,at:observedAt}));
    if(m.action==='probe')return valid && m.url===urls[1]?{formats:[{id:'best',label:'Otomatik'}]}:
      {reason:urls.includes(m.url)?'http404':'unsupported',error:'Kaynak elendi.'};
    return {ok:true,jobId:m.jobId};
  };
  ctx.location.href='https://site.test/frame';tick();
  const frameVideo=new Video();frameVideo.currentSrc='blob:player';listeners.play({target:frameVideo});
  frameVideo.handlers.loadstart();frameVideo.handlers.playing();
  await button.onclick({isTrusted:true});
  assert.match(note.textContent,/3 × HLS · HTTP 404/);assert.match(note.textContent,/1 × Sayfa · çıkarıcı desteklemiyor/);
  await button.onclick({isTrusted:true});valid=true;await button.onclick({isTrusted:true});
  await submit.onclick({isTrusted:true});assert.equal(replies.at(-1).url,urls[1]);
  // Safari should not display three dead choices after revalidation.
  ctx.location=new URL('https://fixture.test/frame');tick();
  const player=new Video();player.currentSrc='blob:fixture';listeners.playing({target:player});
  changePrefs({browserHLS:{newValue:true}});
  let recovered=false;
  const reads=[];
  Object.assign(ctx,{AbortController,TextDecoder,setTimeout:fn=>setTimeout(fn,0),
    fetch:async (url,options)=>{
      reads.push(url);
      if(!recovered || options.cache!=='no-cache')return new Response('',{status:404});
      if(url===urls[2])return new Response('#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="tr",LANGUAGE="tr",URI="'+urls[0]+'"\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080,AUDIO="tr"\n'+urls[1]);
      return new Response('#EXTM3U\n#EXTINF:1,\nsample.ts\n#EXT-X-ENDLIST');
    }});
  vm.runInContext(fs.readFileSync('safari/browser-download.js','utf8'),ctx);
  ctx.chrome.runtime.sendMessage=async m=>m.action==='sources'?
    urls.map(url=>({url,at:Date.now()/1000,method:'network',http:200})):{};
  await button.onclick({isTrusted:true});
  assert.equal(reads.length,6);
  assert.match(note.textContent,/HTTP 404/);
  assert(menu.hidden && select.hidden && submit.hidden);
  await button.onclick({isTrusted:true});
  recovered=true;
  await button.onclick({isTrusted:true});
  assert.equal(reads.length,12);
  assert(menu.hidden && !select.hidden && !submit.hidden);
  assert.equal(select.selectedOptions[0].text,'1080p · Türkçe');
  console.log('SAFARI_404_MENU_RECOVERY_OK');
  const direct=new Video();
  const active=ctx.location.origin+'/current.mp4';
  Object.assign(direct,{currentSrc:active,videoWidth:1920,videoHeight:1080,duration:120,
    audioTracks:[{language:'tr',enabled:true}]});
  const seen=[ctx.location.origin+'/other.mp4',active].map(url=>({url,method:'network',http:206}));
  const messages=[];
  ctx.chrome.runtime.sendMessage=async m=>{
    messages.push(m);
    return m.action==='sources'?seen:{ok:true,jobId:m.jobId};
  };
  Object.assign(ctx,{browser:ctx.chrome,clearTimeout,btoa,setTimeout,
    fetch:async url=>{reads.push(url);return new Response('sample',{headers:{'Content-Type':'video/mp4','Content-Length':'6'}});}});
  panel.hidden=true; // new shadow root starts closed
  listeners.playing({target:direct});
  await button.onclick({isTrusted:true});
  assert.match(select.selectedOptions[0].text,/Safari · MP4 · 1080p · Türkçe/);
  assert(!save.hidden && link.href===active && link.download==='');
  direct.currentSrc=seen[0].url;
  let refused=false;
  link.oncontextmenu({isTrusted:true,type:'contextmenu',preventDefault(){refused=true;}});
  assert(refused && save.hidden && !link.href);
  await submit.onclick({isTrusted:true});
  assert.match(note.textContent,/değişti/);
  assert(!messages.some(m=>m.action==='browser-hls-begin'));
  direct.currentSrc=active;
  await submit.onclick({isTrusted:true});
  assert.equal(reads.at(-1),active);
  assert.equal(messages.at(-1).action,'browser-hls-commit');
  assert(messages.find(m=>m.action==='browser-hls-begin').directMP4);
  assert(!messages.some(m=>m.action==='enqueue'));
  console.log('SAFARI_MP4_CURRENT_SRC_OK');
  const remote='https://cdn.test/real.mp4?movie=a%2Fb';
  seen.push({url:remote,http:206,method:'network'});
  direct.currentSrc=remote;
  panel.hidden=true;
  await button.onclick({isTrusted:true});
  assert(!save.hidden && link.href===remote && link.download===undefined);
  assert.match(hint.textContent,/Bağlantılı Dosyayı İndir/);
  const before=messages.length;
  link.oncontextmenu({type:'contextmenu',isTrusted:true,stopPropagation(){},preventDefault(){assert.fail();}});
  assert.equal(messages.length,before);
  direct.handlers.emptied();
  assert(save.hidden && !link.href);
  panel.hidden=true;
  direct.controlsList={contains:()=>true};
  await button.onclick({isTrusted:true});
  assert(save.hidden && !link.href);
  direct.controlsList=null;
  panel.hidden=true;
  direct.mediaKeys={};
  await button.onclick({isTrusted:true});
  assert(save.hidden && !link.href);
  console.log('SAFARI_NATIVE_SAVE_LINK_OK');
  const pauseButton={setAttribute(){}},cancelButton={};
  shadow.querySelectorAll=()=>[button,close,submit,{},pauseButton,cancelButton];
  ctx.location=new URL('https://www.threads.net/@a/post/fixture');tick();
  let saved,status='Devam Edenler',count=0;
  ctx.chrome.runtime.sendMessage=async m=>{
    switch(m.action){
      case 'watch-job':saved=m.jobId;return;
      case 'restore-job':return {jobId:saved};
      case 'sources':return [];
      case 'probe':return {title:'Video',formats:[{id:'threads-0',label:'Video 1'},{id:'threads-1',label:'Video 2'}]};
      case 'enqueue':count++;assert.equal(m.format,'threads-1');return {ok:true,jobId:m.jobId};
      case 'pause':status='Duraklatıldı';break;
      case 'resume':status='Devam Edenler';break;
      case 'cancel':status='İptal edildi';break;
    }
    return {status,progress:.47};
  };
  const idle=()=>new Promise(resolve=>setImmediate(resolve));
  panel.hidden=true;
  listeners.playing({target:new Video()});await idle();
  await button.onclick({isTrusted:true});
  select.value='threads-1';
  await submit.onclick({isTrusted:true});await idle();
  assert(saved);assert.equal(pauseButton.textContent,'⏸');
  pauseButton.onclick({isTrusted:true});await idle();
  assert.equal(pauseButton.textContent,'▶');
  panel.hidden=true;
  listeners.playing({target:new Video()});await idle();
  assert(!panel.hidden && note.textContent.includes('47'));
  pauseButton.onclick({isTrusted:true});await idle();
  assert.equal(pauseButton.textContent,'⏸');
  cancelButton.onclick({isTrusted:true});await idle();
  assert(!saved && cancelButton.hidden && note.textContent.includes('İptal'));
  assert.equal(count,1);
  console.log('SAFARI_CONTROLS_REATTACH_THREADS_OK');
  ctx.location=new URL('https://fixture.test/independent');tick();
  const player2=new Video();
  player2.currentSrc=active;player2.videoWidth=1920;player2.videoHeight=1080;player2.duration=120;
  const actions=[];
  let hls=false;
  ctx.chrome.runtime.sendMessage=async m=>{
    actions.push(m);
    if(m.action==='sources')return [{url:hls?urls[2]:active,method:'network',http:hls?200:206,at:Date.now()/1000}];
    if(m.action==='probe' && m.checkAccess)return {accessible:true,usePlayerRoot:true};
    if(m.action==='probe' && m.renditions){
      assert.equal(m.renditions[0].audio,urls[0]);
      return {matches:{0:'1080+tur'}};
    }
    if(m.action==='enqueue')return {ok:true,jobId:m.jobId};
    if(m.action==='status')return {status:'Devam Edenler',progress:.52,detail:'2.60 MB / 5.00 MB · 1.20 MB/s · Kalan 00:02'};
    return {};
  };
  doc.querySelectorAll=()=>[player2];
  panel.hidden=true;
  listeners.playing({target:player2});await idle();
  await button.onclick({isTrusted:true});
  assert.equal(select.value,'best');
  await submit.onclick({isTrusted:true});await idle();
  assert(actions.some(m=>m.action==='enqueue' && m.safariMP4 && m.usePlayerRoot));
  assert.match(note.textContent,/1.20 MB\/s/);
  assert.match(note.textContent,/Sekmeyi kapatabilirsiniz/);
  player2.handlers.loadstart();
  assert(!actions.some(m=>m.action==='cancel'||m.action==='browser-hls-abort'));
  hls=true;player2.currentSrc='blob:second';
  ctx.fetch=async url=>new Response('#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="tr",LANGUAGE="tr",URI="'+urls[0]+'"\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080,AUDIO="tr"\n'+urls[1]);
  panel.hidden=true;
  await button.onclick({isTrusted:true});await idle();
  assert.equal(select.value,'desktop:0:1080+tur');
  await submit.onclick({isTrusted:true});await idle();
  const queue=actions.filter(m=>m.action==='enqueue');
  assert.equal(queue.length,2);
  assert.equal(queue[1].format,'1080+tur');assert.equal(queue[1].height,1080);
  assert(!actions.some(m=>m.action==='browser-hls-begin'));
  player2.handlers.loadstart();
  console.log('SAFARI_MP4_HLS_NATIVE_HANDOFF_OK');
  console.log('Sentetik dinamik HTML5 oynatıcı, düğme, kalite seçimi ve kuyruğa gönderme geçti.');
})().catch(e=>{console.error(e);process.exit(1)});

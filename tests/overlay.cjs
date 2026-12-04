const vm=require('node:vm'),fs=require('node:fs'),assert=require('node:assert/strict');
let accepted=false, tick, playlist=false, chosen; const menu={replaceChildren(...items){chosen=items}}; const close={};
const listeners={}, replies=[], button={}, submit={}, panel={hidden:true}, note={};
const select={replaceChildren(...items){this.value=items[0].id;this.selectedOptions=[{text:items[0].label}]}};
const parent={append(root){root.parentNode=this;this.root=root}};
const shadow={querySelectorAll:()=>[button,close,submit],querySelector:q=>({aside:panel,p:note,"select:not(.source)":select,".source":menu})[q]};
const doc={documentElement:parent,addEventListener(k,fn){listeners[k]=fn},createElement(){return {style:{setProperty(k,v){this[k]=v}},attachShadow:()=>shadow,remove(){}}}};
class Video {
  constructor(){this.isConnected=true;this.currentSrc='https://media.test/deneme.mp4'}
  querySelectorAll(){return []}
  addEventListener(name,fn){(this.handlers??={})[name]=fn} closest(){return null} getBoundingClientRect(){return {width:640,height:360,bottom:380,top:20,right:700}}
}
const ctx=vm.createContext({crypto:require('node:crypto').webcrypto,setTimeout(fn){fn()},URL,Map,WeakSet,Date,HTMLVideoElement:Video,document:doc,location:{href:'https://site.test/a'},innerWidth:900,innerHeight:600,addEventListener(){},setInterval(fn){tick=fn},Option:class{constructor(label,id){Object.assign(this,{label,id})}},chrome:{
  storage:{local:{get:async p=>p},onChanged:{addListener(){}}},
  runtime:{async sendMessage(m){replies.push(m);if(m.action==='status')return {status:'Hata',detail:'HTTP 403'};if(playlist && m.action==='probe' && m.url===ctx.location.href)return {sources:['https://authorized.test/feature.mp4']};return m.action==='sources'?[]:m.action==='probe'?{title:'Deneme',formats:[{id:'best',label:'Özgün · MP4'}]}:{ok:true,jobId:accepted?m.jobId:undefined}}}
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
  assert.equal(replies.at(-1).action,'status');
  assert.equal(replies.at(-1).jobId,replies.at(-2).jobId);
  assert.match(note.textContent,/HTTP 403/);
  assert.equal(parent.root.style.display,'block');
  close.onclick({isTrusted:true,stopPropagation(){}});tick();
  listeners.playing({target:new Video()});tick();assert.equal(parent.root.style.display,'none');
  ctx.location.href='https://site.test/b';tick();assert.equal(parent.root.style.display,'block');
  close.onclick({isTrusted:true,stopPropagation(){}});tick();assert.equal(parent.root.style.display,'none');
  playlist=true;ctx.location.href='https://site.test/list';tick();
  const video=new Video();video.currentSrc='blob:local';listeners.playing({target:video});
  await button.onclick({isTrusted:true});assert.equal(menu.hidden,false);assert.equal(submit.hidden,true);
  assert.equal(chosen.length,2);menu.value='0';menu.onchange();await submit.onclick({isTrusted:true});
  assert.equal(replies.filter(m=>m.action==='enqueue').at(-1).url,'https://authorized.test/feature.mp4');
  // play may fire before the first loadstart even though the blob was fetched earlier.
  const urls=['one','two','three'].map(n=>'https://fixture.test/'+n+'.m3u8?sig=a%2Fb');
  const observedAt=Date.now()/1000-1;
  let valid=false;
  ctx.chrome.runtime.sendMessage=async m=>{
    replies.push(m);
    if(m.action==='status')return {status:'Tamamlananlar'};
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
  await submit.onclick({isTrusted:true});assert.equal(replies.filter(m=>m.action==='enqueue').at(-1).url,urls[1]);
  console.log('Sentetik dinamik HTML5 oynatıcı, düğme, kalite seçimi ve kuyruğa gönderme geçti.');
})().catch(e=>{console.error(e);process.exit(1)});

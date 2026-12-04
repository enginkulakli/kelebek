const assert=require('node:assert/strict'), fs=require('node:fs'), vm=require('node:vm');
const events=()=>({addListener(){}});
const ctx=vm.createContext({URL,Date,importScripts(){},chrome:{webRequest:{onHeadersReceived:events()},tabs:{onRemoved:events()},runtime:{onMessage:events()}}});
for(const file of ['source','background'])vm.runInContext(fs.readFileSync('extension/'+file+'.js','utf8'),ctx);
for(const [url,type,result] of [
  ['https://s/v.mp4?auth=abc','',true],['https://s/v.webm','',true],['https://s/v.m3u8','',true],
  ['https://s/x','application/vnd.apple.mpegurl',true],['https://s/v.mpd','',true],['https://s/x','image/png',false]
]) assert.equal(ctx.mediaType(url,type),result);
console.log('MP4, WebM, HLS, DASH ve resim filtresi geçti.');

const player='https://embed.example/watch';
const manifest='https://cdn.example/movie.m3u8';
assert.deepEqual(Array.from(ctx.mediaCandidates(player,'blob:abc',null,[manifest,'https://cdn.example/segment.mp4'])),[manifest,player]);
assert.deepEqual(Array.from(ctx.mediaCandidates(player,'blob:abc',null,[manifest,'https://cdn.example/other.mpd'])),[manifest,'https://cdn.example/other.mpd',player]);
assert.equal(Array.from(ctx.mediaCandidates('https://www.youtube.com/watch?v=x','blob:x',null,[manifest]))[0],'https://www.youtube.com/watch?v=x');
let capture;
const observe=ctx.observeMedia({webRequest:{onHeadersReceived:{addListener(fn){capture=fn}}}});
capture({url:'https://cdn.example/play?id=123',tabId:2,frameId:4,statusCode:200,responseHeaders:[{name:'Content-Type',value:'application/dash+xml'}]});
assert.equal(observe({tab:{id:2},frameId:4}).length,1);
assert.equal(observe({tab:{id:2},frameId:5}).length,0);
const manifestResponse={url:'https://cdn.example/stream?ticket=private',tabId:3,frameId:7,statusCode:200,documentId:'active',responseHeaders:[{name:'Content-Type',value:'application/vnd.apple.mpegurl'}]};
capture(manifestResponse);
for(let i=0;i<15;i++) capture({...manifestResponse,url:'https://cdn.example/'+i+'.mp4',responseHeaders:[]});
const frame={tab:{id:3},frameId:7,documentId:'active'};
assert.deepEqual(Array.from(ctx.mediaCandidates(player,'blob:xyz',null,observe(frame))),[manifestResponse.url,player]);
assert.equal(observe({...frame,documentId:'next'}).length,0);
assert.equal(ctx.mediaKind('https://cdn.example/123.m4s','video/mp4'),'');
// Safari may omit documentId. A response associated with a previous iframe page
// must not be offered, even when the frame ID is reused.
capture({...manifestResponse,tabId:4,documentId:undefined,documentUrl:'https://embed.example/old'});
assert.equal(observe({tab:{id:4},frameId:7,url:'https://embed.example/new'}).length,0);
assert.equal(observe({tab:{id:4},frameId:7,url:'https://embed.example/old#player'})[0].http,200);
assert.equal(ctx.probeReason({error:'Başlık bilgisi alınamadı.'}),'unknown');
assert.equal(ctx.probeReason({formats:[]}), 'format');
assert.equal(ctx.probeReason({reason:'unsupported',error:'Çözümlenemedi.'}), 'unsupported');
let before,after;
const channel=ctx.observeMedia({webRequest:{
  onBeforeSendHeaders:{addListener(fn){before=fn}},
  onHeadersReceived:{addListener(fn){after=fn}}
}});
channel.watch(frame,true);
const req={...manifestResponse,requestId:'fixture',method:'GET'};
before({...req,requestHeaders:[{name:'Referer',value:'PRIVATE'},{name:'Cookie',value:'PRIVATE'}]});
after(req);
const fact=channel.http(frame)[0];
assert.equal(fact.http,200);assert.equal(fact.requestVerb,'GET');assert.equal(fact.hasReferer,true);
assert.equal(fact.hasOrigin,false);assert(!JSON.stringify(fact).includes('PRIVATE'));
channel.watch(frame,false);assert.equal(channel.http(frame).length,0);
let captureRequest,captureResponse;
const safari=ctx.observeMedia({webRequest:{
  onBeforeSendHeaders:{addListener(fn){captureRequest=fn}},
  onHeadersReceived:{addListener(fn){captureResponse=fn}}
}},true);
const media={url:'https://embed.example/entry.m3u8',tabId:4,frameId:2,documentId:'fixture',
  documentUrl:'https://embed.example/watch',requestId:'ref',method:'GET',statusCode:200,responseHeaders:[]};
const sender={tab:{id:4},frameId:2,documentId:'fixture',url:media.documentUrl};
captureRequest({...media,requestHeaders:[{name:'Referer',value:media.documentUrl}]});
captureResponse(media);
assert.equal(safari.referer(sender,media.url),media.documentUrl);
assert.equal(safari.referer({...sender,frameId:3},media.url),undefined);
assert(!JSON.stringify(safari(sender)).includes('"referer"'));
assert.equal(safari.refererDecision(sender,media.url).decision,'ready');
captureRequest({...media,requestHeaders:[{name:'Referer',value:'https://other.example/watch?secret=1#frag'}]});
captureResponse(media);
const cross=safari.refererDecision(sender,media.url);
assert.equal(cross.decision,'crossOrigin');assert.equal(cross.hasReferer,true);assert.equal(cross.value,'https://other.example/');
captureRequest({...media,requestHeaders:[{name:'Referer',value:'https://embed.example/watch?id=42#t=10'}]});
captureResponse(media);
const sameQuery=safari.refererDecision(sender,media.url);
assert.equal(sameQuery.decision,'ready');assert.equal(sameQuery.value,'https://embed.example/watch');
captureRequest({...media,requestHeaders:[{name:'Referer',value:'https://other.example/watch'},{name:'Cookie',value:'cf=1'}]});
captureResponse(media);
const cred=safari.refererDecision(sender,media.url);
assert.equal(cred.decision,'credentialedRequest');assert.equal(cred.value,'https://other.example/');
const extless={...media,requestId:'extless',url:'https://cdn.example/manifest?id=9',responseHeaders:[{name:'Content-Type',value:'application/vnd.apple.mpegurl'}]};
captureRequest({...extless,requestHeaders:[{name:'Referer',value:'https://embed.example/player?v=9'}]});
captureResponse(extless);
assert.equal(safari.referer(sender,extless.url),'https://embed.example/');
const realNow=Date.now;
Date.now=()=>realNow()+600000;
assert.equal(safari.referer(sender,extless.url),'https://embed.example/');
Date.now=()=>realNow()+1900000;
assert.equal(safari.refererDecision(sender,extless.url).decision,'observationExpired');
Date.now=realNow;
captureRequest({...media,requestHeaders:[]});
captureResponse(media);
const hidden=safari.refererDecision(sender,media.url);
assert.equal(hidden.decision,'headerNotVisible');assert.equal(hidden.value,'https://embed.example/watch');
assert.equal(safari.refererDecision({...sender,frameId:3},media.url).decision,'noMatchingFrameRequest');
assert.equal(safari.refererDecision({...sender,frameId:3},media.url).value,undefined);

const mp4={...media,requestId:'mp4',url:'https://cdn.example/movie.mp4',statusCode:206};
captureRequest({...mp4,requestHeaders:[{name:'Referer',value:sender.url},
  {name:'User-Agent',value:'Fixture Safari'}, {name:'Cookie',value:'cookie-secret'},
  {name:'Authorization',value:'authorization-secret'}]});
captureResponse(mp4);
const direct=safari.refererDecision(sender,mp4.url);
assert.equal(direct.value,'https://embed.example/');
assert.equal(direct.userAgent,'Fixture Safari');
assert(!JSON.stringify(direct).includes('secret'));
assert.equal(safari.refererDecision({...sender,documentId:'previous'},mp4.url).userAgent,undefined);

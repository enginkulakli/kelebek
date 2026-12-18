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
captureRequest({...media,requestHeaders:[{name:'Referer',value:'https://other.example/watch'}]});
captureResponse(media);
const blocked=safari.refererDecision(sender,media.url);
assert.equal(blocked.decision,'crossOrigin');assert.equal(blocked.hasReferer,true);assert.equal(blocked.value,undefined);
captureRequest({...media,requestHeaders:[]});
captureResponse(media);
assert.equal(safari.refererDecision(sender,media.url).decision,'headerNotVisible');
assert.equal(safari.refererDecision({...sender,frameId:3},media.url).decision,'noMatchingFrameRequest');
const mime={...media,url:'https://embed.example/manifest',type:'xmlhttprequest',requestId:'mime'};
for(const [type,expected] of [['application/json',undefined],['application/vnd.apple.mpegurl',media.documentUrl]]){
  captureRequest({...mime,requestHeaders:[{name:'Referer',value:media.documentUrl}]});
  captureResponse({...mime,responseHeaders:[{name:'Content-Type',value:type}]});
  assert.equal(safari.referer(sender,mime.url),expected);
  assert.equal(safari.referer({...sender,documentId:'other'},mime.url),undefined);
}

const fs=require('node:fs'), vm=require('node:vm'), assert=require('node:assert/strict');
const [origin]=process.argv.slice(2);
const sandbox=vm.createContext({location:new URL(origin),URL,fetch,AbortController,AbortSignal,TextDecoder,btoa,
  longTest:process.env.KELEBEK_LONG_HLS==='1',
  crypto:require('node:crypto').webcrypto,atob,setTimeout,clearTimeout,WebSocket:globalThis.WebSocket,
  browser:{runtime:{sendMessage:async m=>(await fetch(origin+'/bridge',{method:'POST',body:JSON.stringify(m)})).json()}}});
// Lose the 151st ACK after the Swift writer committed that block. On the
// replacement connection the exact same block must be accepted idempotently.
let lost=0,connections=0;
if(globalThis.WebSocket){
  sandbox.WebSocket=class extends WebSocket {
    constructor(url){
      super(url);
      const first=++connections===1;
      let replies=0;
      this.addEventListener('message',event=>{
        if(first && ++replies===151){
          event.stopImmediatePropagation();
          lost++;
          this.close();
        }
      });
    }
  };
}
vm.runInContext(fs.readFileSync('safari/block-stream.js','utf8')+'\nglobalThis.dispatch=transferBlocks;',sandbox);
const native=sandbox.browser.runtime.sendMessage;
let nativeChunks=0;
sandbox.browser.runtime.sendMessage=m=>sandbox.dispatch(m,async request=>{
  if(request.action==='browser-hls-chunk')nativeChunks++;
  return native(request);
});
vm.runInContext(fs.readFileSync('safari/browser-download.js','utf8')+'\nglobalThis.media=browserMedia;',sandbox);
const test=vm.runInContext("const assert=globalThis.check;\n"+fs.readFileSync('tests/browser-context-case.js','utf8'),
  Object.assign(sandbox,{check:assert,Array}));
test().then(result=>{
  if(globalThis.WebSocket)assert.equal(nativeChunks,0,'Yerel şifreli kanal kullanılmadı');
  if(globalThis.WebSocket){
    assert.equal(lost,1);
    console.log('ACK_151_RECONNECTED', {lost,connections,nativeChunks});
  }
  console.log(result);
}).catch(e=>{console.error(e);process.exitCode=1});

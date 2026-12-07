const fs=require('node:fs'), vm=require('node:vm'), assert=require('node:assert/strict');
const [origin]=process.argv.slice(2);
const sandbox=vm.createContext({location:new URL(origin),URL,fetch,AbortController,TextDecoder,btoa,
  browser:{runtime:{sendMessage:async m=>(await fetch(origin+'/bridge',{method:'POST',body:JSON.stringify(m)})).json()}}});
vm.runInContext(fs.readFileSync('safari/browser-download.js','utf8')+'\nglobalThis.media=browserMedia;',sandbox);
const test=vm.runInContext("const assert=globalThis.check;\n"+fs.readFileSync('tests/browser-context-case.js','utf8'),
  Object.assign(sandbox,{check:assert,Array}));
test().then(console.log,e=>{console.error(e);process.exitCode=1});

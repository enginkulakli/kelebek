const fs=require('node:fs'),vm=require('node:vm'),{randomUUID}=require('node:crypto'),assert=require('node:assert/strict');
const url=new URL(process.argv[2]),messages=[];
const context=vm.createContext({URL,location:url,AbortController,AbortSignal,TextEncoder,TextDecoder,btoa,setTimeout,clearTimeout,
  fetch:async target=>{assert.equal(target,url.href);return new Response(fs.readFileSync(process.argv[3]))},
  browser:{runtime:{sendMessage:async m=>{messages.push({...m,playerOrigin:url.origin});return {ok:true,jobId:m.jobId,plan:true}}}}});
const media=vm.runInContext(fs.readFileSync('safari/browser-download.js','utf8')+';browserMedia',context);
(async()=>{
  const signal=new AbortController().signal;
  const [entry]=await media.discover([url.href],url.href,signal);
  const choice={...entry.choices[0],handoff:true,desktopPlan:true,expectsAudio:true};
  await media.transfer(randomUUID(),choice,signal,()=>{});
  assert(messages[0].plan && messages.at(-1).action==='browser-hls-commit');
  fs.writeFileSync(process.argv[4],JSON.stringify(messages));
})();

// Opt-in page-world companion. No request headers, cookies or bodies are read.
// A hint is usable only if the isolated observer independently saw the URL.
(()=>{
  if(typeof browser!=="undefined" && browser.runtime?.id)return;
  const emit=(url,status,type)=>{
    if(status!==200 || !/^(application|audio)\/(x-|vnd\.apple\.)?mpegurl\s*(;|$)/i.test(type||""))return;
    const u=new URL(url);
    if(u.protocol==="https:" && u.origin===location.origin && !u.username && !u.password)
      document.dispatchEvent(new CustomEvent("kelebek-playlist-type",{detail:u.href}));
  };
  const original=window.fetch;
  if(original)window.fetch=function(input,init){
    const result=Reflect.apply(original,this,arguments);
    try{
      if((init?.method||input?.method||"GET").toUpperCase()==="GET")
        result.then(r=>{if(!r.redirected)emit(r.url,r.status,r.headers.get("content-type"))}).catch(()=>{});
    }catch{}
    return result;
  };
  const open=XMLHttpRequest.prototype.open;
  const handlers=new WeakMap();
  XMLHttpRequest.prototype.open=function(method){
    const result=Reflect.apply(open,this,arguments);
    try{
      const last=handlers.get(this);
      if(last)this.removeEventListener("load",last);
      if(typeof method==="string" && method.toUpperCase()==="GET"){
        const report=()=>{
          try{emit(this.responseURL,this.status,this.getResponseHeader("content-type"))}catch{}
        };
        handlers.set(this,report);
        this.addEventListener("load",report,{once:true});
      }
    }catch{}
    return result;
  };
})();

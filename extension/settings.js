chrome.storage.local.get({small:true,decorative:true,ads:true,diagnostics:false}).then(p=>{
  for (const [key,value] of Object.entries(p)) {
    const box=document.getElementById(key);
    if(box){box.checked=value;box.onchange=()=>chrome.storage.local.set({[key]:box.checked});}
  }
});

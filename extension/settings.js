chrome.storage.local.get({small:true,decorative:true,ads:true}).then(p=>{
  for (const [key,value] of Object.entries(p)) {
    const box=document.getElementById(key);
    if(box){box.checked=value;box.onchange=()=>chrome.storage.local.set({[key]:box.checked});}
  }
});

const experimental = document.getElementById('browserHLS');
browser.storage.local.get({browserHLS:true}).then(p=>{experimental.checked=p.browserHLS;});
experimental.onchange=()=>browser.storage.local.set({browserHLS:experimental.checked});

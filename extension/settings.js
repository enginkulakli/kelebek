chrome.storage.local.get({small:true,decorative:true,ads:true,diagnostics:false}).then(p=>{
  for (const [key,value] of Object.entries(p)) {
    const box=document.getElementById(key);
    if(box){box.checked=value;box.onchange=()=>chrome.storage.local.set({[key]:box.checked});}
  }
});

const scriptCheck = document.getElementById('script-check');
const scriptResults = document.getElementById('script-results');
scriptCheck.onclick = async () => {
  scriptCheck.disabled = true;
  scriptResults.textContent = 'Betik kayıtları inceleniyor…';
  try {
    const [tab] = await chrome.tabs.query({active:true,currentWindow:true});
    const site = new URL(tab?.url);
    if (!['https:', 'http:'].includes(site.protocol)) throw new Error();
    const found = await chrome.tabs.sendMessage(tab.id, {
      action:'inspect-devtools-script', origin:site.origin
    }, {frameId:0});
    if (!Array.isArray(found)) throw new Error();
    scriptResults.textContent = found.length
      ? site.origin + ' üzerinde gözlenen aday betikler:\n' + found.join('\n')
      : site.origin + ' üzerinde bu kontrolde aday betik gözlenmedi.';
  } catch {
    scriptResults.textContent = 'Sayfa incelenemedi. Kelebek’in bu siteye erişimini kontrol edin ve sayfayı yenileyin.';
  } finally {
    scriptCheck.disabled = false;
  }
};

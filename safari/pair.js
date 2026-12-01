document.getElementById('pair').onclick=async()=>{
 const key=document.getElementById('code').value.trim(), status=document.getElementById('status');
 if(!/^[A-Za-z0-9+/]{43}=$/.test(key)){status.textContent='Kelebek ayarlarındaki kodu yapıştırın.';return}
 try{
   const r=await browser.runtime.sendNativeMessage('tr.kelebek.indir',{key,request:{action:'probe',url:'https://example.invalid/eslestirme.mp4'}});
   if(!r?.formats)throw Error();
   await browser.storage.local.set({pairKey:key});document.getElementById('code').value='';status.textContent='Kelebek eşleştirildi.';
 }catch{status.textContent='Bağlantı kurulamadı. Kelebek açıkken kodu tekrar deneyin.'}
};

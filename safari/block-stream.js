// The background owns each short-lived capability. Neither the page nor the
// content script receives the port or the secret returned by Native Messaging.
const transferBlocks=(()=>{
  const jobs=new Map();

  function openStream({port,key}) {
    if(!Number.isInteger(port) || port<1 || port>65535)throw Error('port');
    const socket=new WebSocket('ws://127.0.0.1:'+port+'/');
    socket.binaryType='arraybuffer';
    const secret=crypto.subtle.importKey('raw',Uint8Array.from(atob(key),c=>c.charCodeAt(0)),
      'AES-GCM',false,['encrypt','decrypt']);
    function receive(event,timeout) {
      return new Promise((resolve,reject)=>{
        const timer=setTimeout(()=>finish(),timeout);
        function finish(value){
          clearTimeout(timer);
          socket.onclose=socket.onerror=socket[event]=null;
          if(value)resolve(value);
          else reject(Error('stream'));
        }
        socket[event]=finish;
        socket.onclose=socket.onerror=()=>finish();
      });
    }
    const ready=receive('onopen',3000).catch(()=>null);
    return {
      close(){socket.close();},
      async write({index,track,data}){
        if(!await ready || socket.readyState!==1)throw Error('offline');
        const raw=atob(data);
        const block=new Uint8Array(5+raw.length);
        new DataView(block.buffer).setUint32(0,index);
        block[4]=track;
        for(let i=0;i<raw.length;i++)block[5+i]=raw.charCodeAt(i);
        const iv=crypto.getRandomValues(new Uint8Array(12));
        const encrypted=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:new Uint8Array([1])},await secret,block);
        const packet=new Uint8Array(iv.length+encrypted.byteLength);
        packet.set(iv);
        packet.set(new Uint8Array(encrypted),iv.length);
        socket.send(packet);
        const reply=new Uint8Array((await receive('onmessage',10000)).data);
        const decoded=await crypto.subtle.decrypt({name:'AES-GCM',iv:reply.subarray(0,12),
          additionalData:new Uint8Array([2])},await secret,reply.subarray(12));
        const ack=JSON.parse(new TextDecoder().decode(decoded));
        if(ack.index!==index)throw Error('sequence');
        return ack;
      }
    };
  }

  function dispose(id){
    const job=jobs.get(id);
    if(!job)return;
    clearTimeout(job.timer);
    job.stream?.close();
    jobs.delete(id);
  }
  function touch(id,job){
    clearTimeout(job.timer);
    job.timer=setTimeout(()=>dispose(id),120000);
  }
  async function boundedNative(native,message){
    // Slightly longer than the Swift channel's 15 s transfer deadline.
    let timer;
    try{
      return await Promise.race([native(message),new Promise((_,reject)=>{
        timer=setTimeout(()=>reject(Error('timeout')),18000);
      })]);
    }finally{clearTimeout(timer);}
  }
  async function dispatch(message,native,sender){
    const {action,jobId}=message;
    if(action==='browser-hls-begin'){
      const blockStream=typeof WebSocket==='function' && !!globalThis.crypto?.subtle;
      const response=await boundedNative(native,{...message,blockStream:!!blockStream});
      if(!response?.ok)return response;
      const {blockStream:descriptor,...reply}=response;
      const job={replaySafe:reply.replaySafe===true,descriptor,
        tabId:sender?.tab?.id,frameId:sender?.frameId,documentId:sender?.documentId};
      if(descriptor && job.replaySafe){
        try {job.stream=openStream(descriptor);}catch { /* Use the authenticated native channel. */ }
      }
      jobs.set(jobId,job);
      touch(jobId,job);
      return reply;
    }
    if(action==='browser-hls-commit'||action==='browser-hls-abort')dispose(jobId);
    const job=jobs.get(jobId);
    if(!job || action!=='browser-hls-chunk')return boundedNative(native,message);
    touch(jobId,job);
    // A single lost socket must not send every remaining block through
    // Native Messaging. Reopen the same job once, retaining its sequence.
    if(job.stream){
      for(let attempt=0;attempt<2;attempt++){
        try{
          if(attempt){
            await new Promise(resolve=>setTimeout(resolve,200));
            if(jobs.get(jobId)!==job)throw Error('cancelled');
            job.stream=openStream(job.descriptor);
          }
          return await job.stream.write(message);
        } catch {
          job.stream?.close();
          job.stream=null;
          if(jobs.get(jobId)!==job)throw Error('cancelled');
        }
      }
    }
    // A lost ACK may follow a successful write. Only hosts verifying replay
    // index, track and digest can safely receive the same block again.
    for(let attempt=0; ;attempt++){
      try{
        const reply=await boundedNative(native,message);
        if(reply?.ok && reply.index!==undefined && reply.index!==message.index)throw Error('sequence');
        if(!job.replaySafe || attempt===2 || !['read','waiting','connect','send','timeout'].includes(reply?.reason))return reply;
      }catch(error){
        if(!job.replaySafe || attempt===2)throw error;
      }
      await new Promise(resolve=>setTimeout(resolve,250*(attempt+1)));
    }
  }
  // A lifetime port is independent of the block transport. A disappearing
  // frame cannot be relied on to await its own abort after navigation.
  dispatch.watch=(port,cancel)=>{
    const prefix='kelebek-transfer:';
    if(!port.name?.startsWith(prefix))return;
    const id=port.name.slice(prefix.length),job=jobs.get(id),sender=port.sender;
    if(!job || job.port || !sender?.tab || sender.tab.id!==job.tabId ||
       sender.frameId!==job.frameId || (job.documentId && sender.documentId!==job.documentId))return;
    job.port=port;
    port.onDisconnect.addListener(()=>{
      if(jobs.get(id)===job)void cancel(id);
    });
  };
  dispatch.tabClosed=(tabId,cancel)=>{
    for(const [id,job] of jobs)if(job.tabId===tabId)void cancel(id);
  };
  dispatch.hasStream=id=>!!jobs.get(id)?.stream;
  return dispatch;
})();

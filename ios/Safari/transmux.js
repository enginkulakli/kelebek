// One transmuxer per rendition preserves timestamps and fragment sequence numbers.
// Limit memory to one segment. Never pass unverified TS bytes to the MP4 inbox.
function makeTransmuxer(native=false){
  const mux=new muxjs.Transmuxer({remux:true});
  let first=true,output,kind;
  const invalid=()=>{throw Error("MPEG-TS parçası eksik veya desteklenmiyor. Şifresiz H.264/AAC gerekli.")};
  // mux.js produces streaming headers with unknown durations and per-track
  // sequence numbers. AVAssetReader needs a single file-wide fragment order.
  let sequence=0;
  function normalize(bytes,parent="",depth=0){
    if(depth>3)invalid();
    const view=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
    for(let i=0;i<bytes.length;){
      if(i+8>bytes.length)invalid();
      const size=view.getUint32(i);
      if(size<8 || size>bytes.length-i)invalid();
      const type=String.fromCharCode(...bytes.subarray(i+4,i+8));
      if(["moov","trak","mdia","moof"].includes(type)){
        normalize(bytes.subarray(i+8,i+size),type,depth+1);
      }else if(type==="mfhd" && parent==="moof"){
        if(size<16)invalid();
        view.setUint32(i+12,++sequence);
      }else if(["mvhd","tkhd","mdhd"].includes(type)){
        const field=type==="tkhd"?28:24;
        if(size<field+4 || bytes[i+8]!==0)invalid();
        view.setUint32(i+field,0);
      }
      i+=size;
    }
  }
  mux.on("data",segment=>{
    if(output || !segment.data?.length || !segment.initSegment?.length || (kind && segment.type!==kind))invalid();
    kind=segment.type;
    if(first)normalize(segment.initSegment);
    normalize(segment.data);
    output=first?[segment.initSegment,segment.data]:[segment.data];
    first=false;
  });
  if(native)return buffer=>{
    const data=new Uint8Array(buffer);
    if(!data.length || data.length%188)invalid();
    for(let i=0;i<data.length;i+=188){
      if(data[i]!==71 || data[i+1]&128 || data[i+3]&192 || !(data[i+3]&48))invalid();
    }
    output=null;
    mux.push(data);mux.flush();
    if(!output)invalid();
    const bytes=new Uint8Array(output.reduce((n,b)=>n+b.length,0));
    let pos=0;
    for(const part of output){bytes.set(part,pos);pos+=part.length}
    output=null;
    return bytes.buffer;
  };
  return async(response,range,signal)=>{
    const expected=range?range.end-range.start+1:Number(response.headers.get("Content-Length"));
    const reader=response.body.getReader();
    const limit=24*1024*1024;
    let size=0,tail=new Uint8Array(0);
    output=null;
    try{
      while(true){
        if(signal.aborted)throw Error("Aktarım iptal edildi.");
        const {done,value}=await reader.read();
        if(done)break;
        size+=value.length;
        if(size>limit)throw Error("MPEG-TS parçası 24 MB sınırını aşıyor.");
        const data=new Uint8Array(tail.length+value.length);
        data.set(tail);data.set(value,tail.length);
        const end=data.length-data.length%188;
        for(let i=0;i<end;i+=188){
          if(data[i]!==0x47 || data[i+1]&0x80 || data[i+3]&0xc0 || !(data[i+3]&0x30))invalid();
        }
        if(end)mux.push(data.subarray(0,end));
        tail=data.slice(end);
      }
      if(!size || tail.length || (expected>0 && expected!==size))invalid();
      mux.flush();
      if(!output)invalid();
      const result=new Response(new Blob(output,{type:"video/mp4"}));
      output=null;
      return result;
    }finally{await reader.cancel().catch(()=>{})}
  };
}

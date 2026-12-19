"""Original 1080p HLS. Verify decoded flashes against PCM bursts, not just labels."""
import array
import json
import os
from pathlib import Path
import re
import subprocess

MARKERS = (0.48, 6.0, 11.52)


def create(root, ffmpeg):
    folder = root/'sync'
    folder.mkdir()
    def hls(name, *inputs):
        subprocess.run([ffmpeg, '-v', 'error', *inputs, '-hls_segment_type', 'fmp4',
                        '-hls_time', '2', '-hls_list_size', '0', '-hls_fmp4_init_filename',
                        name+'-init.mp4', folder/(name+'.m3u8')], check=True)
    flashes = '+'.join(f'between(t,{t},{t+0.10})' for t in MARKERS)
    hls('picture', '-f', 'lavfi', '-i', 'testsrc2=s=1920x1080:r=25:d=12',
        '-vf', f"drawbox=x=0:y=0:w=120:h=120:c=black:t=fill,drawbox=x=0:y=0:w=120:h=120:c=white:t=fill:enable='{flashes}'",
        '-c:v', 'libx264', '-preset', 'ultrafast', '-g', '50', '-sc_threshold', '0')
    voice = os.environ.get('KELEBEK_TR_WAV')
    args = ['-f','lavfi','-i',f"aevalsrc=0.8*sin(2*PI*1100*t)*({flashes.replace(',',chr(92)+',')}):s=48000:d=12"]
    if voice:
        args += ['-i',voice,'-filter_complex',
                 '[1:a]aresample=48000,adelay=1000[voice];[0:a][voice]amix=inputs=2:duration=first:normalize=0']
    hls('tur', *args, '-c:a', 'aac', '-metadata:s:a:0', 'language=tur')
    hls('eng', '-f', 'lavfi', '-i', 'sine=frequency=300:d=12', '-c:a', 'aac')
    # Bundle the short AAC tail with the preceding fragment, keeping every sample.
    audio = folder/'tur.m3u8'
    playlist = audio.read_text()
    pairs = re.findall(r'#EXTINF:([\d.]+),\n([^\n]+)',playlist)
    assert len(pairs) in (6,7), pairs
    if len(pairs)==7:
        with (folder/pairs[5][1]).open('ab') as stream:
            stream.write((folder/pairs[6][1]).read_bytes())
    tail = sum(float(t) for t,_ in pairs[5:])+24.5447
    audio.write_text(playlist.split('#EXTINF:')[0]+''.join(f'#EXTINF:{t},\n{name}\n' for t,name in pairs[:5])+
                     f'#EXTINF:{tail:.6f},\n{pairs[5][1]}\n#EXT-X-ENDLIST\n')
    (folder/'master.m3u8').write_text(
        '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="eng",NAME="English",DEFAULT=YES,URI="eng.m3u8"\n'
        '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="tr-TR",NAME="Türkçe",DEFAULT=NO,URI="tur.m3u8"\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,AUDIO="a"\npicture.m3u8\n')
    for name in ('picture','tur'):
        manifest=(folder/(name+'.m3u8')).read_text()
        with (folder/(name+'.mp4')).open('wb') as output:
            for filename in [name+'-init.mp4']+re.findall(r'^([^#\n]+\.m4s)$',manifest,re.M):
                output.write((folder/filename).read_bytes())
    print('SYNC_FIXTURE', 'tr speech + markers' if voice else 'markers',flush=True)


def verify(root, ffmpeg, probe, output, streams):
    video,audio=streams
    assert (video['width'],video['height'],audio['tags']['language'])==(1920,1080,'tur')
    def packets(path,stream):
        values=json.loads(subprocess.check_output([probe,'-v','error','-select_streams',stream,
            '-show_packets','-show_entries','packet=pts_time,duration_time,data_hash','-show_data_hash',
            'sha256','-of','json',path]))['packets']
        return values
    for name,stream in [('picture','v:0'),('tur','a:0')]:
        source=packets(root/'sync'/(name+'.mp4'),stream)
        dest=packets(output,stream)
        assert [p['data_hash'] for p in source]==[p['data_hash'] for p in dest], name
        print('PACKET_MATCH', name, len(dest),flush=True)
        for part in range(6):
            # Verify the actual time span of each original fragment.
            inputs=[root/'sync'/(name+'-init.mp4'),root/'sync'/f'{name}{part}.m4s']
            single=root/'fragment.mp4'
            single.write_bytes(b''.join(f.read_bytes() for f in inputs))
            segment=packets(single,stream)
            start=float(segment[0]['pts_time'])
            end=float(segment[-1]['pts_time'])+float(segment[-1]['duration_time'])
            print('PTS',name,part,round(start,4),round(end,4),flush=True)
            assert abs(start-2*part)<0.06 and abs(end-2*(part+1))<0.06
        for src,dst in zip(source,dest):
            assert abs(float(src['pts_time'])-float(dst['pts_time']))<0.05
    def decode(*args):
        return subprocess.check_output([ffmpeg,'-v','error','-xerror','-i',output,*args,'-'])
    pixels=decode('-an','-vf','crop=100:100:0:0,scale=1:1','-pix_fmt','gray','-f','rawvideo')
    pcm=array.array('h',decode('-vn','-ac','1','-ar','48000','-f','s16le'))
    errors=[]
    for marker in MARKERS:
        frame=next(i for i,v in enumerate(pixels) if abs(i/25-marker)<0.18 and v>200)
        sample=next(i for i in range(int((marker-.18)*48000),int((marker+.18)*48000)) if abs(pcm[i])>6000)
        video_time=frame/25+float(video['start_time'])
        audio_time=sample/48000+float(audio['start_time'])
        errors.append(round(1000*(audio_time-video_time),2))
    assert max(map(abs,errors))<50,errors
    print('TR_SYNC_MS',errors,flush=True)

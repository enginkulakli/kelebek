"""Exercise publication checks with local H.264/AAC, including intentionally short tracks."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

import imageio_ffmpeg

ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
probe = 'build/root/Kelebek.app/Contents/Resources/media/ffprobe'
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    for name, height, seconds, sound in [
        ('normal', 720, 4, 4), ('silent', 720, 4, 0), ('short', 720, 3, 3),
        ('short-audio', 720, 4, 1), ('high', 1080, 4, 4)
    ]:
        audio = ['-f', 'lavfi', '-i', f'sine=d={sound}', '-c:a', 'aac'] if sound else []
        subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i',
                        f'testsrc2=s={height*16//9}x{height}:r=5:d={seconds}',
                        *audio, '-c:v', 'libx264', '-preset', 'ultrafast', root/(name+'.mp4')], check=True)
    subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i',
                    'testsrc2=s=1920x800:r=5:d=4', '-c:v', 'libx264', '-preset', 'ultrafast',
                    root/'wide.mp4'], check=True)
    subprocess.run([ffmpeg,'-v','error','-f','lavfi','-i','testsrc2=s=854x480:r=24:d=4',
                    '-f','lavfi','-i','sine=d=4','-vf',"select='not(between(t,1,1.5))',setsar=1280/1281:max=2000",
                    '-af',"aselect='not(between(t,1,1.5))'",'-fps_mode','vfr','-c:v','libx264',
                    '-preset','ultrafast','-c:a','aac','-output_ts_offset','0.1',root/'edited.mp4'],check=True)
    for name, audio in [
        ('padding', 'sine=d=3,apad=whole_dur=28.5447'),
        ('right', 'aevalsrc=0|0.1*sin(440*2*PI*t)*gte(t\\,28):d=28.5447'),
        ('too-long', 'sine=d=3,apad=whole_dur=36')
    ]:
        subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i', audio,
                        '-c:a', 'aac', '-metadata:s:a:0', 'language=tur', root/(name+'.mp4')], check=True)
    for name, duration, offset, lang in [('extra',28.5447,0,'tur'),('late',4,1,'tur'),('wrong',4,0,'eng')]:
        subprocess.run([ffmpeg,'-v','error','-f','lavfi','-i',f'sine=d={duration}',
                        '-c:a','aac','-output_ts_offset',str(offset),'-metadata:s:a:0','language='+lang,
                        root/(name+'.mp4')], check=True)
    subprocess.run(['build/browser-integrity'], env=dict(os.environ, HOME=directory, CFFIXED_USER_HOME=directory),
                   check=True, timeout=60)
    results = []
    for path in (root/'out').glob('*.m*'):
        result = json.loads(subprocess.check_output([probe, '-v', 'error', '-show_streams', '-show_format', '-of', 'json', path]))
        streams = result['streams']
        if streams[0]['height'] == 800:
            assert streams[0]['width'] == 1920 and streams[1]['tags']['language'] == 'tur'
            assert float(result['format']['duration']) > 28.5
        results.append((path.suffix, streams[0]['height'], len(streams)))
        subprocess.run([ffmpeg, '-v', 'error', '-xerror', '-i', path, '-f', 'null', '-'], check=True)
    assert sorted(results) == [('.mkv', 480, 2), ('.mkv', 720, 1), ('.mkv', 800, 2), ('.mkv', 1080, 2), ('.mp4', 720, 2)], results
    print('720p MP4 fallback, silent MKV and 1080p resumed MKV decoded')

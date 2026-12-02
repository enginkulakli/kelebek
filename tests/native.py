"""Exercise the packaged host's real stdio entry point without modifying user data."""
import json, pathlib, struct, subprocess, unittest
root = pathlib.Path(__file__).resolve().parents[1]
exe = root / 'build/root/Kelebek.app/Contents/MacOS/Kelebek'
origin = 'chrome-extension://' + (root/'extension-id.txt').read_text().strip() + '/'

def call(message, sender=origin):
    data = json.dumps(message).encode()
    result = subprocess.run([str(exe), sender], input=struct.pack('<I',len(data))+data,
                            capture_output=True, timeout=15)
    if result.returncode:
        return result.returncode
    size, = struct.unpack('<I', result.stdout[:4])
    assert size == len(result.stdout)-4
    return json.loads(result.stdout[4:])

class Native(unittest.TestCase):
    def test_direct(self):
        reply = call(dict(action='probe',url='https://example.org/film.mp4?v=9'))
        self.assertEqual(reply['formats'],[dict(id='best',label='Otomatik (En iyi kalite)')])
        self.assertEqual(reply['title'],'film')
    def test_scheme(self):
        self.assertIn('HTTP',call(dict(action='probe',url='file:///tmp/a.mp4'))['error'])
    def test_format(self):
        self.assertIn('format',call(dict(action='enqueue',url='https://example.org/a.mp4',format='a/b'))['error'])
    def test_foreign_extension(self):
        self.assertEqual(call({},'chrome-extension://unauthorized/'),2)
if __name__=='__main__':
    unittest.main()

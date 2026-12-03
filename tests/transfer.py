"""Integration with a local HTTP server, including a duplicate name and a failed download."""
import http.server, pathlib, subprocess, tempfile, threading, unittest
root=pathlib.Path(__file__).resolve().parents[1]
class Transfer(unittest.TestCase):
    def test_transfer(self):
        payload=b'\x00\x00\x00\x18ftypmp42'+b'0'*12000
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_HEAD(self):
                if self.path in ('/watch','/list'):
                    self.send_response(200)
                    self.send_header('Content-Type','text/html')
                    self.end_headers()
                    return
                if self.path not in ('/test.mp4','/other.mp4'):
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header('Content-Type','video/mp4')
                self.send_header('Content-Length',str(len(payload)))
                self.end_headers()
            def do_GET(self):
                self.do_HEAD()
                if self.path=='/test.mp4':
                    self.wfile.write(payload)
                elif self.path=='/other.mp4':self.wfile.write(payload[:-1]+b'1')
                elif self.path=='/list':self.wfile.write(b'<html><title>Liste</title><video src="/test.mp4"></video><video src="/other.mp4"></video></html>')
                elif self.path=='/watch':
                    self.wfile.write(b'<html><title>Video</title><video controls src="/test.mp4"></video></html>')
        with tempfile.TemporaryDirectory() as temp, http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
            threading.Thread(target=server.serve_forever,daemon=True).start()
            base='http://127.0.0.1:'+str(server.server_port)
            def run(path):
                return subprocess.run([root/'build/test-transfer',base+path,temp],capture_output=True,timeout=300)
            try:
                for name in ['Deneme.mp4','Deneme (1).mp4']:
                    self.assertEqual(run('/test.mp4').returncode,0)
                    self.assertEqual((pathlib.Path(temp)/name).read_bytes(),payload)
                failed=run('/yok.mp4')
                self.assertNotEqual(failed.returncode,0)
                self.assertIn('Sunucu medya isteğini reddetti',failed.stderr.decode())
                self.assertEqual(len(list(pathlib.Path(temp).iterdir())),2)
                web=run('/watch')
                self.assertEqual(web.returncode,0,web.stderr.decode())
                self.assertEqual((pathlib.Path(temp)/"Deneme (2).mp4").read_bytes(),payload)
                selected=subprocess.run([root/'build/test-transfer',base+'/list',temp,'--second'],capture_output=True,timeout=60)
                self.assertEqual(selected.returncode,0,selected.stderr.decode())
                self.assertEqual((pathlib.Path(temp)/"Deneme (3).mp4").read_bytes(),payload[:-1]+b'1')
            finally:
                server.shutdown()
if __name__=='__main__':
    unittest.main()

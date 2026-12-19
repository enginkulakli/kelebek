from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os, socket, subprocess, tempfile, threading, time
from pathlib import Path
class Server(BaseHTTPRequestHandler):
    ranges=[]
    disconnected=False
    def respond(self, head):
        if self.path in ('/403.mp4','/404.mp4'):
            self.send_error(int(self.path[1:4]))
            return
        length=524288
        val=self.headers.get("Range","")
        resume=bool(val) and self.path!="/norange.mp4"
        offset=int(val[6:].split("-")[0]) if resume else 0
        self.send_response(206 if resume else 200)
        self.send_header("ETag",'"fixture"')
        self.send_header("Content-Type","video/mp4")
        if resume:self.send_header("Content-Range",f"bytes {offset}-{length-1}/{length}")
        self.send_header("Content-Length",str(length-offset));self.end_headers()
        if head:return
        if resume:Server.ranges.append((self.path,offset))
        try:
            for pos in range(offset,length,8192):
                self.wfile.write(b"A"*min(8192,length-pos));self.wfile.flush()
                if self.path=="/disconnect.mp4" and pos>=65536 and not Server.disconnected:
                    Server.disconnected=True;self.connection.shutdown(socket.SHUT_RDWR);return
                time.sleep(.012)
        except (BrokenPipeError,ConnectionResetError):pass
    def do_GET(self):self.respond(False)
    def do_HEAD(self):self.respond(True)
if __name__=="__main__":
    with tempfile.TemporaryDirectory() as tmp,ThreadingHTTPServer(("127.0.0.1",0),Server) as srv:
        threading.Thread(target=srv.serve_forever,daemon=True).start()
        subprocess.run(["build/management","http://127.0.0.1:"+str(srv.server_port),tmp],check=True,timeout=160,
                       env=dict(os.environ,HOME=tmp,CFFIXED_USER_HOME=tmp))
        assert all(any(p=="/"+name+".mp4" and n>0 for p,n in Server.ranges) for name in ("range","disconnect"))
        srv.shutdown()

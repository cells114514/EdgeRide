import subprocess, tempfile, json, threading, os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
os.chdir(Path(__file__).resolve().parents[2])
files={'20261229_010203.fit':b'12345678.FITtest','20261229_010203.gpx':b'<gpx></gpx>','ride_001.fit':b'12345678.FIT'}
class Handler(BaseHTTPRequestHandler):
    def send(self,code,data):
        self.send_response(code)
        self.send_header('Content-Length',str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        if self.path=='/api/rides':
            self.send(200,json.dumps(dict(ticket='a'*32,files=[dict(n=n,s=len(v)) for n,v in files.items()])).encode())
        else:
            self.send(200,files[self.path.split('=')[1]])
    def do_POST(self):
        assert self.path=='/api/rides/clear' and self.headers.get('X-EdgeRide-Confirm')=='a'*32
        self.send(200 if files else 409,str(len(files)).encode())
        files.clear()
with tempfile.TemporaryDirectory() as tmp, HTTPServer(('127.0.0.1',0),Handler) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    out=Path(tmp)
    subprocess.run(['clang++','-std=c++17','-I../EdgeBoard/src','Tests/Archive/erase.cpp','-o',out/'erase'],check=True)
    subprocess.run([out/'erase'],check=True)
    subprocess.run(['xcrun','swiftc','-DARCHIVE_TEST','EdgeRide/RideArchive.swift','Tests/Archive/check.swift','-o',out/'test'],check=True)
    subprocess.run([out/'test',str(server.server_port)],check=True)

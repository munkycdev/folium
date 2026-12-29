import http.server, ssl, socket, sys, threading
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        print("ASKED", self.client_address[0], self.path, dict(self.headers), flush=True)
        b=b"made up"; self.send_response(200); self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
class S6(http.server.ThreadingHTTPServer): address_family=socket.AF_INET6
c=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("leaf.pem","leaf.key")
for k,a in ((http.server.ThreadingHTTPServer,"127.0.0.1"),(S6,"::1")):
    s=k((a,443),H); s.socket=c.wrap_socket(s.socket,server_side=True); threading.Thread(target=s.serve_forever).start()
print("up",flush=True)

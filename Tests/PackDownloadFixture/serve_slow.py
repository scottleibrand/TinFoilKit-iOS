"""Serve a predictable, throttled synthetic pack over TLS."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ssl
from time import sleep


class PackHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/sample.zim":
            self.send_error(404)
            return
        chunk = bytes(8192)
        self.send_response(200)
        self.send_header("Content-Length", str(len(chunk) * 256))
        self.send_header("ETag", '"tfk-download-progress-fixture"')
        self.send_header("Content-Type", "application/octet-stream")
        self.end_headers()
        try:
            for _ in range(256):
                self.wfile.write(chunk)
                self.wfile.flush()
                sleep(0.25)
        except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
            pass


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("certificate")
parser.add_argument("key")
args = parser.parse_args()

with ThreadingHTTPServer(("127.0.0.1", 0), PackHandler) as server:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(args.certificate, args.key)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    print(f"https://127.0.0.1:{server.server_port}/sample.zim", flush=True)
    server.serve_forever()

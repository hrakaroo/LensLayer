"""Run the compiled integration test with a changing, machine-local JSON endpoint."""
import http.server
import os
import subprocess
import sys
import threading

class Quotes(http.server.BaseHTTPRequestHandler):
    count = 0

    def do_GET(self):
        type(self).count += 1
        n = self.count
        self.send_response(503 if n == 2 else 200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(('{"price":%d}' % n).encode())

    def log_message(self, *args):
        pass

with http.server.HTTPServer(("127.0.0.1", 0), Quotes) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, LL_TEST_URL=f"http://127.0.0.1:{server.server_port}/quotes")
    code = subprocess.call(sys.argv[1:], env=env)
    server.shutdown()
    sys.exit(code)

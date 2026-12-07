#!/usr/bin/env python3
"""Kleiner Testserver fuer ob-imprint/test/run.sh. Nur auf 127.0.0.1.

  /current.html     liefert DOCROOT/current.html mit Status 200
  /status/<code>    liefert denselben Inhalt mit dem Status <code>
  /redirect         leitet mit 302 auf /current.html um

Schreibt den gewaehlten Port nach PORTFILE und jede Anfrage nach REQUESTLOG.
"""
import http.server
import os
import sys

docroot, portfile, requestlog = sys.argv[1:4]


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(requestlog, "a") as log:
            log.write(self.path + "\n")
        status = 200
        if self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/current.html")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path.startswith("/status/"):
            status = int(self.path.rsplit("/", 1)[1])
        elif self.path != "/current.html":
            status = 404
        with open(os.path.join(docroot, "current.html"), "rb") as f:
            body = f.read()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open(portfile + ".tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.replace(portfile + ".tmp", portfile)
server.serve_forever()

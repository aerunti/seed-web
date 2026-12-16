#!/usr/bin/env python3
"""TLS probes for the SeedWeb reverse-proxy suite.

Commands:
  inflight PORT RELOAD_CMD...
      Opens a TLS connection, sends part of a request's headers, runs the
      reload command, finishes the request, and requires an HTTP 200 response.
      Prints the status line on success; exits 1 otherwise.
  load PORT REQUESTS THREADS
      Runs concurrent keep-alive GET /login requests through TLS and prints
      samples/ok/bad/err and p50/p95/p99 latency in milliseconds.
  wait PORT SECONDS
      Waits until GET /login through TLS returns 200.
"""
import http.client
import socket
import ssl
import subprocess
import sys
import threading
import time

def ctx():
    c = ssl.create_default_context()
    c.check_hostname = False
    c.verify_mode = ssl.CERT_NONE
    return c

class V4HTTPSConnection(http.client.HTTPSConnection):
    """HTTPS connection pinned to loopback IPv4 while keeping Host/SNI localhost.

    Avoids localhost resolving to ::1: the reference configs and the auth
    server's trusted-proxy check use loopback IPv4.
    """
    def connect(self):
        raw = socket.create_connection(("127.0.0.1", self.port), self.timeout)
        self.sock = ctx().wrap_socket(raw, server_hostname=self.host)

def inflight(port, reload_cmd):
    raw = socket.create_connection(("127.0.0.1", port), timeout=10)
    conn = ctx().wrap_socket(raw, server_hostname="localhost")
    partial = b"GET /login HTTP/1.1\r\nHost: localhost\r\n"
    conn.sendall(partial)
    result = subprocess.run(reload_cmd, shell=True, capture_output=True, text=True)
    if result.returncode != 0:
        print("reload command failed: " + (result.stderr or result.stdout).strip(),
              file=sys.stderr)
        conn.close()
        return 1
    time.sleep(0.5)
    conn.sendall(b"\r\n")
    conn.settimeout(8)
    data = b""
    while b"\r\n" not in data:
        chunk = conn.recv(4096)
        if not chunk:
            break
        data += chunk
    conn.close()
    line = data.split(b"\r\n", 1)[0].decode("latin-1", "replace")
    if not line.startswith("HTTP/1.1 200") and not line.startswith("HTTP/1.0 200"):
        print("in-flight request after reload got: " + repr(line), file=sys.stderr)
        return 1
    print(line)
    return 0

def one_load(port, count, results, index):
    lat = []
    ok = 0
    bad = 0
    err = 0
    connection = None
    for _ in range(count):
        if connection is None:
            connection = V4HTTPSConnection("localhost", port, timeout=10)
        started = time.monotonic()
        try:
            connection.request("GET", "/login",
                               headers={"Connection": "keep-alive"})
            response = connection.getresponse()
            response.read()
            ms = (time.monotonic() - started) * 1000.0
            lat.append(ms)
            if 200 <= response.status < 400:
                ok += 1
            else:
                bad += 1
        except Exception:
            err += 1
            try:
                connection.close()
            except Exception:
                pass
            connection = None
        if connection is not None and connection.sock is None:
            connection = None
    results[index] = (lat, ok, bad, err)

def load(port, requests, threads):
    per = max(1, requests // threads)
    results = [None] * threads
    workers = []
    for i in range(threads):
        t = threading.Thread(target=one_load, args=(port, per, results, i))
        workers.append(t)
        t.start()
    for t in workers:
        t.join()
    latencies = []
    ok = bad = err = 0
    for item in results:
        if item is None:
            continue
        latencies.extend(item[0])
        ok += item[1]
        bad += item[2]
        err += item[3]
    if not latencies:
        print("load: no samples", file=sys.stderr)
        return 1
    latencies.sort()
    def pct(p):
        idx = min(len(latencies) - 1, int(round((len(latencies) - 1) * p)))
        return int(round(latencies[idx]))
    print("samples=%d ok=%d bad=%d err=%d p50=%dms p95=%dms p99=%dms" % (
        len(latencies), ok, bad, err, pct(0.50), pct(0.95), pct(0.99)))
    return 0

def wait(port, seconds):
    deadline = time.monotonic() + float(seconds)
    while time.monotonic() < deadline:
        try:
            conn = V4HTTPSConnection("localhost", port, timeout=2)
            conn.request("GET", "/login")
            response = conn.getresponse()
            response.read()
            conn.close()
            if response.status == 200:
                return 0
        except Exception:
            pass
        time.sleep(0.25)
    return 1

def main():
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    command = sys.argv[1]
    port = int(sys.argv[2])
    if command == "inflight":
        if len(sys.argv) < 4:
            return 2
        return inflight(port, " ".join(sys.argv[3:]))
    if command == "load":
        requests = int(sys.argv[3]) if len(sys.argv) > 3 else 200
        threads = int(sys.argv[4]) if len(sys.argv) > 4 else 4
        return load(port, requests, threads)
    if command == "wait":
        return wait(port, sys.argv[3] if len(sys.argv) > 3 else 10)
    print("unknown command: " + command, file=sys.stderr)
    return 2

if __name__ == "__main__":
    sys.exit(main())

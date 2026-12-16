#!/usr/bin/env python3
"""Disposable local OIDC provider fixture for SeedWeb end-to-end tests.

Usage: oidc_fixture.py WORKDIR PORT [CLIENT_ID]

Generates a local CA and localhost server certificate, two RSA signing keys,
and serves over HTTPS:
  GET  /.well-known/openid-configuration
  GET  /jwks                 active signing key set (RSA JWK, kid key1/key2)
  POST /token                exchanges code `nonce|challenge|subject[|rotate]`

The token endpoint checks the PKCE S256 verifier against the challenge and
signs an RS256 ID token with the active key. A code whose fourth field is
`rotate` activates key2 before signing, so a test can exercise unknown-kid
cache cooldown and refresh without a separate control channel.

Files written into WORKDIR: ca.pem (trust anchor for SSL_CERT_FILE),
server.pem/server.key and the RSA keys (test-only, never reused).
"""
import base64
import hashlib
import http.server
import json
import os
import ssl
import subprocess
import sys
import time
import urllib.parse

CLIENT_ID = "web-app"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def openssl(args, **kwargs):
    return subprocess.run(["openssl"] + args, check=True,
                          capture_output=True, **kwargs)


def prepare(workdir: str, port: int, client_id: str, subject: str = "sub-linked"):
    os.makedirs(workdir, exist_ok=True)
    ca_key = os.path.join(workdir, "ca.key")
    ca_pem = os.path.join(workdir, "ca.pem")
    server_key = os.path.join(workdir, "server.key")
    server_csr = os.path.join(workdir, "server.csr")
    server_pem = os.path.join(workdir, "server.pem")
    ext = os.path.join(workdir, "server.ext")
    key1 = os.path.join(workdir, "rsa1.pem")
    key2 = os.path.join(workdir, "rsa2.pem")
    if not os.path.exists(ca_pem):
        openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes",
                 "-keyout", ca_key, "-out", ca_pem, "-days", "2",
                 "-subj", "/CN=SeedWeb Test OIDC CA"])
    if not os.path.exists(server_pem):
        openssl(["req", "-newkey", "rsa:2048", "-nodes",
                 "-keyout", server_key, "-out", server_csr,
                 "-subj", "/CN=localhost"])
        with open(ext, "w") as fh:
            fh.write("subjectAltName=DNS:localhost,IP:127.0.0.1\n")
        openssl(["x509", "-req", "-in", server_csr, "-CA", ca_pem,
                 "-CAkey", ca_key, "-CAcreateserial", "-out", server_pem,
                 "-days", "2", "-extfile", ext])
    if not os.path.exists(key1):
        openssl(["genrsa", "-out", key1, "2048"])
    if not os.path.exists(key2):
        openssl(["genrsa", "-out", key2, "2048"])

    def jwk(kid: str, path: str) -> dict:
        mod = openssl(["rsa", "-in", path, "-modulus", "-noout"]).stdout.decode()
        mod_hex = mod.strip().split("=", 1)[1]
        return {"kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256",
                "n": b64url(bytes.fromhex(mod_hex)), "e": "AQAB"}

    return {
        "ca_pem": ca_pem, "server_pem": server_pem,
        "server_key": server_key,
        "keys": {"key1": key1, "key2": key2},
        "jwks": {"key1": jwk("key1", key1), "key2": jwk("key2", key2)},
        "active_kid": "key1",
        "issuer": "https://localhost:%d" % port,
        "client_id": client_id,
        "subject": subject,
    }


def make_handler(state):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def send_json(self, status, obj):
            body = json.dumps(obj, separators=(",", ":")).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            issuer = state["issuer"]
            path = urllib.parse.urlsplit(self.path).path
            if path == "/.well-known/openid-configuration":
                self.send_json(200, {
                    "issuer": issuer,
                    "authorization_endpoint": issuer + "/authorize",
                    "token_endpoint": issuer + "/token",
                    "jwks_uri": issuer + "/jwks",
                    "response_types_supported": ["code"],
                    "id_token_signing_alg_values_supported": ["RS256"],
                    "code_challenge_methods_supported": ["S256"],
                    "grant_types_supported": ["authorization_code"],
                    "token_endpoint_auth_methods_supported":
                        ["client_secret_basic", "none"],
                })
                return
            if path == "/jwks":
                kid = state["active_kid"]
                self.send_json(200, {"keys": [state["jwks"][kid]]})
                return
            if path == "/control/subject":
                qs = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
                subject = qs.get("subject", [""])[0]
                if not subject or len(subject) > 512 or any(
                        ord(c) < 33 or ord(c) == 127 for c in subject):
                    self.send_json(400, {"error": "invalid_subject"})
                    return
                state["subject"] = subject
                self.send_json(200, {"subject": subject,
                                     "issuer": state["issuer"]})
                return
            if path == "/authorize":
                qs = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
                one = lambda name: qs.get(name, [""])[0]
                client_id = one("client_id")
                redirect_uri = one("redirect_uri")
                response_type = one("response_type")
                state_value = one("state")
                nonce = one("nonce")
                challenge = one("code_challenge")
                method = one("code_challenge_method")
                if (client_id != state["client_id"] or
                        response_type != "code" or not redirect_uri or
                        not state_value or not nonce or not challenge or
                        method != "S256"):
                    self.send_json(400, {"error": "invalid_request"})
                    return
                subject = one("login_hint") or state["subject"]
                code = nonce + "|" + challenge + "|" + subject
                separator = "&" if "?" in redirect_uri else "?"
                location = (redirect_uri + separator +
                            "code=" + urllib.parse.quote(code, safe="") +
                            "&state=" + urllib.parse.quote(state_value, safe=""))
                self.send_response(302)
                self.send_header("Location", location)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            self.send_json(404, {"error": "not_found"})

        def sign_id_token(self, subject, nonce):
            kid = state["active_kid"]
            now = int(time.time())
            header = {"alg": "RS256", "typ": "JWT", "kid": kid}
            claims = {
                "iss": state["issuer"],
                "aud": state["client_id"],
                "sub": subject,
                "nonce": nonce,
                "iat": now,
                "exp": now + 600,
                "email": subject + "@example.test",
                "email_verified": True,
                "name": "Fixture " + subject,
            }
            enc = lambda obj: b64url(json.dumps(
                obj, separators=(",", ":")).encode())
            signing_input = (enc(header) + "." + enc(claims)).encode()
            signature = openssl(
                ["dgst", "-sha256", "-sign", state["keys"][kid]],
                input=signing_input).stdout
            return signing_input.decode() + "." + b64url(signature)

        def do_POST(self):
            path = urllib.parse.urlsplit(self.path).path
            if path != "/token":
                self.send_json(404, {"error": "not_found"})
                return
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length).decode("utf-8", "replace")
            form = urllib.parse.parse_qs(raw)
            code = form.get("code", [""])[0]
            verifier = form.get("code_verifier", [""])[0]
            parts = code.split("|")
            if len(parts) < 3:
                self.send_json(400, {"error": "invalid_grant"})
                return
            nonce, challenge, subject = parts[0], parts[1], parts[2]
            computed = b64url(hashlib.sha256(verifier.encode()).digest())
            if computed != challenge:
                self.send_json(400, {"error": "invalid_grant",
                                     "error_description": "PKCE mismatch"})
                return
            if len(parts) > 3 and parts[3] == "rotate":
                # Alternate keys across scenarios so a fresh database always
                # starts on a cached key and rotation introduces a new kid.
                state["active_kid"] = ("key2" if state["active_kid"] == "key1"
                                       else "key1")
            token = self.sign_id_token(subject, nonce)
            self.send_json(200, {"access_token": "fixture-access",
                                  "token_type": "Bearer",
                                  "id_token": token})

    return Handler


def main():
    if len(sys.argv) < 3:
        print("usage: oidc_fixture.py WORKDIR PORT [CLIENT_ID]", file=sys.stderr)
        return 2
    workdir = sys.argv[1]
    port = int(sys.argv[2])
    client_id = sys.argv[3] if len(sys.argv) > 3 else CLIENT_ID
    subject = sys.argv[4] if len(sys.argv) > 4 else "sub-linked"
    state = prepare(workdir, port, client_id, subject)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port),
                                             make_handler(state))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(state["server_pem"], state["server_key"])
    server.socket = context.wrap_socket(server.socket, server_side=True)
    print("oidc-fixture: ready on %s (CA %s)" % (state["issuer"],
                                                 state["ca_pem"]), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())

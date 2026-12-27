"""Stand-in for Telegram, Discord and Gmail: saves every received file and message below OUT."""
import email, email.policy, json, os, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True); lock = threading.Lock()

def store(kind, fields, files):
    with lock:
        n = len([f for f in os.listdir(OUT) if f.endswith('.json')]) + 1
        for name, data in files:
            open(os.path.join(OUT, name), 'wb').write(data)
        json.dump({'kind': kind, 'fields': fields, 'files': [(n_, len(d)) for n_, d in files]},
                  open(os.path.join(OUT, '%04d.json' % n), 'w', encoding='utf8'), ensure_ascii=False)

def parse(body, ctype):
    m = email.message_from_bytes(b'Content-Type: ' + ctype.encode() + b'\r\n\r\n' + body, policy=email.policy.HTTP)
    fields, files = {}, []
    for p in m.iter_parts():
        name = p.get_param('name', header='content-disposition'); fn = p.get_filename(); data = p.get_payload(decode=True)
        if fn: files.append((fn, data))
        else: fields[name] = data.decode('utf8')
    return fields, files

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.headers.get('Transfer-Encoding') == 'chunked':
            body = b''
            while True:
                size = int(self.rfile.readline(), 16)
                body += self.rfile.read(size); self.rfile.readline()
                if size == 0: break
        ct = self.headers.get('Content-Type', '')
        if 'multipart' in ct: fields, files = parse(body, ct)
        else:
            from urllib.parse import parse_qsl
            fields, files = dict(parse_qsl(body.decode())), []
        fail = os.path.join(OUT, 'fail')
        if 'BADTOKEN' in self.path or os.path.exists(fail):
            if os.path.exists(fail): os.remove(fail)
            return self.answer(401, '{"ok":false,"error_code":401,"description":"Unauthorized"}')
        kind = self.path.rsplit('/', 1)[-1] if '/bot' in self.path else 'discord'
        store(kind, fields, files)
        self.answer(200, '{"ok":true,"result":{}}')
    def answer(self, code, text):
        self.send_response(code); self.send_header('Content-Type', 'application/json'); self.end_headers(); self.wfile.write(text.encode())

class Mail:
    async def handle_DATA(self, server, session, envelope):
        m = email.message_from_bytes(envelope.content, policy=email.policy.default); files, text = [], ''
        for p in m.walk():
            if p.get_filename(): files.append((p.get_filename(), p.get_payload(decode=True)))
            elif p.get_content_type() == 'text/html': text = p.get_payload(decode=True).decode('utf8')
        store('mail', {'subject': str(m['Subject']), 'to': str(m['To']), 'text': text}, files)
        return '250 OK'

if __name__ == '__main__':
    from aiosmtpd.controller import Controller
    from aiosmtpd.smtp import AuthResult
    def auth(server, session, envelope, mechanism, data): return AuthResult(success=data.password == b'apppass123')
    Controller(Mail(), hostname='127.0.0.1', port=8025, authenticator=auth, auth_require_tls=False, data_size_limit=60_000_000).start()
    ThreadingHTTPServer(('127.0.0.1', 8081), H).serve_forever()

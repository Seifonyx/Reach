// Starts the PC program and the phone's code and joins them. Each listens on its own machine only; the packets go through
// the pipe to WSL, so no firewall is asked.
const { spawn } = require('child_process'), dgram = require('dgram'), fs = require('fs'), path = require('path');
const end = process.argv[2] === "end";        // "live.js end": the PC disconnects, and the phone may not come straight back
const PORT = 47801, code = path.join(__dirname, 'out', 'code.txt');
fs.rmSync(code, { force: true });
const host = spawn(path.join(__dirname, 'out', 'tests.exe'), ['serve', code].concat(end ? ['end'] : []), { stdio: 'inherit' });
let ended = null; host.on('exit', c => ended = c);

// In WSL: whatever the phone's code sends to 127.0.0.1:47801 comes out of the pipe, as its length, its port and its bytes.
const far = `
import os, socket, struct, threading
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", ${PORT})); s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 << 20)
def whole(n):
    b = b""
    while len(b) < n:
        x = os.read(0, n - len(b))
        if not x: os._exit(0)
        b += x
    return b
def back():
    while True:
        n, p = struct.unpack(">HH", whole(4)); s.sendto(whole(n), ("127.0.0.1", p))
threading.Thread(target=back, daemon=True).start()
while True:
    d, a = s.recvfrom(2048); os.write(1, struct.pack(">HH", len(d), a[1]) + d)
`;
const pipe = spawn('wsl', ['python3', '-u', '-c', 'import base64;exec(base64.b64decode("' + Buffer.from(far).toString('base64') + '"))'], { stdio: ['pipe', 'pipe', 'inherit'] });
const doors = new Map(); let rest = Buffer.alloc(0);
pipe.stdout.on('data', d => {
  rest = Buffer.concat([rest, d]);
  while (rest.length >= 4 && rest.length >= 4 + rest.readUInt16BE(0)) {
    const n = rest.readUInt16BE(0), port = rest.readUInt16BE(2), p = rest.subarray(4, 4 + n); rest = rest.subarray(4 + n);
    let s = doors.get(port);
    if (!s) {
      s = dgram.createSocket('udp4'); doors.set(port, s); s.bind(0, '127.0.0.1');
      s.on('message', m => { const h = Buffer.alloc(4); h.writeUInt16BE(m.length, 0); h.writeUInt16BE(port, 2); pipe.stdin.write(Buffer.concat([h, m])); });
    }
    s.send(p, PORT, '127.0.0.1');
  }
});
const stop = c => { pipe.kill(); if (ended === null) host.kill(); process.exit(c); };
const wait = setInterval(() => {
  if (!fs.existsSync(code) || !fs.readFileSync(code, 'utf8')) return;
  clearInterval(wait);
  const phone = spawn('wsl', ['bash', '-c', `~/build/reach-coretest ${end ? "ended" : "live"} ${fs.readFileSync(code, 'utf8')} 127.0.0.1 ${process.argv[2] || 6}`], { stdio: 'inherit' });
  phone.on('exit', c => setTimeout(() => stop(c || ended || 0), 1500));
}, 200);
setTimeout(() => stop(1), 50000);

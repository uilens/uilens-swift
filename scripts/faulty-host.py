#!/usr/bin/env python3
"""A preview host that misbehaves, for scripts/e2e-desktop.sh and for trying things by hand.

Starts the real host named by UILENS_REAL_HOST behind a proxy, and spoils one thing on the way to
the desktop. UILENS_FAULT says which:
  protocol   the host says that it speaks another major version
  index      the catalog is not an index
  oversized  the host announces a message larger than the protocol allows
  none       everything passes unchanged
Start it with: UILensApp --project <project> --host scripts/faulty-host.py
"""
import base64, json, os, socket, struct, subprocess, sys, tempfile, threading

fault = os.environ["UILENS_FAULT"]
desktop = socket.socket(socket.AF_UNIX)
desktop.connect(os.environ["UILENS_SOCKET"])

# A short path: a Unix socket's may have 103 characters.
folder = tempfile.mkdtemp(prefix="fault.", dir="/private/tmp")
path = os.path.join(folder, "s")
listener = socket.socket(socket.AF_UNIX)
listener.bind(path)
listener.listen(1)
real = subprocess.Popen([os.environ["UILENS_REAL_HOST"], *sys.argv[1:]], env={**os.environ, "UILENS_SOCKET": path})
host, _ = listener.accept()
os.unlink(path)
os.rmdir(folder)


def read(sock, count):
    data = b""
    while len(data) < count:
        part = sock.recv(count - len(data))
        if not part:
            real.kill()
            os._exit(0)
        data += part
    return data


def spoil(message):
    if fault == "protocol" and message["type"] == "hello":
        message["payload"]["version"]["major"] += 1
    if fault == "index" and message["type"] == "catalog":
        message["payload"]["index"] = base64.b64encode(b'{"schema": 1, "stories": "none"}').decode()
    return message


def to_desktop():
    while True:
        envelope = json.loads(read(host, struct.unpack(">I", read(host, 4))[0]))
        if fault == "oversized" and envelope["message"]["type"] == "catalog":
            desktop.sendall(struct.pack(">I", 0x7FFFFFFF))
            continue
        envelope["message"] = spoil(envelope["message"])
        data = json.dumps(envelope).encode()
        desktop.sendall(struct.pack(">I", len(data)) + data)


threading.Thread(target=to_desktop, daemon=True).start()
while True:
    header = read(desktop, 4)
    host.sendall(header + read(desktop, struct.unpack(">I", header)[0]))

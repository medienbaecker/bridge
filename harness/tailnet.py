import socket
import sys
import threading

port, target, login, name = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4]


def pipe(source, sink):
    try:
        while data := source.recv(65536):
            sink.sendall(data)
    except OSError:
        pass
    for end in (source, sink):
        try:
            end.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass


def serve(visitor):
    head = b""
    while b"\r\n\r\n" not in head:
        data = visitor.recv(65536)
        if not data:
            return visitor.close()
        head += data
    head, body = head.split(b"\r\n\r\n", 1)
    lines = [line for line in head.split(b"\r\n") if not line.lower().startswith((b"tailscale-", b"x-forwarded-", b"host:"))]
    lines[1:1] = [
        b"Host: mac.tail1234.ts.net:8443",
        b"X-Forwarded-For: 100.64.0.2",
        b"Tailscale-User-Login: " + login.encode(),
        b"Tailscale-User-Name: " + name.encode(),
    ]
    try:
        bridge = socket.create_connection(("127.0.0.1", target))
    except OSError:
        return visitor.close()
    bridge.sendall(b"\r\n".join(lines) + b"\r\n\r\n" + body)
    threading.Thread(target=pipe, args=(bridge, visitor), daemon=True).start()
    pipe(visitor, bridge)


listener = socket.create_server(("127.0.0.1", port), backlog=128)
while True:
    connection, _ = listener.accept()
    threading.Thread(target=serve, args=(connection,), daemon=True).start()

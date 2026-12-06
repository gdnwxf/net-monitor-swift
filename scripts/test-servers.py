"""自测用本地服务：不响应的 TCP（验证超时）与自签证书 HTTPS（验证 TLS 开关）。"""

import http.server
import os
import socket
import ssl
import threading

WORK = os.environ.get("SELFTEST_WORK", ".")
SILENT_PORT = 18099
HTTPS_PORT = 18443


def serve_silent() -> None:
    """接受连接后不返回任何数据，让客户端超时。"""
    listener = socket.socket()
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", SILENT_PORT))
    listener.listen(32)
    held = []
    while True:
        connection, _ = listener.accept()
        held.append(connection)


def serve_https() -> None:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(
        os.path.join(WORK, "cert.pem"), os.path.join(WORK, "key.pem")
    )
    server = http.server.HTTPServer(("127.0.0.1", HTTPS_PORT), http.server.SimpleHTTPRequestHandler)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()


if __name__ == "__main__":
    threading.Thread(target=serve_silent, daemon=True).start()
    serve_https()

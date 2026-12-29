from contextlib import closing
import hashlib
import json
import secrets
import socket
import tempfile
import threading
import unittest
from pathlib import Path
from http.client import HTTPConnection
import server


class StorageTest(unittest.TestCase):
    def test_private_storage(self):
        with tempfile.TemporaryDirectory() as folder:
            server.ROOT = Path(folder)
            server.RESERVE = 0
            server.prepare()
            token = secrets.token_hex(32)
            auth = {"Authorization": "Bearer " + token, "X-FP-Meta": "a"*60}
            data = secrets.token_bytes(1_100_000)
            key = secrets.token_hex(32)
            with server.ThreadingHTTPServer(("127.0.0.1", 0),server.Handler) as api:
                api.auth_hash = hashlib.sha256(token.encode()).hexdigest()
                threading.Thread(target=api.serve_forever,daemon=True).start()
                def req(method, path, code, body=None, headers=auth):
                    with closing(HTTPConnection(*api.server_address,timeout=4)) as conn:
                        conn.request(method,server.PREFIX+path,body,headers)
                        result=conn.getresponse()
                        self.assertEqual(result.status,code)
                        return result.read()
                try:
                    req("GET","list/0",401,headers={})
                    req("GET","../catalog.db",404)
                    req("PUT",key,401,data[:5],headers={})
                    req("PUT",key,400,b"")
                    with socket.create_connection(api.server_address,timeout=3) as conn:
                        conn.sendall((f"PUT {server.PREFIX}{key} HTTP/1.0\r\nAuthorization: Bearer {token}\r\n"
                                      f"X-FP-Meta: {'a'*60}\r\nContent-Length: 5\r\n\r\nx").encode())
                        conn.shutdown(socket.SHUT_WR)
                        while conn.recv(1024):
                            pass
                    self.assertEqual(json.loads(req("GET","list/0",200))["rows"],[])
                    self.assertFalse(list(server.ROOT.glob("*.part")))
                    reply=json.loads(req("PUT",key,201,data))
                    self.assertEqual(reply["sha"],hashlib.sha256(data).hexdigest())
                    req("PUT",key,409,b"other")
                    self.assertEqual(req("GET",key,200),data)
                    self.assertEqual(json.loads(req("GET","list/0",200))["used"],len(data))
                    self.assertFalse(json.loads(req("GET","list/1",200))["rows"])
                    server.QUOTA=len(data)
                    req("PUT",secrets.token_hex(32),507,b"full")
                    req("DELETE",key,501)
                    # 验证 prepare() 仅清理残余 .part 文件，不触碰已完成密文
                    orphan = server.ROOT / "upload-stale.part"
                    orphan.write_bytes(b"half")
                    server.prepare()
                    self.assertFalse(orphan.exists())
                    self.assertTrue((server.ROOT / key).is_file())
                    # 验证非法 X-FP-Meta 与并发写入锁返回 400 / 423
                    req("PUT", secrets.token_hex(32), 400, b"x",
                        headers={"Authorization": "Bearer " + token, "X-FP-Meta": "short"})
                    server.QUOTA = 10_000_000_000
                    server.WRITER.acquire()
                    try:
                        req("PUT", secrets.token_hex(32), 423, b"locktest")
                    finally:
                        server.WRITER.release()
                finally:
                    api.shutdown()


if __name__ == "__main__":
    unittest.main()

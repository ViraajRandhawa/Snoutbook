"""HTTP CONNECT -> SOCKS5 bridge for the berry image build (ADR-0032).

berry's direct path to PyPI's CDN drops to ~2 kB/s at times (measured
2026-11-21: 1.6 kB/s direct vs 4 MB/s through WARP) and fails the build.
pip speaks HTTP proxies natively but needs PySocks for SOCKS, which the base
image lacks, so install.sh runs this on loopback for the length of the build
and passes it as Docker's predefined HTTPS_PROXY build arg (not kept in the
image). Only CONNECT is supported; pip fetches everything over HTTPS.

    python3 connect_proxy.py [listen_port=3128] [socks=127.0.0.1:1080]
"""

from __future__ import annotations

import asyncio
import struct
import sys

LISTEN = int(sys.argv[1]) if len(sys.argv) > 1 else 3128
SOCKS_HOST, SOCKS_PORT = (sys.argv[2] if len(sys.argv) > 2 else "127.0.0.1:1080").split(":")


async def pipe(r: asyncio.StreamReader, w: asyncio.StreamWriter) -> None:
    try:
        while data := await r.read(65536):
            w.write(data)
            await w.drain()
    except (ConnectionError, asyncio.IncompleteReadError):
        pass
    finally:
        w.close()


async def handle(cr: asyncio.StreamReader, cw: asyncio.StreamWriter) -> None:
    try:
        head = await asyncio.wait_for(cr.readuntil(b"\r\n\r\n"), 30)
        method, target, _ = head.split(b"\r\n", 1)[0].decode().split(" ", 2)
        if method != "CONNECT":
            cw.write(b"HTTP/1.1 405 Method Not Allowed\r\n\r\n")
            return cw.close()
        host, port = target.rsplit(":", 1)
        sr, sw = await asyncio.open_connection(SOCKS_HOST, int(SOCKS_PORT))
        sw.write(b"\x05\x01\x00")
        if (await sr.readexactly(2)) != b"\x05\x00":
            raise ConnectionError("socks auth refused")
        h = host.encode()
        sw.write(b"\x05\x01\x00\x03" + bytes([len(h)]) + h + struct.pack(">H", int(port)))
        rep = await sr.readexactly(4)
        if rep[1] != 0:
            raise ConnectionError(f"socks connect failed {rep[1]}")
        skip = {1: 4, 4: 16}.get(rep[3])
        await sr.readexactly(skip + 2 if skip else (await sr.readexactly(1))[0] + 2)
        cw.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
        await cw.drain()
        await asyncio.gather(pipe(cr, sw), pipe(sr, cw))
    except Exception:
        try:
            cw.write(b"HTTP/1.1 502 Bad Gateway\r\n\r\n")
            cw.close()
        except Exception:
            pass


async def main() -> None:
    srv = await asyncio.start_server(handle, "127.0.0.1", LISTEN)
    async with srv:
        await srv.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())

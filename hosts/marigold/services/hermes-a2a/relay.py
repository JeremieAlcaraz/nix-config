#!/usr/bin/env python3
"""Fixed Hyacinth → Marigold A2A transport (infra#906). No HTTP or token handling."""

import asyncio
from contextlib import suppress
import logging
import socket

LISTEN = ('192.0.2.20', 9900)
PEER = '192.0.2.20'
BACKEND = ('127.0.0.1', 9901)
MAX_CONNECTIONS = 8
CONNECT_TIMEOUT = 3
SESSION_TIMEOUT = 360
LOG = logging.getLogger('hermes-a2a-relay')


async def copy(reader, writer):
    while data := await reader.read(65536):
        writer.write(data)
        await writer.drain()
    if writer.can_write_eof():
        writer.write_eof()


async def close(writer):
    writer.close()
    try:
        await asyncio.wait_for(writer.wait_closed(), 2)
    except (OSError, TimeoutError):
        writer.transport.abort()


class Relay:
    def __init__(self, peer=PEER, backend=BACKEND, limit=MAX_CONNECTIONS):
        self.peer = peer
        self.backend = backend
        self.limit = limit
        self.active = 0

    async def handle(self, client_reader, client_writer):
        address = client_writer.get_extra_info('peername')
        if not address or address[0] != self.peer:
            await close(client_writer)
            return
        if self.active >= self.limit:
            await close(client_writer)
            return
        self.active += 1
        upstream = None
        pumps = []
        try:
            async with asyncio.timeout(SESSION_TIMEOUT):
                backend_reader, upstream = await asyncio.wait_for(
                    asyncio.open_connection(*self.backend, family=socket.AF_INET), CONNECT_TIMEOUT
                )
                pumps.append(asyncio.create_task(copy(client_reader, upstream)))
                pumps.append(asyncio.create_task(copy(backend_reader, client_writer)))
                await asyncio.gather(*pumps)
        except (OSError, TimeoutError):
            LOG.info('authorized connection ended with transport error or timeout')
        finally:
            for pump in pumps:
                pump.cancel()
            if pumps:
                await asyncio.gather(*pumps, return_exceptions=True)
            try:
                if upstream is not None:
                    await close(upstream)
            finally:
                try:
                    await close(client_writer)
                finally:
                    self.active -= 1


async def main():
    relay = Relay()
    # Binding the exact IPv4 address fails if Tailscale has not assigned it.
    server = await asyncio.start_server(relay.handle, *LISTEN, family=socket.AF_INET, backlog=16)
    async with server:
        await server.serve_forever()


if __name__ == '__main__':
    logging.basicConfig(level=logging.INFO, format='%(name)s: %(message)s')
    with suppress(KeyboardInterrupt):
        asyncio.run(main())

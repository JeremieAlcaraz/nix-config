#!/usr/bin/env python3
"""Exercise actual local TCP connections; never bind the production port."""
import asyncio
from importlib.util import spec_from_file_location, module_from_spec
from pathlib import Path
import socket
import unittest
from unittest.mock import AsyncMock, patch

path = Path(__file__).resolve().parents[2] / 'hosts/marigold/services/hermes-a2a/relay.py'
spec = spec_from_file_location('relay', path)
relay = module_from_spec(spec)
spec.loader.exec_module(relay)


class RelayTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.hits = asyncio.Queue()
        self.backends = set()
        self.backend = await asyncio.start_server(self.handle_backend, '127.0.0.1', 0)
        self.addAsyncCleanup(self.stop_backend)

    async def handle_backend(self, reader, writer):
        self.backends.add(writer)
        self.hits.put_nowait(True)
        try:
            data = await reader.read()
            writer.write(b'echo:' + data)
            await writer.drain()
        finally:
            await relay.close(writer)
            self.backends.discard(writer)

    async def stop_backend(self):
        self.backend.close()
        await self.backend.wait_closed()
        for writer in list(self.backends):
            await relay.close(writer)

    async def frontend(self, peer='127.0.0.1', limit=8):
        service = relay.Relay(peer, self.backend.sockets[0].getsockname(), limit)
        server = await asyncio.start_server(service.handle, '127.0.0.1', 0)
        self.addAsyncCleanup(self.stop_frontend, server)
        return service, server.sockets[0].getsockname()

    async def stop_frontend(self, server):
        server.close()
        await server.wait_closed()

    async def test_allowed_peer_round_trip_after_client_half_close(self):
        _, addr = await self.frontend()
        reader, writer = await asyncio.open_connection(*addr)
        self.addAsyncCleanup(relay.close, writer)
        writer.write(b'synthetic probe')
        await writer.drain()
        writer.write_eof()
        self.assertEqual(await asyncio.wait_for(reader.read(), 2), b'echo:synthetic probe')
        self.assertTrue(self.hits.get_nowait())

    async def test_untrusted_socket_never_opens_backend(self):
        _, addr = await self.frontend(peer=relay.PEER)
        reader, writer = await asyncio.open_connection(*addr)
        self.addAsyncCleanup(relay.close, writer)
        with patch.object(relay.asyncio, 'open_connection', new_callable=AsyncMock) as upstream:
            try:
                self.assertEqual(await asyncio.wait_for(reader.read(), 2), b'')
            except ConnectionResetError:
                pass
            upstream.assert_not_called()
        self.assertTrue(self.hits.empty())

    async def test_capacity_refusal_never_opens_extra_backend(self):
        _, addr = await self.frontend(limit=1)
        _, first = await asyncio.open_connection(*addr)
        self.addAsyncCleanup(relay.close, first)
        await asyncio.wait_for(self.hits.get(), 2)
        reader, second = await asyncio.open_connection(*addr)
        self.addAsyncCleanup(relay.close, second)
        self.assertEqual(await asyncio.wait_for(reader.read(), 2), b'')
        self.assertTrue(self.hits.empty())

    async def test_backend_unavailable_closes_and_releases_capacity(self):
        with socket.socket() as closed_backend:
            # Bound but not listening, so no unrelated process owns the chosen port.
            closed_backend.bind(('127.0.0.1', 0))
            service, addr = await self.frontend()
            service.backend = closed_backend.getsockname()
            reader, writer = await asyncio.open_connection(*addr)
            self.addAsyncCleanup(relay.close, writer)
            self.assertEqual(await asyncio.wait_for(reader.read(), relay.CONNECT_TIMEOUT + 2), b'')
            async with asyncio.timeout(2):
                while service.active:
                    await asyncio.sleep(0.01)
            self.assertTrue(self.hits.empty())


if __name__ == '__main__':
    unittest.main()

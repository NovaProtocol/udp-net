# UDP Net

A generic localhost UDP transport for Factorio mods. It does not know what the
messages mean; it supplies framing, chunking, request/reply, duplicate
suppression and explicit errors.

## Why

Factorio mods can send UDP with `helpers.send_udp` and receive it with
`helpers.recv_udp`. Receiving is polled: no event is raised until the mod calls
`helpers.recv_udp()`. The socket is enabled per server instance with
`--enable-lua-udp <local-port>`. This library hides that contract behind one
small API.

## Install

Add `udp-net` as a dependency, then at the top of the consuming mod:

```lua
local net = require("__udp-net__.lib")

net.install({
    port = 8999,
    identity = function() return storage.instance end,
})
```

The library registers the UDP event and drains the socket every tick. Do not
register a second `on_udp_packet_received` handler or a second `on_nth_tick(1)`
handler in the same mod.

## API

| Call | Meaning |
|---|---|
| `net.emit(kind, payload)` | Send a flat event object with `kind`, `origin`, `origin_epoch`, `seq` and `ts`. |
| `net.send(port, message)` | Send an arbitrary framed message. |
| `net.on(kind, handler)` | Dispatch an incoming event by `kind`. |
| `net.handle(fn, handler)` | Expose an RPC function. |
| `net.request(port, fn, args, callback, options)` | Send an RPC request and receive the reply in `callback(result, error)`. |
| `net.mark_server()` | Mark this instance as the authoritative server after a manager handshake. |
| `net.is_server()` | True on a server. Uses `rcon` when present, single-player, or the manager handshake marker. |
| `net.poll()` | Drain the socket and retry pending requests. Already called every tick by `install`. |
| `net.stats()` | Current epoch, sequence and transport counters. |

## Envelope

Events keep the flat shape that a manager or companion service already reads:

```json
{"v":1,"kind":"connector_pod","origin":"nauvis","origin_epoch":"nauvis-123","seq":42,"ts":12345,"planet":"nauvis"}
```

RPC requests and replies use the same version and id:

```json
{"v":1,"kind":"rpc","id":"nauvis-123:7","fn":"report","args":[]}
{"v":1,"kind":"rpc_reply","id":"nauvis-123:7","ok":true,"result":{}}
```

Messages over 8 KiB are split into `udp_chunk` datagrams with a stable id, part
numbers, total length and a checksum. Reassembly has a 30-second TTL. The sender
caps a message at 1 MiB; a caller sending more must page its own data.

## Limits

- Localhost only. This is not a remote transport.
- UDP is unreliable. A request id is stable across retries; handlers must be
  idempotent or use the library's duplicate-reply cache.
- Factorio's receive buffer is 256 KB. Do not flood a paused or saving server.
- `recv_udp` does not run while the game is tick-paused. A server that starts
  from a paused save needs a bootstrap unpause before it can answer.
- The library does not provide authentication. Localhost processes can forge a
  datagram; keep the manager and the games in the same trust boundary.

## Release

```sh
python3 scripts/release.py                 # build only
python3 scripts/release.py --tag v1.0.0 --create-page
```

Publishing needs `GITHUB_TOKEN` and `MOD_PORTAL_KEY`. The GitHub release is the
manager's fallback; the mod portal release is what a player's client installs.
Both are required unless `--no-portal` is explicitly passed.

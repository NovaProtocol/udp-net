-- udp-net / lib/transport.lua
--
-- Datagrams, framing and chunk reassembly. This module never decides what a
-- message means; init.lua routes it after reassembly.

local codec = require("__udp-net__.lib.codec")
local state = require("__udp-net__.lib.state")

local M = {}

local last_failure = -math.huge

local function failure(message)
    if not state.debug_enabled() then
        return
    end
    if game.tick - last_failure >= 3600 then
        last_failure = game.tick
        log("[udp-net] " .. tostring(message))
    end
end

local function send_raw(port, text)
    local ok, err = pcall(function()
        helpers.send_udp(port, text)
    end)
    if not ok then
        failure("send_udp to " .. tostring(port) .. " failed: " .. tostring(err))
        return false
    end
    return true
end

local function send(port, message)
    message = message or {}
    message.v = message.v or codec.VERSION
    message.id = message.id or state.next_id()
    message.ts = message.ts or game.tick

    local text, err = codec.encode(message)
    if not text then
        failure("could not encode " .. tostring(message.kind) .. ": " .. tostring(err))
        return false
    end

    if #text <= codec.MAX_DATAGRAM then
        return send_raw(port, text)
    end

    if #text > 1024 * 1024 then
        failure("refusing a message larger than 1 MiB")
        return false
    end

    local parts = codec.split(text, codec.CHUNK_DATA)
    local checksum = codec.checksum(text)
    for index, part in ipairs(parts) do
        local ok = send_raw(port, codec.encode({
            v = codec.VERSION,
            kind = "udp_chunk",
            id = message.id,
            part = index,
            parts = #parts,
            total = #text,
            checksum = checksum,
            data = part,
        }))
        if not ok then
            return false
        end
    end
    return true
end

local function emit(kind, payload)
    if type(kind) ~= "string" or kind == "" then
        return false
    end
    payload = payload or {}

    local message = {
        v = codec.VERSION,
        kind = kind,
        origin = state.identity(),
        origin_epoch = state.epoch(),
        seq = state.next_seq(),
        ts = game.tick,
    }
    for key, value in pairs(payload) do
        if message[key] == nil then
            message[key] = value
        end
    end
    return send(state.port(), message)
end

local function receive(message)
    if type(message) ~= "table" then
        return nil
    end
    if message.kind ~= "udp_chunk" then
        return message
    end

    local id = message.id
    local parts = tonumber(message.parts)
    local part = tonumber(message.part)
    if type(id) ~= "string" or not parts or not part or parts < 1 or part < 1 or part > parts then
        failure("bad chunk header")
        return nil
    end

    local store = state.ensure()
    local entry = store.chunks[id]
    if not entry then
        entry = {
            parts = parts,
            total = tonumber(message.total) or 0,
            checksum = message.checksum,
            data = {},
            at = game.tick,
        }
        store.chunks[id] = entry
    end
    entry.data[part] = message.data or ""

    local count = 0
    for _ in pairs(entry.data) do
        count = count + 1
    end
    if count < entry.parts then
        return nil
    end

    local pieces = {}
    for index = 1, entry.parts do
        if type(entry.data[index]) ~= "string" then
            store.chunks[id] = nil
            return nil
        end
        pieces[#pieces + 1] = entry.data[index]
    end
    local text = table.concat(pieces)
    store.chunks[id] = nil

    if entry.total > 0 and #text ~= entry.total then
        failure("chunk length mismatch")
        return nil
    end
    if entry.checksum ~= nil and codec.checksum(text) ~= entry.checksum then
        failure("chunk checksum mismatch")
        return nil
    end

    return codec.decode(text)
end

local function expiring_chunks()
    local store = state.ensure()
    local now = game.tick
    for id, entry in pairs(store.chunks) do
        if now - (entry.at or 0) > 1800 then
            store.chunks[id] = nil
        end
    end
end

return {
    send = send,
    send_raw = send_raw,
    emit = emit,
    receive = receive,
    expiring_chunks = expiring_chunks,
}

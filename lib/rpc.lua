-- udp-net / lib/rpc.lua
--
-- Request/reply over the datagram transport. A request id is stable across a
-- retry, and a completed reply is cached briefly so a duplicate request does not
-- execute its handler twice.

local codec = require("__udp-net__.lib.codec")
local state = require("__udp-net__.lib.state")
local transport = require("__udp-net__.lib.transport")

local M = {}

local handlers = {}
local pending = {}

local RETRY_TICKS = 300
local MAX_ATTEMPTS = 3
local REPLY_TTL = 3600
local SEEN_LIMIT = 256

local function trim_replies()
    local store = state.ensure()
    local now = game.tick
    local count = 0
    for id, entry in pairs(store.reply_cache) do
        count = count + 1
        if now - (entry.at or 0) > REPLY_TTL then
            store.reply_cache[id] = nil
            count = count - 1
        end
    end
    if count <= SEEN_LIMIT then
        return
    end
    local ids = {}
    for id in pairs(store.reply_cache) do
        ids[#ids + 1] = id
    end
    table.sort(ids)
    for index = 1, #ids - SEEN_LIMIT do
        store.reply_cache[ids[index]] = nil
    end
end

local function send_reply(port, reply)
    local text, err = codec.encode(reply)
    if not text then
        return false, err
    end
    if #text <= codec.MAX_DATAGRAM then
        return transport.send_raw(port, text)
    end
    -- Replies are normally small. Let the transport chunk an envelope rather
    -- than silently dropping a large result.
    return transport.send(port, reply)
end

function M.register(fn, handler)
    if type(fn) == "string" and type(handler) == "function" then
        handlers[fn] = handler
    end
    return M
end

function M.handle(message, source_port)
    local id = message.id
    local fn = message.fn
    if type(id) ~= "string" or type(fn) ~= "string" then
        return false
    end

    local store = state.ensure()
    local cached = store.reply_cache[id]
    if cached then
        send_reply(source_port or message.reply_to or state.port(), cached.reply)
        return true
    end

    local handler = handlers[fn]
    local reply
    if not handler then
        reply = {v = codec.VERSION, kind = "rpc_reply", id = id, ok = false, error = "unknown fn: " .. fn}
    else
        local called, result = pcall(handler, table.unpack(message.args or {}))
        if called then
            reply = {v = codec.VERSION, kind = "rpc_reply", id = id, ok = true, result = result}
        else
            reply = {v = codec.VERSION, kind = "rpc_reply", id = id, ok = false, error = tostring(result)}
        end
    end

    store.reply_cache[id] = {at = game.tick, reply = reply}
    trim_replies()
    send_reply(source_port or message.reply_to or state.port(), reply)
    return true
end

function M.request(port, fn, args, callback, options)
    if type(fn) ~= "string" or fn == "" then
        return nil, "fn is required"
    end
    options = options or {}
    local id = state.next_id()
    pending[id] = {
        id = id,
        port = port,
        fn = fn,
        args = args or {},
        callback = callback,
        at = game.tick,
        attempts = 1,
        retry = tonumber(options.retry) or RETRY_TICKS,
        max = tonumber(options.max_attempts) or MAX_ATTEMPTS,
    }
    transport.send(port, {
        v = codec.VERSION,
        kind = "rpc",
        id = id,
        fn = fn,
        args = args or {},
        from = state.identity(),
        from_epoch = state.epoch(),
    })
    return id
end

function M.reply(message)
    local id = message.id
    if type(id) ~= "string" then
        return
    end
    local entry = pending[id]
    if not entry then
        return
    end
    pending[id] = nil
    if type(entry.callback) ~= "function" then
        return
    end
    if message.ok then
        entry.callback(message.result)
    else
        entry.callback(nil, message.error or "request failed")
    end
end

function M.poll()
    local now = game.tick
    for id, entry in pairs(pending) do
        if now - entry.at >= entry.retry then
            if entry.attempts >= entry.max then
                pending[id] = nil
                if type(entry.callback) == "function" then
                    entry.callback(nil, "request timed out: " .. tostring(entry.fn))
                end
            else
                entry.attempts = entry.attempts + 1
                entry.at = now
                transport.send(entry.port, {
                    v = codec.VERSION,
                    kind = "rpc",
                    id = id,
                    fn = entry.fn,
                    args = entry.args,
                    from = state.identity(),
                    from_epoch = state.epoch(),
                })
            end
        end
    end
end

return {
    register = M.register,
    handle = M.handle,
    request = M.request,
    reply = M.reply,
    poll = M.poll,
}

-- udp-net / lib/init.lua
--
-- The public API. Install once from a consuming mod's top-level chunk:
--
--   local net = require("__udp-net__.lib")
--   net.install({port = 8999, identity = function() return storage.instance end})
--
-- The library calls helpers.recv_udp() every tick. It is a polled API: without
-- that call no on_udp_packet_received event is dispatched.

local codec = require("__udp-net__.lib.codec")
local state = require("__udp-net__.lib.state")
local transport = require("__udp-net__.lib.transport")
local rpc = require("__udp-net__.lib.rpc")

local M = {}

local poll_failure = -math.huge
local installed = false

local function log_once(message)
    if game.tick - poll_failure < 3600 then
        return
    end
    poll_failure = game.tick
    log("[udp-net] " .. tostring(message))
end

local function on_packet(event)
    local message = codec.decode(event.payload)
    if not message then
        return
    end
    message = transport.receive(message)
    if not message then
        return
    end

    if message.kind == "rpc" then
        rpc.handle(message, event.source_port)
        return
    end
    if message.kind == "rpc_reply" then
        rpc.reply(message)
        return
    end
    if message.kind == "udp_hello" then
        state.mark_server()
    end

    local handler = state.handlers()[message.kind]
    if handler then
        local ok, err = pcall(handler, message, event)
        if not ok then
            log("[udp-net] handler " .. tostring(message.kind) .. " failed: " .. tostring(err))
        end
    end
end

local function poll()
    local ok, err = pcall(function()
        helpers.recv_udp()
    end)
    if not ok then
        log_once("recv_udp failed: " .. tostring(err))
    end
    transport.expiring_chunks()
    rpc.poll()
end

function M.install(options)
    if installed then
        state.configure(options)
        return M
    end
    installed = true
    state.configure(options)

    script.on_event(defines.events.on_udp_packet_received, on_packet)
    script.on_nth_tick(1, poll)
    script.on_init(function()
        state.ensure()
    end)
    script.on_configuration_changed(function()
        state.ensure()
    end)

    return M
end

function M.on(kind, handler)
    state.on(kind, handler)
    return M
end

function M.handle(fn, handler)
    rpc.register(fn, handler)
    return M
end

function M.emit(kind, payload)
    return transport.emit(kind, payload)
end

function M.send(port, message)
    return transport.send(port, message)
end

function M.request(port, fn, args, callback, options)
    return rpc.request(port, fn, args, callback, options)
end

function M.mark_server()
    state.mark_server()
end

function M.is_server()
    return state.is_server()
end

function M.identity()
    return state.identity()
end

function M.epoch()
    return state.epoch()
end

function M.reset_epoch()
    return state.reset_epoch()
end

function M.port()
    return state.port()
end

function M.poll()
    poll()
end

function M.stats()
    local storage_state = state.ensure()
    return {
        epoch = storage_state.epoch,
        seq = storage_state.seq,
        pending = 0,
        chunks = 0,
        server = storage_state.server,
    }
end

return M

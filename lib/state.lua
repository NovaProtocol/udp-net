-- udp-net / lib/state.lua
--
-- Persistent transport state. Everything that must survive a save belongs here;
-- module-level tables are only caches for the current process.

local M = {}

local config = {
    port = 8999,
    identity = nil,
    epoch = nil,
    debug = false,
}

local handlers = {}

local function now()
    return game and game.tick or 0
end

local function ensure()
    storage.udp_net = storage.udp_net or {}
    local state = storage.udp_net
    state.seq = state.seq or 0
    state.seen = state.seen or {}
    state.chunks = state.chunks or {}
    state.reply_cache = state.reply_cache or {}
    state.server = state.server or false
    if not state.epoch then
        state.epoch = string.format("%s-%d", tostring(M.identity()), now())
    end
    return state
end

function M.configure(options)
    options = options or {}
    config.port = tonumber(options.port) or config.port
    config.identity = options.identity
    config.epoch = options.epoch
    config.debug = options.debug == true
    return M
end

function M.identity()
    if type(config.identity) == "function" then
        local ok, value = pcall(config.identity)
        if ok and value ~= nil and value ~= "" then
            return tostring(value)
        end
    elseif config.identity ~= nil and config.identity ~= "" then
        return tostring(config.identity)
    end
    local state = storage and storage.udp_net
    return (state and state.identity) or "udp-net"
end

function M.epoch()
    local state = ensure()
    if config.epoch ~= nil and config.epoch ~= "" then
        return tostring(config.epoch)
    end
    return state.epoch
end

function M.reset_epoch()
    local state = ensure()
    state.seq = 0
    state.epoch = string.format("%s-%d", tostring(M.identity()), now())
    return state.epoch
end

function M.next_id()
    local state = ensure()
    state.seq = state.seq + 1
    return string.format("%s:%d", tostring(M.epoch()), state.seq)
end

function M.next_seq()
    local state = ensure()
    state.seq = state.seq + 1
    return state.seq
end

function M.port()
    return config.port
end

function M.debug_enabled()
    return config.debug == true
end

function M.handlers()
    return handlers
end

function M.on(kind, handler)
    if type(kind) == "string" and type(handler) == "function" then
        handlers[kind] = handler
    end
    return M
end

function M.mark_server()
    local state = ensure()
    state.server = true
end

function M.is_server()
    -- The engine's RCON global exists on a server and not on a client. It is
    -- still the most reliable role marker when a server has RCON enabled.
    if rcon ~= nil then
        return true
    end
    -- A single-player world is always authoritative on this machine.
    if not game.is_multiplayer() then
        return true
    end
    local state = storage and storage.udp_net
    return state ~= nil and state.server == true
end

function M.tick()
    return now()
end

return {
    configure = M.configure,
    identity = M.identity,
    epoch = M.epoch,
    reset_epoch = M.reset_epoch,
    next_id = M.next_id,
    next_seq = M.next_seq,
    port = M.port,
    debug_enabled = M.debug_enabled,
    handlers = M.handlers,
    on = M.on,
    mark_server = M.mark_server,
    is_server = M.is_server,
    tick = M.tick,
    ensure = ensure,
}

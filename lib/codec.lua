-- udp-net / lib/codec.lua
--
-- JSON and framing primitives. No game state and no transport.

local M = {}

M.VERSION = 1
M.MAX_DATAGRAM = 8192
M.CHUNK_DATA = 7600

local function encode(value)
    local ok, text = pcall(helpers.table_to_json, value)
    if not ok or type(text) ~= "string" then
        return nil, ok and "not a table" or tostring(text)
    end
    return text
end

local function decode(text)
    if type(text) ~= "string" or text == "" then
        return nil
    end
    local ok, value = pcall(helpers.json_to_table, text)
    if not ok or type(value) ~= "table" then
        return nil
    end
    return value
end

-- A cheap, dependency-free checksum. It is not cryptographic; it is only there
-- to reject a truncated or mixed chunk before it reaches a handler.
local function checksum(text)
    local value = 0
    for i = 1, #text do
        value = (value * 31 + text:byte(i)) % 4294967296
    end
    return value
end

local function split(text, size)
    local parts = {}
    for offset = 1, #text, size do
        parts[#parts + 1] = text:sub(offset, offset + size - 1)
    end
    return parts
end

return {
    VERSION = M.VERSION,
    MAX_DATAGRAM = M.MAX_DATAGRAM,
    CHUNK_DATA = M.CHUNK_DATA,
    encode = encode,
    decode = decode,
    checksum = checksum,
    split = split,
}

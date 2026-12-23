-- AuctionatorEzSync: high-density pure Lua 5.1 binary/Base91 wire codec.
-- Supports Auctionator plain ("<id>"), Forever suffix ("gr:<id>:<suffix>"), and ilvl gear ("g:<id>:<ilvl>") keys.
local _, AS = ...

local Codec = {}
AS.Codec = Codec

local floor, byte, char, concat, sort = math.floor, string.byte, string.char, table.concat, table.sort

Codec.MAX_PACKET_LEN = 254
Codec.BNET_MAX_LEN = 3980
Codec.PROTO_VERSION = "P1"
Codec.PROTO_V2 = "P2"
Codec.PROTO_V3 = "P3"
Codec.PROTO_V4 = "P4"
Codec.EXPORT_PREFIX = "!AEZ1:"
Codec.KEY_PLAIN = 0
Codec.KEY_SUFFIX = 1 -- Forever "gr:<id>:<suffix>"
Codec.KEY_ILVL = 2   -- "g:<id>:<ilvl>"

---------------------------------------------------------------------------
-- Base36 (safe past 2^32 on Windows Lua)
---------------------------------------------------------------------------
local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"

function Codec.B36(n)
    n = floor(n or 0)
    if n <= 0 then return "0" end
    local out = {}
    while n > 0 do
        local r = n % 36
        out[#out + 1] = B36:sub(r + 1, r + 1)
        n = floor(n / 36)
    end
    local rev = {}
    for i = #out, 1, -1 do rev[#rev + 1] = out[i] end
    return concat(rev)
end

function Codec.N36(s)
    if type(s) ~= "string" or s == "" then return nil end
    local n = 0
    for i = 1, #s do
        local c = byte(s, i)
        local d
        if c >= 48 and c <= 57 then
            d = c - 48
        elseif c >= 97 and c <= 122 then
            d = c - 87
        elseif c >= 65 and c <= 90 then
            d = c - 55
        else
            return nil
        end
        n = n * 36 + d
    end
    return n
end

---------------------------------------------------------------------------
-- LEB128 unsigned varints (exact up to 53-bit Lua doubles)
---------------------------------------------------------------------------
local function writeVarint(buf, n)
    n = floor(n)
    if n < 0 then n = 0 end
    while n >= 128 do
        buf[#buf + 1] = char((n % 128) + 128)
        n = floor(n / 128)
    end
    buf[#buf + 1] = char(n)
end

local function readVarint(s, pos)
    local len = #s
    local result = 0
    local mult = 1
    local count = 0
    while true do
        if pos > len then return nil, pos, "truncated varint" end
        count = count + 1
        if count > 8 then return nil, pos, "varint too long" end
        local b = byte(s, pos)
        pos = pos + 1
        if b < 128 then
            return result + b * mult, pos
        end
        result = result + (b - 128) * mult
        mult = mult * 128
    end
end

Codec.WriteVarint = writeVarint
Codec.ReadVarint = readVarint

---------------------------------------------------------------------------
-- 16-bit floating-point price codec (P2 compact mode)
-- 5-bit exponent (0..31) + 11-bit mantissa (0..2047)
--   e = 0: exact to 1 copper up to 20s 47c (0..2047c)
--   e = 1..31: relative error <= 1/2048 (0.049%), up to ~439M gold
---------------------------------------------------------------------------
local POW2_F16 = {}
do
    local v = 1
    for e = 0, 31 do
        POW2_F16[e] = v
        v = v * 2
    end
end

function Codec.EncodePrice16(copper)
    copper = floor(copper or 0)
    if copper <= 0 then return 0 end
    if copper <= 2047 then return copper end
    local e = 1
    while e < 31 do
        local m = floor(copper / POW2_F16[e] + 0.5)
        if m <= 2047 then
            return e * 2048 + m
        end
        e = e + 1
    end
    return 31 * 2048 + 2047
end

function Codec.DecodePrice16(u16)
    u16 = floor(u16 or 0)
    local e = floor(u16 / 256 / 8)
    local m = u16 % 2048
    return m * (POW2_F16[e] or 1)
end

---------------------------------------------------------------------------
-- 8-bit addon-channel safe escaping
-- Escapes: 0x00, 0x0A (\n), 0x0D (\r), 0x25 (%), 0x7C (|), 0xFE (escape)
---------------------------------------------------------------------------
local ESC_BYTE = 0xFE
local ESCAPED = {
    [0x00] = true,
    [0x0A] = true,
    [0x0D] = true,
    [0x25] = true,
    [0x7C] = true,
    [0xFE] = true,
}

function Codec.Encode8Bit(raw)
    local out = {}
    local n = 0
    for i = 1, #raw do
        local b = byte(raw, i)
        if ESCAPED[b] then
            n = n + 1
            out[n] = char(ESC_BYTE)
            n = n + 1
            out[n] = char((b + 1) % 256)
        else
            n = n + 1
            out[n] = char(b)
        end
    end
    return concat(out)
end

function Codec.Decode8Bit(encoded)
    if type(encoded) ~= "string" then return nil, "not a string" end
    local out = {}
    local n = 0
    local i = 1
    local len = #encoded
    while i <= len do
        local b = byte(encoded, i)
        if b == ESC_BYTE then
            if i == len then return nil, "dangling escape byte" end
            local orig = (byte(encoded, i + 1) - 1) % 256
            if not ESCAPED[orig] then return nil, "invalid escape sequence" end
            n = n + 1
            out[n] = char(orig)
            i = i + 2
        elseif ESCAPED[b] then
            return nil, "raw forbidden byte"
        else
            n = n + 1
            out[n] = char(b)
            i = i + 1
        end
    end
    return concat(out)
end

---------------------------------------------------------------------------
-- Printable 91-char Base91 (0x21..0x7E excluding '%', '\', '|')
---------------------------------------------------------------------------
local B91_ENC = {}
local B91_DEC = {}
do
    local idx = 0
    for c = 0x21, 0x7E do
        if c ~= 0x25 and c ~= 0x5C and c ~= 0x7C then
            B91_ENC[idx] = char(c)
            B91_DEC[c] = idx
            idx = idx + 1
        end
    end
    Codec.BASE91_ALPHABET_SIZE = idx
end

local POW2 = { 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536 }

function Codec.EncodeBase91(raw)
    local out = {}
    local outN = 0
    local b, n = 0, 0
    for i = 1, #raw do
        b = b + byte(raw, i) * POW2[n + 1]
        n = n + 8
        if n > 13 then
            local v = b % 8192
            if v > 88 then
                b = floor(b / 8192)
                n = n - 13
            else
                v = b % 16384
                b = floor(b / 16384)
                n = n - 14
            end
            outN = outN + 1
            out[outN] = B91_ENC[v % 91]
            outN = outN + 1
            out[outN] = B91_ENC[floor(v / 91)]
        end
    end
    if n > 0 then
        outN = outN + 1
        out[outN] = B91_ENC[b % 91]
        if n > 7 or b > 90 then
            outN = outN + 1
            out[outN] = B91_ENC[floor(b / 91)]
        end
    end
    return concat(out)
end

function Codec.DecodeBase91(encoded)
    if type(encoded) ~= "string" then return nil, "not a string" end
    local out = {}
    local outN = 0
    local v, b, n = -1, 0, 0
    for i = 1, #encoded do
        local c = B91_DEC[byte(encoded, i)]
        if not c then return nil, "invalid base91 char" end
        if v < 0 then
            v = c
        else
            v = v + c * 91
            b = b + v * POW2[n + 1]
            n = n + ((v % 8192) > 88 and 13 or 14)
            repeat
                outN = outN + 1
                out[outN] = char(b % 256)
                b = floor(b / 256)
                n = n - 8
            until n <= 7
            v = -1
        end
    end
    if v >= 0 then
        outN = outN + 1
        out[outN] = char((b + v * POW2[n + 1]) % 256)
    end
    return concat(out)
end

local function encodeBytes(raw, encoding)
    if encoding == "8bit" then
        return Codec.Encode8Bit(raw), "8"
    end
    return Codec.EncodeBase91(raw), "a"
end

local function decodeBytes(encoded, encChar)
    if encChar == "8" then
        return Codec.Decode8Bit(encoded)
    elseif encChar == "a" then
        return Codec.DecodeBase91(encoded)
    end
    return nil, "unknown encoding"
end

---------------------------------------------------------------------------
-- Auctionator DBKey parsing & formatting
--   "12345"        -> id=12345, keyKind=0, keyExtra=nil
--   "gr:12345:15"  -> id=12345, keyKind=1, keyExtra=15  (Forever suffix)
--   "g:12345:60"   -> id=12345, keyKind=2, keyExtra=60  (ilvl gear)
---------------------------------------------------------------------------
function Codec.ParseDBKey(dbKey)
    if type(dbKey) ~= "string" then return nil end
    if dbKey:match("^%d+$") then
        return tonumber(dbKey), Codec.KEY_PLAIN, nil
    end
    local idSuf, suf = dbKey:match("^gr:(%d+):(%d+)$")
    if idSuf then
        return tonumber(idSuf), Codec.KEY_SUFFIX, tonumber(suf)
    end
    local idLvl, lvl = dbKey:match("^g:(%d+):(%d+)$")
    if idLvl then
        return tonumber(idLvl), Codec.KEY_ILVL, tonumber(lvl)
    end
    return nil
end

function Codec.FormatDBKey(id, keyKind, keyExtra)
    id = floor(id)
    if keyKind == Codec.KEY_SUFFIX and keyExtra and keyExtra >= 0 then
        return "gr:" .. id .. ":" .. floor(keyExtra)
    elseif keyKind == Codec.KEY_ILVL and keyExtra and keyExtra > 0 then
        return "g:" .. id .. ":" .. floor(keyExtra)
    end
    return tostring(id)
end

---------------------------------------------------------------------------
-- Binary record layout (sorted by id asc, keyKind asc, keyExtra asc)
-- Header byte:
--   bits 0..3: gapLow (0..14 inline id - prevId; 15 => varint (gap - 15))
--   bit 4 (+16): hasQty (0 => qty = 1; 1 => varint qty)
--   bit 5 (+32): P1 => silverDiv100 (price / 100); P2 => isFloat16 (2-byte EncodePrice16)
--   bit 6 (+64): hasMinAgo (0 => min == baseMin; 1 => varint (baseMin - min))
--   bit 7 (+128): hasExtra (0 => plain key; 1 => byte keyKind + varint keyExtra)
---------------------------------------------------------------------------
local function appendRecord(buf, rec, prevId, baseMin, isV2, compact)
    local id = floor(rec.id)
    local price = floor(rec.price)
    local qty = compact and 1 or floor(rec.qty or 1)
    if qty < 1 then qty = 1 end
    local minVal = floor(rec.min or baseMin)
    local keyKind = floor(rec.keyKind or 0)
    local keyExtra = (keyKind ~= 0 and rec.keyExtra ~= nil) and floor(rec.keyExtra) or 0

    local gap = id - prevId
    local header = gap < 15 and gap or 15

    local hasQty = qty ~= 1
    if hasQty then header = header + 16 end

    local useF16 = false
    local silver = false
    if isV2 then
        -- 1-byte varint wins for 0..127c; 2-byte float16 covers 128c..439M gold.
        if compact and price >= 128 then
            useF16 = true
            header = header + 32
        end
    else
        silver = (price >= 100) and (price % 100 == 0)
        if silver then header = header + 32 end
    end

    local minAgo = baseMin - minVal
    if minAgo < 0 then minAgo = 0 end
    local hasMinAgo = minAgo > 0
    if hasMinAgo then header = header + 64 end

    local hasExtra = keyKind == Codec.KEY_SUFFIX or keyKind == Codec.KEY_ILVL
    if hasExtra then header = header + 128 end

    buf[#buf + 1] = char(header)
    if gap >= 15 then writeVarint(buf, gap - 15) end
    if useF16 then
        local u16 = Codec.EncodePrice16(price)
        buf[#buf + 1] = char(floor(u16 / 256), u16 % 256)
    else
        writeVarint(buf, silver and (price / 100) or price)
    end
    if hasQty then writeVarint(buf, qty) end
    if hasMinAgo then writeVarint(buf, minAgo) end
    if hasExtra then
        buf[#buf + 1] = char(keyKind)
        writeVarint(buf, keyExtra)
    end
end

local function encodeRecordSlice(records, baseMin, isV2, compact)
    local buf = {}
    local prevId = 0
    for i = 1, #records do
        local r = records[i]
        appendRecord(buf, r, prevId, baseMin, isV2, compact)
        prevId = floor(r.id)
    end
    return concat(buf)
end

local function decodeRecordSlice(raw, baseMin, isV2)
    local out = {}
    local pos = 1
    local len = #raw
    local prevId = 0
    while pos <= len do
        local h = byte(raw, pos)
        pos = pos + 1

        local gapLow = h % 16
        local hasQty = floor(h / 16) % 2 == 1
        local flag5 = floor(h / 32) % 2 == 1
        local hasMinAgo = floor(h / 64) % 2 == 1
        local hasExtra = floor(h / 128) % 2 == 1

        local gap = gapLow
        if gapLow == 15 then
            local ext, err
            ext, pos, err = readVarint(raw, pos)
            if not ext then return nil, err end
            gap = 15 + ext
        end
        local id = prevId + gap
        if id <= 0 then return nil, "invalid item id" end
        prevId = id

        local price, err
        if isV2 and flag5 then
            if pos + 1 > len then return nil, "truncated float16 price" end
            local hi, lo = byte(raw, pos, pos + 1)
            pos = pos + 2
            price = Codec.DecodePrice16(hi * 256 + lo)
        else
            local priceVal
            priceVal, pos, err = readVarint(raw, pos)
            if not priceVal then return nil, err end
            price = (not isV2 and flag5) and (priceVal * 100) or priceVal
        end
        if price <= 0 then return nil, "invalid price" end

        local qty = 1
        if hasQty then
            qty, pos, err = readVarint(raw, pos)
            if not qty or qty < 1 then return nil, err or "invalid qty" end
        end

        local minAgo = 0
        if hasMinAgo then
            minAgo, pos, err = readVarint(raw, pos)
            if not minAgo then return nil, err end
        end

        local keyKind = Codec.KEY_PLAIN
        local keyExtra = nil
        if hasExtra then
            if pos > len then return nil, "truncated keyKind" end
            keyKind = byte(raw, pos)
            pos = pos + 1
            if keyKind ~= Codec.KEY_SUFFIX and keyKind ~= Codec.KEY_ILVL then
                return nil, "invalid keyKind"
            end
            keyExtra, pos, err = readVarint(raw, pos)
            if not keyExtra then return nil, err end
        end

        out[#out + 1] = {
            id = id,
            price = price,
            qty = qty,
            min = baseMin - minAgo,
            keyKind = keyKind,
            keyExtra = keyExtra,
        }
    end
    return out
end

local function normalizeAndSort(records)
    local clean = {}
    for i = 1, #records do
        local r = records[i]
        if type(r) == "table" and type(r.id) == "number" and r.id > 0
            and type(r.price) == "number" and r.price > 0 then
            local kk = floor(r.keyKind or 0)
            local ke = (kk ~= 0 and r.keyExtra ~= nil) and floor(r.keyExtra) or nil
            clean[#clean + 1] = {
                id = floor(r.id),
                price = floor(r.price),
                qty = (r.qty and r.qty >= 1) and floor(r.qty) or 1,
                min = r.min and floor(r.min) or 0,
                keyKind = kk,
                keyExtra = ke,
            }
        end
    end
    sort(clean, function(a, b)
        if a.id ~= b.id then return a.id < b.id end
        if a.keyKind ~= b.keyKind then return a.keyKind < b.keyKind end
        return (a.keyExtra or 0) < (b.keyExtra or 0)
    end)
    return clean
end

---------------------------------------------------------------------------
-- 13-bit floating-point price decoder (backward compat for P3 packets)
-- 5-bit exponent (0..31) + 8-bit mantissa (0..255)
---------------------------------------------------------------------------
function Codec.DecodePrice13(u13)
    u13 = floor(u13 or 0)
    local e = floor(u13 / 256)
    local m = u13 % 256
    return m * (POW2_F16[e] or 1)
end

---------------------------------------------------------------------------
-- Pure Lua 5.1 MSB-first bitstream writer/reader & Golomb-Rice coding
---------------------------------------------------------------------------
local function newBitWriter()
    local bytes = {}
    local buf, nbits = 0, 0
    local w = {}
    function w.writeBits(val, count)
        -- Write MSB-first in chunks <= 16 bits.
        val = floor(val)
        buf = buf * POW2[count + 1] + val
        nbits = nbits + count
        while nbits >= 8 do
            local shift = nbits - 8
            local div = POW2[shift + 1]
            local b = floor(buf / div)
            bytes[#bytes + 1] = char(b)
            buf = buf - b * div
            nbits = shift
        end
    end
    function w.writeGolombRice(gap, k)
        gap = floor(gap)
        if gap < 0 then gap = 0 end
        local kPow = POW2[k + 1]
        local q = floor(gap / kPow)
        local r = gap - q * kPow
        while q > 0 do
            local chunk = q > 15 and 15 or q
            w.writeBits(POW2[chunk + 1] - 1, chunk)
            q = q - chunk
        end
        w.writeBits(0, 1)
        if k > 0 then
            w.writeBits(r, k)
        end
    end
    function w.finish()
        if nbits > 0 then
            local b = buf * POW2[9 - nbits]
            bytes[#bytes + 1] = char(b)
        end
        return concat(bytes)
    end
    return w
end

local function newBitReader(s)
    local len = #s
    local pos = 1
    local buf, nbits = 0, 0
    local r = {}
    function r.readBits(count)
        while nbits < count do
            if pos > len then return nil end
            buf = buf * 256 + byte(s, pos)
            pos = pos + 1
            nbits = nbits + 8
        end
        local shift = nbits - count
        local div = POW2[shift + 1]
        local val = floor(buf / div)
        buf = buf - val * div
        nbits = shift
        return val
    end
    function r.readGolombRice(k)
        local q = 0
        while true do
            local bit = r.readBits(1)
            if bit == nil then return nil end
            if bit == 0 then break end
            q = q + 1
            if q > 20000 then return nil end
        end
        local rem = 0
        if k > 0 then
            rem = r.readBits(k)
            if rem == nil then return nil end
        end
        return q * POW2[k + 1] + rem
    end
    return r
end

local function decodeP3Slice(raw, baseMin, k)
    local r = newBitReader(raw)
    local countHi = r.readBits(8)
    local countLo = r.readBits(8)
    if not countHi or not countLo then return nil, "truncated P3 count" end
    local count = countHi * 256 + countLo
    if count <= 0 then return nil, "invalid P3 count" end

    local i2 = r.readBits(8)
    local i1 = r.readBits(8)
    local i0 = r.readBits(8)
    if not i2 or not i1 or not i0 then return nil, "truncated P3 firstID" end
    local id = i2 * 65536 + i1 * 256 + i0
    local p13 = r.readBits(13)
    if not p13 then return nil, "truncated P3 firstPrice" end

    local out = {}
    local p0 = Codec.DecodePrice13(p13)
    if p0 > 0 and id > 0 then
        out[1] = { id = id, price = p0, qty = 1, min = baseMin, keyKind = Codec.KEY_PLAIN, keyExtra = nil }
    end

    local prevId = id
    for _ = 2, count do
        local gap = r.readGolombRice(k)
        if not gap then return nil, "truncated P3 gap" end
        local np13 = r.readBits(13)
        if not np13 then return nil, "truncated P3 price" end
        local curId = prevId + gap
        local curP = Codec.DecodePrice13(np13)
        if curId <= 0 or curP <= 0 then return nil, "invalid P3 record" end
        out[#out + 1] = { id = curId, price = curP, qty = 1, min = baseMin, keyKind = Codec.KEY_PLAIN, keyExtra = nil }
        prevId = curId
    end
    return out
end

---------------------------------------------------------------------------
-- 12-bit logarithmic price translator (P4 unified bitstream)
--   4096 codes covering 1c .. 1,000,000g (1e10c)
--   Relative rounding error <= ~0.28% across the entire range
---------------------------------------------------------------------------
local LOG12_STEPS = 4095
local LOG12_MAX = 1e10
local LOG12_BASE = LOG12_MAX ^ (1 / LOG12_STEPS)
local LOG12_INV_LN = 1 / math.log(LOG12_BASE)
local LOG12_DEC = { [0] = 1 }
do
    for i = 1, LOG12_STEPS do
        local v = floor(LOG12_BASE ^ i + 0.5)
        if v < 1 then v = 1 end
        LOG12_DEC[i] = v
    end
end

function Codec.EncodePrice12(copper)
    copper = floor(copper or 0)
    if copper <= 1 then return 0 end
    local c = floor(math.log(copper) * LOG12_INV_LN + 0.5)
    if c < 0 then return 0 end
    if c > LOG12_STEPS then return LOG12_STEPS end
    return c
end

function Codec.DecodePrice12(code)
    code = floor(code or 0)
    return LOG12_DEC[code] or 1
end

local function zigzagEnc(x)
    return x >= 0 and (x * 2) or (-x * 2 - 1)
end

local function zigzagDec(u)
    if u % 2 == 0 then return u / 2 end
    return -(u + 1) / 2
end

local function pickBestK(values, maxK)
    local n = #values
    if n == 0 then return 2 end
    if n > 128 then n = 128 end
    maxK = maxK or 10
    local bestK = 0
    local bestBits = math.huge
    for k = 0, maxK do
        local div = POW2[k + 1]
        local bits = n * (k + 1)
        for i = 1, n do
            bits = bits + floor(values[i] / div)
        end
        if bits < bestBits then
            bestBits = bits
            bestK = k
        end
    end
    return bestK
end

local function refinePacketCount(count, maxAllowed, maxLen, buildPkt)
    local pkt = buildPkt(count)
    if #pkt > maxLen then
        local lo, hi = 1, count - 1
        local bestCnt, bestPkt = 1, nil
        while lo <= hi do
            local mid = floor((lo + hi) / 2)
            local tryPkt = buildPkt(mid)
            if #tryPkt <= maxLen then
                bestCnt, bestPkt = mid, tryPkt
                lo = mid + 1
            else
                hi = mid - 1
            end
        end
        if bestPkt then return bestCnt, bestPkt end
        return 1, buildPkt(1)
    end
    local slack = maxLen - #pkt
    if slack >= 16 and count < maxAllowed then
        local upper = count + (maxLen > 512 and 64 or 4)
        if upper > maxAllowed then upper = maxAllowed end
        local lo, hi = count + 1, upper
        local steps = 0
        local maxSteps = maxLen > 512 and 3 or 2
        while lo <= hi and steps < maxSteps do
            steps = steps + 1
            local mid = floor((lo + hi) / 2)
            local tryPkt = buildPkt(mid)
            if #tryPkt <= maxLen then
                count, pkt = mid, tryPkt
                lo = mid + 1
            else
                hi = mid - 1
            end
        end
    end
    return count, pkt
end

local P4_MAX_ID = 16777215
local P4_MAX_SUF = 1023
local P4_SPLIT_GAP_HARD = 16384
local P4_SPLIT_GAP_SOFT = 4096
local P4_SPLIT_SOFT_MIN = 8

local function encodeP4PlainSlice(sorted, startIdx, count, kId, codes)
    local w = newBitWriter()
    local first = sorted[startIdx]
    w.writeBits(0, 1) -- mode = 0 (plain)
    w.writeBits(kId, 4)
    w.writeBits(count, 15)
    local id0 = first.id
    w.writeBits(floor(id0 / 65536) % 256, 8)
    w.writeBits(floor(id0 / 256) % 256, 8)
    w.writeBits(id0 % 256, 8)
    w.writeBits(codes[startIdx], 12)
    local prevId = id0
    for i = startIdx + 1, startIdx + count - 1 do
        local rec = sorted[i]
        local gap = rec.id - prevId
        if gap < 0 then gap = 0 end
        w.writeGolombRice(gap, kId)
        w.writeBits(codes[i], 12)
        prevId = rec.id
    end
    return w.finish()
end

local function encodeP4GrSlice(sorted, startIdx, count, kId, kSuf, kDp, useDelta, codes)
    local w = newBitWriter()
    local first = sorted[startIdx]
    local c0 = codes[startIdx]
    w.writeBits(1, 1) -- mode = 1 (grouped gr:)
    w.writeBits(kId, 4)
    w.writeBits(kSuf, 3)
    w.writeBits(kDp, 4)
    w.writeBits(useDelta and 1 or 0, 1)
    w.writeBits(count, 15)
    local id0 = first.id
    w.writeBits(floor(id0 / 65536) % 256, 8)
    w.writeBits(floor(id0 / 256) % 256, 8)
    w.writeBits(id0 % 256, 8)
    w.writeBits(first.keyExtra or 0, 10)
    w.writeBits(c0, 12)
    local prevId = id0
    local prevSuf = first.keyExtra or 0
    local prevCode = c0
    for i = startIdx + 1, startIdx + count - 1 do
        local rec = sorted[i]
        local id = rec.id
        local suf = rec.keyExtra or 0
        local c = codes[i]
        if id == prevId then
            w.writeBits(1, 1)
            local sg = suf - prevSuf
            if sg < 0 then sg = 0 end
            w.writeGolombRice(sg, kSuf)
            if useDelta then
                w.writeGolombRice(zigzagEnc(c - prevCode), kDp)
            else
                w.writeBits(c, 12)
            end
        else
            w.writeBits(0, 1)
            local ig = id - prevId
            if ig < 0 then ig = 0 end
            w.writeGolombRice(ig, kId)
            w.writeGolombRice(suf, kSuf)
            w.writeBits(c, 12)
        end
        prevId = id
        prevSuf = suf
        prevCode = c
    end
    return w.finish()
end

local function packP4Plain(plainRecs, tag, rid, encoding, maxLen)
    local packets = {}
    if #plainRecs == 0 then return packets end
    local encFactor = encoding == "8bit" and 1.025 or 1.232
    local total = #plainRecs
    local codes = {}
    for i = 1, total do
        codes[i] = Codec.EncodePrice12(plainRecs[i].price)
    end
    local idx = 1
    while idx <= total do
        local baseMin0 = plainRecs[idx].min or 0
        local headerMaxLen = #("P4," .. tag .. ",a," .. Codec.B36(baseMin0) .. "," .. rid .. ",")
        local maxBits = floor((maxLen - headerMaxLen) / encFactor) * 8

        -- Gather candidate gap window with big-gap splitting.
        local maxLook = floor(maxBits / 13) + 12
        if maxLook > 32767 then maxLook = 32767 end
        local gaps = {}
        local winEnd = idx
        local prevId = plainRecs[idx].id
        while winEnd + 1 <= total and (winEnd - idx + 1) < maxLook do
            local r = plainRecs[winEnd + 1]
            local g = r.id - prevId
            if g < 0 then g = 0 end
            local cntSoFar = winEnd - idx + 1
            if g > P4_SPLIT_GAP_HARD or (g > P4_SPLIT_GAP_SOFT and cntSoFar >= P4_SPLIT_SOFT_MIN) then
                break
            end
            gaps[#gaps + 1] = g
            prevId = r.id
            winEnd = winEnd + 1
        end

        local kId = pickBestK(gaps, 10)
        local div = POW2[kId + 1]
        local estBits = 56 -- 1 mode + 4 kId + 15 count + 24 firstID + 12 firstPrice
        local count = 1
        for gi = 1, #gaps do
            local b = floor(gaps[gi] / div) + 1 + kId + 12
            if estBits + b > maxBits then break end
            estBits = estBits + b
            count = count + 1
        end

        local function buildPkt(cnt)
            -- Use oldest timestamp in chunk so forwarding never refreshes stale prices.
            local bm = plainRecs[idx].min or 0
            for i = idx + 1, idx + cnt - 1 do
                local m = plainRecs[i].min or 0
                if m > 0 and (bm == 0 or m < bm) then bm = m end
            end
            local raw = encodeP4PlainSlice(plainRecs, idx, cnt, kId, codes)
            local enc, encChar = encodeBytes(raw, encoding)
            return "P4," .. tag .. "," .. encChar .. "," .. Codec.B36(bm) .. "," .. rid .. "," .. enc
        end

        local maxAllowed = winEnd - idx + 1
        local pkt
        count, pkt = refinePacketCount(count, maxAllowed, maxLen, buildPkt)

        if #pkt <= maxLen then
            packets[#packets + 1] = pkt
            idx = idx + count
        else
            idx = idx + 1
        end
    end
    return packets
end

local function packP4Gr(grRecs, tag, rid, encoding, maxLen)
    local packets = {}
    if #grRecs == 0 then return packets end
    local encFactor = encoding == "8bit" and 1.025 or 1.232
    local n = #grRecs
    local codes = {}
    for i = 1, n do
        codes[i] = Codec.EncodePrice12(grRecs[i].price)
    end

    local idx = 1
    while idx <= n do
        local baseMin0 = grRecs[idx].min or 0
        local headerMaxLen = #("P4," .. tag .. ",a," .. Codec.B36(baseMin0) .. "," .. rid .. ",")
        local maxBits = floor((maxLen - headerMaxLen) / encFactor) * 8

        local maxLook = floor(maxBits / 8) + 12
        if maxLook > 32767 then maxLook = 32767 end
        local idGaps, sufGaps, dpVals = {}, {}, {}
        local winEnd = idx
        local prevId = grRecs[idx].id
        local prevSuf = grRecs[idx].keyExtra or 0
        local prevCode = codes[idx]
        while winEnd + 1 <= n and (winEnd - idx + 1) < maxLook do
            local r = grRecs[winEnd + 1]
            local id = r.id
            local suf = r.keyExtra or 0
            local c = codes[winEnd + 1]
            if id == prevId then
                local sg = suf - prevSuf
                if sg < 0 then sg = 0 end
                sufGaps[#sufGaps + 1] = sg
                dpVals[#dpVals + 1] = zigzagEnc(c - prevCode)
            else
                local ig = id - prevId
                if ig < 0 then ig = 0 end
                local cntSoFar = winEnd - idx + 1
                if ig > P4_SPLIT_GAP_HARD or (ig > P4_SPLIT_GAP_SOFT and cntSoFar >= P4_SPLIT_SOFT_MIN) then
                    break
                end
                idGaps[#idGaps + 1] = ig
                sufGaps[#sufGaps + 1] = suf
            end
            prevId = id
            prevSuf = suf
            prevCode = c
            winEnd = winEnd + 1
        end

        local kId = pickBestK(idGaps, 10)
        local kSuf = pickBestK(sufGaps, 7)
        local kDp = pickBestK(dpVals, 10)
        local useDelta = false
        if #dpVals > 0 then
            local dpDiv = POW2[kDp + 1]
            local dpBits = #dpVals * (kDp + 1)
            for i = 1, #dpVals do
                dpBits = dpBits + floor(dpVals[i] / dpDiv)
            end
            useDelta = dpBits < (#dpVals * 12)
        end

        local divId = POW2[kId + 1]
        local divSuf = POW2[kSuf + 1]
        local divDp = POW2[kDp + 1]
        local estBits = 74 -- 1 mode + 4 kId + 3 kSuf + 4 kDp + 1 useDelta + 15 count + 24 id + 10 suf + 12 price
        local count = 1
        prevId = grRecs[idx].id
        prevSuf = grRecs[idx].keyExtra or 0
        prevCode = codes[idx]
        while idx + count <= winEnd do
            local r = grRecs[idx + count]
            local id = r.id
            local suf = r.keyExtra or 0
            local c = codes[idx + count]
            local b
            if id == prevId then
                local sg = suf - prevSuf
                if sg < 0 then sg = 0 end
                b = 1 + floor(sg / divSuf) + 1 + kSuf
                if useDelta then
                    b = b + floor(zigzagEnc(c - prevCode) / divDp) + 1 + kDp
                else
                    b = b + 12
                end
            else
                local ig = id - prevId
                if ig < 0 then ig = 0 end
                b = 1 + floor(ig / divId) + 1 + kId + floor(suf / divSuf) + 1 + kSuf + 12
            end
            if estBits + b > maxBits then break end
            estBits = estBits + b
            prevId = id
            prevSuf = suf
            prevCode = c
            count = count + 1
        end

        local function buildPkt(cnt)
            -- Use oldest timestamp in chunk so forwarding never refreshes stale prices.
            local bm = grRecs[idx].min or 0
            for i = idx + 1, idx + cnt - 1 do
                local m = grRecs[i].min or 0
                if m > 0 and (bm == 0 or m < bm) then bm = m end
            end
            local raw = encodeP4GrSlice(grRecs, idx, cnt, kId, kSuf, kDp, useDelta, codes)
            local enc, encChar = encodeBytes(raw, encoding)
            return "P4," .. tag .. "," .. encChar .. "," .. Codec.B36(bm) .. "," .. rid .. "," .. enc
        end

        local maxAllowed = winEnd - idx + 1
        local pkt
        count, pkt = refinePacketCount(count, maxAllowed, maxLen, buildPkt)

        if #pkt <= maxLen then
            packets[#packets + 1] = pkt
            idx = idx + count
        else
            idx = idx + 1
        end
    end
    return packets
end

-- Unified P4 bitstream packer: plain items (Mode 0), grouped Forever gr: gear (Mode 1), P2 fallback.
function Codec.PackBitstreamP4(records, tag, rid, encoding, maxLen)
    maxLen = maxLen or Codec.MAX_PACKET_LEN
    encoding = encoding == "8bit" and "8bit" or "ascii"
    tag = tostring(tag or "0000")
    rid = tostring(rid or "0")

    local sorted = normalizeAndSort(records)
    local plainRecs, grRecs, fallbackRecs = {}, {}, {}
    for i = 1, #sorted do
        local r = sorted[i]
        if r.keyKind == Codec.KEY_PLAIN and r.id <= P4_MAX_ID then
            plainRecs[#plainRecs + 1] = r
        elseif r.keyKind == Codec.KEY_SUFFIX and r.id <= P4_MAX_ID
            and r.keyExtra ~= nil and r.keyExtra >= 0 and r.keyExtra <= P4_MAX_SUF then
            grRecs[#grRecs + 1] = r
        else
            fallbackRecs[#fallbackRecs + 1] = r
        end
    end

    local packets = {}
    local pPkts = packP4Plain(plainRecs, tag, rid, encoding, maxLen)
    for i = 1, #pPkts do packets[#packets + 1] = pPkts[i] end
    local gPkts = packP4Gr(grRecs, tag, rid, encoding, maxLen)
    for i = 1, #gPkts do packets[#packets + 1] = gPkts[i] end
    if #fallbackRecs > 0 then
        local fPkts = Codec.PackPackets(fallbackRecs, tag, rid, encoding, maxLen, { compact = true })
        for i = 1, #fPkts do packets[#packets + 1] = fPkts[i] end
    end

    local total = #sorted
    local avg = #packets > 0 and (total / #packets) or 0
    return packets, {
        totalItems = total,
        totalPackets = #packets,
        avgPerPacket = avg,
    }
end

local function decodeP4Slice(raw, baseMin)
    local r = newBitReader(raw)
    local mode = r.readBits(1)
    if mode == nil then return nil, "truncated P4 mode" end
    local kId = r.readBits(4)
    if not kId or kId > 10 then return nil, "invalid P4 kId" end

    if mode == 0 then
        local count = r.readBits(15)
        if not count or count <= 0 then return nil, "invalid P4 count" end
        local i2 = r.readBits(8)
        local i1 = r.readBits(8)
        local i0 = r.readBits(8)
        if not i2 or not i1 or not i0 then return nil, "truncated P4 firstID" end
        local id = i2 * 65536 + i1 * 256 + i0
        local c0 = r.readBits(12)
        if not c0 then return nil, "truncated P4 firstPrice" end
        local p0 = Codec.DecodePrice12(c0)
        local out = {}
        if id > 0 and p0 > 0 then
            out[1] = { id = id, price = p0, qty = 1, min = baseMin, keyKind = Codec.KEY_PLAIN, keyExtra = nil }
        end
        local prevId = id
        for _ = 2, count do
            local gap = r.readGolombRice(kId)
            if not gap then return nil, "truncated P4 gap" end
            local c = r.readBits(12)
            if not c then return nil, "truncated P4 price" end
            local curId = prevId + gap
            local curP = Codec.DecodePrice12(c)
            if curId <= 0 or curP <= 0 then return nil, "invalid P4 record" end
            out[#out + 1] = { id = curId, price = curP, qty = 1, min = baseMin, keyKind = Codec.KEY_PLAIN, keyExtra = nil }
            prevId = curId
        end
        return out
    elseif mode == 1 then
        local kSuf = r.readBits(3)
        local kDp = r.readBits(4)
        local deltaBit = r.readBits(1)
        if not kSuf or kSuf > 7 or not kDp or kDp > 10 or deltaBit == nil then
            return nil, "invalid P4 gr params"
        end
        local useDelta = deltaBit == 1
        local count = r.readBits(15)
        if not count or count <= 0 then return nil, "invalid P4 gr count" end
        local i2 = r.readBits(8)
        local i1 = r.readBits(8)
        local i0 = r.readBits(8)
        if not i2 or not i1 or not i0 then return nil, "truncated P4 gr firstID" end
        local id = i2 * 65536 + i1 * 256 + i0
        local suf = r.readBits(10)
        local c0 = r.readBits(12)
        if not suf or not c0 then return nil, "truncated P4 gr first" end
        local p0 = Codec.DecodePrice12(c0)
        local out = {}
        if id > 0 and p0 > 0 then
            out[1] = { id = id, price = p0, qty = 1, min = baseMin, keyKind = Codec.KEY_SUFFIX, keyExtra = suf }
        end
        local prevId, prevSuf, prevCode = id, suf, c0
        for _ = 2, count do
            local same = r.readBits(1)
            if same == nil then return nil, "truncated P4 gr flag" end
            local curId, curSuf, curCode
            if same == 1 then
                curId = prevId
                local sg = r.readGolombRice(kSuf)
                if not sg then return nil, "truncated P4 gr sufGap" end
                curSuf = prevSuf + sg
                if useDelta then
                    local dz = r.readGolombRice(kDp)
                    if not dz then return nil, "truncated P4 gr dp" end
                    curCode = prevCode + zigzagDec(dz)
                else
                    curCode = r.readBits(12)
                    if not curCode then return nil, "truncated P4 gr code" end
                end
            else
                local ig = r.readGolombRice(kId)
                if not ig then return nil, "truncated P4 gr idGap" end
                curId = prevId + ig
                curSuf = r.readGolombRice(kSuf)
                if not curSuf then return nil, "truncated P4 gr suf" end
                curCode = r.readBits(12)
                if not curCode then return nil, "truncated P4 gr code2" end
            end
            if curCode < 0 or curCode > LOG12_STEPS then return nil, "invalid P4 price code" end
            local curP = Codec.DecodePrice12(curCode)
            if curId <= 0 or curP <= 0 then return nil, "invalid P4 gr record" end
            out[#out + 1] = { id = curId, price = curP, qty = 1, min = baseMin, keyKind = Codec.KEY_SUFFIX, keyExtra = curSuf }
            prevId, prevSuf, prevCode = curId, curSuf, curCode
        end
        return out
    end
    return nil, "unknown P4 mode"
end

---------------------------------------------------------------------------
-- Packet packing & unpacking (<= maxLen self-contained packets)
---------------------------------------------------------------------------
function Codec.PackPackets(records, tag, rid, encoding, maxLen, opts)
    maxLen = maxLen or Codec.MAX_PACKET_LEN
    encoding = encoding == "8bit" and "8bit" or "ascii"
    tag = tostring(tag or "0000")
    rid = tostring(rid or "0")
    local compact = true
    if type(opts) == "table" and opts.compact == false then
        compact = false
    end
    local proto = compact and Codec.PROTO_V2 or Codec.PROTO_VERSION
    local isV2 = compact

    local sorted = normalizeAndSort(records)
    local packets = {}
    local idx = 1
    local total = #sorted

    while idx <= total do
        local baseMin = 0
        local rawBuf = {}
        local chunkRecs = {}
        local prevId = 0
        local lastGoodPacket = nil
        local lastGoodCount = 0

        local j = idx
        while j <= total do
            local r = sorted[j]
            if r.min > baseMin then
                baseMin = r.min
                chunkRecs[#chunkRecs + 1] = r
                rawBuf = { encodeRecordSlice(chunkRecs, baseMin, isV2, compact) }
            else
                chunkRecs[#chunkRecs + 1] = r
                appendRecord(rawBuf, r, prevId, baseMin, isV2, compact)
            end
            prevId = r.id

            local raw = concat(rawBuf)
            local enc, encChar = encodeBytes(raw, encoding)
            local header = proto .. "," .. tag .. "," .. encChar .. "," .. Codec.B36(baseMin) .. "," .. rid .. ","
            local pkt = header .. enc

            if #pkt <= maxLen then
                lastGoodPacket = pkt
                lastGoodCount = #chunkRecs
                j = j + 1
            else
                if lastGoodCount == 0 then
                    idx = idx + 1
                end
                break
            end
        end

        if lastGoodPacket then
            packets[#packets + 1] = lastGoodPacket
            idx = idx + lastGoodCount
        end
    end

    local avg = #packets > 0 and (total / #packets) or 0
    return packets, {
        totalItems = total,
        totalPackets = #packets,
        avgPerPacket = avg,
    }
end

function Codec.UnpackPacket(text)
    if type(text) ~= "string" then return nil, "not a string" end
    if text:sub(1, 3) == "P4," then
        local tag, encChar, baseStr, rid, payload = text:match("^P4,([^,]+),([^,]+),([^,]+),([^,]+),(.*)$")
        if not tag then return nil, "bad P4 header" end
        if encChar ~= "8" and encChar ~= "a" then return nil, "unknown encoding" end
        local baseMin = Codec.N36(baseStr)
        if not baseMin then return nil, "bad P4 baseMin" end
        local raw, err = decodeBytes(payload, encChar)
        if not raw then return nil, err end
        local records, rerr = decodeP4Slice(raw, baseMin)
        if not records then return nil, rerr end
        return {
            proto = Codec.PROTO_V4,
            tag = tag,
            enc = encChar == "8" and "8bit" or "ascii",
            baseMin = baseMin,
            rid = rid,
            records = records,
        }
    end
    if text:sub(1, 3) == "P3," then
        local tag, encChar, baseStr, rid, kStr, payload = text:match("^P3,([^,]+),([^,]+),([^,]+),([^,]+),(%d+),(.*)$")
        if not tag then return nil, "bad P3 header" end
        if encChar ~= "8" and encChar ~= "a" then return nil, "unknown encoding" end
        local baseMin = Codec.N36(baseStr)
        local k = tonumber(kStr)
        if not baseMin or not k or k < 0 or k > 8 then return nil, "bad P3 params" end
        local raw, err = decodeBytes(payload, encChar)
        if not raw then return nil, err end
        local records, rerr = decodeP3Slice(raw, baseMin, k)
        if not records then return nil, rerr end
        return {
            proto = Codec.PROTO_V3,
            tag = tag,
            enc = encChar == "8" and "8bit" or "ascii",
            baseMin = baseMin,
            rid = rid,
            records = records,
        }
    end
    local proto, tag, encChar, baseStr, rid, payload = text:match("^(P[12]),([^,]+),([^,]+),([^,]+),([^,]+),(.*)$")
    if not proto then return nil, "bad packet header" end
    if encChar ~= "8" and encChar ~= "a" then return nil, "unknown encoding" end
    local baseMin = Codec.N36(baseStr)
    if not baseMin then return nil, "bad baseMin" end

    local raw, err = decodeBytes(payload, encChar)
    if not raw then return nil, err end

    local isV2 = (proto == Codec.PROTO_V2)
    local records, rerr = decodeRecordSlice(raw, baseMin, isV2)
    if not records then return nil, rerr end

    return {
        proto = proto,
        tag = tag,
        enc = encChar == "8" and "8bit" or "ascii",
        baseMin = baseMin,
        rid = rid,
        records = records,
    }
end

---------------------------------------------------------------------------
-- Clipboard export / import ("!AEZ1:" + Base91 + Fletcher-16 checksum)
---------------------------------------------------------------------------
local function fletcher16(s)
    local sum1, sum2 = 0, 0
    for i = 1, #s do
        sum1 = (sum1 + byte(s, i)) % 255
        sum2 = (sum2 + sum1) % 255
    end
    return sum1, sum2
end

function Codec.ExportSnapshot(records)
    local sorted = normalizeAndSort(records)
    local baseMin = 0
    for i = 1, #sorted do
        if sorted[i].min > baseMin then baseMin = sorted[i].min end
    end
    local buf = {}
    writeVarint(buf, baseMin)
    buf[#buf + 1] = encodeRecordSlice(sorted, baseMin)
    local body = concat(buf)
    local s1, s2 = fletcher16(body)
    return Codec.EXPORT_PREFIX .. Codec.EncodeBase91(body .. char(s1, s2))
end

function Codec.ImportSnapshot(str)
    if type(str) ~= "string" then return nil, "not a string" end
    local trimmed = str:gsub("^[ \t\r\n]+", ""):gsub("[ \t\r\n]+$", "")
    if trimmed:sub(1, #Codec.EXPORT_PREFIX) ~= Codec.EXPORT_PREFIX then
        return nil, "missing !AEZ1: prefix"
    end
    local full, err = Codec.DecodeBase91(trimmed:sub(#Codec.EXPORT_PREFIX + 1))
    if not full then return nil, err end
    if #full < 3 then return nil, "payload too short" end

    local body = full:sub(1, #full - 2)
    local want1, want2 = byte(full, #full - 1), byte(full, #full)
    local got1, got2 = fletcher16(body)
    if got1 ~= want1 or got2 ~= want2 then
        return nil, "checksum mismatch"
    end

    local baseMin, pos, verr = readVarint(body, 1)
    if not baseMin then return nil, verr end

    local records, rerr = decodeRecordSlice(body:sub(pos), baseMin)
    if not records then return nil, rerr end
    return records, nil
end

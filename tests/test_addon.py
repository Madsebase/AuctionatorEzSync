#!/usr/bin/env python3
"""Headless Lua 5.1 test suite and benchmark for AuctionatorEzSync v0.2.0."""

from __future__ import annotations

import random
from pathlib import Path

import lupa.lua51 as lupa

ADDON_DIR = Path(__file__).resolve().parent.parent / "AuctionatorEzSync"
LUA_FILES = ["Core.lua", "Codec.lua", "Bridge.lua", "Transport.lua", "MapUI.lua", "UI.lua", "Options.lua"]
WOW_FORBIDDEN_8BIT = {0x00, 0x0A, 0x0D, 0x25, 0x7C}


def make_peer(
    name: str,
    surname: str = "",
    region: int = 1,
    ruleset: str = "PvE",
    faction: str = "Horde",
    now_ts: int = 1766490000,
    channel_bus=None,
    bnet_bus=None,
    bnet_friends=None,
    npc_faction: str = "Horde",
    map_id: int = 1454,
    zone_text: str = "Orgrimmar",
):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True, encoding="latin-1")
    state = {
        "now": now_ts,
        "clock": 1000.0,
        "sent_messages": [],
        "timers": [],
        "events": {},
        "frames": [],
        "set_price_calls": [],
        "removed_channels": [],
        "printed": [],
        "in_combat": False,
        "in_instance": False,
        "chat_lockdown": False,
        "channels": {},
        "fps": 60.0,
    }

    g = lua.globals()

    def make_widget(wtype="Frame", wname=None):
        scripts = {}
        shown = {"v": True}
        text_val = {"v": ""}
        size = {"w": 560, "h": 340}
        scale = {"v": 1.0}
        alpha = {"v": 1.0}
        level = {"v": 1}
        w = lua.table()

        def register_event(_self, ev):
            state["events"].setdefault(ev, []).append(w)

        def set_script(_self, kind, fn):
            scripts[kind] = fn

        def get_script(_self, kind):
            return scripts.get(kind)

        def set_size(_self, width, height):
            size["w"] = float(width)
            size["h"] = float(height)
            sc = scripts.get("OnSizeChanged")
            if sc is not None:
                sc(_self, width, height)

        def noop(*_args):
            return None

        def make_line(_self, *_args):
            line = lua.table()
            line.SetThickness = noop
            line.SetColorTexture = noop
            line.SetVertexColor = noop
            line.SetStartPoint = noop
            line.SetEndPoint = noop
            line.SetAlpha = noop
            line.Show = noop
            line.Hide = noop
            return line

        w.RegisterEvent = register_event
        w.SetScript = set_script
        w.GetScript = get_script
        w.SetSize = set_size
        w.SetWidth = lambda _self, v: size.__setitem__("w", float(v))
        w.SetHeight = lambda _self, v: size.__setitem__("h", float(v))
        w.GetWidth = lambda _self: size["w"]
        w.GetHeight = lambda _self: size["h"]
        w.SetScale = lambda _self, v: scale.__setitem__("v", float(v))
        w.GetScale = lambda _self: scale["v"]
        w.SetAlpha = lambda _self, v: alpha.__setitem__("v", float(v))
        w.GetAlpha = lambda _self: alpha["v"]
        w.SetFrameLevel = lambda _self, v: level.__setitem__("v", int(v))
        w.GetFrameLevel = lambda _self: level["v"]
        w.SetPoint = noop
        w.SetAllPoints = noop
        w.ClearAllPoints = noop
        w.GetPoint = lambda _self, _idx=1: ("CENTER", None, "CENTER", 0, 0)
        w.SetFrameStrata = noop
        w.SetMovable = noop
        w.SetResizable = noop
        w.SetResizeBounds = noop
        w.SetMinResize = noop
        w.SetMaxResize = noop
        w.SetClampedToScreen = noop
        w.EnableMouse = noop
        w.EnableMouseWheel = noop
        w.RegisterForClicks = noop
        w.RegisterForDrag = noop
        w.ClearFocus = noop
        w.HasFocus = lambda _self: True
        w.GetStringWidth = lambda _self: float(len(text_val["v"]) * 6)
        w.SetRotation = noop
        w.StartMoving = noop
        w.StartSizing = noop
        w.StopMovingOrSizing = noop
        w.SetBackdrop = noop
        w.SetBackdropColor = noop
        w.SetBackdropBorderColor = noop
        w.SetTexture = noop
        w.SetMask = noop
        w.AddMaskTexture = noop
        w.SetTexCoord = noop
        w.SetBlendMode = noop
        w.SetVertexColor = noop
        w.SetNormalTexture = noop
        w.SetHighlightTexture = noop
        w.SetPushedTexture = noop
        w.SetTitle = noop
        w.SetPortraitTextureRaw = noop
        w.SetFont = noop
        w.SetFontObject = noop
        w.SetTextColor = noop
        w.SetJustifyH = noop
        w.SetWordWrap = noop
        w.SetClipsChildren = noop
        w.SetEnabled = noop
        w.SetColorTexture = noop
        w.SetMultiLine = noop
        w.SetAutoFocus = noop
        w.SetScrollChild = noop
        w.HighlightText = noop
        w.SetFocus = noop
        w.LockHighlight = noop
        w.UnlockHighlight = noop
        w.SetText = lambda _self, s="": text_val.__setitem__("v", str(s))
        w.GetText = lambda _self: text_val["v"]
        w.Show = lambda _self: shown.__setitem__("v", True)
        w.Hide = lambda _self: shown.__setitem__("v", False)
        w.SetShown = lambda _self, v: shown.__setitem__("v", bool(v))
        w.IsShown = lambda _self: shown["v"]
        w.IsVisible = lambda _self: shown["v"]
        w.CreateTexture = lambda _self, *_a: make_widget("Texture")
        w.CreateMaskTexture = lambda _self, *_a: make_widget("MaskTexture")
        w.CreateFontString = lambda _self, *_a: make_widget("FontString")
        w.CreateLine = make_line
        if wname:
            g[wname] = w
        state["frames"].append(w)
        return w

    def py_time():
        return state["now"]

    def py_get_time():
        return state["clock"]

    def py_timer_after(delay, fn):
        state["timers"].append((state["clock"] + float(delay), fn))

    def py_send_addon_message(prefix, text, dist, target=None):
        raw_bytes = text.encode("latin-1") if isinstance(text, str) else bytes(text)
        state["sent_messages"].append((prefix, raw_bytes, dist, target))
        if channel_bus is not None:
            channel_bus(name, prefix, raw_bytes, dist, target)
        return 0

    def py_join_channel(ch_name, _pw=None):
        state["channels"][ch_name] = 5
        return 5

    def py_leave_channel(ch_name):
        state["channels"].pop(ch_name, None)

    def py_remove_channel(_cf, ch_name):
        state["removed_channels"].append(ch_name)

    def py_hooksecurefunc(tbl, key, hook_fn):
        g._hsf_orig = tbl[key]
        g._hsf_hook = hook_fn
        g._hsf_tbl = tbl
        g._hsf_key = key
        lua.execute("""
            local o, h, t, k = _hsf_orig, _hsf_hook, _hsf_tbl, _hsf_key
            t[k] = function(...)
                local a, b, c = o(...)
                h(...)
                return a, b, c
            end
            _hsf_orig, _hsf_hook, _hsf_tbl, _hsf_key = nil, nil, nil, nil
        """)

    # WoW Forever globals
    g._py_uname = lambda unit: (name, surname) if unit == "player" else ("Auctioneer", "")
    g._py_ufg = lambda unit: (faction, faction) if unit == "player" else (npc_faction, npc_faction)
    g._py_map_id = lambda _u: map_id
    g._py_zone = lambda: zone_text
    g.GetBuildInfo = lambda: ("1.60.1", "12345", "Dec 2026", 16001)
    g.GetFramerate = lambda: state["fps"]
    g.GetCurrentRegion = lambda: region
    g.GetNormalizedRealmName = lambda: "CAMWOWUS1Realm7" + ruleset
    g.GetRealmName = lambda: "CAMWOWUS1Realm7" + ruleset
    g.GetSubZoneText = lambda: ""
    g.IsInGuild = lambda: True
    g.IsInInstance = lambda: (state["in_instance"], "none")
    g.InCombatLockdown = lambda: state["in_combat"]
    g.issecretvalue = lambda _v: False
    g.time = py_time
    g.GetTime = py_get_time
    g.date = lambda _fmt, _ts=None: "12:34:56"
    g.CreateFrame = lambda wtype, wname=None, _parent=None, _tmpl=None: make_widget(wtype, wname)
    g.hooksecurefunc = py_hooksecurefunc
    g.JoinTemporaryChannel = py_join_channel
    g.JoinChannelByName = py_join_channel
    g.LeaveChannelByName = py_leave_channel
    g.GetChannelName = lambda ch_name: state["channels"].get(ch_name, 0)
    g.ChatFrame_RemoveChannel = py_remove_channel
    g.NUM_CHAT_WINDOWS = 2
    g.ChatFrame1 = lua.table()
    g.ChatFrame2 = lua.table()
    g.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
    g.UIParent = make_widget("Frame", "UIParent")
    g.UISpecialFrames = lua.table()
    g.GameTooltip = lua.table(
        SetOwner=lambda *_a: None,
        SetItemByID=lambda *_a: None,
        AddLine=lambda *_a: None,
        AddDoubleLine=lambda *_a: None,
        Show=lambda *_a: None,
        Hide=lambda *_a: None,
    )
    g.BackdropTemplateMixin = lua.table()
    g.SlashCmdList = lua.table()
    g.DEFAULT_CHAT_FRAME = lua.table(AddMessage=lambda _self, msg: state["printed"].append(msg))
    g.BNET_CLIENT_WOW = "WoW"
    g.Constants = lua.table(CharacterNameSeparatorConsts=lua.table(CHARACTERNAME_SURNAME_SEPARATOR=" "))
    g.C_Map = lua.table()

    friends = bnet_friends or []

    def py_bn_send(game_acc_id, prefix, text):
        raw_bytes = text.encode("latin-1") if isinstance(text, str) else bytes(text)
        state["sent_messages"].append((prefix, raw_bytes, "BNET", game_acc_id))
        if bnet_bus is not None:
            bnet_bus(name, game_acc_id, prefix, raw_bytes)
        return True

    def py_bn_acc(i):
        fr = friends[i - 1]
        return lua.table(
            accountName=fr["name"],
            gameAccountInfo=lua.table(
                isOnline=True,
                gameAccountID=fr["gameID"],
                clientProgram="WoW",
                characterName=fr["name"],
            ),
        )

    g._py_bn_send = py_bn_send
    g._py_bn_acc = py_bn_acc
    g._py_bn_num = lambda: len(friends)
    g.C_BattleNet = lua.table()
    lua.execute("""
        function UnitName(u) return _py_uname(u) end
        function UnitFactionGroup(u) return _py_ufg(u) end
        function GetRealZoneText() return _py_zone() end
        function GetZoneText() return _py_zone() end
        function RegionalUniqueNamesEnabled() return true end
        function BNGetNumFriends() return _py_bn_num() end
        C_Map.GetBestMapForUnit = function(u) return _py_map_id(u) end
        C_BattleNet.SendGameData = function(gid, pfx, txt) return _py_bn_send(gid, pfx, txt) end
        C_BattleNet.GetFriendAccountInfo = function(i) return _py_bn_acc(i) end
        C_BattleNet.GetFriendNumGameAccounts = function() return 0 end
    """)
    g.C_Item = lua.table(
        GetItemNameByID=lambda item_id: f"MockItem {item_id}",
        RequestLoadItemDataByID=lambda _item_id: None,
    )
    g.C_GameRules = lua.table(
        IsGameRuleActive=lambda _r: False,
    )
    g.Enum = lua.table(GameRule=lua.table(PvPRuleset=1, RPRuleset=2, HardcoreRuleset=3))
    g.C_ChatInfo = lua.table(
        RegisterAddonMessagePrefix=lambda _p: True,
        SendAddonMessage=py_send_addon_message,
        InChatMessagingLockdown=lambda: state["chat_lockdown"],
    )
    lua.execute("""
        _py_lua_timers = {}
        C_Timer = {
            After = function(delay, fn)
                _py_lua_timers[#_py_lua_timers + 1] = { at = GetTime() + (tonumber(delay) or 0), fn = fn }
            end,
            NewTicker = function(_interval, _fn)
                return { Cancel = function() end }
            end,
        }
        function _py_run_timers()
            local nowClk = GetTime()
            local guard = 0
            while guard < 200 do
                local ran = false
                local i = 1
                while i <= #_py_lua_timers do
                    local t = _py_lua_timers[i]
                    if t.at <= nowClk then
                        table.remove(_py_lua_timers, i)
                        t.fn()
                        ran = true
                    else
                        i = i + 1
                    end
                end
                if not ran then break end
                guard = guard + 1
            end
        end
    """)

    # Exact Auctionator DatabaseMixin mock matching installed Forever Auctionator
    auc_db_table = lua.table()

    def py_record_set_price(db_key, price, qty=1):
        state["set_price_calls"].append((db_key, int(price), int(qty or 1)))

    def db_process_scan(self, item_indexes, callback=None):
        # Simulate Auctionator's async SetPrice ticks inside ProcessScan
        def finish():
            count = 0
            for db_key, rows in item_indexes.items():
                min_p = None
                avail = 0
                for _, row in rows.items():
                    p = row["price"]
                    a = row["available"]
                    avail += a
                    if min_p is None or p < min_p:
                        min_p = p
                if min_p is not None and avail > 0:
                    self.SetPrice(self, db_key, min_p, avail)
                    count += 1
            if callback is not None:
                callback(count)

        py_timer_after(0.1, finish)

    g._py_record_set_price = py_record_set_price
    g._py_db_process_scan = db_process_scan
    g.Auctionator = lua.table(
        Constants=lua.table(SCAN_DAY_0=now_ts - 86400, IsForever=True),
        Variables=lua.table(GetConnectedRealmRoot=lambda: f"{ruleset} {faction}"),
        Database=lua.table(db=auc_db_table),
    )
    lua.execute("""
        Auctionator.Database.SetPrice = function(self, k, p, q)
            _py_record_set_price(k, p, q or 1)
            local entry = self.db[k]
            if not entry then
                entry = { m = p, h = {}, l = {}, a = {} }
                self.db[k] = entry
            end
            entry.m = p
            entry.h["1"] = p
            entry.a["1"] = q or 1
        end
        Auctionator.Database.ProcessScan = function(self, idx, cb) return _py_db_process_scan(self, idx, cb) end
        Auctionator.Database.GetItemCount = function(self)
            local n = 0
            for _ in pairs(self.db) do n = n + 1 end
            return n
        end
    """)

    # Minimal default LibStub + LibDataBroker-1.1 + LibDBIcon-1.0 stub (matches bundled Libs/ path)
    lua.execute("""
        do
            local defaultLDBObjects = {}
            local defaultLDBButtons = {}
            local defaultLDB = {
                NewDataObject = function(_s, objName, obj)
                    defaultLDBObjects[objName] = obj
                    return obj
                end,
            }
            local defaultLDBIcon = {
                Register = function(_s, objName, _obj, db)
                    local b = CreateFrame("Button", "LibDBIcon10_" .. tostring(objName), UIParent)
                    if db and db.hide then b:Hide() else b:Show() end
                    defaultLDBButtons[objName] = b
                end,
                IsRegistered = function(_s, objName) return defaultLDBButtons[objName] ~= nil end,
                GetMinimapButton = function(_s, objName) return defaultLDBButtons[objName] end,
                Show = function(_s, objName)
                    local b = defaultLDBButtons[objName]
                    if b then b:Show() end
                end,
                Hide = function(_s, objName)
                    local b = defaultLDBButtons[objName]
                    if b then b:Hide() end
                end,
            }
            LibStub = function(libName, _silent)
                if libName == "LibDataBroker-1.1" then return defaultLDB end
                if libName == "LibDBIcon-1.0" then return defaultLDBIcon end
                return nil
            end
        end
    """)

    ns = lua.table()
    for fn in LUA_FILES:
        path = str(ADDON_DIR / fn).replace("\\", "/")
        loader = lua.eval(f'assert(loadfile("{path}"))')
        loader("AuctionatorEzSync", ns)

    def fire_event(ev, *args):
        for fr in list(state["events"].get(ev, [])):
            sc = fr.GetScript(fr, "OnEvent")
            if sc is not None:
                sc(fr, ev, *args)

    def deliver_bytes(sender, prefix, raw_bytes, dist, target=None):
        lstr = raw_bytes.decode("latin-1")
        fire_event("CHAT_MSG_ADDON", prefix, lstr, dist, sender, target)

    def run_timers(advance_sec=10.0):
        state["clock"] += float(advance_sec)
        ran = True
        guard = 0
        while ran and guard < 200:
            guard += 1
            ran = False
            due = [t for t in state["timers"] if t[0] <= state["clock"]]
            if due:
                state["timers"] = [t for t in state["timers"] if t[0] > state["clock"]]
                for _, fn in due:
                    fn()
                ran = True
            if g._py_run_timers():
                ran = True

    def deliver_bnet(sender_gid, prefix, raw_bytes):
        lstr = raw_bytes.decode("latin-1")
        fire_event("BN_CHAT_MSG_ADDON", prefix, lstr, "WHISPER", sender_gid)

    return {
        "lua": lua,
        "ns": ns,
        "state": state,
        "fire_event": fire_event,
        "deliver_bytes": deliver_bytes,
        "deliver_bnet": deliver_bnet,
        "run_timers": run_timers,
        "auc_db": auc_db_table,
    }


def make_records(n=2000, seed=42, base_min=29441500):
    rng = random.Random(seed)
    ids = sorted(rng.sample(range(50, 24000), n))
    recs = []
    for idx, item_id in enumerate(ids):
        if idx % 20 == 0:
            price = 1
        elif idx % 20 == 1:
            price = 10000 * 10000
        elif idx % 20 == 2:
            price = 9999 * 10000 + 9999
        elif rng.random() < 0.6:
            price = rng.randint(1, 5000) * 100
        else:
            price = rng.randint(1, 1500000)
        qty = rng.choice([1, 1, 1, 2, 5, 20, 200, 1000, 50000])
        min_ago = 0 if rng.random() < 0.8 else rng.randint(1, 180)
        roll = rng.random()
        if roll < 0.12:
            key_kind, key_extra = 1, rng.randint(1, 120)  # Forever gr:<id>:<suffix>
        elif roll < 0.20:
            key_kind, key_extra = 2, rng.choice([25, 45, 60, 66])  # g:<id>:<ilvl>
        else:
            key_kind, key_extra = 0, None
        recs.append({
            "id": item_id,
            "price": price,
            "qty": qty,
            "min": base_min - min_ago,
            "keyKind": key_kind,
            "keyExtra": key_extra,
        })
    return recs


def to_lua_records(lua, recs):
    tbl = lua.table()
    for i, r in enumerate(recs, 1):
        t = lua.table(id=r["id"], price=r["price"], qty=r["qty"], min=r["min"], keyKind=r["keyKind"])
        if r["keyExtra"] is not None:
            t["keyExtra"] = r["keyExtra"]
        tbl[i] = t
    return tbl


def test_1_codec_fuzz():
    print("[Test 1] Codec Fuzz (2,000 items: plain + gr: suffix + g: ilvl + forbidden bytes + export)...")
    p = make_peer("Tester")
    codec = p["ns"].Codec

    assert codec.BASE91_ALPHABET_SIZE == 91
    assert codec.ParseDBKey("12345") == (12345, 0, None)
    assert codec.ParseDBKey("gr:12345:17") == (12345, 1, 17)
    assert codec.ParseDBKey("g:12345:60") == (12345, 2, 60)
    assert codec.ParseDBKey("p:123") is None
    assert codec.FormatDBKey(12345, 0, None) == "12345"
    assert codec.FormatDBKey(12345, 1, 17) == "gr:12345:17"
    assert codec.FormatDBKey(12345, 2, 60) == "g:12345:60"

    # Special byte round-trip
    special = bytes([0x00, 0x01, 0x0A, 0x0D, 0x25, 0x5C, 0x7C, 0x7F, 0x80, 0xFD, 0xFE, 0xFF] * 20)
    special_l = special.decode("latin-1")
    enc8 = codec.Encode8Bit(special_l)
    assert not any(b in WOW_FORBIDDEN_8BIT for b in enc8.encode("latin-1"))
    assert codec.Decode8Bit(enc8).encode("latin-1") == special

    enc91 = codec.EncodeBase91(special_l)
    assert all(0x21 <= b <= 0x7E and b not in (0x25, 0x5C, 0x7C) for b in enc91.encode("latin-1"))
    assert codec.DecodeBase91(enc91).encode("latin-1") == special

    recs = make_records(2000)
    expected = sorted(
        [(r["id"], r["price"], r["qty"], r["min"], r["keyKind"], r["keyExtra"]) for r in recs],
        key=lambda x: (x[0], x[4], x[5] or 0),
    )
    lua_recs = to_lua_records(p["lua"], recs)

    # Test EncodePrice16 / DecodePrice16 accuracy across 1c..100,000g
    for c in list(range(1, 2048)) + [2048, 2049, 4095, 4096, 10000, 12345, 99999, 500000, 1234567, 10000000, 100000000, 1000000000]:
        u = codec.EncodePrice16(c)
        d = codec.DecodePrice16(u)
        if c <= 2047:
            assert d == c, f"Expected exact below 2048c: {c} -> {d}"
        else:
            rel_err = abs(d - c) / c
            assert rel_err < 0.0005, f"Relative error >= 0.05% for {c}: got {d} ({rel_err:.6f})"

    # P1 legacy lossless round-trip still works
    for enc in ("8bit", "ascii"):
        packets, stats = codec.PackPackets(lua_recs, "fnv1", "s1", enc, 250, p["lua"].table(compact=False))
        unpacked = []
        for i in range(1, len(packets) + 1):
            pkt_s = packets[i]
            assert pkt_s.startswith("P1,")
            assert len(pkt_s.encode("latin-1")) <= 250
            res = codec.UnpackPacket(pkt_s)
            assert res is not None and res.proto == "P1" and res.tag == "fnv1" and res.enc == enc
            for j in range(1, len(res.records) + 1):
                r = res.records[j]
                unpacked.append((r.id, r.price, r.qty, r.min, r.keyKind, r.keyExtra))
        assert unpacked == expected, f"P1 {enc} round-trip mismatch!"
        print(f"  P1 {enc:5s}: OK ({stats.totalItems} items -> {stats.totalPackets} pkts, {stats.avgPerPacket:.1f} items/pkt)")

    # P2 compact benchmark & round-trip accuracy (float16 >= 128c, omitted qty)
    for enc in ("8bit", "ascii"):
        packets, stats = codec.PackPackets(lua_recs, "fnv1", "s1", enc, 250, p["lua"].table(compact=True))
        unpacked = []
        for i in range(1, len(packets) + 1):
            pkt_s = packets[i]
            assert pkt_s.startswith("P2,")
            assert len(pkt_s.encode("latin-1")) <= 250
            res = codec.UnpackPacket(pkt_s)
            assert res is not None and res.proto == "P2" and res.tag == "fnv1" and res.enc == enc
            for j in range(1, len(res.records) + 1):
                r = res.records[j]
                unpacked.append((r.id, r.price, r.min, r.keyKind, r.keyExtra))
        assert len(unpacked) == len(expected)
        for (gid, gp, gmin, gkk, gke), (eid, ep, _eq, emin, ekk, eke) in zip(unpacked, expected):
            assert (gid, gmin, gkk, gke) == (eid, emin, ekk, eke)
            if ep <= 2047:
                assert gp == ep
            else:
                assert abs(gp - ep) / ep < 0.0005
        eta_4k = (4000 / stats.avgPerPacket) / 0.9 / 60.0
        print(f"  P2 {enc:5s}: OK ({stats.totalItems} items -> {stats.totalPackets} pkts, {stats.avgPerPacket:.1f} items/pkt, 4k ETA @0.9/s = {eta_4k:.1f} min)")
        if enc == "8bit":
            assert stats.avgPerPacket >= 50.0, f"Expected higher P2 8bit density, got {stats.avgPerPacket:.1f}"
        else:
            assert stats.avgPerPacket >= 42.0, f"Expected higher P2 ascii density, got {stats.avgPerPacket:.1f}"

    exported = codec.ExportSnapshot(lua_recs)
    assert exported.startswith("!AEZ1:")
    imported, err = codec.ImportSnapshot(exported)
    assert err is None and imported is not None
    got_imp = [
        (imported[i].id, imported[i].price, imported[i].qty, imported[i].min, imported[i].keyKind, imported[i].keyExtra)
        for i in range(1, len(imported) + 1)
    ]
    assert got_imp == expected
    mid = len(exported) // 2
    corrupted = exported[:mid] + ("A" if exported[mid] != "A" else "B") + exported[mid + 1 :]
    bad, bad_err = codec.ImportSnapshot(corrupted)
    assert bad is None and bad_err == "checksum mismatch"
    print(f"  Export/Import: OK ({len(exported)} chars, corruption rejected)")


def test_2_two_peer_process_scan_presence_and_kpi():
    print("[Test 2] Two-Peer Live Simulation (ProcessScan, H1 presence, 10% loss, KPIs)...")
    peers = {}
    dropped = 0
    delivered = 0
    expected_items = 0

    def bus(sender_name, prefix, raw_bytes, dist, target):
        nonlocal dropped, delivered, expected_items
        for pname, peer in peers.items():
            if dist == "CHANNEL" and prefix == "AucEzSync":
                is_p = (
                    raw_bytes.startswith(b"P1,")
                    or raw_bytes.startswith(b"P2,")
                    or raw_bytes.startswith(b"P4,")
                )
                if pname != sender_name and is_p:
                    if (delivered + dropped + 1) % 4 == 0:
                        dropped += 1
                        continue
                    delivered += 1
                    pkt = peer["ns"].Codec.UnpackPacket(raw_bytes.decode("latin-1"))
                    if pkt is not None:
                        expected_items += len(pkt.records)
                peer["deliver_bytes"](sender_name, prefix, raw_bytes, dist, target)

    alice = make_peer("Alice", channel_bus=bus)
    bob = make_peer("Bob", channel_bus=bus)
    peers["Alice"] = alice
    peers["Bob"] = bob

    for p in (alice, bob):
        p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        p["fire_event"]("PLAYER_LOGIN")
        p["run_timers"](6.0)
        assert "AucEzSync1" in p["state"]["removed_channels"], "Channel should be hidden from chat frames!"

    # Confirm both peers passed E1 auto-probe and discovered each other via H1
    assert alice["ns"].Transport.activeEncoding == "8bit"
    assert bob["ns"].Transport.activeEncoding == "8bit"
    alice_peers = alice["ns"].Transport.GetOnlinePeers(alice["ns"].Transport)
    bob_peers = bob["ns"].Transport.GetOnlinePeers(bob["ns"].Transport)
    assert len(alice_peers) == 1 and alice_peers[1].name == "Bob"
    assert len(bob_peers) == 1 and bob_peers[1].name == "Alice"

    # Alice runs a real Auctionator ProcessScan with 500 items (including Forever gr: keys)
    recs = make_records(500, seed=77, base_min=alice["state"]["now"] // 60)
    idx_tbl = alice["lua"].table()
    for r in recs:
        db_key = alice["ns"].Codec.FormatDBKey(r["id"], r["keyKind"], r["keyExtra"])
        idx_tbl[db_key] = alice["lua"].table_from([
            alice["lua"].table(price=r["price"], available=r["qty"]),
            alice["lua"].table(price=r["price"] + 500, available=2),
        ])

    bob_price_before = bob["ns"].Transport.stats.pricePktsSent
    alice["fire_event"]("AUCTION_HOUSE_SHOW")
    alice_db = alice["lua"].globals().Auctionator.Database
    alice_db.ProcessScan(alice_db, idx_tbl)
    alice["run_timers"](1.0)  # runs ProcessScan async SetPrice tick (must NOT double-broadcast)

    for _ in range(60):
        alice["state"]["clock"] += 2.0
        alice["ns"].Transport.FlushAll(alice["ns"].Transport)
        bob["run_timers"](1.0)

    # Check exact delivery & zero echo/duplicate sends (Bob may send a single S1 request, never price packets)
    applied = bob["ns"].Bridge.appliedTotal
    assert applied == expected_items and dropped >= 1, f"applied={applied} vs expected={expected_items} (dropped={dropped})"
    assert bob["ns"].Transport.stats.pricePktsSent == bob_price_before, "Bob echoed peer price data!"
    assert alice["ns"].Transport.stats.itemsSent == 500, f"Duplicate sends! itemsSent={alice['ns'].Transport.stats.itemsSent}"

    # Verify KPI metrics on both peers
    am = alice["ns"].Metrics(alice["ns"])
    bm = bob["ns"].Metrics(bob["ns"])
    assert am.localFullScans == 1 and am.lastScan is not None and am.lastScan["items"] == 500
    assert am.totalItemsSent == 500 and am.totalPacketsSent >= 5
    assert bm.totalItemsRecv == applied and bm.totalPacketsRecv == delivered
    assert bm.lastRecv is not None and bm.lastRecv.sender == "Alice"
    assert len(bob["ns"].Bridge.recentPrices) == 25
    print(f"  OK: H1 mutual discovery, {applied}/500 synced (dropped={dropped}), 0 dupes/echoes, KPIs accurate")

    # Test PushLocalSnapshot() + ClearQueue() ("Stop")
    alice["state"]["clock"] += 2.0
    n_push, p_push = alice["ns"].Transport.PushLocalSnapshot(alice["ns"].Transport)
    assert n_push == 500 and p_push >= 5
    dropped_q = alice["ns"].Transport.ClearQueue(alice["ns"].Transport)
    assert dropped_q >= 0 and alice["ns"].Transport.QueueInfo(alice["ns"].Transport).queued == 0
    print(f"  OK: PushLocalSnapshot queued {n_push} items in {p_push} P2 pkts, ClearQueue stopped cleanly")

    # Test todayOnly filtering + base-items-first ordering + stale entry skip
    today_key = str((alice["state"]["now"] - (alice["state"]["now"] - 86400)) // 86400)
    stale_key = "0"
    alice["ns"].Bridge.localMeta = alice["lua"].table()
    alice["auc_db"]["99901"] = alice["lua"].table(m=5000, h=alice["lua"].table(**{stale_key: 5000}), l=alice["lua"].table(), a=alice["lua"].table())
    alice["auc_db"]["99902"] = alice["lua"].table(m=7000, h=alice["lua"].table(**{today_key: 7000}), l=alice["lua"].table(), a=alice["lua"].table())
    alice["auc_db"]["gr:100:5"] = alice["lua"].table(m=8000, h=alice["lua"].table(**{today_key: 8000}), l=alice["lua"].table(), a=alice["lua"].table())
    snap_today = alice["ns"].Bridge.CollectSnapshot(alice["ns"].Bridge, 0, None, alice["lua"].table(todayOnly=True))
    got_keys = [alice["ns"].Codec.FormatDBKey(snap_today[i].id, snap_today[i].keyKind, snap_today[i].keyExtra) for i in range(1, len(snap_today) + 1)]
    assert "99901" not in got_keys, "Stale 21d entry should be skipped by todayOnly!"
    assert "99902" in got_keys and "gr:100:5" in got_keys
    assert got_keys.index("99902") < got_keys.index("gr:100:5"), "Base items must be ordered before gr: variants!"
    # Also confirm login auto-sync fired S1 and auto-push is safe
    assert any(msg[1].startswith(b"S1,") for msg in alice["state"]["sent_messages"]), "Auto-sync S1 did not fire on login!"
    print("  OK: todayOnly skipped stale entries, base items ordered first, auto-sync S1 fired")


def test_3_auto_probe_fallback():
    print("[Test 3] E1 Auto-Probe Fallback (high bytes mangled to '?')...")
    peers = {}

    def mangling_bus(sender_name, prefix, raw_bytes, dist, target):
        mangled = bytes(0x3F if b >= 0x80 else b for b in raw_bytes)
        for _, peer in peers.items():
            peer["deliver_bytes"](sender_name, prefix, mangled, dist, target)

    alice = make_peer("Alice", channel_bus=mangling_bus)
    bob = make_peer("Bob", channel_bus=mangling_bus)
    peers["Alice"] = alice
    peers["Bob"] = bob

    for p in (alice, bob):
        p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        p["fire_event"]("PLAYER_LOGIN")
        p["run_timers"](6.0)

    assert alice["ns"].Transport.activeEncoding == "ascii"
    assert alice["ns"].Transport.stats.probesFailed == 1

    recs = make_records(60, seed=19, base_min=alice["state"]["now"] // 60)
    alice["ns"].Transport.BroadcastScan(alice["ns"].Transport, to_lua_records(alice["lua"], recs), False)
    for _ in range(10):
        alice["state"]["clock"] += 2.0
        alice["ns"].Transport.FlushAll(alice["ns"].Transport)
    bob["run_timers"](1.0)

    assert bob["ns"].Bridge.appliedTotal == 60
    print("  OK: E1 switched to Base91 ASCII -> 60/60 items delivered")


def test_4_security_and_neutral_ah():
    print("[Test 4] Security (4x outlier guard, 5-strike 24h mute, Neutral AH pause)...")
    peer = make_peer("Guard", npc_faction="Neutral", map_id=1434, zone_text="Booty Bay")
    peer["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    peer["fire_event"]("PLAYER_LOGIN")
    peer["run_timers"](1.0)

    ns = peer["ns"]
    t = ns.Transport
    b = ns.Bridge
    lua = peer["lua"]
    now_min = peer["state"]["now"] // 60

    b.localMeta["500"] = lua.table(ts=peer["state"]["now"] - 600, own=True, price=10000, qty=5)
    out_rec = lua.table_from([lua.table(id=500, price=50000, qty=1, min=now_min, keyKind=0)])
    assert b.ApplyPeerRecords(b, "Troll1", out_rec) == 0
    assert t.stats.droppedOutlier == 1
    assert b.ApplyPeerRecords(b, "Peer2", out_rec) == 1

    for i in range(1, 6):
        k = str(800 + i)
        ts = peer["state"]["now"] - 50
        assert t.CheckPrice(t, k, 50000, ts, "BadGuy") is True
        t.OnOwnPrice(t, k, 10000, ts + 20)
    assert t.IsMuted(t, "BadGuy") is True
    assert t.CheckPrice(t, "999", 1000, peer["state"]["now"], "BadGuy") is False

    # Neutral AH (Booty Bay / map 1434 + Neutral NPC) pauses sharing
    peer["fire_event"]("AUCTION_HOUSE_SHOW")
    assert ns.IsNeutralAH(ns) is True
    assert t.BroadcastScan(t, to_lua_records(lua, make_records(5, seed=1, base_min=now_min)), False) == 0
    assert b.ApplyPeerRecords(b, "Clean", to_lua_records(lua, make_records(5, seed=1, base_min=now_min))) == 0
    peer["fire_event"]("AUCTION_HOUSE_CLOSED")
    assert ns.IsNeutralAH(ns) is False
    print("  OK: outlier corroboration, 5-strike 24h mute, and Neutral AH pause verified")


def test_5_ui_smoke():
    print("[Test 5] UI + Leyline Map Smoke Test (surname, mask, BNet FX, 3 tabs, resize, scale)...")
    peer = make_peer("Ez", surname="Bankin")
    peer["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    peer["fire_event"]("PLAYER_LOGIN")
    peer["run_timers"](1.0)

    ns = peer["ns"]
    assert ns.PlayerName(ns) == "Ez Bankin"
    peer["deliver_bytes"]("Ez Bankin-PvP", "AucEzSync", b"H1," + ns.MarketTag(ns).encode("latin-1") + b",0.5.0,8,10,0", "CHANNEL", 5)
    assert len(ns.Transport.GetOnlinePeers(ns.Transport)) == 0, "Self-echo must NOT create a peer!"

    ns.Transport.peers["Robina Hoodie"] = peer["lua"].table(
        name="Robina Hoodie", version="0.5.0", enc="ascii", items=420, shared=10, lastSeen=peer["state"]["now"], via="bnet"
    )
    ns.Bridge.ApplyPeerRecords(
        ns.Bridge,
        "Robina Hoodie",
        to_lua_records(peer["lua"], make_records(10, seed=9, base_min=peer["state"]["now"] // 60)),
    )
    m = ns.Metrics(ns)
    m.localFullScans = 2
    m.lastScan = peer["lua"].table(ts=peer["state"]["now"] - 30, items=420, packets=11, enc="8bit")
    m.lastRecv = peer["lua"].table(ts=peer["state"]["now"] - 5, sender="Robina Hoodie", applied=10, total=10, bytes=128, enc="BNet")

    ns.UI.Show(ns.UI)
    assert ns.UI.frame.IsShown(ns.UI.frame) is True
    assert ns.UI.frame._encBtn is None, "Manual encoding button should be removed!"
    assert ns.UI.activeTab == "map"

    ns.UI.frame.SetSize(ns.UI.frame, 840, 640)
    ns.UI.SetWindowScale(ns.UI, 1.2)
    assert abs(ns.UI.frame.GetScale(ns.UI.frame) - 1.2) < 0.01

    ns.Fire(ns, "NET_FX", "tx", None, "BNET", 0)
    ns.Fire(ns, "NET_FX", "rx", "Robina Hoodie", "BNET", 1350)
    for _ in range(40):
        ns.MapUI.Step(ns.MapUI, 0.05)

    ns.UI.SelectTab(ns.UI, "kpi")
    ns.UI.Refresh(ns.UI)
    ns.UI.SelectTab(ns.UI, "live")

    # Responsive Dispatch Log & Online Allies scaling across min/max window heights
    for i in range(40):
        ns.LogFeed(ns, f"entry {i}", "info")
    for i in range(25):
        ns.Transport.peers[f"Ally{i}"] = peer["lua"].table(
            name=f"Ally{i}", version="0.7.3", enc="8bit", items=100, shared=1, lastSeen=peer["state"]["now"], via="channel"
        )
    ns.UI.frame.SetSize(ns.UI.frame, 520, 440)
    assert ns.UI.visibleFeedRows == 13, f"min visibleFeedRows={ns.UI.visibleFeedRows}"
    assert ns.UI.feedRows[13].IsShown(ns.UI.feedRows[13]) is True
    assert ns.UI.feedRows[14].IsShown(ns.UI.feedRows[14]) is False
    assert ns.UI.visiblePeerRows == 10, f"min visiblePeerRows={ns.UI.visiblePeerRows}"
    assert ns.UI.peerRows[11].IsShown(ns.UI.peerRows[11]) is False

    ns.UI.frame.SetSize(ns.UI.frame, 1080, 840)
    assert ns.UI.visibleFeedRows == 38, f"max visibleFeedRows={ns.UI.visibleFeedRows}"
    assert ns.UI.feedRows[38].IsShown(ns.UI.feedRows[38]) is True
    assert ns.UI.feedRows[39].IsShown(ns.UI.feedRows[39]) is False
    assert ns.UI.visiblePeerRows == 29, f"max visiblePeerRows={ns.UI.visiblePeerRows}"

    ns.UI.SelectTab(ns.UI, "map")

    # Globe wording & hidden peers when sharing is turned Off
    ns.db.settings.mode = "off"
    ns.Fire(ns, "SETTINGS_CHANGED")
    assert ns.MapUI.activeCount == 0, f"Expected 0 active peers when Off, got {ns.MapUI.activeCount}"
    off_txt = ns.MapUI.emptyText.GetText(ns.MapUI.emptyText)
    assert "turned off" in off_txt and "Awaiting allies on Off" not in off_txt, f"Bad Off wording: {off_txt}"
    ns.db.settings.mode = "auto"
    ns.Fire(ns, "SETTINGS_CHANGED")

    ns.UI.ShowExport(ns.UI)
    assert ns.UI.importFrame.IsShown(ns.UI.importFrame) is True
    exp_text = ns.UI.importFrame._edit.GetText(ns.UI.importFrame._edit)
    assert exp_text.startswith("!AEZ1:")
    print("  OK: Ez Bankin self-echo ignored, no encoding UI, BNet FX + 3 tabs + resize + scale OK")


def test_6_p3_bnet_turbo_and_delta():
    print("[Test 6] Battle.net 4KB Turbo (P4) + Delta-Only Sync...")
    p = make_peer("Bench")
    codec = p["ns"].Codec

    base_recs = []
    rng = random.Random(2026)
    for item_id in sorted(rng.sample(range(50, 24000), 4000)):
        base_recs.append({"id": item_id, "price": rng.randint(50, 800000), "qty": 1, "min": 29441500, "keyKind": 0, "keyExtra": None})

    peers_by_gid = {}

    def bnet_bus(sender_name, target_gid, prefix, raw_bytes):
        sender_gid = 101 if sender_name == "Ez" else 202
        dst = peers_by_gid.get(target_gid)
        if dst is not None:
            dst["deliver_bnet"](sender_gid, prefix, raw_bytes)

    ez = make_peer("Ez", surname="Bankin", bnet_bus=bnet_bus, bnet_friends=[{"name": "Robina Hoodie", "gameID": 202}])
    rob = make_peer("Robina Hoodie", bnet_bus=bnet_bus, bnet_friends=[{"name": "Ez Bankin", "gameID": 101}])
    peers_by_gid[101] = ez
    peers_by_gid[202] = rob

    for peer in (ez, rob):
        peer["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        peer["fire_event"]("PLAYER_LOGIN")
        peer["run_timers"](1.0)

    assert len(ez["ns"].Transport.ConfirmedBNetPeerIDs(ez["ns"].Transport)) == 1
    assert len(rob["ns"].Transport.ConfirmedBNetPeerIDs(rob["ns"].Transport)) == 1

    idx_tbl = ez["lua"].table()
    for r in base_recs:
        idx_tbl[str(r["id"])] = ez["lua"].table_from([ez["lua"].table(price=r["price"], available=1)])
    ez["fire_event"]("AUCTION_HOUSE_SHOW")
    ez_db = ez["lua"].globals().Auctionator.Database
    ez_db.ProcessScan(ez_db, idx_tbl)
    ez["run_timers"](1.0)
    for _ in range(10):
        ez["state"]["clock"] += 2.0
        ez["ns"].Transport.FlushBNetAll(ez["ns"].Transport)

    assert rob["ns"].Bridge.appliedTotal == 4000, f"Expected 4000 via BNet, got {rob['ns'].Bridge.appliedTotal}"
    bnet_p4_sent = [m for m in ez["state"]["sent_messages"] if m[2] == "BNET" and m[1].startswith(b"P4,")]
    assert 2 <= len(bnet_p4_sent) <= 4, f"Expected 2-4 BNet P4 msgs for 4,000 items, got {len(bnet_p4_sent)}"
    print(f"  OK: BNet Turbo synced 4,000/4,000 items in {len(bnet_p4_sent)} P4 messages!")

    idx2 = ez["lua"].table()
    for i, r in enumerate(base_recs):
        new_p = int(r["price"] * 1.10) if i < 20 else r["price"]
        idx2[str(r["id"])] = ez["lua"].table_from([ez["lua"].table(price=new_p, available=1)])
    sent_before = ez["ns"].Transport.stats.itemsSent
    ez_db.ProcessScan(ez_db, idx2)
    ez["run_timers"](1.0)
    delta_sent = ez["ns"].Transport.stats.itemsSent - sent_before
    assert delta_sent == 20, f"Expected delta-only broadcast of 20 items, got {delta_sent}"
    print(f"  OK: Delta-only scan broadcast {delta_sent}/4,000 changed items!")


def test_7_p4_unified_bitstream():
    print("[Test 7] P4 Unified Bitstream (12b log, adaptive k, big-gap split, grouped gr:, g: fallback)...")
    p = make_peer("P4Test")
    codec = p["ns"].Codec

    # 12-bit log translator accuracy check across 10s .. 1,000,000g
    for c in [1, 2, 10, 100, 500, 1000, 12345, 99999, 500000, 40009728, 500000000, 10000000000]:
        u = codec.EncodePrice12(c)
        assert 0 <= u <= 4095
        d = codec.DecodePrice12(u)
        if c >= 1000:
            err = abs(d - c) / c
            assert err <= 0.0030, f"P4 price12 error {err:.4f} > 0.30% for {c} (got {d})"

    rng = random.Random(6001)
    # Mixed plain (Classic 25..24,000 + Forever custom jump 200,000..291,874)
    plain_ids = sorted(rng.sample(range(25, 24000), 3600) + rng.sample(range(200000, 291874), 400))
    plain_recs = [
        {"id": iid, "price": rng.randint(100, 5000000), "qty": 1, "min": 29441500, "keyKind": 0, "keyExtra": None}
        for iid in plain_ids
    ]
    # Sparse 200-item delta across huge ID range
    sparse_ids = sorted(rng.sample(range(25, 24000), 170) + rng.sample(range(200000, 291874), 30))
    sparse_recs = [
        {"id": iid, "price": rng.randint(1000, 2000000), "qty": 1, "min": 29441500, "keyKind": 0, "keyExtra": None}
        for iid in sparse_ids
    ]
    # Grouped Forever gr:<id>:<suffix> (300 baseIDs x 14 suffixes = 4,200 entries)
    gr_recs = []
    for bid in sorted(rng.sample(range(1000, 22000), 300)):
        base_p = rng.randint(5000, 800000)
        for suf in sorted(rng.sample(range(4, 53), 14)):
            p_var = max(100, int(base_p * rng.uniform(0.7, 1.4)))
            gr_recs.append({"id": bid, "price": p_var, "qty": 1, "min": 29441500, "keyKind": 1, "keyExtra": suf})
    # g:<id>:<ilvl> fallback
    ilvl_recs = [
        {"id": 1000 + i * 7, "price": 50000 + i * 1000, "qty": 1, "min": 29441500, "keyKind": 2, "keyExtra": 60}
        for i in range(25)
    ]

    mixed = plain_recs + gr_recs + ilvl_recs
    ch_plain, st_p = codec.PackBitstreamP4(to_lua_records(p["lua"], plain_recs), "hlf7", "r1", "8bit", 254)
    ch_gr, st_g = codec.PackBitstreamP4(to_lua_records(p["lua"], gr_recs), "hlf7", "r2", "8bit", 254)
    ch_sparse, st_s = codec.PackBitstreamP4(to_lua_records(p["lua"], sparse_recs), "hlf7", "r3", "8bit", 254)
    bn_pg, st_bm_pg = codec.PackBitstreamP4(to_lua_records(p["lua"], plain_recs + gr_recs), "hlf7", "r4", "ascii", 3980)
    bn_mixed, st_bm = codec.PackBitstreamP4(to_lua_records(p["lua"], mixed), "hlf7", "r4", "ascii", 3980)

    print(f"  P4 plain 4,000 (w/ 200k jump): {st_p.totalPackets} pkts ({st_p.avgPerPacket:.1f} items/pkt)")
    print(f"  P4 gr:   4,200 (14 suf/item):  {st_g.totalPackets} pkts ({st_g.avgPerPacket:.1f} items/pkt)")
    print(f"  P4 sparse 200 (w/ 200k jump):  {st_s.totalPackets} pkts ({st_s.avgPerPacket:.1f} items/pkt)")
    print(f"  P4 BNet 8,200 (plain+gr:):     {st_bm_pg.totalPackets} pkts ({st_bm_pg.avgPerPacket:.1f} items/pkt)")
    print(f"  P4 BNet mixed 8,225 (+25 g:):  {st_bm.totalPackets} pkts ({st_bm.avgPerPacket:.1f} items/pkt)")

    assert st_p.avgPerPacket >= 100.0, f"Plain density too low: {st_p.avgPerPacket:.1f}"
    assert st_g.avgPerPacket >= 100.0, f"gr: density too low: {st_g.avgPerPacket:.1f}"
    assert st_bm_pg.avgPerPacket >= 1100.0, f"BNet plain+gr: density too low: {st_bm_pg.avgPerPacket:.1f}"
    assert st_s.totalPackets <= 6, f"Sparse 200-item delta blew up: {st_s.totalPackets} pkts"

    # Full roundtrip + forbidden-byte check for 8-bit packets
    for pkts, limit, is_8bit in ((ch_plain, 254, True), (ch_gr, 254, True), (bn_mixed, 3980, False)):
        for i in range(1, len(pkts) + 1):
            pkt_s = pkts[i]
            raw = pkt_s.encode("latin-1")
            assert len(raw) <= limit, f"Packet exceeded {limit}B: {len(raw)}"
            if is_8bit:
                assert not (set(raw) & WOW_FORBIDDEN_8BIT), "Forbidden byte in 8-bit P4 packet!"
            res = codec.UnpackPacket(pkt_s)
            assert res is not None, f"Failed to unpack packet {i}"

    # Verify exact decoded record set on mixed BNet packets
    got_map = {}
    for i in range(1, len(bn_mixed) + 1):
        res = codec.UnpackPacket(bn_mixed[i])
        assert res is not None
        for j in range(1, len(res.records) + 1):
            r = res.records[j]
            dk = codec.FormatDBKey(r.id, r.keyKind, r.keyExtra)
            got_map[dk] = r.price
    assert len(got_map) == len(mixed), f"Expected {len(mixed)} decoded, got {len(got_map)}"
    for er in mixed:
        dk = codec.FormatDBKey(er["id"], er["keyKind"], er["keyExtra"])
        assert dk in got_map, f"Missing {dk}"
        gp = got_map[dk]
        if er["price"] >= 1000:
            assert abs(gp - er["price"]) / er["price"] <= 0.0030

    # Extreme 2-item gap split check (ID 25 and ID 250000)
    two_big = to_lua_records(p["lua"], [
        {"id": 25, "price": 5000, "qty": 1, "min": 29441500, "keyKind": 0, "keyExtra": None},
        {"id": 250000, "price": 9000, "qty": 1, "min": 29441500, "keyKind": 0, "keyExtra": None},
    ])
    tb_pkts, tb_st = codec.PackBitstreamP4(two_big, "hlf7", "rb", "8bit", 254)
    assert tb_st.totalPackets == 2, f"Expected hard gap split into 2 pkts, got {tb_st.totalPackets}"
    for i in range(1, len(tb_pkts) + 1):
        assert codec.UnpackPacket(tb_pkts[i]) is not None

    # Backward compatibility: P1, P2, P4 all unpack cleanly
    sample = to_lua_records(p["lua"], plain_recs[:30])
    p1, _ = codec.PackPackets(sample, "hlf7", "a", "ascii", 254, p["lua"].table(compact=False))
    p2, _ = codec.PackPackets(sample, "hlf7", "b", "ascii", 254, p["lua"].table(compact=True))
    p4, _ = codec.PackBitstreamP4(sample, "hlf7", "d", "ascii", 254)
    for label, lst in (("P1", p1), ("P2", p2), ("P4", p4)):
        res = codec.UnpackPacket(lst[1])
        assert res is not None and res.proto == label, f"{label} unpack failed"
    print("  OK: P4 density, accuracy, gap-split, forbidden bytes, and P1/P2/P4 compatibility verified")


def test_8_ctl_byte_budget_pacer():
    print("[Test 8] ChatThrottleLib Byte-Budget Pacer (instant burst, 780 B/s sustained, FPS guard)...")
    peer = make_peer("Pacer")
    peer["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    peer["fire_event"]("PLAYER_LOGIN")
    peer["run_timers"](4.0)
    t = peer["ns"].Transport
    # Ensure full burst tokens at start (bypass login presence cost)
    peer["state"]["sent_messages"].clear()
    # Wait 6s to refill to full 3600B burst
    peer["state"]["clock"] += 6.0

    # Enqueue 40 max-size (254B) dummy P4-like strings
    payload = "P4,hlf7,8,abc,r1," + ("x" * (254 - 17))
    assert len(payload) == 254
    for _ in range(40):
        t.Enqueue(t, payload, peer["lua"].table())

    burst_sent = t.FlushAll(t)
    assert burst_sent >= 10, f"Expected >=10 packet instant burst, got {burst_sent}"
    assert burst_sent <= 13, f"Burst exceeded CTL safety cap: {burst_sent}"
    print(f"  Instant burst: {burst_sent} x 254B packets in <1s!")

    # Measure sustained bytes/sec over 10 seconds at 60 FPS (step 0.25s)
    start_count = len(peer["state"]["sent_messages"])
    for _ in range(40):
        peer["state"]["clock"] += 0.25
        t.FlushAll(t)
    sustained_pkts = len(peer["state"]["sent_messages"]) - start_count
    cost_per_pkt = 254 + len("AucEzSync") + 40
    sustained_bps = (sustained_pkts * cost_per_pkt) / 10.0
    print(f"  Sustained (60 FPS): {sustained_pkts} pkts / 10s = {sustained_bps:.0f} B/s (target <= 820 B/s)")
    assert 600.0 <= sustained_bps <= 820.0, f"Sustained BPS out of CTL range: {sustained_bps:.1f}"

    # Verify FPS < 20 halves throughput
    for _ in range(30):
        t.Enqueue(t, payload, peer["lua"].table())
    peer["state"]["fps"] = 10.0
    peer["state"]["clock"] += 0.01
    low_start = len(peer["state"]["sent_messages"])
    for _ in range(40):
        peer["state"]["clock"] += 0.25
        t.FlushAll(t)
    low_pkts = len(peer["state"]["sent_messages"]) - low_start
    low_bps = (low_pkts * cost_per_pkt) / 10.0
    print(f"  Low-FPS (10 FPS):   {low_pkts} pkts / 10s = {low_bps:.0f} B/s (~50% throttle)")
    assert low_bps < sustained_bps * 0.65, f"FPS guard did not halve rate: {low_bps:.0f} vs {sustained_bps:.0f}"
    print("  OK: CTL byte-budget burst, sustained pacing, and FPS guard verified")


def test_9_multipeer_s1_relay_and_bnet_sync():
    print("[Test 9] Multi-Peer Parallel S1 Slice Relay & Direct BNet S1 Sync...")
    peers = {}

    def chan_bus(sender_name, prefix, raw_bytes, dist, target):
        for pname, p in peers.items():
            if dist == "CHANNEL" and prefix == "AucEzSync":
                p["deliver_bytes"](sender_name, prefix, raw_bytes, dist, target)

    # 3 senders + 1 requester on hidden channel
    s1 = make_peer("Alpha", channel_bus=chan_bus)
    s2 = make_peer("Bravo", channel_bus=chan_bus)
    s3 = make_peer("Charlie", channel_bus=chan_bus)
    req = make_peer("Delta", channel_bus=chan_bus)
    for nm, p in (("Alpha", s1), ("Bravo", s2), ("Charlie", s3), ("Delta", req)):
        peers[nm] = p

    for p in peers.values():
        p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        p["fire_event"]("PLAYER_LOGIN")
    for p in peers.values():
        p["run_timers"](4.0)
        p["ns"].Transport.SendPresence(p["ns"].Transport, True)
        p["ns"].Transport.FlushAll(p["ns"].Transport)
    for p in peers.values():
        p["run_timers"](5.0)
        p["ns"].Transport.FlushAll(p["ns"].Transport)
    for nm, p in (("Alpha", s1), ("Bravo", s2), ("Charlie", s3)):
        seen = len(p["ns"].Transport.GetOnlinePeers(p["ns"].Transport))
        assert seen == 3, f"{nm} expected 3 online peers, saw {seen}"

    # All 3 senders hold the exact same 96 fresh items (3 per digest slice, within 1h sync window)
    now_min = s1["state"]["now"] // 60
    base_items = make_records(96, seed=314, base_min=now_min)
    # Give contiguous IDs across all 32 slices
    for i, r in enumerate(base_items):
        r["id"] = 1000 + i
        r["min"] = now_min
        r["keyKind"] = 0
        r["keyExtra"] = None
    for p in (s1, s2, s3):
        p["ns"].Bridge.ApplyPeerRecords(p["ns"].Bridge, "Seed", to_lua_records(p["lua"], base_items))
        p["state"]["sent_messages"].clear()

    # Wait for fresh burst tokens & verify all 3 senders see each other
    for p in peers.values():
        p["state"]["clock"] += 10.0

    ok, _rid = req["ns"].Transport.RequestSync(req["ns"].Transport)
    assert ok is True
    # Run reply stagger timers and flush all senders
    for p in (s1, s2, s3):
        p["run_timers"](5.0)
        p["ns"].Transport.FlushAll(p["ns"].Transport)

    sent_ids_by_peer = {}
    all_sent = []
    for nm, p in (("Alpha", s1), ("Bravo", s2), ("Charlie", s3)):
        ids = set()
        for _pfx, raw, dist, _tgt in p["state"]["sent_messages"]:
            if dist == "CHANNEL" and raw.startswith(b"P4,"):
                pkt = p["ns"].Codec.UnpackPacket(raw.decode("latin-1"))
                assert pkt is not None
                for j in range(1, len(pkt.records) + 1):
                    ids.add(pkt.records[j].id)
        sent_ids_by_peer[nm] = ids
        all_sent.extend(ids)

    print(f"  Parallel slice counts: Alpha={len(sent_ids_by_peer['Alpha'])}, Bravo={len(sent_ids_by_peer['Bravo'])}, Charlie={len(sent_ids_by_peer['Charlie'])}")
    assert all(len(v) > 0 for v in sent_ids_by_peer.values()), "All 3 peers should relay slices!"
    assert len(sent_ids_by_peer["Alpha"] & sent_ids_by_peer["Bravo"]) == 0, "Overlapping slices Alpha/Bravo!"
    assert len(sent_ids_by_peer["Alpha"] & sent_ids_by_peer["Charlie"]) == 0, "Overlapping slices Alpha/Charlie!"
    assert len(sent_ids_by_peer["Bravo"] & sent_ids_by_peer["Charlie"]) == 0, "Overlapping slices Bravo/Charlie!"
    assert len(all_sent) == 96 and len(set(all_sent)) == 96, f"Expected 96 unique items relayed, got {len(set(all_sent))}"
    assert req["ns"].Bridge.appliedTotal == 96, f"Requester expected 96 items, got {req['ns'].Bridge.appliedTotal}"

    # Direct BNet S1 sync test: answer via BNET (4KB) instead of CHANNEL
    bpeers = {}

    def bnet_bus(sender_name, target_gid, prefix, raw_bytes):
        dst = bpeers.get(target_gid)
        if dst is not None:
            sender_gid = 101 if sender_name == "Ez" else 202
            dst["deliver_bnet"](sender_gid, prefix, raw_bytes)

    ez = make_peer("Ez", surname="Bankin", bnet_bus=bnet_bus, bnet_friends=[{"name": "Robina Hoodie", "gameID": 202}])
    rob = make_peer("Robina Hoodie", bnet_bus=bnet_bus, bnet_friends=[{"name": "Ez Bankin", "gameID": 101}])
    bpeers[101] = ez
    bpeers[202] = rob
    for p in (ez, rob):
        p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        p["fire_event"]("PLAYER_LOGIN")
        p["run_timers"](1.0)
    for p in (ez, rob):
        p["state"]["clock"] += 5.0
        p["ns"].Transport.FlushBNetAll(p["ns"].Transport)
        p["state"]["clock"] += 5.0
    ez["ns"].Bridge.ApplyPeerRecords(ez["ns"].Bridge, "Seed", to_lua_records(ez["lua"], base_items))
    ez["state"]["sent_messages"].clear()
    rob["ns"].Transport.RequestSync(rob["ns"].Transport)
    rob["ns"].Transport.FlushBNetAll(rob["ns"].Transport)
    ez["state"]["clock"] += 5.0
    ez["ns"].Transport.FlushBNetAll(ez["ns"].Transport)
    ez_bnet_p4 = [m for m in ez["state"]["sent_messages"] if m[2] == "BNET" and m[1].startswith(b"P4,")]
    ez_chan_p4 = [m for m in ez["state"]["sent_messages"] if m[2] == "CHANNEL" and m[1].startswith(b"P4,")]
    assert len(ez_bnet_p4) == 1 and len(ez_chan_p4) == 0, f"Expected direct BNet S1 reply only, got bnet={len(ez_bnet_p4)} chan={len(ez_chan_p4)}"
    assert rob["ns"].Bridge.appliedTotal == 96, f"BNet requester expected 96 items, got {rob['ns'].Bridge.appliedTotal}"
    print("  OK: 3-peer disjoint slice relay + direct BNet S1 Turbo reply verified")


def test_10_v07_bnet_probe_cascade_and_3d_globe():
    print("[Test 10] v0.7.0 BNet 8-bit E1/E2 Probe + Fallback, Priority Cascade, & 3D Globe (35 peers)...")
    # A) BNet 8-bit probe PASS -> sends 8bit; BNet high-byte mangle -> silently falls back to Base91!
    for mangle in (False, True):
        peers_by_gid = {}

        def bnet_bus(sn, tgid, pfx, raw):
            dst = peers_by_gid.get(tgid)
            if not dst:
                return
            out = raw
            if mangle and (out.startswith(b"E1,") or out.startswith(b"E2,")):
                out = bytes(b if b < 128 else ord("?") for b in out)
            dst["deliver_bnet"](101 if sn == "Ez" else 202, pfx, out)

        ez = make_peer("Ez", surname="Bankin", bnet_bus=bnet_bus, bnet_friends=[{"name": "Robina Hoodie", "gameID": 202}])
        rob = make_peer("Robina Hoodie", bnet_bus=bnet_bus, bnet_friends=[{"name": "Ez Bankin", "gameID": 101}])
        peers_by_gid[101], peers_by_gid[202] = ez, rob
        for p in (ez, rob):
            p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
            p["fire_event"]("PLAYER_LOGIN")
            p["run_timers"](1.0)
        want = "ascii" if mangle else "8bit"
        assert ez["ns"].Transport.bnetPeers[202].enc == want, f"Expected BNet enc={want}, got {ez['ns'].Transport.bnetPeers[202].enc}"
        # Broadcast 200 items in Auto mode when ONLY BNet peer is online -> MUST skip CHANNEL!
        ez["state"]["clock"] += 5.0
        ez["ns"].Transport.FlushBNetAll(ez["ns"].Transport)
        ez["state"]["clock"] += 5.0
        ez["state"]["sent_messages"].clear()
        recs = to_lua_records(ez["lua"], make_records(200, seed=55, base_min=ez["state"]["now"] // 60))
        ez["ns"].Transport.BroadcastScan(ez["ns"].Transport, recs, False)
        ez["ns"].Transport.FlushAll(ez["ns"].Transport)
        ez["ns"].Transport.FlushBNetAll(ez["ns"].Transport)
        chan_p4 = [m for m in ez["state"]["sent_messages"] if m[2] == "CHANNEL" and m[1].startswith(b"P4,")]
        bnet_p4 = [m for m in ez["state"]["sent_messages"] if m[2] == "BNET" and m[1].startswith(b"P4,")]
        assert len(chan_p4) == 0, f"Auto mode should skip redundant CHANNEL when all peers on BNet! got {len(chan_p4)}"
        assert len(bnet_p4) >= 1
        want_hdr = b",a," if mangle else b",8,"
        assert want_hdr in bnet_p4[0][1][:20], f"Expected {want_hdr} in {bnet_p4[0][1][:20]}"
    print("  OK: BNet E1/E2 8-bit probe + Base91 fallback + smart BNet-only dedup verified")

    # B) Priority cascade modes: auto (NOT_ALLOWED_IN_CHANNEL -> Guild), bnet-only, guild-only, off
    p = make_peer("Cascade")
    p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p["fire_event"]("PLAYER_LOGIN")
    p["run_timers"](4.0)
    ns = p["ns"]
    assert ns.db.settings.mode == "auto", f"Default mode should be auto, got {ns.db.settings.mode}"
    p["fire_event"]("CHAT_MSG_CHANNEL_NOTICE", "NOT_ALLOWED_IN_CHANNEL", "", "", "", "", "", "", "", "AucEzSync1")
    lbl, tone = ns.Transport.StatusLabel(ns.Transport)
    assert tone == "ok" and "Guild" in lbl, f"Expected Guild fallback label, got {lbl}"
    ns.db.settings.mode = "bnet"
    ns.Fire(ns, "SETTINGS_CHANGED")
    lbl_b, _ = ns.Transport.StatusLabel(ns.Transport)
    assert "Battle.net" in lbl_b and ns.Transport.channelID is None
    ns.db.settings.mode = "guild"
    ns.Fire(ns, "SETTINGS_CHANGED")
    lbl_g, _ = ns.Transport.StatusLabel(ns.Transport)
    assert lbl_g == "Guild"
    ns.db.settings.mode = "off"
    ns.Fire(ns, "SETTINGS_CHANGED")
    lbl_o, _ = ns.Transport.StatusLabel(ns.Transport)
    assert lbl_o == "Off"
    print("  OK: Auto (BNet->Realm->Guild failover), BNet, Guild, and Off modes verified")

    # C) 3D Arcane Globe with 35 peers (> MAX_NODES=32 -> overflow badge, 20 Hz throttle, drag spin)
    gpeer = make_peer("Ez", surname="Bankin")
    gpeer["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    gpeer["fire_event"]("PLAYER_LOGIN")
    gpeer["run_timers"](1.0)
    gns = gpeer["ns"]
    # First verify <= 16 peers (3-segment curved Bezier LOD) with orbs + trails
    for i in range(1, 7):
        gns.Transport.peers[f"Ally{i:02d}"] = gpeer["lua"].table(
            name=f"Ally{i:02d}", version="0.7.2", enc="8bit", items=100 + i, shared=i * 5,
            lastSeen=gpeer["state"]["now"] - i, via=("bnet" if i <= 2 else "channel"),
        )
    gns.UI.Show(gns.UI)
    assert gns.UI.frame._modeBtns.auto is not None and gns.UI.frame._modeBtns.bnet is not None
    gns.MapUI.Layout(gns.MapUI)
    assert gns.MapUI.activeCount == 6
    gns.Fire(gns, "NET_FX", "tx", None, "BNET", 0)
    gns.Fire(gns, "NET_FX", "rx", "Ally01", "P4", 80)
    for _ in range(5):
        gns.MapUI.Step(gns.MapUI, 0.06)

    # Now expand to 35 peers (1-segment crowd LOD + overflowCount=3)
    for i in range(7, 36):
        gns.Transport.peers[f"Ally{i:02d}"] = gpeer["lua"].table(
            name=f"Ally{i:02d}", version="0.7.2", enc="8bit", items=100 + i, shared=i * 5,
            lastSeen=gpeer["state"]["now"] - i, via=("bnet" if i <= 3 else "channel"),
        )
    gns.MapUI.Layout(gns.MapUI)
    assert gns.MapUI.overflowCount == 3, f"Expected overflowCount=3 for 35 peers, got {gns.MapUI.overflowCount}"
    yaw0 = gns.MapUI.yaw
    gns.MapUI.Step(gns.MapUI, 0.01) # below 20 Hz threshold -> no jump
    assert gns.MapUI.yaw == yaw0
    gns.MapUI.Step(gns.MapUI, 0.06) # past 20 Hz threshold -> rotates!
    assert gns.MapUI.yaw > yaw0
    gns.Fire(gns, "NET_FX", "tx", None, "BNET", 0)
    gns.Fire(gns, "NET_FX", "rx", "Ally01", "P4", 120)
    for _ in range(10):
        gns.MapUI.Step(gns.MapUI, 0.06)
    print("  OK: 3D Globe (6-peer curved LOD + 35-peer crowd LOD, overflow=3, 20 Hz throttle, live FX) verified")


def test_11_audit_fixes():
    print("[Test 11] Audit Fixes (#1–#10: double S1, BNet retry, outlier agree, H1 skipBNet, P4 oldest min, rotate, grace)...")

    # #1: RequestSync in Auto mode when BNet friend is ALSO on CHANNEL must reply EXACTLY ONCE
    both = {}

    def chan_bus(sn, pfx, raw, dist, tgt):
        for pn, pr in both.items():
            if dist == "CHANNEL" and pfx == "AucEzSync":
                pr["deliver_bytes"](sn, pfx, raw, dist, tgt)

    def bnet_bus(sn, tgid, pfx, raw):
        dst = next((pr for pr in both.values() if (202 if sn == "Ez" else 101) == (202 if pr["ns"].PlayerName(pr["ns"]).startswith("Robina") else 101)), None)
        if dst:
            dst["deliver_bnet"](101 if sn == "Ez" else 202, pfx, raw)

    ez = make_peer("Ez", surname="Bankin", channel_bus=chan_bus, bnet_bus=bnet_bus, bnet_friends=[{"name": "Robina Hoodie", "gameID": 202}])
    rob = make_peer("Robina Hoodie", channel_bus=chan_bus, bnet_bus=bnet_bus, bnet_friends=[{"name": "Ez Bankin", "gameID": 101}])
    both["Ez"], both["Rob"] = ez, rob
    for p in (ez, rob):
        p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        p["fire_event"]("PLAYER_LOGIN")
    for p in (ez, rob):
        p["run_timers"](5.0)
        p["state"]["clock"] += 10.0
        p["ns"].Transport.FlushAll(p["ns"].Transport)
        p["ns"].Transport.FlushBNetAll(p["ns"].Transport)
        p["state"]["clock"] += 10.0
    seed = to_lua_records(ez["lua"], [{"id": 1000 + i, "price": 5000 + i * 10, "qty": 1, "min": ez["state"]["now"] // 60, "keyKind": 0, "keyExtra": None} for i in range(40)])
    ez["ns"].Bridge.ApplyPeerRecords(ez["ns"].Bridge, "Seed", seed)
    ez["state"]["sent_messages"].clear()
    rob["ns"].Transport.RequestSync(rob["ns"].Transport)
    rob["ns"].Transport.FlushAll(rob["ns"].Transport)
    rob["ns"].Transport.FlushBNetAll(rob["ns"].Transport)
    ez["state"]["clock"] += 5.0
    ez["ns"].Transport.FlushBNetAll(ez["ns"].Transport)
    ez_bnet_p4 = [m for m in ez["state"]["sent_messages"] if m[2] == "BNET" and m[1].startswith(b"P4,")]
    assert len(ez_bnet_p4) == 1, f"Audit #1 failed: expected 1 BNet P4 reply, got {len(ez_bnet_p4)}"

    # #2: bnetRawSend failure keeps packet in queue, backs off, retries, downgrades 8bit->ascii after 2 fails
    fail_flag = {"fail": True}
    ez["lua"].globals()._py_flaky_flag = lambda: fail_flag["fail"]
    ez["lua"].execute("""
        local _orig_bn = C_BattleNet.SendGameData
        C_BattleNet.SendGameData = function(gid, pfx, txt)
            if _py_flaky_flag() then return false end
            return _orig_bn(gid, pfx, txt)
        end
    """)
    ez["ns"].Transport.bnetPeers[202].enc = "8bit"
    ez["ns"].Transport.EnqueueBNet(ez["ns"].Transport, 202, "P4,eld2,8,abc,r9,x", False)
    ez["state"]["clock"] += 5.0
    assert ez["ns"].Transport.FlushBNetOne(ez["ns"].Transport) is False
    assert ez["ns"].Transport.QueueInfo(ez["ns"].Transport).bnetQueued == 1, "Packet must stay queued on fail!"
    assert ez["ns"].Transport.FlushBNetOne(ez["ns"].Transport) is False  # backed off!
    ez["state"]["clock"] += 5.0
    assert ez["ns"].Transport.FlushBNetOne(ez["ns"].Transport) is False  # 2nd fail -> downgrade!
    assert ez["ns"].Transport.bnetPeers[202].enc == "ascii", "Expected 8bit->ascii downgrade after 2 BNet fails"
    fail_flag["fail"] = False
    ez["state"]["clock"] += 5.0
    assert ez["ns"].Transport.FlushBNetOne(ez["ns"].Transport) is True
    assert ez["ns"].Transport.QueueInfo(ez["ns"].Transport).bnetQueued == 0

    # #3: CheckPrice rejects two disagreeing outliers (50000 vs 100 on 10000 item), accepts two agreeing (50000 vs 48000)
    sec = make_peer("Sec")
    sec["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    sec["fire_event"]("PLAYER_LOGIN")
    now_ts = sec["state"]["now"]
    sec["ns"].Bridge.localMeta["777"] = sec["lua"].table(ts=now_ts - 600, own=True, price=10000, qty=1)
    assert sec["ns"].Transport.CheckPrice(sec["ns"].Transport, "777", 50000, now_ts, "TrollA") is False
    assert sec["ns"].Transport.CheckPrice(sec["ns"].Transport, "777", 100, now_ts, "TrollB") is False  # opposite direction!
    assert sec["ns"].Transport.CheckPrice(sec["ns"].Transport, "777", 48000, now_ts, "RealC") is True   # agrees with TrollA!

    # #5: BroadcastScan in bnet mode with 0 friends must NOT increment totalItemsSent
    sec["ns"].db.settings.mode = "bnet"
    sent_before = sec["ns"].Metrics(sec["ns"]).totalItemsSent or 0
    recs5 = to_lua_records(sec["lua"], make_records(5, seed=3, base_min=now_ts // 60))
    assert sec["ns"].Transport.BroadcastScan(sec["ns"].Transport, recs5, False) == 0
    assert (sec["ns"].Metrics(sec["ns"]).totalItemsSent or 0) == sent_before

    # #6: Channel H1 reply does NOT spam BNet friends (SendPresence(false, true))
    ez["state"]["sent_messages"].clear()
    ez["ns"].Transport.SendPresence(ez["ns"].Transport, False, True)
    ez["ns"].Transport.FlushBNetAll(ez["ns"].Transport)
    bnet_h1 = [m for m in ez["state"]["sent_messages"] if m[2] == "BNET"]
    assert len(bnet_h1) == 0, f"Audit #6 failed: skipBNet sent {len(bnet_h1)} BNet msgs"

    # #7: P4 uses oldest baseMin within a 10m window, and splits >10m newer items into their own packet
    old_min = 29441000
    close_min = old_min + 5
    far_new_min = 29441500
    close_recs = to_lua_records(sec["lua"], [
        {"id": 100, "price": 5000, "qty": 1, "min": old_min, "keyKind": 0, "keyExtra": None},
        {"id": 101, "price": 6000, "qty": 1, "min": close_min, "keyKind": 0, "keyExtra": None},
    ])
    close_pkts, _ = sec["ns"].Codec.PackBitstreamP4(close_recs, "hlf7", "r1", "8bit", 254)
    close_dec = sec["ns"].Codec.UnpackPacket(close_pkts[1])
    assert len(close_pkts) == 1 and close_dec.baseMin == old_min, (
        f"Audit #7a failed: expected 1 pkt with oldest min {old_min}, got n={len(close_pkts)} min={close_dec.baseMin}"
    )
    age_recs = to_lua_records(sec["lua"], [
        {"id": 100, "price": 5000, "qty": 1, "min": old_min, "keyKind": 0, "keyExtra": None},
        {"id": 101, "price": 6000, "qty": 1, "min": far_new_min, "keyKind": 0, "keyExtra": None},
    ])
    age_pkts, _ = sec["ns"].Codec.PackBitstreamP4(age_recs, "hlf7", "r1", "8bit", 254)
    assert len(age_pkts) == 2, f"Audit #7b failed: expected 2 split pkts, got {len(age_pkts)}"
    assert sec["ns"].Codec.UnpackPacket(age_pkts[1]).baseMin == far_new_min
    assert sec["ns"].Codec.UnpackPacket(age_pkts[2]).baseMin == old_min

    # #8: v0.7.5 regression: future timestamp clamping (#1)
    fp = make_peer("FutureGuard")
    fp["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    fp["fire_event"]("PLAYER_LOGIN")
    fnow = fp["state"]["now"]
    fp["ns"].Bridge.localMeta["888"] = fp["lua"].table(ts=fnow, own=True, price=5000, qty=1)
    fut_recs = to_lua_records(fp["lua"], [
        {"id": 888, "price": 9999, "qty": 1, "min": (fnow + 540) // 60, "keyKind": 0, "keyExtra": None},
        {"id": 889, "price": 4200, "qty": 1, "min": (fnow + 540) // 60, "keyKind": 0, "keyExtra": None},
    ])
    assert fp["ns"].Bridge.ApplyPeerRecords(fp["ns"].Bridge, "FastClock", fut_recs) == 1
    assert fp["ns"].Bridge.localMeta["888"].price == 5000, "Future ts bypassed OWN_GRACE_SECONDS!"
    assert fp["ns"].Bridge.localMeta["889"].ts <= fnow, "Future ts was not clamped to now!"

    # #2: ScanBNetFriends skips wrong wowProjectID & puts unknown friends behind P4 packets
    bp = make_peer("BNetFilter")
    bp["lua"].globals().WOW_PROJECT_ID = 10
    bp["lua"].globals()._py_bn_num = lambda: 2
    bp["lua"].globals()._py_bn_acc = lambda i: bp["lua"].table(
        accountName=("RetailPal" if i == 1 else "ForeverPal"),
        gameAccountInfo=bp["lua"].table(
            isOnline=True,
            gameAccountID=(301 if i == 1 else 302),
            clientProgram="WoW",
            wowProjectID=(1 if i == 1 else 10),
            characterName=("RetailPal" if i == 1 else "ForeverPal"),
        ),
    )
    bp["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    bp["fire_event"]("PLAYER_LOGIN")
    bp["ns"].Transport.ClearQueue(bp["ns"].Transport)
    bp["ns"].Transport.EnqueueBNet(bp["ns"].Transport, 999, "P4,eld2,8,abc,r1,x", False)
    bp["state"]["sent_messages"].clear()
    n_scanned = bp["ns"].Transport.ScanBNetFriends(bp["ns"].Transport, True, True)
    assert n_scanned == 1, f"Expected 1 Forever friend pinged (skipping retail), got {n_scanned}"
    assert bp["state"]["sent_messages"][0][1].startswith(b"P4,"), "Discovery H1 jumped ahead of queued P4!"

    # #3: Export excludes stale 21-day entries (todayOnly) & round-trips cleanly
    ep = make_peer("Exporter")
    ep["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    ep["fire_event"]("PLAYER_LOGIN")
    ep["lua"].globals().Auctionator.Constants.SCAN_DAY_0 = ep["state"]["now"] - 86400 - 43200
    ep["ns"].Metrics(ep["ns"]).lastLocalScanAt = ep["state"]["now"] - 600
    ep["auc_db"]["77701"] = ep["lua"].table(m=3000, h=ep["lua"].table(**{"0": 3000}), l=ep["lua"].table(), a=ep["lua"].table())
    ep["auc_db"]["77702"] = ep["lua"].table(m=4000, h=ep["lua"].table(**{"1": 4000}), l=ep["lua"].table(), a=ep["lua"].table())
    ep["ns"].UI.ShowExport(ep["ns"].UI)
    exp_code = ep["ns"].UI.importFrame._edit.GetText(ep["ns"].UI.importFrame._edit)
    exp_recs, exp_err = ep["ns"].Codec.ImportSnapshot(exp_code)
    assert exp_err is None and exp_recs is not None
    exp_ids = [exp_recs[i].id for i in range(1, len(exp_recs) + 1)]
    assert 77702 in exp_ids and 77701 not in exp_ids, f"Export included stale item! ids={exp_ids}"

    # #4: Per-market metrics isolation & legacy db.metrics migration
    mp = make_peer("MultiRealm")
    mp["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    mp["ns"].db.metrics = mp["lua"].table(totalItemsSent=77, totalItemsRecv=88, lastLocalScanAt=123456)
    mp["ns"].db.migratedMetrics = False
    mp["ns"].marketKey = "1:PvE Alliance"
    assert mp["ns"].Metrics(mp["ns"]).totalItemsSent == 77
    mp["ns"].marketKey = "1:PvE Horde"
    assert mp["ns"].Metrics(mp["ns"]).totalItemsSent == 0, "Metrics leaked across factions!"
    assert mp["ns"].Metrics(mp["ns"]).lastLocalScanAt == 0, "lastLocalScanAt leaked across factions!"

    # #5: bnetRawSend increments pricePktsSent
    btx_before = ez["ns"].Transport.stats.pricePktsSent
    ez["ns"].Transport.EnqueueBNet(ez["ns"].Transport, 202, "P4,eld2,a,abc,r88,x", False)
    ez["state"]["clock"] += 5.0
    assert ez["ns"].Transport.FlushBNetOne(ez["ns"].Transport) is True
    assert ez["ns"].Transport.stats.pricePktsSent == btx_before + 1, "bnetRawSend did not increment pricePktsSent!"

    # #7: Late BNet E2 probe after 4s timeout still upgrades enc from ascii to 8bit
    lp = make_peer("LateProbe", bnet_friends=[{"name": "SlowPal", "gameID": 404}])
    lp["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    lp["fire_event"]("PLAYER_LOGIN")
    lp["state"]["sent_messages"].clear()
    lp["ns"].Transport.bnetPeers[404] = lp["lua"].table(name="SlowPal", lastSeen=lp["state"]["now"])
    lp["ns"].Transport.StartBNetProbe(lp["ns"].Transport, 404)
    e1_msg = next(m[1] for m in lp["state"]["sent_messages"] if m[1].startswith(b"E1,"))
    e1_parts = e1_msg.split(b",", 3)
    lp["run_timers"](5.0) # triggers 4s timeout -> falls back to ascii
    assert lp["ns"].Transport.bnetPeers[404].enc == "ascii"
    # Now late E2 arrives with intact PROBE_BYTES -> upgrades to 8bit!
    lp["deliver_bnet"](404, "AucEzSync", b"E2," + e1_parts[1] + b"," + e1_parts[2] + b"," + e1_parts[3])
    assert lp["ns"].Transport.bnetPeers[404].enc == "8bit", "Late E2 probe did not upgrade to 8bit!"

    # #10: onNoticeUser PASSWORD_CHANGED mutes attacker and rotates AucEzSync1 -> AucEzSync2
    rot_p = make_peer("Rotator")
    rot_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    rot_p["fire_event"]("PLAYER_LOGIN")
    assert rot_p["ns"].Transport.channelName is None, "Channel join must be delayed past t=0!"
    rot_p["run_timers"](4.0)
    assert rot_p["ns"].Transport.channelName == "AucEzSync1"
    rot_p["fire_event"]("CHAT_MSG_CHANNEL_NOTICE_USER", "PASSWORD_CHANGED", "Griefer", "", "AucEzSync1")
    assert rot_p["ns"].Transport.IsMuted(rot_p["ns"].Transport, "Griefer") is True
    assert rot_p["ns"].Transport.channelName == "AucEzSync2"

    # #12: Channel reorder & Blizzard zone-channel (General) guard
    reord_p = make_peer("Reorder")
    reord_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    reord_p["fire_event"]("PLAYER_LOGIN")
    assert reord_p["ns"].Transport.channelName is None, "JoinChannel must wait for default zone channels!"
    reord_p["run_timers"](4.0)
    assert reord_p["ns"].Transport.channelName == "AucEzSync1"
    # User drags AucEzSync1 from slot 5 -> slot 6, General occupies slot 1
    reord_p["lua"].globals().GetChannelName = lambda nm: (6, "AucEzSync1", 0) if nm == "AucEzSync1" else (1, "General - Elwynn Forest", 1)
    reord_p["fire_event"]("CHANNEL_UI_UPDATE")
    assert reord_p["ns"].Transport.channelID == 6, f"Expected reordered slot 6, got {reord_p['ns'].Transport.channelID}"
    reord_p["state"]["sent_messages"].clear()
    reord_p["ns"].Transport.Enqueue(reord_p["ns"].Transport, "P4,eld2,8,abc,r77,x", reord_p["lua"].table())
    reord_p["state"]["clock"] += 5.0
    assert reord_p["ns"].Transport.FlushOne(reord_p["ns"].Transport) is True
    sent_ch = [m for m in reord_p["state"]["sent_messages"] if m[2] == "CHANNEL"]
    assert len(sent_ch) == 1 and sent_ch[0][3] == 6, f"Expected CHANNEL send to slot 6, got {sent_ch}"
    # If slot resolves to a Blizzard zone channel (instanceID > 0 / wrong name), refuse CHANNEL send
    reord_p["lua"].globals().GetChannelName = lambda _nm: (1, "General - Elwynn Forest", 1)
    reord_p["state"]["sent_messages"].clear()
    reord_p["ns"].Transport.Enqueue(reord_p["ns"].Transport, "P4,eld2,8,abc,r78,x", reord_p["lua"].table())
    reord_p["state"]["clock"] += 5.0
    reord_p["ns"].Transport.FlushOne(reord_p["ns"].Transport)
    bad_ch = [m for m in reord_p["state"]["sent_messages"] if m[2] == "CHANNEL"]
    assert len(bad_ch) == 0, f"MUST NOT send addon packets to General/zone channel! got {bad_ch}"

    # #11: OWN_GRACE_SECONDS protects fresh own scan from peer record within 4 minutes
    own_ts = rot_p["state"]["now"]
    rot_p["ns"].Bridge.localMeta["321"] = rot_p["lua"].table(ts=own_ts, own=True, price=5000, qty=2)
    peer_newer = to_lua_records(rot_p["lua"], [{"id": 321, "price": 9000, "qty": 1, "min": (own_ts + 120) // 60, "keyKind": 0, "keyExtra": None}])
    assert rot_p["ns"].Bridge.ApplyPeerRecords(rot_p["ns"].Bridge, "Other", peer_newer) == 0

    # #13: 3 consecutive SendGameData fails for gid=101 drop 101's remaining packets & unblock gid=202
    dead_gids = {101}
    sent_to = []
    q_p = make_peer("BNetUnblock", bnet_friends=[{"name": "DeadPal", "gameID": 101}, {"name": "LivePal", "gameID": 202}])
    q_p["lua"].globals()._py_is_dead_gid = lambda gid: gid in dead_gids
    q_p["lua"].globals()._py_record_sent = lambda gid: sent_to.append(gid)
    q_p["lua"].execute("""
        C_BattleNet.SendGameData = function(gid, pfx, txt)
            if _py_is_dead_gid(gid) then return false end
            _py_record_sent(gid)
            return true
        end
    """)
    q_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    q_p["fire_event"]("PLAYER_LOGIN")
    q_p["ns"].Transport.ClearQueue(q_p["ns"].Transport)
    q_p["ns"].Transport.bnetPeers[101] = q_p["lua"].table(name="DeadPal", enc="8bit", lastSeen=q_p["state"]["now"])
    q_p["ns"].Transport.bnetPeers[202] = q_p["lua"].table(name="LivePal", enc="8bit", lastSeen=q_p["state"]["now"])
    q_p["ns"].Transport.EnqueueBNet(q_p["ns"].Transport, 101, "P4,eld2,8,abc,r1,x", False)
    q_p["ns"].Transport.EnqueueBNet(q_p["ns"].Transport, 101, "P4,eld2,8,abc,r2,x", False)
    q_p["ns"].Transport.EnqueueBNet(q_p["ns"].Transport, 202, "P4,eld2,8,abc,r3,x", False)
    for _ in range(3):
        q_p["state"]["clock"] += 5.0
        q_p["ns"].Transport.FlushBNetOne(q_p["ns"].Transport)
    # After 3rd failure, both gid=101 packets are dropped and gid=202 sends immediately!
    assert q_p["ns"].Transport.FlushBNetOne(q_p["ns"].Transport) is True
    assert sent_to == [202], f"Expected gid=202 unblocked after gid=101 dropped, got {sent_to}"
    assert q_p["ns"].Transport.QueueInfo(q_p["ns"].Transport).bnetQueued == 0

    # #14: Name-Realm on CHANNEL merges with Battle.net Name (1 peer, 0 duplicate channel P4)
    m_p = make_peer("Ez", surname="Bankin", bnet_friends=[{"name": "Robina Hoodie", "gameID": 202}])
    m_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    m_p["fire_event"]("PLAYER_LOGIN")
    m_p["run_timers"](4.0)
    m_p["ns"].Transport.ClearQueue(m_p["ns"].Transport)
    m_p["ns"].Transport.bnetPeers[202] = m_p["lua"].table(name="Robina Hoodie", enc="ascii", lastSeen=m_p["state"]["now"])
    tag_mp = m_p["ns"].MarketTag(m_p["ns"])
    m_p["deliver_bnet"](202, "AucEzSync", f"H1,{tag_mp},0.7.6,a,10,0,Robina Hoodie".encode("latin-1"))
    m_p["deliver_bytes"]("Robina Hoodie-CAMWOWUS1Realm7PvP", "AucEzSync", f"H1,{tag_mp},0.7.6,a,10,0".encode("latin-1"), "CHANNEL", 5)
    online_mp = m_p["ns"].Transport.GetOnlinePeers(m_p["ns"].Transport)
    assert len(online_mp) == 1, f"Expected 1 merged peer for Name + Name-Realm, got {len(online_mp)}"
    assert online_mp[1].bnetID == 202
    m_p["state"]["sent_messages"].clear()
    m_p["state"]["clock"] += 10.0
    m_p["ns"].Transport.BroadcastScan(m_p["ns"].Transport, to_lua_records(m_p["lua"], make_records(5, seed=11, base_min=m_p["state"]["now"] // 60)), False)
    m_p["ns"].Transport.FlushAll(m_p["ns"].Transport)
    m_p["ns"].Transport.FlushBNetAll(m_p["ns"].Transport)
    dup_ch = [msg for msg in m_p["state"]["sent_messages"] if msg[2] == "CHANNEL" and msg[1].startswith(b"P4,")]
    assert len(dup_ch) == 0, f"Expected 0 duplicate CHANNEL P4 after Name-Realm merge, got {len(dup_ch)}"

    # #15: Stale 10-hour-old same-day scan is NOT re-stamped as now by CollectSnapshot(0, ...)
    st_p = make_peer("StaleCheck")
    st_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    st_p["fire_event"]("PLAYER_LOGIN")
    st_now = st_p["state"]["now"]
    st_p["lua"].globals().Auctionator.Constants.SCAN_DAY_0 = st_now - 43200  # 12h ago -> same dayKey "0"
    st_p["ns"].Metrics(st_p["ns"]).lastLocalScanAt = st_now - 36000  # 10h ago (> 6h MAX_AGE_SECONDS)
    st_p["auc_db"]["55501"] = st_p["lua"].table(m=9000, h=st_p["lua"].table(**{"0": 9000}), l=st_p["lua"].table(), a=st_p["lua"].table(**{"0": 1}))
    stale_snap = st_p["ns"].Bridge.CollectSnapshot(st_p["ns"].Bridge, 0, None, st_p["lua"].table(todayOnly=True))
    assert len(stale_snap) == 0, f"10h-old same-day scan should NOT be re-stamped as fresh! got {len(stale_snap)}"

    # #16: Switching Auto -> Guild clears bnetQueue and stops sending BNet packets
    sw_p = make_peer("ModeSwitch", bnet_friends=[{"name": "Pal", "gameID": 202}])
    sw_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    sw_p["fire_event"]("PLAYER_LOGIN")
    sw_p["ns"].Transport.ClearQueue(sw_p["ns"].Transport)
    sw_p["ns"].Transport.EnqueueBNet(sw_p["ns"].Transport, 202, "P4,eld2,8,abc,r1,x", False)
    assert sw_p["ns"].Transport.QueueInfo(sw_p["ns"].Transport).bnetQueued == 1
    sw_p["ns"].db.settings.mode = "guild"
    sw_p["ns"].Fire(sw_p["ns"], "SETTINGS_CHANGED")
    assert sw_p["ns"].Transport.QueueInfo(sw_p["ns"].Transport).bnetQueued == 0, "Switching to Guild must clear bnetQueue!"
    assert sw_p["ns"].Transport.FlushBNetOne(sw_p["ns"].Transport) is False

    # #17: Slow-login zone-channel wait & auto-rescue from /1
    slow_p = make_peer("SlowLogin")
    slow_slots = {}

    def slow_get_chan(arg):
        if isinstance(arg, int):
            entry = slow_slots.get(arg)
            return (arg, entry[0], entry[1]) if entry else (0, "", 0)
        for s_idx, (cname, inst_id) in slow_slots.items():
            if cname == arg:
                return (s_idx, cname, inst_id)
        return (0, "", 0)

    slow_p["lua"].globals().GetChannelName = slow_get_chan
    slow_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    slow_p["fire_event"]("PLAYER_LOGIN")
    slow_p["fire_event"]("PLAYER_ENTERING_WORLD")
    slow_p["run_timers"](4.0)
    assert slow_p["ns"].Transport.channelName is None, "Must wait for General/Trade on slow login!"
    slow_slots[1] = ("General", 1)
    slow_slots[2] = ("Trade", 2)
    slow_p["run_timers"](3.0)
    assert slow_p["ns"].Transport.channelName == "AucEzSync1", "Should join once zone channels appear!"

    # Test B: Rescue AucEzSync1 from slot 1 below General (2) and Trade (3)
    res_p = make_peer("RescueSlot1")
    res_slots = {1: ("AucEzSync1", 0), 2: ("General", 1), 3: ("Trade", 2)}

    def res_get_chan(arg):
        if isinstance(arg, int):
            entry = res_slots.get(arg)
            return (arg, entry[0], entry[1]) if entry else (0, "", 0)
        for s_idx, (cname, inst_id) in res_slots.items():
            if cname == arg:
                return (s_idx, cname, inst_id)
        return (0, "", 0)

    def res_swap(a, b):
        res_slots[a], res_slots[b] = res_slots.get(b), res_slots.get(a)

    res_p["lua"].globals().GetChannelName = res_get_chan
    res_p["lua"].globals().C_ChatInfo.SwapChatChannelsByChannelIndex = res_swap
    res_p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    res_p["fire_event"]("PLAYER_LOGIN")
    res_p["ns"].Transport.channelName = "AucEzSync1"
    res_p["fire_event"]("CHANNEL_UI_UPDATE")
    assert res_slots[1][0] == "General" and res_slots[2][0] == "Trade" and res_slots[3][0] == "AucEzSync1", f"Bad rescued order: {res_slots}"
    assert res_p["ns"].Transport.channelID == 3, f"Expected channelID=3 after rescue, got {res_p['ns'].Transport.channelID}"

    print("  OK: All audit fixes (#1–#17) verified!")


def test_12_auto_two_way_sync():
    print("[Test 12] Zero-click two-way auto-sync (post-reload DB, digest convergence, reverse login, merge, dedup)...")

    def make_bnet_pair():
        peers_by_gid = {}
        online_gids = set()

        def bnet_bus(sender_name, target_gid, prefix, raw_bytes):
            if target_gid not in online_gids:
                return
            dst = peers_by_gid.get(target_gid)
            if dst is not None:
                dst["deliver_bnet"](101 if sender_name == "Ez" else 202, prefix, raw_bytes)

        ez = make_peer("Ez", surname="Bankin", bnet_bus=bnet_bus, bnet_friends=[{"name": "Robina Hoodie", "gameID": 202}])
        rob = make_peer("Robina Hoodie", bnet_bus=bnet_bus, bnet_friends=[{"name": "Ez Bankin", "gameID": 101}])
        peers_by_gid[101] = ez
        peers_by_gid[202] = rob
        ez["_gid"] = 101
        rob["_gid"] = 202
        return ez, rob, online_gids

    def login_peer(p, online_gids):
        online_gids.add(p["_gid"])
        p["fire_event"]("PLAYER_LOGIN")

    def pump(a, b, steps=8, dt=1.0):
        for _ in range(steps):
            a["run_timers"](dt)
            b["run_timers"](dt)
            a["ns"].Transport.FlushBNetAll(a["ns"].Transport)
            b["ns"].Transport.FlushBNetAll(b["ns"].Transport)
            a["ns"].Transport.FlushAll(a["ns"].Transport)
            b["ns"].Transport.FlushAll(b["ns"].Transport)

    # 1) After /reload (localMeta empty, only Auctionator.Database.db + lastLocalScanAt)
    ez, rob, og = make_bnet_pair()
    now_ts = ez["state"]["now"]
    ez["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    ez["ns"].Metrics(ez["ns"]).lastLocalScanAt = now_ts - 1800
    for i in range(80):
        ez["auc_db"][str(2000 + i)] = ez["lua"].table(
            m=5000 + i * 25, h=ez["lua"].table(**{"1": 5000 + i * 25}), l=ez["lua"].table(), a=ez["lua"].table(**{"1": 2})
        )
    login_peer(ez, og)
    pump(ez, rob, steps=6, dt=1.0)
    rob["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    login_peer(rob, og)
    pump(ez, rob, steps=8, dt=1.0)
    assert rob["ns"].Bridge.appliedTotal == 80, f"Post-reload S1 expected 80 items, got {rob['ns'].Bridge.appliedTotal}"

    # 2) Zero-byte convergence across /reload (localMeta cleared on both)
    ez["ns"].Bridge.localMeta = ez["lua"].table()
    rob["ns"].Bridge.localMeta = rob["lua"].table()
    ez["ns"].Transport.InvalidateDigest(ez["ns"].Transport)
    rob["ns"].Transport.InvalidateDigest(rob["ns"].Transport)
    max_age = 6 * 3600
    s_ez = ez["ns"].Bridge.CollectSnapshot(ez["ns"].Bridge, now_ts - max_age, max_age, ez["lua"].table(todayOnly=True, includeDB=True))
    s_rob = rob["ns"].Bridge.CollectSnapshot(rob["ns"].Bridge, now_ts - max_age, max_age, rob["lua"].table(todayOnly=True, includeDB=True))
    d_ez = ez["ns"].Transport.BuildDigest(s_ez)
    d_rob = rob["ns"].Transport.BuildDigest(s_rob)
    assert d_ez == d_rob, f"Digests did not converge across /reload: {d_ez[:12]} vs {d_rob[:12]}"
    ez["state"]["sent_messages"].clear()
    rob["state"]["sent_messages"].clear()
    ez["state"]["clock"] += 70.0
    rob["state"]["clock"] += 70.0
    rob["ns"].Transport.RequestSync(rob["ns"].Transport)
    pump(ez, rob, steps=4, dt=1.0)
    p4_after = [m for m in ez["state"]["sent_messages"] if m[1].startswith(b"P4,")]
    assert len(p4_after) == 0, f"Expected 0 P4 packets after convergence, got {len(p4_after)}"

    # 3) Reverse login order: Rob logs in first with 0 items; Ez logs in later with 60 items in auc_db
    ez2, rob2, og2 = make_bnet_pair()
    rob2["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    login_peer(rob2, og2)
    pump(ez2, rob2, steps=6, dt=1.0)
    ez2["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    ez2["ns"].Metrics(ez2["ns"]).lastLocalScanAt = ez2["state"]["now"] - 900
    for i in range(60):
        ez2["auc_db"][str(3000 + i)] = ez2["lua"].table(
            m=8000 + i * 30, h=ez2["lua"].table(**{"1": 8000 + i * 30}), l=ez2["lua"].table(), a=ez2["lua"].table(**{"1": 1})
        )
    login_peer(ez2, og2)
    pump(ez2, rob2, steps=10, dt=1.0)
    assert rob2["ns"].Bridge.appliedTotal == 60, f"Reverse login auto-pull expected 60 items, got {rob2['ns'].Bridge.appliedTotal}"

    # 4) Two-way merge: Ez has 1001..1040, Rob has 1041..1080
    ez3, rob3, og3 = make_bnet_pair()
    ez3["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    rob3["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    ez3["ns"].Metrics(ez3["ns"]).lastLocalScanAt = ez3["state"]["now"] - 300
    rob3["ns"].Metrics(rob3["ns"]).lastLocalScanAt = rob3["state"]["now"] - 300
    for i in range(40):
        ez3["auc_db"][str(1001 + i)] = ez3["lua"].table(
            m=4000 + i * 10, h=ez3["lua"].table(**{"1": 4000 + i * 10}), l=ez3["lua"].table(), a=ez3["lua"].table(**{"1": 1})
        )
        rob3["auc_db"][str(1041 + i)] = rob3["lua"].table(
            m=6000 + i * 10, h=rob3["lua"].table(**{"1": 6000 + i * 10}), l=rob3["lua"].table(), a=rob3["lua"].table(**{"1": 1})
        )
    login_peer(ez3, og3)
    login_peer(rob3, og3)
    pump(ez3, rob3, steps=10, dt=1.0)
    for item_id in range(1001, 1081):
        assert ez3["auc_db"][str(item_id)] is not None, f"Ez missing item {item_id} after 2-way merge"
        assert rob3["auc_db"][str(item_id)] is not None, f"Rob missing item {item_id} after 2-way merge"
    assert ez3["ns"].Bridge.appliedTotal >= 40 and rob3["ns"].Bridge.appliedTotal >= 40
    ez3_p4 = [m for m in ez3["state"]["sent_messages"] if m[1].startswith(b"P4,")]
    rob3_p4 = [m for m in rob3["state"]["sent_messages"] if m[1].startswith(b"P4,")]
    assert len(ez3_p4) == 1 and len(rob3_p4) == 1, f"Expected 1 P4 each, got ez={len(ez3_p4)} rob={len(rob3_p4)}"

    # 5) Anti-ping-pong dedup (S1_REPEAT_TTL): same (reqDigest, myDigest) within 10 min sends 0 P4
    ez4, rob4, og4 = make_bnet_pair()
    ez4["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    rob4["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    ez4["ns"].Metrics(ez4["ns"]).lastLocalScanAt = ez4["state"]["now"] - 300
    for i in range(25):
        ez4["auc_db"][str(5000 + i)] = ez4["lua"].table(
            m=2000 + i * 15, h=ez4["lua"].table(**{"1": 2000 + i * 15}), l=ez4["lua"].table(), a=ez4["lua"].table(**{"1": 1})
        )
    login_peer(ez4, og4)
    login_peer(rob4, og4)
    pump(ez4, rob4, steps=10, dt=1.0)
    # Manually inject identical stale S1 from rob4 (simulating no-op retry within 10 min)
    rob4["ns"].Bridge.localMeta = rob4["lua"].table()
    rob4["ns"].Transport.InvalidateDigest(rob4["ns"].Transport)
    ez4["state"]["sent_messages"].clear()
    stale_digest = "01" * 32
    since_b36 = ez4["ns"].Codec.B36((ez4["state"]["now"] - 3600) // 60)
    ez4["deliver_bnet"](202, "AucEzSync", f"S1,{ez4['ns'].MarketTag(ez4['ns'])},zz1,{since_b36},{stale_digest}".encode("latin-1"))
    ez4["ns"].Transport.FlushBNetAll(ez4["ns"].Transport)
    first_cnt = len([m for m in ez4["state"]["sent_messages"] if m[1].startswith(b"P4,")])
    assert first_cnt == 1, f"Expected first synthetic S1 to send 1 P4, got {first_cnt}"
    ez4["state"]["sent_messages"].clear()
    ez4["deliver_bnet"](202, "AucEzSync", f"S1,{ez4['ns'].MarketTag(ez4['ns'])},zz2,{since_b36},{stale_digest}".encode("latin-1"))
    ez4["ns"].Transport.FlushBNetAll(ez4["ns"].Transport)
    second_cnt = len([m for m in ez4["state"]["sent_messages"] if m[1].startswith(b"P4,")])
    assert second_cnt == 0, f"S1_REPEAT_TTL dedup failed: sent {second_cnt} P4 on repeat digest"

    print("  OK: Zero-click post-reload sync, quantized digest convergence, reverse login, 2-way merge & dedup verified!")


def test_13_zero_stutter_async_61k():
    print("[Test 13] Zero-stutter frame-budgeted async sync & UI data timestamps (61.4k items)...")
    import gc
    import time as _time
    p = make_peer("Async61k", bnet_friends=[{"name": "Sacerdote Paccalode", "gameID": 202}])
    lua = p["lua"]
    lua.globals()._py_prof_now = lambda: _time.perf_counter() * 1000.0
    lua.execute("function debugprofilestop() return _py_prof_now() end")
    p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p["fire_event"]("PLAYER_LOGIN")
    ns = p["ns"]
    ns.USE_ASYNC = True
    ns.Metrics(ns).lastLocalScanAt = p["state"]["now"] - 600
    ns.Transport.bnetPeers[202] = lua.table(name="Sacerdote Paccalode", enc="8bit", lastSeen=p["state"]["now"])

    lua.execute("""
        function _seed61k_t13()
            local db = Auctionator.Database.db
            for id = 1000, 15999 do
                db[tostring(id)] = { m = (id * 37) % 500000 + 100, h = { ["1"] = 1000 }, l = {}, a = { ["1"] = 2 } }
            end
            for id = 20000, 23314 do
                for suf = 1, 14 do
                    db["gr:" .. id .. ":" .. suf] = { m = ((id + suf) * 53) % 800000 + 500, h = { ["1"] = 1000 }, l = {}, a = { ["1"] = 1 } }
                end
            end
        end
    """)
    lua.globals()._seed61k_t13()

    def drain_async(max_frames=1200):
        max_ms = 0.0
        frames = 0
        was_enabled = gc.isenabled()
        gc.disable()
        try:
            while frames < max_frames:
                t0 = _time.perf_counter() * 1000.0
                rem = ns.StepAsync(ns, 3.0)
                dt = (_time.perf_counter() * 1000.0) - t0
                if dt > max_ms:
                    max_ms = dt
                frames += 1
                if rem == 0:
                    break
        finally:
            if was_enabled:
                gc.enable()
        return frames, max_ms

    # 1) Cold RequestSync (61.4k digest build, unsorted)
    t0 = _time.perf_counter() * 1000.0
    ns.Transport.RequestSync(ns.Transport)
    call_ms = (_time.perf_counter() * 1000.0) - t0
    f_dig, max_dig = drain_async()
    # 2) Cached 5-min drift check (must hit persistent digestCache in < 1 ms!)
    t1 = _time.perf_counter() * 1000.0
    ns.Transport.RequestSync(ns.Transport)
    cached_ms = (_time.perf_counter() * 1000.0) - t1
    assert cached_ms < 2.0, f"Cached RequestSync took {cached_ms:.2f} ms!"

    # 3) PushLocalSnapshot (61.4k CollectSnapshot + SortAsync + zero-copy PackBitstreamP4)
    p["state"]["sent_messages"].clear()
    pn, pp = ns.Transport.PushLocalSnapshot(ns.Transport)
    assert pn is None and pp is None, f"Async PushLocalSnapshot should return (nil, nil), got ({pn}, {pp})"
    f_push, max_push = drain_async()
    assert len(ns.Transport.recentSyncs) >= 1, "recentSyncs should record outbound share!"

    # 4) Inbound multi-packet Battle.net burst (6,000 items -> >= 3 P4 packets, FIFO async, no drops!)
    rx_raw = make_records(6000, seed=99, base_min=p["state"]["now"] // 60)
    for r in rx_raw:
        r["min"] = p["state"]["now"] // 60
    rx_recs = to_lua_records(lua, rx_raw)
    pkts, _ = ns.Codec.PackBitstreamP4(rx_recs, ns.MarketTag(ns), "r99", "8bit", 3980)
    assert len(pkts) >= 3, f"Expected >= 3 BNet P4 packets for 6,000 items, got {len(pkts)}"
    ns.Bridge.appliedTotal = 0
    for i in range(1, len(pkts) + 1):
        p["deliver_bnet"](202, "AucEzSync", pkts[i].encode("latin-1"))
    f_rx, max_rx = drain_async()
    assert ns.Bridge.appliedTotal == 6000, f"Multi-packet async burst dropped items! applied={ns.Bridge.appliedTotal}/6000"
    peer_info = ns.Transport.peers["Sacerdote Paccalode"]
    assert peer_info is not None and peer_info.via == "bnet"
    assert peer_info.lastDataAt is not None and peer_info.lastDataAt > 0, "Expected peer.lastDataAt set after inbound burst!"
    has_in_sync = any(ns.Transport.recentSyncs[i].dir == "in" for i in range(1, len(ns.Transport.recentSyncs) + 1))
    assert has_in_sync, "Expected inbound entry in recentSyncs!"

    # 5) Async ProcessScan + delayed SetPrice tick dedup (must NOT double-broadcast via QueueSingle!)
    p["state"]["sent_messages"].clear()
    ns.Transport.stats.itemsSent = 0
    scan_idx = lua.table()
    for r in make_records(500, seed=505, base_min=p["state"]["now"] // 60):
        dk = ns.Codec.FormatDBKey(r["id"] + 40000, 0, None)
        scan_idx[dk] = lua.table_from([lua.table(price=r["price"], available=r["qty"])])
    p["fire_event"]("AUCTION_HOUSE_SHOW")
    adb = lua.globals().Auctionator.Database
    adb.ProcessScan(adb, scan_idx)
    p["run_timers"](0.5)  # Auctionator SetPrice ticks fire while async "scan" job is still queued
    drain_async()
    p["run_timers"](3.0)  # Flush any QueueSingle timer if one leaked
    drain_async()
    assert ns.Transport.stats.itemsSent == 500, f"Async ProcessScan double-broadcasted! itemsSent={ns.Transport.stats.itemsSent}"

    # Verify persistent LastSyncAt() and /ezsync status output
    assert ns.LastSyncAt(ns) is not None, "LastSyncAt() should return timestamp after sync!"
    p["state"]["printed"].clear()
    lua.globals().SlashCmdList.AUCTIONATOREZSYNC("status")
    status_out = "\n".join(str(x) for x in p["state"]["printed"])
    assert "lastSync=" in status_out and "lastSync=never" not in status_out, f"Missing lastSync timestamp in status: {status_out}"

    # Smoke-render all 3 renamed tabs (Sync Globe / Live Activity / Price Stats)
    ns.UI.Show(ns.UI)
    ns.UI.SelectTab(ns.UI, "live")
    ns.UI.SelectTab(ns.UI, "kpi")
    ns.UI.Refresh(ns.UI)
    ns.UI.SelectTab(ns.UI, "map")

    print(f"  Async 61.4k digest : call={call_ms:.2f}ms, {f_dig} frames, max={max_dig:.2f}ms | cached={cached_ms:.3f}ms")
    print(f"  Async 61.4k push   : {f_push} frames, max={max_push:.2f}ms | recentSyncs={len(ns.Transport.recentSyncs)}")
    print(f"  Async BNet rx pkt  : {f_rx} frames, max={max_rx:.2f}ms")
    assert max_dig < 25.0 and max_push < 25.0 and max_rx < 25.0, (
        f"Frame spike too high! dig={max_dig:.1f}ms push={max_push:.1f}ms rx={max_rx:.1f}ms"
    )
    print("  OK: 61.4k async time-slicing, persistent digest cache, recentSyncs & clean UI verified!")


def test_14_preserve_real_ah_timestamps():
    print("[Test 14] Real AH scan timestamp preservation (relay, reload, single override, cross-midnight)...")
    t_now = 1766500000
    t_1000 = t_now - 14400  # 10:00 (4h ago)
    t_1200 = t_now - 7200   # 12:00 (2h ago)
    t_1330 = t_now - 1800   # 13:30 (30m ago)
    min_1000 = t_1000 // 60
    min_1200 = t_1200 // 60
    min_1330 = t_1330 // 60

    # 1) A scans 60 items at 10:00; B receives at 14:00, reloads, and relays to C -> MUST carry 10:00!
    b = make_peer("Bravo", now_ts=t_now)
    b["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    b["fire_event"]("PLAYER_LOGIN")
    b["run_timers"](4.0)
    recs_a = make_records(60, seed=1401, base_min=min_1000)
    for r in recs_a:
        r["min"] = min_1000
    assert b["ns"].Bridge.ApplyPeerRecords(b["ns"].Bridge, "Alpha", to_lua_records(b["lua"], recs_a)) == 60
    # Simulate /reload on B
    b["ns"].Bridge.localMeta = b["lua"].table()
    b["ns"].Transport.InvalidateDigest(b["ns"].Transport)
    snap_b = b["ns"].Bridge.CollectSnapshot(b["ns"].Bridge, 0, None, b["lua"].table(todayOnly=True))
    assert len(snap_b) == 60, f"Expected 60 items after B reload, got {len(snap_b)}"
    assert snap_b[1].min == min_1000, f"B reset timestamp on relay! got {snap_b[1].min}, want {min_1000}"

    # 2) C scanned locally at 12:00, reloads, receives B's 10:00 relay -> MUST NOT overwrite C's 12:00 prices!
    c = make_peer("Charlie", now_ts=t_now)
    c["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    c["fire_event"]("PLAYER_LOGIN")
    c["state"]["now"] = t_1200
    idx_c = c["lua"].table()
    for r in recs_a:
        idx_c[c["ns"].Codec.FormatDBKey(r["id"], r["keyKind"], r["keyExtra"])] = c["lua"].table_from([
            c["lua"].table(price=r["price"] + 1234, available=1)
        ])
    c["fire_event"]("AUCTION_HOUSE_SHOW")
    c_db = c["lua"].globals().Auctionator.Database
    c_db.ProcessScan(c_db, idx_c)
    c["run_timers"](1.0)
    c["state"]["now"] = t_now
    # Simulate /reload on C and relay Bravo's snapshot via Python list (separate Lua runtimes)
    c["ns"].Bridge.localMeta = c["lua"].table()
    relay_recs = [
        {
            "id": snap_b[i].id,
            "price": snap_b[i].price,
            "qty": snap_b[i].qty,
            "min": snap_b[i].min,
            "keyKind": snap_b[i].keyKind,
            "keyExtra": snap_b[i].keyExtra,
        }
        for i in range(1, len(snap_b) + 1)
    ]
    overwritten = c["ns"].Bridge.ApplyPeerRecords(c["ns"].Bridge, "Bravo", to_lua_records(c["lua"], relay_recs))
    assert overwritten == 0, f"Older 10:00 relay overwrote C's newer 12:00 local scan! overwritten={overwritten}"

    # 3) B receives 1 single item scanned at 13:30 on top of 10:00 bulk baseline, reloads -> keeps BOTH timestamps!
    single_id = recs_a[0]["id"]
    single_key = b["ns"].Codec.FormatDBKey(single_id, recs_a[0]["keyKind"], recs_a[0]["keyExtra"])
    single_rec = to_lua_records(b["lua"], [{
        "id": single_id,
        "price": recs_a[0]["price"] + 500,
        "qty": 1,
        "min": min_1330,
        "keyKind": recs_a[0]["keyKind"],
        "keyExtra": recs_a[0]["keyExtra"],
    }])
    assert b["ns"].Bridge.ApplyPeerRecords(b["ns"].Bridge, "Delta", single_rec) == 1
    # Simulate /reload + MARKET_READY hydration
    b["ns"].Bridge.localMeta = b["lua"].table()
    b["ns"].Fire(b["ns"], "MARKET_READY")
    snap_b2 = b["ns"].Bridge.CollectSnapshot(b["ns"].Bridge, 0, None, b["lua"].table(todayOnly=True))
    mins_by_key = {}
    for i in range(1, len(snap_b2) + 1):
        r = snap_b2[i]
        mins_by_key[b["ns"].Codec.FormatDBKey(r.id, r.keyKind, r.keyExtra)] = r.min
    assert mins_by_key[single_key] == min_1330, f"Single override lost on reload! got {mins_by_key[single_key]}, want {min_1330}"
    other_key = b["ns"].Codec.FormatDBKey(recs_a[1]["id"], recs_a[1]["keyKind"], recs_a[1]["keyExtra"])
    assert mins_by_key[other_key] == min_1000, f"Bulk baseline shifted! got {mins_by_key[other_key]}, want {min_1000}"

    # 4) Cross-midnight preservation: now is 00:10 on day 1, received item was scanned at 23:50 on day 0
    scan_day_0 = t_now - 86400 - 600  # day 1 started 10 min ago (t_now - 600)
    m_peer = make_peer("Midnight", now_ts=t_now)
    m_peer["lua"].globals().Auctionator.Constants.SCAN_DAY_0 = scan_day_0
    m_peer["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    m_peer["fire_event"]("PLAYER_LOGIN")
    yest_min = (t_now - 1200) // 60  # 20 min ago = 23:50 on day 0
    m_peer["auc_db"]["77002"] = m_peer["lua"].table(
        m=9999, h=m_peer["lua"].table(**{"1": 9999}), l=m_peer["lua"].table(), a=m_peer["lua"].table(**{"1": 1})
    )
    mid_recs = to_lua_records(m_peer["lua"], [
        {"id": 77001, "price": 4500, "qty": 3, "min": yest_min, "keyKind": 0, "keyExtra": None},
        {"id": 77002, "price": 1111, "qty": 1, "min": yest_min, "keyKind": 0, "keyExtra": None},
    ])
    mid_applied = m_peer["ns"].Bridge.ApplyPeerRecords(m_peer["ns"].Bridge, "NightOwl", mid_recs)
    assert mid_applied == 1, f"Expected only item 77001 applied (77002 has today's scan), got {mid_applied}"
    e1 = m_peer["auc_db"]["77001"]
    assert e1.h["0"] == 4500 and e1.h["1"] is None, "Cross-midnight item must stay on day 0, NOT reset to day 1!"
    assert m_peer["auc_db"]["77002"].m == 9999, "Day-0 item overwrote day-1 scan!"

    print("  OK: Real AH scan timestamps preserved across relay, reload, single override, and midnight!")


def test_15_tooltip_age_ah_badge_and_suffix_names():
    print("[Test 15] Tooltip exact Auction Age, AH window freshness badge, & Forever suffix names...")
    t_now = 1766520000
    p = make_peer("TipBadge", now_ts=t_now)
    lua = p["lua"]
    g = lua.globals()

    # Track tooltip AddDoubleLine calls & Auctionator Age toggle
    tt_lines = []
    age_enabled = {"v": True}
    g._py_tt_add = lambda left, right: tt_lines.append((str(left), str(right)))
    g._py_age_cfg = lambda: age_enabled["v"]
    g.AUCTIONATOR_L_AUCTION_AGE = "Auction Age"
    g.AUCTIONATOR_L_X_DAYS = "%s days"
    g.Auctionator.Constants.SCAN_DAY_0 = t_now - 86400 - 43200  # midday on day 1
    g.AuctionHouseFrame = g.CreateFrame("Frame", "AuctionHouseFrame", g.UIParent)
    g.Auctionator.Config = lua.table(Options=lua.table(AUCTION_AGE_TOOLTIPS="auction_age_tooltips"))
    g.Auctionator.Tooltip = lua.table()
    g.Auctionator.Utilities = lua.table(
        SuffixesToLabel=lua.table(**{"of the Whale": 6, "of Frozen Wrath": 42})
    )
    lua.execute("""
        GameTooltip.AddDoubleLine = function(_self, l, r) _py_tt_add(l, r) end
        Auctionator.Config.Get = function(_opt) return _py_age_cfg() end
        Auctionator.Tooltip.AddAuctionAgeTip = function(tt, age, _price, _unk)
            if not Auctionator.Config.Get(Auctionator.Config.Options.AUCTION_AGE_TOOLTIPS) then return end
            if age ~= nil then
                tt:AddDoubleLine(AUCTIONATOR_L_AUCTION_AGE, string.format(AUCTIONATOR_L_X_DAYS, tostring(age)))
            end
        end
        Auctionator.Tooltip.ShowTipWithPricingDBKey = function(tt, dbKeys, _link, _cnt)
            local age = (dbKeys[1] == "old") and 2 or 0
            Auctionator.Tooltip.AddAuctionAgeTip(tt, age, 5000, false)
        end
    """)

    p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p["fire_event"]("PLAYER_LOGIN")
    ns = p["ns"]
    ns.Bridge.AttachTooltipHook(ns.Bridge)

    # Seed bulk baseline 18m ago and a single-item override 3m ago
    m = ns.Metrics(ns)
    m.dbBaselineTs = t_now - (18 * 60)
    m.dbBaselineOwn = True
    m.scanOverrides["gr:14170:42"] = (t_now - (3 * 60)) // 60

    # 1a) Bulk item scanned today -> exact "18m ago"
    tt_lines.clear()
    g.Auctionator.Tooltip.ShowTipWithPricingDBKey(g.GameTooltip, lua.table_from(["12345"]), "item:12345", 1)
    assert len(tt_lines) == 1 and "18m ago" in tt_lines[0][1], f"Expected 18m ago tooltip, got {tt_lines}"

    # 1b) Single-item override -> exact "3m ago"
    tt_lines.clear()
    g.Auctionator.Tooltip.ShowTipWithPricingDBKey(g.GameTooltip, lua.table_from(["gr:14170:42"]), "item:14170", 1)
    assert len(tt_lines) == 1 and "3m ago" in tt_lines[0][1], f"Expected 3m ago override tooltip, got {tt_lines}"

    # 1c) Older item (2 days) -> falls back to Auctionator's "2 days"
    tt_lines.clear()
    g.Auctionator.Tooltip.ShowTipWithPricingDBKey(g.GameTooltip, lua.table_from(["old"]), "item:999", 1)
    assert len(tt_lines) == 1 and "2 days" in tt_lines[0][1], f"Expected 2 days fallback, got {tt_lines}"

    # 1d) Respects Auctionator's AUCTION_AGE_TOOLTIPS toggle
    age_enabled["v"] = False
    tt_lines.clear()
    g.Auctionator.Tooltip.ShowTipWithPricingDBKey(g.GameTooltip, lua.table_from(["12345"]), "item:12345", 1)
    assert len(tt_lines) == 0, f"Expected no tooltip line when toggle off, got {tt_lines}"

    # 2) AH window freshness badge tracks dbBaselineTs (NOT single-item lastSyncAt) + sits above NineSlice/CloseButton
    g.AuctionHouseFrame.NineSlice = g.CreateFrame("Frame", None, g.AuctionHouseFrame)
    g.AuctionHouseFrame.NineSlice.SetFrameLevel(g.AuctionHouseFrame.NineSlice, 500)
    g.AuctionHouseFrame.CloseButton = g.CreateFrame("Button", None, g.AuctionHouseFrame)
    g.AuctionHouseFrame.CloseButton.SetFrameLevel(g.AuctionHouseFrame.CloseButton, 510)

    # 2a) External login importer calling ProcessScan OUTSIDE the Auction House MUST be ignored
    ext_idx = lua.table()
    for r in make_records(500, seed=901, base_min=t_now // 60):
        ext_idx[str(r["id"])] = lua.table_from([lua.table(price=r["price"], available=1)])
    m.lastLocalScanAt = 0
    m.localFullScans = 0
    m.dbBaselineTs = 0
    p["state"]["sent_messages"].clear()
    ns.Transport.stats.itemsSent = 0
    g.AuctionHouseFrame.Hide(g.AuctionHouseFrame)
    g.Auctionator.Database.ProcessScan(g.Auctionator.Database, ext_idx)
    p["run_timers"](1.0)
    assert ns.Transport.stats.itemsSent == 0, f"External login ProcessScan leaked! itemsSent={ns.Transport.stats.itemsSent}"
    assert m.lastLocalScanAt == 0 and m.localFullScans == 0, "External login ProcessScan stamped lastLocalScanAt!"

    # 2b) EventBus: 40-item Shopping search inside AH does NOT advance Full DB Scan; ScanStart->ProcessScan->ScanComplete DOES
    g.Auctionator.FullScan = lua.table(Events=lua.table(
        ScanStart="replicate_scan_start",
        ScanComplete="replicate_scan_complete",
        ScanFailed="replicate_scan_failed",
    ))
    g.Auctionator.IncrementalScan = lua.table(Events=lua.table(
        ScanStart="full_incremental_scan_start",
        ScanComplete="full_incremental_scan_complete",
        ScanFailed="full_incremental_scan_failed",
    ))
    eb_listeners = {}
    def _eb_reg(_self, listener, evs):
        for i in range(1, len(evs) + 1):
            eb_listeners.setdefault(evs[i], []).append(listener)
    def _eb_fire(ev_name):
        for lst in eb_listeners.get(ev_name, []):
            lst.ReceiveEvent(lst, ev_name)
    g._py_eb_reg = _eb_reg
    lua.execute("""
        Auctionator.EventBus = {
            Register = function(self, listener, evs) _py_eb_reg(self, listener, evs) end
        }
    """)
    ns.Bridge.eventBusHooked = False
    ns.Bridge.AttachEventBusHook(ns.Bridge)
    assert ns.Bridge.eventBusHooked is True

    m.dbBaselineTs = t_now - 7200  # exactly 2h ago
    m.dbBaselineOwn = True
    m.lastLocalScanAt = t_now - 7200
    m.localFullScans = 1
    g.AuctionHouseFrame.Show(g.AuctionHouseFrame)
    p["fire_event"]("AUCTION_HOUSE_SHOW")

    shop_idx = lua.table()
    for r in make_records(40, seed=902, base_min=t_now // 60):
        shop_idx[str(r["id"] + 80000)] = lua.table_from([lua.table(price=r["price"], available=1)])
    g.Auctionator.Database.ProcessScan(g.Auctionator.Database, shop_idx)
    p["run_timers"](1.0)
    assert m.localFullScans == 1 and m.dbBaselineTs == (t_now - 7200), (
        f"Shopping search falsely bumped Full Scan! scans={m.localFullScans} base={m.dbBaselineTs}"
    )

    _eb_fire("replicate_scan_start")
    g.Auctionator.Database.ProcessScan(g.Auctionator.Database, shop_idx)
    _eb_fire("replicate_scan_complete")
    p["run_timers"](1.0)
    assert m.localFullScans == 2 and m.lastLocalScanAt == t_now and m.dbBaselineTs == t_now, (
        f"Real Full Scan via EventBus did not update baseline! scans={m.localFullScans} last={m.lastLocalScanAt}"
    )

    # 2c) SavedState self-healing: poisoned 5m-ago login timestamp heals back to real 13h scan
    g.Auctionator.SavedState = lua.table(TimeOfLastReplicateScan=t_now - (13 * 3600))
    m.lastLocalScanAt = t_now - 300
    m.dbBaselineTs = t_now - 300
    m.dbBaselineOwn = True
    healed_ts, healed_own, _healed_items = ns.FullScanBaselineAt(ns)
    assert healed_ts == t_now - (13 * 3600) and healed_own is True, (
        f"SavedState self-heal failed! got ts={healed_ts}, own={healed_own}"
    )
    ns.UI.UpdateAHBadge(ns.UI)
    assert ns.UI.ahBadge._text.GetText(ns.UI.ahBadge._text) == "EzSync DB: 13h ago", (
        f"Expected healed badge 'EzSync DB: 13h ago', got '{ns.UI.ahBadge._text.GetText(ns.UI.ahBadge._text)}'"
    )

    # 2d) Badge frame level strictly above NineSlice (500) and CloseButton (510)
    badge = ns.UI.ahBadge
    assert badge is not None, "AH freshness badge did not attach on AUCTION_HOUSE_SHOW!"
    assert badge.GetFrameLevel(badge) > 510, f"Badge frame level {badge.GetFrameLevel(badge)} must be > 510!"

    # Also verify exact 2h badge label when baseline is 2h ago and single-item sync happened 10s ago
    g.Auctionator.SavedState = None
    m.dbBaselineTs = t_now - 7200  # exactly 2h ago
    m.lastLocalScanAt = 0
    m.lastSyncAt = t_now - 10  # recent 1-item sync must NOT fool the DB freshness badge!
    ns.UI.UpdateAHBadge(ns.UI)
    b_txt = badge._text.GetText(badge._text)
    assert "EzSync DB: 2h ago" == b_txt, f"Expected 'EzSync DB: 2h ago', got '{b_txt}'"

    # Click badge toggles EzSync window
    on_click = badge.GetScript(badge, "OnClick")
    assert on_click is not None
    on_click(badge)
    assert ns.UI.frame.IsShown(ns.UI.frame) is True, "Clicking AH badge should open EzSync window!"

    # Neutral AH pauses badge
    ns.atNeutralAH = True
    ns.Fire(ns, "HOUSE_CHANGED", True)
    assert "Paused (Neutral AH)" in badge._text.GetText(badge._text)
    ns.atNeutralAH = False
    ns.Fire(ns, "HOUSE_CHANGED", False)

    # 3) Price Stats renders localized Forever suffix names instead of [gr:XX]
    ns.Bridge.recentPrices = lua.table_from([
        lua.table(id=14170, keyKind=1, keyExtra=6, price=12000, qty=1, sender="Pal", ts=t_now - 60),
        lua.table(id=14170, keyKind=1, keyExtra=42, price=450000, qty=1, sender="Pal", ts=t_now - 60),
    ])
    ns.UI.SelectTab(ns.UI, "kpi")
    ns.UI.Refresh(ns.UI)
    r1_txt = ns.UI.priceRows[1]._item.GetText(ns.UI.priceRows[1]._item)
    r2_txt = ns.UI.priceRows[2]._item.GetText(ns.UI.priceRows[2]._item)
    assert "of the Whale" in r1_txt and "[gr:6]" not in r1_txt, f"Bad suffix row 1: {r1_txt}"
    assert "of Frozen Wrath" in r2_txt and "[gr:42]" not in r2_txt, f"Bad suffix row 2: {r2_txt}"

    print("  OK: Tooltip exact age, AH freshness badge, and Forever suffix names verified!")


def test_16_audit_v082_sync_hardening():
    print("[Test 16] Audit v0.8.2 fixes (#1-#13 + >500 non-full ProcessScan guard)...")
    t_now = 1766530000

    # #1: knownTs == 0 with today's auc_db entries -> CollectSnapshot returns 0 (never invents now-30m)
    p1 = make_peer("NoFakeTs", now_ts=t_now)
    p1["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p1["fire_event"]("PLAYER_LOGIN")
    p1["auc_db"]["12345"] = p1["lua"].table(
        m=5000, h=p1["lua"].table(**{"1": 5000}), l=p1["lua"].table(), a=p1["lua"].table(**{"1": 1})
    )
    snap1 = p1["ns"].Bridge.CollectSnapshot(p1["ns"].Bridge, 0, None, p1["lua"].table(todayOnly=True, includeDB=True))
    assert len(snap1) == 0, f"Audit #1 failed: invented fake ts for unknown DB! got {len(snap1)}"

    # #2: 600-item peer batch does NOT overwrite 13h baseline; 2,500-item full peer burst commits after 8s debounce
    p2 = make_peer("BurstBase", now_ts=t_now)
    p2["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p2["fire_event"]("PLAYER_LOGIN")
    m2 = p2["ns"].Metrics(p2["ns"])
    m2.lastLocalScanAt = t_now - (13 * 3600)
    m2.dbBaselineTs = t_now - (13 * 3600)
    m2.dbBaselineOwn = True
    batch_600 = to_lua_records(p2["lua"], make_records(600, seed=1601, base_min=(t_now - 300) // 60))
    assert p2["ns"].Bridge.ApplyPeerRecords(p2["ns"].Bridge, "PartialPeer", batch_600) == 600
    p2["run_timers"](9.0)
    ts_after_partial, own_after_partial, _ = p2["ns"].FullScanBaselineAt(p2["ns"])
    assert ts_after_partial == t_now - (13 * 3600) and own_after_partial is True, (
        f"Audit #2a failed: 600-item partial shifted baseline to {ts_after_partial}"
    )
    batch_2500_raw = make_records(2500, seed=1602, base_min=(t_now - 300) // 60)
    want_min_ts = ((t_now - 300) // 60) * 60
    for r in batch_2500_raw:
        r["min"] = (t_now - 300) // 60
    batch_2500 = to_lua_records(p2["lua"], batch_2500_raw)
    applied_2500 = p2["ns"].Bridge.ApplyPeerRecords(p2["ns"].Bridge, "FullPeer", batch_2500)
    assert applied_2500 >= 2000
    # Before 8s settle: still old baseline so mid-burst packets are not dropped
    assert p2["ns"].FullScanBaselineAt(p2["ns"])[0] == t_now - (13 * 3600)
    p2["run_timers"](9.0)
    ts_after_full, own_after_full, _ = p2["ns"].FullScanBaselineAt(p2["ns"])
    assert ts_after_full == want_min_ts and own_after_full is False, (
        f"Audit #2b failed: full burst did not commit baseline! got ts={ts_after_full}, own={own_after_full}"
    )

    # #3: S1_REPEAT_TTL == 1800 suppresses identical S1 repeat 400s (>5 min) later
    p3 = make_peer("RepeatTTL", now_ts=t_now, bnet_friends=[{"name": "FriendA", "gameID": 202}])
    p3["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p3["fire_event"]("PLAYER_LOGIN")
    p3["ns"].Transport.bnetPeers[202] = p3["lua"].table(name="FriendA", enc="8bit", lastSeen=t_now)
    m3 = p3["ns"].Metrics(p3["ns"])
    m3.lastLocalScanAt = t_now - 300
    for i in range(25):
        p3["auc_db"][str(4000 + i)] = p3["lua"].table(
            m=1000 + i * 20, h=p3["lua"].table(**{"1": 1000 + i * 20}), l=p3["lua"].table(), a=p3["lua"].table(**{"1": 1})
        )
    stale_d = "01" * 32
    sb = p3["ns"].Codec.B36((t_now - 3600) // 60)
    tag3 = p3["ns"].MarketTag(p3["ns"])
    p3["deliver_bnet"](202, "AucEzSync", f"S1,{tag3},aa1,{sb},{stale_d}".encode("latin-1"))
    p3["ns"].Transport.FlushBNetAll(p3["ns"].Transport)
    assert len([m for m in p3["state"]["sent_messages"] if m[1].startswith(b"P4,")]) == 1
    p3["state"]["sent_messages"].clear()
    p3["state"]["now"] += 400
    p3["state"]["clock"] += 400.0
    p3["deliver_bnet"](202, "AucEzSync", f"S1,{tag3},aa2,{sb},{stale_d}".encode("latin-1"))
    p3["ns"].Transport.FlushBNetAll(p3["ns"].Transport)
    assert len([m for m in p3["state"]["sent_messages"] if m[1].startswith(b"P4,")]) == 0, "Audit #3 failed: resent after 400s!"

    # #4: Stranger's CHANNEL S1 replies ONLY on CHANNEL (0 BNet sends to online BNet friend)
    p4 = make_peer("ChanOnly", now_ts=t_now, bnet_friends=[{"name": "BestPal", "gameID": 202}])
    p4["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p4["fire_event"]("PLAYER_LOGIN")
    p4["run_timers"](4.0)
    p4["ns"].Transport.bnetPeers[202] = p4["lua"].table(name="BestPal", enc="8bit", lastSeen=t_now)
    m4 = p4["ns"].Metrics(p4["ns"])
    m4.lastLocalScanAt = t_now - 300
    for i in range(25):
        p4["auc_db"][str(6000 + i)] = p4["lua"].table(
            m=1500 + i * 10, h=p4["lua"].table(**{"1": 1500 + i * 10}), l=p4["lua"].table(), a=p4["lua"].table(**{"1": 1})
        )
    p4["state"]["sent_messages"].clear()
    tag4 = p4["ns"].MarketTag(p4["ns"])
    p4["deliver_bytes"]("Stranger", "AucEzSync", f"S1,{tag4},cs1,{sb},{stale_d}".encode("latin-1"), "CHANNEL", "AucEzSync1")
    p4["run_timers"](5.0)
    p4["ns"].Transport.FlushAll(p4["ns"].Transport)
    p4["ns"].Transport.FlushBNetAll(p4["ns"].Transport)
    bnet_p4 = [m for m in p4["state"]["sent_messages"] if m[2] == "BNET" and m[1].startswith(b"P4,")]
    chan_p4 = [m for m in p4["state"]["sent_messages"] if m[2] == "CHANNEL" and m[1].startswith(b"P4,")]
    assert len(bnet_p4) == 0 and len(chan_p4) >= 1, f"Audit #4 failed: bnet={len(bnet_p4)} chan={len(chan_p4)}"

    # #5: SavedState 900s tolerance, nil-aucScan clear, and no cross-realm bleed
    p5 = make_peer("Reconcile", now_ts=t_now)
    p5["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p5["fire_event"]("PLAYER_LOGIN")
    m5 = p5["ns"].Metrics(p5["ns"])
    p5["lua"].globals().Auctionator.SavedState = p5["lua"].table(TimeOfLastReplicateScan=t_now - 300)
    m5.lastLocalScanAt = t_now  # 5-min slow full scan (300s <= 900s) -> MUST keep!
    p5["ns"].ReconcileFullScanBaseline(p5["ns"])
    assert m5.lastLocalScanAt == t_now, "Audit #5a failed: wiped slow 5m full scan!"
    p5["lua"].globals().Auctionator.SavedState = p5["lua"].table()  # no real full scan on account
    m5.lastLocalScanAt = t_now - 100
    m5.dbBaselineTs = t_now - 100
    m5.dbBaselineOwn = True
    p5["ns"].ReconcileFullScanBaseline(p5["ns"])
    assert m5.lastLocalScanAt == 0 and m5.dbBaselineTs == 0, "Audit #5b failed: did not clear poisoned nil-SavedState!"
    p5["lua"].globals().Auctionator.SavedState = p5["lua"].table(TimeOfLastReplicateScan=t_now - 600)
    assert p5["ns"].FullScanBaselineAt(p5["ns"])[0] is None, "Audit #5c failed: leaked cross-realm aucScan!"

    # #6: Channel S1 arriving before BNet S1 (same rid) in async mode sends only 1 BNet burst
    p6 = make_peer("DupS1", now_ts=t_now, bnet_friends=[{"name": "BestPal", "gameID": 202}])
    p6["lua"].globals()._py_prof_now = lambda: 0.0
    p6["lua"].execute("function debugprofilestop() return _py_prof_now() end")
    p6["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p6["fire_event"]("PLAYER_LOGIN")
    p6["ns"].USE_ASYNC = True
    p6["ns"].Transport.bnetPeers[202] = p6["lua"].table(name="BestPal", enc="8bit", lastSeen=t_now)
    p6["ns"].Transport.peers["BestPal"] = p6["lua"].table(name="BestPal", bnetID=202, via="bnet", lastSeen=t_now, items=10)
    p6["ns"].Metrics(p6["ns"]).lastLocalScanAt = t_now - 300
    for i in range(25):
        p6["auc_db"][str(7000 + i)] = p6["lua"].table(
            m=2000 + i * 10, h=p6["lua"].table(**{"1": 2000 + i * 10}), l=p6["lua"].table(), a=p6["lua"].table(**{"1": 1})
        )
    p6["state"]["sent_messages"].clear()
    tag6 = p6["ns"].MarketTag(p6["ns"])
    s1_raw = f"S1,{tag6},dup1,{sb},{stale_d}".encode("latin-1")
    p6["deliver_bytes"]("BestPal", "AucEzSync", s1_raw, "CHANNEL", "AucEzSync1")
    p6["deliver_bnet"](202, "AucEzSync", s1_raw)
    while p6["ns"].StepAsync(p6["ns"], 10.0) > 0:
        pass
    p6["ns"].Transport.FlushBNetAll(p6["ns"].Transport)
    bnet_p4_6 = [m for m in p6["state"]["sent_messages"] if m[2] == "BNET" and m[1].startswith(b"P4,")]
    assert len(bnet_p4_6) == 1, f"Audit #6 failed: duplicate BNet burst sent ({len(bnet_p4_6)})!"

    # #7: PLAYER_INTERACTION_MANAGER_FRAME_SHOW(Auctioneer) in Booty Bay sets IsNeutralAH() == True
    p7 = make_peer("NeutralPIM", now_ts=t_now, npc_faction="Neutral", map_id=1434, zone_text="Booty Bay")
    p7["lua"].globals().Enum = p7["lua"].table(PlayerInteractionType=p7["lua"].table(Auctioneer=21))
    p7["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p7["fire_event"]("PLAYER_LOGIN")
    p7["fire_event"]("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)
    assert p7["ns"].IsNeutralAH(p7["ns"]) is True, "Audit #7 failed: Neutral AH not detected on PIM SHOW!"
    p7["fire_event"]("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 21)
    assert p7["ns"].IsNeutralAH(p7["ns"]) is False

    # #8: Bridge:Attach() retries on PLAYER_ENTERING_WORLD when Auctionator.Database was nil at PLAYER_LOGIN
    p8 = make_peer("LateAuc", now_ts=t_now)
    saved_db = p8["lua"].globals().Auctionator.Database
    p8["lua"].globals().Auctionator.Database = None
    p8["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p8["fire_event"]("PLAYER_LOGIN")
    assert p8["ns"].Bridge.hooked is False
    p8["lua"].globals().Auctionator.Database = saved_db
    p8["fire_event"]("PLAYER_ENTERING_WORLD")
    assert p8["ns"].Bridge.hooked is True, "Audit #8 failed: Bridge did not retry Attach on PLAYER_ENTERING_WORLD!"

    # #9: P4 splits fresh items (>10m newer) into their own packet so they keep fresh baseMin
    p9 = make_peer("P4Split", now_ts=t_now)
    min_old = (t_now - 4 * 3600) // 60
    min_new = t_now // 60
    mixed = make_records(100, seed=1609, base_min=min_old)
    for r in mixed:
        r["keyKind"], r["keyExtra"], r["min"] = 0, None, min_old
    for i in range(5):
        mixed.append({"id": 5000 + i, "price": 9999, "qty": 1, "min": min_new, "keyKind": 0, "keyExtra": None})
    pkts9, _ = p9["ns"].Codec.PackBitstreamP4(to_lua_records(p9["lua"], mixed), "hlf7", "t9", "8bit", 3980)
    assert len(pkts9) >= 2, f"Audit #9 failed: expected fresh/old split into >=2 pkts, got {len(pkts9)}"
    fresh_mins = []
    for i in range(1, len(pkts9) + 1):
        up = p9["ns"].Codec.UnpackPacket(pkts9[i])
        if up.baseMin == min_new:
            fresh_mins.append(len(up.records))
    assert fresh_mins == [5], f"Audit #9 failed: fresh items lost timestamp! fresh_mins={fresh_mins}"

    # #10: Channel FlushOne keeps packet on send failure and drops after 3 consecutive failures
    p10 = make_peer("ChanRetry", now_ts=t_now)
    p10["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p10["fire_event"]("PLAYER_LOGIN")
    p10["run_timers"](4.0)
    fail_flag = {"v": True}
    p10["lua"].globals()._py_fail10 = lambda: fail_flag["v"]
    p10["lua"].execute("""
        local _orig_s = C_ChatInfo.SendAddonMessage
        C_ChatInfo.SendAddonMessage = function(p, t, d, g)
            if _py_fail10() then return 1 end
            return _orig_s(p, t, d, g)
        end
    """)
    p10["ns"].Transport.Enqueue(p10["ns"].Transport, "H1,xxxx,0.8.2,8,1,0", p10["lua"].table(priority=True))
    assert p10["ns"].Transport.FlushOne(p10["ns"].Transport) is False
    assert p10["ns"].Transport.QueueInfo(p10["ns"].Transport).queued == 1, "Audit #10 failed: dropped packet on 1st fail!"
    p10["state"]["clock"] += 4.0
    assert p10["ns"].Transport.FlushOne(p10["ns"].Transport) is False
    assert p10["ns"].Transport.QueueInfo(p10["ns"].Transport).queued == 1
    p10["state"]["clock"] += 4.0
    assert p10["ns"].Transport.FlushOne(p10["ns"].Transport) is False
    assert p10["ns"].Transport.QueueInfo(p10["ns"].Transport).queued == 0, "Audit #10 failed: stuck after 3 fails!"

    # #11 + >500 non-full ProcessScan guard at AH
    p11 = make_peer("Guard500", now_ts=t_now)
    g11 = p11["lua"].globals()
    g11.Auctionator.FullScan = p11["lua"].table(Events=p11["lua"].table(
        ScanStart="replicate_scan_start", ScanComplete="replicate_scan_complete", ScanFailed="replicate_scan_failed",
    ))
    g11.Auctionator.EventBus = None
    p11["lua"].execute("Auctionator.EventBus = { Register = function() end }")
    p11["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p11["fire_event"]("PLAYER_LOGIN")
    p11["fire_event"]("AUCTION_HOUSE_SHOW")
    assert p11["ns"].Bridge.eventBusHooked is True
    big_nonfull = p11["lua"].table()
    for r in make_records(600, seed=1611, base_min=t_now // 60):
        big_nonfull[str(r["id"])] = p11["lua"].table_from([p11["lua"].table(price=r["price"], available=1)])
    p11["ns"].Transport.stats.itemsSent = 0
    g11.Auctionator.Database.ProcessScan(g11.Auctionator.Database, big_nonfull)
    p11["run_timers"](1.0)
    assert p11["ns"].Transport.stats.itemsSent == 0, "Guard failed: >500 non-full ProcessScan at AH broadcast!"

    # #12: ensureChannelBelowZoneChannels skips during combat without wasting autoSwapCount
    p12 = make_peer("CombatSwap", now_ts=t_now)
    slots12 = {1: ("AucEzSync1", 0), 2: ("General", 1), 3: ("Trade", 2)}
    def gcn12(arg):
        if isinstance(arg, int):
            e = slots12.get(arg)
            return (arg, e[0], e[1]) if e else (0, "", 0)
        for s_i, (cn, ii) in slots12.items():
            if cn == arg:
                return (s_i, cn, ii)
        return (0, "", 0)
    p12["lua"].globals().GetChannelName = gcn12
    p12["lua"].globals().C_ChatInfo.SwapChatChannelsByChannelIndex = lambda a, b: (
        slots12.__setitem__(a, slots12.get(b)), slots12.__setitem__(b, slots12.get(a))
    )
    # Use proper Python swap so dict isn't overwritten before reading
    def swap12(a, b):
        va, vb = slots12.get(a), slots12.get(b)
        slots12[a], slots12[b] = vb, va
    p12["lua"].globals().C_ChatInfo.SwapChatChannelsByChannelIndex = swap12
    p12["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p12["fire_event"]("PLAYER_LOGIN")
    p12["ns"].Transport.channelName = "AucEzSync1"
    p12["state"]["in_combat"] = True
    for _ in range(3):
        p12["fire_event"]("CHANNEL_UI_UPDATE")
    assert slots12[1][0] == "AucEzSync1", "Audit #12 failed: swapped during combat!"
    p12["state"]["in_combat"] = False
    p12["fire_event"]("CHANNEL_UI_UPDATE")
    assert slots12[3][0] == "AucEzSync1", f"Audit #12 failed: combat exhausted autoSwapCount! slots={slots12}"

    # #13: Trusted clipboard import bypasses outlier check & never mutes "Import"
    p13 = make_peer("TrustedImp", now_ts=t_now)
    p13["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p13["fire_event"]("PLAYER_LOGIN")
    p13["ns"].Bridge.localMeta["12345"] = p13["lua"].table(ts=t_now - 3600, own=True, price=1000, qty=1)
    imp_rec = to_lua_records(p13["lua"], [{"id": 12345, "price": 10000, "qty": 1, "min": t_now // 60, "keyKind": 0, "keyExtra": None}])
    assert p13["ns"].Bridge.ApplyPeerRecords(p13["ns"].Bridge, "Import", imp_rec, p13["lua"].table(trusted=True)) == 1
    assert p13["ns"].Transport.IsMuted(p13["ns"].Transport, "Import") is False

    # v0.8.3: Multi-peer burst accumulation (1200 + 1200 across two senders + stray 1-item 5h-old packet ignored)
    pm = make_peer("MultiBurst", now_ts=t_now)
    pm["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pm["fire_event"]("PLAYER_LOGIN")
    mm = pm["ns"].Metrics(pm["ns"])
    mm.lastLocalScanAt = t_now - (13 * 3600)
    mm.dbBaselineTs = t_now - (13 * 3600)
    mm.dbBaselineOwn = True
    # Seed 5,000 historical DB items so we prove CountRecentPrices uses dbBaselineItems (2,400), NOT 5,000!
    for hid in range(90000, 95000):
        pm["auc_db"][str(hid)] = pm["lua"].table(m=100, h=pm["lua"].table(**{"0": 100}), l=pm["lua"].table(), a=pm["lua"].table())
    mb_min = (t_now - 240) // 60
    mb_a = [{"id": 90000 + i, "price": 500 + i, "qty": 1, "min": mb_min, "keyKind": 0, "keyExtra": None} for i in range(1300)]
    mb_b = [{"id": 91300 + i, "price": 600 + i, "qty": 1, "min": mb_min, "keyKind": 0, "keyExtra": None} for i in range(1300)]
    assert pm["ns"].Bridge.ApplyPeerRecords(pm["ns"].Bridge, "PeerA", to_lua_records(pm["lua"], mb_a)) == 1300
    # Stray 1-item 5h-old packet mid-burst MUST NOT drag the burst timestamp backward!
    stray = to_lua_records(pm["lua"], [{"id": 88888, "price": 5000, "qty": 1, "min": (t_now - 5 * 3600) // 60, "keyKind": 0, "keyExtra": None}])
    pm["ns"].Bridge.ApplyPeerRecords(pm["ns"].Bridge, "StrayPeer", stray)
    assert pm["ns"].Bridge.ApplyPeerRecords(pm["ns"].Bridge, "PeerB", to_lua_records(pm["lua"], mb_b)) == 1300
    pm["run_timers"](9.0)
    mb_ts, mb_own, mb_items = pm["ns"].FullScanBaselineAt(pm["ns"])
    assert mb_ts == mb_min * 60 and mb_own is False and mb_items == 2600, (
        f"Multi-peer burst failed: ts={mb_ts} own={mb_own} items={mb_items}"
    )

    # v0.8.3: CountRecentPrices(2h) uses dbBaselineItems (2600), NOT 5000+ historical DB count!
    tot_rec, syn_rec = pm["ns"].Bridge.CountRecentPrices(pm["ns"].Bridge, 2 * 3600)
    assert tot_rec == 2600 and syn_rec == 2600, (
        f"CountRecentPrices mismatch: total={tot_rec} synced={syn_rec}"
    )

    # v0.8.3: AH pill tooltip line + auto-shuffle (ignores full-window child, dodges 2 siblings via pure math, flips on wide blocker)
    g_m = pm["lua"].globals()
    tt_m = []
    g_m._py_tt_m = lambda l, r: tt_m.append((str(l), str(r)))
    g_m.GameTooltip.AddDoubleLine = pm["lua"].eval("function(_s, l, r) _py_tt_m(l, r) end")
    ah_m = g_m.CreateFrame("Frame", "AuctionHouseFrame", g_m.UIParent)
    ah_m.SetSize(ah_m, 800, 500)
    ah_m.GetRight = lambda _s: 1000.0
    ah_m.GetTop = lambda _s: 600.0
    ah_m.GetWidth = lambda _s: 800.0
    full_overlay = g_m.CreateFrame("Frame", "FullOverlay", ah_m)
    full_overlay.GetLeft = lambda _s: 200.0
    full_overlay.GetRight = lambda _s: 1000.0
    full_overlay.GetTop = lambda _s: 600.0
    full_overlay.GetBottom = lambda _s: 100.0
    blocker1 = g_m.CreateFrame("Button", "OtherAddonBtn1", ah_m)
    blk1_rect = {"l": 910.0, "r": 970.0, "t": 600.0, "b": 580.0}
    blocker1.GetLeft = lambda _s: blk1_rect["l"]
    blocker1.GetRight = lambda _s: blk1_rect["r"]
    blocker1.GetTop = lambda _s: blk1_rect["t"]
    blocker1.GetBottom = lambda _s: blk1_rect["b"]
    blocker2 = g_m.CreateFrame("Button", "OtherAddonBtn2", ah_m)
    blocker2.GetLeft = lambda _s: 840.0
    blocker2.GetRight = lambda _s: 905.0
    blocker2.GetTop = lambda _s: 600.0
    blocker2.GetBottom = lambda _s: 580.0
    ah_m.GetChildren = lambda _s: (full_overlay,)
    g_m.AuctionHouseFrame = ah_m
    badge_m = pm["ns"].UI.AttachAHBadge(pm["ns"].UI)
    assert badge_m is not None
    pt_state = {"p": "TOPRIGHT", "x": -30.0}
    def b_set_point(_s, point, _rel, _rp, x=0, _y=0):
        pt_state["p"] = str(point)
        pt_state["x"] = float(x)
    badge_m.SetPoint = b_set_point
    badge_m.GetWidth = lambda _s: 160.0
    badge_m.GetHeight = lambda _s: 18.0
    # Return STALE GetLeft/GetRight to prove pure-math multi-sibling dodging works!
    badge_m.GetLeft = lambda _s: 810.0
    badge_m.GetRight = lambda _s: 970.0
    badge_m.GetTop = lambda _s: 598.0
    badge_m.GetBottom = lambda _s: 580.0

    # Full-window child must be ignored -> stays at TOPRIGHT -30
    pm["ns"].UI.AttachAHBadge(pm["ns"].UI)
    assert pt_state["p"] == "TOPRIGHT" and pt_state["x"] == -30.0, f"Full overlay misplaced badge: {pt_state}"

    # Two side-by-side title-bar siblings -> shifts past BOTH to x = (840 - 1000) - 4 = -164
    ah_m.GetChildren = lambda _s: (full_overlay, blocker1, blocker2)
    pm["ns"].UI.AttachAHBadge(pm["ns"].UI)
    assert pt_state["p"] == "TOPRIGHT" and pt_state["x"] == -164.0, f"Expected shift past 2 siblings to -164, got {pt_state}"

    # Wide title-bar blocker fills right half -> flips to TOPLEFT (66, -2)
    blk1_rect["l"] = 700.0
    ah_m.GetChildren = lambda _s: (full_overlay, blocker1)
    pm["ns"].UI.AttachAHBadge(pm["ns"].UI)
    assert pt_state["p"] == "TOPLEFT" and pt_state["x"] == 66.0, f"Expected flip to TOPLEFT 66, got {pt_state}"

    # Hover emits Fresh Prices (2h)
    badge_m.GetScript(badge_m, "OnEnter")(badge_m)
    assert any("Fresh Prices (2h):" in row[0] and "2.6k unique" in row[1] for row in tt_m), f"Missing fresh count tooltip: {tt_m}"

    # v0.8.3: F1 delta-only full scan over BNet updates baseline & Price Stats card; spoofed F1 rejected!
    pf = make_peer("F1Sync", now_ts=t_now, bnet_friends=[{"name": "ScannerPal", "gameID": 202}])
    pf["lua"].execute("Auctionator.Database.GetItemCount = function() return 45000 end")
    pf["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pf["fire_event"]("PLAYER_LOGIN")
    mf = pf["ns"].Metrics(pf["ns"])
    mf.lastLocalScanAt = t_now - (6 * 3600)
    mf.dbBaselineTs = t_now - (6 * 3600)
    mf.dbBaselineOwn = True
    mf.dbBaselineItems = 35000
    f1_min = (t_now - 120) // 60
    f1_tag = pf["ns"].MarketTag(pf["ns"])
    f1_msg = f"F1,{f1_tag},fr1,{pf['ns'].Codec.B36(f1_min)},{pf['ns'].Codec.B36(39800)}".encode("latin-1")
    pf["deliver_bnet"](202, "AucEzSync", f1_msg)
    # Spoofed F1 with 0 accepted prices MUST NOT update baseline
    pf["run_timers"](9.0)
    assert pf["ns"].FullScanBaselineAt(pf["ns"])[0] == t_now - (6 * 3600), "Spoofed F1 with 0 prices updated baseline!"
    # Now send F1 + 20 real changed items on top of 6h-old DB -> commits (t_now - 120, False, 39800)
    delta_recs = to_lua_records(pf["lua"], [{"id": 30000 + i, "price": 5000 + i * 10, "qty": 1, "min": f1_min, "keyKind": 0, "keyExtra": None} for i in range(20)])
    p4_delta, _ = pf["ns"].Codec.PackBitstreamP4(delta_recs, f1_tag, "fr2", "8bit", 3980)
    pf["deliver_bnet"](202, "AucEzSync", f1_msg)
    pf["deliver_bnet"](202, "AucEzSync", p4_delta[1].encode("latin-1"))
    pf["run_timers"](9.0)
    f_ts, f_own, f_items = pf["ns"].FullScanBaselineAt(pf["ns"])
    assert f_ts == f1_min * 60 and f_own is False and f_items == 39800, f"F1 delta full scan failed: ts={f_ts} own={f_own} items={f_items}"
    ft_tot, ft_syn = pf["ns"].Bridge.CountRecentPrices(pf["ns"].Bridge, 7200)
    assert ft_tot == 39800 and ft_syn == 39800, f"F1 fresh count mismatch: {ft_tot}/{ft_syn}"
    # Price Stats scan card agrees with synced full scan even when lastScan is nil
    mf.lastScan = None
    pf["ns"].UI.Show(pf["ns"].UI)
    pf["ns"].UI.SelectTab(pf["ns"].UI, "kpi")
    pf["ns"].UI.Refresh(pf["ns"].UI)
    assert "39.8k items (Synced)" in pf["ns"].UI.frame._scanLine1.GetText(pf["ns"].UI.frame._scanLine1)

    # Empty DB + F1(39800) + only 10 items (< 50%) MUST NOT fake a 39.8k baseline
    pe = make_peer("F1Empty", now_ts=t_now, bnet_friends=[{"name": "FakePal", "gameID": 202}])
    pe["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pe["fire_event"]("PLAYER_LOGIN")
    pe_tag = pe["ns"].MarketTag(pe["ns"])
    pe["deliver_bnet"](202, "AucEzSync", f"F1,{pe_tag},fe1,{pe['ns'].Codec.B36(f1_min)},{pe['ns'].Codec.B36(39800)}".encode("latin-1"))
    small_10 = to_lua_records(pe["lua"], [{"id": 100 + i, "price": 500, "qty": 1, "min": f1_min, "keyKind": 0, "keyExtra": None} for i in range(10)])
    pe_p4, _ = pe["ns"].Codec.PackBitstreamP4(small_10, pe_tag, "fe1", "8bit", 3980)
    pe["deliver_bnet"](202, "AucEzSync", pe_p4[1].encode("latin-1"))
    pe["run_timers"](9.0)
    assert pe["ns"].FullScanBaselineAt(pe["ns"])[2] != 39800, "Empty DB accepted F1(39800) with only 10 items!"

    # Finding 1: Brand-new install receiving multi-packet F1(1000) finishes at 1000 (not Packet #1's 300)
    pf_new = make_peer("F1Fresh", now_ts=t_now, bnet_friends=[{"name": "ScannerPal", "gameID": 202}])
    pf_new["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pf_new["fire_event"]("PLAYER_LOGIN")
    pf_new_tag = pf_new["ns"].MarketTag(pf_new["ns"])
    pf_new_min = (t_now - 180) // 60
    pf_new_f1 = f"F1,{pf_new_tag},fn1,{pf_new['ns'].Codec.B36(pf_new_min)},{pf_new['ns'].Codec.B36(1000)}".encode("latin-1")
    fn_r1 = to_lua_records(pf_new["lua"], [{"id": 40000 + i, "price": 1000 + i, "qty": 1, "min": pf_new_min, "keyKind": 0, "keyExtra": None} for i in range(300)])
    fn_r2 = to_lua_records(pf_new["lua"], [{"id": 40300 + i, "price": 1000 + i, "qty": 1, "min": pf_new_min, "keyKind": 0, "keyExtra": None} for i in range(300)])
    fn_p1, _ = pf_new["ns"].Codec.PackBitstreamP4(fn_r1, pf_new_tag, "fn1", "8bit", 3980)
    fn_p2, _ = pf_new["ns"].Codec.PackBitstreamP4(fn_r2, pf_new_tag, "fn2", "8bit", 3980)
    pf_new["deliver_bnet"](202, "AucEzSync", pf_new_f1)
    pf_new["deliver_bnet"](202, "AucEzSync", fn_p1[1].encode("latin-1"))
    pf_new["deliver_bnet"](202, "AucEzSync", fn_p2[1].encode("latin-1"))
    pf_new["run_timers"](9.0)
    fn_ts, fn_own, fn_items = pf_new["ns"].FullScanBaselineAt(pf_new["ns"])
    assert fn_ts == pf_new_min * 60 and fn_own is False and fn_items == 1000, (
        f"Finding 1 failed: fresh multi-packet F1 got ts={fn_ts} own={fn_own} items={fn_items}"
    )

    # Finding 2: Async ProcessScan(>200 items) + immediate ScanComplete counts ONCE and keeps real count (400)
    pa2 = make_peer("AsyncScanRace", now_ts=t_now)
    ga2 = pa2["lua"].globals()
    ga2.Auctionator.FullScan = pa2["lua"].table(Events=pa2["lua"].table(
        ScanStart="replicate_scan_start", ScanComplete="replicate_scan_complete", ScanFailed="replicate_scan_failed",
    ))
    pa2_listener = {}
    ga2._py_eb_reg = lambda l: pa2_listener.__setitem__("l", l)
    pa2["lua"].execute("Auctionator.EventBus = { Register = function(_, l, _) _py_eb_reg(l) end }")
    pa2["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pa2["fire_event"]("PLAYER_LOGIN")
    pa2["fire_event"]("AUCTION_HOUSE_SHOW")
    assert pa2["ns"].Bridge.eventBusHooked is True
    pa2["ns"].USE_ASYNC = True
    pa2_listener["l"].ReceiveEvent(pa2_listener["l"], "replicate_scan_start")
    async_scan = pa2["lua"].table()
    for r in make_records(400, seed=1799, base_min=t_now // 60):
        async_scan[str(r["id"])] = pa2["lua"].table_from([pa2["lua"].table(price=r["price"], available=1)])
    ga2.Auctionator.Database.ProcessScan(ga2.Auctionator.Database, async_scan)
    # Auctionator fires ScanComplete before the async coroutine finishes
    pa2_listener["l"].ReceiveEvent(pa2_listener["l"], "replicate_scan_complete")
    while pa2["ns"].StepAsync(pa2["ns"], 10.0) > 0:
        pass
    ma2 = pa2["ns"].Metrics(pa2["ns"])
    a2_ts, a2_own, a2_items = pa2["ns"].FullScanBaselineAt(pa2["ns"])
    assert ma2.localFullScans == 1 and pa2["ns"].Bridge.sessionScans == 1 and a2_own is True and a2_items == 400, (
        f"Finding 2 failed: scans={ma2.localFullScans} session={pa2['ns'].Bridge.sessionScans} ts={a2_ts} own={a2_own} items={a2_items}"
    )

    # Finding 3: Share Now (30 single-item lookups, no full scan) emits zero F1; tiny F1(now, 30) cannot clobber 39.8k
    p3 = make_peer("NoFakeF1", now_ts=t_now)
    wire_all = []
    wire_f1 = []
    orig_send_ch = p3["lua"].globals().C_ChatInfo.SendAddonMessage
    def cap_ch(prefix, msg, dist, target):
        s_msg = msg.decode("latin-1") if isinstance(msg, bytes) else str(msg)
        wire_all.append(s_msg)
        if s_msg.startswith("F1,"):
            wire_f1.append(s_msg)
        return orig_send_ch(prefix, msg, dist, target)
    p3["lua"].globals().C_ChatInfo.SendAddonMessage = cap_ch
    p3["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p3["fire_event"]("PLAYER_LOGIN")
    p3["run_timers"](5.0)
    for i in range(30):
        p3["ns"].Bridge.localMeta[str(50000 + i)] = p3["lua"].table(ts=t_now - 3600, own=True, price=100 + i, qty=1)
    p3["ns"].Transport.PushLocalSnapshot(p3["ns"].Transport)
    p3["ns"].Transport.FlushAll(p3["ns"].Transport)
    assert len(wire_all) > 0 and len(wire_f1) == 0, f"Finding 3a failed: all={len(wire_all)} f1={wire_f1}"
    # Tiny F1(now, 30) + 5 items on top of 39.8k baseline must NOT clobber it
    tiny_min = t_now // 60
    pf["deliver_bnet"](202, "AucEzSync", f"F1,{f1_tag},ft1,{pf['ns'].Codec.B36(tiny_min)},{pf['ns'].Codec.B36(30)}".encode("latin-1"))
    tiny_5 = to_lua_records(pf["lua"], [{"id": 51000 + i, "price": 500 + i, "qty": 1, "min": tiny_min, "keyKind": 0, "keyExtra": None} for i in range(5)])
    p4_tiny, _ = pf["ns"].Codec.PackBitstreamP4(tiny_5, f1_tag, "ft1", "8bit", 3980)
    pf["deliver_bnet"](202, "AucEzSync", p4_tiny[1].encode("latin-1"))
    pf["run_timers"](9.0)
    assert pf["ns"].FullScanBaselineAt(pf["ns"])[2] == 39800, "Finding 3b failed: tiny F1(30) clobbered 39.8k baseline!"

    # Finding 4: Spoofed F1(999999) ignored; F1(200000) + 1 item on 45k DB capped at 45000
    sp_min = (t_now - 60) // 60
    pf["deliver_bnet"](202, "AucEzSync", f"F1,{f1_tag},fs1,{pf['ns'].Codec.B36(sp_min)},{pf['ns'].Codec.B36(999999)}".encode("latin-1"))
    sp_rec1 = to_lua_records(pf["lua"], [{"id": 39998, "price": 900, "qty": 1, "min": sp_min, "keyKind": 0, "keyExtra": None}])
    p4_sp1, _ = pf["ns"].Codec.PackBitstreamP4(sp_rec1, f1_tag, "fs1", "8bit", 3980)
    pf["deliver_bnet"](202, "AucEzSync", p4_sp1[1].encode("latin-1"))
    pf["run_timers"](9.0)
    assert pf["ns"].FullScanBaselineAt(pf["ns"])[2] == 39800, "Finding 4a failed: F1(999999) was not ignored!"
    pf["deliver_bnet"](202, "AucEzSync", f"F1,{f1_tag},fs2,{pf['ns'].Codec.B36(sp_min)},{pf['ns'].Codec.B36(200000)}".encode("latin-1"))
    sp_rec2 = to_lua_records(pf["lua"], [{"id": 39999, "price": 950, "qty": 1, "min": sp_min, "keyKind": 0, "keyExtra": None}])
    p4_sp2, _ = pf["ns"].Codec.PackBitstreamP4(sp_rec2, f1_tag, "fs2", "8bit", 3980)
    pf["deliver_bnet"](202, "AucEzSync", p4_sp2[1].encode("latin-1"))
    pf["run_timers"](9.0)
    sp_ts, sp_own, sp_items = pf["ns"].FullScanBaselineAt(pf["ns"])
    assert sp_ts == sp_min * 60 and sp_own is False and sp_items == 45000, (
        f"Finding 4b failed: expected capped 45000, got ts={sp_ts} own={sp_own} items={sp_items}"
    )

    # Finding 5: ReconcileFullScanBaseline keeps synced count when clearing stale lastScan; FullScanBaselineAt doesn't leak old lastScan.items
    pr5 = make_peer("ReconcileSync", now_ts=t_now)
    pr5["lua"].globals().Auctionator.SavedState = pr5["lua"].table(TimeOfLastReplicateScan=t_now - 3600)
    pr5["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pr5["fire_event"]("PLAYER_LOGIN")
    mr5 = pr5["ns"].Metrics(pr5["ns"])
    mr5.lastLocalScanAt = t_now - 100
    mr5.dbBaselineTs = t_now - 60
    mr5.dbBaselineOwn = False
    mr5.dbBaselineItems = 39800
    mr5.lastScan = pr5["lua"].table(ts=t_now - 100, items=12000, packets=10, enc="8bit")
    pr5["ns"].ReconcileFullScanBaseline(pr5["ns"])
    assert mr5.lastScan is None and mr5.dbBaselineItems == 39800, (
        f"Finding 5a failed: wiped synced dbBaselineItems! items={mr5.dbBaselineItems}"
    )
    mr5.lastLocalScanAt = 0
    mr5.dbBaselineTs = t_now - 60
    mr5.dbBaselineOwn = False
    mr5.dbBaselineItems = 0
    mr5.lastScan = pr5["lua"].table(ts=t_now - 3600, items=12000, packets=10, enc="8bit")
    r5_ts, r5_own, r5_items = pr5["ns"].FullScanBaselineAt(pr5["ns"])
    assert r5_ts == t_now - 60 and r5_own is False and r5_items == 0, (
        f"Finding 5b failed: leaked old local lastScan.items onto synced scan! items={r5_items}"
    )

    # v0.8.3: Midnight tooltip override (auctionAge == 1 and 45m ago -> "45m ago"; 30h ago -> "1 days")
    pt = make_peer("MidnightTip", now_ts=t_now)
    gt = pt["lua"].globals()
    tt_t = []
    gt._py_tt_t = lambda l, r: tt_t.append((str(l), str(r)))
    gt.AUCTIONATOR_L_AUCTION_AGE = "Auction Age"
    gt.AUCTIONATOR_L_X_DAYS = "%s days"
    gt.Auctionator.Constants.SCAN_DAY_0 = t_now - 86400 - 1800  # 00:30 on day 1
    gt.Auctionator.Config = pt["lua"].table(Options=pt["lua"].table(AUCTION_AGE_TOOLTIPS="auction_age_tooltips"))
    gt.Auctionator.Tooltip = pt["lua"].table()
    pt["lua"].execute("""
        GameTooltip.AddDoubleLine = function(_s, l, r) _py_tt_t(l, r) end
        Auctionator.Config.Get = function(_o) return true end
        Auctionator.Tooltip.AddAuctionAgeTip = function(tt, age, _p, _u)
            tt:AddDoubleLine(AUCTIONATOR_L_AUCTION_AGE, string.format(AUCTIONATOR_L_X_DAYS, tostring(age)))
        end
        Auctionator.Tooltip.ShowTipWithPricingDBKey = function(tt, dbKeys, _l, _c)
            Auctionator.Tooltip.AddAuctionAgeTip(tt, 1, 5000, false)
        end
    """)
    pt["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    pt["fire_event"]("PLAYER_LOGIN")
    pt["ns"].Bridge.AttachTooltipHook(pt["ns"].Bridge)
    mt = pt["ns"].Metrics(pt["ns"])
    mt.dbBaselineTs = t_now - (45 * 60)  # 23:45 on day 0
    mt.dbBaselineOwn = True
    tt_t.clear()
    gt.Auctionator.Tooltip.ShowTipWithPricingDBKey(gt.GameTooltip, pt["lua"].table_from(["12345"]), "item:12345", 1)
    assert len(tt_t) == 1 and "45m ago" in tt_t[0][1], f"Midnight tooltip failed: {tt_t}"
    mt.dbBaselineTs = t_now - (30 * 3600)  # 30h ago -> must fall back to "1 days"
    tt_t.clear()
    gt.Auctionator.Tooltip.ShowTipWithPricingDBKey(gt.GameTooltip, pt["lua"].table_from(["12345"]), "item:12345", 1)
    assert len(tt_t) == 1 and "1 days" in tt_t[0][1], f"30h tooltip should stay '1 days', got {tt_t}"

    print("  OK: All audit v0.8.2 + v0.8.3 F1/pill/midnight hardening checks verified!")


def test_17_v100_ui_wisps_and_sync_abort():
    print("[Test 17] v1.0.0 UI Overhaul (Minimap, 3-step Walkthrough, Native Options, Validity Pill, Pinned Wisps & X1 Sync Abort)...")
    t_now = 1766600000

    # 1) Mid-Sync Full Scan Abort (X1) + Post-Full-Scan Sold-Out Snapshot Floor + Silent applied==0 FX
    chan_peers = {}

    def chan_bus(sender_name, prefix, raw_bytes, dist, target):
        for _pname, dst in chan_peers.items():
            if dist == "CHANNEL" and prefix == "AucEzSync":
                dst["deliver_bytes"](sender_name, prefix, raw_bytes, dist, target)

    req = make_peer("Buyer", now_ts=t_now, channel_bus=chan_bus)
    snd = make_peer("Helper", now_ts=t_now, channel_bus=chan_bus)
    chan_peers["Buyer"] = req
    chan_peers["Helper"] = snd

    # Wire Auctionator FullScan EventBus on Buyer
    req_g = req["lua"].globals()
    req_g.Auctionator.EventBus = req["lua"].table()
    req_g.Auctionator.FullScan = req["lua"].table(
        Events=req["lua"].table(
            ScanStart="full_scan_start",
            ScanComplete="full_scan_complete",
            ScanFailed="full_scan_failed",
        )
    )
    req["lua"].execute("""
        local listeners = {}
        Auctionator.EventBus.Register = function(_self, obj, evs)
            for _, ev in ipairs(evs) do
                listeners[ev] = listeners[ev] or {}
                table.insert(listeners[ev], obj)
            end
        end
        _TriggerAucEvent = function(ev)
            for _, l in ipairs(listeners[ev] or {}) do
                l:ReceiveEvent(ev)
            end
        end
    """)

    for p in (req, snd):
        p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
        p["fire_event"]("PLAYER_LOGIN")
        p["run_timers"](5.0)
        p["ns"].Transport.activeEncoding = "8bit"

    # Helper has 2,200 items scanned 45 minutes ago (including sold-out item #99999)
    old_min = (t_now - 2700) // 60
    helper_recs = [{"id": 50000 + i, "price": 1200 + i, "qty": 2, "min": old_min, "keyKind": 0, "keyExtra": None} for i in range(2199)]
    helper_recs.append({"id": 99999, "price": 88888, "qty": 1, "min": old_min, "keyKind": 0, "keyExtra": None})
    snd["ns"].Bridge.ApplyPeerRecords(snd["ns"].Bridge, "OldScan", to_lua_records(snd["lua"], helper_recs))
    snd["ns"].Transport.SendPresence(snd["ns"].Transport, False)
    snd["ns"].Transport.FlushAll(snd["ns"].Transport)

    # Buyer sends S1 login sync request -> Helper queues ~21 P4 packets and only bursts the first 3
    ok_s1, s1_rid = req["ns"].Transport.RequestSync(req["ns"].Transport)
    assert ok_s1 and s1_rid
    req["ns"].Transport.FlushAll(req["ns"].Transport)
    snd["run_timers"](5.0)
    qi_before = snd["ns"].Transport.QueueInfo(snd["ns"].Transport)
    assert qi_before.queued >= 3, f"Expected Helper to still have >=3 queued S1 packets, got {qi_before.queued}"

    # Now Buyer opens AH and starts a Full Scan mid-receive!
    req["fire_event"]("AUCTION_HOUSE_SHOW")
    req_g._TriggerAucEvent("full_scan_start")
    req["ns"].Transport.FlushAll(req["ns"].Transport)

    # Verify Buyer sent X1,<tag>,<s1_rid> and Helper immediately purged ALL remaining queued S1 reply packets!
    x1_prefix = f"X1,{req['ns'].MarketTag(req['ns'])},{s1_rid},1".encode("latin-1")
    assert any(m[1] == x1_prefix for m in req["state"]["sent_messages"]), "Buyer did not emit X1 abort on Full Scan start!"
    qi_after = snd["ns"].Transport.QueueInfo(snd["ns"].Transport)
    assert qi_after.queued == 0, f"Helper failed to abort queued S1 packets on X1! remaining={qi_after.queued}"

    # Buyer completes Full Scan (items 50000..50100 at fresh prices, item #99999 is SOLD OUT / absent)
    scan_input = req["lua"].table()
    for i in range(100):
        row = req["lua"].table(price=2500 + i, available=3)
        scan_input[str(50000 + i)] = req["lua"].table_from([row])
    req_g.Auctionator.Database.ProcessScan(req_g.Auctionator.Database, scan_input)
    req["run_timers"](0.2)
    req_g._TriggerAucEvent("full_scan_complete")

    # Simulate a late in-flight stale packet from an older v0.8.x peer containing sold-out #99999 (45m old)
    fx_popups = []
    req_g._py_fx = lambda dir_, peer_, kind_, cnt_: fx_popups.append((str(dir_), str(kind_), int(cnt_ or 0)))
    req["lua"].execute('AuctionatorEzSync:RegisterCallback("NET_FX", function(d, p, k, c) _py_fx(d, p or "", k or "", c or 0) end)')
    stale_pkt, _ = snd["ns"].Codec.PackBitstreamP4(
        to_lua_records(snd["lua"], [{"id": 99999, "price": 88888, "qty": 1, "min": old_min, "keyKind": 0, "keyExtra": None},
                                    {"id": 50001, "price": 999, "qty": 1, "min": old_min, "keyKind": 0, "keyExtra": None}]),
        req["ns"].MarketTag(req["ns"]), "old1", "8bit", 254
    )
    req["deliver_bytes"]("LegacyPeer", "AucEzSync", stale_pkt[1].encode("latin-1"), "CHANNEL", 5)
    assert req["auc_db"]["99999"] is None, "Sold-out stale item #99999 leaked into DB after fresh local Full Scan!"
    assert req["auc_db"]["50001"].m == 2501, f"Freshly scanned item 50001 overwritten! got {req['auc_db']['50001'].m}"
    assert not any(d == "rx" and c > 0 for d, _k, c in fx_popups), f"applied==0 packet fired fake +N NET_FX: {fx_popups}"

    # 2) Sync Globe Session-Pinned Wisps & Matching Player-Colored Leylines
    gp = make_peer("Cartographer", now_ts=t_now)
    gp["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    gp["fire_event"]("PLAYER_LOGIN")
    gns = gp["ns"]
    line_colors = {}
    for idx_p, nm in enumerate(["Zara", "Alpha", "Mads", "Kel"]):
        gns.Transport.peers[nm] = gp["lua"].table(
            name=nm, version="1.0.0", enc="8bit", items=500, shared=10, lastSeen=t_now - idx_p * 10, via="channel"
        )
    gns.UI.Show(gns.UI)
    for slot_i in range(1, 5):
        seg1 = gns.MapUI.peerLinks[slot_i][1]
        seg1.SetColorTexture = (lambda si: lambda _s, r, g, b, _a=1.0: line_colors.__setitem__(si, (round(float(r), 3), round(float(g), 3), round(float(b), 3))))(slot_i)
    gns.MapUI.SyncPeers(gns.MapUI)
    gns.MapUI.RenderSphere(gns.MapUI, 0)

    initial_slots = {}
    initial_colors = {}
    for slot in range(1, 5):
        nd = gns.MapUI.peerNodes[slot]
        nm = nd._peer.name
        initial_slots[slot] = nm
        initial_colors[nm] = (round(float(nd._cr), 3), round(float(nd._cg), 3), round(float(nd._cb), 3))
        assert line_colors[slot] == initial_colors[nm], (
            f"Leyline color {line_colors[slot]} did not match player wisp color {initial_colors[nm]} for {nm}"
        )
    assert len(set(initial_colors.values())) == 4, f"Expected 4 distinct wisp colors, got {initial_colors}"

    # Shuffle lastSeen violently as packets arrive -> slots & wisp colors MUST NOT move!
    gns.Transport.peers["Kel"].lastSeen = t_now + 50
    gns.Transport.peers["Mads"].lastSeen = t_now + 40
    gns.Transport.peers["Zara"].lastSeen = t_now + 5
    gns.MapUI.SyncPeers(gns.MapUI)
    for slot in range(1, 5):
        nd = gns.MapUI.peerNodes[slot]
        nm = nd._peer.name
        assert nm == initial_slots[slot], f"Peer jumped slots! slot {slot} was {initial_slots[slot]}, now {nm}"
        cur_c = (round(float(nd._cr), 3), round(float(nd._cg), 3), round(float(nd._cb), 3))
        assert cur_c == initial_colors[nm], f"Peer {nm} changed wisp color mid-session!"

    # Expire Alpha offline -> released from sessionPeers
    gp["state"]["now"] = t_now + 500
    for nm in ("Zara", "Mads", "Kel"):
        gns.Transport.peers[nm].lastSeen = t_now + 495
    gns.MapUI.SyncPeers(gns.MapUI)
    assert gns.MapUI.sessionPeers["Alpha"] is None, "Expired peer Alpha was not cleaned from sessionPeers!"

    # 3) Minimap Button, 1-Time 3-Page Welcome Walkthrough (combat deferral), Native Blizzard Options & Cogwheel
    up = make_peer("Adventurer", now_ts=t_now)
    ug = up["lua"].globals()
    ug.Minimap = ug.CreateFrame("Frame", "Minimap", ug.UIParent)
    opened_cats = []
    ug._py_open_cat = lambda cid: opened_cats.append(int(cid))
    up["lua"].execute("""
        Settings = {
            RegisterVerticalLayoutCategory = function(name)
                return { _name = name, GetID = function() return 4242 end }
            end,
            RegisterAddOnSetting = function(_cat, varName, varKey, tbl, _vtype, _lbl, defVal)
                if tbl[varKey] == nil then tbl[varKey] = defVal end
                local cbs = {}
                return {
                    _key = varKey,
                    SetValueChangedCallback = function(_s, fn) table.insert(cbs, fn) end,
                    SetValue = function(s, v)
                        tbl[varKey] = v
                        for _, fn in ipairs(cbs) do fn(s, v) end
                    end,
                    GetValue = function() return tbl[varKey] end,
                }
            end,
            CreateCheckbox = function() end,
            CreateDropdown = function() end,
            CreateControlTextContainer = function()
                local d = {}
                return {
                    Add = function(_s, v, l) table.insert(d, { value = v, label = l }) end,
                    GetData = function() return d end,
                }
            end,
            RegisterAddOnCategory = function() end,
            OpenToCategory = function(id) _py_open_cat(id) end,
        }
    """)
    up["state"]["in_combat"] = True
    up["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    up["fire_event"]("PLAYER_LOGIN")
    up["fire_event"]("PLAYER_ENTERING_WORLD")
    up["run_timers"](3.0)
    uns = up["ns"]
    # Deferred while in combat
    assert uns.UI.welcomeFrame is None or not uns.UI.welcomeFrame.IsShown(uns.UI.welcomeFrame), "Welcome modal popped during combat!"
    # Leaving combat opens Step 1 of 3
    up["state"]["in_combat"] = False
    up["fire_event"]("PLAYER_REGEN_ENABLED")
    wf = uns.UI.welcomeFrame
    assert wf is not None and wf.IsShown(wf), "Welcome modal did not open after combat ended!"
    assert "Thank You" in wf._heading.GetText(wf._heading) and "Full Scan" in wf._calloutBody.GetText(wf._calloutBody)
    # Step 1 -> Step 2 -> Step 3 -> Hide Minimap Icon
    wf._nextBtn.GetScript(wf._nextBtn, "OnClick")(wf._nextBtn)
    assert "Step 2 of 3" in wf._stepLbl.GetText(wf._stepLbl)
    wf._nextBtn.GetScript(wf._nextBtn, "OnClick")(wf._nextBtn)
    assert "Step 3 of 3" in wf._stepLbl.GetText(wf._stepLbl)
    assert uns.UI.minimapBtn is not None and uns.UI.minimapBtn.IsShown(uns.UI.minimapBtn) is True
    wf._hideMiniBtn.GetScript(wf._hideMiniBtn, "OnClick")(wf._hideMiniBtn)
    assert uns.db.seenWelcome100 is True and uns.db.settings.showMinimap is False
    assert uns.UI.minimapBtn.IsShown(uns.UI.minimapBtn) is False

    # Toolbar cleanup: scale +/- removed, Cogwheel opens native Blizzard Settings category 4242
    uns.UI.Show(uns.UI)
    assert uns.UI.frame._scaleLbl is None, "Scale +/- label should be removed from toolbar!"
    assert uns.UI.frame._optBtn is not None
    uns.UI.frame._optBtn.GetScript(uns.UI.frame._optBtn, "OnClick")(uns.UI.frame._optBtn)
    assert opened_cats == [4242], f"Cogwheel did not open native Blizzard category 4242: {opened_cats}"
    # Combat blocks OpenOptions cleanly
    up["state"]["in_combat"] = True
    assert uns.UI.OpenOptions(uns.UI) is False
    up["state"]["in_combat"] = False

    # 4) Top-Ribbon Recreated Validity Pill & Upgraded KPIs (Market Lookup removed cleanly)
    um = uns.Metrics(uns)
    um.dbBaselineTs = t_now - 1800  # 30m ago -> Fresh
    um.dbBaselineOwn = False
    um.dbBaselineItems = 8400
    uns.UI.SelectTab(uns.UI, "kpi")
    uns.UI.Refresh(uns.UI)
    assert uns.UI.frame._validityPill._text.GetText(uns.UI.frame._validityPill._text) == "EzSync DB: 30m ago"
    assert uns.UI.frame._kpiHealth._value.GetText(uns.UI.frame._kpiHealth._value) == "Fresh"
    assert "30m ago (Synced)" in uns.UI.frame._kpiHealth._sub.GetText(uns.UI.frame._kpiHealth._sub)
    assert uns.UI.frame._pageLookup is None and uns.UI.frame._tabBtns.lookup is None, (
        "Market Lookup page and tab should be completely removed!"
    )

    # 5) LibDBIcon-1.0 + LibDataBroker-1.1 standard minimap registration path
    lp = make_peer("BrokerTester", now_ts=t_now)
    lg = lp["lua"].globals()
    lp["lua"].execute("""
        _ldb_calls = { registered = nil, shown = 0, hidden = 0, obj = nil, db = nil }
        local ldbBtn = CreateFrame("Button", "LibDBIcon10_AuctionatorEzSync", UIParent)
        local fakeLDB = {
            NewDataObject = function(_s, name, obj)
                _ldb_calls.objName = name
                _ldb_calls.obj = obj
                return obj
            end,
        }
        local fakeIcon = {
            Register = function(_s, name, obj, db)
                _ldb_calls.registered = name
                _ldb_calls.obj = obj
                _ldb_calls.db = db
            end,
            IsRegistered = function(_s, name) return _ldb_calls.registered == name end,
            GetMinimapButton = function(_s, _name) return ldbBtn end,
            Show = function(_s, _name) _ldb_calls.shown = _ldb_calls.shown + 1; ldbBtn:Show() end,
            Hide = function(_s, _name) _ldb_calls.hidden = _ldb_calls.hidden + 1; ldbBtn:Hide() end,
        }
        LibStub = function(name, _silent)
            if name == "LibDataBroker-1.1" then return fakeLDB end
            if name == "LibDBIcon-1.0" then return fakeIcon end
            return nil
        end
    """)
    lp["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    lp["fire_event"]("PLAYER_LOGIN")
    lns = lp["ns"]
    calls = lg._ldb_calls
    assert calls.registered == "AuctionatorEzSync", f"Expected LibDBIcon register, got {calls.registered}"
    assert calls.obj.type == "launcher" and "MinimapIcon" in str(calls.obj.icon)
    assert lns.db.settings.minimap.hide is False
    assert lns.UI.minimapBtn._dot is not None, "Expected validity status dot attached to LibDBIcon button!"
    # OnTooltipShow must populate the passed tooltip WITHOUT calling SetOwner/Show on it
    tt_events = []
    fake_tt = lp["lua"].table(
        SetOwner=lambda *_a: tt_events.append("SetOwner"),
        Show=lambda *_a: tt_events.append("Show"),
        AddLine=lambda _s, txt, *_a: tt_events.append(("Line", str(txt))),
        AddDoubleLine=lambda _s, l, r, *_a: tt_events.append(("Double", str(l), str(r))),
    )
    calls.obj.OnTooltipShow(fake_tt)
    assert "SetOwner" not in tt_events and "Show" not in tt_events, f"OnTooltipShow should not call SetOwner/Show: {tt_events}"
    assert any(isinstance(e, tuple) and e[0] == "Double" and e[1] == "Full DB Scan:" for e in tt_events)
    # Toggle visibility via SetMinimapShown keeps minimap.hide and LibDBIcon Hide/Show in sync
    lns.UI.SetMinimapShown(lns.UI, False)
    assert lns.db.settings.minimap.hide is True and calls.hidden >= 1
    lns.UI.SetMinimapShown(lns.UI, True)
    assert lns.db.settings.minimap.hide is False and calls.shown >= 1

    print("  OK: X1 sync abort, pinned wisps + colored leylines, 3-step welcome, native Options, Validity Pill & LibDBIcon verified!")


def test_18_audit_v100_hardening():
    print("Test 18: v1.0.0 audit hardening (X1 sender auth, parallel slice abort, ScanFailed resume, F1 supersede, modeSetting sync, linkFlash prune)")
    t_now = 1766490000

    # #1 & #3a: Channel X1 ignores third-party spoofing and aborts parallel ranked slices (rid.."r0", rid.."r1") for real requester
    p = make_peer("Sender", now_ts=t_now)
    p["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p["fire_event"]("PLAYER_LOGIN")
    p["run_timers"](4.0)
    ns = p["ns"]
    tag = ns.MarketTag(ns)
    ns.Transport.ClearQueue(ns.Transport)

    # Bob registers ownership of rid "r_auth" via S1 (empty body still records requester even before async reply)
    p["deliver_bytes"]("Bob", "AucEzSync", f"S1,{tag},r_auth,0,0".encode("latin-1"), "CHANNEL", 5)
    ns.Transport.Enqueue(ns.Transport, f"P4,{tag},8,abc,r_auth,x", p["lua"].table(replyTo="r_auth"))
    ns.Transport.Enqueue(ns.Transport, f"P4,{tag},8,abc,r_auth,y", p["lua"].table(replyTo="r_authr0"))
    ns.Transport.Enqueue(ns.Transport, f"P4,{tag},8,abc,r_auth,z", p["lua"].table(replyTo="r_authr1"))
    assert ns.Transport.QueueInfo(ns.Transport).queued == 3

    # Griefer tries to cancel Bob's sync -> MUST be ignored!
    p["deliver_bytes"]("Griefer", "AucEzSync", f"X1,{tag},r_auth,1".encode("latin-1"), "CHANNEL", 5)
    assert ns.Transport.QueueInfo(ns.Transport).queued == 3, "Third-party X1 spoof dropped Bob's queued sync packets!"

    # Bob (real requester) sends X1 -> drops base rid AND ranked slices r0/r1!
    p["deliver_bytes"]("Bob", "AucEzSync", f"X1,{tag},r_auth,1".encode("latin-1"), "CHANNEL", 5)
    assert ns.Transport.QueueInfo(ns.Transport).queued == 0, "Legitimate X1 did not drop base + parallel slice replies!"

    # #3b: ScanFailed after ScanStart abort clears abortedSyncOnScan and schedules peer sync (emits S1)
    p_sf = make_peer("Scanner", now_ts=t_now)
    sg = p_sf["lua"].globals()
    p_sf["lua"].execute("""
        _sf_cb = nil
        Auctionator.EventBus = {
            Register = function(_self, listener, _events) _sf_cb = listener end,
        }
        Auctionator.FullScan = {
            Events = {
                ScanStart = "FS_START",
                ScanComplete = "FS_COMPLETE",
                ScanFailed = "FS_FAILED",
            },
        }
    """)
    p_sf["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p_sf["fire_event"]("PLAYER_LOGIN")
    p_sf["run_timers"](4.0)
    sf_ns = p_sf["ns"]
    sf_ns.Transport.peers["Ally"] = p_sf["lua"].table(name="Ally", version="1.0.0", enc="8bit", items=100, lastSeen=t_now)
    ok_req, req_rid = sf_ns.Transport.RequestSync(sf_ns.Transport)
    assert ok_req is True and req_rid is not None
    p_sf["state"]["sent_messages"].clear()
    sg._sf_cb.ReceiveEvent(sg._sf_cb, "FS_START")
    assert sf_ns.Bridge.abortedSyncOnScan is True, "Expected abortedSyncOnScan=true after ScanStart aborted active sync!"
    assert any(m[1].startswith(b"X1,") for m in p_sf["state"]["sent_messages"]), "Expected X1 broadcast on ScanStart!"
    p_sf["state"]["sent_messages"].clear()
    sg._sf_cb.ReceiveEvent(sg._sf_cb, "FS_FAILED")
    assert sf_ns.Bridge.abortedSyncOnScan is False, "ScanFailed did not clear abortedSyncOnScan!"
    p_sf["run_timers"](10.0)
    assert any(m[1].startswith(b"S1,") for m in p_sf["state"]["sent_messages"]), "ScanFailed did not resume peer sync with S1!"

    # #3c: Newer non-slice F1 supersedes stale S1 queue; slice-reply F1 does NOT
    p_f1 = make_peer("Responder", now_ts=t_now)
    p_f1["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p_f1["fire_event"]("PLAYER_LOGIN")
    p_f1["run_timers"](4.0)
    f1_ns = p_f1["ns"]
    f1_tag = f1_ns.MarketTag(f1_ns)
    f1_ns.Metrics(f1_ns).dbBaselineTs = t_now - 3600
    f1_ns.Transport.ClearQueue(f1_ns.Transport)
    f1_ns.Transport.Enqueue(f1_ns.Transport, f"P4,{f1_tag},8,abc,r_old,x", p_f1["lua"].table(replyTo="r_old"))
    newer_min = f1_ns.Codec.B36((t_now - 60) // 60)
    cnt_36 = f1_ns.Codec.B36(500)
    # Slice-reply F1 (rid ends in r0) must NOT cancel queued S1 replies
    p_f1["deliver_bytes"]("Sibling", "AucEzSync", f"F1,{f1_tag},sib1r0,{newer_min},{cnt_36}".encode("latin-1"), "CHANNEL", 5)
    assert f1_ns.Transport.QueueInfo(f1_ns.Transport).queued == 1, "Slice-reply F1 wrongly dropped queued S1 reply!"
    # Non-slice F1 newer than myBaseTs + 60 MUST supersede queued S1 replies
    p_f1["deliver_bytes"]("FreshPeer", "AucEzSync", f"F1,{f1_tag},fresh1,{newer_min},{cnt_36}".encode("latin-1"), "CHANNEL", 5)
    assert f1_ns.Transport.QueueInfo(f1_ns.Transport).queued == 0, "Newer non-slice F1 did not supersede stale S1 queue!"

    # #2: Changing mode via /aez toolbar button or /ezsync share updates Blizzard Options modeSetting
    p_opt = make_peer("ModeSyncer", now_ts=t_now)
    p_opt["lua"].execute("""
        Settings = {
            RegisterVerticalLayoutCategory = function(name)
                return { _name = name, GetID = function() return 9001 end }
            end,
            RegisterAddOnSetting = function(_cat, _varName, varKey, tbl, _vtype, _lbl, defVal)
                if tbl[varKey] == nil then tbl[varKey] = defVal end
                local cbs = {}
                return {
                    SetValueChangedCallback = function(_s, fn) table.insert(cbs, fn) end,
                    SetValue = function(s, v)
                        tbl[varKey] = v
                        for _, fn in ipairs(cbs) do fn(s, v) end
                    end,
                    GetValue = function() return tbl[varKey] end,
                }
            end,
            CreateCheckbox = function() end,
            CreateDropdown = function() end,
            CreateControlTextContainer = function()
                local d = {}
                return {
                    Add = function(_s, v, l) table.insert(d, { value = v, label = l }) end,
                    GetData = function() return d end,
                }
            end,
            RegisterAddOnCategory = function() end,
        }
    """)
    p_opt["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p_opt["fire_event"]("PLAYER_LOGIN")
    o_ns = p_opt["ns"]
    o_ns.UI.Show(o_ns.UI)
    assert o_ns.UI.modeSetting is not None, "Expected UI.modeSetting to be saved during RegisterSettingsPanel!"
    assert o_ns.UI.modeSetting.GetValue(o_ns.UI.modeSetting) == "auto"
    g_btn = o_ns.UI.frame._modeBtns.guild
    g_btn.GetScript(g_btn, "OnClick")(g_btn)
    assert o_ns.db.settings.mode == "guild"
    assert o_ns.UI.modeSetting.GetValue(o_ns.UI.modeSetting) == "guild", "Toolbar Guild click did not update modeSetting!"
    p_opt["lua"].globals().SlashCmdList.AUCTIONATOREZSYNC("share bnet")
    assert o_ns.db.settings.mode == "bnet"
    assert o_ns.UI.modeSetting.GetValue(o_ns.UI.modeSetting) == "bnet", "/ezsync share bnet did not update modeSetting!"
    assert o_ns.db.settings.minimapAngle is None, "Deprecated minimapAngle should be removed from defaults!"

    # #6: MapUI.linkFlash pruned when peer expires offline
    p_map = make_peer("FlashPruner", now_ts=t_now)
    p_map["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p_map["fire_event"]("PLAYER_LOGIN")
    m_ns = p_map["ns"]
    m_ns.Transport.peers["Alpha"] = p_map["lua"].table(name="Alpha", version="1.0.0", enc="8bit", items=100, lastSeen=t_now)
    m_ns.UI.Show(m_ns.UI)
    m_ns.MapUI.SyncPeers(m_ns.MapUI)
    m_ns.MapUI.linkFlash["Alpha"] = p_map["lua"].table(t0=1000.0, dur=2.0, dir="rx", r=0.5, g=0.9, b=0.7)
    p_map["state"]["now"] = t_now + 500
    m_ns.MapUI.SyncPeers(m_ns.MapUI)
    assert m_ns.MapUI.sessionPeers["Alpha"] is None
    assert m_ns.MapUI.linkFlash["Alpha"] is None, "Expired peer Alpha was not pruned from MapUI.linkFlash!"

    # v1.0.1 audit Finding 1: future, oversized, and tiny (<25%) F1 must NOT drop queued channel replies
    f1_ns.Metrics(f1_ns).dbBaselineTs = t_now - 3600
    f1_ns.Metrics(f1_ns).dbBaselineItems = 39800
    f1_ns.Transport.ClearQueue(f1_ns.Transport)
    f1_ns.Transport.Enqueue(f1_ns.Transport, f"P4,{f1_tag},8,abc,r_keep,x", p_f1["lua"].table(replyTo="r_keep"))
    future_min = f1_ns.Codec.B36((t_now + 86400) // 60)
    huge_cnt = f1_ns.Codec.B36(999999)
    tiny_cnt = f1_ns.Codec.B36(30)
    p_f1["deliver_bytes"]("Troll", "AucEzSync", f"F1,{f1_tag},t1,{future_min},{cnt_36}".encode("latin-1"), "CHANNEL", 5)
    p_f1["deliver_bytes"]("Troll", "AucEzSync", f"F1,{f1_tag},t2,{newer_min},{huge_cnt}".encode("latin-1"), "CHANNEL", 5)
    p_f1["deliver_bytes"]("DeltaPal", "AucEzSync", f"F1,{f1_tag},t3,{newer_min},{tiny_cnt}".encode("latin-1"), "CHANNEL", 5)
    assert f1_ns.Transport.QueueInfo(f1_ns.Transport).queued == 1, "Bad or tiny F1 dropped queued S1 reply!"

    # v1.0.1 audit Finding 2: AH close mid-scan clears fullScanActive after 15s; 180s timeout clears without AH close
    sf_ns.Transport.ClearQueue(sf_ns.Transport)
    p_sf["fire_event"]("AUCTION_HOUSE_SHOW")
    sg._sf_cb.ReceiveEvent(sg._sf_cb, "FS_START")
    assert sf_ns.Bridge.fullScanActive is True
    p_sf["fire_event"]("AUCTION_HOUSE_CLOSED")
    p_sf["run_timers"](16.0)
    assert sf_ns.Bridge.fullScanActive is False, "fullScanActive stayed stuck after AUCTION_HOUSE_CLOSED!"
    rec_after_close = to_lua_records(p_sf["lua"], [{"id": 70001, "price": 500, "qty": 1, "min": t_now // 60, "keyKind": 0, "keyExtra": None}])
    assert sf_ns.Bridge.ApplyPeerRecords(sf_ns.Bridge, "Helper", rec_after_close) == 1
    p_sf["fire_event"]("AUCTION_HOUSE_SHOW")
    sg._sf_cb.ReceiveEvent(sg._sf_cb, "FS_START")
    p_sf["state"]["now"] = t_now + 185
    assert sf_ns.Bridge.IsFullScanActive(sf_ns.Bridge) is False, "fullScanActive did not expire after 180s!"
    p_sf["state"]["now"] = t_now

    # v1.0.1 audit Finding 3: BNet X1 checks sender ownership + mute list and only drops that friend's BNet packets
    p_bn = make_peer("BNetX1Host", now_ts=t_now, bnet_friends=[
        {"name": "FriendA", "gameID": 101},
        {"name": "FriendB", "gameID": 102},
        {"name": "MutedPal", "gameID": 103},
    ])
    p_bn["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p_bn["fire_event"]("PLAYER_LOGIN")
    p_bn["run_timers"](4.0)
    bn_ns = p_bn["ns"]
    bn_tag = bn_ns.MarketTag(bn_ns)
    bn_ns.Transport.ClearQueue(bn_ns.Transport)
    bn_ns.Transport.Mute(bn_ns.Transport, "MutedPal", "test")
    p_bn["deliver_bnet"](101, "AucEzSync", f"S1,{bn_tag},bnA,0,0".encode("latin-1"))
    p_bn["deliver_bnet"](103, "AucEzSync", f"S1,{bn_tag},bnM,0,0".encode("latin-1"))
    bn_ns.Transport.EnqueueBNet(bn_ns.Transport, 101, f"P4,{bn_tag},8,abc,bnA,x", False, "bnA")
    bn_ns.Transport.EnqueueBNet(bn_ns.Transport, 102, f"P4,{bn_tag},8,abc,bnA,y", False, "bnA")
    bn_ns.Transport.Enqueue(bn_ns.Transport, f"P4,{bn_tag},8,abc,bnA,z", p_bn["lua"].table(replyTo="bnA"))
    assert bn_ns.Transport.QueueInfo(bn_ns.Transport).queued == 3
    p_bn["deliver_bnet"](102, "AucEzSync", f"X1,{bn_tag},bnA,1".encode("latin-1"))
    assert bn_ns.Transport.QueueInfo(bn_ns.Transport).queued == 3, "Spoofed BNet X1 from FriendB dropped FriendA's packets!"
    p_bn["deliver_bnet"](103, "AucEzSync", f"X1,{bn_tag},bnA,1".encode("latin-1"))
    assert bn_ns.Transport.QueueInfo(bn_ns.Transport).queued == 3, "Muted BNet X1 dropped FriendA's packets!"
    p_bn["deliver_bnet"](101, "AucEzSync", f"X1,{bn_tag},bnA,1".encode("latin-1"))
    assert bn_ns.Transport.QueueInfo(bn_ns.Transport).queued == 2, "Valid BNet X1 should drop ONLY FriendA's BNet packet!"

    # v1.0.1 audit Finding 4: Closing welcome modal via Escape (direct Hide) persists seenWelcome100 = true
    p_esc = make_peer("EscapeWelcome", now_ts=t_now)
    p_esc["fire_event"]("ADDON_LOADED", "AuctionatorEzSync")
    p_esc["fire_event"]("PLAYER_LOGIN")
    e_ns = p_esc["ns"]
    assert e_ns.db.seenWelcome100 is False
    e_ns.UI.ShowWelcome(e_ns.UI, False)
    assert e_ns.UI.welcomeFrame is not None and e_ns.UI.welcomeFrame.IsShown(e_ns.UI.welcomeFrame) is True
    e_ns.UI.welcomeFrame.Hide(e_ns.UI.welcomeFrame)
    assert e_ns.db.seenWelcome100 is True, "Escape-hide did not persist seenWelcome100!"
    e_ns.UI.ShowWelcome(e_ns.UI, False)
    assert e_ns.UI.welcomeFrame.IsShown(e_ns.UI.welcomeFrame) is False, "Welcome modal re-opened after Escape dismiss!"

    # v1.0.1 audit Finding 5: SetSyncMode falls back to updating mode + firing SETTINGS_CHANGED if modeSetting.SetValue throws
    sc_fired = []
    p_opt["lua"].globals()._py_sc = lambda: sc_fired.append(1)
    p_opt["lua"].execute('AuctionatorEzSync:RegisterCallback("SETTINGS_CHANGED", function() _py_sc() end)')
    o_ns.UI.modeSetting.SetValue = p_opt["lua"].eval('function() error("settings locked") end')
    o_ns.UI.SetSyncMode(o_ns.UI, "off")
    assert o_ns.db.settings.mode == "off" and len(sc_fired) >= 1, "SetSyncMode swallowed error without falling back!"

    print("  OK: X1 auth + parallel slices, ScanFailed resume, F1 supersede, modeSetting sync & linkFlash prune verified!")


def main():
    test_1_codec_fuzz()
    test_2_two_peer_process_scan_presence_and_kpi()
    test_3_auto_probe_fallback()
    test_4_security_and_neutral_ah()
    test_5_ui_smoke()
    test_6_p3_bnet_turbo_and_delta()
    test_7_p4_unified_bitstream()
    test_8_ctl_byte_budget_pacer()
    test_9_multipeer_s1_relay_and_bnet_sync()
    test_10_v07_bnet_probe_cascade_and_3d_globe()
    test_11_audit_fixes()
    test_12_auto_two_way_sync()
    test_13_zero_stutter_async_61k()
    test_14_preserve_real_ah_timestamps()
    test_15_tooltip_age_ah_badge_and_suffix_names()
    test_16_audit_v082_sync_hardening()
    test_17_v100_ui_wisps_and_sync_abort()
    test_18_audit_v100_hardening()
    print("\nALL 18 TESTS PASSED.")


if __name__ == "__main__":
    main()

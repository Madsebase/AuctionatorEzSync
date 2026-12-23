# CurseForge Listing Pack - Auctionator EzSync (Beta)

## Recommended Project Settings

- **Game:** World of Warcraft
- **Flavor / Version:** Forever (`1.60.x`, `Interface: 16001`)
- **Release Channel:** Beta (`v0.7.1-beta`)
- **Primary Category:** Auction & Economy
- **Required Dependency:** Auctionator
- **License:** MIT (switchable to All Rights Reserved if you prefer - see note in chat)
- **Logo (1:1):** `assets/curseforge-logo-400x400.png`
- **Banner (optional image upload):** `assets/curseforge-banner.png`
- **Upload File:** `dist/AuctionatorEzSync.zip`

## Short Summary (96 chars)

```text
Share live Auctionator AH prices automatically with friends and allies on WoW: Forever (Beta).
```

## CurseForge Description (copy-paste ready)

```markdown
**Auctionator EzSync is a beta addon for WoW: Forever that shares live Auctionator AH prices automatically between players.**

When you or a friend scans the Auction House or checks an item, the prices are packed tightly and sent in the background. Everyone else gets those prices straight into their own Auctionator database without running full scans all day.

**Requires:** Auctionator (installed and enabled).

### Why use it?
- **Set it and forget it.** Runs automatically on login. No external desktop app, no account, and no server needed.
- **Fast transfers.** Uses Battle.net first (about 1,400-1,600 items per message), then falls back to a hidden realm channel (about 100-120 items per message) or guild chat if needed.
- **Only sends changes.** Follow-up scans only broadcast items whose prices actually moved by more than 2%.
- **Built for WoW: Forever.** Supports random-enchant `gr:` gear keys and pauses automatically at the neutral Blackwater AH (Booty Bay, Gadgetzan, Everlook).
- **Safe against trolls and disconnects.** Requires two agreeing allies before accepting extreme 4x price swings, mutes repeat bad senders for 24 hours, and paces messages strictly inside Blizzard's safe limits.

### Simple UI (`/ezsync`)
- **Mode buttons:** Pick **Auto** (recommended), **BNet**, **Guild**, or **Off**.
- **Leyline Web:** A lightweight rotating 3D globe showing online allies and live price transfers.
- **Live Feed & Ledger:** See who is online, what was just received, and your scan totals.

### Beta note
This addon is in **beta**. If you hit a disconnect, a weird price, or a sync issue, please report it on GitHub with the output of `/ezsync status`.

### Quick commands
- `/ezsync` - Open or close the window
- `/ezsync sync` - Request missing prices from allies
- `/ezsync push` - Share today's local scan
- `/ezsync share auto|bnet|guild|off` - Change transport mode
```

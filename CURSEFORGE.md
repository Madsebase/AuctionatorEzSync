# CurseForge Listing Pack – Auctionator EzSync

## Recommended Project Settings

- **Project ID:** `1898249`
- **Game:** World of Warcraft
- **Flavor / Version:** Forever (`1.60.1`, `1.60.2`)
- **Release Channel:** Release (`v1.0.0`)
- **Primary Category:** Auction & Economy
- **Required Dependency:** Auctionator (`6124`)
- **License:** MIT
- **Logo (1:1):** `assets/curseforge-logo-400x400.png`
- **Media Gallery Images:** `curseforge-banner.png`, `cf-how-it-works.png`, `cf-why-download.png`, `cf-globe-showcase.png`

## Short Summary (87 chars)

```text
Share live Auctionator AH prices automatically with friends and allies on WoW: Forever.
```

## CurseForge Description (copy-paste ready, Markdown)

```markdown
![Auctionator EzSync](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/curseforge-banner.png)

## Fresh Auction House prices, shared live between online players

Stop running full AH scans all day to keep tooltips current. **Auctionator EzSync** syncs Auctionator prices **live between online players** on **WoW: Forever**. One person scans, and everyone else gets the updated prices written straight into their own Auctionator database in the background.

Two-way automatic sync handles everything once you log in – peers compare compact digests on login, when friends come online, and every 5 minutes in the background, transferring only what changed (over 1,500 items per Battle.net packet).

**Requires:** [Auctionator](https://www.curseforge.com/wow/addons/auctionator) | **Version:** `v1.0.0`

![How Auctionator EzSync Works](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/cf-how-it-works.png)

![Why Install Auctionator EzSync](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/cf-why-download.png)

![3D Arcane Globe](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/cf-globe-showcase.png)

## What's inside
- **Live Database Validity pill (Auction House & `/aez`):** Check at a glance whether your database is *Fresh* (< 2h), *Aging* (2h–6h), or *Stale*, with 2-hour fresh coverage and synced totals in **Price Stats**.
- **Standard draggable Minimap button:** Shows your freshness dot directly on the minimap and works cleanly with minimap button managers. Left-click to open `/aez`, shift-click to sync now, or right-click for Options.
- **Native Blizzard Options:** Configure the minimap button, Auction House pill, exact tooltip price ages, sync network mode, full-scan chat alerts, and debug logging under `Escape -> Options -> AddOns -> Auctionator EzSync` (or click the cogwheel in `/aez`).
- **3D Sync Globe:** Watch online allies as stable, session-colored glowing stars linked by matching colored lines and subtle constellation filaments. Click any ally to request newer prices.
- **Smart Full Scan handling:** Starting or finishing a local Full Scan automatically cancels older queued sync packets from allies so your fresh prices are never overwritten by stale transfers.

## Quick start
1. Install **Auctionator** and **Auctionator EzSync**.
2. Log in. Sync starts automatically in **Auto** mode (Battle.net first, then a hidden realm channel, then guild chat).
3. Follow the quick 3-step welcome guide, or type `/aez` to open the **Sync Globe**, **Live Activity**, and **Price Stats**.

## Commands
- `/ezsync` (or `/aez`) – Open or close the window
- `/ezsync options` – Open Blizzard AddOns Options
- `/ezsync help` – Re-open the 3-step welcome guide
- `/ezsync sync` – Pull missing prices from online allies now
- `/ezsync push` – Broadcast today's local scan
- `/ezsync share auto|bnet|guild|off` – Switch transport mode
- `/ezsync status` – Print active channel, encoding, and counters

## Support and feedback
No external app, account, or server needed – everything runs inside Blizzard's standard addon APIs. If you hit a disconnect, a weird price, or a sync issue, report it on [GitHub Issues](https://github.com/Madsebase/AuctionatorEzSync/issues) with your `/ezsync status` output.
```

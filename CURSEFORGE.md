# CurseForge Listing Pack - Auctionator EzSync (Beta)

## Recommended Project Settings

- **Project ID:** `1898249`
- **Game:** World of Warcraft
- **Flavor / Version:** Forever (`1.60.1`, `1.60.2`)
- **Release Channel:** Beta (`v0.7.5-beta.1`)
- **Primary Category:** Auction & Economy
- **Required Dependency:** Auctionator (`6124`)
- **License:** MIT
- **Logo (1:1):** `assets/curseforge-logo-400x400.png`
- **Media Gallery Images:** `curseforge-banner.png`, `cf-how-it-works.png`, `cf-why-download.png`, `cf-globe-showcase.png`

## Short Summary (96 chars)

```text
Share live Auctionator AH prices automatically with friends and allies on WoW: Forever (Beta).
```

## CurseForge Description (copy-paste ready, Markdown)

```markdown
![Auctionator EzSync](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/curseforge-banner.png)

## Fresh Auction House prices, shared live between online players

Stop running full AH scans all day to keep tooltips current. **Auctionator EzSync** syncs Auctionator prices **live between online players** on **WoW: Forever**. One person scans, and everyone else gets the updated prices written straight into their own Auctionator database in the background.

Two-way automatic sync handles everything once you log in - peers compare compact 32-slice digests on login, when friends come online, and every 5 minutes in the background, transferring only what changed (over 1,500 items per Battle.net packet).

**Requires:** [Auctionator](https://www.curseforge.com/wow/addons/auctionator) | **Status:** Beta (`v0.7.5`)

![How Auctionator EzSync Works](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/cf-how-it-works.png)

![Why Install Auctionator EzSync](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/cf-why-download.png)

![3D Arcane Globe](https://raw.githubusercontent.com/Madsebase/AuctionatorEzSync/main/assets/cf-globe-showcase.png)

## Quick start
1. Install **Auctionator** and **Auctionator EzSync**.
2. Log in. Sync starts automatically in **Auto** mode (Battle.net first, then a hidden realm channel, then guild chat).
3. Type `/ezsync` to open the **3D Brass Armillary Globe**, **Live Feed**, and **Ledger & KPIs** - or pick **Auto / BNet / Guild / Off**.

## Commands
- `/ezsync` (or `/aez`) - Open or close the window
- `/ezsync sync` - Pull missing prices from online allies now
- `/ezsync push` - Broadcast today's local scan
- `/ezsync share auto|bnet|guild|off` - Switch transport mode
- `/ezsync status` - Print active channel, encoding, and counters

## Beta testing
No external app, account, or server needed - everything runs inside Blizzard's standard addon APIs. If you hit a disconnect, a weird price, or a sync issue, report it on [GitHub Issues](https://github.com/Madsebase/AuctionatorEzSync/issues) with your `/ezsync status` output.
```

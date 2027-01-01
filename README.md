![Auctionator EzSync Banner](assets/curseforge-banner.png)

# Auctionator EzSync

Auctionator EzSync shares live Auctionator Auction House prices between players on **WoW: Forever** (`Interface: 16001, 16002`). When one person scans the AH or checks an item, everyone else using the addon gets those prices written directly into their own Auctionator database in the background.

Requires **[Auctionator](https://www.curseforge.com/wow/addons/auctionator)** (`v1.0.0`).

![How Auctionator EzSync Works](assets/cf-how-it-works.png)

![Why Install Auctionator EzSync](assets/cf-why-download.png)

![3D Arcane Globe](assets/cf-globe-showcase.png)

## How it works

You do not need an external app, a server, or manual import strings to keep prices fresh.

1. Auctionator finishes a full scan or single-item price check.
2. Auctionator EzSync compares the new prices against what it already sent and packs only the changes (about 100-120 items per hidden channel message, or about 1,400-1,600 items per Battle.net message).
3. It sends automatically over **Battle.net first**, then falls back to a **hidden realm channel**, and then **guild chat** if custom channels are blocked or unavailable.
4. Receivers verify the packet and write the prices straight into Auctionator.

All packets stay inside documented Blizzard addon APIs (`C_BattleNet.SendGameData` and `C_ChatInfo.SendAddonMessage`) with ChatThrottleLib-grade pacing so nobody gets disconnected.

## Features

- **Automatic sync:** Joins and syncs on login with Battle.net -> Realm -> Guild fallback. No manual encoding toggles or channel picking needed.
- **High-density `P4` packing:** Groups WoW: Forever random-enchant gear (`gr:<id>:<suffix>`) by base item ID, adapts bit width per packet, and uses 8-bit escaping with silent Base91 fallback if a channel strips high bytes.
- **Delta-only updates:** Rescans only broadcast items that actually moved more than 2%.
- **Safety guards:** Pauses automatically at the neutral Blackwater AH (Booty Bay, Gadgetzan, Everlook), checks suspicious 4x price outliers for agreement between two distinct senders before accepting them, mutes repeat bad senders for 24 hours, and drops to half speed below 20 FPS.
- **UI (`/aez` or `/ezsync`):** Movable, resizable, and scalable window with a live Database Validity pill, Options cogwheel, `?` guide button, and three tabs:
  - **Sync Globe:** A lightweight rotating 3D globe with the Auctionator EzSync scales coin at the center, session-locked glowing star nodes and matching colored lines for each online ally, and subtle constellation links (capped at 20 Hz). Drag to spin, click an ally to sync.
  - **Live Activity:** Online peers, queue progress bar, and live activity log.
  - **Price Stats:** Database health, fresh 2-hour price coverage bar, lifetime sent/received totals, latest full scan and recent sync summaries, and recent incoming prices with coin icons.
- **Minimap button & native Blizzard Options:** Standard draggable minimap button (LibDBIcon-compatible) with a live freshness status dot, plus full settings under `Escape -> Options -> AddOns -> Auctionator EzSync` (minimap toggle, AH status pill, exact tooltip price age, sync network mode, full-scan chat alerts, and debug logging).
- **Backup export/import:** Clipboard `!AEZ1:` snapshot export with checksum for sharing prices outside the game.

## Installation

1. Make sure **Auctionator** is installed and enabled.
2. Download the latest zip from Releases (or CurseForge).
3. Extract the `AuctionatorEzSync` folder into `World of Warcraft\_forever_\Interface\AddOns\`.
4. Launch the game or run `/reload`.

## Commands

- `/ezsync` (or `/aez`) – Toggle the window.
- `/ezsync options` – Open the native Blizzard AddOns Options panel.
- `/ezsync help` – Re-open the 3-step welcome walkthrough.
- `/ezsync share auto|bnet|guild|off` – Switch priority mode (`auto` is default).
- `/ezsync sync` – Pull missing prices from online allies now.
- `/ezsync push` – Broadcast today's scanned prices manually.
- `/ezsync export` – Open the `!AEZ1:` snapshot export/import box.
- `/ezsync status` – Print current mode, channel, encoding, and counters.
- `/ezsync scale <0.7–1.5>` / `/ezsync resetui` – Adjust or reset window layout.

## Feedback and issues

Open an issue on GitHub with your `/ezsync status` output if something breaks or looks off.

## License

MIT License. See [LICENSE](LICENSE).

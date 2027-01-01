# Changelog

## v1.0.0

### New Features
- **Added a standard draggable Minimap button:** Check database freshness at a glance with a live status dot, left-click to open `/aez`, shift-click to pull missing prices right away, or right-click to open Options – built on standard minimap button support so it works cleanly with minimap button managers.
- **Added native Blizzard AddOns Options (`Escape -> Options -> AddOns -> Auctionator EzSync`):** Toggle the minimap button, Auction House status pill, exact tooltip price ages, sync network mode, full-scan chat alerts, and debug logging in one place, plus a new top-right cogwheel button inside `/aez` that opens it directly.
- **Added a one-time 3-step welcome walkthrough:** New and upgrading players get a short guided tour of the addon, its database freshness indicators, and the minimap button (which you can keep or hide right away, and re-open anytime via the `?` button or `/aez help`).
- **Added a live Database Validity pill to the `/aez` top bar and upgraded Price Stats:** See your database health (*Fresh*, *Aging*, or *Stale*), 2-hour fresh price coverage bar, and synced totals anywhere in the world – matching the Auction House pill.

### Improvements
- **Improved the 3D Sync Globe:** Replaced the center icon with the Auctionator EzSync scales coin, removed the rotating brass cage bars for a clearer view, gave each online ally a stable spot and a session-locked glowing star color with matching colored connection lines, and added subtle constellation lines between nearby allies.
- **Improved Full Scan syncing mid-transfer:** Starting or finishing a local Full Scan now automatically tells online allies to stop sending older queued price packets for your previous request, preventing wasted traffic and stale overwrites (and automatically resumes syncing if your Full Scan is cancelled or fails).
- **Improved the `/aez` toolbar:** Replaced the `- / +` scale buttons with the Options cogwheel and `?` guide button (you can still resize by dragging the bottom-right corner or with `/ezsync scale`).

### Bug Fixes
- **Fixed a bug where** players on the Sync Globe could jump or swap places whenever heartbeats or new price packets arrived.
- **Fixed a bug where** older queued sync bursts could keep arriving after you finished a fresher Full Scan, or where an unrelated player on the hidden channel could cancel someone else's active sync request.
- **Fixed a bug where** changing the sync network mode from the `/aez` toolbar or `/ezsync share` could drift out of sync with the Blizzard Options dropdown.

### Update Notes
- Run `/reload` (or restart World of Warcraft) after updating so the new minimap button, Blizzard Options panel, Sync Globe refresh, and welcome guide load cleanly.

## v0.8.3

### New Features
- **Added a Fresh Prices (2h) counter to the Auction House badge tooltip:** Hovering the EzSync badge now shows how many unique prices in your database were scanned or synced within the last 2 hours (and how many came from other players), so you can tell at a glance how fresh your prices actually are.
- **Added live Full Scan size and freshness sharing:** When someone finishes a Full Scan – even if only a handful of prices changed – the real scan size and scan time are shared alongside the prices over both Battle.net and the hidden channel, keeping your Auction House badge, **Fresh Prices (2h)** counter, and **Price Stats** scan card accurate and in sync.

### Improvements
- **Improved Auction House badge placement around other addons:** The badge now automatically slides left around other addons' title-bar buttons (or moves beside the Auction House portrait if the right side is crowded), so it stays visible alongside other Auction House addons.
- **Improved synced Full Scan tracking across multiple players:** Receiving a Full Scan split across several online allies on the hidden channel now combines all their pieces together to update your Full DB Scan timestamp, instead of resetting when a different player sends the next chunk.
- **Improved the Price Stats scan card:** Renamed **Latest Local Scan** to **Latest Full Scan** and updated it to display your newest synced Full Scan (with item count and timestamp) whenever a friend's scan is fresher than your own.
- **Improved exact Auction Age tooltips across midnight:** Items scanned shortly before midnight (for example, at 23:45 and viewed at 00:30) now keep showing exact minutes and hours (such as *45m ago*) instead of jumping straight to *1 days*, while still falling back to days once a scan passes 24 hours.

### Bug Fixes
- **Fixed a bug where** running a Full Scan in-game could be counted twice on the **Full Scans** card when Auctionator finished before EzSync's background scan pass completed.
- **Fixed a bug where** receiving a synced Full Scan on a large Auctionator database (20k+ historical items) could fail to update your Auction House freshness badge.

### Update Notes
- Run `/reload` (or restart World of Warcraft) after updating so the new **Fresh Prices (2h)** counter, automatic Auction House badge positioning, and improved Full Scan sharing take effect.

## v0.8.2

### New Features
- **Added an EzSync freshness badge inside the Auction House window** showing how old your full database scan is (color-coded green under 2 hours, yellow for 2–6 hours, red over 6 hours) so you know right away whether you need to run a Full Scan – hover it to see full scan age, latest sync time, status, and online allies, or click it to open Auctionator EzSync.
- **Added exact Auction Age on item tooltips:** For items scanned today, Auctionator's tooltip *Auction Age* line now shows the real time since the item was scanned (such as *14m ago* or *2h 10m ago*) instead of *0 days*, while respecting Auctionator's own tooltip toggle and falling back to days for older scans.

### Improvements
- **Changed random-enchant labels on Price Stats to show real names:** Items in **Latest Received Prices** now show readable WoW: Forever suffix names (such as *of the Whale* or *of Frozen Wrath*) instead of raw `[gr:XX]` tags, making it clear why different rolls of the same base item vary widely in price – with zero slowdown to syncing.

### Bug Fixes
- **Fixed a bug where** background price-import addons running at login (or via slash commands at the Auction House) and partial Shopping searches could overwrite your Full DB Scan timestamp or trigger false price broadcasts – your Auction House freshness badge and scan stats now always reflect your real Full Scan.
- **Fixed a bug where** older database prices without a verified scan time could still be shared as 30 minutes old, and where partial incoming updates could make the whole Auction House database look freshly scanned.
- **Fixed a bug where** fresh single-item prices packed alongside an older Full Scan could inherit the older timestamp, and where slow Incremental Full Scans (over 2 minutes) or alt characters on other realms could show incorrect scan times.
- **Fixed a bug where** repeat sync checks every 5 minutes could re-send unchanged prices, hidden-channel requests from strangers could also send duplicate bursts to your Battle.net friends, and throttled channel packets could be dropped without retrying.
- **Fixed a bug where** opening a Neutral Auction House could miss the pause check, loading before Auctionator could skip hooking your database, combat could waste channel-reordering attempts, and manual clipboard imports could be blocked or muted by outlier protection.

### Update Notes
- Run `/reload` (or restart World of Warcraft) after updating so the Auction House freshness badge, exact tooltip ages, and cleaner background syncing take effect.

## v0.8.1

### Bug Fixes
- **Fixed a bug where** the hidden addon channel could still claim `/1` instead of General chat after a slow loading screen or on an existing setup – the addon now waits for General and Trade to join first and automatically moves its hidden channel below them if it ever lands ahead of your zone channels.

### Update Notes
- Run `/reload` after updating so the hidden channel automatically moves below General and Trade if it was previously sitting in `/1`.

## v0.8.0

### New Features
- **Added a Recent Syncs card on Price Stats** so you can see your latest incoming and outgoing price transfers at a glance – complete with timestamps, player names, item counts, and connection type – instead of having to dig through the live log.
- **Added latest data timestamps per player:** The **Online Allies** list and hovering a player on the **Sync Globe** now show the exact time you last received prices from each person, making it easy to tell whose prices are fresh.
- **Added a persistent Last Sync timestamp in the top status bar and `/ezsync status`:** You can now see when your last sync happened right at the top of the addon window (across all tabs) and in `/ezsync status`, and it stays remembered across `/reload`.

### Improvements
- **Improved performance on large Auctionator databases (zero frame stutters):** Heavy background work – checking your database, packing updates, running full scans, and saving incoming prices – is now spread gently across frames instead of running all at once, eliminating the brief freezes and CPU spikes on 60k+ item databases.
- **Improved background sync efficiency:** Unchanged databases are now remembered instead of being re-scanned every 5 minutes, and incoming sync checks skip sorting and scanning when you and your friends are already up to date.
- **Improved window and Export responsiveness:** Opening **Export** no longer scans past its safe item cap, clicking **Share Now** now shows *"Preparing..."* while your prices are being packed, only the tab you are viewing redraws each second, and incoming sync bursts no longer re-count your whole Auctionator database on every packet.
- **Changed the addon wording to plain English:** Replaced technical labels and abbreviations (*TX/RX*, *pkts*, *Push DB*, *Ledger & KPIs*, *BNet*, *8bit*, and internal realm tags) with clear labels (**Sync Globe**, **Live Activity**, **Price Stats**, **Share Now**, **Activity Log**, and **Battle.net**) so the window makes sense at a glance.
- **Improved single-ally syncing on the Sync Globe:** Clicking one player on the globe now requests a sync directly from that player instead of pinging everyone on your friends list.
- **Improved Battle.net friend discovery across WoW: Forever builds:** Friends on other versions of World of Warcraft are still skipped without accidentally dropping Forever friends if Blizzard changes the Forever client identifier across patches.

### Bug Fixes
- **Fixed a bug where** shared items could lose their original Auction House scan time when inserted into another player's database, reloaded, or passed across midnight – every item (from both full scans and single-item searches) now keeps the time it was actually scanned off the Auction House so older relayed prices never look fresh or overwrite newer local scans after a `/reload`.
- **Fixed a bug where** fast multi-packet Battle.net transfers could cancel an earlier packet while it was still saving, silently losing prices from the burst.
- **Fixed a bug where** one Battle.net friend logging off mid-transfer could jam the Battle.net queue and block every other friend behind them until you clicked **Stop** or reloaded.
- **Fixed a bug where** a Battle.net friend who was also on the hidden channel showed up twice in **Online Allies** and on the globe, causing your addon to send the same prices twice over both Battle.net and the slower channel.
- **Fixed a bug where** a full Auctionator scan could broadcast items twice – once through single-item price checks while Auctionator was still saving the scan, and again when the full scan finished.
- **Fixed a bug where** clicking **Share Now** hours after an older scan could stamp those stale prices as brand new and overwrite a friend's fresher prices.
- **Fixed a bug where** switching to **Guild** or **Off** left old packets queued (or still sending over Battle.net) instead of stopping immediately.
- **Fixed a bug where** peer icons near the back of the rotating **Sync Globe** drifted away from the ends of their connecting lines.
- **Fixed a bug where** the **Sync Globe** footer still said *"Awaiting allies on Off... Drag globe to spin or click Ping Allies."* when price sharing was turned off – it now clearly states when sharing is off, paused, or has no guild, hides stale ally dots while off, and disables **Ping Allies** until sharing is turned back on.
- **Fixed a bug where** joining or reordering channels during restricted combat, PvP, or dungeon moments could throw chat errors, muted players could still send updates over Battle.net, and repeat sync requests on the hidden channel could skip their cooldown on larger updates.

### Update Notes
- Run `/reload` (or restart World of Warcraft) after updating so the new timestamp tracking and smoother background sync take effect cleanly.

## v0.7.6

### Bug Fixes
- **Fixed a bug where** reordering your chat channels in-game could make the addon try to post into General chat instead of its own hidden channel – you can now freely drag the addon channel wherever you want in your channel list.

### Improvements
- **Changed the addon channel to join a few seconds after login** so default zone channels (such as General and Trade) keep the top slots and the addon channel lands neatly at the bottom of your list.

## v0.7.5

### Improvements
- **Improved automatic price sharing:** Friends and allies now exchange only the prices that differ after login, when new players come online, and every 5 minutes in the background – no manual **Push DB** click needed.
- **Improved Battle.net friend discovery:** Friends playing other versions of World of Warcraft are now skipped, and looking for new addon users no longer slows down active price transfers.
- **Improved Export safety:** **Export** now copies only today's scanned prices with a safe size limit so exporting from a very large Auctionator database does not freeze your game.
- **Improved stats tracking across characters:** Lifetime totals and recent scan stats are now kept separate per realm and faction instead of mixing together.

### Bug Fixes
- **Fixed a bug where** another player with a fast system clock could overwrite your own fresh Auction House scan.
- **Fixed a bug where** Battle.net packets sent during a session were not counted on the **Live Feed** packets card.
- **Fixed a bug where** long character surnames could overlap columns in the **Ledger & KPIs** tab or spill outside summary cards at smaller window sizes.
- **Fixed a bug where** a slow loading screen could leave a Battle.net friend stuck on the slower backup encoding for the rest of the session.

# Changelog

## Unreleased

### New Features
- **Added latest data timestamps per player:** The **Online Allies** list and the globe tooltip now show the exact time of the most recent prices received from each person.
- **Added a Recent Syncs card on Price Stats:** See the latest incoming and outgoing price syncs at a glance, grouped cleanly with timestamps, player names, item counts, and connection type.
- **Added most recent sync time in the status bar and `/ezsync status`:** You can now see when the last sync happened right in the top bar, in `/ezsync status`, and after reloading your UI.

### Improvements
- **Eliminated frame stutters on large databases:** Heavy background work (checking your database, preparing updates, and saving incoming prices) is now spread gently across frames instead of running all at once, removing the sharp CPU spikes on 60k+ item databases.
- **Improved background checks:** Unchanged databases are remembered instead of being re-scanned every few minutes.
- **Smoother scans and open window:** Large Auctionator full scans and **Export** no longer freeze your game, **Share Now** shows *Preparing...* while getting prices ready, only the open tab updates each second, and background sync checks skip sorting when players are already up to date.
- **Single-player sync on the globe:** Clicking an ally on the **Sync Globe** now syncs with that player instead of pinging everyone on your friends list.
- **Simplified wording across the addon window:** Replaced technical labels and abbreviations (such as *TX/RX*, *pkts*, *Push DB*, *Ledger & KPIs*, and internal realm tags) with plain, readable labels (**Sync Globe**, **Live Activity**, **Price Stats**, **Share Now**, **Activity Log**, and **Battle.net**).

### Bug Fixes
- **Fixed a bug where** shared items could lose their original Auction House scan time when received, reloaded, or passed across midnight – every item now keeps the time it was actually scanned, and older relayed prices cannot overwrite newer local scans after a reload.
- **Fixed a bug where** a full scan could send items twice through single-item updates while Auctionator finished saving the scan.
- **Fixed a bug where** fast multi-packet Battle.net transfers could drop earlier packets and lose prices.
- **Fixed a bug where** one Battle.net friend logging off mid-transfer could block every other friend behind them in the queue.
- **Fixed a bug where** Battle.net friends also in the hidden channel appeared twice and received duplicate updates.
- **Fixed a bug where** clicking **Share Now** on an older scan could stamp stale prices as brand new.
- **Fixed a bug where** switching to **Guild** or **Off** left old packets queued instead of stopping right away.
- **Fixed a bug where** peer medallions on the back of the 3D globe drifted away from their connecting lines.
- **Fixed a bug where** joining or reordering channels during restricted combat or dungeon moments could trigger chat errors, and muted players could still send updates over Battle.net.
- **Fixed a bug where** the 3D globe footer showed *"Awaiting allies on Off... Drag globe to spin or click Ping Allies."* when price sharing was turned off – it now clearly states that price sharing is turned off (and shows clear status messages when paused or not in a guild), hides old peer dots while off, and disables **Ping Allies** until sharing is turned back on.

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

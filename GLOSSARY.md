# Better AH

An auction house addon for World of Warcraft: Forever that scans, prices, posts, snipes and works out crafting and disenchant profit across all of a player's characters.

## Markets and prices

**Market**:
One auction house's listings, identified by realm, ruleset and faction. In Forever the realm part is empty and the neutral auction houses count as faction "Neutral" (ADR 0005). Prices from one market never mix with another's.
_Avoid_: server, realm (on their own)

**Scan**:
One pass that records the listings currently on a market's auction house.
_Avoid_: query, pull

**Listing**:
One auction seen in a scan: an item, a stack size, a buyout and its seller.
_Avoid_: auction (when meaning someone else's), entry

**Price database**:
The stored history of scans per market, and everything derived from it. It can also take in imported prices.
_Avoid_: AuctionDB, cache

**Market value**:
An item's typical price on a market: the average of the cheapest part of each scan's listings, leaving out troll prices far below the rest, smoothed over 14 days (UTC days).
_Avoid_: DBMarket, average price, AH price

**Profit now**:
What selling units right now makes: posting them 1 copper under the cheapest listing of a scan or lookup under an hour old, after the 5% auction house cut, less what they cost. Without such a listing, market value stands in and the profit is marked "est." (Outlook, #467).
_Avoid_: Profit if sold, profit (on its own), expected profit

**Profit at best times**:
What buying an item in its cheapest 3 hours of the week and selling it 1 copper under the usual cheapest listing in its best 3 hours to sell makes, after the 5% cut (#467). Uses the companion's usual lowest prices in those hours.
Shown on the tooltip, Investments and Crafting; not on Post, where the stack is already bought (#506).
_Avoid_: expected profit, flip profit

**If sold** (Post):
What one of your units makes if it sells 1 copper under the usual cheapest listing in its best 3 hours, after the
5% cut, less what you paid (a purchase through Better AH, or the snipe cost) (#506). For sniped mats the snipe
target sum shows it for the whole stack, against the same target ("If sold Thu 00:00 instead"); otherwise the Best
time to sell chart shows it per unit (#513).

**Outlook**:
One item's profit and timing, worked out once for every screen: Profit now, its best sell and buy windows and days, how now compares, and the profit of buying and selling at those times (#467).
_Avoid_: forecast, prediction

**Sell times**:
When an item sells best on a market, by weekday and hour: estimated sales, typical price, min price and supply over a rolling 30 days, from Blizzard's hourly export (ADR 0006). Sales are estimated, since the export has no sales: a listing gone before its time ran out counts as sold.
_Avoid_: best time (on its own), sales history

**Best days**:
The weekdays the whole market sells for most, and the ones to avoid, from every item's daily lowest listed price
with the trend removed, pooled over items (#534). Herbs get their own when they differ. Not per item: no single
item has enough weeks of data to pick its own day.
_Avoid_: best day (of one item)

**Companion app**:
`better-ah-companion`, the Rust app outside the game that collects sell times on GitHub Actions and syncs them to the addon (ADR 0006).
_Avoid_: desktop app, helper

## Selling

**Floor price**:
The lowest price you are willing to sell an item for. Defaults to 80% of market value (for a disenchant
material, the floor rule for all mats), raised to the break-even when what you paid is higher (#547).
_Avoid_: minimum price, min

**Break-even**:
The least price per unit that gets back what you paid after the auction house's 5% cut (what you paid ÷ 0.95).
The deposit isn't in it: the auction house returns it with the sale.

**Undercut**:
Listing 1 copper below the cheapest competing listing (one that isn't yours). With no competing listing, the item is listed at its market value.

**Posting profile**:
The optional post limit ("Post at most") and duration remembered for an item. Without one, an item posts
everything in your bags for the default duration.
_Avoid_: operation, group settings

**Default duration**:
How long an item without its own duration in a posting profile is posted for. 24 hours until you pick 2 or 8
hours on the Settings view.

**Post limit**:
The most of an item to have listed on the auction house at once ("Post at most"); the rest stay in your bags.
Units that sell, expire or are cancelled make room again (#364).
Empty means everything. A commodity posts as one listing of any size; other items post one auction per bag stack.
_Avoid_: stack size

**Post queue**:
The items in your bags that are ready to be posted right now.

**Essence swap**:
Combining three lesser essences into one greater, or splitting a greater into three lesser, before posting.
Post compares both at the prices it would post each form at and says when converting earns more (#234).
_Avoid_: merge

**My auctions**:
The view of every auction you have up on this character, where you also cancel them. It was called Cancel.

**Price check**:
A search of each item you have up, once, in the My auctions view, that finds the auctions that have been
undercut. It is what the spec called the cancel scan.
_Avoid_: cancel scan

## Buying

**Deal**:
A listing whose buyout is far enough below its value to be worth buying.
_Avoid_: snipe (as a noun), bargain

**Buy order**:
An item to buy cheapest first, up to a max price each, a quantity and a budget. It is Filled when the quantity or budget is reached.
_Avoid_: shopping list

**Item snipe**:
One item (exactly the item key you viewed in Browse, suffix included) watched on the auction house, with a max:
a fixed price, a % of market value, or any price. Its listings at or under max are offered to buy one at a
time. An optional buy-at-most count makes it Done. Stackable items use a Buy order instead.
_Avoid_: watch list, shopping list

**Disenchant value**:
The expected sale value of the materials an item gives when disenchanted, averaged over all possible outcomes.
_Avoid_: DE price, destroy value

**Disenchant target**:
A rule for flagging disenchant deals: a minimum net profit in gold, a minimum profit percent, or both.
Its worth prices each material at the lower of its market value and the latest scan's cheapest listing
(from the last 24 hours), so max prices drop as soon as a material crashes.

**Net profit**:
What you actually earn: the sale value minus the 5% auction house cut and expected deposits, minus what you paid.
_Avoid_: margin, gross profit

**Earned**:
Net profit already made, as the Ledger and Disenchant Results show it (#474), so past profit never reads as a
forecast like **Profit now**. Results' Earned also counts mats still held or used at market value, and calls
its mats' sale value **Sales**. The desktop dashboard uses the same word.
_Avoid_: profit (for past results)

## Characters and crafting

**Character record**:
What Better AH remembers about one of your characters: bags, bank, auctions and known recipes.
_Avoid_: alt data, profile

**Known recipe**:
A recipe one of your characters has learned, read from that character's profession window.

**Crafting profit**:
The net profit of crafting a known recipe: the crafted item's sale value minus what its reagents cost. Reagents
cost their vendor price or cheapest listing; the craft sells as **Profit now** prices it (1c under a listing under
an hour old, else market value, est.), or at its disenchant value when that is more (#473). Crafting also shows
**Profit at best times** per craft.

## Mail

**Mailbox window**:
Better AH's own window at a mailbox, separate from the Better AH auction house window. It replaces Blizzard's mail frame unless that is turned off in Settings.
_Avoid_: mail frame (that is Blizzard's), mail view

**Mail kind**:
What a mail is, from the player's point of view: Sold, Bought, Outbid, Cancelled, Expired, Other (player mail), Letter (player mail with text, or from a Game Master) or COD (pay on delivery).
_Avoid_: mail type, category

**Send rule**:
A saved choice of what Send all mails to one of your characters: one item, a disenchant group (all enchanting mats, dusts, essences or shards) or an item type, a recipient, and how many of each item to keep in the bags. The most specific rule wins: an item, then a disenchant group, then a type. Rules never move gold. Saved per account.
_Avoid_: mail operation, mail group

**Send all**:
The Send tab's button that sends what every send rule matches in your bags right now, in mails of up to 12 stacks with one recipient each, one mail at a time, then reports what went out.
_Avoid_: mail all, auto mail

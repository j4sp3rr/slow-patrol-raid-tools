# 1.2.2

- A tank order saved on an earlier raid night no longer replaces tonight's turns from the website
- The loot vote no longer looks answered before you press: the answers are amber until you do, then it says your answer was sent
- The vote names the choice on your wish list in words (**Wish list: Major.**); the white edge and the words "your list" on the button are gone
- Ask tanks asks first when the loaded groups are of another night
- **Copy for the website** in Tank order shows its box also when the main window is closed

# 1.2.1

**Recruit**
- With the groups from the website pasted (Groups, Copy for the addon), Recruit works out who is missing in your group and shows who can fill those places, best first
- Switch **Any damage dealer**: take melee or ranged for a missing damage dealer
- With two raids, the list at the top right picks Raid 1 or Raid 2

**Boss bar**
- On a boss with one tank you can change who it is: the tank is a button, on the Boss bar, the Bosses page and in Tank order. That boss then follows the new tank, assignments and all. **All bosses** and **Ask tanks** leave these bosses alone. It needs groups copied from the website after this version
- The bar can no longer be dragged so small that your own lines or the boss notes are cut off: it keeps all your lines and four lines of notes in view. The mouse wheel moves through the notes by whole lines

**Buffs**
- Your assignment window shows the buffs for the boss under **YOU CAST** (your blessings, aura, totems, curse) and **YOU GET** (which blessings and auras, and from whom). **Hide buffs** folds them away
- What a boss changes says **here**, and on the next boss **back to**. Officers see the same lines on the Boss bar
- Raiders need this version to see them. Older versions keep the chat line
- The Buffs page has **Post again**: the buff lines go to raid chat once more

**Raid night**
- No EP tick after 23:00 Amsterdam time, whatever time zone your PC is in. At 23:05 the question is **Has the raid ended?** with **Not yet** and **Ended**; bosses killed later still count. Without an answer the night closes at 23:35; **Not yet** or a later boss keeps it open for 30 minutes more
- A boss your raid killed up to 2 hours before the start counts too
- A tick after 23:00 that an officer on an older version gave does not count
- After **Ended** the question **Did you clear everything?** follows, also while items are still open; they stay under Now. When every boss is dead there is no question, and the chat line says so

**Loot**
- Shards, the owl statuette and other things nobody can wear are voted on with **Roll** or **Pass**: the highest roll wins, for 0 GP. No price to type
- Raid control has a box **Roll or Pass** for any item not put up yet. It is remembered for that item; a price typed beside it no longer changes the kind
- Officers share these ticks: set or taken off, the others have it at once, or when they next log in. **Copy for the website** takes them to the site, and the site's text brings them back
- A tie that is rolled again shows on the winner cards as the **reroll** with its numbers. A card says one roll beats another only when it really is higher

**Fixes**
- Once you import the groups of a new raid, Overview and the tab Night show that raid, not the last one, also a few hours after the last one once you are out of the raid group; the last raid stays one click away on Overview
- The addon's own tooltips stay on the screen
- Typing a price, a vote time or an item in Raid control while a vote runs no longer loses the cursor
- What the one holding the loot keeps (their own win, for the guild bank, to disenchant) no longer stays on Now: it goes to Done at once, where Undo or **Back** puts a slip right
- The vote time adds up only for items put up together with Put up all. An item put up by itself gets the set time, however many votes are running

# 1.2.0

**Wish lists**
- Your list from the website: on Your page press Copy for the addon, then in the game `/sp`, Import, Ctrl+V. In a raid with an officer it comes by itself
- At a vote the answer on your list has a white edge and the words "your list", and an item's tooltip says your choice. Nothing is pressed for you
- Loot masters: a closed vote shows the column List, and ≠ marks an answer above that list
- Officers: the tab Raid night says when the lists were read and for whom there is none
- Import is there for everybody. A raider's takes only their own list
- See your own list in the game: page Loot, **Show my list** (to read; you change it on the website)
- New Tutorial steps show all of it

**Fixes**
- A score line that cannot be read in the Pug helper's answer no longer refuses the whole text

Restart the game after updating: `/reload` alone does not bring in the new files.

# 1.1.2

**A calmer menu**
- The pages are Overview (was Tonight), Loot, Bosses, Recruit, Tutorial (was Learn; `/sp tutorial`), Options and Import
- Options is one page, its parts in a row at the top
- The Boss bar has the same corner grip as the other windows: drag it wider, thinner (two columns) or taller
- The page Addon is gone: `/sp check` says what your game lacks; `/sp learn` is now `/sp tutorial`
- New menu entry Import, below Options: the box for the website's text is on the page, press Ctrl+V. **Import** lights up for a valid text, and a line under the box says what comes in or what is wrong. It also says what was brought in and when. A text that was not copied whole (its start is missing) is refused, and a cut-off part replaces nothing. Recruit's **3 Paste answer** works the same way: **Import** takes the place of Read. The button Paste from the website is gone

**Is everybody up to date?**
- A pop-up says when a newer version is out, with the address to get it (`/sp update` shows it again)
- Officers: the window Addon check names who in the raid has no addon or an older version (`/sp who`, a button at the top, a line on Overview, the list Windows)

**Loot masters**
- Game crashed? Votes that were not awarded yet come back from the raiders' addons and run again for a moment; pugs without the addon are told once to roll again

# 1.1.1

**Everyone**
- A button that opens a list now shows an arrow, turned over while the list is open
- Make the main window, Raid control and Standings wider or taller: drag the small squares in the lower right corner. Options, General: First sizes puts them back
- Boss bar: equal buttons with shorter words; hold the mouse over one for the whole words

**Raid leaders**
- If the website's text names its raid leaders, Bosses, Recruit and the Boss bar are for them only, alts included. Raid assist or officer rank alone no longer opens them, and "Raid lead pages" is gone. Tanks still get the tank question, everybody their assignments
- Without such names in the text, nothing changes
- Recruit: pick the zone and the raid from two lists. Each zone keeps its pasted text and its last search. All raids is gone
- Recruit: **1 Search** is grey when the zone is not in the game's raid list
- The paste and copy box shows whether it has the cursor, takes it back on a click, and says what to press when empty

**Loot masters**
- Closed votes of the evening stay on the Loot page after a /reload

# 1.1.0

**Everyone**
- All loot votes in one window, with every answer one click away
- Items you cannot use only show Pass and "This is incorrect"
- Your assignments make a sound when they change
- A vote you missed or closed without answering comes back in time
- The last raid stays on Tonight until the next one starts
- Escape closes what you opened to look something up, and leaves votes and your loot alone

**Raid leaders**
- The Boss bar: groups, posting, ready check, pull timer, tanks, your own assignments and notes in one place
- Forgot to set up groups? A ready check or pull timer warns you, and one click fixes it
- Tank order: set it per boss or for the whole evening. A tank who wants another order shows on the bar
- Less chat: one raid warning, and only players without the addon get their assignments in chat

**Loot masters**
- Raid control: votes, awards, trades and the raid night in one window
- A vote ends as soon as everybody has answered
- Type your own vote time. It counts per item, so two votes at once run twice as long
- Put up the wrong item? Take off ends its vote
- Items with less than an hour left to trade turn red
- Undo tells you what happened to the points

**Also**
- Drag the minimap button to move it
- Rolls always count for the right item
- Points come in much faster after a fresh install

# Raid Almanac

A WoW Forever addon that shows your guild's [raid-helper.xyz](https://raid-helper.xyz) calendar in the game: the month, who signed up for each raid, and alerts before it starts.

Raid Almanac isn't made by or connected to Raid-Helper.

## Install

Copy this folder to `World of Warcraft\_forever_\Interface\AddOns\RaidAlmanac\`.

That's all most guild members need. The calendar comes from another member who has it.

## Getting the calendar from raid-helper

Addons can't read websites, so a small tool outside the game does it. At least one person in the guild needs to run it, and it's better when several do. **No API key is needed**, and nobody has to share theirs.

It needs [Python](https://www.python.org), and the `tools` folder from [GitHub](https://github.com/jayrox/RaidAlmanac): packaged releases of the addon leave it out.

1. Run `py tools\raidhelper_sync.py setup` and answer its questions:
   - **Calendar link**: your Discord server's calendar on raid-helper.xyz. It looks like `https://raid-helper.xyz/calendar/123456789012345678`.
   - **API keys**: optional. Press Enter to skip them.
   - **AddOns folder**: press Enter if the folder it shows is right. Otherwise paste the path to `World of Warcraft\_forever_\Interface\AddOns`.
2. In the game, click **Add** on the calendar and paste a raid's link: its raid-helper link, or **Copy Message Link** from its post in Discord. Then type `/reload`.
3. Run `py tools\raidhelper_sync.py` to read the raids. Add `--watch 10` to keep reading them every 10 minutes while you play.
4. The first time, restart WoW. After that, type `/reload` (or click **Reload** on the calendar) to load what was read.
5. Log in on a character in the guild and answer **Yes** when asked whether to share the calendar with it.

When another guild member adds a raid, the addon tells you on screen to type `/reload` so the tool can read it, and about ten minutes later to `/reload` again to load it. It waits until you're out of combat and out of any dungeon or raid. Only people with the sync tool see this.

Anybody in the guild can do step 2, with or without the tool: the raid's id goes to everyone, and the tool of whoever runs it reads that raid from then on.

A key saves pasting links:

- **Your personal API key** finds the raids you've signed up for. `/usersettings apikey show` in Discord shows it to anyone.
- **The server's API key** finds every raid, and is the only way to notice that one was cancelled. Without it, a cancelled raid stays on the calendar. An admin (or someone with Manage Server) sees it with `/apikey`. It also allows changing the server's events, so treat it like a password and don't pass it around: one person having it is enough.

Keys are saved in `.raidalmanac.json` in your home folder, never in the addon, and are only sent to raid-helper.xyz. If one leaks, refresh it in Discord with `/apikey` or `/usersettings apikey refresh`.

The tool writes a second addon, `RaidAlmanac_Data`, next to this one. It covers the last 7 days and the next 60. It reads the raids' ids from this addon's saved variables, which the game writes at every `/reload` and logout, and never changes them.

It goes one way: signing up is still done in Discord.

## Sharing with the guild

Members who run Raid Almanac compare calendars when they log in, and now and then while they play. Nothing is sent in combat.

- **The newest copy of each raid wins.** Every raid carries the time it was read from raid-helper, by raid-helper's clock, so it doesn't matter who read which raids or who logs in last. An older copy never replaces a newer one.
- Anyone who has a raid can pass it on, so the person with the tool doesn't have to be online.
- The bottom line of the window says when the raid you're looking at was read, and who yours came from. It turns yellow when that's old: over two hours for a raid within a day, over a day for a later one.
- When a guild member has a newer version of the addon, you're told in chat and on the calendar.
- It's only ever shared with the one guild you said yes to, so an alt in another guild doesn't leak it.
- It includes the raid's title, times, leader and description, and each sign-up's name, class, spec, role and status. Discord ids, sign-up notes and API keys are left out.
- The game can't prove who read raid-helper, so any guild member could send a made-up raid. The next time the real one is read, that replaces it.

## The calendar

- Click a day to see its raid. When there are several, choose between them by their start time.
- Raids you've signed up for are **green**. **Yellow** means you're down as late, tentative, benched or absent.
- raid-helper knows your Discord name, not your character. You're recognised when your Discord name on the server contains one of your characters' names as a whole word. If it doesn't, give it with `/almanac me <name>`.
- **Who's online** has a dot before the name: **green** is online, **blue** is in your group, **grey** is offline. No dot means the sign-up couldn't be matched to a character.
- Sign-ups are matched to guild and group members by name, or by a guild note that has the Discord name in it (handy for alts). A first name or surname is enough, and accents don't matter: "GRIMOLD", "Torva (tor)", and "Lamik" for Im Làmik. See [Who is who](#who-is-who) for the ones that don't match. During fights the game hides the guild list, so the dots wait until it's over.
- All times are in your own time zone.

## Alerts

One hour, 30 minutes and 15 minutes before a raid you're down for, an alert shows on your own screen for eight seconds, with a sound. Nothing goes to chat. It says how many of the raiders are online.

- If you log in late, you only get the one that's due, not the ones you missed.
- Raids you haven't signed up for, or said you'll miss, don't alert you.
- Choose the times in the settings, or any others with `/almanac remind`.

## Who is who

Some Discord names are nothing like the character's. Click a name on the roster to say who it is. It's shared with the guild and remembered for every raid.

- **Leaders** can match anybody: they get the guild list, with characters of the class that was signed up as first, and can search it by name or guild note. **Match by name** takes a match away again, for everyone.
- **Everyone else** can only say "this is me", for the character they're on. It moves along when they log in on an alt.
- When the two disagree, the leader's match counts.

Leaders are the guild's top two ranks: the guild master and the rank below. The guild master can change how many ranks count in the settings.

To try things out without being a leader, `/almanac testing` (or **Show the whole guild** in that window) lets you match anybody for yourself alone. Those matches are never sent, go before the shared ones on your screen, and are hidden again when you turn it off.

Each member's addon checks who really sent a match and what rank they have, and ignores it when they weren't allowed to. Members who log in later get the matches from any leader who's online with the addon.

## Commands

- `/almanac`: show or hide the calendar. `show` and `hide` do just that.
- `/almanac next`: the next three raids, in chat.
- `/almanac online`: who of the current or next raid is online, offline, or not matched to a character.
- `/almanac link <name> = <character>`: the character somebody plays (leaders only). Leave the character out to undo it.
- `/almanac leaders <ranks>`: how many of the top guild ranks are leaders (guild master only). Without a number, says how many are and whether you're one.
- `/almanac add <link>`: add a raid by its raid-helper link or Discord message link. Without a link, opens a window to paste one in.
- `/almanac sync`: compare calendars with the guild now.
- `/almanac guild`: share the calendar with the guild you're in.
- `/almanac share on` or `share off`: sharing, both ways.
- `/almanac remind 60 30 15`: how many minutes before a raid to alert you, as many times as you like up to six. `remind off` turns the alerts off.
- `/almanac alert`: shows what an alert looks like.
- `/almanac me <name>`: the name you sign up under, which also tells the guild that it's you. Without a name, your characters' names are used.
- `/almanac chat`, `sound`, `monday`, `lock`, `minimap`, `testing`: switch those settings on or off.
- `/almanac config`: the settings.
- `/almanac debug`: when the calendar was read, your version, and what was sent and received.

## Licence

MIT, see [LICENSE](LICENSE).

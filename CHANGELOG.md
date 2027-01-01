# Changelog

Versions follow [Semantic Versioning](https://semver.org): MAJOR.MINOR.PATCH.

## Unreleased

- Shorter tooltips on the calendar's buttons and the character list.

## 0.3.0

- If you run the sync tool, you're told on screen when a guild member adds a raid, so you can type `/reload` for the tool to read it. About ten minutes later you're reminded to `/reload` again to load it.

## 0.2.0

- Shorter tooltips on the roster. The hint to click a name only shows when you can set anybody's character.

## 0.1.0

- Your guild's raid-helper.xyz calendar in the game: the month, each raid's details, and everyone who signed up by role.
- A sync tool that fetches the calendar for the addon. Only one person in the guild needs it, and it works without an API key.
- Guild members who run the addon pass the newest copy of each raid to each other. The calendar says how old it is, and you're told when somebody has a newer version of the addon.
- Anyone can add a raid by pasting its link in the game. Every member's sync tool can then read it.
- See who of the people who signed up is online or already in your group. When a Discord name doesn't match a character, leaders can click it and pick the character from the guild list, and players can say "this is me". Matches are shared with the guild.
- Alerts an hour, 30 minutes and 15 minutes before a raid you're down for, on your own screen, with how many raiders are online. The next raid is shown at login.

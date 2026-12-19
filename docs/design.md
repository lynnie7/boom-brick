# Boom Brick - Design principles

> The why behind the game: what it should feel like and what is fair. Not how the code works (see `AGENTS.md`).
> Strict minimum: principles and decisions only, no numbers, no behaviour the code or tests already show.
> A new line must replace a weaker one: stay under 40 lines.

## The game
- A bomb party game for friends in the same room, one phone each, on the same Wi-Fi.
- Simple: move and drop a bomb. Every other idea must fit on one button.
- Short and tense: quick rounds, then the arena closes in. One survivor.
- Varied: a new map every round. Each map adds one twist, never a new control. A twist that can kill on its own, like Reef's air, stops when the walls close in: the walls decide the end.
- Readable at a glance on a phone: a player always knows where they are and what can kill them.
- Space: each map draws a layout of pad spots and satellite lanes (one or two satellites). Pads send monkeys and flames to the twin pad, and a bomb on a pad blasts from its twin too; satellites block flames and shove, never kill; meteors warn, then leave a crater that never cuts the map in two.

## Fairness
- Nothing hidden from a player that matters to them, except their own mines from others.
- No corner or colour is better: start corners are drawn each round.
- Bots see only what a player sees. Levels differ in judgement, never in cheating.
- Going away never helps: an away seat plays on as an Easy bot and keeps its score.
- Kill credit goes to whoever set the deadly cause, like a bomb or a trap. Drowning and arena hazards credit nobody.

## Feel
- Monkeys stay on lane centres: no sideways nudge in corridors. Corner assist and a turn buffer forgive steering. The hammer hits players in front of the monkey's body, off-grid; blocks break by cell.
- Every threat warns before it hits, and the game teaches by showing, never by text: faint item aims, countdown peeks, one short line naming what got you.
- Every action has a sound and, on phones, a short buzz when it matters.
- Celebrate stories, not only scores: awards reward what made the match memorable.
- Awards stay rare: a single slip earns nothing, counts scale with rounds (at least 3 rounds' worth), and the leader must be clearly ahead. Fewer awards beat filler.
- Medals: gold for very rare feats, silver for other feats, bronze for funny mishaps.

## Network
- Phones are flaky: a pause, a call or a killed app must never end the match. Seats survive.
- Timed events follow the shared round clock, so every phone shows them at the same moment.

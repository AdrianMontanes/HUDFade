# HUD Fade

## 1.8.1

- RareScanner: a rare's area on the minimap (shown by clicking the rare on the world map) and RareScanner's minimap icons now come back with the minimap after the HUD has been hidden. RareScanner clears them whenever it finds the minimap hidden, and drew them again only after a zone change.

## 1.8.0

- Click the number on a slider to type your own value. This works on every slider: **Hide when idle**, **Always hide when AFK**, **Pan speed**, **Fade out**, **Fade in**, **Hidden opacity** and the pixel shift ones. Times can have decimals, like 7.5 seconds, and a typed value can go past the slider's end, like an AFK time of 90 minutes. Enter keeps it and Escape puts the old value back.
- **Hide when idle** now moves a second at a time instead of five, and **Always hide when AFK** a minute at a time, from 1 to 60 minutes.

## 1.7.1

- With WIM (WoW Instant Messenger) installed, the HUD now hides when you're idle. WIM keeps an invisible helper frame in the game's list of windows that close with Escape, so HUD Fade always saw a window open. Helper frames like it no longer count as open windows, whichever addon adds them.
- WIM's whisper windows count as chat, like the chat box: typing in one keeps the HUD up, while one left open doesn't.

## 1.7.0

- New **Other elements** section on the Elements page, for parts of your UI that aren't listed above it. With TomTom installed it starts with rows for the **TomTom arrow** and **TomTom coordinates**, so the arrow can come back while your mouse is over it, or stay visible, while the rest of the HUD is hidden.
- Add any other part of your UI there yourself: click **Select an element**, move your mouse over it on screen and click. A box outlines what would be added, with its name, and the mouse wheel picks a bigger or smaller part. Right-click or Escape cancels, and either way you're back where you were on the Elements page.
- Or type an element's name in the box beside the button, for one that isn't on screen right now: a list of matching names opens as you type. `/hudfade what` names the element under your mouse.
- Each added element gets a row of its own with the usual State menu and In combat box, starting as **Shown on mouseover**, and a Remove button. TomTom's rows can be removed too, and added back the same way. `/hudfade reset` takes added elements off and brings TomTom's rows back.
- Bartender4: bars set to **Shown on mouseover** on the Elements page now come back when you hover them. Bartender4's bars are tiny anchor points, so HUD Fade never saw the mouse over them. This covers its action bars and its menu, bag and queue bars.
- Bartender4's XP and reputation bar now goes with **XP, reputation and data bars**, and its totem bar on WoW Forever with **Action bars**.
- A bar shown on mouseover also stays while the mouse is on a flyout opened from one of its buttons, like a mage's portals, even where the flyout reaches past the bar.

## 1.6.0

- New **Mouseover tooltips** row on the Elements page, under Info: set it to **Shown** and the game's tooltip still opens while the HUD is hidden when you hover a player, a creature or an object in the world, wherever your UI places it (EllesmereUI and ElvUI included). Tooltips for parts of the HUD that are hidden stay hidden.
- New rows for parts that show up on their own: **Loot rolls** (Need, Greed and the bonus roll), **Spell proc glows**, **Countdowns** (pull timers, battleground and arena start timers) under Notifications, and **Scores and capture bars** (battleground scores, capture bars, event progress, boss power bars) under Info.
- All new rows start as Hidden, so nothing changes until you pick otherwise. EllesmereUI's encounter bar now goes with Scores and capture bars instead of Action bars.

## 1.5.0

- **Camera pan** is now on by default, set to **When AFK**: once the HUD hides because you're AFK, the camera turns slowly around your character until you're back. If yours was on Off, it moves to When AFK once and a line in chat says so. To keep it off, pick Off again under Camera pan in `/hudfade`. When idle stays as it is.
- The welcome window has the Camera pan menu and its speed, and lists your Camera pan key.

## 1.4.1

- Text and pictures that an addon keeps apart from the UI's opacity now hide with the HUD too. Everchat's chat tabs (General, Combat Log) and their unread glow stayed on screen while the chat itself hid. Any addon that does the same is covered, not only Everchat.

## 1.4.0

- New **Camera pan** (off by default, under Idle and on the Burn-in protection page): while the HUD is hidden for being idle or AFK (you choose which), the camera turns slowly around your character, so the game world doesn't sit still on your screen either. Any key, click, mouse or controller movement stops it at once, and it waits for the idle or AFK time again before turning.
- Pick its speed, from one turn every 10 minutes to one a minute.
- For a cinematic look, start it any time with a key (Key Bindings > AddOns > HUD Fade) or `/hudfade pan`. Started this way, it keeps turning while you move, fight or use the UI, until you press the key again.
- The automatic pan waits during combat. Both wait during cinematics and vehicles, and leave the camera to DynamicCam's rotation or ElvUI's AFK screen while they turn it.

## 1.3.0

- New **Elements** page in the settings (or `/hudfade elements`): choose, part by part, what happens to the HUD while it is hidden. Each part (action bars, menu and bags, XP bars, cooldown manager, cast bar, player, target, party and raid, boss frames, buffs, chat, minimap, quest tracker, damage meters, boss mod timers) has a State: **Hidden** with the rest, **Shown on mouseover**, or **Always visible**. It works with the game's own UI, EllesmereUI, ElvUI, Bartender4 and Dominos.
- **Shown on mouseover**: a hidden part fades in while your mouse is over its spot, even after you hide the HUD with your Hide UI key, and its tooltips show too. Action bars come back one at a time, only the bar under the mouse, or all together with One at a time unticked.
- **Notifications** that hide with the HUD can stay instead: zone names, raid warnings and boss emotes, errors and quest progress, toasts and banners, the breath bar, loss of control and talking heads.
- **In combat** column: untick a part and a fight that starts while the HUD is hidden brings back only the ticked parts, while the rest stays hidden. Nameplates have their own box.
- Names, nameplates, the target circle and damage numbers moved to the Elements page, under Game world. The main page keeps the preset menu and a button to the Elements page.
- The Minimap box under "also hide" is now the Minimap row on the Elements page. If you had it unticked, the minimap stays always visible as before.

## 1.2.1

- Immersion's quest and gossip window now counts as a window, so the HUD comes back and the dialogue stays on screen. It used to fade away with the HUD. With Immersion's own Hide interface option on, the UI stays hidden while you talk, as Immersion intends.
- The new friends list (the Social window) and any other game window HUD Fade didn't know by name now count as windows too.
- Pixel shift steps aside, and the HUD stays visible, while you move frames with ElvUI's movers or unlocked Bartender4 or Dominos bars, as it already did for Edit Mode and EllesmereUI.
- Controllers: running with the movement stick or pressing jump now counts as activity, so the HUD no longer hides while you play with a controller. The camera stick counts only with Camera movement ticked, like the mouse.
- DynamicCam: when one of its situations dims the UI (Fade Out UI), your Hide UI key and idle hiding still hide the HUD fully, and showing it comes back to DynamicCam's dim. When the situation ends, the UI goes to what HUD Fade wants instead of flashing back for a second. 3D portraits now dim along with the rest of the UI, and a tooltip DynamicCam keeps visible stays closed while the HUD is hidden. `/hudfade why` mentions the dim.
- 3D portraits whose addon resets their opacity while the HUD is hidden (ElvUI does) no longer blink back for a moment.

## 1.2.0

- New **welcome window** on your first login with HUD Fade (and once for everyone updating): choose how long before the HUD hides when idle and when you're AFK, what else to hide, HUD-free Print Screen and pixel shift, and see which keys do what (keys are set in the game's Key Bindings, under AddOns). Open it again any time with `/hudfade welcome`. It replaces the chat message on first login.
- Opening a window, like the map or your bags, now counts as activity. After you close it the HUD stays for your idle time instead of hiding right away. A popup that arrives while you are away still leaves it hidden.

## 1.1.0

- Nameplates, including EllesmereUI's names above characters, now fade out and back in with the HUD instead of vanishing all at once when the fade ends. Names the game draws itself still switch off at once: the game gives addons no way to fade them.
- Nameplates now stay hidden in combat while the HUD is hidden, for example after you hide it mid-fight or with Combat unticked. They used to come back as soon as a fight started.
- New **Damage numbers** option: the damage and healing numbers over your targets go with the HUD too. It is part of the Everything preset, and on unless you use the Blizzard preset.
- After you hide the HUD with your Hide UI key, a new target or a cast no longer brings it back. It stays hidden until you press the key again, apart from combat, windows, typing and dying (each if ticked). Hiding for being idle works as before: any input, a target included, brings it back.
- After a screenshot without the HUD, the chat says it was saved, and the first time each session also where.
- The "Target circle and glow" option is now called **Target circle**.

## 1.0.0

First release.

- One key fades the whole interface at once, Blizzard UI and EllesmereUI together, without touching any single frame. It takes over your Hide UI key (Alt+Z) and is safe in combat.
- Comes back when it matters: combat, a target, an open window, typing in chat or dying. Each one is optional.
- Hides when idle after 30 seconds (adjustable). Moving the mouse, clicking or pressing a key brings it back; camera movement and auto-run only count if you want them to. After 10 minutes away (adjustable) it hides even over an open window.
- Choose what goes with it: Everything (names, chat bubbles, nameplates and the target circle too) or Blizzard (like Alt+Z), or tick your own.
- A key for screenshots with no HUD and no names, and a key that shows the HUD while held.
- Optional pixel shift for OLED screens: the whole UI moves a pixel or two every few minutes, never in combat.
- Hidden opacity from 0% (true black) to 50%.
- Minimap button, an on/off switch with its own key, and `/hudfade why` and `/hudfade what` for troubleshooting.
- Works on WoW Forever and Retail (12.x).

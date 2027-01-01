# Compatibility

[Back to the README](../README.md)

What has been tried on an iPhone 17 Pro Max and an iPad Pro M5 with iOS and iPadOS 27, as of **2026-12-31**. "Native" is an
Apple silicon Mac build, prepared and signed on the device. "Intel" is translated by AArchX. What was seen, fixed or is still
open for a game is in the [notes per game](compat-notes.md).

## Games that play

**Apple silicon (native)**

Brotato · Control Ultimate Edition · Coromon · Crimson Desert · Cyberpunk 2077 · Dave the Diver · Dome Keeper · Factorio · Fort Solis · Hades II · Lies of P ·
Mina the Hollower · Nine Sols · Palworld · Resident Evil Village · Skate Story · Stray · TetherGeist

Crimson Desert is not yet retested from Big Picture (Valve's Steam).

**Apple silicon, needs JIT**

Big Hops Together · Cast n Chill · Cosmic Call · Cult of the Lamb · Death Must Die · DREDGE · Dungeon Munchies 2 ·
Feed the Deep · Fountains · Haste · Hollow Knight · Hollow Knight: Silksong · Last Moon · Maniac · OKKO The Exiled ·
Oxygen Not Included · Parking Garage Rally Circuit · Rubinite · Slots & Daggers · SNO · Soulstone Survivors · Super Money Ring (demo) ·
Terraria · Truckful · TUNIC · Valheim · Vampire Crawlers · Voxatron

**Intel (AArchX, needs JIT)**

Akane · Aragami · Batman: Arkham Asylum · BioShock Remastered · Blasphemous · BotVice · Celeste · Cuphead · Cyber Shadow · Gravity Circuit · Hades ·
Pepper Grinder · Shovel Knight · Titan Souls

**Windows (MacShack Play)**

Advent NEON · Afterimage · Alan Wake · Alex Kidd in Miracle World DX · ANIMAL WELL · Busy 4D · Cavern of Dreams · Corn Kids 64 ·
Death's Door · Decline's Drops · Furi · Go Mecha Ball · Goobies 2 · Have a Nice Death · HoloCure · Hyperballin Alpha ·
Kami Quest · KILL KNIGHT (D3DMetal engine) · Lunistice · Megabonk · Midnight Fight Express · MOTORSLICE · Mr Records Demo · Nano Apostle · Neon White · NINJA GAIDEN 3: Razor's Edge ·
Ninja Gaiden: Ragebound · over the hill · Penny's Big Breakaway · Pizzapocalypse 2 · Queen's Domain · Ravenswatch ·
Remnant: From the Ashes · SHINOBI: Art of Vengeance · Spark 2 · Thymesia · Tiny Fortress · Toree 3D · Victory Heat Rally · Voidigo ·
Volvy's Adventure Reslimed · Waltz and Jam (demo) · Yellow Taxi Goes Vroom

## Games that need help

They start but are not right yet; the [notes](compat-notes.md) say what was seen in most of them.

- Intel (AArchX): Subnautica
- Windows: CONTROL Resonant · Faeland · FUMES · Hi-Fi Rush · Onimusha: Way of the Sword · Outer Wilds

## Games that don't run yet

- Mac: CrossCode · Moonstone Island · Muck · Sly Cooper (Mac port)
- Windows: Marvel Cosmic Invasion · Teenage Mutant Ninja Turtles: Shredder's Revenge
- Kinds of Windows programs that can't run: [the list](windows-games.md#your-own-windows-games)

## Open across games

Unity black boot until rotation; Steam Input layouts that turn a controller into keys or a mouse; audio interruption restart after a call or
Siri; native-resolution selection needs the game's own menu; touch mapping for mouse-first games; going back from Steam's menu to the game sometimes hangs until iOS ends the game (seen
12-27, mostly with AirPlay; the cause is open, and MacShack Play's `Documents/Logs/play-input.txt` has each step of a switch).

## A game that isn't listed

It may well run. To find out why one doesn't, see the [playbook](compat-playbook.md).

<p align="center"><a href="https://titan.tf"><img src=".github/banner.webp" alt="Deathrun Rebalance: RED runners dodge saw blades while Death watches on Turbine" width="100%" /></a></p>

# Deathrun Rebalance

A SourceMod plugin for Team Fortress 2 that makes titan.tf's Deathrun mode work with multiplied weapons ([TF2x10, x100 and x1000](https://github.com/titantf/Weapon-Multipliers)). The runners keep their boosted weapons. Death and the traps keep their teeth.

Plain Deathrun is built around stock numbers: traps are timed for stock run speeds, Death is a 2048-health boss that a whole group has to chase down at the end, and a trap that deals 150 damage kills anyone. Multiply the weapons and all of that breaks:

- one x1000 hit deletes Death, even through the wall or fence of the trap booth,
- rocket and sticky jumps, multiplied jump height, move speed and shield charges skip whole trap sections,
- x1000 health, regeneration, resistances and 40-second ÜberCharges let a runner stand in a trap,
- multiplied knockback and airblast throw Death out of the booth, and breakable shortcuts melt in one shot.

This plugin fixes each of those, and only while a multiplier plugin is running, so a vanilla Deathrun map plays exactly as before. Every number is a cvar.

Sister repos: [Weapon-Multipliers](https://github.com/titantf/Weapon-Multipliers) and [Freak-Fortress-x10](https://github.com/titantf/Freak-Fortress-x10).

## What's in it

| File | What it is |
| --- | --- |
| `scripting/deathrun-rebalance.sp` | The plugin. |
| `cfg/sourcemod/plugin.deathrun-rebalance.cfg` | The settings titan.tf runs. The plugin executes it when it loads. |
| `configs/deathrun-rebalance.attributes.txt` | Which multiplied weapon attributes get clamped back to stock on runners, and to what. |

## What it changes

**Death can't be one-shot.** Death's health bar counts as `dr_rebalance_death_health` (2048), whatever its real size: under titan.tf's VS Saxton Hale Deathrun, Hale already has 2048 and nothing is scaled; without it, a stock 200-health Soldier or a x1000 Death with 25 000 health still takes 2048 stock damage to kill. On top of that, one runner hit takes at most 10% of the bar, and all runners together take at most 20% of it per second. Backstabs, Market Gardens, Mantreads stomps and telefrags are capped the same way.

**No damage through walls.** Runner damage only reaches Death if the runner's eyes or the projectile (rocket, sticky, sentry) have a clear line to Death's eyes or body. Walls, brush doors, glass and grates all block it, so huge splash and long-reach weapons can't kill Death inside a sealed booth. Death also can't be pushed around by runner hits: multiplied knockback would fling Death off its buttons.

**Traps still kill.** Damage from traps, falls and Death's hits on runners is multiplied by how far the runner's health is above their class's stock health. A Soldier with 5200 health from x1000 items takes 26 times the damage, so a trap that kills a stock 200-health Soldier kills them too. Stock overheal (up to 1.5x) doesn't count; multiplied overheal does. The same damage also ignores resistance beyond 50%, so x1000 "95% blast resistance" can't shrug off an explosion trap.

**No skipping.** A runner's own explosions still hurt but no longer push them, which stops rocket, sticky and detonator jumps however much the weapons multiply self-knockback (titan.tf also runs `norocketjump_v2`; this covers the multiplied cases it misses). Demoman shields get 2 charges per round and a Spy can cloak once (the Dead Ringer is not counted). ÜberCharge and Bonk are removed after 8 seconds, and a Medi Gun still releasing at that point is drained. The attribute file clamps multiplied jump height, move speed, charge length and steering, über length, regeneration, fall-damage immunity, airblast force, melee range and knockback-on-hit back to stock.

**Shortcuts hold.** Runner damage to breakable walls, glass, physics props and bombs is divided by the weapon multiplier, so a breakable that takes a few stock rockets still does.

**Death stays a melee boss.** Death keeps only its melee weapon, and its melee only lands within 150 units, so a multiplied melee range can't reach across the map.

## Install

You need a TF2 dedicated server with:

- [SourceMod](https://www.sourcemod.net/) 1.11 or newer
- a Deathrun setup (titan.tf runs VS Saxton Hale's Deathrun build, `saxtonhale_saxton`, with Death on BLU)
- a weapon multiplier plugin from [Weapon-Multipliers](https://github.com/titantf/Weapon-Multipliers) or [TF2x10](https://github.com/50DKP/TF2x10)
- optional: the [TF2Attributes](https://github.com/FlaminSarge/tf2attributes) plugin, for the attribute clamps. Everything else works without it.

Then:

1. Download `deathrun-rebalance.zip` from the [latest release](../../releases/latest). Every push to `main` builds it fresh.
2. Unzip it into the server's `tf/` folder. It adds:
   - `addons/sourcemod/plugins/deathrun-rebalance.smx`
   - `addons/sourcemod/configs/deathrun-rebalance.attributes.txt`
   - `cfg/sourcemod/plugin.deathrun-rebalance.cfg`
3. Load it on Deathrun maps after the multiplier plugin, for example from the map config: `sm plugins load deathrun-rebalance`.

Run `sm_drrebalance` in the console to see whether it is on, which multiplier it found and Death's limits.

To build it yourself, compile `scripting/deathrun-rebalance.sp` with `spcomp`. It needs no extra includes.

## Settings

Set these in `cfg/sourcemod/plugin.deathrun-rebalance.cfg`. Values are the ones titan.tf runs, with the reason for each.

| Cvar | titan.tf value | What it does, and why this value |
| --- | --- | --- |
| `dr_rebalance_enabled` | `1` | Turns the plugin on. |
| `dr_rebalance_multiplier` | `0` | The weapon multiplier. `0` reads it from `tf2x1000_enabled`, `tf2x100_enabled` and `tf2x10_enabled`, so the plugin follows whichever multiplier the map loaded. |
| `dr_rebalance_min_multiplier` | `10` | Switches on from x10 up. Below that, Deathrun's stock balance already works and nothing is touched. |
| `dr_rebalance_activator_team` | `3` | Death is on BLU, as titan.tf's `hale_force_team 3` puts it. |
| `dr_rebalance_death_health` | `2048` | The flat health titan.tf's old Deathrun gave Death (Hale). It takes a full end group of stock runners several seconds to burn down, which is what the end fight is built around. |
| `dr_rebalance_death_health_per_runner` | `0` | Extra health per runner at round start. Old titan.tf Deathrun used a flat 2048 (the player-count formula was switched off), and the per-second cap already stops a big group from melting Death, so it stays 0. |
| `dr_rebalance_hit_cap` | `0.10` | One hit takes at most 10% of Death's bar, about 205 of 2048: roughly a stock crit rocket or a crit melee hit. Death always takes at least 10 hits. |
| `dr_rebalance_dps_cap` | `0.20` | All runners together take at most 20% of the bar per second, about 410 damage a second: four or five stock players firing at once, which is how fast a vanilla end group kills Death. Death lives at least about 4 seconds under fire. One second of budget can be banked, so a quiet moment lets a combo land. |
| `dr_rebalance_require_sight` | `1` | Runner damage needs a clear line to Death. Kills through the trap booth were the main x1000 complaint. |
| `dr_rebalance_max_range` | `0` | No range limit. Stock Deathrun lets runners shoot a visible Death from anywhere, and the caps already stop long-range one-shots. |
| `dr_rebalance_death_knockback` | `0` | Runner hits don't push Death. x1000 knockback (`apply look velocity on damage` up to 125000) would throw Death off its trap buttons. |
| `dr_rebalance_death_reach` | `150` | Death's melee lands within 150 units of its eyes. Stock melee reaches about 90 units to the target's centre, plus lag compensation, so 150 never cuts a real hit but stops x1000 melee range (up to 1000x). |
| `dr_rebalance_death_melee_only` | `1` | Death keeps only melee, as titan.tf's Hale (a shovel) always had. Stops Death getting multiplied guns when VS Saxton Hale isn't running. |
| `dr_rebalance_trap_scaling` | `1` | Trap damage grows with runner health over the class's stock health, so traps kill x1000 runners like stock ones. |
| `dr_rebalance_fall_scaling` | `1` | The same for fall damage, so drop traps still work. |
| `dr_rebalance_death_hit_scaling` | `1` | The same for Death's hits: Hale's shovel does about 200 a hit (600 on a crit) to a stock runner, and hits a x1000 runner just as hard relative to their health. |
| `dr_rebalance_resist_floor` | `0.5` | Damage from traps and Death keeps at least 50% of its value before resistances. Stock resistance items top out around 50% (Chargin' Targe against fire), so stock loadouts play the same, but x1000's 95% or 100% resistance can't make a runner trap-proof. |
| `dr_rebalance_invuln_cap` | `8.0` | Über and Bonk end after 8 seconds, their stock length. x1000 adds 30 seconds of über, enough to walk through every trap. |
| `dr_rebalance_block_blast_jump` | `1` | No blast jumps for runners. Deathrun maps assume runners walk, and titan.tf already runs `norocketjump_v2` for the stock case. |
| `dr_rebalance_shield_charges` | `2` | Two shield charges a round, the limit titan.tf's old Deathrun plugin used. |
| `dr_rebalance_cloaks` | `1` | One cloak a round, the number titan.tf's Deathrun plugin tells Spies at round start but never enforced. Dead Ringers are not counted. |
| `dr_rebalance_world_damage_scale` | `0` | Runner damage to breakables is divided by the multiplier (x1000 deals 1/1000), putting it back at stock. |
| `dr_rebalance_attributes` | `1` | Clamp runner weapon attributes with the attribute file. |
| `dr_rebalance_attribute_file` | `configs/deathrun-rebalance.attributes.txt` | The clamp file, relative to `addons/sourcemod`. |

There is no round-time change: with mobility clamped back to stock, maps run at their designed pace and titan.tf's `tf_arena_round_time 450` still fits.

Commands: `sm_drrebalance` (anyone: status) and `sm_drrebalance_reload` (config admins: reload the attribute file and apply it to living runners).

## The attribute clamps

`configs/deathrun-rebalance.attributes.txt` lists attributes by their `items_game.txt` name with a `min` and/or `max`. Half a second after a runner gets their loadout (after the multiplier plugin has set its stats), and again at round start, any of these attributes on the runner, their weapons or their wearables is pulled into range. Only runtime attributes, the ones multiplier plugins add, are touched; an item's own stock stats stay.

| Attribute | Clamp | Multiplied value it undoes |
| --- | --- | --- |
| `increased jump height from weapon` | max 1 | +2500% jump height |
| `move speed bonus` | max 1 | up to +30000% walk speed |
| `self dmg push force increased` | max 1 | +1000% self knockback |
| `charge time increased` | max 0 | +500 seconds of shield charge |
| `mult charge turn control` | max 1 | +10000% charge steering |
| `uber duration bonus` | max 0 | +30 seconds of über |
| `health regen` | max 0 | up to +10000 health a second, which out-heals any damage-over-time trap |
| `cancel falling damage` | max 0 | no fall damage |
| `airblast pushback scale`, `airblast vertical pushback scale` | max 1 | 1000x airblast |
| `melee range multiplier` | max 1 | 100x to 1000x melee range, which breaks the melee-only maps |
| `apply z velocity on damage`, `apply look velocity on damage` | 0 | thousands of units of knockback per hit |

Damage, fire rate, clip size and health stay multiplied: the damage caps, health scaling and line-of-sight rule handle those, so runners still feel x1000 when they finally reach Death.

The build checks that the attribute file parses and that the shipped cfg lists exactly the plugin's cvars with their defaults.

## Credits

- **Deathrun Rebalance** by [titan.tf](https://titan.tf). The 2048 health, the two shield charges and the melee-only Death come from titan.tf's old Deathrun plugins by myst.
- **VS Saxton Hale** by the VSH authors (Rainbolt Dash, FlaminSarge and others): titan.tf's Deathrun runs a VSH build where Death is Hale. This plugin reads Hale's health through VSH's natives when it is there.
- **TF2Attributes** by FlaminSarge, used for the attribute clamps when it is loaded.
- **TF2x10 / TF2x1000** by the 50DKP team, the multipliers this balances against.
- The banner is made from the game's own models and the map Turbine.
- Everybody who helped is in [CONTRIBUTORS.md](CONTRIBUTORS.md).

## Licence

GPLv3, see [LICENSE](LICENSE). SourceMod plugins are distributed under the GPLv3, and the third-party code above keeps its authors' credit.

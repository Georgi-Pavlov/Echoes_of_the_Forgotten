# Terrain and battlefield effects (built for every playable zone, mostly untested in play)

The battlefield is a single lane of `GRID_COLUMNS` (10) columns, so a terrain effect always targets one column.

## Overview
| Zone | Effect | What it does | Lasts | Look (`flower`) | Background sim |
|---|---|---|---|---|---|
| The Blackbloom | `poison` | 40% miss | 2 turns | purple lotus (`lotus`) | 25% exposure |
| The Verdant Scar | `poison` | 40% miss | 2 turns | red bell flower (`bell`) | 25% exposure |
| Scorchlands | `blind` | sees only adjacent columns | 1 turn | sandstorm (`sand`) | 30% lose a turn |
| Drowned Empire | `blind` | sees only adjacent columns | 1 turn | octopus and ink (`ink`) | 30% lose a turn |
| Kingdom of Morvain | `mist_wall` | blocks sight | while the wall stands | mist wall (`mist`) | 20% lose a turn |
| The Last Horizon | `mist_wall` | blocks sight | while the wall stands | black mist wall (`black_mist`) | 20% lose a turn |
| The Ironbound Isles | `disarm` | no normal attacks | 2 turns | waves (`wave`) | 30% exposure |
| The Elderwild | `disarm` | no normal attacks | 2 turns | bee swarm (`bees`) | 30% exposure |
| Frostspire | `frostbite` | can't walk (turn 1), half damage | 2 turns | snowstorm (`snow`) | 30% exposure |
| The Everfrost | `frostbite` | can't walk (turn 1), half damage | 2 turns | snowstorm (`snow`) | 30% exposure |
| The Iron Abyss | `corrosion` | armor becomes -3 | 2 turns | seaweed (`seaweed`) | 30% exposure |

The other zones have no heroes or creeps yet, so they have no hazard.

## Core rules
- A **zone hazard** picks one random column every 4 turns and acts on it in two stages.
  - **Stage 1 (hint, visual only):** on turn 3, then 7, 11, ... a marker shows which column will be hit. No gameplay effect.
  - **Stage 2 (effect):** on turn 4, then 8, 12, ... the effect takes place in that column. It stays until the creeps and the rival hero have finished their turn.
- An **affliction** starts on the hero's next turn after exposure and lasts the effect's `turns` (2 for poison, disarm, frost bite and corrosion; 1 for blind). Being exposed again restarts the count.
- Effects are always **penalties that are not damage**: miss chance, stopped movement, reduced sight, damage or armor. Never direct HP loss.
- **Who is affected:** the player and invading rival heroes, only in a zone that is not their home zone.
- **Who is immune:**
  - Creeps, always and completely.
  - The player and rivals in their own home zone.
  - If the player fights a rival in a zone that is home to both (a zone with two available heroes), both are immune.
  - The zone's own hero in a duel is immune (home zone); an invading player or rival is not.

## Confirmed details
1. **Turn** = one full round (hero action, then enemies), numbered from 1, counter reset at the start of each stage and hero fight.
2. **Mist timing:** the mist appears before the player acts on turn 4 and stays until the creeps and the rival hero have finished their turn. A hero exposed on turn 4 is afflicted from turn 5.
3. **Passing through:** crossing a mist column in one move counts as exposure even if the move ends past it, for the player and the rival alike, including skill moves (lunges, charges, pushes). The only exception is Undertow's teleport (`_hazard_move_ignored`); more exceptions will be flagged per skill.
4. **What poisoned affects:** all basic attacks, and every skill that targets an enemy. Unaffected: AoE damage, skills that do not target, and skills that hit enemies in a path or around the caster. A missed skill still spends mana, cooldown and the turn.
5. **Rival heroes** are exposed and afflicted under the same rules.
6. **Background simulation:** rivals in the background play no lane, so each effect turn rolls a chance instead (see below).

## First zone: The Blackbloom
Zone: `the_blackbloom` (`effect: "poison"`, the default).
- **Stage 1:** a dark blue-purple lotus appears in the chosen column.
- **Stage 2:** the lotus blooms and releases a purple mist that fills the column, whether or not anyone is in it.
- **Poisoned** ("Poisoned!", green raindrop badge): 40% chance to miss for two turns.

## Where it is built
- Numbers and per-zone look: `GameManager.ZONE_HAZARDS`; per-effect rules (`afflicts`, `avoid`, `turns`): `GameManager.HAZARD_EFFECT_RULES`; `GameManager.POISON_MISSABLE_SKILLS`.
- Battle rules: `scripts/battle.gd` (`_hazard_*`, `_player_*` / `_rival_*` checks). `_player_poisoned` / `_rival_poisoned` mean "afflicted", whatever the effect.
- Visuals: `scripts/BloomHazardFX.gd` (`STYLES`), plus `BlindVisionFX` and `MistVisionFX` for sight.
- Background simulation: `EnemyHeroManager._run_stage_fight`.

## Background simulation version
- On every effect turn (4, 8, 12, ...) a hero away from home is exposed with the zone's `sim_exposure_chance`, or loses that whole turn with `sim_skip_chance` (blind and mist wall).
- Poisoned: basic attack and `POISON_MISSABLE_SKILLS` miss at `miss_chance`; a missed attack has no on-hit effects.
- Disarmed: no basic attack. Frost bite: half damage (no root, there are no columns). Corroded: armor -3.
- Heroes at home in the zone, and creeps, are unaffected.
- Failed attempts caused by a hazard are not shown in "While you were away".

## Open items
- Almost nothing here has been checked in a real fight.
- A rival already standing in the hinted column does not sidestep if it attacks or casts instead of moving, and its skill moves do not avoid the hint or mist (they do count as exposure).
- Skills that act on an enemy without a click (e.g. Barbed Lunge) are treated as path skills and are unaffected by poison; review `POISON_MISSABLE_SKILLS` against the hero list.
- No sound for any hazard.
- The armor formula (`_damage_reduction`) misbehaves for negative armor: damage explodes near -16.7 and drops to 0 below it. Corrosion (-3) is in the safe range, but stacked armor reductions could reach it.

## Second zone: The Verdant Scar
Zone: `the_verdant_scar`. Same rules and numbers as the Blackbloom (interval 4, 40% miss, 25% sim exposure), only the look differs. Per-zone look lives in `GameManager.ZONE_HAZARDS` (`flower`, `text_color`) and `BloomHazardFX.STYLES`.
- **Stage 1:** a blood red bell flower rises on an arching stalk in the chosen column, bell hanging mouth-down.
- **Stage 2:** the bell opens (rim flares, glowing clapper) and releases a blood red mist.
- "Poisoned!" and "Missed! (poisoned)" text is red here. The poison badge next to the health bar is still the green raindrop (untested in play).

## Third zone: The Scorchlands (blind)
Zone: `scorchlands`. Same cycle, exposure and mist-timing rules as the Blackbloom (hint on turn 3, 7, ...; effect on 4, 8, ...; the storm stays until the enemies are done; passing through counts, Undertow excepted), but the affliction is **blind** instead of poison (`effect: "blind"` in `GameManager.ZONE_HAZARDS`; `_player_poisoned` / `_rival_poisoned` mean "afflicted" for either effect).
- **Stage 1:** a small dust cloud boils up right above the ground in the chosen column (`BloomHazardFX` style `"sand"`).
- **Stage 2:** a sandstorm fills the column: tan wash, rolling dust billows, wind-blown grains.
- **Blind** (the hero's next turn, same timing as poison; the badge is a closed eye, the message "Blinded!"): the hero only sees its own and the adjacent columns (`BLIND_VISION = 1`). Attacks and targeted skills can only pick enemies there; with none, the message is "No target" (`_no_target_message()`).
  - Implemented in the `_start_*targeting()` functions and `_player_attack_can_reach()` via `_is_target_blinded()`. AoE and path skills (Sweep, Barbed Lunge, ...) ignore sight, same as they ignore poison.
  - Rival: a blind rival more than 1 column from the player cannot attack or cast on him, but keeps walking toward him (`hero_unseen` in `_enemy_hero_turn()`). Creeps are immune.
- **Background simulation:** no columns, so on every effect turn (4, 8, 12, ...) an invading rival (away from home) skips its whole turn with `sim_skip_chance` (30%). No poison-style exposure or misses in this zone.
- Untested in play. Tuning numbers: `sim_skip_chance`, `BLIND_VISION`.
- **Vision view:** while the player is blind, `BlindVisionFX` (shader `shaders/blind_vision.gdshader`) covers the battlefield in a soft, slowly shifting shadow with an elliptical window of clear sight around the hero (about 1.5 columns wide each way, a little over a hero-height tall), so the tops and bottoms of the adjacent columns fade out too. It sits above the fighters and below the battle UI, glides with the hero and fades away when the blindness ends (`_refresh_blind_vision()`). Look is tuned by the ellipse radii in `battle.gd` and `clear_until` / `dark_from` / `darkness` in the shader.
- The Scorchlands arena's background wind (`ScorchlandsBattleAtmosphere.gd`) keeps its yellow blown-sand streaks and gusts, but has no dust banks.

## Fourth zone: Kingdom of Morvain (mist wall)
Zone: `kingdom_of_morvain`. Same cycle (hint on turn 3, 7, ...; wall on 4, 8, ...; the wall stays until the enemies are done). Unlike the other effects it afflicts nobody: `effect: "mist_wall"` only changes who can see whom, so there is no exposure, no badge and no avoidance by the rival (`_hazard_afflicts()` is false). Heroes at home in Morvain are not hindered; if the player is at home the wall is still drawn but they see normally.
- **Stage 1:** pale mist gathers low along the floor of the chosen column (`BloomHazardFX` style `"mist"`).
- **Stage 2:** the mist shoots up (`_mist` tween, expo ease-out) into a tall wall (`column_height` 0.55 of the screen height).
- **Sight rules** (`_vision_between(viewer, target)` in `battle.gd`, used for the player in `_is_target_blinded()` and for the rival in `hero_unseen`):
  - Viewer outside the wall: sees its own side clearly; the wall's column and the one column right behind it through **fog** (visible, targetable); everything further behind is **in shadow** (not targetable; message "No target").
  - Viewer inside the wall column: like blind, only the adjacent columns are visible, but through fog instead of clear.
  - AoE and path skills ignore sight, as with blind.
- **Vision view:** `MistVisionFX` + `shaders/mist_vision.gdshader` over the fighters. Fog = the scene blurred (screen texture mip) and washed toward grey-white with drifting thin/thick patches; shadow = the same colour as the blind shadow. Inside the wall it reuses the blind ellipse with the adjacent columns fogged and the hero's own column sharp. Tuning: `fog_strength`, `fog_blur`, `feather` in the shader.
- **Rival:** a rival the wall hides the player from can't attack or cast on him but keeps walking toward him.
- **Background simulation:** `sim_skip_chance` 20% - an invading rival loses its turn on effect turns (4, 8, ...).
- Untested in play. Creeps ignore the wall's sight limits.

## Rival avoidance (general rule for every hazard)
`_rival_avoids_hazard_column()` is not tied to one zone: it reads the hazard's `avoid` rule from `GameManager.HAZARD_EFFECT_RULES` (per `effect`, overridable per zone in `ZONE_HAZARDS`; unlisted effects behave like poison). Modes: `"cross"` (poison, blind, disarm, frostbite, corrosion) - never end in the hinted column, never cross or end in the column while it is up; `"end"` (mist wall) - never end a move in the hinted/active column, passing through is fine; `"none"`. `afflicts` (same table) says whether standing in / crossing it afflicts a hero. To add a hazard: add its zone to `ZONE_HAZARDS`, and if it has a new `effect`, one line in `HAZARD_EFFECT_RULES`. The rival's walk, flee and Hunting Instinct moves already ask this function. Still not handled: a rival already standing in the hinted column doesn't sidestep if it attacks or casts instead of moving, and its skill moves aren't steered.

## Fifth zone: The Drowned Empire (blind, octopus + ink)
Zone: `drowned_empire`. Uses the blind effect exactly as in the Scorchlands (`effect: "blind"`, 30% `sim_skip_chance`, same exposure / timing / avoidance rules); only the look differs (`flower: "ink"`, `BloomHazardFX` style `"ink"`).
- **Stage 1:** a dark teal octopus rises out of the floor of the chosen column and rests there, arms spread (mottled skin, amber slit-pupil eyes, tapering arms with suckers, faint glowing spots).
- **Stage 2:** it jets up the column (arms streaming behind it) leaving a black ink cloud that fills the column below it; at the top the octopus fades out, the ink stays until the enemies are done.
- Drawn entirely in code (`_draw_octopus()`, `_draw_ink()`), untested in play. Tuning: `OCTO_*` colours, `_octo_scale()`, swim time (1.3 s) in `bloom()`.

## Sixth zone: The Ironbound Isles (disarm, waves)
Zone: `the_ironbound_isles`. Same cycle, exposure, mist-timing and avoidance rules as the poison zones, with `effect: "disarm"` and 30% `sim_exposure_chance`.
- **Stage 1:** small waves wash toward the screen along the floor of the chosen column (`BloomHazardFX` style `"wave"`, `_draw_wash()`).
- **Stage 2:** a big wave washes over toward the screen (`_draw_big_wave()`): it starts far back and small, grows and surges forward, peaks, then breaks - crest tumbling toward the viewer - and spreads into a foaming sheet over the foreground that stays until the enemies are done.
- **Disarmed** (message "Disarmed!", red broken-sword badge `_connect_broken_sword()`): no normal attacks for **2** of the hero's own turns (`turns: 2` in `GameManager.HAZARD_EFFECT_RULES`; `_player_afflict_left` / `_rival_afflict_left` count them down, re-exposure resets to 2). Skills, moving, items and fleeing still work. The Attack button is disabled and shows "Disarmed!" if forced; with nothing else to do the turn auto-skips as usual (`_player_attack_can_reach()` is false while disarmed).
- **Rival:** a disarmed rival skips its basic attack (`_rival_disarmed()` in `_enemy_hero_turn()`) but still casts skills and walks toward the player.
- **Background simulation:** `sim_exposure_chance` exposes an invading rival on each effect turn; for 2 turns it takes no basic attack (skills and potions still happen).
- Untested in play. The number of turns is now a general per-effect rule (`turns`, default 1) so other effects can last longer too.

## Seventh zone: The Elderwild (disarm, bees)
Zone: `the_elderwild`. Same rules as The Ironbound Isles: `effect: "disarm"` (2 turns, "Disarmed!", broken-sword badge), 30% `sim_exposure_chance`, rivals avoid the column the same way. Only the visuals differ (`BloomHazardFX` style `"bees"`):
- **Stage 1:** a few bees (6) fly lazy loops around the lower part of the column (`_draw_loose_bees()`).
- **Stage 2:** the bees pull together into a swarm: a drifting golden-brown haze with 40 bees circling inside it (`_draw_bee_swarm()`, `BEE_SWARM_COUNT`), staying until the enemies are done.
- Drawn in code (`_draw_bee()`), untested in play. Tuning: `STYLES["bees"]` colours, bee size (`size.x * 0.05`), swarm time (0.9 s) in `bloom()`.

## Eighth zone: Frostspire (frost bite)
Zone: `frostspire`. Same cycle, exposure, mist-timing and avoidance rules as the other afflicting zones, with `effect: "frostbite"` (2 turns, "Frost bite!", snowflake badge), 30% `sim_exposure_chance`.
- **Stage 1:** a small flurry of snow boils up above the ground (`BloomHazardFX` style `"snow"`, the Scorchlands' cloud).
- **Stage 2:** a snowstorm fills the column (the sandstorm with falling flakes instead of grains).
- **First afflicted turn:** the hero can't walk ("Frozen in place!"). Skills that move the hero still work, as they do while rooted.
- **Both afflicted turns:** the hero's attacks and skills deal half damage, rounded up. Damage-over-time ticks, the companion and guards are not touched.
- **Rival:** same root (`_rival_frost_rooted()`) and half damage (`_frostbitten_level_data()` and `_roll_enemy_hero_damage()`).
- **Background simulation:** half damage for 2 turns; no columns, so no root.
- Untested in play.

## Ninth zone: The Everfrost (frost bite)
Zone: `the_everfrost`. Identical to Frostspire: `effect: "frostbite"`, snow visual, same numbers and rules. Untested in play.

## Tenth zone: The Last Horizon (black mist wall)
Zone: `the_last_horizon`. Same rules as Kingdom of Morvain's mist wall (`effect: "mist_wall"`, 20% `sim_skip_chance`), in black: `BloomHazardFX` style `"black_mist"` and a black `fog_color` for the vision view. Untested in play.

## Eleventh zone: The Iron Abyss (corrosion)
Zone: `the_iron_abyss`. Same cycle, exposure, mist-timing and avoidance rules, with `effect: "corrosion"` (2 turns, "Corroded!", holed-shield badge), 30% `sim_exposure_chance`.
- **Stage 1:** a clump of seaweed grows in the chosen column (`BloomHazardFX` style `"seaweed"`).
- **Stage 2:** the seaweed releases a green-brown mist with drifting spores.
- **Corroded:** the hero's armor becomes -3 (`armor` in the zone entry; an armor already lower stays) on the two afflicted turns, enemy turns included. With the current armor formula that is about 122 damage from a 100 hit.
- **Rival and background simulation:** the same armor drop. Untested in play.

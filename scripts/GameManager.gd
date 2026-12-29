extends Node

# ============================================================
# GAME MANAGER
# ============================================================

# Currently selected zone
var selected_zone: String = ""

# A rival hero who has challenged the player (see EnemyHeroManager.
# get_player_challenger()): zone.gd sets this when the player opens a zone, and
# the Battle scene starts the duel against them straight away.
var pending_challenger_id: String = ""


# ============================================================
# LEVELING
# ============================================================
# XP required to advance from a given level to the next one, e.g.
# LEVEL_XP_REQUIREMENTS[1] = 240 means level 1 -> 2 costs 240 XP.
# Hero XP (PlayerManager's "hero_xp") tracks progress within the
# current level and resets (carrying over any overflow) each time a
# level is gained - see PlayerManager.check_level_up().

const MAX_LEVEL: int = 30

const LEVEL_XP_REQUIREMENTS: Dictionary = {
	1: 240, 2: 400, 3: 520, 4: 600, 5: 680, 6: 760, 7: 800, 8: 900,
	9: 1000, 10: 1100, 11: 1200, 12: 1300, 13: 1400, 14: 1500,
	15: 1600, 16: 1700, 17: 1800, 18: 1900, 19: 2000, 20: 2200,
	21: 2400, 22: 2600, 23: 2800, 24: 3000, 25: 4000, 26: 5000,
	27: 6000, 28: 7000, 29: 8000, 30: 10000,
}


## XP required to advance from `level` to `level + 1`.
## Returns -1 once `level` is at or past MAX_LEVEL, since there's no
## further level to advance to.
func get_xp_required_for_level(level: int) -> int:
	if level >= MAX_LEVEL:
		return -1
	return int(LEVEL_XP_REQUIREMENTS.get(level, -1))


# ------------------------------------------------------------------
# Skill leveling: every "standard" skill can be leveled 1-4, every
# "ultimate" skill 1-3, each level gated behind a hero level - the
# same schedule for every skill of that type. A skill point is earned
# per hero level gained (see PlayerManager.check_level_up) and spent
# to either learn an unlearned skill (at level 1) or push an already-
# learned one up a level, provided the hero is high enough level.
# ------------------------------------------------------------------

const STANDARD_SKILL_LEVEL_UNLOCKS: Dictionary = {1: 1, 2: 3, 3: 5, 4: 7}
const ULTIMATE_SKILL_LEVEL_UNLOCKS: Dictionary = {1: 6, 2: 12, 3: 18}


func get_max_skill_level(skill_type: String) -> int:
	if skill_type == "ultimate":
		return ULTIMATE_SKILL_LEVEL_UNLOCKS.size()
	return STANDARD_SKILL_LEVEL_UNLOCKS.size()


## Hero level required to put a point into `skill_level` of a skill of
## this type. Returns -1 for an out-of-range skill_level (e.g. level 5
## of a standard skill, which caps at 4).
func get_skill_level_unlock_requirement(skill_type: String, skill_level: int) -> int:
	var table: Dictionary = ULTIMATE_SKILL_LEVEL_UNLOCKS if skill_type == "ultimate" else STANDARD_SKILL_LEVEL_UNLOCKS
	return int(table.get(skill_level, -1))


## Returns the mechanical data for one level of a skill - whatever's
## in that skill's "levels" array at index `level - 1` (distance,
## stun_turns, damage_multiplier, radius, cooldown, etc. - varies per
## skill). Skills that don't have per-level data yet (nothing
## implemented beyond a flat cooldown) fall back to just
## {"cooldown": skill.cooldown}.
func get_skill_level_data(skill: Dictionary, level: int) -> Dictionary:
	var levels: Array = skill.get("levels", [])
	if level >= 1 and level <= levels.size():
		return levels[level - 1]
	return {"cooldown": skill.get("cooldown", 0)}


const HIDDEN_SKILL_STAT_KEYS: Array[String] = ["dash"]

## Turns one level's worth of a skill's raw mechanical fields (damage,
## mana_cost, cooldown, dot_damage, stun_turns, radius, ... - the exact
## set varies per skill, see get_skill_level_data()) into a human-
## readable, one-stat-per-line summary, e.g. "Damage: 100\nMana Cost:
## 50\nCooldown: 5". Used wherever a skill's description is shown for
## the player to pick from (zone.gd's starting-skill picker, battle.gd's
## learn/upgrade popup) so the numbers behind the flavor text are
## visible before committing. Field order follows however each skill's
## own "levels" entry was written (Dictionary keys preserve insertion
## order in GDScript), which is already the sensible reading order
## every skill definition above was authored in. A "_pct" suffixed key
## is shown as a percentage of its raw 0..1 fraction instead, with
## "Pct" dropped from the label.
func format_skill_level_stats(level_data: Dictionary) -> String:
	var lines: PackedStringArray = []
	for key in level_data.keys():
		# Animation-only flags (Withering Pursuit's dash) aren't stats.
		if key in HIDDEN_SKILL_STAT_KEYS:
			continue
		var raw_value = level_data[key]
		if key == "spread_radius":
			lines.append("Radius: %s" % _format_skill_stat_value(raw_value))
		elif str(key).ends_with("_pct"):
			var label: String = str(key).trim_suffix("_pct").capitalize()
			lines.append("%s: %s%%" % [label, _format_pct_value(float(raw_value) * 100.0)])
		else:
			lines.append("%s: %s" % [str(key).capitalize(), _format_skill_stat_value(raw_value)])
	return "\n".join(lines)


## Short area-of-effect note appended to a skill's description in the
## skill popups: radius 1 reaches one column in front and behind, bigger
## radii cover a few steps in every direction. Empty for non-AoE levels.
func get_skill_radius_hint(level_data: Dictionary) -> String:
	var radius: int = int(level_data.get("radius", level_data.get("spread_radius", 0)))
	if radius <= 0:
		return ""
	if radius == 1:
		return "Area: in front and behind."
	return "Area: a few steps in all directions."


## A percentage in points (1.35 for 1.35%): whole numbers print without a
## decimal ("35"), anything else keeps up to two places with trailing zeros
## dropped ("1.35", "2.5").
func _format_pct_value(points: float) -> String:
	if is_equal_approx(points, roundf(points)):
		return str(int(roundf(points)))
	var text: String = "%.2f" % points
	return text.rstrip("0").rstrip(".")


## A whole-number float (the overwhelming majority of skill level
## fields - GDScript dictionary literals like {"damage": 100} still
## store 100 as a float) prints as "100", not "100.0"; a genuinely
## fractional one (e.g. a 0.75 damage_multiplier not caught by the
## "_pct" convention above) keeps one decimal place. Anything else
## (int, String) just stringifies as-is.
func _format_skill_stat_value(raw_value) -> String:
	if typeof(raw_value) == TYPE_FLOAT:
		if is_equal_approx(raw_value, roundf(raw_value)):
			return str(int(raw_value))
		return "%.1f" % raw_value
	return str(raw_value)


# ------------------------------------------------------------------
# Derived stats: strength/agility/intelligence are the only stats
# that grow directly from level_up. Everything below is calculated
# from how far a stat has grown past the hero's base value - HP,
# armor, mana and damage are never stored/grown directly.
#   +1 Strength     -> +HP_PER_STRENGTH max HP
#   +1 Agility      -> +ARMOR_PER_AGILITY armor
#   +1 Intelligence -> +MANA_PER_INTELLIGENCE max mana
#   +1 to a hero's main_stat -> +DAMAGE_PER_MAIN_STAT damage (both
#   ends of the min-max range), on top of the strength/agility/
#   intelligence bonuses above (a Strength hero's main stat growth
#   also feeds its HP bonus, for example - the two aren't exclusive).
# ------------------------------------------------------------------
const HP_PER_STRENGTH: float = 22.0
const ARMOR_PER_AGILITY: float = 0.167
const MANA_PER_INTELLIGENCE: float = 12.0
const DAMAGE_PER_MAIN_STAT: float = 3.0



## Computes a hero's effective hp/mana/armor/damage from how far
## strength/agility/intelligence have grown past that hero's base
## stats. `hero_static` is the hero's definition (from get_hero_by_id
## or a zone's "heroes" array) - its "stats" dict supplies the base
## values and "main_stat" decides which attribute feeds damage.
## Returns {hp, mana, armor, damage} ready to drop into a stats dict -
## "damage" comes back as a "min-max" string like the base value.
func compute_derived_stats(hero_static: Dictionary, current_strength: float, current_agility: float, current_intelligence: float) -> Dictionary:
	var base_stats: Dictionary = hero_static.get("stats", {})
	var base_strength: float = float(base_stats.get("strength", 0))
	var base_agility: float = float(base_stats.get("agility", 0))
	var base_intelligence: float = float(base_stats.get("intelligence", 0))

	var bonus_hp: float = (current_strength - base_strength) * HP_PER_STRENGTH
	var bonus_armor: float = (current_agility - base_agility) * ARMOR_PER_AGILITY
	var bonus_mana: float = (current_intelligence - base_intelligence) * MANA_PER_INTELLIGENCE

	var current_main_value: float = current_strength
	var base_main_value: float = base_strength
	match str(hero_static.get("main_stat", "")).to_lower():
		"agility":
			current_main_value = current_agility
			base_main_value = base_agility
		"intelligence":
			current_main_value = current_intelligence
			base_main_value = base_intelligence
		"universal":
			# A universal hero's damage grows from all three attributes
			# together rather than from a single one.
			current_main_value = current_strength + current_agility + current_intelligence
			base_main_value = base_strength + base_agility + base_intelligence

	# A hero can carry its own "damage_per_main_stat" to fine-tune how fast its
	# damage grows without touching its attribute growth (HP, mana, armor).
	var damage_per_main: float = float(hero_static.get("damage_per_main_stat", DAMAGE_PER_MAIN_STAT))
	var bonus_damage: float = (current_main_value - base_main_value) * damage_per_main

	var damage_parts: PackedStringArray = str(base_stats.get("damage", "0-0")).split("-")
	var base_damage_min: float = float(damage_parts[0]) if damage_parts.size() > 0 else 0.0
	var base_damage_max: float = float(damage_parts[1]) if damage_parts.size() > 1 else base_damage_min

	return {
		"hp": float(base_stats.get("hp", 0)) + bonus_hp,
		"mana": float(base_stats.get("mana", 0)) + bonus_mana,
		"armor": float(base_stats.get("armor", 0)) + bonus_armor,
		"damage": "%d-%d" % [roundi(base_damage_min + bonus_damage), roundi(base_damage_max + bonus_damage)],
	}


# ============================================================
# ZONE STAGES
# ============================================================
# Every zone's battle plays out over up to MAX_ZONE_STAGE waves in a
# row, fought inside a single Battle scene instance (killing every
# enemy in a stage reloads the next stage's enemies in place rather
# than returning to the Map) - see battle.gd's _handle_victory() and
# _advance_to_next_stage(). A zone that's been fully cleared (all
# stages beaten in one run, no fleeing) is marked via
# PlayerManager.set_zone_cleared(), but every new entry still starts
# back at stage 1 - see PlayerManager.get_zone_start_stage().

const MAX_ZONE_STAGE: int = 3

# How many melee/ranged enemies spawn at each stage. If a zone
# doesn't have that many distinct melee/ranged templates in its
# "enemies" list, battle.gd just cycles through the ones it has.
const STAGE_ENEMY_COUNTS: Dictionary = {
	1: {"melee": 3, "range": 1},
	2: {"melee": 4, "range": 1},
	3: {"melee": 5, "range": 2},
}

# How many melee/ranged enemies a reinforcement wave spawns - battle.gd's
# _spawn_reinforcements(), triggered every REINFORCEMENT_INTERVAL turns
# the current stage/fight is still going. Deliberately smaller than that
# same stage's own STAGE_ENEMY_COUNTS above (a late top-up, not a second
# full wave), but built the same way - see _build_stage_enemy_def() -
# using whichever stage is CURRENTLY loaded when reinforcements arrive,
# so they come in scaled to match everything else already on the field.
const REINFORCEMENT_ENEMY_COUNTS: Dictionary = {
	1: {"melee": 2, "range": 1},
	2: {"melee": 2, "range": 2},
	3: {"melee": 3, "range": 2},
}

# A hero fight's reinforcement waves are a full wave of this stage (counts and
# stat bonuses) - wave 2, not the stage-3 wave the fight itself sits on.
const HERO_FIGHT_REINFORCEMENT_STAGE: int = 2

# When a stage's first reinforcement wave arrives and how often the next ones
# follow, in turns. The last stage gives more room before its first wave.
const STAGE_REINFORCEMENT_INTERVAL: Dictionary = {1: 13, 2: 13, 3: 18}
const STAGE_REINFORCEMENT_REPEAT: Dictionary = {1: 10, 2: 10, 3: 12}


func get_reinforcement_interval(stage: int) -> int:
	return int(STAGE_REINFORCEMENT_INTERVAL.get(stage, 13))


func get_reinforcement_repeat(stage: int) -> int:
	return int(STAGE_REINFORCEMENT_REPEAT.get(stage, 10))


# ---- Zone hazards (see TERRAIN_DESIGN.md) ----
# One entry per hazardous zone, shared by the real fight (battle.gd) and the
# background simulation (EnemyHeroManager) so both read the same numbers.
#   interval:        turns between blooms; the hint shows on turn interval-1
#                    and the effect on turn interval (3/4, 7/8, ...).
#   miss_chance:     chance a poisoned hero's attack/targeted skill misses.
#   sim_exposure_chance: background sim only - chance a hero away from home
#                    ends up exposed to each bloom (the sim has no columns).
#   flower:          which BloomHazardFX style is drawn ("lotus", "bell" or "sand").
#   text_color:      colour of the "Poisoned!" / "Missed!" / "Blinded!" text.
#   effect:          "poison" (default) - attacks and targeted skills may miss
#                    (miss_chance); "blind" - the hero only sees the adjacent
#                    columns, so attacks and targeted skills can only pick
#                    targets there.
#                    "disarm" - the hero can't make normal attacks for the
#                    affliction's turns (2); skills still work;
#                    "frostbite" - the hero can't move on their next turn and
#                    deals half damage (rounded up) for two turns;
#                    "corrosion" - the hero's armor becomes `armor` (-3) for
#                    two turns, enemy turns included;
#                    "mist_wall" - the column becomes a wall of mist that
#                    blocks sight (no affliction): see battle.gd's
#                    _vision_between().
#   fog_color:       mist wall only, optional - colour of the fog the hero
#                    sees through (default the pale grey-white).
#   column_height:   optional, fraction of the screen height the hazard's
#                    column FX stands (default 0.4; the mist wall is taller).
#   sim_skip_chance: blind / mist wall zones, background sim only - chance an
#                    invading rival skips its whole turn on each effect turn
#                    (4, 8, ...).
const ZONE_HAZARDS: Dictionary = {
	"the_iron_abyss": {"interval": 4, "effect": "corrosion", "armor": -3.0, "sim_exposure_chance": 0.3, "flower": "seaweed", "text_color": Color(0.72, 0.74, 0.3, 1.0)},
	"the_elderwild": {"interval": 4, "effect": "disarm", "sim_exposure_chance": 0.3, "flower": "bees", "column_height": 0.5, "text_color": Color(1.0, 0.8, 0.25, 1.0)},
	"the_ironbound_isles": {"interval": 4, "effect": "disarm", "sim_exposure_chance": 0.3, "flower": "wave", "column_height": 0.5, "text_color": Color(1.0, 0.4, 0.38, 1.0)},
	"drowned_empire": {"interval": 4, "effect": "blind", "sim_skip_chance": 0.3, "flower": "ink", "column_height": 0.55, "text_color": Color(0.4, 0.8, 0.78, 1.0)},
	"kingdom_of_morvain": {"interval": 4, "effect": "mist_wall", "sim_skip_chance": 0.2, "flower": "mist", "column_height": 0.55, "text_color": Color(0.85, 0.89, 0.94, 1.0)},
	"the_blackbloom": {"interval": 4, "miss_chance": 0.4, "sim_exposure_chance": 0.25, "flower": "lotus", "text_color": Color(0.78, 0.5, 1.0, 1.0)},
	"the_verdant_scar": {"interval": 4, "miss_chance": 0.4, "sim_exposure_chance": 0.25, "flower": "bell", "text_color": Color(1.0, 0.45, 0.42, 1.0)},
	"scorchlands": {"interval": 4, "effect": "blind", "sim_skip_chance": 0.3, "flower": "sand", "text_color": Color(0.95, 0.78, 0.45, 1.0)},
	"frostspire": {"interval": 4, "effect": "frostbite", "sim_exposure_chance": 0.3, "flower": "snow", "text_color": Color(0.62, 0.86, 1.0, 1.0)},
	"the_everfrost": {"interval": 4, "effect": "frostbite", "sim_exposure_chance": 0.3, "flower": "snow", "text_color": Color(0.62, 0.86, 1.0, 1.0)},
	"the_last_horizon": {"interval": 4, "effect": "mist_wall", "sim_skip_chance": 0.2, "flower": "black_mist", "column_height": 0.55, "fog_color": Color(0.015, 0.01, 0.025, 1.0), "text_color": Color(0.7, 0.66, 0.8, 1.0)},
}

# What each hazard `effect` means for the rules shared by every hazard. A new
# effect only has to be listed here (anything unlisted behaves like "poison"):
#   afflicts: standing in / crossing the hazard afflicts a hero next turn
#             (poison, blind). False for effects that only change the field.
#   avoid:    how a rival hero keeps clear of the hazard on its own moves
#             (battle.gd's _rival_avoids_hazard_column()):
#               "cross" - never end in the hinted column, never cross or end
#                         in it while the effect is up;
#               "end"   - only never end a move in the hinted/active column
#                         (passing through is harmless);
#               "none"  - no avoidance.
# A zone's ZONE_HAZARDS entry may override either key.
#   turns:    how many of the hero's own turns the affliction lasts (default 1).
const HAZARD_EFFECT_RULES: Dictionary = {
	"poison": {"afflicts": true, "avoid": "cross", "turns": 2},
	"blind": {"afflicts": true, "avoid": "cross", "turns": 1},
	"disarm": {"afflicts": true, "avoid": "cross", "turns": 2},
	"frostbite": {"afflicts": true, "avoid": "cross", "turns": 2},
	"corrosion": {"afflicts": true, "avoid": "cross", "turns": 2},
	"mist_wall": {"afflicts": false, "avoid": "end", "turns": 1},
}


## Skills that pick a single enemy to hit (battle.gd's _targeting_purpose,
## which is also the skill id) - poisoned makes these miss. AoE skills,
## skills with no target and skills that hit what lies in a path or around
## the caster are deliberately NOT here.
const POISON_MISSABLE_SKILLS: Array = [
	"thornbind", "whisper_of_the_veil", "drowned_surge", "undertow", "deathlight_lure",
	"mind_devourer", "sleepless_curse", "the_terror_within", "hope_of_the_fallen",
	"moonfall_lance", "shackles", "chainfire", "cinderbomb", "three_cheers",
	"kiss_the_wastes", "mark_of_stillness", "the_hollow_cold", "touch_of_the_first_cold",
	"return_to_the_void", "maddening_roar", "the_hunger_calls", "rimecleaver",
	"winters_grip", "frostbound_rupture", "charge", "glacier_breaker", "sanguine_bloom",
]


## The hazard of a zone, or an empty Dictionary if it has none.
func get_zone_hazard(zone_id: String) -> Dictionary:
	return ZONE_HAZARDS.get(zone_id, {})


## One rule of a zone's hazard ("afflicts" or "avoid"): the zone's own
## override if it has one, else its effect's default (HAZARD_EFFECT_RULES).
func get_hazard_rule(zone_id: String, rule: String) -> Variant:
	var hazard: Dictionary = get_zone_hazard(zone_id)
	if hazard.has(rule):
		return hazard[rule]
	var defaults: Dictionary = HAZARD_EFFECT_RULES.get(str(hazard.get("effect", "poison")), HAZARD_EFFECT_RULES["poison"])
	return defaults.get(rule)

# hp/damage bonus each stage adds ON TOP OF the enemy's base stats -
# and, like gold below, it's cumulative: each stage contributes its
# own increment on top of whatever the previous stage already added
# (stage 3 = stage 2's +30/+3 plus its own +45/+4 = +75/+7 over base).
const STAGE_STAT_BONUS_PER_STAGE: Dictionary = {
	1: {"hp": 0, "damage": 0},
	2: {"hp": 45, "damage": 3},
	3: {"hp": 68, "damage": 4},
}

# Gold bonus per enemy works the same cumulative way - each stage adds
# its own increment on top of whatever gold bonus the previous stage
# already had (stage 3 = stage 2's +3 plus its own +4 = +7 over the
# base "gold" range), not the stage's number alone.
const STAGE_GOLD_BONUS_PER_STAGE: Dictionary = {
	1: 0,
	2: 3,
	3: 4,
}


# Creeps grow with the level of whoever fights them (the player's hero, or a
# rival hero in the background simulation), so a levelled-up hero with a few
# items doesn't just roll over every wave. Every CREEP_SCALING_LEVELS_PER_STEP
# levels (5, 10, 15...) creeps get one step stronger: +hp%, +damage% and flat
# +armor, up to CREEP_SCALING_MAX_LEVEL. XP and gold are deliberately NOT
# scaled, so levelling doesn't feed on itself.
const CREEP_SCALING_LEVELS_PER_STEP: int = 5
const CREEP_SCALING_MAX_LEVEL: int = 25
const CREEP_HP_PER_STEP: float = 0.10
const CREEP_DAMAGE_PER_STEP: float = 0.20
const CREEP_ARMOR_PER_STEP: float = 0.15


## A copy of `creep_def` with its hp/damage/armor scaled for a hero of
## `level` (the def itself is returned untouched below the first step).
## `share` scales the whole effect, e.g. 0.33 for a third of it.
func scale_creep_for_level(creep_def: Dictionary, level: int, share: float = 1.0) -> Dictionary:
	var steps: float = float(clampi(level, 1, CREEP_SCALING_MAX_LEVEL) / CREEP_SCALING_LEVELS_PER_STEP) * share
	if steps <= 0.0:
		return creep_def
	var scaled: Dictionary = creep_def.duplicate()
	scaled["hp"] = roundf(float(creep_def.get("hp", 0)) * (1.0 + CREEP_HP_PER_STEP * steps))
	scaled["damage"] = roundf(float(creep_def.get("damage", 0)) * (1.0 + CREEP_DAMAGE_PER_STEP * steps))
	scaled["armor"] = float(creep_def.get("armor", 0)) + CREEP_ARMOR_PER_STEP * steps
	return scaled


func get_stage_enemy_counts(stage: int) -> Dictionary:
	return STAGE_ENEMY_COUNTS.get(stage, STAGE_ENEMY_COUNTS[1])


func get_reinforcement_enemy_counts(stage: int) -> Dictionary:
	return REINFORCEMENT_ENEMY_COUNTS.get(stage, REINFORCEMENT_ENEMY_COUNTS[1])


## Total hp/damage bonus for `stage`, built by summing every stage's
## own increment from stage 2 up through `stage` (stage 1 is always
## +0) - same cumulative approach as get_stage_cumulative_gold_bonus().
func get_stage_stat_bonus(stage: int) -> Dictionary:
	var total_hp: float = 0.0
	var total_damage: float = 0.0
	for s in range(2, stage + 1):
		var increment: Dictionary = STAGE_STAT_BONUS_PER_STAGE.get(s, {})
		total_hp += float(increment.get("hp", 0))
		total_damage += float(increment.get("damage", 0))
	return {"hp": total_hp, "damage": total_damage}


## Total gold bonus for `stage`, built by summing every stage's own
## increment from stage 2 up through `stage` (stage 1 is always +0).
func get_stage_cumulative_gold_bonus(stage: int) -> int:
	var total: int = 0
	for s in range(2, stage + 1):
		total += int(STAGE_GOLD_BONUS_PER_STAGE.get(s, 0))
	return total


# ============================================================
# ZONE DATA
# ============================================================
# "background" is optional per zone - point it at a texture path
# (e.g. "res://assets/zones/the_veiled_reach.jpg") once you have per-region art.
# Leave it "" to use the hero's own background - or, for a zone with no
# heroes yet, the shared mist-drowned one (zone.gd's EMPTY_ZONE_BACKGROUND).

var zones: Dictionary = {

	"the_veiled_reach": {
		"name": "The Veiled Reach",
		"description": "A frozen land hidden beneath an eternal winter.",
		"music": "the_veiled_reach",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_iron_abyss": {
		"name": "The Iron Abyss",
		"description": "The Iron Abyss is a vast prison buried within the deepest reaches of the ocean, its labyrinthine corridors sealed behind layers of iron and ancient machinery.  
		Built into a bottomless trench, the prison was created to contain creatures too violent, cunning, or unnatural to ever walk the surface again. Its flooded cells hold killers, raiders, and things that no longer resemble the beings they once were.  
		Few prisoners have ever escaped the Abyss. Fewer still survived the journey to the surface. Among them is a single fugitive whose name has become a whispered legend among the creatures of the deep.",
		"music": "the_iron_abyss",
		"heroes": [
			{
				"id": "veyrik",
				"name": "Veyrik",
				"image": "res://assets/heroes/Veyrik.png",
				"background": "res://assets/zones/the_iron_abyss.jpg",
				"range_type": "Melee",
				"main_stat": "Agility",
				"damage_per_main_stat": 5.5,
				"stats": {
					"strength": 20,
					"agility": 21,
					"intelligence": 16,
					"range": 150,
					"hp": 560,
					"mana": 260,
					"armor": 1.5,
					"damage": "83-92",
					"speed": 1
				},
				"skills": [
					{
						"id": "leeching_hunger",
						"name": "Leeching Hunger",
						"type": "standard",
						"description": "Veyrik awakens a ravenous hunger within himself. For several turns, his next attacks feed on the victim, healing Veyrik for a share of the damage they deal.",
						"levels": [
							{"attacks": 3, "lifesteal_pct": 0.30, "duration": 4, "mana_cost": 30, "cooldown": 3},
							{"attacks": 3, "lifesteal_pct": 0.40, "duration": 4, "mana_cost": 35, "cooldown": 3},
							{"attacks": 4, "lifesteal_pct": 0.50, "duration": 5, "mana_cost": 40, "cooldown": 3},
							{"attacks": 4, "lifesteal_pct": 0.60, "duration": 5, "mana_cost": 45, "cooldown": 3}
						]
					},
					{
						"id": "abyssal_spasm",
						"name": "Abyssal Spasm",
						"type": "standard",
						"description": "Veyrik violently convulses, releasing a burst of unnatural force around himself. Enemies caught within it suffer damage and are silenced.",
						"levels": [
							{"damage_multiplier": 0.75, "radius": 1, "mana_cost": 65, "cooldown": 4},
							{"damage_multiplier": 1.0, "radius": 1, "mana_cost": 70, "cooldown": 4},
							{"damage_multiplier": 1.25, "radius": 1, "mana_cost": 75, "cooldown": 3},
							{"damage_multiplier": 1.5, "radius": 1, "mana_cost": 80, "cooldown": 3}
						]
					},
					{
						"id": "barbed_lunge",
						"name": "Barbed Lunge",
						"type": "standard",
						"description": "Veyrik launches himself forward with violent speed, impaling the first enemy he reaches and leaving them stunned.",
						"levels": [
							{"distance": 2, "stun_turns": 1, "mana_cost": 75, "cooldown": 5},
							{"distance": 3, "stun_turns": 1, "mana_cost": 80, "cooldown": 5},
							{"distance": 3, "stun_turns": 2, "mana_cost": 90, "cooldown": 4},
							{"distance": 4, "stun_turns": 2, "mana_cost": 100, "cooldown": 4}
						]
					},
					{
						"id": "depthsveil",
						"name": "Depthsveil",
						"type": "ultimate",
						"description": "Ultimate: Veyrik slips beneath a veil of unnatural darkness, becoming invisible and untouchable. His next attack while concealed tears into his victim for bonus damage equal to a share of his maximum damage, and ends the veil early. If he does not attack, the effect eventually fades.",
						"levels": [
							{"duration": 2, "bonus_damage_pct": 1.0, "mana_cost": 80, "cooldown": 8},
							{"duration": 3, "bonus_damage_pct": 1.5, "mana_cost": 90, "cooldown": 7},
							{"duration": 4, "bonus_damage_pct": 2.0, "mana_cost": 100, "cooldown": 6}
						]
					}
				],
				"level_up": {
					"strength": 2.2,
					"agility": 1.3,
					"intelligence": 1.6
				},
			}
		],
		"enemies": [
			{
				"id": "the_iron_abyss_melee",
				"name": "Iron Abyss melee creep",
				"image": "res://assets/enemies/the_iron_abyss_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_iron_abyss_melee_2",
				"name": "Iron Abyss melee creep",
				"image": "res://assets/enemies/the_iron_abyss_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_iron_abyss_range",
				"name": "Iron Abyss range creep",
				"image": "res://assets/enemies/the_iron_abyss_range.png",
				"type": "range",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 69,
				"gold": "43-52",
				"projectile": "abyss_arrow"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/the_iron_abyss.jpg",
		"battle_background": "res://assets/battle_areas/the_iron_abyss_area.png"
	},

	"the_elderwild": {
		"name": "The Elderwild",
		"description": "The Elderwild is an ancient forest hidden beyond the northern reaches, where towering pines blot out the sky and the light rarely reaches the forest floor. No kingdom claims the land, and few travelers willingly venture beyond its outer paths.  
		Deep within the woods, the boundary between nature and something far older begins to fade. Those who enter the Elderwild often speak of hearing movement between the trees, even when nothing is there. Some claim the forest watches them. Others never return to tell their story.",
		"music": "the_elderwild",
		"heroes": [
			{
				"id": "erynd",
				"name": "Erynd",
				"image": "res://assets/heroes/Erynd.png",
				"background": "res://assets/zones/The Elderwild.jpg",
				"range_type": "Range",
				"main_stat": "Agility",
				"damage_per_main_stat": 4.2,
				"attack_effect": "vine_lash",
				"attack_origin": Vector2(0.85, 0.31),
				"stats": {
					"strength": 17,
					"agility": 24,
					"intelligence": 13,
					"range": 550,
					"hp": 473,
					"mana": 220,
					"armor": 3.4,
					"damage": "50-55",
					"speed": 1
				},
				"skills": [
					{
						"id": "elderwild_companion",
						"name": "Elderwild Companion",
						"type": "standard",
						"description": "Erynd calls upon the ancient spirit of the Elderwild, taking shape as a massive spectral bear that fights at his side until slain. When the companion is slain, the bond tears violently, causing Erynd to lose 20% of his maximum HP, though the backlash can never kill him. At its highest level the beast also heals itself for a share of the damage it deals.",
						"levels": [
							{"hp_pct": 0.40, "damage_pct": 0.45, "armor": 3.0, "speed": 1, "mana_cost": 80, "cooldown": 8},
							{"hp_pct": 0.50, "damage_pct": 0.55, "armor": 4.0, "speed": 1, "mana_cost": 90, "cooldown": 7},
							{"hp_pct": 0.60, "damage_pct": 0.65, "armor": 5.5, "speed": 1, "mana_cost": 100, "cooldown": 6},
							{"hp_pct": 0.70, "damage_pct": 0.75, "armor": 7.0, "speed": 2, "bear_lifesteal_pct": 0.30, "mana_cost": 110, "cooldown": 5}
						]
					},
					{
						"id": "thornbind",
						"name": "Thornbind",
						"type": "standard",
						"description": "Erynd awakens the roots beneath a targeted enemy, binding it to the earth. The victim cannot move and is silenced while bound, though it can still attack if an enemy is within range. Ancient thorns continue to tear into the trapped foe, dealing damage over time for the duration of the binding.",
						"levels": [
							{"root_turns": 1, "silence_turns": 1, "dot_damage": 30, "dot_duration": 2, "mana_cost": 50, "cooldown": 3},
							{"root_turns": 1, "silence_turns": 1, "dot_damage": 48, "dot_duration": 2, "mana_cost": 55, "cooldown": 3},
							{"root_turns": 2, "silence_turns": 2, "dot_damage": 70, "dot_duration": 3, "mana_cost": 60, "cooldown": 4},
							{"root_turns": 2, "silence_turns": 2, "dot_damage": 95, "dot_duration": 3, "mana_cost": 65, "cooldown": 4}
						]
					},
					{
						"id": "wildbond",
						"name": "Wildbond",
						"type": "standard",
						"description": "Erynd strengthens his bond with the living wilderness, hardening his body and drawing vitality from those he strikes. He gains bonus armor and restores a portion of his health whenever he or his companion deal damage. The Wildbond feeds only on physical attacks; skill damage cannot trigger its healing.",
						"levels": [
							{"lifesteal_pct": 0.15, "bonus_armor": 2, "duration": 3, "mana_cost": 50, "cooldown": 5},
							{"lifesteal_pct": 0.25, "bonus_armor": 3, "duration": 3, "mana_cost": 55, "cooldown": 5},
							{"lifesteal_pct": 0.35, "bonus_armor": 4, "duration": 4, "mana_cost": 60, "cooldown": 4},
							{"lifesteal_pct": 0.4, "bonus_armor": 5, "duration": 4, "mana_cost": 65, "cooldown": 4}
						]
					},
					{
						"id": "blood_of_the_wild",
						"name": "Blood of the Wild",
						"type": "passive",
						"description": "Passive: when Erynd is brought below half of his maximum HP, the ancient beast within him awakens. Erynd and his Elderwild Companion move faster and suffer reduced damage while he remains wounded. The effect fades only after Erynd recovers to 80% of his maximum HP or higher.",
						"levels": [
							{"bonus_movement": 1, "damage_reduction_pct": 0.05},
							{"bonus_movement": 1, "damage_reduction_pct": 0.10},
							{"bonus_movement": 2, "damage_reduction_pct": 0.15},
							{"bonus_movement": 2, "damage_reduction_pct": 0.20}
						]
					},
					{
						"id": "beast_of_the_elderwild",
						"name": "Beast of the Elderwild",
						"type": "ultimate",
						"description": "Ultimate: Erynd surrenders himself to the ancient spirit bound within his blood, transforming into a monstrous bear-like beast. The transformation grants bonus HP and increased damage. While transformed, Erynd fights only at melee range, regardless of his normal attack range.",
						"levels": [
							{"bonus_hp": 220, "bonus_damage_pct": 0.35, "duration": 4, "mana_cost": 100, "cooldown": 10},
							{"bonus_hp": 340, "bonus_damage_pct": 0.55, "duration": 5, "mana_cost": 110, "cooldown": 9},
							{"bonus_hp": 500, "bonus_damage_pct": 0.75, "duration": 6, "mana_cost": 120, "cooldown": 8}
						]
					}
				],
				"level_up": {
					"strength": 2.2,
					"agility": 1.6,
					"intelligence": 1.6
				},
			}
		],
		"enemies": [
			{
				"id": "the_elderwild_melee",
				"name": "Elderwild melee creep",
				"image": "res://assets/enemies/the_elderwild_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_elderwild_melee_2",
				"name": "Elderwild melee creep",
				"image": "res://assets/enemies/the_elderwild_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_elderwild_range",
				"name": "Elderwild range creep",
				"image": "res://assets/enemies/the_elderwild_range.png",
				"type": "range",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 69,
				"gold": "43-52",
				"projectile": "thorn_quill"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/The Elderwild.jpg",
		"battle_background": "res://assets/battle_areas/Elderwild_area.png"
	},

	"kingdom_of_morvain": {
		"name": "Kingdom of Morvain",
		"description": "The Kingdom of Morvain was once a prosperous realm, hidden beneath a veil of unnatural mist that slowly crept in from the surrounding valleys. As the years passed, the mist grew thicker, and so did the ambitions of the kingdom's rulers.
		The last king became obsessed with the strange power within the mist, believing it could grant him dominion over life and death. His pursuit of forbidden magic consumed the royal court, leaving the kingdom fractured by madness, betrayal, and bloodshed.
		Now Morvain is a forsaken kingdom, its ruined halls and forgotten villages swallowed by the mist. Those who still wander its roads speak of figures moving within the fog and voices calling from places where no living soul should remain.
		Deep within the heart of Morvain, the mist has taken on a will of its own.",
		"music": "kingdom_of_morvain",
		"heroes": [
			{
				"id": "morvael",
				"name": "Morvael, the Mistborn",
				"image": "res://assets/heroes/Morvael.png",
				"background": "res://assets/zones/kingdom_of_morvain.jpg",
				"range_type": "Melee",
				"main_stat": "Strength",
				"damage_per_main_stat": 3.4,
				"stats": {
					"strength": 22,
					"agility": 23,
					"intelligence": 19,
					"range": 150,
					"hp": 604,
					"mana": 303,
					"armor": 3.8,
					"damage": "60-75",
					"speed": 1
				},
				"skills": [
					{
						"id": "whisper_of_the_veil",
						"name": "Whisper of the Veil",
						"type": "standard",
						"description": "Morvael sends a tendril of living mist toward a target. Against an enemy, the mist tears away at its life force, dealing damage. When directed into Morvael himself (double tap the skill button), the mist consumes a portion of his physical essence before knitting his form back together, costing HP but restoring more in return.",
						"levels": [
							{"heal": 80, "damage": 150, "range": 3, "hp_cost": 30, "mana_cost": 35, "cooldown": 3},
							{"heal": 120, "damage": 210, "range": 3, "hp_cost": 40, "mana_cost": 40, "cooldown": 3},
							{"heal": 160, "damage": 280, "range": 3, "hp_cost": 50, "mana_cost": 45, "cooldown": 2},
							{"heal": 200, "damage": 350, "range": 3, "hp_cost": 60, "mana_cost": 50, "cooldown": 2}
						]
					},
					{
						"id": "veil_of_the_forgotten",
						"name": "Veil of the Forgotten",
						"type": "standard",
						"description": "Morvael surrounds himself with a dense veil of living mist that absorbs incoming damage and strips away all negative effects upon its formation. If the veil is broken by force, the imprisoned mist erupts outward, lashing nearby enemies with the echoes of those lost within Morvain.",
						"levels": [
							{"shield_hp": 120, "aoe_damage": 100, "radius": 0, "duration": 3, "mana_cost": 50, "cooldown": 5},
							{"shield_hp": 170, "aoe_damage": 145, "radius": 0, "duration": 3, "mana_cost": 55, "cooldown": 5},
							{"shield_hp": 230, "aoe_damage": 200, "radius": 1, "duration": 4, "mana_cost": 60, "cooldown": 4},
							{"shield_hp": 280, "aoe_damage": 250, "radius": 1, "duration": 4, "mana_cost": 65, "cooldown": 4}
						]
					},
					{
						"id": "mark_of_the_mist",
						"name": "Mark of the Mist",
						"type": "passive",
						"description": "Passive: every attack leaves a fragment of Morvael's mist clinging to the target. The fragments accumulate with each successive strike. When enough mist has gathered, it consumes the victim's voice and vitality, silencing them and dealing damage over time. The fragments dissipate if the target remains untouched for 3 turns.",
						"levels": [
							{"hits_to_activate": 3, "silence_turns": 1, "dot_damage": 40, "dot_duration": 2},
							{"hits_to_activate": 3, "silence_turns": 1, "dot_damage": 65, "dot_duration": 2},
							{"hits_to_activate": 2, "silence_turns": 2, "dot_damage": 95, "dot_duration": 3},
							{"hits_to_activate": 2, "silence_turns": 2, "dot_damage": 135, "dot_duration": 3}
						]
					},
					{
						"id": "the_mist_remembers",
						"name": "The Mist Remembers",
						"type": "ultimate",
						"auto_activate": true,
						"description": "Ultimate: Not cast - automatically activates when Morvael's HP falls to this level's threshold. For the duration, the mist refuses to let its creation disperse. Every attack that would harm Morvael is instead consumed by the mist and transformed into healing.",
						"levels": [
							{"auto_activate_hp_pct": 0.3, "duration": 3, "heal_conversion_pct": 0.65, "cooldown": 12},
							{"auto_activate_hp_pct": 0.3, "duration": 4, "heal_conversion_pct": 0.65, "cooldown": 11},
							{"auto_activate_hp_pct": 0.3, "duration": 5, "heal_conversion_pct": 0.65, "cooldown": 10}
						]
					},
				],
				"level_up": {
					"strength": 2.2,
					"agility": 1.3,
					"intelligence": 1.6
				},
			}
		],
		"enemies": [
			{
				"id": "kingdom_of_morvain_melee",
				"name": "Kingdom of Morvain melee creep",
				"image": "res://assets/enemies/kingdom_of_morvain_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "kingdom_of_morvain_melee_2",
				"name": "Kingdom of Morvain melee creep",
				"image": "res://assets/enemies/kingdom_of_morvain_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "kingdom_of_morvain_range",
				"name": "Kingdom of Morvain range creep",
				"image": "res://assets/enemies/kingdom_of_morvain_range.png",
				"type": "range",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 69,
				"gold": "43-52",
				"projectile": "mist_skull"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/kingdom_of_morvain.jpg",
		"battle_background": "res://assets/battle_areas/kingdom_of_morvain_area.jpg"
	},

	"the_ironbound_isles": {
		"name": "The Ironbound Isles",
		"description": "The Ironbound Isles are a rugged chain of islands surrounded by treacherous seas, where iron and salt have shaped the lives of their people for generations. Their shipyards and forges produce some of the finest steel in the known world, while their formidable fleet guards the narrow waters between the islands.
		For centuries, the islanders believed the open sea belonged to them. That belief ended when something ancient began rising from the depths. Ships vanished without a trace, coastal settlements were found abandoned, and survivors spoke of shapes moving beneath the waves.
		The islands endured, but their people were changed by the horrors they witnessed. Their once-proud navy now patrols waters that few sailors willingly cross, armed not only against rival kingdoms, but against whatever waits beneath the black surface.",
		"music": "the_ironbound_isles",
		"heroes": [
			{
				"id": "kaelen_varr",
				"name": "Kaelen Varr, the Drowned Captain",
				"image": "res://assets/heroes/Kaelen_Varr.png",
				"attack_sound": "sword",
				"background": "res://assets/zones/the_ironbound_isles.jpg",
				"range_type": "Melee",
				"main_stat": "Strength",
				"damage_per_main_stat": 3.2,
				"stats": {
					"strength": 24,
					"agility": 14,
					"intelligence": 18,
					"range": 150,
					"hp": 648,
					"mana": 291,
					"armor": 4.3,
					"damage": "75-90",
					"speed": 1
				},
				"skills": [
					{
						"id": "drowned_surge",
						"name": "Drowned Surge",
						"type": "standard",
						"description": "Kaelen calls a violent surge from the depths beneath his target. The water erupts upward, damaging and stunning the enemy. At maximum strength, the surge spills outward and catches nearby enemies as well.",
						"levels": [
							{"damage": 90, "stun_turns": 1, "range": 3, "radius": 0, "mana_cost": 50, "cooldown": 5},
							{"damage": 135, "stun_turns": 1, "range": 3, "radius": 0, "mana_cost": 55, "cooldown": 5},
							{"damage": 180, "stun_turns": 2, "range": 3, "radius": 0, "mana_cost": 65, "cooldown": 4},
							{"damage": 225, "stun_turns": 2, "range": 3, "radius": 1, "mana_cost": 75, "cooldown": 4}
						]
					},
					{
						"id": "pull_of_the_abyss",
						"name": "Pull of the Abyss",
						"type": "passive",
						"description": "Passive: every few attacks, Kaelen's blade carries the crushing pull of the deep, empowering the strike and tearing through nearby enemies with a portion of its force.",
						"levels": [
							{"hits_to_activate": 3, "bonus_damage": 23, "cleave_columns": 1, "cleave_damage_pct": 0.5},
							{"hits_to_activate": 3, "bonus_damage": 38, "cleave_columns": 1, "cleave_damage_pct": 0.6},
							{"hits_to_activate": 2, "bonus_damage": 53, "cleave_columns": 1, "cleave_damage_pct": 0.7},
							{"hits_to_activate": 2, "bonus_damage": 68, "cleave_columns": 2, "cleave_damage_pct": 0.75}
						]
					},
					{
						"id": "undertow",
						"name": "Undertow",
						"type": "standard",
						"description": "Kaelen marks an enemy with a strange nautical sigil. On his next turn, the mark pulls him instantly to the enemy's current position, regardless of where the target has moved. The movement costs no turn and deals no damage.",
						"levels": [
							{"range": 2, "mana_cost": 40, "cooldown": 5},
							{"range": 3, "mana_cost": 45, "cooldown": 5},
							{"range": 4, "mana_cost": 50, "cooldown": 4},
							{"range": 5, "mana_cost": 55, "cooldown": 4}
						]
					},
					{
						"id": "the_sunken_one",
						"name": "The Sunken One",
						"type": "ultimate",
						"description": "Ultimate: Kaelen summons the ship that carried him to the bottom of the sea. The Sunken One rises from behind him and unleashes a devastating broadside in the direction Kaelen is facing, damaging every enemy caught in its path.",
						"levels": [
							{"damage": 300, "range": 4, "mana_cost": 100, "cooldown": 10},
							{"damage": 450, "range": 5, "mana_cost": 110, "cooldown": 9},
							{"damage": 600, "range": 6, "mana_cost": 120, "cooldown": 8}
						]
					},
				],
				"level_up": {
					"strength": 3.6,
					"agility": 1.6,
					"intelligence": 1.8
				},
			}
		],
		"enemies": [
			{
				"id": "the_ironbound_isles_melee",
				"name": "Ironbound Isles melee creep",
				"image": "res://assets/enemies/the_ironbound_isles_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_ironbound_isles_melee_2",
				"name": "Ironbound Isles melee creep",
				"image": "res://assets/enemies/the_ironbound_isles_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_ironbound_isles_range",
				"name": "Ironbound Isles range creep",
				"image": "res://assets/enemies/the_ironbound_isles_range.png",
				"type": "range",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 69,
				"gold": "43-52",
				"projectile": "water_bubble"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/the_ironbound_isles.jpg",
		"battle_background": "res://assets/battle_areas/the_ironbound_isles_area.png"
	},

	"frostspire": {
		"name": "Frostspire",
		"description": "Frostspire is a vast frozen region where towering mountains and ancient glaciers rise beyond the reach of the sun. Jagged peaks of blue-white ice stretch across the horizon, while deep crevasses disappear beneath layers of snow that have remained untouched for centuries.
		The oldest parts of Frostspire are said to contain ice far older than any known kingdom. Within its frozen depths lie traces of something that existed long before the region became a land of eternal winter.",
		"music": "frostspire",
		"heroes": [
			{
				"id": "nhal",
				"name": "Nhal",
				"image": "res://assets/heroes/nhal.png",
				"background": "res://assets/zones/frostspire_nhal.jpg",
				"range_type": "Range",
				"main_stat": "Intelligence",
				"damage_per_main_stat": 1.8,
				"attack_effect": "ice_shard",
				"attack_origin": Vector2(0.66, -0.02),
				"stats": {
					"strength": 20,
					"agility": 20,
					"intelligence": 23,
					"range": 675,
					"hp": 530,
					"mana": 299,
					"armor": 2,
					"damage": "66-81",
					"speed": 1
				},
				"skills": [
					{
						"id": "mark_of_stillness",
						"name": "Mark of Stillness",
						"type": "standard",
						"description": "Nhal marks an enemy with primordial cold. The afflicted creature slowly loses the warmth, suffering damage for the duration of the curse.",
						"levels": [
							{"damage": 45, "duration": 3, "range": 2, "mana_cost": 40, "cooldown": 4},
							{"damage": 70, "duration": 3, "range": 3, "mana_cost": 45, "cooldown": 4},
							{"damage": 105, "duration": 4, "range": 3, "mana_cost": 50, "cooldown": 3},
							{"damage": 155, "duration": 4, "range": 4, "mana_cost": 55, "cooldown": 3}
						]
					},
					{
						"id": "the_hollow_cold",
						"name": "The Hollow Cold",
						"type": "standard",
						"description": "Nhal opens a small wound in the air, releasing the cold of the emptiness that existed before the world. A freezing vortex lingers at the target location, slowly consuming the warmth of every enemy caught within it.",
						"levels": [
							{"damage": 55, "radius": 1, "duration": 3, "mana_cost": 40, "cooldown": 5},
							{"damage": 85, "radius": 1, "duration": 3, "mana_cost": 45, "cooldown": 5},
							{"damage": 125, "radius": 1, "duration": 4, "mana_cost": 50, "cooldown": 4},
							{"damage": 175, "radius": 2, "duration": 4, "mana_cost": 55, "cooldown": 4}
						]
					},
					{
						"id": "touch_of_the_first_cold",
						"name": "Touch of the First Cold",
						"type": "standard",
						"description": "Nhal reaches into an enemy with a fragment of the cold that existed before the stars. His attack carries this chill, striking the target with unnatural force.",
						"levels": [
							{"bonus_damage": 55, "mana_cost": 50, "cooldown": 6},
							{"bonus_damage": 90, "mana_cost": 55, "cooldown": 6},
							{"bonus_damage": 145, "mana_cost": 60, "cooldown": 5},
							{"bonus_damage": 215, "mana_cost": 65, "cooldown": 5}
						]
					},
					{
						"id": "return_to_the_void",
						"name": "Return to the Void",
						"type": "ultimate",
						"description": "Ultimate: Nhal marks an enemy and erases part of the material plane around it. Returning the world to the empty void before the creation of the matter. Everyone caught in its radius is struck with a primordial cold that continues to consume the heat of their bodies over time and they are prevented from retaining the life they once possessed. Any enemy whose health falls beneath a marked threshold is claimed by the cold void and dies instantly.",
						"levels": [
							{"damage": 175, "dot_damage": 35, "dot_duration": 3, "stun_turns": 1, "execute_pct": 0.20, "radius": 1, "mana_cost": 100, "cooldown": 10},
							{"damage": 265, "dot_damage": 45, "dot_duration": 3, "stun_turns": 1, "execute_pct": 0.25, "radius": 1, "mana_cost": 110, "cooldown": 9},
							{"damage": 385, "dot_damage": 65, "dot_duration": 4, "stun_turns": 2, "execute_pct": 0.30, "radius": 2, "mana_cost": 120, "cooldown": 8}
						]
					},
				],
				"level_up": {
					"strength": 1.9,
					"agility": 2.2,
					"intelligence": 3.1
				},
			},
			{
				"id": "the_primordial_hunger",
				"name": "The Primordial Hunger",
				"image": "res://assets/heroes/The primordial hunger.png",
				"background": "res://assets/zones/frostspire_the_primordial_hunger.jpg",
				"range_type": "Range",
				"main_stat": "Intelligence",
				"damage_per_main_stat": 2.6,
				"battle_scale": 1.7,
				"roar_origin": Vector2(0.76, 0.1),
				"attack_effect": "bite",
				"attack_origin": Vector2(0.76, 0.1),
				"stats": {
					"strength": 22,
					"agility": 16,
					"intelligence": 26,
					"range": 450,
					"hp": 560,
					"mana": 387,
					"armor": 3.24,
					"damage": "63-74",
					"speed": 1
				},
				"skills": [
					{
						"id": "frostbound_fangs",
						"name": "Frostbound Fangs",
						"type": "standard",
						"description": "The Primordial Hunger's claws and fangs become coated in ancient frost, extending its reach and empowering its next attacks with the killing cold of Frostspire.",
						"levels": [
							{"bonus_damage": 45, "bonus_range": 2, "attacks": 2, "duration": 3, "mana_cost": 40, "cooldown": 5},
							{"bonus_damage": 70, "bonus_range": 2, "attacks": 3, "duration": 3, "mana_cost": 50, "cooldown": 5},
							{"bonus_damage": 100, "bonus_range": 3, "attacks": 3, "duration": 4, "mana_cost": 60, "cooldown": 4},
							{"bonus_damage": 135, "bonus_range": 3, "attacks": 4, "duration": 4, "mana_cost": 70, "cooldown": 4}
						]
					},
					{
						"id": "maddening_roar",
						"name": "Maddening Roar",
						"type": "standard",
						"description": "The Primordial Hunger release a terrifying roar against a marked target, causing it to loose its will to live. The minds of all other enemies around the target are shattered.",
						"levels": [
							{"damage": 135, "shatter_damage": 80, "shatter_range": 1, "mana_cost": 50, "cooldown": 5},
							{"damage": 190, "shatter_damage": 115, "shatter_range": 1, "mana_cost": 55, "cooldown": 5},
							{"damage": 255, "shatter_damage": 150, "shatter_range": 1, "mana_cost": 60, "cooldown": 4},
							{"damage": 330, "shatter_damage": 190, "shatter_range": 2, "mana_cost": 65, "cooldown": 4}
						]
					},
					{
						"id": "the_test_of_time",
						"name": "The Test of Time",
						"type": "standard",
						"description": "The Primordial Hunger slips into a state of absolute stillness, becoming untouchable by all attacks while its ancient form slowly restores itself. During this state it cannot move or attack.",
						"levels": [
							{"heal": 75, "duration": 2, "mana_cost": 50, "cooldown": 6},
							{"heal": 110, "duration": 2, "mana_cost": 55, "cooldown": 6},
							{"heal": 135, "duration": 3, "mana_cost": 60, "cooldown": 5},
							{"heal": 180, "duration": 3, "mana_cost": 65, "cooldown": 5}
						]
					},
					{
						"id": "the_hunger_calls",
						"name": "The Hunger Calls",
						"type": "ultimate",
						"description": "Ultimate: The Primordial Hunger freezes an enemy in place and awakens an unnatural hunger for living flesh in every creature nearby. Enemies within the Hunger's reach become driven to tear into the marked victim, moving toward it or attacking it for increased damage.",
						"levels": [
							{"duration": 2, "curse_range": 2, "bonus_damage_pct": 0.10, "mana_cost": 100, "cooldown": 10},
							{"duration": 3, "curse_range": 2, "bonus_damage_pct": 0.15, "mana_cost": 110, "cooldown": 9},
							{"duration": 4, "curse_range": 3, "bonus_damage_pct": 0.20, "mana_cost": 120, "cooldown": 8}
						]
					},
				],
				"level_up": {
					"strength": 2.2,
					"agility": 1.5,
					"intelligence": 2.8
				},
			}
		],
		"enemies": [
			{
				"id": "frostspire_melee",
				"name": "Frostspire melee creep",
				"image": "res://assets/enemies/frostspire_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "frostspire_melee_2",
				"name": "Frostspire melee creep",
				"image": "res://assets/enemies/frostspire_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "frostspire_range",
				"name": "Frostspire range creep",
				"image": "res://assets/enemies/frostspire_range.png",
				"type": "range",
				"projectile": "frost_shard",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 69,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/frostspire_nhal.jpg",
		"battle_background": "res://assets/battle_areas/frostspire_area.jpg",
		"battle_ground_offset": 0.07
	},

	"the_everfrost": {
		"name": "The Everfrost",
		"description": "The Everfrost is a vast land locked in an endless winter, where snow and ice cover the mountains, forests, and valleys beneath a sky that rarely clears.
		Hardy tribes have survived in the region for generations, adapting to a land where warmth and food are scarce. Each tribe carries its own traditions, but all share a deep respect for the ancient forces that rule the frozen wilderness.",
		"music": "the_everfrost",
		"heroes": [
			{
				"id": "frost_daughter",
				"name": "Frost Daughter",
				"image": "res://assets/heroes/Frost Daughter.png",
				"background": "res://assets/zones/the_everfrost_frost_daughter.jpg",
				"attack_effect": "frost_raven",
				"attack_origin": Vector2(0.91, 0.28),
				# Alternate look, chosen on the hero picker: only these keys
				# differ, skills and stats are shared (see get_hero_skin()).
				"arcana": {
					"name": "Frost Daughter Arcana",
					"image": "res://assets/heroes/Frost Daughter Arcana.png",
					"background": "res://assets/zones/the_everfrost_frost_daughter_arcana.jpg",
					# the crystal on her staff
					"attack_origin": Vector2(0.83, 0.12),
					# her dog, in battle only (see HeroPet.gd)
					"pet": {
						"image": "res://assets/heroes/Frost Daughter Arcana Dog.png",
						"at": Vector2(0.66, 0.99),
						"height": 0.32,
					},
				},
				"range_type": "Range",
				"main_stat": "Intelligence",
				"damage_per_main_stat": 1.6,
				"stats": {
					"strength": 17,
					"agility": 16,
					"intelligence": 17,
					"range": 600,
					"hp": 494,
					"mana": 291,
					"armor": 4.3,
					"damage": "72-81",
					"speed": 1
				},
				"skills": [
					{
						"id": "rimecleaver",
						"name": "Rimecleaver",
						"type": "standard",
						"description": "Frost Daughter summons a massive axe of solid ice above an enemy and brings it crashing down upon them. At higher levels, the frozen blade cleaves through nearby enemies with the force of the impact.",
						"levels": [
							{"damage": 100, "radius": 0, "mana_cost": 70, "cooldown": 3},
							{"damage": 130, "radius": 0, "mana_cost": 100, "cooldown": 3},
							{"damage": 175, "radius": 1, "mana_cost": 135, "cooldown": 4},
							{"damage": 235, "radius": 2, "mana_cost": 170, "cooldown": 4}
						]
					},
					{
						"id": "winters_grip",
						"name": "Winter's Grip",
						"type": "standard",
						"description": "Frost Daughter calls the frozen earth beneath an enemy to life. Spectral hands of ice burst from the ground and seize the victim, holding them in place while the freezing grip slowly tears away their strength.",
						"levels": [
							{"stun_turns": 1, "dot_damage": 40, "dot_duration": 2, "mana_cost": 80, "cooldown": 4},
							{"stun_turns": 1, "dot_damage": 70, "dot_duration": 2, "mana_cost": 110, "cooldown": 4},
							{"stun_turns": 2, "dot_damage": 95, "dot_duration": 3, "mana_cost": 145, "cooldown": 5},
							{"stun_turns": 2, "dot_damage": 120, "dot_duration": 4, "mana_cost": 180, "cooldown": 5}
						]
					},
					{
						"id": "frostborn",
						"name": "Frostborn",
						"type": "passive",
						"description": "Passive: Frost Daughter draws strength from the Everfrost itself. The unnatural cold flowing through her body restores a share of her maximum magical energy every turn.",
						"levels": [
							{"bonus_mana_regen_pct": 0.009},
							{"bonus_mana_regen_pct": 0.0135},
							{"bonus_mana_regen_pct": 0.019},
							{"bonus_mana_regen_pct": 0.0235}
						]
					},
					{
						"id": "the_frost_tempest",
						"name": "The Frost Tempest",
						"type": "ultimate",
						"description": "Ultimate: Frost Daughter rises above the ground and becomes the still center of a violent winter storm. A massive vortex of snow, ice, and freezing wind tears through everything around her, damaging every enemy caught within its reach.",
						"levels": [
							{"damage": 105, "duration": 3, "radius": 2, "mana_cost": 200, "cooldown": 8},
							{"damage": 170, "duration": 3, "radius": 2, "mana_cost": 260, "cooldown": 9},
							{"damage": 240, "duration": 4, "radius": 3, "mana_cost": 330, "cooldown": 10}
						]
					},
				],
				"level_up": {
					"strength": 2.2,
					"agility": 1.6,
					"intelligence": 3.3
				},
			},
			{
				"id": "skarn",
				"name": "Skarn",
				"image": "res://assets/heroes/Skarn.png",
				"background": "res://assets/zones/the_everfrost_skarn.jpg",
				"range_type": "Melee",
				"main_stat": "Strength",
				"damage_per_main_stat": 3.0,
				"stats": {
					"strength": 23,
					"agility": 21,
					"intelligence": 18,
					"range": 150,
					"hp": 640,
					"mana": 267,
					"armor": 3.83,
					"damage": "75-81",
					"speed": 1
				},
				"skills": [
					{
						"id": "frostbound_rupture",
						"name": "Frostbound Rupture",
						"type": "standard",
						"description": "Unleashes a surge of frozen force toward an enemy, dealing damage and freezing a line of columns from Skarn's position toward the target. Enemies caught within the frozen ground cannot move, and no enemy can enter the frozen columns for the duration. Attacks, skills, and items can still be used normally.",
						"levels": [
							{"damage": 105, "blocked_columns": 2, "duration": 2, "range": 4, "mana_cost": 70, "cooldown": 4},
							{"damage": 165, "blocked_columns": 3, "duration": 2, "range": 4, "mana_cost": 95, "cooldown": 4},
							{"damage": 225, "blocked_columns": 3, "duration": 3, "range": 4, "mana_cost": 120, "cooldown": 5},
							{"damage": 300, "blocked_columns": 4, "duration": 3, "range": 4, "mana_cost": 150, "cooldown": 5}
						]
					},
					{
						"id": "charge",
						"name": "Charge",
						"type": "standard",
						"description": "Skarn locks onto an enemy within range, becoming completely focused on his prey before charging directly at it. He crashes into the target, dealing damage and stunning it on impact.",
						"levels": [
							{"damage": 128, "stun_turns": 1, "range": 2, "mana_cost": 90, "cooldown": 5},
							{"damage": 195, "stun_turns": 1, "range": 3, "mana_cost": 115, "cooldown": 5},
							{"damage": 263, "stun_turns": 2, "range": 3, "mana_cost": 145, "cooldown": 6},
							{"damage": 345, "stun_turns": 2, "range": 4, "mana_cost": 175, "cooldown": 6}
						]
					},
					{
						"id": "bestial_rage",
						"name": "Bestial Rage",
						"type": "standard",
						"description": "Skarn succumbs to his primal fury, entering a savage rage that empowers his Attacks with increased damage for the duration.",
						"levels": [
							{"bonus_damage": 45, "duration": 3, "mana_cost": 60, "cooldown": 5},
							{"bonus_damage": 75, "duration": 3, "mana_cost": 80, "cooldown": 5},
							{"bonus_damage": 115, "duration": 4, "mana_cost": 105, "cooldown": 6},
							{"bonus_damage": 160, "duration": 4, "mana_cost": 130, "cooldown": 6}
						]
					},
					{
						"id": "glacier_breaker",
						"name": "Glacier Breaker",
						"type": "ultimate",
						"description": "Ultimate: Skarn delivers a devastating melee strike, dealing a multiple of his own Attack damage and violently knocking the enemy backward. If the enemy's movement is stopped by the edge of the battlefield or another enemy, it suffers additional impact damage and is stunned. The enemy is stunned after the knockback either way.",
						"levels": [
							{"damage_multiplier": 2.5, "knockback": 2, "stun_turns": 1, "mana_cost": 150, "cooldown": 8},
							{"damage_multiplier": 3, "knockback": 3, "stun_turns": 1, "mana_cost": 200, "cooldown": 9},
							{"damage_multiplier": 3.5, "knockback": 4, "stun_turns": 2, "mana_cost": 250, "cooldown": 10}
						]
					},
				],
				"level_up": {
					"strength": 3.9,
					"agility": 2.1,
					"intelligence": 1.7
				},
			}
		],
		"enemies": [
			{
				"id": "the_everfrost_melee",
				"name": "Everfrost melee creep",
				"image": "res://assets/enemies/the_everfrost_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_everfrost_melee_2",
				"name": "Everfrost melee creep",
				"image": "res://assets/enemies/the_everfrost_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_everfrost_range",
				"name": "Everfrost range creep",
				"image": "res://assets/enemies/the_everfrost_range.png",
				"type": "range",
				"projectile": "wooden_spear",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 57,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/the_everfrost_frost_daughter.jpg",
		"battle_background": "res://assets/battle_areas/the_everfrost_area.jpg"
	},

	"the_verdant_scar": {
		"name": "The Verdant Scar",
		"description": "The Verdant Scar is a remote valley where nature and ruin have grown together into something neither entirely alive nor truly dead. Once home to the prosperous city of Augury Bay, the region was transformed when its inhabitants uncovered an ancient source of energy buried deep within the surrounding mountains.
		The energy promised limitless power, but its influence reached far beyond machinery. Plants grew with unnatural speed, animals changed in disturbing ways, and living things exposed to it began to develop strange and unpredictable traits.
		Over the years the city lost the battle against the nature, its towers and machines swallowed beneath roots, vines, and centuries of unchecked growth.
		Today, the ruins lie scattered beneath an enormous living wilderness. The ancient energy still pulses somewhere beneath the mountains, slowly changing everything that grows near it.",
		"music": "the_verdant_scar",
		"heroes": [
			{
				"id": "the_rootmother",
				"name": "The Rootmother",
				"image": "res://assets/heroes/The_Rootmother.png",
				"background": "res://assets/zones/the_verdant_scar_the_rootmother.jpg",
				"range_type": "Melee",
				"main_stat": "Strength",
				"damage_per_main_stat": 2.3,
				"stats": {
					"strength": 25,
					"agility": 15,
					"intelligence": 20,
					"range": 150,
					"hp": 670,
					"mana": 315,
					"armor": 3.5,
					"damage": "105-115",
					"speed": 1
				},
				"skills": [
					{
						"id": "rootveil",
						"name": "Rootveil",
						"type": "standard",
						"description": "The Rootmother sinks into the living root network beneath her, becoming nearly indistinguishable from the growth around her. She moves faster and attacking from the concealment lashes the target with roots, rooting it in place. The veil breaks the moment she attacks or casts another skill.",
						"levels": [
							{"duration": 3, "root_turns": 1, "mana_cost": 60, "cooldown": 5},
							{"duration": 3, "root_turns": 1, "mana_cost": 75, "cooldown": 5},
							{"duration": 4, "root_turns": 2, "mana_cost": 95, "cooldown": 6},
							{"duration": 4, "root_turns": 2, "mana_cost": 115, "cooldown": 6}
						]
					},
					{
						"id": "sanguine_bloom",
						"name": "Sanguine Bloom",
						"type": "standard",
						"description": "The Rootmother plants a parasitic bloom within an enemy. The unnatural growth feeds on the victim's life force for several turns, dealing damage while transferring a portion of that stolen vitality back to the Rootmother.",
						"levels": [
							{"dot_damage": 50, "heal_per_turn": 15, "duration": 3, "range": 2, "mana_cost": 70, "cooldown": 5},
							{"dot_damage": 70, "heal_per_turn": 25, "duration": 3, "range": 2, "mana_cost": 90, "cooldown": 5},
							{"dot_damage": 100, "heal_per_turn": 35, "duration": 4, "range": 2, "mana_cost": 115, "cooldown": 6},
							{"dot_damage": 125, "heal_per_turn": 50, "duration": 4, "range": 2, "mana_cost": 145, "cooldown": 6}
						]
					},
					{
						"id": "woven_flesh",
						"name": "Woven Flesh",
						"type": "standard",
						"description": "The Rootmother draws living roots beneath her skin, weaving bark, flesh and plant matter into a regenerative shell. The growth hardens her body against attacks and continuously repairs her wounds for the duration.",
						"levels": [
							{"bonus_armor": 3, "bonus_hp_regen_pct": 0.02, "duration": 4, "mana_cost": 60, "cooldown": 5},
							{"bonus_armor": 5, "bonus_hp_regen_pct": 0.025, "duration": 5, "mana_cost": 80, "cooldown": 5},
							{"bonus_armor": 7, "bonus_hp_regen_pct": 0.03, "duration": 6, "mana_cost": 100, "cooldown": 6},
							{"bonus_armor": 9, "bonus_hp_regen_pct": 0.035, "duration": 7, "mana_cost": 120, "cooldown": 6}
						]
					},
					{
						"id": "mother's_grasp",
						"name": "Mother's Grasp",
						"type": "ultimate",
						"description": "Ultimate: The Rootmother awakens the roots beneath her and sends them violently through the ground. Every enemy within range is seized and bound in place, unable to move while remaining free to attack and cast skills. The roots continue to tear into their victims for the duration.",
						"levels": [
							{"dot_damage": 110, "root_duration": 2, "radius": 1, "mana_cost": 180, "cooldown": 9},
							{"dot_damage": 170, "root_duration": 3, "radius": 2, "mana_cost": 240, "cooldown": 10},
							{"dot_damage": 255, "root_duration": 3, "radius": 2, "mana_cost": 300, "cooldown": 11}
						]
					},
				],
				"level_up": {
					"strength": 3.4,
					"agility": 1.8,
					"intelligence": 1.8
				},
			},
			{
				"id": "cinder",
				"name": "Cinder",
				"image": "res://assets/heroes/Cinder.png",
				"background": "res://assets/zones/the_verdant_scar_cinder.jpg",
				"range_type": "Range",
				"main_stat": "Strength",
				"damage_per_main_stat": 2.6,
				"attack_range": 1,
				"attack_effect": "flamethrower",
				"attack_origin": Vector2(0.94, 0.45),
				"stats": {
					"strength": 27,
					"agility": 16,
					"intelligence": 24,
					"range": 250,
					"hp": 714,
					"mana": 351,
					"armor": 2.67,
					"damage": "66-72",
					"speed": 1
				},
				"skills": [
					{
						"id": "sweep",
						"name": "Sweep",
						"type": "standard",
						"description": "Cinder swings his flamethrower in a wide arc, unleashing a torrent of fire around himself. Every enemy caught within the flames suffers damage as the burning fuel scorches flesh.",
						"levels": [
							{"damage": 80, "radius": 1, "mana_cost": 70, "cooldown": 4},
							{"damage": 130, "radius": 1, "mana_cost": 90, "cooldown": 4},
							{"damage": 185, "radius": 2, "mana_cost": 115, "cooldown": 5},
							{"damage": 245, "radius": 2, "mana_cost": 140, "cooldown": 5}
						]
					},
					{
						"id": "chainfire",
						"name": "Chainfire",
						"type": "standard",
						"description": "Cinder fires a hooked chain that anchors above the marked enemy. He swings toward the target, dragging his flamethrower beneath him and leaving a trail of fire along his path.",
						"levels": [
							{"damage": 55, "range": 3, "mana_cost": 60, "cooldown": 4},
							{"damage": 85, "range": 3, "mana_cost": 80, "cooldown": 4},
							{"damage": 125, "range": 4, "mana_cost": 105, "cooldown": 5},
							{"damage": 185, "range": 4, "mana_cost": 130, "cooldown": 5}
						]
					},
					{
						"id": "kindled_resolve",
						"name": "Kindled Resolve",
						"type": "passive",
						"description": "Passive: each time Cinder is struck, sparks erupt from his battered armor and ragged clothing, feeding the flames that cling to his body. Every hit increases his armor and health regeneration for a limited duration, as the growing heat hardens his defenses and fuels his determination to survive.",
						"levels": [
							{"bonus_armor_per_stack": 0.8, "bonus_hp_regen_per_stack": 3, "max_stacks": 5, "duration": 4},
							{"bonus_armor_per_stack": 1.1, "bonus_hp_regen_per_stack": 4, "max_stacks": 6, "duration": 4},
							{"bonus_armor_per_stack": 1.4, "bonus_hp_regen_per_stack": 5, "max_stacks": 7, "duration": 5},
							{"bonus_armor_per_stack": 1.7, "bonus_hp_regen_per_stack": 6, "max_stacks": 8, "duration": 5}
						]
					},
					{
						"id": "cinderbomb",
						"name": "Cinderbomb",
						"type": "ultimate",
						"description": "Ultimate: Cinder hurls an improvised incendiary barrel toward the target location. On impact, the barrel bursts apart, spreading burning fuel across the surrounding ground. The resulting blaze damages enemies caught in the blast and continues to burn at the impact site.",
						"levels": [
							{"cast_damage": 180, "damage_per_turn": 96, "duration": 2, "radius": 1, "range": 5, "mana_cost": 200, "cooldown": 10},
							{"cast_damage": 270, "damage_per_turn": 144, "duration": 3, "radius": 1, "range": 6, "mana_cost": 275, "cooldown": 11},
							{"cast_damage": 390, "damage_per_turn": 204, "duration": 3, "radius": 2, "range": 7, "mana_cost": 350, "cooldown": 12}
						]
					},
				],
				"level_up": {
					"strength": 3.5,
					"agility": 1.3,
					"intelligence": 2.7
				},
			},
		],
		"enemies": [
			{
				"id": "the_verdant_scar_melee",
				"name": "Verdant Scar melee creep",
				"image": "res://assets/enemies/the_verdant_scar_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_verdant_scar_melee_2",
				"name": "Verdant Scar melee creep",
				"image": "res://assets/enemies/the_verdant_scar_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_verdant_scar_range",
				"name": "Verdant Scar range creep",
				"image": "res://assets/enemies/the_verdant_scar_range.png",
				"type": "range",
				"projectile": "rear_vine",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 57,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/the_verdant_scar_the_rootmother.jpg",
		"battle_background": "res://assets/battle_areas/the_verdant_scar_area.jpg"
	},

	"the_sundered_peaks": {
		"name": "The Sundered Peaks",
		"description": "The Sundered Peaks are a remote mountain range scarred by an ancient event whose true nature has long since been forgotten. Jagged summits rise above deep valleys filled with ruined temples, abandoned fortresses, and monuments built by civilizations that vanished centuries ago.
		Hidden among the highest peaks are the remains of ancient orders that devoted generations to understanding the nature of existence itself. Their surviving writings speak of a forgotten force that once sundered reality, leaving behind echoes that still linger in the mountains.",
		"music": "the_sundered_peaks",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_fall_of_empyrean": {
		"name": "The Fall of Empyrean",
		"description": "The Fall of Empyrean is a vast region scarred by the remains of an ancient celestial civilization that once stood above the mortal world. Whatever Empyrean was, it did not simply vanish. Something brought it down.
		Enormous fragments of impossible architecture lie scattered across the land, half-buried in the earth and surrounded by strange crystalline formations.
		Broken structures still hum with an unfamiliar energy, while pieces of the fallen realm remain suspended in the air as if gravity itself has forgotten them.
		No surviving record explains what destroyed Empyrean. Some believe it was a war between celestial beings. Others claim the realm was punished for interfering with the mortal world.",
		"music": "the_fall_of_empyrean",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"drowned_empire": {
		"name": "Drowned Empire",
		"description": "The Drowned Empire lies far beneath the surface, where vast cities of pale stone and forgotten metal rise from the darkness of the deep. Once the heart of a powerful civilization, its towers, plazas, and temples now stand silent beneath the weight of the ocean.
		The empire's people built their cities around enormous vaults containing treasures, relics, and knowledge gathered over countless generations. When the empire fell, the sea claimed everything, sealing its secrets behind miles of dark water.
		Strange guardians still patrol the drowned streets, protecting places that have not been disturbed for centuries. Ancient creatures have made their homes among the ruins, while enormous shapes can sometimes be seen moving beyond the limits of the city's fading light.",
		"music": "drowned_empire",
		"heroes": [
			{
				"id": "the_last_empress",
				"name": "The Last Empress",
				"image": "res://assets/heroes/The_Last_Empress.png",
				"background": "res://assets/zones/drowned_empire_the_last_empress.jpg",
				"range_type": "Melee",
				"main_stat": "Agility",
				"damage_per_main_stat": 2.0,
				"stats": {
					"strength": 21,
					"agility": 22,
					"intelligence": 19,
					"range": 150,
					"hp": 582,
					"mana": 303,
					"armor": 4.7,
					"damage": "72-75",
					"speed": 1
				},
				"skills": [
					{
						"id": "imperial_guard",
						"name": "Imperial Guard",
						"type": "standard",
						"description": "The Last Empress summons her personal guard, ancient drowned warriors who emerge around the nearest enemy. The guards protect their sovereign by drawing attacks away from her, while striking nearby enemies whenever they find an opening. Their decayed forms can be destroyed, but their loyalty endures beyond death.",
						"levels": [
							{"guards": 3, "hp_pct": 0.35, "damage_pct": 0.5, "hit_chance_pct": 0.30, "duration": 3, "mana_cost": 70, "cooldown": 4},
							{"guards": 3, "hp_pct": 0.4, "damage_pct": 0.6, "hit_chance_pct": 0.40, "duration": 3, "mana_cost": 90, "cooldown": 4},
							{"guards": 3, "hp_pct": 0.45, "damage_pct": 0.7, "hit_chance_pct": 0.50, "duration": 4, "mana_cost": 115, "cooldown": 5},
							{"guards": 3, "hp_pct": 0.5, "damage_pct": 0.8, "hit_chance_pct": 0.60, "duration": 4, "mana_cost": 140, "cooldown": 5}
						]
					},
					{
						"id": "shackles",
						"name": "Shackles",
						"type": "standard",
						"description": "The Last Empress commands spectral chains to erupt from the depths and bind an enemy within range. The shackles tear into their victim and hold it firmly in place, preventing movement and jumping while leaving it able to attack and cast skills. At higher levels the chains also catch the enemies standing one column in front of and behind the target: one more at level 3, two more at level 4.",
						"levels": [
							{"damage": 70, "range": 3, "root_turns": 2, "mana_cost": 60, "cooldown": 4},
							{"damage": 100, "range": 4, "root_turns": 2, "mana_cost": 80, "cooldown": 4},
							{"damage": 150, "range": 5, "root_turns": 3, "extra_targets": 1, "spread_radius": 1, "mana_cost": 105, "cooldown": 5},
							{"damage": 210, "range": 6, "root_turns": 3, "extra_targets": 2, "spread_radius": 1, "mana_cost": 130, "cooldown": 5}
						]
					},
					{
						"id": "empress's_will",
						"name": "Empress's Will",
						"type": "passive",
						"description": "Passive: The Last Empress's will flows through every strike, releasing a crushing surge that damages nearby enemies. Her authority also strengthens her Imperial Guard, increasing their damage and duration as her power grows. At its peak, her command summons an additional guardian.",
						"levels": [
							{"aoe_damage_pct": 0.25, "radius": 1, "guardians_damage_bonus_pct": 0.02, "guard_duration_bonus": 0, "extra_guard": 0},
							{"aoe_damage_pct": 0.30, "radius": 1, "guardians_damage_bonus_pct": 0.03, "guard_duration_bonus": 0, "extra_guard": 0},
							{"aoe_damage_pct": 0.35, "radius": 1, "guardians_damage_bonus_pct": 0.04, "guard_duration_bonus": 1, "extra_guard": 0},
							{"aoe_damage_pct": 0.40, "radius": 1, "guardians_damage_bonus_pct": 0.05, "guard_duration_bonus": 1, "extra_guard": 1}
						]
					},
					{
						"id": "luring_gaze",
						"name": "Luring Gaze",
						"type": "ultimate",
						"description": "Ultimate: The Last Empress fixes her gaze upon every enemy within range, revealing the haunting beauty that conceals her monstrous nature. Mesmerized by her presence, they become unable to act as their defenses weaken beneath her influence. The Empress and her Imperial Guard remain free to move and attack while her victims stand helpless before her.",
						"levels": [
							{"stun_turns": 3, "radius": 3, "armor_reduction": 5, "mana_cost": 170, "cooldown": 9},
							{"stun_turns": 3, "radius": 3, "armor_reduction": 8, "mana_cost": 220, "cooldown": 10},
							{"stun_turns": 4, "radius": 4, "armor_reduction": 12, "mana_cost": 280, "cooldown": 11}
						]
					},
				],
				"level_up": {
					"strength": 2.4,
					"agility": 3.4,
					"intelligence": 2
				},
			},
			{
				"id": "dreadlure",
				"name": "Dreadlure",
				"image": "res://assets/heroes/Dreadlure.png",
				"background": "res://assets/zones/drowned_empire_dreadlure.jpg",
				"range_type": "Melee",
				"main_stat": "Strength",
				"damage_per_main_stat": 1.6,
				"stats": {
					"strength": 21,
					"agility": 17,
					"intelligence": 15,
					"range": 150,
					"hp": 582,
					"mana": 255,
					"armor": 5.83,
					"damage": "77-89",
					"speed": 1
				},
				"skills": [
					{
						"id": "hunting_instinct",
						"name": "Hunting Instinct",
						"type": "standard",
						"description": "Dreadlure senses its prey and surges forward with terrifying speed. If an enemy stands in its path, Dreadlure stops upon reaching it and delivers a devastating strike.",
						"levels": [
							{"bonus_movement": 1, "duration": 1, "charge_damage_pct": 0.40, "mana_cost": 50, "cooldown": 4},
							{"bonus_movement": 2, "duration": 2, "charge_damage_pct": 0.55, "mana_cost": 70, "cooldown": 4},
							{"bonus_movement": 2, "duration": 2, "charge_damage_pct": 0.70, "mana_cost": 90, "cooldown": 5},
							{"bonus_movement": 3, "duration": 3, "charge_damage_pct": 0.90, "mana_cost": 110, "cooldown": 5}
						]
					},
					{
						"id": "paralytic_venom",
						"name": "Paralytic Venom",
						"type": "standard",
						"description": "Dreadlure releases paralytic toxins into the surrounding area, damaging nearby enemies and immobilizing them as the venom overwhelms their bodies.",
						"levels": [
							{"damage": 115, "radius": 1, "stun_turns": 1, "mana_cost": 70, "cooldown": 4},
							{"damage": 179, "radius": 1, "stun_turns": 1, "mana_cost": 95, "cooldown": 4},
							{"damage": 255, "radius": 1, "stun_turns": 2, "mana_cost": 125, "cooldown": 5},
							{"damage": 345, "radius": 1, "stun_turns": 2, "mana_cost": 155, "cooldown": 5}
						]
					},
					{
						"id": "might_of_the_deep",
						"name": "Might of the Deep",
						"type": "passive",
						"description": "With each attack, Dreadlure gathers primal strength. After a set number of strikes, its next attack unleashes devastating force, dealing bonus damage and knocking the target back.",
						"levels": [
							{"attacks_required": 3, "bonus_damage_pct": 0.40, "knockback": 1},
							{"attacks_required": 3, "bonus_damage_pct": 0.60, "knockback": 1},
							{"attacks_required": 2, "bonus_damage_pct": 0.80, "knockback": 1},
							{"attacks_required": 2, "bonus_damage_pct": 1.00, "knockback": 1}
						]
					},
					{
						"id": "deathlight_lure",
						"name": "Deathlight Lure",
						"type": "ultimate",
						"description": "Ultimate: Dreadlure focuses the eerie glow of its bioluminescent lure on a single target, marking it as prey. Drawn to the unnatural light, the target can no longer hide from Dreadlure. The mark weakens its defenses and increases the damage it takes from Dreadlure's attacks and skills for the duration.",
						"levels": [
							{"armor_reduction": 6, "bonus_damage_pct": 0.10, "duration": 4, "range": 4, "mana_cost": 150, "cooldown": 8},
							{"armor_reduction": 9, "bonus_damage_pct": 0.15, "duration": 5, "range": 5, "mana_cost": 200, "cooldown": 9},
							{"armor_reduction": 12, "bonus_damage_pct": 0.20, "duration": 6, "range": 6, "mana_cost": 250, "cooldown": 10}
						]
					},
				],
				"level_up": {
					"strength": 3.4,
					"agility": 2.1,
					"intelligence": 1.5
				},
			}
		],
		"enemies": [
			{
				"id": "drowned_empire_melee",
				"name": "Drowned Empire melee creep",
				"image": "res://assets/enemies/drowned_empire_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "drowned_empire_melee_2",
				"name": "Drowned Empire melee creep",
				"image": "res://assets/enemies/drowned_empire_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "drowned_empire_range",
				"name": "Drowned Empire range",
				"image": "res://assets/enemies/drowned_empire_range.png",
				"type": "range",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"projectile": "harpoon_bolt",
				"XP": 69,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/drowned_empire_the_last_empress.jpg",
		"battle_background": "res://assets/battle_areas/drowned_empire_area.png"
	},

	"the_blackbloom": {
		"name": "The Blackbloom",
		"description": "The Blackbloom is a vast forest where night has endured for centuries. The trees grow beneath a sky that never brightens, their twisted branches forming a canopy that hides the stars and keeps the forest floor in perpetual darkness.
		Long ago, something fell from the heavens and buried itself deep within the heart of the forest. No one knows what it was, but its arrival changed the land forever. Strange black flowers began to grow throughout the woods, blooming without sunlight and feeding on the unseen energy spreading through the soil.
		Ancient shrines and forgotten temples stand among the trees, remnants of a civilization that once worshipped the celestial object as a gift from the heavens. Their descendants still guard the deepest parts of the forest, convinced that the fallen relic is sacred and must never be disturbed.",
		"music": "the_blackbloom",
		"heroes": [
			{
				"id": "solara",
				"name": "Solara",
				"image": "res://assets/heroes/Solara.png",
				"background": "res://assets/zones/the_blackbloom_solara.jpg",
				"attack_effect": "projectile",
				"attack_projectile": "solara_arrow",
				"attack_origin": Vector2(0.99, 0.23),
				"range_type": "Range",
				"main_stat": "Agility",
				"damage_per_main_stat": 3.0,
				"stats": {
					"strength": 20,
					"agility": 26,
					"intelligence": 22,
					"range": 630,
					"hp": 560,
					"mana": 339,
					"armor": 2,
					"damage": "45-55",
					"speed": 1
				},
				"skills": [
					{
						"id": "fallen_grace",
						"name": "Fallen Grace",
						"type": "standard",
						"description": "Unleashes a volley of arrows that rains down upon every enemy within radius of Solara, dealing damage.",
						"levels": [
							{"damage": 110, "radius": 1, "mana_cost": 65, "cooldown": 4},
							{"damage": 180, "radius": 1, "mana_cost": 90, "cooldown": 4},
							{"damage": 265, "radius": 2, "mana_cost": 120, "cooldown": 5},
							{"damage": 370, "radius": 2, "mana_cost": 150, "cooldown": 5}
						]
					},
					{
						"id": "hope_of_the_fallen",
						"name": "Hope of the Fallen",
						"type": "standard",
						"description": "Solara pours all she got left of her lost world into a mighty arrow at a distant target, dealing greater damage the farther it travels and stunning the target on impact.",
						"levels": [
							{"base_damage": 90, "bonus_per_column": 30, "range": 4, "stun_turns": 1, "mana_cost": 70, "cooldown": 5},
							{"base_damage": 150, "bonus_per_column": 45, "range": 5, "stun_turns": 2, "mana_cost": 100, "cooldown": 5},
							{"base_damage": 220, "bonus_per_column": 60, "range": 6, "stun_turns": 2, "mana_cost": 135, "cooldown": 6},
							{"base_damage": 310, "bonus_per_column": 75, "range": 7, "stun_turns": 3, "mana_cost": 170, "cooldown": 6}
						]
					},
					{
						"id": "withering_pursuit",
						"name": "Withering Pursuit",
						"type": "standard",
						"description": "Surges forward with fading determination, leaping over any enemies in her path. Her afterimage lingers, making enemy attacks against her miss for a short time.",
						"levels": [
							{"move_distance": 1, "jump_distance": 1, "miss_chance_pct": 0.2, "miss_turns": 1, "mana_cost": 50, "cooldown": 4},
							{"move_distance": 2, "jump_distance": 1, "miss_chance_pct": 0.3, "miss_turns": 1, "mana_cost": 65, "cooldown": 4},
							{"move_distance": 2, "jump_distance": 2, "dash": true, "miss_chance_pct": 0.4, "miss_turns": 2, "mana_cost": 80, "cooldown": 5},
							{"move_distance": 2, "jump_distance": 3, "dash": true, "miss_chance_pct": 0.5, "miss_turns": 2, "mana_cost": 100, "cooldown": 5}
						]
					},
					{
						"id": "ambush_strike",
						"name": "Ambush Strike",
						"type": "ultimate",
						"description": "Ultimate: Conceals herself for the duration, preventing enemies from attacking or pursuing her. Her next Attack from stealth deals bonus damage and reveals her.",
						"levels": [
							{"duration": 2, "bonus_damage_pct": 1, "mana_cost": 180, "cooldown": 9},
							{"duration": 3, "bonus_damage_pct": 1.5, "mana_cost": 240, "cooldown": 10},
							{"duration": 4, "bonus_damage_pct": 2, "mana_cost": 300, "cooldown": 11}
						]
					},
				],
				"level_up": {
					"strength": 2.2,
					"agility": 3.1,
					"intelligence": 1.9
				},
			},
			{
				"id": "lunara",
				"name": "Lunara, the Crimson Thorn",
				"image": "res://assets/heroes/Lunara.png",
				"background": "res://assets/zones/the_blackbloom_lunara.jpg",
				"attack_effect": "chakram",
				"attack_origin": Vector2(0.88, 0.22),
				"range_type": "Range",
				"main_stat": "Agility",
				"damage_per_main_stat": 1.0,
				"stats": {
					"strength": 21,
					"agility": 24,
					"intelligence": 23,
					"range": 330,
					"hp": 582,
					"mana": 351,
					"armor": 5.83,
					"damage": "75-84",
					"speed": 1
				},
				"skills": [
					{
						"id": "moonfall_lance",
						"name": "Moonfall Lance",
						"type": "standard",
						"description": "Lunara unleashes a concentrated lance of lunar energy at an enemy within range, dealing damage and stunning the target.",
						"levels": [
							{"damage": 75, "stun_turns": 1, "range": 4, "mana_cost": 60, "cooldown": 4},
							{"damage": 120, "stun_turns": 1, "range": 5, "mana_cost": 85, "cooldown": 4},
							{"damage": 173, "stun_turns": 2, "range": 6, "mana_cost": 115, "cooldown": 5},
							{"damage": 233, "stun_turns": 2, "range": 7, "mana_cost": 145, "cooldown": 5}
						]
					},
					{
						"id": "lunar_ricochet",
						"name": "Lunar Ricochet",
						"type": "passive",
						"description": "Passive: Lunara's attacks carry lunar energy, causing their projectiles to ricochet between nearby enemies, dealing reduced damage with each successive hit.",
						"levels": [
							{"bounces": 2, "bounce_damage_pct": 0.75, "bounce_range": 0},
							{"bounces": 3, "bounce_damage_pct": 0.65, "bounce_range": 1},
							{"bounces": 4, "bounce_damage_pct": 0.55, "bounce_range": 1},
							{"bounces": 5, "bounce_damage_pct": 0.45, "bounce_range": 2}
						]
					},
					{
						"id": "moonbound_might",
						"name": "Moonbound Might",
						"type": "passive",
						"description": "Passive: Bound to the power of the eternal night, Lunara channels lunar energy into her attacks, increasing her Attack damage.",
						"levels": [
							{"bonus_damage_pct": 0.15},
							{"bonus_damage_pct": 0.25},
							{"bonus_damage_pct": 0.35},
							{"bonus_damage_pct": 0.50}
						]
					},
					{
						"id": "eternal_eclipse",
						"name": "Eternal Eclipse",
						"type": "ultimate",
						"description": "Ultimate: Lunara plunges the battlefield into a supernatural eclipse. For the duration, lunar beams rain down upon random enemies within a radius around her, following her movements until every beam has struck.",
						"levels": [
							{"beams": 4, "damage": 115, "radius": 2, "mana_cost": 200, "cooldown": 9},
							{"beams": 6, "damage": 150, "radius": 3, "mana_cost": 275, "cooldown": 10},
							{"beams": 8, "damage": 200, "radius": 4, "mana_cost": 350, "cooldown": 11}
						]
					},
				],
				"level_up": {
					"strength": 2.2,
					"agility": 3.4,
					"intelligence": 1.9
				},
			}
		],
		"enemies": [
			{
				"id": "the_blackbloom_melee",
				"name": "Blackbloom melee creep",
				"image": "res://assets/enemies/the_blackbloom_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_blackbloom_melee_2",
				"name": "Blackbloom melee creep",
				"image": "res://assets/enemies/the_blackbloom_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_blackbloom_range",
				"name": "Blackbloom range creep",
				"image": "res://assets/enemies/the_blackbloom_range.png",
				"type": "range",
				"projectile": "bone_spear",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 69,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/the_blackbloom_solara.jpg",
		"battle_background": "res://assets/battle_areas/the_blackbloom_area.jpg"
	},

	"the_wildreach": {
		"name": "The Wildreach",
		"description": "The Wildreach is a vast frontier stretching far beyond the borders of the great kingdoms. Forests, plains, and rugged valleys cover the region, broken by scattered settlements whose inhabitants live far from the protection of any crown or army.
		No single power rules the Wildreach. Small communities survive on their own, connected by old roads that disappear into the wilderness and forgotten watchtowers that stand as the last remnants of a more civilized age.
		The farther one travels from the settled lands, the less reliable the old maps become.",
		"music": "the_wildreach",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"wyrmfall": {
		"name": "Wyrmfall",
		"description": "Wyrmfall is a vast highland region surrounded by jagged peaks, deep ravines, and windswept valleys. The land is littered with enormous bones and fragments of ancient scales, remnants of creatures whose size and age defy anything known to exist in the modern world.
		Local legends claim that the great Wyrms once ruled these mountains, nesting among the highest peaks and treating the valleys below as their hunting grounds.",
		"music": "wyrmfall",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_rotbloom": {
		"name": "The Rotbloom",
		"description": "The Rotbloom is a hostile chain of islands where life has grown wild, poisonous, and strangely beautiful.
		Dense jungles cover the land, their twisted roots and enormous leaves saturated with corrosive sap. Pools of acidic water collect beneath the canopy, while clouds of luminous spores drift through the humid air.
		Many of the creatures of the islands have by carry venom strong enough to kill within moments, while others have developed bizarre forms to survive among the poisonous vegetation.
		Few outsiders willingly venture into the deepest parts of the jungle. Those who do often return changed, their bodies bearing strange growths or their memories clouded by the spores they inhaled.",
		"music": "the_rotbloom",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_stonewake": {
		"name": "The Stonewake",
		"description": "The Stonewake is a vast mountain region where the earth itself seems restless. Jagged peaks rise from a landscape fractured by deep ravines, unstable cliffs, and enormous seams of mineral buried beneath the rock.
		The region has suffered countless upheavals throughout its history. Mountains have shifted, rivers have changed their course overnight, and entire valleys have disappeared beneath landslides and collapsing stone. No settlement has ever remained unchanged for long.
		The oldest legends speak of a time when the mountains were silent and something beneath them was asleep. Then, during a season of violent earthquakes, the Stonewake shook with such force that entire peaks were torn apart.",
		"music": "the_stonewake",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"scorchlands": {
		"name": "Scorchlands",
		"description": "The Scorchlands are a vast desert frontier where relentless heat has stripped the land down to sand, stone, and bone. Endless dunes stretch between jagged rock formations, dry riverbeds, and isolated oases that serve as the only refuge for travelers crossing the wastes.
		No kingdom has ever managed to hold the Scorchlands for long. Scattered settlements survive along the old trade routes, populated by merchants, outlaws, wanderers, and people who have learned to rely on their own hands rather than distant rulers. Every settlement is a small island of civilization surrounded by miles of unforgiving wilderness.
		The desert is also home to countless predators and creatures adapted to its brutal conditions.",
		"music": "scorchlands",
		"heroes": [
			{
				"id": "raze",
				"name": "Raze",
				"image": "res://assets/heroes/Raze.png",
				"background": "res://assets/zones/scorchlands_raze.jpg",
				"attack_effect": "shotgun_blast",
				"attack_origin": Vector2(0.965, 0.13),
				"range_type": "Range",
				"main_stat": "Strength",
				"damage_per_main_stat": 1.2,
				"stats": {
					"strength": 21,
					"agility": 16,
					"intelligence": 21,
					"range": 500,
					"hp": 582,
					"mana": 327,
					"armor": 3.7,
					"damage": "95-103",
					"speed": 1
				},
				"skills": [
					{
						"id": "double_trouble",
						"name": "Double Trouble",
						"type": "standard",
						"description": "Raze unleashes both barrels of her battered shotgun in the direction she's facing, blasting every enemy caught within range. She calls it a warning shot. Nobody believes her.",
						"levels": [
							{"damage": 80, "range": 2, "mana_cost": 80, "cooldown": 6},
							{"damage": 120, "range": 2, "mana_cost": 105, "cooldown": 6},
							{"damage": 170, "range": 3, "mana_cost": 135, "cooldown": 7},
							{"damage": 250, "range": 3, "mana_cost": 160, "cooldown": 7}
						]
					},
					{
						"id": "blast_hopper",
						"name": "Blast Hopper",
						"type": "standard",
						"description": "Raze detonates an explosive beneath her feet, launching herself toward the direction she's facing. While in the air she fires both barrels of her shotgun down at her enemies, damaging and blinding them with a deafening blast. Blinded enemies are stunned and unable to act for the duration.",
						"levels": [
							{"jump_distance": 2, "damage": 60, "radius": 1, "stun_turns": 1, "mana_cost": 70, "cooldown": 5},
							{"jump_distance": 2, "damage": 80, "radius": 1, "stun_turns": 1, "mana_cost": 90, "cooldown": 5},
							{"jump_distance": 3, "damage": 100, "radius": 1, "stun_turns": 2, "mana_cost": 115, "cooldown": 6},
							{"jump_distance": 3, "damage": 150, "radius": 1, "stun_turns": 2, "mana_cost": 140, "cooldown": 6}
						]
					},
					{
						"id": "three_cheers",
						"name": "Three Cheers",
						"type": "standard",
						"description": "Raze marks an enemy and unleashes three rapid shots from her modified firearm. Each hit deals a portion of her attack damage and tears away at the target's armor, leaving it increasingly exposed. The armor damage fades after a short duration.",
						"levels": [
							{"shots": 3, "damage_pct": 0.5, "armor_reduction_per_shot": 1, "duration": 1, "mana_cost": 80, "cooldown": 5},
							{"shots": 3, "damage_pct": 0.6, "armor_reduction_per_shot": 2, "duration": 1, "mana_cost": 105, "cooldown": 5},
							{"shots": 3, "damage_pct": 0.7, "armor_reduction_per_shot": 3.5, "duration": 2, "mana_cost": 130, "cooldown": 6},
							{"shots": 3, "damage_pct": 0.8, "armor_reduction_per_shot": 5, "duration": 2, "mana_cost": 155, "cooldown": 6}
						]
					},
					{
						"id": "kiss_the_wastes",
						"name": "Kiss the Wastes",
						"type": "ultimate",
						"description": "Ultimate: Raze blows her target a kiss before unleashing a barrage of three incendiary shots. She becomes completely committed to the attack, unable to move, act, or use items while firing one shot per turn. Each shot tracks the target, or its last known position if it dies, dealing heavy damage and setting its victim ablaze. The impact also scatters burning fragments across adjacent columns, catching nearby enemies in the inferno.",
						"levels": [
							{"hits": 3, "main_damage": 200, "splash_damage": 100, "burn_per_turn": 50, "burn_duration": 5, "mana_cost": 200, "cooldown": 10},
							{"hits": 3, "main_damage": 280, "splash_damage": 140, "burn_per_turn": 75, "burn_duration": 5, "mana_cost": 270, "cooldown": 11},
							{"hits": 3, "main_damage": 380, "splash_damage": 160, "burn_per_turn": 115, "burn_duration": 6, "mana_cost": 350, "cooldown": 12}
						]
					},
				],
				"level_up": {
					"strength": 3.2,
					"agility": 1.2,
					"intelligence": 2.1
				},
			},
		],
		"enemies": [
			{
				"id": "scorchlands_melee",
				"name": "Scorchlands melee creep",
				"image": "res://assets/enemies/scorchlands_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "scorchlands_melee_2",
				"name": "Scorchlands melee creep",
				"image": "res://assets/enemies/scorchlands_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "scorchlands_range",
				"name": "Scorchlands range creep",
				"image": "res://assets/enemies/scorchlands_range.png",
				"type": "range",
				"projectile": "rifle_bullet",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 57,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/scorchlands_raze.jpg",
		"battle_background": "res://assets/battle_areas/scorchlands_area.jpg"
	},

	"the_bronze_dominion": {
		"name": "The Bronze Dominion",
		"description": "The Bronze Dominion was once the greatest human empire in the known world, built upon immense cities, fortified roads, and an army whose discipline became legendary.
		Its rulers believed that order was the foundation of civilization, and for centuries their banners marked the borders of a realm that seemed impossible to challenge.
		At the heart of the Dominion stood its capital, a vast city of stone towers, monumental gates, and bronze-clad fortresses.
		What remains of the empire is a scarred collection of fortified settlements and abandoned roads, guarded by soldiers who refuse to accept that their war is over.",
		"music": "the_bronze_dominion",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_hollowlands": {
		"name": "The Hollowlands",
		"description": "The Hollowlands were once the borderlands between three powerful kingdoms, a harsh region of rocky hills and barren valleys that held little value beyond the legends surrounding it.
		For generations, stories spread of an immense treasure buried somewhere beneath the land. No one knew who had hidden it or how it came to be there, but the rumors grew with every retelling until the kingdoms became convinced that whoever claimed the riches would possess enough wealth to dominate the others.
		Armies marched across the valleys while sorcerers tore apart the land in search of the treasure. Entire fortresses were destroyed, and thousands died beneath the banners of kingdoms that believed victory would make the sacrifice worthwhile.
		",
		"music": "the_hollowlands",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"aureth": {
		"name": "Aureth",
		"description": "Aureth is an ancient city built among towering cliffs and immense natural formations of stone. At its heart stands a colossal temple carved directly into the mountainside, its foundations descending into caverns that reach far beneath the surface.
		What began as a small settlement around the temple grew into one of the greatest religious centers of the ancient world.
		Pilgrims traveled from distant kingdoms to worship within its halls, while generations of priests, scholars, and holy warriors were trained within the city's many sanctuaries.
		At its height, Aureth was a thriving city of monumental stairways, stone bridges, crowded markets, libraries, monasteries, and fortified temples built into the cliffs. Its wealth came from the countless pilgrims who passed through its gates, and its influence extended far beyond the mountains surrounding it.
		Until one of the city's most devoted knights returned from war having lost his faith and descended beneath the temple seeking answers.",
		"music": "aureth",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"vaelith": {
		"name": "Vaelith",
		"description": "Vaelith is an ancient city built upon a chain of enormous mountain peaks, far above the valleys below. Its towers, bridges, and palaces cling to sheer cliffs, connected by vast stone arches that disappear into the clouds.
		The city was built in isolation, deliberately separated from the kingdoms of the lowlands. Over centuries, Vaelith became a center of arcane study and political power, ruled by an ancient royal dynasty whose authority extended across the surrounding mountains.
		At the highest point of the city stands the Crownspire, the seat of the ruling dynasty. From there, the entire mountain range can be seen stretching beyond the clouds.
		But the isolation that protected Vaelith from the outside world also allowed its rulers to hide their own conflicts.
		Beneath the magnificent towers, rival factions fought for control of the Crownspire, while ancient magical oaths bound the city's most powerful guardians to whoever occupied the throne.",
		"music": "vaelith",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"kharuun": {
		"name": "Kharuun",
		"description": "Kharuun is a remote, mountainous island rising far above the surrounding sea. Steep cliffs, mist-covered valleys, and ancient forests divide the island, while narrow paths lead toward settlements hidden among the highlands.
		For centuries, the people of Kharuun have lived apart from the great kingdoms of the mainland. Their isolation allowed them to develop a unique understanding of magic, treating it not as a weapon or a divine gift, but as a discipline that must be studied, practiced, and passed from one generation to the next.
		Deep within the highest mountains lie sealed chambers containing records of magical experiments that predate the oldest known civilizations.
		Outsiders often mistake the people of Kharuun for simple mystics. In truth, their traditions are far more precise than the rituals practiced in most kingdoms.",
		"music": "kharuun",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"kharazhul": {
		"name": "Kharazhul",
		"description": "Kharazhul is a vast mountain range hidden beneath perpetual mist, where jagged peaks rise above narrow valleys and ancient forests cling to the steep slopes.
		The mountains are home to enormous predators and creatures found nowhere else in the world, forcing the people who live there to become hunters of extraordinary skill.
		The oldest settlements are built around ancient temples carved directly into the mountainsides. Their walls are covered with depictions of two figures whose faces have been deliberately erased from every surviving carving. The people call them the Hunger Below.
		According to the oldest traditions, the Hunger Below must be fed. Blood spilled in battle, during ritual hunts, and at sacred ceremonies is collected and carried into the highest temples, where it is offered to whatever sleeps beneath the mountains.",
		"music": "kharazhul",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_sandgrave": {
		"name": "The Sandgrave",
		"description": "The Sandgrave is a vast desert where the horizon stretches unbroken in every direction. Endless dunes move with the wind, burying old roads, ruins, and entire settlements beneath layers of shifting sand.
		The region receives almost no rain, and the brutal heat makes travel across the open desert dangerous even for experienced wanderers. Scattered outposts mark the few routes that cross the wasteland, each separated by days of difficult travel.
		The sand itself is alive with movement. Enormous creatures burrow through the depths, sensing footsteps from far below before erupting from the ground without warning.
		Some are little more than predators. Others are large enough to swallow entire caravans.",
		"music": "the_sandgrave",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"qadaris": {
		"name": "Qadaris",
		"description": "Qadaris is a vast expanse of golden dunes stretching across the eastern reaches of the world. From a distance, it appears to be an ordinary desert, barren and silent beneath the endless sun.
		The sands of Qadaris are part of something far greater than any living creature. Beneath the dunes lies a vast consciousness that extends across the entire region, aware of every movement upon its surface and every change within its depths.
		No single creature can comprehend such a mind. Its thoughts move slowly, measured not in moments or years, but in generations. Entire mountains may rise and disappear before one of its thoughts reaches completion.
		The inhabitants of the surrounding lands know nothing of this. To them, the shifting dunes are simply the result of wind and weather.
		Every few generations, the desert gathers a fragment of itself and gives it form. These beings serve as its eyes, its hands, and its voice among the smaller creatures of the world.",
		"music": "qadaris",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"carthane": {
		"name": "Carthane",
		"description": "Carthane is a wealthy city-state built upon trade, contracts, and the relentless pursuit of profit. Its towering districts rise around enormous markets where goods from nearly every corner of the world can be bought, sold, exchanged, or quietly acquired.
		Carthane has no great royal dynasty and little interest in ancient notions of honor. Its most powerful figures are merchants, financiers, guildmasters, and those wealthy enough to make laws work in their favor.
		Here, almost anything can be bought. Information has a price. Protection has a price. Loyalty has a price. Even justice can sometimes be negotiated, provided the buyer can afford the right contract.
		Despite its reputation, Carthane is not lawless. Its laws are among the most complicated in the world, designed to protect commerce above all else. Clever merchants can exploit them for generations, while those who fail to understand the fine print may lose everything without a single law being broken.
		Beneath the city lies an enormous network of abandoned tunnels and forgotten passages. Generations ago, Carthane's merchant houses attempted to establish trade routes through the deep earth, seeking rare minerals and resources untouched by the surface kingdoms.
		But the expeditions were eventually abandoned, and the official records were sealed.",
		"music": "carthane",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_wargrave": {
		"name": "The Wargrave",
		"description": "The Wargrave is a vast battlefield stretching across the southern lands, where generations of armies have fought over territory, borders, and causes long forgotten. What was once a fertile region has become an endless expanse of ruined fortifications, broken weapons, and countless dead.
		But the dead of the Wargrave do not return to the earth. The bodies left upon the battlefield do not decay. Flesh remains preserved long after life has left it, buried beneath newer layers of corpses as battle after battle adds to the growing mass.
		Over the centuries, the battlefield has become a landscape of its own. Hills formed from fallen soldiers rise beside abandoned trenches, while old roads disappear beneath layers of armor, bones, and preserved remains. Entire armies lie beneath the ground, their names and banners forgotten.",
		"music": "the_wargrave",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_blackveins": {
		"name": "The Blackveins",
		"description": "The Blackveins are a bleak highland region where dark streams of an unknown substance flow from the hills and disappear into the forests below.
		The thick, tar-like liquid stains the stone black and gathers in stagnant pools along the lower valleys.
		The hills are home to scattered clans who have learned to survive among the harsh terrain and the strange substance that flows through it. They avoid the deepest valleys, where the pools are thickest and the air carries an unpleasant metallic smell.
		Travelers have long called the region the Blackveins because the dark streams resemble enormous veins running through the mountains.",
		"music": "the_blackveins",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"gloamwood": {
		"name": "Gloamwood",
		"description": "Gloamwood is an immense forest stretching for hundreds of miles beneath the slopes of the Blackveins. Its ancient trees form an almost continuous canopy, turning the forest floor into a world of permanent twilight.
		For centuries, the Gloamwood was one of the most prosperous wilderness regions in the world. Hidden settlements flourished beneath the trees, connected by ancient paths and protected by powerful wardens who kept the peace between the many creatures that called the forest home.
		That peace ended when the dark substance flowing from the Blackveins began to spread into the woodland.
		It collected in stagnant pools between the roots, staining the soil and slowly changing the forest.
		The oldest inhabitants remember a time when the forest was ruled by a powerful king-mage who maintained its fragile balance for generations. His reign ended when a creature from beyond the mortal world entered the Gloamwood, seeking to consume the forest and claim it as its own.
		The creature was defeated, but the battle left parts of the forest permanently scarred. The fires ignited by its death spread through the black pools, creating flames that burned long after there was nothing left to consume.
		Deep within the forest, travelers occasionally find a skeletal figure standing motionless among the roots, bow still in hand, as though waiting for a battle that ended centuries ago.",
		"music": "gloamwood",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_stonewild": {
		"name": "The Stonewild",
		"description": "The Stonewild is an immense jungle where ancient ruins disappear beneath layers of roots, vines, and moss.
		Towering trees block out much of the sky, while enormous stone structures rise from the vegetation, remnants of a civilization that vanished long ago.
		Strange energy moves through the oldest parts of the jungle, causing ancient mechanisms to activate and stone figures to move when no living creature is near them.
		Beneath the deepest layers of the jungle lie enormous chambers. Within them are traces of creatures that once dominated the region long before humans built their first temples.
		Two of the largest chambers remain sealed.",
		"music": "the_stonewild",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"thundersteppe": {
		"name": "Thundersteppe",
		"description": "The Thundersteppe is a vast highland expanse of red earth, barren plateaus, and endless winds.
		Stretching beneath an open sky, the region offers little shelter from the violent storms that sweep across the land throughout the year.
		Scattered clans travel between settlements and seasonal camps, following the rains that bring life to the otherwise unforgiving land.
		Ancient structures lay scattered across the plateaus. Ruined towers and strange metal frameworks stand on the highest ridges, positioned precisely where the storms strike most often.
		Some clans believe these structures were built by their ancestors to communicate with the storms. Others believe they were built to control them.
		The most ambitious among them have begun restoring the ancient devices, combining old designs with their own inventions to capture the power of lightning.",
		"music": "thundersteppe",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"glasslands": {
		"name": "Glasslands",
		"description": "The Glasslands are a barren expanse of cracked earth, scorched rock, and narrow valleys where water is worth more than gold.
		Rain falls only a few times each year, and entire communities survive by collecting every drop before the dry winds return.
		The people who inhabit the region have developed strange ways of surviving its relentless climate. Ancient burrowing creatures roam beneath the surface, and some settlements have learned to guide them through the earth, using their unusual abilities to create networks of hollow glass tunnels beneath the desert.
		When the rare rains arrive, water flows through these underground channels and collects in hidden reservoirs. A single intact system can sustain a settlement for months.
		The Glasslands are also home to scattered outlaw communities that have existed beyond the reach of distant kingdoms for generations.
		Religious orders from the surrounding lands have repeatedly attempted to eradicate these tribes traditions, declaring them dangerous and unnatural.
		Hidden among the barren hills are the remains of an old academy whose purpose has been deliberately erased from surviving records. Its sealed chambers contain evidence of generations of experiments involving magic, bloodlines, and the suppression of supernatural abilities.",
		"music": "glasslands",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"veyraku": {
		"name": "Veyraku",
		"description": "Veyraku was once a secluded island civilization renowned for its mastery of the blade, intricate craftsmanship, and traditions that had been preserved for countless generations.
		Every warrior of Veyraku carried a mask carved by hand and bound to their lineage.
		It represented the identity of its wearer, their family, their achievements, and their place within society.
		The island's greatest masters devoted their entire lives to perfecting the art of the sword. Duels were treated as sacred rituals, and the techniques developed in Veyraku were guarded with extraordinary discipline.
		For centuries, the islands prospered in isolation. Then, in a single night, everything ended. Fires spread across the settlements while the sea surrounding the islands began to rise in unnatural waves.
		No surviving record explains what caused the catastrophe. Some believe the ruling houses attempted to harness a power they could not control. Others claim the destruction began when the island's oldest traditions were broken.
		By dawn, Veyraku had ceased to exist as a civilization.",
		"music": "veyraku",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"velashan": {
		"name": "Velashan",
		"description": "Velashan was once a renowned city of scholars, artists, and sacred artisans, built around a tradition of mystical calligraphy unlike any practiced elsewhere in the world.
		The people of Velashan believed that written symbols possessed power beyond their physical form. Every line, curve, and mark carried meaning, and master calligraphers spent decades studying the relationship between ink, thought, and spirit.
		At the center of the city stood an ancient temple containing a sacred runestone. Once in a generation, a chosen guardian would perform the Binding, painting a series of symbols upon the stone with specially prepared temple ink.
		The ritual connected the guardian to the people of Velashan, allowing them to share strength, pain, and life itself. The guardian became both protector and vessel, carrying the collective spirit of the city within a single soul.
		For centuries, the ritual was performed without failure. Then one guardian attempted to improve it. The ink had been altered before the ceremony, contaminated with a substance whose origin was never discovered.
		When the first symbol was painted, the ritual twisted upon itself. The guardian survived by forcing the corruption outward through the bond.
		Every other soul connected to the ritual received it instead.",
		"music": "velashan",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_drowned_marches": {
		"name": "The Drowned Marches",
		"description": "The Drowned Marches are a vast expanse of flooded lowlands, shallow lakes, muddy islands, and winding waterways stretching across the eastern frontier.
		Thousands of small tarns cover the region, separated by narrow strips of land that disappear beneath the water whenever the rains arrive.
		For generations, the people of the Marches lived under rulers they believed to be divine guardians of their land. The truth was far darker.
		Those who claimed to speak for the old gods were creatures that had taken control of the region from within, manipulating its people through fear, ritual, and carefully maintained superstition.
		When an invading army finally entered the Marches, what followed became one of the longest wars in the region's history.
		The conflict lasted seven years. Battles were fought across islands, flooded villages, narrow causeways, and endless stretches of mud. Armies disappeared beneath the water, entire settlements changed hands repeatedly, and thousands of soldiers died without their bodies ever being recovered.
		The people of the Marches still tell stories of lights moving across the water at night, far from any settlement.
		Some believe they are the spirits of those who died during the war.",
		"music": "the_drowned_marches",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"yun_shai": {
		"name": "Yun-Shai",
		"description": "Yun-Shai is an ancient land shaped by water, where enormous rivers once carved their way through fertile valleys before a catastrophic flood swallowed entire civilizations beneath the waves.
		Long before the modern kingdoms existed, the people of Yun-Shai built vast systems of canals, reservoirs, stone embankments, and enormous floodgates to control the waters. Their engineers became renowned for their ability to redirect rivers and hold back floods that would have destroyed lesser civilizations.
		Then came the Great Deluge. For months, the waters continued to rise despite every attempt to contain them. Rivers changed their courses, mountainsides collapsed, and entire cities disappeared beneath the expanding inland sea.
		The people of Yun-Shai eventually constructed a colossal network of channels designed to drain the flooded valleys and return the waters to the ocean.
		Today, Yun-Shai is a vast region of ancient riverbeds, enormous stone channels, ruined dams, and half-buried cities. Some waterways still flow through structures built thousands of years ago, following courses determined by engineers whose names have long been forgotten.",
		"music": "yun_shai",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_last_horizon": {
		"name": "The Last Horizon",
		"description": "The Last Horizon is a vast frontier at the farthest edge of the known world, where the roads of the great kingdoms gradually disappear into untouched wilderness.
		Few permanent settlements exist beyond the old borders, and the maps of most kingdoms simply end at the beginning of the region.
		For centuries, explorers believed there was little beyond the distant mountains and endless plains. Those who ventured farther rarely returned, and their reports were dismissed as the exaggerations of exhausted travelers.
		That changed when new paths began appearing across the frontier.
		Ancient roads emerged from beneath the soil. Stone markers were discovered deep within forests. Ruined structures stood in places no known civilization had ever settled. Even the oldest maps began proving incomplete.",
		"music": "the_last_horizon",
		"heroes": [
			{
				"id": "nightshroud",
				"name": "Nightshroud",
				"image": "res://assets/heroes/Nightshroud.png",
				"background": "res://assets/zones/the_last_horizon.jpg",
				"range_type": "Range",
				"attack_effect": "dark_halo",
				"main_stat": "Universal",
				"damage_per_main_stat": 0.5,
				"stats": {
					"strength": 23,
					"agility": 23,
					"intelligence": 23,
					"range": 425,
					"hp": 626,
					"mana": 351,
					"armor": 4.83,
					"damage": "55-61",
					"speed": 1
				},
				"skills": [
					{
						"id": "hollowing_presence",
						"name": "Hollowing Presence",
						"type": "standard",
						"description": "Nightshroud causes an instant panic to grip its enemies, weakening their defensive and offensive abilities. The victimes damage is reduced by a percentage of their maximum damage, while their armor is reduced by a flat amount for the duration.",
						"levels": [
							{"duration": 3, "damage_reduction_percent": 20, "armor_reduction": 2, "mana_cost": 80, "cooldown": 6},
							{"duration": 3, "damage_reduction_percent": 25, "armor_reduction": 3, "mana_cost": 115, "cooldown": 8},
							{"duration": 4, "damage_reduction_percent": 40, "armor_reduction": 4, "mana_cost": 180, "cooldown": 10},
							{"duration": 4, "damage_reduction_percent": 45, "armor_reduction": 6, "mana_cost": 260, "cooldown": 12}
						]
					},
					{
						"id": "mind_devourer",
						"name": "Mind Devourer",
						"type": "standard",
						"description": "Nightshroud tears a fragment of consciousness from an enemy and consumes it. The target suffers damage, while Nightshroud restores a portion of his own health based on the damage dealt.",
						"levels": [
							{"damage": 115, "hp_restoration_percent": 40, "range": 4, "mana_cost": 110, "cooldown": 10},
							{"damage": 165, "hp_restoration_percent": 50, "range": 4, "mana_cost": 140, "cooldown": 12},
							{"damage": 215, "hp_restoration_percent": 60, "range": 4, "mana_cost": 180, "cooldown": 14},
							{"damage": 285, "hp_restoration_percent": 70, "range": 4, "mana_cost": 230, "cooldown": 16}
						]
					},
					{
						"id": "sleepless_curse",
						"name": "Sleepless Curse",
						"type": "standard",
						"description": "Nightshroud traps an enemy's consciousness within a waking nightmare. The victim stays in place and suffers damage each turn while trapped in the nightmare. The curse ends if the victim receives damage from another source.",
						"levels": [
							{"duration": 2, "damage": 70, "range": 4, "mana_cost": 120, "cooldown": 8},
							{"duration": 3, "damage": 95, "range": 4, "mana_cost": 160, "cooldown": 10},
							{"duration": 4, "damage": 110, "range": 4, "mana_cost": 200, "cooldown": 12},
							{"duration": 4, "damage": 150, "range": 4, "mana_cost": 250, "cooldown": 14}
						]
					},
					{
						"id": "the_terror_within",
						"name": "The Terror Within",
						"type": "ultimate",
						"description": "Ultimate: Nightshroud reveals the enemy's greatest fear. The target suffers massive damage and is afflicted with Fear, forcing it to flee from Nightshroud. While fleeing, the target suffers additional damage each turn.",
						"levels": [
							{"initial_damage": 300, "fear_duration": 2, "damage_per_turn": 50, "mana_cost": 200, "cooldown": 12},
							{"initial_damage": 400, "fear_duration": 2, "damage_per_turn": 75, "mana_cost": 250, "cooldown": 14},
							{"initial_damage": 475, "fear_duration": 2, "damage_per_turn": 110, "mana_cost": 300, "cooldown": 16}
						]
					}
				],
				"level_up": {
					"strength": 2.5,
					"agility": 2.5,
					"intelligence": 2.5
				},
			}
		],
		"enemies": [
			{
				"id": "the_last_horizon_melee",
				"name": "Last Horizon melee creep",
				"image": "res://assets/enemies/the_last_horizon_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_last_horizon_melee_2",
				"name": "Last Horizon melee creep",
				"image": "res://assets/enemies/the_last_horizon_melee.png",
				"type": "melee",
				"main_stat": "strength",
				"main_stat_value": 10,
				"hp": 225,
				"mana": 50,
				"damage": 10,
				"speed": 1,
				"armor": 1.5,
				"XP": 57,
				"gold": "34-39"
			},
			{
				"id": "the_last_horizon_range",
				"name": "Last Horizon range creep",
				"image": "res://assets/enemies/the_last_horizon_range.png",
				"type": "range",
				"flying": true,
				"projectile": "shadow_orb",
				"main_stat": "agility",
				"main_stat_value": 10,
				"hp": 150,
				"mana": 50,
				"damage": 20,
				"speed": 1,
				"armor": 1,
				"XP": 57,
				"gold": "43-52"
			}
		],
		"unlocked": true,
		"background": "res://assets/zones/the_last_horizon.jpg",
		"battle_background": "res://assets/battle_areas/the_last_horizon_area.jpg"
	},

	"the_sunscar": {
		"name": "The Sunscar",
		"description": "The Sunscar is a vast stretch of barren land where the heat of the sun has reduced once-fertile valleys to cracked earth and dust.
		But the region was not always this way. Centuries ago, The Sunscar endured a period of drought so severe that crops failed across entire kingdoms. Season after season passed without meaningful rain, and desperation slowly replaced reason.
		Communities abandoned their homes, settlements fought over wells, and travelers were blamed for the misfortune that had fallen upon the land.
		Among the most persecuted were wandering mages.
		Their presence was blamed for the failing rains, the dying crops, and the endless heat. Villages turned on anyone suspected of practicing magic, and entire groups were driven into the wilderness. Some were captured and publicly executed, while others disappeared into the desert, carrying their knowledge with them.
		The descendants of those who survived formed scattered communities across The Sunscar, relying on ancient wells, underground cisterns, and carefully preserved knowledge of the land. Some still refuse to speak of magic. Others secretly practice the very arts their ancestors were once killed for.
		",
		"music": "the_sunscar",
		"heroes": [],
		"unlocked": true,
		"background": ""
	},

	"the_veilbound": {
		"name": "The Veilbound",
		"description": "The Veilbound is an isolated land dominated by an ancient religious order that has spent generations studying the boundary between the physical world and something that exists beyond it.
		The order's temples are built around strange natural formations where reality appears unusually thin.
		Shadows move incorrectly, sounds travel without a source, and objects occasionally appear to exist in two places at once. The Veilbound believe these places are sacred gateways to a realm inhabited by beings they call the Ascended.
		Children chosen by the order begin their training at an early age. They study meditation, ritual magic, ancient texts, and the strange phenomena surrounding the Veil.
		Only a handful are eventually permitted to attempt the Rite of Crossing, the final trial required to become a full member of the order.
		During the ritual, the initiate must pass through the Veil and survive in the realm beyond it.
		Those who return are never quite the same. Their perception changes. Some develop the ability to see things hidden from ordinary eyes. Others return with memories of places that cannot exist in the physical world. A few come back unable to recognize their own reflections.",
		"music": "the_veilbound",
		"heroes": [],
		"unlocked": true,
		"background": ""
	}
}


# ============================================================
# ZONE FUNCTIONS
# ============================================================

## Converts a zone's display name into its dictionary key - lowercase,
## spaces and hyphens as underscores (e.g. "The Verdant Scar" ->
## "the_verdant_scar", "Yun-Shai" -> "yun_shai"). Zone ids are derived
## from their names this way, so a zone renamed later should get its id
## updated to match.
## The map itself links its labels to zones by id (Map.gd's REGIONS).
func zone_id_from_name(zone_name: String) -> String:
	return zone_name.to_lower().replace(" ", "_").replace("-", "_")


func select_zone(zone_id: String) -> void:
	if not zones.has(zone_id):
		print("ERROR: Zone does not exist: ", zone_id)
		return

	selected_zone = zone_id


## Convenience wrapper: select a zone by its display name, e.g.
## GameManager.select_zone_by_name("The Verdant Scar").
func select_zone_by_name(zone_name: String) -> void:
	select_zone(zone_id_from_name(zone_name))


func get_selected_zone() -> Dictionary:
	if selected_zone == "":
		return {}

	return zones[selected_zone]


func get_zone(zone_id: String) -> Dictionary:
	if not zones.has(zone_id):
		return {}

	return zones[zone_id]


## Searches every zone's hero list for a matching id and returns that
## hero's full static definition (stats, skills, image, etc). Used by
## the Battle scene, which only has the recruited hero's id saved in
## the player's data file and needs the rest looked back up.
func get_hero_by_id(hero_id: String) -> Dictionary:
	for zone_id in zones.keys():
		var heroes: Array = zones[zone_id].get("heroes", [])
		for hero in heroes:
			if hero.get("id", "") == hero_id:
				return hero
	return {}


## `hero` as it looks in `skin` ("arcana"): a copy with the skin's own
## keys laid over it. Returns `hero` itself when it has no such skin.
func get_hero_skin(hero: Dictionary, skin: String) -> Dictionary:
	if not hero.has(skin):
		return hero
	var skinned: Dictionary = hero.duplicate()
	skinned.merge(hero[skin], true)
	return skinned


# ------------------------------------------------------------------
# Echoes in the world: every hero holds one to begin with (a rival is born
# with it; the player's awakens on clearing their home zone), so there are
# exactly as many Echoes in a game as there are heroes. The final stage
# opens to the player once they hold at least ECHOES_REQUIRED_SHARE of
# them; counts are shown as "held/required", and keep counting past it.
# ------------------------------------------------------------------

const ECHOES_REQUIRED_SHARE := 0.5


## How many Echoes exist in a game - one per hero across every zone.
func get_total_echoes() -> int:
	var hero_ids := {}
	for zone_id in zones.keys():
		for hero in zones[zone_id].get("heroes", []):
			var hero_id: String = hero.get("id", "")
			if hero_id != "":
				hero_ids[hero_id] = true
	return hero_ids.size()


## How many Echoes the player needs to open the final stage: half of all of
## them (ECHOES_REQUIRED_SHARE), rounded up.
func get_echoes_required() -> int:
	return int(ceil(get_total_echoes() * ECHOES_REQUIRED_SHARE))


## `count` Echoes as shown to the player: "held/required" (e.g. "3/9") -
## the held side keeps counting past the requirement ("11/9").
func format_echoes(count: int) -> String:
	return "%d/%d" % [count, get_echoes_required()]


## Which zone a given hero id originally belongs to (i.e. shows up in
## that zone's "heroes" list) - "" if not found. Used to tell whether
## a hero fight is happening in the player's own recruited hero's home
## zone (in which case that one hero is excluded from the fight pool)
## or a foreign one (where every hero in it is eligible).
func get_zone_id_for_hero(hero_id: String) -> String:
	if hero_id == "":
		return ""
	for zone_id in zones.keys():
		var heroes: Array = zones[zone_id].get("heroes", [])
		for hero in heroes:
			if hero.get("id", "") == hero_id:
				return zone_id
	return ""


# ------------------------------------------------------------------
# Hero fights: clearing every stage of a zone without it being fully
# cleared before can trigger a fight against one of that zone's other
# heroes (or, in a foreign zone, any of its heroes) - see battle.gd's
# _try_start_hero_fight(). A rival hero doesn't have creep-style
# hp/damage/XP/gold fields of its own, so build_hero_fight_enemy_def()
# derives them from the hero's own stats; tune the gold multipliers
# below to rebalance that reward without touching battle.gd.
#
# The XP field used to be a flat hp-based multiplier (hp * 0.5) - as
# of Step 5 it's the same hero-kill bounty formula EnemyHeroManager
# uses for an NPC-kills-NPC duel (see EnemyHeroManager.
# get_hero_kill_bounty), so a hero's death is worth the same XP no
# matter who lands the killing blow. Routing it through here rather
# than through battle.gd means both cases share one formula for free,
# since battle.gd just reads whatever XP this enemy_def declares.
# ------------------------------------------------------------------

const HERO_FIGHT_GOLD_MIN_MULTIPLIER: float = 0.3
const HERO_FIGHT_GOLD_MAX_MULTIPLIER: float = 0.4


## Converts a hero's definition into an enemy-shaped Dictionary so it
## can be fought through the same _spawn_enemy()/_enemy_turn() path as
## regular creeps. Damage collapses from the hero's "min-max" range to
## a flat average, since enemies deal one flat number per hit rather
## than rolling a range. "range_type" ("Range"/"Melee"/"Melee", not
## always consistently capitalized) maps to the "melee"/"range" type
## regular enemies use.
func build_hero_fight_enemy_def(hero_static: Dictionary) -> Dictionary:
	var stats: Dictionary = hero_static.get("stats", {})
	var hp: float = float(stats.get("hp", 1))
	var hero_id: String = hero_static.get("id", "")

	var damage_parts: PackedStringArray = str(stats.get("damage", "0-0")).split("-")
	var damage_min: float = float(damage_parts[0]) if damage_parts.size() > 0 else 0.0
	var damage_max: float = float(damage_parts[1]) if damage_parts.size() > 1 else damage_min
	var flat_damage: float = roundi((damage_min + damage_max) / 2.0)

	var is_ranged: bool = str(hero_static.get("range_type", "")).to_lower().begins_with("range")

	return {
		"id": hero_id,
		"name": hero_static.get("name", "Rival Hero"),
		"image": hero_static.get("image", ""),
		"battle_scale": hero_static.get("battle_scale", 1.0),
		# A ranged rival's reach in columns, if its hero data sets one (else
		# the standard ranged reach - see battle.gd's _enemy_attack_range()).
		"attack_range": hero_static.get("attack_range", -1),
		"type": "range" if is_ranged else "melee",
		"hp": hp,
		"damage": flat_damage,
		"armor": float(stats.get("armor", 0)),
		"XP": roundi(EnemyHeroManager.get_hero_kill_bounty(hero_id)),
		"gold": "%d-%d" % [roundi(hp * HERO_FIGHT_GOLD_MIN_MULTIPLIER), roundi(hp * HERO_FIGHT_GOLD_MAX_MULTIPLIER)],
		# Hero portraits are drawn facing right; battle.gd's
		# _spawn_enemy() uses this to mirror the art when it's placed
		# on the enemy side, so it faces the player's hero instead.
		"is_hero_fight": true,
		# Distinguishes the actual rival hero from a regular creep (and
		# from its own summoned Elderwild Companion ally, which also sets
		# "is_hero_fight" for the same art-flipping reason but isn't
		# the boss) - see battle.gd's _enemy_turn()/_get_hero_fight_boss().
		"is_hero_fight_boss": true,
	}


# ============================================================
# ITEM DATA
# ============================================================
# effect "heal" and "mana" are the only consumables - used from the
# battle item grid, they restore current_hp/current_mana directly and
# are removed from the inventory.
# effect "stat" items (damage, armor, strength, agility, intelligence,
# or a list of several, like Mindband) are passive equipment instead:
# PlayerManager.get_inventory_stat_bonus() sums their "value" for
# every copy currently owned, so the bonus applies only as long as the
# item stays in the inventory and disappears the moment it's sold.
# A "passive" item can carry the same "stat"/"value" pair on top of
# its passive (Cleaver's +10 damage) - get_inventory_stat_bonus() counts
# any item with a "stat" field, whatever its effect.
# An item can instead carry a "stats" dict ({stat_key: value}) for
# different bonuses per stat (Ironfang) - besides the attribute/damage/
# armor keys it may use "max_hp", "hp_regen", "max_mana" and "mana_regen". An item with a
# "requires" list (item ids) can only be bought while the player owns
# one of each; they are consumed on purchase.

# ============================================================
# SHOP DATA
# ============================================================
# Which item ids are currently sold in the Shop scene, and which of
# them have limited stock per visit (everything else is unlimited). Kept separate from `items` so the
# full item catalog (including ones not sold yet, like the stat
# boosts) doesn't have to be filtered down at runtime.

const SHOP_ITEM_IDS: Array[String] = ["health", "mana", "iron_grips", "sage_mantle",
"swiftsteps", "mindband", "grimfangs", "cleaver", "hunters_bow", "morbid_mask", "broadsword", "claymore", "ironfang", "spellfang", "shadowfang"]
const SHOP_LIMITED_STOCK_IDS: Array[String] = ["health", "mana"]
const SHOP_STOCK_PER_ITEM: int = 3


var items: Dictionary = {
	"health": {
		"id": "health",
		"name": "Health Potion",
		"image": "res://assets/items/health.png",
		"description": "Heals 350 hp",
		"effect": "heal",
		"value": 350,
		"cost": 100,
		"stackable": true
	},
	"mana": {
		"id": "mana",
		"name": "Mana Potion",
		"image": "res://assets/items/mana.png",
		"description": "Restores 150 mana",
		"effect": "mana",
		"value": 150,
		"cost": 60,
		"stackable": true
	},
	"grimfangs": {
		"id": "grimfangs",
		"name": "Grimfangs",
		"image": "res://assets/items/Grimfangs.png",
		"description": "Add +14 damage",
		"effect": "stat",
		"stat": "damage",
		"value": 14,
		"cost": 450
	},
	"iron_grips": {
		"id": "iron_grips",
		"name": "Iron Grips",
		"image": "res://assets/items/iron_grips.png",
		"description": "Adds +3 strength",
		"effect": "stat",
		"stat": "strength",
		"value": 3,
		"cost": 140
	},
	"swiftsteps": {
		"id": "swiftsteps",
		"name": "Swiftsteps",
		"image": "res://assets/items/swiftsteps.png",
		"description": "Adds +3 agility",
		"effect": "stat",
		"stat": "agility",
		"value": 3,
		"cost": 140
	},
	"sage_mantle": {
		"id": "sage_mantle",
		"name": "Sage Mantle",
		"image": "res://assets/items/sage_mantle.png",
		"description": "Adds +3 intelligence",
		"effect": "stat",
		"stat": "intelligence",
		"value": 3,
		"cost": 140
	},
	"mindband": {
		"id": "mindband",
		"name": "Mindband",
		"image": "res://assets/items/mindband.png",
		"description": "Adds +1.5 to all attributes",
		"effect": "stat",
		"stat": ["strength", "agility", "intelligence"],
		"value": 1.5,
		"cost": 155
	},
	"cleaver": {
		"id": "cleaver",
		"name": "Cleaver",
		"image": "res://assets/items/cleaver.png",
		"description": "Adds +15 damage. Passive (melee heroes only): Attacks cleave for 30% Cleave Damage to enemies within 1 column on either side.",
		"effect": "passive",
		"hero_type": "melee",
		"stat": "damage",
		"value": 15,
		"cost": 850
	},
	"hunters_bow": {
		"id": "hunters_bow",
		"name": "Hunter's Bow",
		"image": "res://assets/items/hunters_bow.png",
		"description": "Adds +15 damage. Passive (ranged heroes only): every 3rd Attack splits, also hitting another enemy within 2 columns of the target for full damage.",
		"effect": "passive",
		"hero_type": "range",
		"stat": "damage",
		"value": 15,
		"cost": 900
	},
	"morbid_mask": {
		"id": "morbid_mask",
		"name": "Morbid Mask",
		"image": "res://assets/items/morbid mask.png",
		"description": "Passive: Heals for 15% of the damage dealt by your Attacks. No other stats.",
		"effect": "passive",
		"cost": 700
	},
	"broadsword": {
		"id": "broadsword",
		"name": "Broadsword",
		"image": "res://assets/items/broadsword.png",
		"description": "Add +30 damage",
		"effect": "stat",
		"stat": "damage",
		"value": 30,
		"cost": 1000
	},
	"claymore": {
		"id": "claymore",
		"name": "Claymore",
		"image": "res://assets/items/claymore.png",
		"description": "Add +45 damage",
		"effect": "stat",
		"stat": "damage",
		"value": 45,
		"cost": 1400
	},
	"ironfang": {
		"id": "ironfang",
		"name": "Ironfang",
		"image": "res://assets/items/Ironfang.png",
		"description": "Adds +30 damage, +10 strength, +4 agility, +4 intelligence, +350 max HP and +5 HP regen per turn. Requires Grimfangs, Mindband and Iron Grips, which are consumed on purchase.",
		"effect": "stat",
		"stats": {"damage": 30, "strength": 10, "agility": 4, "intelligence": 4, "max_hp": 350, "hp_regen": 5},
		"requires": ["grimfangs", "mindband", "iron_grips"],
		"cost": 255
	},
	"spellfang": {
		"id": "spellfang",
		"name": "Spellfang",
		"image": "res://assets/items/Spellfang.png",
		"description": "Adds +30 damage, +4 strength, +4 agility, +12 intelligence, +300 max mana and +4 mana regen per turn. Requires Grimfangs, Mindband and Sage Mantle, which are consumed on purchase.",
		"effect": "stat",
		"stats": {"damage": 30, "strength": 4, "agility": 4, "intelligence": 12, "max_mana": 300, "mana_regen": 4},
		"requires": ["grimfangs", "mindband", "sage_mantle"],
		"cost": 255
	},
	"shadowfang": {
		"id": "shadowfang",
		"name": "Shadowfang",
		"image": "res://assets/items/Shadowfang.png",
		"description": "Adds +30 damage, +4 strength, +12 agility, +4 intelligence and +10 armor. Requires Grimfangs, Mindband and Swiftsteps, which are consumed on purchase.",
		"effect": "stat",
		"stats": {"damage": 30, "strength": 4, "agility": 12, "intelligence": 4, "armor": 10},
		"requires": ["grimfangs", "mindband", "swiftsteps"],
		"cost": 255
	},
}


func get_item(item_id: String) -> Dictionary:
	return items.get(item_id, {})


## Share of its Attack damage the Morbid Mask heals back - used by the
## player's own battle code and by rival heroes that own one.
const MORBID_MASK_LIFESTEAL_PCT: float = 0.15


## Total bonus to `stat_key` from an {item_id: count} inventory: every
## copy of every item with a "stat"/"value" pair (single stat or a list)
## or a "stats" dict. Shared by the player's inventory and rival heroes'
## own item lists, so both read bonuses the same way.
func sum_item_stat_bonus(inventory: Dictionary, stat_key: String) -> float:
	var total: float = 0.0
	for item_id in inventory.keys():
		var item_data: Dictionary = get_item(item_id)
		if item_data.has("stats"):
			total += float(item_data["stats"].get(stat_key, 0)) * inventory[item_id]
		if not item_data.has("stat"):
			continue
		var stat_field = item_data.get("stat", "")
		var grants_this_stat: bool = stat_field.has(stat_key) if stat_field is Array else stat_field == stat_key
		if grants_this_stat:
			total += float(item_data.get("value", 0)) * inventory[item_id]
	return total

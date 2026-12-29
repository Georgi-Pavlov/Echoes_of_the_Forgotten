extends Node

# ============================================================
# EnemyHeroManager
# ============================================================
# Owns the decision-making for every rival hero's simulated progress:
# leveling up, choosing which skill to spend a point on, buying
# potions, running its stage/hero-fight combat simulation, and - once
# a hero has cleared its own home zone (Step 5) - picking an invasion
# target and grinding/dueling toward it instead. All actual state
# lives in PlayerManager (see its "NPC hero state" section) - this
# autoload is pure logic on top of it, plus the hero-kill XP bounty
# formula used everywhere a hero dies (this file's own zone-mate/
# invasion duels, and GameManager.build_hero_fight_enemy_def() for
# when the player lands the killing blow instead).
#
# Add this script as an autoload singleton named "EnemyHeroManager"
# (Project Settings > Autoload), alongside GameManager and
# PlayerManager.

# One skill point per level, capped at 1 banked at once - same rule
# as the player (see PlayerManager.check_level_up).
const NPC_MAX_BANKED_SKILL_POINTS: int = 1

# Potions a rival always buys before any equipment - see npc_shop().
# They are capped at NPC_MAX_HEALTH_POTIONS/NPC_MAX_MANA_POTIONS below.
const NPC_RESERVE_HEALTH: int = 2
const NPC_RESERVE_MANA: int = 3
# The most potions a rival can carry of each kind.
const NPC_MAX_HEALTH_POTIONS: int = 3
const NPC_MAX_MANA_POTIONS: int = 5
# Share of its remaining gold a hero not committed to a recipe may spend
# on spare potions after a shopping trip.
const NPC_SPARE_POTION_GOLD_SHARE: float = 0.4
# Equipment a rival can hold at once (the player has 6 inventory slots).
const NPC_MAX_ITEMS: int = 6
# Set items (recipes such as Ironfang) are held back: a rival only starts on
# them at this level, and until then it carries at most
# NPC_MAX_ITEMS_BEFORE_RECIPES basic items so there is still room for a
# recipe's components. Early on rivals gear up with basic items only.
const NPC_RECIPE_MIN_LEVEL: int = 18
const NPC_MAX_ITEMS_BEFORE_RECIPES: int = 4
# Items bought per shopping trip, and how many trips a hero must then wait
# before buying its next item (every stage attempt ends in a trip, so 6
# trips is about two player battle visits). This paces gear: rivals have
# the gold long before they should have the items.
const NPC_MAX_PURCHASES_PER_TRIP: int = 1
const NPC_ITEM_COOLDOWN_TRIPS: int = 4

# Hero-kill XP bounty: 100 + 13% of the victim's total lifetime XP,
# applied uniformly whether the player or another NPC did the killing.
const HERO_KILL_BOUNTY_BASE: float = 100.0
const HERO_KILL_BOUNTY_XP_MULTIPLIER: float = 0.13


# ------------------------------------------------------------------
# XP & bounty
# ------------------------------------------------------------------

## Total XP `hero_id` has ever earned - a running lifetime total,
## computed from their level plus current progress. This is needed
## because PlayerManager.get_npc_xp() (like the player's own hero_xp)
## only tracks progress toward the NEXT level, resetting each time one
## is gained, not a lifetime total by itself.
func get_total_accumulated_xp(hero_id: String) -> float:
	var level: int = PlayerManager.get_npc_level(hero_id)
	var total: float = PlayerManager.get_npc_xp(hero_id)
	for lvl in range(1, level):
		var required: int = GameManager.get_xp_required_for_level(lvl)
		if required > 0:
			total += required
	return total


## XP bounty for killing `victim_hero_id` - see HERO_KILL_BOUNTY_BASE
## / HERO_KILL_BOUNTY_XP_MULTIPLIER above. Applies to both the player
## killing a rival hero and one rival hero killing another.
func get_hero_kill_bounty(victim_hero_id: String) -> float:
	return HERO_KILL_BOUNTY_BASE + HERO_KILL_BOUNTY_XP_MULTIPLIER * get_total_accumulated_xp(victim_hero_id)


# ------------------------------------------------------------------
# Leveling
# ------------------------------------------------------------------

## Grants `amount` XP to `hero_id` and applies any level-ups it earns
## (see _apply_npc_level_ups) - immediately spending the resulting
## skill point, if any, since a simulated hero has no popup to defer
## the choice to. Returns how many levels were gained (0 if none).
func award_npc_xp(hero_id: String, hero_static: Dictionary, amount: float) -> int:
	if amount <= 0.0:
		return 0

	PlayerManager.set_npc_xp(hero_id, PlayerManager.get_npc_xp(hero_id) + amount)
	var levels_gained: int = _apply_npc_level_ups(hero_id, hero_static)

	if levels_gained > 0:
		_spend_npc_skill_point(hero_id, hero_static)

	return levels_gained


## Same mechanics as PlayerManager.check_level_up(), just reading/
## writing this NPC's own state instead of the player's hero: walks
## up through however many levels the banked XP covers, growing
## strength/agility/intelligence per the hero's static level_up dict,
## and banking one skill point per level gained (capped at
## NPC_MAX_BANKED_SKILL_POINTS). Returns how many levels were gained.
func _apply_npc_level_ups(hero_id: String, hero_static: Dictionary) -> int:
	var level: int = PlayerManager.get_npc_level(hero_id)
	var xp: float = PlayerManager.get_npc_xp(hero_id)
	var level_up_growth: Dictionary = hero_static.get("level_up", {})
	var levels_gained: int = 0

	while true:
		var xp_required: int = GameManager.get_xp_required_for_level(level)
		if xp_required <= 0 or xp < float(xp_required):
			break

		xp -= xp_required
		level += 1
		levels_gained += 1

		for stat_key in level_up_growth.keys():
			var growth: float = float(level_up_growth[stat_key])
			var new_value: float = PlayerManager.get_npc_stat(hero_id, stat_key) + growth
			PlayerManager.set_npc_stat(hero_id, stat_key, new_value)

	if levels_gained > 0:
		PlayerManager.set_npc_level(hero_id, level)
		PlayerManager.set_npc_xp(hero_id, xp)
		var points: int = PlayerManager.get_npc_skill_points(hero_id) + levels_gained
		PlayerManager.set_npc_skill_points(hero_id, mini(NPC_MAX_BANKED_SKILL_POINTS, points))

	return levels_gained


# ------------------------------------------------------------------
# Skill choice
# ------------------------------------------------------------------

## True if `skill_id` could have a point spent on it right now for
## this NPC - same eligibility rules as PlayerManager.
## can_spend_skill_point_on(), just against this hero's own simulated
## state instead of the player's.
func _npc_can_spend_skill_point_on(hero_id: String, skill_id: String, hero_static: Dictionary) -> bool:
	if PlayerManager.get_npc_skill_points(hero_id) <= 0:
		return false

	var skill_data: Dictionary = {}
	for skill in hero_static.get("skills", []):
		if skill.get("id", "") == skill_id:
			skill_data = skill
			break
	if skill_data.is_empty():
		return false

	var skill_type: String = skill_data.get("type", "standard")
	var next_level: int = PlayerManager.get_npc_skill_level(hero_id, skill_id) + 1
	if next_level > GameManager.get_max_skill_level(skill_type):
		return false

	var required_level: int = GameManager.get_skill_level_unlock_requirement(skill_type, next_level)
	return required_level >= 0 and PlayerManager.get_npc_level(hero_id) >= required_level


## A hero whose kit only works with one skill learns it before anything else
## (Erynd without his Elderwild Companion is just a weak ranged hero, and the
## random pick below can leave it unlearned for good).
const CORE_SKILL_IDS := {"erynd": "elderwild_companion"}


## Spends this NPC's one banked skill point (if any) on a random
## eligible skill - an eligible ULTIMATE is always chosen over any
## eligible standard skill, per design; among ties within whichever
## pool is used, the pick is random. Returns true if a point was spent.
func _spend_npc_skill_point(hero_id: String, hero_static: Dictionary) -> bool:
	if PlayerManager.get_npc_skill_points(hero_id) <= 0:
		return false

	var eligible_ultimates: Array = []
	var eligible_standards: Array = []
	for skill in hero_static.get("skills", []):
		var skill_id: String = skill.get("id", "")
		if not _npc_can_spend_skill_point_on(hero_id, skill_id, hero_static):
			continue
		if skill.get("type", "standard") == "ultimate":
			eligible_ultimates.append(skill_id)
		else:
			eligible_standards.append(skill_id)

	var core_skill_id: String = CORE_SKILL_IDS.get(hero_id, "")
	if core_skill_id != "" and PlayerManager.get_npc_skill_level(hero_id, core_skill_id) <= 0 and core_skill_id in eligible_standards:
		eligible_ultimates = []
		eligible_standards = [core_skill_id]

	var pool: Array = eligible_ultimates if not eligible_ultimates.is_empty() else eligible_standards
	if pool.is_empty():
		return false

	var chosen_skill_id: String = pool[randi() % pool.size()]
	var next_level: int = PlayerManager.get_npc_skill_level(hero_id, chosen_skill_id) + 1
	PlayerManager.set_npc_skill_level(hero_id, chosen_skill_id, next_level)
	PlayerManager.set_npc_skill_points(hero_id, PlayerManager.get_npc_skill_points(hero_id) - 1)
	return true


# ------------------------------------------------------------------
# Shopping
# ------------------------------------------------------------------

## A rival's shopping trip, run after every fight (and when it flees).
## Order of business:
##   1. Survival first: potions up to the reserve (NPC_RESERVE_HEALTH/
##      NPC_RESERVE_MANA). If it can't even afford that, it stops here.
##   2. Equipment: works towards one item at a time, picked by
##      EnemyShopAI from the hero's own main stat/type. A recipe item
##      (Ironfang/Spellfang/Shadowfang) is a commitment - it's remembered
##      in the hero's "build_target" field, its components are bought one
##      by one, and nothing else is bought until it's done.
##   3. Spare potions: potions are capped (NPC_MAX_*_POTIONS). A hero that couldn't buy any
##      item this trip still buys at least one potion; a hero that isn't
##      committed to a recipe may spend up to NPC_SPARE_POTION_GOLD_SHARE
##      of what's left on more, so it keeps saving for its item instead of
##      pouring all its gold into potions every time.
## Equipment is never lost - fleeing or surviving a fight keeps it all.
func npc_shop(hero_id: String) -> void:
	_buy_npc_potions_up_to(hero_id, "health", NPC_RESERVE_HEALTH)
	_buy_npc_potions_up_to(hero_id, "mana", NPC_RESERVE_MANA)
	if PlayerManager.get_npc_potion_count(hero_id, "health") < NPC_RESERVE_HEALTH \
			or PlayerManager.get_npc_potion_count(hero_id, "mana") < NPC_RESERVE_MANA:
		return

	var hero_static: Dictionary = GameManager.get_hero_by_id(hero_id)
	var bought_item: bool = false
	var cooldown_left: int = int(PlayerManager.get_npc_field(hero_id, "item_cooldown", "0"))
	if cooldown_left > 0:
		PlayerManager.set_npc_field(hero_id, "item_cooldown", str(cooldown_left - 1))
	if cooldown_left <= 0 and not hero_static.is_empty():
		for _step in range(NPC_MAX_PURCHASES_PER_TRIP):
			var next_id: String = _next_npc_purchase(hero_id, hero_static)
			if next_id == "":
				break
			var cost: int = int(GameManager.get_item(next_id).get("cost", 0))
			if PlayerManager.get_npc_gold(hero_id) < cost:
				break
			_buy_npc_item(hero_id, next_id)
			bought_item = true
			PlayerManager.set_npc_field(hero_id, "item_cooldown", str(NPC_ITEM_COOLDOWN_TRIPS))

	var committed: bool = PlayerManager.get_npc_field(hero_id, "build_target", "") != ""
	if not bought_item:
		_buy_one_npc_potion(hero_id)
	if not committed:
		var budget: int = int(PlayerManager.get_npc_gold(hero_id) * NPC_SPARE_POTION_GOLD_SHARE)
		var spent: int = _buy_one_npc_potion(hero_id, budget)
		while spent > 0:
			budget -= spent
			spent = _buy_one_npc_potion(hero_id, budget)


## The next thing on the hero's shopping list: a component or the item
## itself for its committed recipe, else a fresh pick ("" if none).
func _next_npc_purchase(hero_id: String, hero_static: Dictionary) -> String:
	var owned: Dictionary = PlayerManager.get_npc_items(hero_id)
	var target: String = PlayerManager.get_npc_field(hero_id, "build_target", "")
	if target != "" and owned.get(target, 0) > 0:
		target = ""
		PlayerManager.set_npc_field(hero_id, "build_target", "")

	if target == "":
		var recipes_open: bool = PlayerManager.get_npc_level(hero_id) >= NPC_RECIPE_MIN_LEVEL
		target = EnemyShopAI.pick_target(hero_static, owned, NPC_MAX_ITEMS if recipes_open else NPC_MAX_ITEMS_BEFORE_RECIPES, recipes_open)
		if target == "":
			return ""
		if not GameManager.get_item(target).get("requires", []).is_empty():
			PlayerManager.set_npc_field(hero_id, "build_target", target)

	for required_id in GameManager.get_item(target).get("requires", []):
		if owned.get(required_id, 0) <= 0:
			return required_id
	return target


## Pays for `item_id` and adds it; a recipe item also consumes its
## components and ends the hero's commitment to it.
func _buy_npc_item(hero_id: String, item_id: String) -> void:
	var item: Dictionary = GameManager.get_item(item_id)
	PlayerManager.add_npc_gold(hero_id, -int(item.get("cost", 0)))
	for required_id in item.get("requires", []):
		PlayerManager.remove_npc_item(hero_id, required_id)
	PlayerManager.add_npc_item(hero_id, item_id)
	if PlayerManager.get_npc_field(hero_id, "build_target", "") == item_id:
		PlayerManager.set_npc_field(hero_id, "build_target", "")


func _buy_npc_potions_up_to(hero_id: String, potion_id: String, target_count: int) -> void:
	var cost: int = int(GameManager.get_item(potion_id).get("cost", 0))
	if cost <= 0:
		return
	var count: int = PlayerManager.get_npc_potion_count(hero_id, potion_id)
	target_count = mini(target_count, NPC_MAX_HEALTH_POTIONS if potion_id == "health" else NPC_MAX_MANA_POTIONS)
	while count < target_count and PlayerManager.get_npc_gold(hero_id) >= cost:
		PlayerManager.add_npc_gold(hero_id, -cost)
		count += 1
		PlayerManager.set_npc_potion_count(hero_id, potion_id, count)


## Buys one potion of whichever kind the hero is proportionally lower
## on (health on a tie) if it can afford it and `budget` allows (-1 = no
## budget limit). Returns the gold spent (0 if it bought nothing).
func _buy_one_npc_potion(hero_id: String, budget: int = -1) -> int:
	var health_count: int = PlayerManager.get_npc_potion_count(hero_id, "health")
	var mana_count: int = PlayerManager.get_npc_potion_count(hero_id, "mana")
	var health_open: bool = health_count < NPC_MAX_HEALTH_POTIONS
	var mana_open: bool = mana_count < NPC_MAX_MANA_POTIONS
	if not health_open and not mana_open:
		return 0
	var health_ratio: float = float(health_count) / float(NPC_RESERVE_HEALTH)
	var mana_ratio: float = float(mana_count) / float(NPC_RESERVE_MANA)
	var potion_id: String = "health" if (health_open and (not mana_open or health_ratio <= mana_ratio)) else "mana"
	var cost: int = int(GameManager.get_item(potion_id).get("cost", 0))
	if cost <= 0 or PlayerManager.get_npc_gold(hero_id) < cost or (budget >= 0 and budget < cost):
		return 0
	PlayerManager.add_npc_gold(hero_id, -cost)
	PlayerManager.set_npc_potion_count(hero_id, potion_id, PlayerManager.get_npc_potion_count(hero_id, potion_id) + 1)
	return cost


# ------------------------------------------------------------------
# Combat simulation
# ------------------------------------------------------------------
# A lightweight, positionless stand-in for a real Battle scene fight -
# no grid/columns, though it does now have both reinforcements (see
# _spawn_npc_reinforcements()) and hero-vs-hero fights (zone-mate
# fights via _try_npc_zone_mate_fight(), invasion duels via
# _try_npc_invasion_duel()). Known simplifications, called out because
# they make simulated combat meaningfully different from a real fight:
#   - Barbed Lunge always targets the lowest-HP enemy (no "nearest along a
#     column" concept) but still applies its real stun duration.
#   - Abyssal Spasm hits EVERY living enemy regardless of level's radius
#     field, since there are no columns to restrict it to.
#   - _apply_armor_reduction() below is verified to exactly match
#     battle.gd's own formula (as of Step 4) - if that formula ever
#     changes there, this copy needs updating too, since it isn't
#     shared code.
# ------------------------------------------------------------------

# Loss/stalemate cap - if the fight hasn't resolved by this many turns,
# it's treated as a loss (HP resets next attempt, no stage progress,
# but XP/gold/potions already spent this attempt are kept).
const MAX_SIMULATED_TURNS: int = 30

# A tick stands for one of the player's Battle-scene visits: the rival keeps
# going stage after stage (up to GameManager.MAX_ZONE_STAGE) until it fails,
# flees or clears the zone, like the player does in one visit.

# Rival-vs-rival duels (zone-mates and invasions) only start once the hero has
# reached this level, and not more often than every NPC_DUEL_COOLDOWN_TICKS
# ticks - otherwise rivals kill each other long before the player meets them.
const NPC_DUEL_MIN_LEVEL: int = 6
const NPC_DUEL_COOLDOWN_TICKS: int = 10
# Chance that a rival starting a duel challenges the player's hero instead.
const NPC_PLAYER_CHALLENGE_CHANCE: float = 0.25

# The sim has no positions, so without this every creep would hit the
# hero from turn 1. In a real battle creeps spawn at the far end (melee
# column 7, ranged column 8, the hero at column 1) and have to walk up:
# melee must reach the hero's column, ranged only within 3 columns. The
# hero also closes in, so the gap is covered roughly twice as fast - these
# are the turns before a freshly spawned creep (including every
# reinforcement wave) can first act.
const CREEP_ARRIVAL_DELAY_TURNS_MELEE: int = 3
const CREEP_ARRIVAL_DELAY_TURNS_RANGE: int = 2

# Reinforcements - mirrors battle.gd's own REINFORCEMENT_INTERVAL/
# REINFORCEMENT_REPEAT_INTERVAL (kept in sync by hand, same as every
# other simulated number in this file that isn't shared code - see
# _run_stage_fight()/_spawn_npc_reinforcements()): the first wave is
# due after this many turns, every wave after that after another
# REINFORCEMENT_REPEAT_INTERVAL on top, for as long as the fight goes
# on unresolved.
# Hero-vs-hero duels (allow_flee == false) use battle.gd's slower
# HERO_FIGHT_REINFORCEMENT_* schedule instead.
const HERO_FIGHT_REINFORCEMENT_INTERVAL: int = 15
const HERO_FIGHT_REINFORCEMENT_REPEAT_INTERVAL: int = 10

# Drink a Health Potion once HP falls to (or below) this fraction of
# max. Should stay ABOVE FLEE_HP_THRESHOLD so a hero gets a real chance
# to heal through a fight before it ever gives up on it - previously
# this was 0.2 against a 0.35 flee threshold, so the flee check in
# _run_stage_fight (below LOW_HP_POTION_THRESHOLD's own check in the
# turn loop) always fired first and the potion branch never actually
# triggered during a stage fight. That silently wasted every rival
# hero's 3 banked Health Potions and cut its stage clears - and the
# XP/gold/levels that come with them - far short of what it should
# have earned.
const LOW_HP_POTION_THRESHOLD: float = 0.35

# Flee a stage fight (creeps only - never a hero-vs-hero fight, see
# _try_npc_zone_mate_fight/_try_npc_invasion_duel) once HP falls to (or
# below) this fraction of max - but only once the hero is also out of
# Health Potions (see the explicit potion-count check alongside this
# threshold in _run_stage_fight), so it exhausts its own healing before
# giving up. Kept low and below LOW_HP_POTION_THRESHOLD so a hero only
# disengages once it's both nearly dead and out of options, not the
# moment it dips below a comfortable cushion.
const FLEE_HP_THRESHOLD: float = 0.15

# How much HP/mana a hero recovers when starting a brand new stage-1
# simulation attempt (see simulate_npc_stage_attempt) - a partial
# recovery on top of whatever HP/mana it ended its last attempt with,
# not a full heal. Continuing to a later stage within the SAME attempt
# does not apply this - see simulate_npc_stage_attempt's stage <= 1
# check, mirroring battle.gd's own _advance_to_next_stage() comment
# that stages within one encounter carry HP/mana over as-is.
const NEW_SIM_HP_RESTORE_PCT: float = 0.30
const NEW_SIM_MANA_RESTORE_PCT: float = 0.40

# Every ACTIVE skill across Veyrik, Erynd, Morvael, Kaelen Varr, Nhal,
# The Primordial Hunger, Frost Daughter, Skarn, The Rootmother,
# Cinder, and Raze, the only eleven heroes with any simulated
# skill logic today - anything else a hero knows just never gets cast
# here. This is the full candidate pool
# _pick_ready_skill() checks for cooldown/worth-casting/mana before
# handing survivors to EnemySkillAI to score and pick from - no longer
# a priority order (see EnemySkillAI.HERO_TIE_BREAK for each hero's own
# tie-break fallback order, only consulted when two skills' scores are
# too close to call outright).
# Blood of the Wild (Erynd's passive), Mark of the Mist and The Mist
# Remembers (both Morvael's), Pull of the Abyss (Kaelen Varr's), Frostborn (Frost
# Daughter's), and Kindled Resolve (Cinder's) aren't in this list - none
# of them are ever "cast" or scored: Blood of the Wild and The Mist Remembers turn
# themselves on/off automatically off the hero's own HP%, same as the
# player's own copies - see _update_npc_blood_of_the_wild_state()/_maybe_
# auto_activate_npc_the_mist_remembers() - Mark of the Mist/Pull of the Abyss only
# ever build off the hero's own plain Attacks - see _apply_npc_mark_of_the_
# mist_stack()/_maybe_consume_npc_pull_of_the_abyss_stack() - Frostborn
# just regenerates mana passively; there's nowhere in this sim's own
# mana bookkeeping for it to hook into yet (see _get_npc_combat_stats()/
# _npc_estimate_damage() for where a future hook would go), so for now
# a simulated Frost Daughter simply doesn't regenerate mana beyond
# whatever NEW_SIM_MANA_RESTORE_PCT already grants at the start of a
# fresh attempt - same "no benefit invented that doesn't already exist"
# rule this whole file follows elsewhere - and Kindled Resolve stacks
# itself automatically off incoming retaliation damage, mirroring
# battle.gd's own apply_damage()/_deal_fixed_damage_to_enemy() hook -
# see this file's own _apply_npc_kindled_resolve_stack(), called from
# _run_stage_fight()'s own retaliation loop.
# Undertow (Kaelen Varr's own other skill) isn't here for a
# different reason: it's purely a positioning tool (mark now, teleport
# onto the target next turn, no damage) with nothing else to it, and
# this sim has no positions at all - every attack already reaches
# "the lowest HP enemy" with no travel cost to begin with, so a
# guaranteed teleport would have literally nothing to accomplish here.
# It's simulated in the real fight (battle.gd's own _enemy_hero_turn())
# since that one has real columns for it to matter on. Skarn's Frostbound
# Rupture is a similar story: its whole "wall off columns" mechanic has
# nothing to act on here (nothing in this sim moves at all - creeps are
# a pure HP pool the hero attacks each turn, never a flee/positioning
# decision of their own), so its sim copy is just a flat hit to the
# primary target, same as every other single-target damage skill's own
# copy (see this file's "frostbound_rupture" case in _cast_skill() below) -
# EnemySkillAI's own _skarn_frostbound_rupture_modifier() already accounts for
# this by falling back to a generic "more living enemies, more a
# control effect is worth" proxy rather than any real column math here.
# Glacier Breaker's own knockback/collision is approximated the same way -
# no real destination to walk out, so its sim copy never adds the 50%
# collision bonus at all (see _skarn_glacier_breaker_modifier()'s own
# sim-side proxy for how the AI still accounts for the POSSIBILITY of
# one without the actual cast ever guaranteeing it). The Rootmother's
# Rootveil mirrors Depthsveil's own sim copy exactly (see this
# file's "rootveil" cases below and in _npc_skill_worth_casting()/
# the retaliation-loop guard) - invisibility skips enemy retaliation for
# the turn, and the Attack that breaks it roots whichever enemy it hits
# instead of adding bonus damage. Mother's Grasp is a self-centered AoE with
# nothing to center it on here, so - like Return to the Void/Maddening Roar - it
# falls back to rooting and DoTing every living enemy at once rather
# than just whichever ones would really be within radius.
# The Sunken One (Kaelen Varr's ultimate) IS in this list, unlike Undertow
#  - its whole "everyone the ship's path crosses" concept has no
# columns to work out a path along here, so it falls back to the same
# "no columns, hit everyone" simplification Abyssal Spasm's own sim copy
# already uses (see this file's "abyssal_spasm" case in _cast_skill()
# below). The Hollow Cold and Return to the Void (both Nhal's) use that
# exact same "no columns, hit everyone" fallback for their own AoE, so
# both ARE in this list, same reasoning as The Sunken One's. Maddening Roar
# and The Hunger Calls (both The Primordial Hunger's) use it too - Maddening
# Roar's splash lands on every other living enemy, and The Hunger Calls
# redirects every OTHER living enemy's own retaliation onto its frozen
# target instead of the hero (see _cast_skill()'s own "maddening_roar"/
# "the_hunger_calls" cases and _run_stage_fight()'s own retaliation loop).
# Cinder's own Sweep (self-centered) and Chainfire (a
# targeted "hits everything between caster and target" line) both use
# the exact same "no columns, hit everyone" fallback The Sunken One's own sim
# copy already established - there's no meaningful difference between
# "centered on the caster" and "a line toward a target" once there are
# no columns to tell them apart on. Cinderbomb, his ultimate, is a second
# self-tracked persistent-AoE state (mirroring Frost Daughter's own
# The Frost Tempest sim copy) that also just hits every living enemy each
# tick it's active, for the same reason. Raze's own Double Trouble
# (directional in a real fight - see battle.gd's own _enemy_skill_in_
# range()'s "double_trouble" case) and Blast Hopper (a self-directed
# hop with an AoE landing) both fall back to that same "no columns, hit
# everyone" simplification here, for the same reasoning as Sweep's/
# Chainfire's own. Kiss the Wastes, her ultimate, is a
# channel - like The Primordial Hunger's own The Test of Time, it consumes the
# WHOLE turn for as long as it's active (see this file's own
# "kiss_the_wastes" branch in _run_stage_fight()'s own action-decision
# chain), just firing an automatic shot each of those turns instead of
# doing nothing.
const KNOWN_ACTIVE_SKILL_IDS: Array[String] = [
	"abyssal_spasm", "barbed_lunge", "leeching_hunger", "depthsveil",
	"thornbind", "elderwild_companion", "wildbond", "beast_of_the_elderwild",
	"whisper_of_the_veil", "veil_of_the_forgotten", "drowned_surge", "the_sunken_one",
	"mark_of_stillness", "the_hollow_cold", "touch_of_the_first_cold", "return_to_the_void",
	"frostbound_fangs", "maddening_roar", "the_test_of_time", "the_hunger_calls",
	"rimecleaver", "winters_grip", "the_frost_tempest",
	"frostbound_rupture", "charge", "bestial_rage", "glacier_breaker",
	"rootveil", "sanguine_bloom", "woven_flesh", "mother's_grasp",
	"sweep", "chainfire", "cinderbomb",
	"double_trouble", "blast_hopper", "three_cheers", "kiss_the_wastes",
	"imperial_guard", "shackles", "luring_gaze",
	"hunting_instinct", "paralytic_venom", "deathlight_lure",
	"fallen_grace", "hope_of_the_fallen", "ambush_strike",
	"moonfall_lance", "eternal_eclipse",
]

# Dreadlure, the thirteenth hero with simulated skill logic. Guardian
# Instinct's whole "close distance, charge damage if it lands on an enemy"
# concept has no columns to close distance ACROSS here (see this file's
# own header comment) - same "no real destination to walk out" honesty
# Glacier Breaker's own sim copy already follows for its knockback - so it
# falls back to a flat charge_damage_pct hit on whichever enemy the hero
# would attack anyway, same "no columns, always hit the lowest-HP enemy"
# simplification Frostbound Rupture'/Whisper of the Veil's own sim copies use. Paralytic
# Venom is a self-centered AoE with nothing to center it on here, so -
# like Return to the Void/Mother's Grasp/Luring Gaze above - it stuns and damages
# every living enemy at once. Deathlight Lure marks whichever enemy the
# hero would attack anyway (a new "deathlight_lure_bonus_pct" per-enemy
# field, read by _apply_damage_to_enemy() to boost every hit THAT enemy
# takes from the hero's own attacks/skills, mirroring battle.gd's own
# "is_hero_action" gate - every call site of _apply_damage_to_enemy() IS
# already the hero's own action, so no extra gate is needed here), sharing
# armor_reduction_turns_left as its own turns-left counter the same way
# Three Cheers's own shred does. Might of the Deep, her passive, is never
# in this list at all - see KNOWN_ACTIVE_SKILL_IDS's own comment above for
# Kindled Resolve's identical reasoning; its progression only ever reaches
# Hunting Instinct/Paralytic Venom/Deathlight Lure/a plain Attack through
# _build_npc_ai_context()'s own "might_*" fields, and its own bonus damage
# only ever lands through the hero's own basic-attack branch in
# _run_stage_fight() (mirroring Pull of the Abyss's own stack there) - its
# knockback has nothing to act on here either, same reasoning Glacier
# Breaker's own collision bonus is dropped for.
# Solara's Fallen Grace is a self-centered AoE with nothing to center it on
# here, so - like Return to the Void/Mother's Grasp/Luring Gaze above - it hits
# every living enemy at once. Hope of the Fallen has no columns to travel
# across here, so (same "no columns" honesty EnemySkillAI's own _solara_
# hope_of_the_fallen_expected_damage() already follows) its sim copy deals only
# its own flat base_damage - never the distance-scaled total - to
# whichever enemy the hero would attack anyway, stunning it the same way
# Drowned Surge's own sim copy does. Withering Pursuit is NOT in this list at all - its
# entire "close distance/reposition" concept has nothing to act on in a
# positionless sim, the exact same reasoning Undertow is excluded
# for (see KNOWN_ACTIVE_SKILL_IDS's own comment above) - a Withering Pursuit that
# always "succeeds" here would have literally nothing to accomplish.
# Ambush Strike mirrors Depthsveil's own sim copy exactly (see this
# file's "depthsveil" cases below and in _npc_skill_worth_casting()/
# the retaliation-loop guard) - invisibility skips enemy retaliation for
# the turn, and its own bonus_damage_pct folds into the hero's next
# Attack as a PERCENTAGE of the roll (mirroring Might of the Deep's own
# post-roll percentage), ending the moment that Attack lands.
# Lunara's Moonfall Lance is single-target with its own flat damage, same
# shape as Mark of Stillness's/Drowned Surge's own sim copies - stunning whichever
# enemy the hero would attack anyway. Eternal Eclipse fires one beam on the
# cast, then ETERNAL_ECLIPSE_BEAMS_PER_TURN beams per turn (the casting turn
# included), each independently picking ONE random living
# enemy from `living` with NO cap on how many beams the same one can
# take (see _run_stage_fight()'s own "Eternal Eclipse" block for where the
# actual firing happens, mirroring the Imperial Guard attack
# block's own shape rather than a simple per-turn tick, since a beam can
# kill its target mid-loop and change who's left to pick from for the
# NEXT beam that same turn).

# The Last Empress, the twelfth hero with simulated skill logic. Imperial Guard
# has nothing to spawn actual decoy UNITS onto here (no positions/columns
# to place them in - see this file's own header comment), so it's
# simulated as a pure extra periodic damage source instead, same "no
# columns, hit the lowest-HP enemy" simplification the Elderwild Companion's own
# sim copy already uses (see state["bear"]/_run_stage_fight()'s own bear
# block) - see this file's own "imperial_guard" state in _new_npc_combat_
# state()/_tick_npc_imperial_guard(). Shackles roots (state-lessly - see
# this match's own "shackles" case, which just writes root_turns_left the
# same way Mother's Grasp's own sim copy does) whichever enemy the hero would
# attack anyway. Luring Gaze, her ultimate, has no columns to
# center an AoE stun on either, so - like Return to the Void/Maddening Roar/
# Mother's Grasp above - it falls back to stunning and shredding the armor of
# every living enemy at once, reusing the same armor_reduction/armor_
# reduction_turns_left fields (and their own already-existing _tick_npc_
# armor_reduction_effects() tick) Three Cheers's own sim copy already
# established. Empress's Will, her passive, is never in this list at all - see
# KNOWN_ACTIVE_SKILL_IDS's own comment above for Kindled Resolve's
# identical reasoning; its bonuses only ever reach Imperial Guard/Luring
# Gaze/a plain Attack through _build_npc_ai_context()'s own
# "empress_will_*" fields.

# How many full turns a target can go without being hit by the hero's
# Attack before its un-activated Mark of the Mist stacks are lost (see
# _tick_npc_mark_of_the_mist_effects()) - mirrors battle.gd's own
# MARK_OF_THE_MIST_STACK_DECAY_TURNS.
const MARK_OF_THE_MIST_STACK_DECAY_TURNS := 3

# How many Eternal Eclipse beams fire per simulated turn while it's active -
# mirrors battle.gd's own ETERNAL_ECLIPSE_BEAMS_PER_TURN constant exactly (only
# the total beam count/damage/radius scale with level, see
# GameManager's own "eternal_eclipse" skill data).
const ETERNAL_ECLIPSE_BEAMS_PER_TURN := 2


## Runs one simulated attempt for `hero_id` against whichever zone/
## stage they're currently tracked at (PlayerManager.
## get_npc_current_zone/get_npc_current_stage), applies any XP/gold
## gained, persists the hero's ending HP/mana, and advances or resets
## their stage progress based on the result. Returns {"result":
## "win"/"loss"/"stalemate"/"flee", "xp_gained": float, "gold_gained":
## int} for the caller (e.g. Step 6's kill/progress messaging) to
## react to.
## Stage 1 is treated as the start of a brand new simulation attempt -
## HP/mana partially recover from wherever the hero ended its last
## attempt (NEW_SIM_HP_RESTORE_PCT/NEW_SIM_MANA_RESTORE_PCT), same as a
## real player starting a fresh Battle-scene visit. Any later stage
## (2, 3, ...) is treated as continuing that same attempt - no
## restore, HP/mana just carry over as-is, mirroring battle.gd's own
## _advance_to_next_stage().
## This does not know about zone-mate hero fights or becoming "freed"
## to invade (Step 5) - clearing the final stage here just resets the
## hero back to stage 1 for its next run.
func simulate_npc_stage_attempt(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var zone_id: String = PlayerManager.get_npc_current_zone(hero_id)
	var stage: int = PlayerManager.get_npc_current_stage(hero_id)

	var combat_stats: Dictionary = _get_npc_combat_stats(hero_id, hero_static)
	var max_hp: float = float(combat_stats.get("hp", 1))
	var max_mana: float = float(combat_stats.get("mana", 0))

	var starting_hp: float
	var starting_mana: float
	if stage <= 1:
		starting_hp = minf(PlayerManager.get_npc_current_hp(hero_id) + max_hp * NEW_SIM_HP_RESTORE_PCT, max_hp)
		starting_mana = minf(PlayerManager.get_npc_current_mana(hero_id) + max_mana * NEW_SIM_MANA_RESTORE_PCT, max_mana)
	else:
		starting_hp = PlayerManager.get_npc_current_hp(hero_id)
		starting_mana = PlayerManager.get_npc_current_mana(hero_id)

	var enemies: Array = _build_simulated_stage_enemies(zone_id, stage, PlayerManager.get_npc_level(hero_id))
	var fight: Dictionary = _run_stage_fight(hero_id, hero_static, enemies, starting_hp, starting_mana, true, zone_id, stage)

	PlayerManager.set_npc_current_hp(hero_id, fight["ending_hp"])
	PlayerManager.set_npc_current_mana(hero_id, fight["ending_mana"])
	if fight["xp_gained"] > 0.0:
		award_npc_xp(hero_id, hero_static, fight["xp_gained"])
	if fight["gold_gained"] > 0:
		PlayerManager.add_npc_gold(hero_id, fight["gold_gained"])

	if fight["result"] == "win":
		# Clearing the final stage finishes this run - the next attempt
		# starts over at stage 1, same as the player re-entering a zone
		# (see PlayerManager.get_zone_start_stage()). Callers that follow
		# up with a hero fight read the stage BEFORE this attempt, so the
		# reset here doesn't hide that the final stage was just cleared.
		var next_stage: int = stage + 1 if stage < GameManager.MAX_ZONE_STAGE else 1
		PlayerManager.set_npc_current_stage(hero_id, next_stage)
	else:
		# Loss, stalemate, or a flee - reset to stage 1, mirroring the
		# player's own reset-on-failure rule. HP/mana were already
		# persisted just above, so the next fresh attempt's restore
		# picks up from wherever this one left off (a flee keeps far
		# more of that pool than dying to 0 HP does).
		PlayerManager.set_npc_current_stage(hero_id, 1)

	npc_shop(hero_id)

	return fight


## The full per-hero simulation step, called once per hero per player
## Battle-scene load (see battle.gd) - Step 4's actual "tick":
## initializes a never-before-seen hero, runs one stage attempt, and
## - if that attempt just fully cleared their home zone's final stage
## - follows up with a fight against a zone-mate, if one is still
## alive (exactly mirroring the player's own post-stage-3 hero fight,
## just from this hero's perspective). A hero with no living zone-mate
## left is marked freed, at which point every future tick is handed
## off to _tick_freed_npc_hero() (Step 5) instead of grinding home.
func tick_npc_hero(hero_id: String, hero_static: Dictionary) -> void:
	if not PlayerManager.npc_is_initialized(hero_id):
		PlayerManager.initialize_npc_hero(hero_static, GameManager.get_zone_id_for_hero(hero_id))

	if PlayerManager.is_npc_freed(hero_id):
		_tick_freed_npc_hero(hero_id, hero_static)
		return

	_tick_npc_duel_cooldown(hero_id)
	for _stage_attempt in range(GameManager.MAX_ZONE_STAGE):
		var stage_before: int = PlayerManager.get_npc_current_stage(hero_id)
		var fight: Dictionary = simulate_npc_stage_attempt(hero_id, hero_static)
		if fight["result"] != "win":
			break
		if stage_before >= GameManager.MAX_ZONE_STAGE:
			if _npc_duel_ready(hero_id) and not _try_npc_challenge_player(hero_id):
				_try_npc_zone_mate_fight(hero_id, hero_static)
			break


## Whether this hero may start a rival-vs-rival duel now (level gate plus
## cooldown, see NPC_DUEL_MIN_LEVEL/NPC_DUEL_COOLDOWN_TICKS). Returning true
## starts the cooldown, since the caller is about to duel.
func _npc_duel_ready(hero_id: String) -> bool:
	if PlayerManager.get_npc_level(hero_id) < NPC_DUEL_MIN_LEVEL:
		return false
	if int(PlayerManager.get_npc_field(hero_id, "duel_cooldown", "0")) > 0:
		return false
	PlayerManager.set_npc_field(hero_id, "duel_cooldown", str(NPC_DUEL_COOLDOWN_TICKS))
	return true


## A rival that is about to duel may pick the player's hero as its opponent
## instead: it then waits to confront them the next time they open a zone (see
## get_player_challenger()). Only one challenge is pending at a time.
func _try_npc_challenge_player(hero_id: String) -> bool:
	var recruited: Dictionary = PlayerManager.get_recruited_hero()
	if TutorialManager.is_active or recruited.is_empty() or recruited.get("current_hp", 0) <= 0:
		return false
	if get_player_challenger() != "" or randf() >= NPC_PLAYER_CHALLENGE_CHANCE:
		return false
	PlayerManager.set_npc_field(hero_id, "challenging_player", "1")
	return true


## The rival waiting to duel the player, or "" if none.
func get_player_challenger() -> String:
	var player_hero_id: String = PlayerManager.get_recruited_hero().get("id", "")
	for hero_id in get_all_npc_hero_ids(player_hero_id):
		if PlayerManager.get_npc_field(hero_id, "challenging_player", "0") == "1" and not PlayerManager.is_hero_defeated(hero_id):
			return hero_id
	return ""


func clear_player_challenge(hero_id: String) -> void:
	PlayerManager.set_npc_field(hero_id, "challenging_player", "0")


func _tick_npc_duel_cooldown(hero_id: String) -> void:
	var left: int = int(PlayerManager.get_npc_field(hero_id, "duel_cooldown", "0"))
	if left > 0:
		PlayerManager.set_npc_field(hero_id, "duel_cooldown", str(left - 1))


## After fully clearing their own home zone's final stage, fights a
## random undefeated zone-mate if one exists - the exact same
## one-sided "hero as a single tough enemy" model the player fights
## via GameManager.build_hero_fight_enemy_def(), just simulated. The
## player's own recruited hero is excluded from the candidate pool even
## if they share this zone (mirrors battle.gd's own _get_eligible_hero_
## fight_heroes() exclusion, and _pick_invasion_target()'s below) - the
## player controls that hero directly, so a background sim killing them
## off would surface as their own hero getting "slain" out from under
## them mid-playthrough. If no OTHER zone-mate is left alive, this hero
## is now free.
## Winning uses the XP bounty formula (get_hero_kill_bounty) rather
## than the enemy_def's own built-in XP field, since that field is
## sized for a flat creep-style reward, not a hero kill - gold still
## comes from the enemy_def as normal, since only the XP formula was
## asked to change for hero kills.
func _try_npc_zone_mate_fight(hero_id: String, hero_static: Dictionary) -> void:
	var home_zone_id: String = GameManager.get_zone_id_for_hero(hero_id)
	var player_hero_id: String = PlayerManager.get_recruited_hero().get("id", "")
	var zone_mates: Array = []
	for hero in GameManager.get_zone(home_zone_id).get("heroes", []):
		var mate_id: String = hero.get("id", "")
		if mate_id == hero_id or mate_id == player_hero_id or PlayerManager.is_hero_defeated(mate_id):
			continue
		zone_mates.append(hero)

	if zone_mates.is_empty():
		PlayerManager.set_npc_freed(hero_id)
		return

	var opponent_static: Dictionary = zone_mates[randi() % zone_mates.size()]
	var opponent_id: String = opponent_static.get("id", "")

	var enemy_def: Dictionary = GameManager.build_hero_fight_enemy_def(opponent_static)
	var enemies: Array = [{"static": enemy_def, "current_hp": float(enemy_def.get("hp", 1))}]

	# Hero-vs-hero fights always start both sides at full HP/mana with
	# whatever items they have - no partial-recovery carryover from the
	# creep grind, and no flee option (allow_flee = false): it's a
	# fight to the death, or a stalemate if 30 turns pass with neither
	# hero dead. This deliberately doesn't touch the hero's persisted
	# grind HP/mana (PlayerManager.get/set_npc_current_hp/mana) - those
	# pick back up exactly where the creep grind left them next time.
	var combat_stats: Dictionary = _get_npc_combat_stats(hero_id, hero_static)
	var max_hp: float = float(combat_stats.get("hp", 1))
	var max_mana: float = float(combat_stats.get("mana", 0))
	var fight: Dictionary = _run_stage_fight(hero_id, hero_static, enemies, max_hp, max_mana, false, home_zone_id, GameManager.MAX_ZONE_STAGE)

	if fight["gold_gained"] > 0:
		PlayerManager.add_npc_gold(hero_id, fight["gold_gained"])

	if fight["result"] == "win":
		PlayerManager.mark_hero_defeated(opponent_id, hero_id)
		award_npc_xp(hero_id, hero_static, get_hero_kill_bounty(opponent_id))

	# A loss/stalemate here has no other persisted penalty - current_
	# stage was already reset to 1 by simulate_npc_stage_attempt just
	# before this ran, so the hero re-clears all of its home zone's
	# stages again before getting another shot at this fight.
	npc_shop(hero_id)


# ------------------------------------------------------------------
# Freedom + invasion (Step 5): once a hero has cleared its own home
# zone and beaten (or outlived) every zone-mate, is_npc_freed() is
# true and tick_npc_hero() routes here instead. A freed hero commits
# to one random invasion target - any hero in the game except the
# player's own and itself - grinds that target's home zone the exact
# same way it ground its own, and duels the target on that zone's
# final stage. If the target dies to someone else first, the next
# tick notices and picks a fresh target before doing anything else.
# ------------------------------------------------------------------

## A freed hero's tick: makes sure there's a live invasion target
## (picking/committing to a new one if there isn't), then runs one
## stage attempt against that target's zone and - once its final
## stage is cleared - the actual duel against the target hero.
func _tick_freed_npc_hero(hero_id: String, hero_static: Dictionary) -> void:
	var target_id: String = PlayerManager.get_npc_invasion_target(hero_id)

	if target_id == "" or PlayerManager.is_hero_defeated(target_id):
		target_id = _pick_invasion_target(hero_id)
		if target_id == "":
			# Nobody left to invade (every other hero is already
			# dead) - nothing more this freed hero can do right now.
			return
		PlayerManager.set_npc_invasion_target(hero_id, target_id)
		PlayerManager.set_npc_current_zone(hero_id, GameManager.get_zone_id_for_hero(target_id))
		PlayerManager.set_npc_current_stage(hero_id, 1)

	_tick_npc_duel_cooldown(hero_id)
	for _stage_attempt in range(GameManager.MAX_ZONE_STAGE):
		var stage_before: int = PlayerManager.get_npc_current_stage(hero_id)
		var fight: Dictionary = simulate_npc_stage_attempt(hero_id, hero_static)
		if fight["result"] != "win":
			break
		if stage_before >= GameManager.MAX_ZONE_STAGE:
			if _npc_duel_ready(hero_id) and not _try_npc_challenge_player(hero_id):
				_try_npc_invasion_duel(hero_id, hero_static, target_id)
			break


## One random undefeated hero from anywhere in the game, excluding
## `hero_id` itself and the player's own recruited hero - "" if no
## such hero remains. Doesn't need to be in a different zone from any
## other freed hero; several rivals can invade (or even duel) the
## same target independently.
func _pick_invasion_target(hero_id: String) -> String:
	var player_hero_id: String = PlayerManager.get_recruited_hero().get("id", "")
	var candidates: Array = []

	for zone_id in GameManager.zones.keys():
		for hero in GameManager.zones[zone_id].get("heroes", []):
			var candidate_id: String = hero.get("id", "")
			if candidate_id == "" or candidate_id == hero_id or candidate_id == player_hero_id:
				continue
			if PlayerManager.is_hero_defeated(candidate_id):
				continue
			candidates.append(candidate_id)

	if candidates.is_empty():
		return ""
	return candidates[randi() % candidates.size()]


## The invasion duel itself, once `hero_id` has cleared `target_id`'s
## zone's final stage - the same one-sided "hero as a single tough
## enemy" fight as _try_npc_zone_mate_fight, just against a committed
## invasion target instead of a random zone-mate. Uses the shared
## hero-kill bounty formula on a win, same as every other hero kill.
func _try_npc_invasion_duel(hero_id: String, hero_static: Dictionary, target_id: String) -> void:
	if PlayerManager.is_hero_defeated(target_id):
		# The target died to someone else first while this hero was
		# still grinding toward the duel - clear it so next tick picks
		# a fresh target instead of fighting a hero that's already gone.
		PlayerManager.set_npc_invasion_target(hero_id, "")
		return

	var target_static: Dictionary = GameManager.get_hero_by_id(target_id)
	var enemy_def: Dictionary = GameManager.build_hero_fight_enemy_def(target_static)
	var enemies: Array = [{"static": enemy_def, "current_hp": float(enemy_def.get("hp", 1))}]

	# Same rules as _try_npc_zone_mate_fight: full HP/mana for both
	# sides, no flee, fight to the death or a 30-turn stalemate - and
	# this doesn't touch the hero's persisted grind HP/mana either.
	# Reinforcements (if the duel runs long enough to trigger any) pull
	# from the TARGET's own zone roster, same as the duel itself being
	# staged there.
	var combat_stats: Dictionary = _get_npc_combat_stats(hero_id, hero_static)
	var max_hp: float = float(combat_stats.get("hp", 1))
	var max_mana: float = float(combat_stats.get("mana", 0))
	var fight: Dictionary = _run_stage_fight(hero_id, hero_static, enemies, max_hp, max_mana, false, GameManager.get_zone_id_for_hero(target_id), GameManager.MAX_ZONE_STAGE)

	if fight["gold_gained"] > 0:
		PlayerManager.add_npc_gold(hero_id, fight["gold_gained"])

	if fight["result"] == "win":
		PlayerManager.mark_hero_defeated(target_id, hero_id)
		award_npc_xp(hero_id, hero_static, get_hero_kill_bounty(target_id))
		# The target is gone - clear it so the next tick commits to a
		# fresh one rather than re-fighting a hero that no longer exists.
		PlayerManager.set_npc_invasion_target(hero_id, "")

	# A loss/stalemate leaves the target unchanged, and current_stage
	# was already reset to 1 by simulate_npc_stage_attempt just before
	# this ran, so the hero re-clears the target's whole zone again
	# before retrying this same duel - identical to the home-zone-mate
	# fight's own retry behavior.
	npc_shop(hero_id)


## Every hero in the game except `exclude_hero_id` (the player's own
## recruited hero) - the full tick pool for battle.gd's per-Battle-
## load simulation pass.
func get_all_npc_hero_ids(exclude_hero_id: String) -> Array:
	var ids: Array = []
	for zone_id in GameManager.zones.keys():
		for hero in GameManager.zones[zone_id].get("heroes", []):
			var hero_id: String = hero.get("id", "")
			if hero_id != "" and hero_id != exclude_hero_id:
				ids.append(hero_id)
	return ids


# The rivals' own way out: a rival holding enough Echoes (the same number the
# player needs for the vortex - GameManager.get_echoes_required()) opens the
# final stage. It is a coin flip for now: win and the world ends with "A
# Fading Echo" (Endings.FADING_ECHO, played by the Map the next time the
# player is there); lose and every Echo the rival held is gone.
const RIVAL_FINAL_STAGE_WIN_CHANCE := 0.5


## Sends `hero_id` into the final stage if it holds enough Echoes. Returns
## true if that ended the game (so the pass over the other rivals can stop).
func _try_rival_final_stage(hero_id: String) -> bool:
	if PlayerManager.get_pending_ending() != "":
		return true
	if PlayerManager.get_npc_echoes(hero_id) < GameManager.get_echoes_required():
		return false

	var hero_name: String = GameManager.get_hero_by_id(hero_id).get("name", hero_id)
	if randf() < RIVAL_FINAL_STAGE_WIN_CHANCE:
		PlayerManager.set_pending_ending(Endings.FADING_ECHO)
		PlayerManager.queue_event(hero_name + " has opened the final stage.\nThe world will not be the same.")
		return true

	PlayerManager.set_npc_field(hero_id, "echoes", "0")
	PlayerManager.queue_event(hero_name + " has opened the final stage and failed.\nEvery Echo they held is lost.")
	return false


## Runs tick_npc_hero() for every hero in the game except the
## player's own and anyone already defeated. Call this once per
## player Battle-scene load (see battle.gd's _ready()) - "every
## player attempt" is the agreed trigger, not just full zone clears,
## so background progress can't be avoided by fleeing early.
## Runs tick_npc_hero() for every rival hero in the game (skipping any
## already-defeated one), then flushes PlayerManager's data cache
## exactly once. Every individual tick's field reads/writes hit that
## in-memory cache only - see PlayerManager's "Data cache" section -
## so a full pass over dozens of heroes costs one disk read (already
## paid for by the time this runs) and one disk write here, instead
## of dozens of each.
func tick_all_npc_heroes(player_hero_id: String) -> void:
	for hero_id in get_all_npc_hero_ids(player_hero_id):
		if PlayerManager.is_hero_defeated(hero_id):
			continue
		# A rival that has gathered enough Echoes goes for the final stage
		# before anything else; if it wins, the game is over.
		if _try_rival_final_stage(hero_id):
			break
		tick_npc_hero(hero_id, GameManager.get_hero_by_id(hero_id))
		# Fights in this tick may have handed it the Echoes it needed.
		if _try_rival_final_stage(hero_id):
			break
	PlayerManager.flush_player_data()


# How much of the player's level-based creep scaling (see
# GameManager.scale_creep_for_level) rivals meet in the background
# simulation: 1.0 = the same, 0 = none.
const NPC_CREEP_SCALING_SHARE: float = 0.3333


## Builds this stage's enemy list the same way battle.gd's
## _load_enemies()/_build_stage_enemy_def() do for the real game:
## cycling through the zone's own melee/ranged templates per
## GameManager.get_stage_enemy_counts(), with this stage's hp/damage/
## gold bonuses baked into a duplicated copy of each template (the
## zone's template dictionaries themselves are never mutated).
func _build_simulated_stage_enemies(zone_id: String, stage: int, creep_level: int = 1) -> Array:
	var zone_data: Dictionary = GameManager.get_zone(zone_id)
	var enemy_defs: Array = zone_data.get("enemies", [])

	var melee_templates: Array = []
	var range_templates: Array = []
	for enemy_def in enemy_defs:
		if enemy_def.get("type", "") == "range":
			range_templates.append(enemy_def)
		else:
			melee_templates.append(enemy_def)

	var counts: Dictionary = GameManager.get_stage_enemy_counts(stage)
	var enemies: Array = []
	enemies.append_array(_build_stage_enemy_batch(melee_templates, int(counts.get("melee", 0)), stage, 0, creep_level))
	enemies.append_array(_build_stage_enemy_batch(range_templates, int(counts.get("range", 0)), stage, 0, creep_level))
	return enemies


func _build_stage_enemy_batch(templates: Array, count: int, stage: int, spawn_turn: int = 0, creep_level: int = 1) -> Array:
	var result: Array = []
	if templates.is_empty():
		return result
	for i in range(count):
		var template: Dictionary = templates[i % templates.size()]
		var staged: Dictionary = GameManager.scale_creep_for_level(_apply_stage_bonus(template, stage), creep_level, NPC_CREEP_SCALING_SHARE)
		result.append({
			"static": staged,
			"current_hp": float(staged.get("hp", 1)),
			# Mirrors the field battle.gd's own _spawn_enemy() seeds every
			# enemy with.
			"current_main_stat_value": float(staged.get("main_stat_value", 0)),
			# First turn this creep can act - see CREEP_ARRIVAL_DELAY_TURNS.
			"arrive_turn": spawn_turn + (CREEP_ARRIVAL_DELAY_TURNS_RANGE if staged.get("type", "") == "range" else CREEP_ARRIVAL_DELAY_TURNS_MELEE),
		})
	return result


## Appends a reinforcement wave straight into `enemies` in place -
## called from _run_stage_fight() once every REINFORCEMENT_INTERVAL/
## REINFORCEMENT_REPEAT_INTERVAL turns, mirroring battle.gd's own
## _spawn_reinforcements(). `allow_flee` doubles as "is this a normal
## creep stage fight" (see _run_stage_fight()'s own doc on what that
## flag distinguishes): a stage fight gets the smaller
## GameManager.REINFORCEMENT_ENEMY_COUNTS top-up for `stage`, while a
## hero-vs-hero duel (allow_flee == false) always gets the FULL stage 3
## GameManager.STAGE_ENEMY_COUNTS composition instead, regardless of
## `stage` - a boss fight already means business, so its own
## reinforcements hit as hard as an entire fresh stage 3 wave rather
## than a token trickle, exactly matching battle.gd's own hero-fight
## exception in _spawn_reinforcements(). Built via
## _build_stage_enemy_batch(), the same helper _build_simulated_stage_
## enemies() uses for a fight's opening wave, so reinforcements come in
## scaled to whichever stage they're actually sized at.
func _spawn_npc_reinforcements(enemies: Array, zone_id: String, stage: int, allow_flee: bool, spawn_turn: int, creep_level: int = 1) -> void:
	var zone_data: Dictionary = GameManager.get_zone(zone_id)
	var enemy_defs: Array = zone_data.get("enemies", [])

	var melee_templates: Array = []
	var range_templates: Array = []
	for enemy_def in enemy_defs:
		if enemy_def.get("type", "") == "range":
			range_templates.append(enemy_def)
		else:
			melee_templates.append(enemy_def)

	var reinforcement_stage: int = stage if allow_flee else GameManager.HERO_FIGHT_REINFORCEMENT_STAGE
	var counts: Dictionary = (
		GameManager.get_reinforcement_enemy_counts(reinforcement_stage) if allow_flee
		else GameManager.get_stage_enemy_counts(reinforcement_stage)
	)

	enemies.append_array(_build_stage_enemy_batch(melee_templates, int(counts.get("melee", 0)), reinforcement_stage, spawn_turn, creep_level))
	enemies.append_array(_build_stage_enemy_batch(range_templates, int(counts.get("range", 0)), reinforcement_stage, spawn_turn, creep_level))


func _apply_stage_bonus(base_def: Dictionary, stage: int) -> Dictionary:
	if stage <= 1:
		return base_def

	var staged: Dictionary = base_def.duplicate()
	var stat_bonus: Dictionary = GameManager.get_stage_stat_bonus(stage)
	staged["hp"] = float(base_def.get("hp", 0)) + float(stat_bonus.get("hp", 0))
	staged["damage"] = float(base_def.get("damage", 0)) + float(stat_bonus.get("damage", 0))

	var gold_bonus: int = GameManager.get_stage_cumulative_gold_bonus(stage)
	if gold_bonus != 0:
		var gold_parts: PackedStringArray = str(base_def.get("gold", "0-0")).split("-")
		var gold_min: float = float(gold_parts[0]) if gold_parts.size() > 0 else 0.0
		var gold_max: float = float(gold_parts[1]) if gold_parts.size() > 1 else gold_min
		staged["gold"] = "%d-%d" % [int(gold_min + gold_bonus), int(gold_max + gold_bonus)]

	return staged


## The hero's own effective combat stats (hp/mana/armor/damage),
## derived from their current strength/agility/intelligence exactly
## like the player's own hero - see GameManager.compute_derived_stats -
## plus whatever equipment the hero owns (see npc_shop()), added the same
## way PlayerManager.get_recruited_hero() folds in the player's items.
func _get_npc_combat_stats(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var derived: Dictionary = GameManager.compute_derived_stats(
		hero_static,
		PlayerManager.get_npc_stat(hero_id, "strength") + PlayerManager.get_npc_item_bonus(hero_id, "strength"),
		PlayerManager.get_npc_stat(hero_id, "agility") + PlayerManager.get_npc_item_bonus(hero_id, "agility"),
		PlayerManager.get_npc_stat(hero_id, "intelligence") + PlayerManager.get_npc_item_bonus(hero_id, "intelligence")
	)
	return _add_npc_item_extras(hero_id, derived)


## Adds the item bonuses that don't flow through strength/agility/
## intelligence (max HP/mana, armor, flat damage) onto `derived` stats.
func _add_npc_item_extras(hero_id: String, derived: Dictionary) -> Dictionary:
	var result: Dictionary = derived.duplicate()
	result["hp"] = float(derived.get("hp", 0)) + PlayerManager.get_npc_item_bonus(hero_id, "max_hp")
	result["mana"] = float(derived.get("mana", 0)) + PlayerManager.get_npc_item_bonus(hero_id, "max_mana")
	result["armor"] = float(derived.get("armor", 0)) + PlayerManager.get_npc_item_bonus(hero_id, "armor")
	result["damage"] = PlayerManager._add_flat_bonus_to_range(str(derived.get("damage", "0-0")), PlayerManager.get_npc_item_bonus(hero_id, "damage"))
	return result


## A copy of a rival's zone definition with the strength/agility/
## intelligence it has gained from levelling, and the equipment it has
## bought, folded into its stats - for a real battle against the player,
## which builds the boss from the definition's stats. Uses the same
## numbers the background simulation fights with (_get_npc_combat_stats).
## A hero that hasn't been simulated yet keeps its base stats.
func apply_npc_progress(hero_static: Dictionary) -> Dictionary:
	var hero_id: String = hero_static.get("id", "")
	if not PlayerManager.npc_is_initialized(hero_id):
		return hero_static

	var strength: float = PlayerManager.get_npc_stat(hero_id, "strength") + PlayerManager.get_npc_item_bonus(hero_id, "strength")
	var agility: float = PlayerManager.get_npc_stat(hero_id, "agility") + PlayerManager.get_npc_item_bonus(hero_id, "agility")
	var intelligence: float = PlayerManager.get_npc_stat(hero_id, "intelligence") + PlayerManager.get_npc_item_bonus(hero_id, "intelligence")
	var derived: Dictionary = _get_npc_combat_stats(hero_id, hero_static)

	var stats: Dictionary = hero_static.get("stats", {}).duplicate()
	stats["strength"] = strength
	stats["agility"] = agility
	stats["intelligence"] = intelligence
	stats["hp"] = derived["hp"]
	stats["mana"] = derived["mana"]
	stats["armor"] = derived["armor"]
	stats["damage"] = derived["damage"]

	var progressed: Dictionary = hero_static.duplicate()
	progressed["stats"] = stats
	return progressed


## Runs the actual turn loop for one stage attempt against `enemies`
## (as built by _build_simulated_stage_enemies). Mutates `enemies` in
## place (current_hp, stun_turns_left) but doesn't touch stage
## progress itself - see simulate_npc_stage_attempt() for that.
## `starting_hp`/`starting_mana` are whatever the hero has going into
## this fight (see call sites for how that's worked out) rather than
## always a full heal, and the fight's ending HP/mana come back out in
## the result so the caller can persist them. `allow_flee` gates
## FLEE_HP_THRESHOLD - only ever true for stage fights against creeps;
## hero-vs-hero fights (_try_npc_zone_mate_fight/
## _try_npc_invasion_duel) pass false, since those have no flee option.
## `zone_id`/`stage` are only used for reinforcements (see
## _spawn_npc_reinforcements()) - `zone_id` says whose enemy roster to
## pull from, `stage` says how strong a creep-fight's own top-up should
## be (ignored in favor of a flat MAX_ZONE_STAGE for a hero-vs-hero
## fight, which always throws the full stage 3 composition instead -
## see _spawn_npc_reinforcements()'s own doc).
func _run_stage_fight(hero_id: String, hero_static: Dictionary, enemies: Array, starting_hp: float, starting_mana: float, allow_flee: bool, zone_id: String, stage: int) -> Dictionary:
	var combat_stats: Dictionary = _get_npc_combat_stats(hero_id, hero_static)
	var max_hp: float = float(combat_stats.get("hp", 1))
	var max_mana: float = float(combat_stats.get("mana", 0))
	var base_armor: float = float(combat_stats.get("armor", 0))
	var damage_range: String = str(combat_stats.get("damage", "0-0"))
	var mask_lifesteal_pct: float = GameManager.MORBID_MASK_LIFESTEAL_PCT if PlayerManager.get_npc_items(hero_id).get("morbid_mask", 0) > 0 else 0.0

	var current_hp: float = clampf(starting_hp, 0.0, max_hp)
	var current_mana: float = clampf(starting_mana, 0.0, max_mana)
	var cooldowns: Dictionary = {}
	var xp_gained: float = 0.0
	var gold_gained: int = 0
	var counted_dead: Dictionary = {}
	var result: String = "stalemate"

	# Every buff/debuff-carrying skill's running state, fresh for this
	# one attempt only - see _new_npc_combat_state(). Nothing here
	# persists between attempts, mirroring how the player's own copies
	# of this state (in battle.gd) reset every time the Battle scene is
	# left and re-entered.
	var state: Dictionary = _new_npc_combat_state()
	# Lunara's Moonbound Might: computed once here, where hero_id/hero_static
	# are in scope, rather than threaded through every one of _npc_roll_
	# damage()'s own many call sites - see that function's own docstring.
	state["moonbound_might_bonus_pct"] = float(_get_npc_moonbound_might_level_data(hero_id, hero_static).get("bonus_damage_pct", 0.0))

	# Reinforcements - mirrors battle.gd's own _turn_count/
	# _next_reinforcement_turn pair: the first wave is due after
	# REINFORCEMENT_INTERVAL turns, every wave after that after another
	# REINFORCEMENT_REPEAT_INTERVAL on top, for as long as this attempt
	# keeps going. turn_index is 0-based, so "+1" turns it into the same
	# 1-based turn count battle.gd's own _turn_count tracks.
	var next_reinforcement_turn: int = GameManager.get_reinforcement_interval(stage) if allow_flee else HERO_FIGHT_REINFORCEMENT_INTERVAL

	# Zone hazard (see TERRAIN_DESIGN.md). The sim has no columns, so each bloom
	# simply exposes a hero away from home with the zone's sim_exposure_chance;
	# the exposed hero is poisoned for the next turn only. Same rules as
	# battle.gd: creeps are never affected, a hero is immune at home, and
	# poison only ever makes attacks / enemy-targeting skills miss.
	var hazard: Dictionary = GameManager.get_zone_hazard(zone_id)
	var hazard_applies: bool = not hazard.is_empty() and GameManager.get_zone_id_for_hero(hero_id) != zone_id
	var hazard_interval: int = int(hazard.get("interval", 4))
	var poison_miss_chance: float = float(hazard.get("miss_chance", 0.0))
	var poison_exposed: bool = false
	var poisoned: bool = false
	# Which affliction this zone's hazard causes ("poison" by default) and how
	# many of the hero's turns it lasts (GameManager.HAZARD_EFFECT_RULES).
	var hazard_effect: String = str(hazard.get("effect", "poison"))
	var afflict_turns: int = int(GameManager.get_hazard_rule(zone_id, "turns")) if not hazard.is_empty() else 1
	var afflict_left: int = 0
	# Blind zones (the Scorchlands' sandstorm): the sim has no columns to lose
	# sight across, so on each effect turn the invading hero simply has a
	# chance to lose its whole turn.
	var skip_chance: float = float(hazard.get("sim_skip_chance", 0.0))
	var skip_turn: bool = false

	var turns_taken: int = 0
	for turn_index in range(MAX_SIMULATED_TURNS):
		turns_taken = turn_index + 1
		# An exposure lasts the zone's affliction length (2 turns for disarm).
		if poison_exposed:
			afflict_left = afflict_turns
		poison_exposed = false
		var afflicted: bool = afflict_left > 0
		afflict_left = maxi(0, afflict_left - 1)
		poisoned = afflicted and hazard_effect == "poison"
		var disarmed: bool = afflicted and hazard_effect == "disarm"
		# Frost bite: half damage. (The sim has no columns, so the root of
		# the first turn has nothing to stop.)
		var frostbitten: bool = afflicted and hazard_effect == "frostbite"
		# Corrosion: armor becomes the zone's `armor` for the enemies' hits.
		var corroded: bool = afflicted and hazard_effect == "corrosion"
		skip_turn = hazard_applies and (turn_index + 1) % hazard_interval == 0 and randf() < skip_chance
		if hazard_applies and (turn_index + 1) % hazard_interval == 0 and randf() < float(hazard.get("sim_exposure_chance", 0.0)):
			poison_exposed = true
		if turn_index + 1 >= next_reinforcement_turn:
			_spawn_npc_reinforcements(enemies, zone_id, stage, allow_flee, turn_index, PlayerManager.get_npc_level(hero_id))
			next_reinforcement_turn += GameManager.get_reinforcement_repeat(stage) if allow_flee else HERO_FIGHT_REINFORCEMENT_REPEAT_INTERVAL

		for skill_id in cooldowns.keys():
			cooldowns[skill_id] = maxi(0, cooldowns[skill_id] - 1)

		_tick_npc_leeching_hunger(state["leeching_hunger"])
		_tick_npc_depthsveil(state["depthsveil"])
		_tick_npc_ambush_strike(state["ambush_strike"])
		_tick_npc_wildbond(state["wildbond"])
		_tick_npc_beast_of_the_elderwild(state["beast_of_the_elderwild"])
		_tick_npc_veil_of_the_forgotten(state["veil_of_the_forgotten"])
		_tick_npc_the_mist_remembers(state["the_mist_remembers"], cooldowns)
		_tick_npc_bestial_rage(state["bestial_rage"])
		_tick_npc_rootveil(state["rootveil"])
		_tick_npc_thornbind_effects(enemies)
		_tick_npc_mark_of_the_mist_effects(enemies, turn_index)
		_tick_npc_mark_of_stillness_effects(enemies)
		_tick_npc_the_hollow_cold_effects(enemies)
		_tick_npc_return_to_the_void_effects(enemies)
		_tick_npc_winters_grip_effects(enemies)
		_tick_npc_frost_tempest(state["the_frost_tempest"], enemies)
		_tick_npc_mothers_grasp_effects(enemies)
		_tick_npc_cinderbomb(state["cinderbomb"], enemies)
		_tick_npc_imperial_guard(state["imperial_guard"])
		_tick_npc_armor_reduction_effects(enemies)
		_tick_npc_kiss_burn_effects(enemies)
		var kills: Dictionary = _collect_npc_kills(enemies, counted_dead)
		xp_gained += kills["xp"]
		gold_gained += kills["gold"]

		var effective_max_hp: float = _npc_effective_max_hp(max_hp, state)
		current_hp = _tick_npc_the_test_of_time(state["the_test_of_time"], current_hp, effective_max_hp)
		current_hp = _tick_npc_woven_flesh(state["woven_flesh"], current_hp, effective_max_hp)
		# Unlike every other DoT ticked above, Sanguine Bloom's own healing
		# half goes to the CASTER (this hero), not the enemy it damages -
		# see _tick_npc_sanguine_bloom_effects()'s own docstring - so it needs
		# current_hp/effective_max_hp the same way The Test of Time's/Living
		# Armor's own ticks just above do.
		current_hp = _tick_npc_sanguine_bloom_effects(enemies, current_hp, effective_max_hp)
		# Cinder's Kindled Resolve: healing (per stack) is its own tick
		# here, same "current_hp in, current_hp out" shape as The Test of
		# Time's/Woven Flesh's own ticks just above; the armor half
		# is read live from _npc_kindled_resolve_bonus_armor() wherever
		# effective_armor is computed instead (see this function's own
		# retaliation-loop call site below).
		current_hp = _tick_npc_kindled_resolve(state["kindled_resolve"], hero_id, hero_static, current_hp, effective_max_hp)
		_update_npc_blood_of_the_wild_state(hero_id, hero_static, state["blood_of_the_wild"], current_hp, effective_max_hp)

		var living: Array = _living_enemies(enemies)
		if living.is_empty():
			result = "win"
			break

		if allow_flee and current_hp <= effective_max_hp * FLEE_HP_THRESHOLD and PlayerManager.get_npc_potion_count(hero_id, "health") <= 0:
			result = "flee"
			break

		# --- Hero's turn: potion, skill, or basic attack - in that
		# priority, one action per turn, same as the player. ---
		var acted_with: String = ""
		var hp_before_action: Array = []
		if frostbitten:
			for enemy in enemies:
				hp_before_action.append(float(enemy.get("current_hp", 0)))
		if state["kiss_the_wastes"]["active"]:
			# Raze's ultimate channel: consumes this ENTIRE turn on an
			# automatic shot instead of the normal potion/skill/attack
			# decision below - no move, no attack, no other skill, no
			# item, mirroring battle.gd's own _enemy_hero_turn()/
			# _end_turn() lockout (both the rival's and the player's own
			# copies).
			_fire_npc_kiss_the_wastes_shot(state["kiss_the_wastes"]["level_data"], living)
			state["kiss_the_wastes"]["turns_remaining"] -= 1
			if state["kiss_the_wastes"]["turns_remaining"] <= 0:
				state["kiss_the_wastes"]["active"] = false
				state["kiss_the_wastes"]["level_data"] = {}
		elif state["the_test_of_time"]["active"]:
			# Held in The Test of Time - can't move, attack, cast another skill, or
			# drink a potion, matching battle.gd's own copy (both the
			# player's and a duel boss's) which locks every action the
			# same way for the duration; its immunity/heal-per-turn
			# already run via _tick_npc_the_test_of_time() and the
			# retaliation guard below regardless of what this turn does.
			pass
		elif skip_turn:
			# Lost in the sandstorm: no potion, skill, attack or movement.
			pass
		elif current_hp <= effective_max_hp * LOW_HP_POTION_THRESHOLD and PlayerManager.get_npc_potion_count(hero_id, "health") > 0:
			PlayerManager.set_npc_potion_count(hero_id, "health", PlayerManager.get_npc_potion_count(hero_id, "health") - 1)
			current_hp = minf(effective_max_hp, current_hp + float(GameManager.get_item("health").get("value", 0)))
		else:
			var ai_context: Dictionary = _build_npc_ai_context(hero_id, hero_static, current_hp, effective_max_hp, current_mana, max_mana, damage_range, state, living)
			var ready_skill_id: String = _pick_ready_skill(hero_id, hero_static, cooldowns, current_mana, state, ai_context)
			if ready_skill_id == EnemySkillAI.WHISPER_OF_THE_VEIL_SELF_ID:
				# Self-heal: changes this loop's own current_hp, which
				# _cast_skill() has no access to - so handled right here.
				current_hp = _cast_npc_whisper_of_the_veil_self(hero_id, hero_static, cooldowns, current_hp, effective_max_hp)
				current_mana -= _npc_skill_mana_cost(hero_id, hero_static, "whisper_of_the_veil")
				acted_with = "whisper_of_the_veil"
			elif ready_skill_id != "":
				if poisoned and GameManager.POISON_MISSABLE_SKILLS.has(ready_skill_id) and randf() < poison_miss_chance:
					# Missed: the cooldown and mana are spent, the effect is not.
					var missed_skill: Dictionary = _find_skill(hero_static, ready_skill_id)
					var missed_level: int = PlayerManager.get_npc_skill_level(hero_id, ready_skill_id)
					cooldowns[ready_skill_id] = int(GameManager.get_skill_level_data(missed_skill, missed_level).get("cooldown", 0))
				else:
					_cast_skill(hero_id, hero_static, ready_skill_id, cooldowns, damage_range, living, state)
				current_mana -= _npc_skill_mana_cost(hero_id, hero_static, ready_skill_id)
				acted_with = ready_skill_id
			elif _has_unaffordable_ready_skill(hero_id, hero_static, cooldowns, current_mana, state) and PlayerManager.get_npc_potion_count(hero_id, "mana") > 0:
				PlayerManager.set_npc_potion_count(hero_id, "mana", PlayerManager.get_npc_potion_count(hero_id, "mana") - 1)
				current_mana = minf(max_mana, current_mana + float(GameManager.get_item("mana").get("value", 0)))
			elif disarmed:
				# Disarmed: no skill was usable, and a plain attack isn't allowed.
				pass
			else:
				var target: Dictionary = _lowest_hp_enemy(living)
				var shadow_bonus: float = state["depthsveil"]["bonus_damage"] if state["depthsveil"]["active"] else 0.0
				# Same idea for Rootveil, just with a root on the
				# target instead of bonus damage - captured now, before the
				# attack (and possibly _end_npc_rootveil()) below can
				# change what state["rootveil"]["active"] reads.
				var attacking_from_rootveil: bool = state["rootveil"]["active"]
				var pull_of_the_abyss_level_data: Dictionary = _maybe_consume_npc_pull_of_the_abyss_stack(hero_id, hero_static, state)
				var pull_of_the_abyss_bonus: float = float(pull_of_the_abyss_level_data.get("bonus_damage", 0.0))
				# Might of the Deep counts this Attack toward its own
				# threshold too, same idea as Pull of the Abyss's stack just
				# above - once reached, this hit's own damage is boosted
				# by a PERCENTAGE of itself (folded in after the roll,
				# unlike Pull of the Abyss's flat pre-roll bonus). No knockback
				# to apply here - see KNOWN_ACTIVE_SKILL_IDS's own comment
				# above.
				var might_level_data: Dictionary = _maybe_consume_npc_might_of_the_deep_stack(hero_id, hero_static, state)
				# Solara's own Ambush Strike pays off the same way, just
				# as a PERCENTAGE of the roll (folded in below, before
				# Might's own - order doesn't matter mathematically since
				# both are only ever learned by different heroes, never
				# both active at once).
				var ambush_active: bool = state["ambush_strike"]["active"]
				var ambush_bonus_pct: float = state["ambush_strike"]["bonus_damage_pct"] if ambush_active else 0.0
				var dmg: float = _npc_roll_damage(damage_range, state, shadow_bonus + pull_of_the_abyss_bonus)
				if ambush_active:
					dmg += dmg * ambush_bonus_pct
				if not might_level_data.is_empty():
					dmg += dmg * float(might_level_data.get("bonus_damage_pct", 0.0))
				# Poisoned: the swing can miss - no damage and no on-hit
				# effects, but any stealth/stack buff above is still spent.
				var attack_missed: bool = poisoned and randf() < poison_miss_chance
				var mitigated: float = 0.0
				if not attack_missed:
					mitigated = _apply_damage_to_enemy(target, dmg)
					current_hp = minf(effective_max_hp, current_hp + _apply_npc_leeching_hunger_steal(state["leeching_hunger"], mitigated))
					_apply_npc_mark_of_the_mist_stack(hero_id, hero_static, target, turn_index)
					if not pull_of_the_abyss_level_data.is_empty():
						_apply_npc_pull_of_the_abyss_cleave(target, dmg, pull_of_the_abyss_level_data, living)
					var lunar_ricochet_level_data: Dictionary = _get_npc_lunar_ricochet_level_data(hero_id, hero_static)
					if not lunar_ricochet_level_data.is_empty():
						_apply_npc_lunar_ricochet_bounces(target, dmg, lunar_ricochet_level_data, living)
					_apply_npc_frostbound_fangs_attack(state["frostbound_fangs"])
					current_hp = minf(effective_max_hp, current_hp + _npc_wildbond_lifesteal(state["wildbond"], mitigated) + mitigated * mask_lifesteal_pct)
				acted_with = "attack"

				if ambush_active:
					# Reveals itself the instant the empowered Attack
					# actually lands, whether or not it kills the target -
					# same "one guaranteed hit, then it's spent" rule
					# battle.gd's own copy follows.
					_end_npc_ambush_strike(state["ambush_strike"])

				if attacking_from_rootveil:
					if target.get("current_hp", 0) > 0:
						target["root_turns_left"] = int(state["rootveil"]["root_turns"])
					_end_npc_rootveil(state["rootveil"])

		# Frost bite: give back half of whatever this action took off each
		# enemy, so the hit lands for half (rounded up).
		for i in hp_before_action.size():
			var lost: float = hp_before_action[i] - float(enemies[i].get("current_hp", 0))
			if lost > 0.0:
				enemies[i]["current_hp"] = hp_before_action[i] - ceilf(lost * 0.5)

		# Depthsveil/Rootveil only break from attacking or casting
		# ANOTHER skill, never from a cast/recast of themselves and never
		# from drinking a potion - exactly mirroring battle.gd's own
		# _on_skill_pressed()/_apply_hero_attack(). Rootveil's own
		# break (a successful stealth Attack) already happened above, right
		# where its root gets applied, but ending it again here is harmless
		# (_end_npc_rootveil() is a no-op once it's already inactive)
		# and still correctly covers the "broke by casting another skill"
		# case this shared check exists for.
		if state["depthsveil"]["active"] and acted_with != "" and acted_with != "depthsveil":
			_end_npc_depthsveil(state["depthsveil"])
		if state["rootveil"]["active"] and acted_with != "" and acted_with != "rootveil":
			_end_npc_rootveil(state["rootveil"])
		# Hope of the Fallen is deliberately exempt - mirrors battle.gd's own
		# equivalent guard (see that file's own _cast_enemy_skill()
		# comment for why firing Hope of the Fallen from stealth never breaks
		# Ambush Strike there either).
		if state["ambush_strike"]["active"] and acted_with != "" and acted_with != "ambush_strike" and acted_with != "hope_of_the_fallen":
			_end_npc_ambush_strike(state["ambush_strike"])

		kills = _collect_npc_kills(enemies, counted_dead)
		xp_gained += kills["xp"]
		gold_gained += kills["gold"]

		living = _living_enemies(enemies)
		if living.is_empty():
			result = "win"
			break

		# --- The Elderwild Companion (if summoned) acts automatically, same as
		# for the player - see battle.gd's _bear_turn(). Simplified vs.
		# the real fight: with no columns/positions here the bear
		# always swings at the lowest-HP living enemy, and - since
		# nothing in this abstract sim ever targets the bear
		# specifically - it never takes damage or dies from it; only
		# losing the real fight (a loss/stalemate) can end its tenure,
		# same as any other equipment-free NPC advantage in this sim. ---
		if not state["bear"].is_empty():
			var bear_target: Dictionary = _lowest_hp_enemy(living)
			var bear_dealt: float = _apply_damage_to_enemy(bear_target, _npc_roll_bear_damage(state["bear"]))
			# Wildbond heals the hero from the companion's hits too.
			current_hp = minf(effective_max_hp, current_hp + _npc_wildbond_lifesteal(state["wildbond"], bear_dealt))

			kills = _collect_npc_kills(enemies, counted_dead)
			xp_gained += kills["xp"]
			gold_gained += kills["gold"]

			living = _living_enemies(enemies)
			if living.is_empty():
				result = "win"
				break

		# --- The Last Empress's Imperial Guard (if active and past its own
		# casting turn - see _tick_npc_imperial_guard()'s own "duration_
		# pending_start" skip) also acts automatically, same shape as the
		# Elderwild Companion's own block just above: with no columns/positions
		# here, the whole guard squad always swings together at the
		# lowest-HP living enemy, for one freshly-rolled hero-damage hit
		# each (_npc_roll_damage()) scaled by the level's own damage_pct
		# (plus Empress's Will's own bonus - see _activate_npc_imperial_guard()). ---
		if state["imperial_guard"]["active"] and not state["imperial_guard"]["duration_pending_start"] and state["imperial_guard"]["guard_count"] > 0:
			var guard_target: Dictionary = _lowest_hp_enemy(living)
			var guard_damage: float = _npc_roll_damage(damage_range, state) * state["imperial_guard"]["damage_pct"] * float(state["imperial_guard"]["guard_count"])
			_apply_damage_to_enemy(guard_target, guard_damage)

			kills = _collect_npc_kills(enemies, counted_dead)
			xp_gained += kills["xp"]
			gold_gained += kills["gold"]

			living = _living_enemies(enemies)
			if living.is_empty():
				result = "win"
				break

		# --- Lunara's Eternal Eclipse (if active - its casting turn included,
		# right after the cast's own first beam, same as battle.gd's own
		# copy) also fires automatically: up to ETERNAL_ECLIPSE_BEAMS_PER_TURN beams
		# this turn, each independently picking ONE random living enemy
		# from `living`, with NO cap on how many beams the same one can
		# take - mirroring battle.gd's own _tick_eternal_eclipse()/_tick_enemy_
		# eternal_eclipse() exactly (see KNOWN_ACTIVE_SKILL_IDS's own comment
		# above for why this lives inline here rather than in a simple
		# per-turn tick function: a beam can kill its target mid-loop,
		# changing who's left to pick from for the NEXT beam this same
		# turn, the same reasoning the Imperial Guard block just above
		# already follows). A beam with nothing left to hit still counts
		# against the total, same as the real fight's own copy. ---
		if state["eternal_eclipse"]["active"]:
			var eternal_eclipse_damage_per_beam: float = float(state["eternal_eclipse"]["damage_per_beam"])
			for i in range(ETERNAL_ECLIPSE_BEAMS_PER_TURN):
				if int(state["eternal_eclipse"]["beams_remaining"]) <= 0:
					break
				state["eternal_eclipse"]["beams_remaining"] -= 1

				if living.is_empty():
					continue

				var eternal_eclipse_target: Dictionary = living[randi() % living.size()]
				_apply_damage_to_enemy(eternal_eclipse_target, eternal_eclipse_damage_per_beam)

				kills = _collect_npc_kills(enemies, counted_dead)
				xp_gained += kills["xp"]
				gold_gained += kills["gold"]

				living = _living_enemies(enemies)

			if int(state["eternal_eclipse"]["beams_remaining"]) <= 0:
				_end_npc_eternal_eclipse(state["eternal_eclipse"])

			if living.is_empty():
				result = "win"
				break

		# --- Enemies retaliate, skipping anyone Barbed Lunge just stunned,
		# while Depthsveil or Rootveil is hiding the hero entirely
		# (mirrors battle.gd's _is_hero_hidden() check in _enemy_turn()),
		# or while
		# The Test of Time makes the hero fully immune (mirrors battle.gd's
		# own _deal_fixed_damage_to_enemy() check - skipping this whole
		# block is equivalent, since nothing else in this sim can damage
		# the hero). While The Hunger Calls is active, every OTHER living
		# enemy piles onto its frozen target instead of the hero, for
		# bonus_damage_pct extra damage - see KNOWN_ACTIVE_SKILL_IDS's
		# own "no columns, redirect everyone" comment. curse_target/
		# curse_active are captured once here, before the loop, mirroring
		# battle.gd's own _enemy_turn(): the target's own stun_turns_left
		# (what curse_active is actually derived from) ticks down
		# partway through this same loop once its turn comes up, so
		# every enemy this pass needs to see the same answer regardless
		# of iteration order. ---
		if not state["depthsveil"]["active"] and not state["the_test_of_time"]["active"] and not state["rootveil"]["active"] and not state["ambush_strike"]["active"]:
			# Cinder's Kindled Resolve bonus is added on top of the base
			# armor here, at the single call site, rather than inside
			# _npc_effective_armor() itself (which has no hero_id/hero_
			# static to look its own level data up with) - see
			# _npc_kindled_resolve_bonus_armor()'s own docstring.
			var effective_armor: float = _npc_effective_armor(base_armor, state) + _npc_kindled_resolve_bonus_armor(hero_id, hero_static, state)
			if corroded:
				effective_armor = minf(effective_armor, float(hazard.get("armor", -3.0)))
			var curse_target: Dictionary = state["the_hunger_calls"].get("target_ref", {})
			var curse_active: bool = not curse_target.is_empty() and int(curse_target.get("stun_turns_left", 0)) > 0
			var curse_multiplier: float = 1.0 + float(state["the_hunger_calls"].get("bonus_damage_pct", 0.0))

			for enemy in living:
				# Creeps still walking up to the hero do nothing yet (see
				# CREEP_ARRIVAL_DELAY_TURNS).
				if turn_index < int(enemy.get("arrive_turn", 0)):
					continue
				var stun_left: int = enemy.get("stun_turns_left", 0)
				if stun_left > 0:
					enemy["stun_turns_left"] = stun_left - 1
					continue

				var enemy_damage: float = float(enemy["static"].get("damage", 0))

				if curse_active and not is_same(enemy, curse_target):
					_apply_damage_to_enemy(curse_target, enemy_damage * curse_multiplier)
					continue

				var reduced: float = _apply_armor_reduction(enemy_damage, effective_armor)
				reduced *= (1.0 - float(state["blood_of_the_wild"].get("damage_reduction_pct", 0.0)))
				current_hp = _apply_reduced_damage_to_npc(hero_id, hero_static, state, cooldowns, current_hp, effective_max_hp, reduced, living)
				# Kindled Resolve stacks off this hit landing - added only
				# after `effective_armor` above already read the stack
				# count for this whole retaliation pass, so the stack this
				# hit just earned reduces a FUTURE turn's armor, not this
				# one, mirroring battle.gd's own apply_damage(). A no-op
				# for every hero but Cinder (see _apply_npc_kindled_resolve_
				# stack()'s own "not learned" check).
				_apply_npc_kindled_resolve_stack(state["kindled_resolve"], hero_id, hero_static)
				if current_hp <= 0:
					break

		if current_hp <= 0:
			result = "loss"
			break

	# Credit every creep that died but hasn't been counted yet - DoT ticks
	# and other effects after the last in-loop collection would otherwise
	# be lost when the attempt ends in a flee, loss or stalemate.
	# counted_dead keeps this from double-counting anything.
	var final_kills: Dictionary = _collect_npc_kills(enemies, counted_dead)
	xp_gained += final_kills["xp"]
	gold_gained += final_kills["gold"]

	return {
		"result": result,
		"xp_gained": xp_gained,
		"turns": turns_taken,
		"gold_gained": gold_gained,
		"ending_hp": maxf(current_hp, 0.0),
		"ending_mana": current_mana,
	}


## Fresh per-attempt state for every buff/debuff-carrying skill -
## mirrors the shape (and defaults) of battle.gd's own
## _leeching_hunger_*/_depthsveil_*/_wildbond_*/_beast_of_the_elderwild_*/
## _veil_of_the_forgotten_*/_the_mist_remembers_*/_bear instance variables, just
## bundled into one Dictionary here since this state only needs to live
## for the duration of one _run_stage_fight() call rather than the
## whole scene's lifetime.
func _new_npc_combat_state() -> Dictionary:
	return {
		"leeching_hunger": {
			"active": false, "attacks_remaining": 0, "lifesteal_pct": 0.0, "turns_remaining": 0,
			"duration_pending_start": false,
		},
		"depthsveil": {"active": false, "bonus_damage": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"wildbond": {"active": false, "lifesteal_pct": 0.0, "bonus_armor": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"beast_of_the_elderwild": {"active": false, "bonus_hp": 0.0, "bonus_damage": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"veil_of_the_forgotten": {"active": false, "hp": 0.0, "aoe_damage": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"the_mist_remembers": {"active": false, "heal_conversion_pct": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"bear": {},
		"blood_of_the_wild": {"active": false, "damage_reduction_pct": 0.0},
		"pull_of_the_abyss_attack_count": 0,
		"frostbound_fangs": {"active": false, "bonus_damage": 0.0, "bonus_range": 0, "attacks_remaining": 0, "turns_remaining": 0, "duration_pending_start": false},
		"the_test_of_time": {"active": false, "heal_per_turn": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"the_hunger_calls": {"target_ref": {}, "bonus_damage_pct": 0.0},
		"the_frost_tempest": {"active": false, "damage_per_turn": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"bestial_rage": {"active": false, "bonus_damage": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"rootveil": {"active": false, "root_turns": 0, "turns_remaining": 0, "duration_pending_start": false},
		"woven_flesh": {"active": false, "bonus_armor": 0.0, "bonus_hp_regen": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"cinderbomb": {"active": false, "damage_per_turn": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"kindled_resolve": {"stack_turns": []},
		"kiss_the_wastes": {"active": false, "turns_remaining": 0, "level_data": {}},
		"imperial_guard": {"active": false, "guard_count": 0, "damage_pct": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"might_of_the_deep_attack_count": 0,
		"ambush_strike": {"active": false, "bonus_damage_pct": 0.0, "turns_remaining": 0, "duration_pending_start": false},
		"eternal_eclipse": {"active": false, "damage_per_beam": 0.0, "beams_remaining": 0},
		"moonbound_might_bonus_pct": 0.0,
	}


func _cast_skill(hero_id: String, hero_static: Dictionary, skill_id: String, cooldowns: Dictionary, damage_range: String, living: Array, state: Dictionary) -> void:
	var skill: Dictionary = _find_skill(hero_static, skill_id)
	var level: int = PlayerManager.get_npc_skill_level(hero_id, skill_id)
	var level_data: Dictionary = GameManager.get_skill_level_data(skill, level)
	cooldowns[skill_id] = int(level_data.get("cooldown", 0))

	match skill_id:
		"abyssal_spasm":
			var multiplier: float = float(level_data.get("damage_multiplier", 0.75))
			var dmg: float = _npc_roll_damage(damage_range, state) * multiplier
			for enemy in living:
				_apply_damage_to_enemy(enemy, dmg)
		"barbed_lunge":
			var target: Dictionary = _lowest_hp_enemy(living)
			_apply_damage_to_enemy(target, _npc_roll_damage(damage_range, state))
			if target["current_hp"] > 0:
				target["stun_turns_left"] = int(level_data.get("stun_turns", 1))
		"leeching_hunger":
			_activate_npc_leeching_hunger(state["leeching_hunger"], level_data)
		"depthsveil":
			_activate_npc_depthsveil(state["depthsveil"], level_data, damage_range)
		"thornbind":
			# No separate "pick a target" step here (there's no player
			# to click one) - roots/silences/DoTs whichever enemy the
			# hero would otherwise have attacked this turn.
			_apply_npc_root(_lowest_hp_enemy(living), level_data)
		"elderwild_companion":
			var range_parts: PackedStringArray = damage_range.split("-")
			var range_min: float = float(range_parts[0])
			var range_max: float = float(range_parts[1]) if range_parts.size() > 1 else range_min
			state["bear"] = {
				"damage_min": float(level_data.get("damage_pct", 0.0)) * range_min,
				"damage_max": float(level_data.get("damage_pct", 0.0)) * range_max,
			}
		"wildbond":
			_activate_npc_wildbond(state["wildbond"], level_data)
		"beast_of_the_elderwild":
			_activate_npc_beast_of_the_elderwild(state["beast_of_the_elderwild"], level_data, damage_range)
		"whisper_of_the_veil":
			_apply_damage_to_enemy(_lowest_hp_enemy(living), float(level_data.get("damage", 0)))
		"veil_of_the_forgotten":
			_activate_npc_veil_of_the_forgotten(state["veil_of_the_forgotten"], level_data)
		"drowned_surge":
			var target: Dictionary = _lowest_hp_enemy(living)
			var damage: float = float(level_data.get("damage", 0))
			_apply_damage_to_enemy(target, damage)
			if target["current_hp"] > 0:
				target["stun_turns_left"] = int(level_data.get("stun_turns", 1))
			# Level 4's small splash radius has no columns to be
			# "around the target" in this positionless sim, so it
			# falls back to the same "no columns, hit everyone else"
			# simplification Abyssal Spasm/Veil of the Forgotten's own explosion
			# already use here (see this match's "abyssal_spasm" case
			# above and _end_npc_veil_of_the_forgotten()).
			if int(level_data.get("radius", 0)) > 0:
				for enemy in living:
					if is_same(enemy, target):
						continue
					_apply_damage_to_enemy(enemy, damage)
		"the_sunken_one":
			# The real ship travels a straight line from the hero to
			# one marked target, damaging everyone caught in between -
			# no columns here to work that path out along, so (see
			# KNOWN_ACTIVE_SKILL_IDS's own comment above) it falls back
			# to hitting every living enemy, same as Abyssal Spasm.
			var the_sunken_one_damage: float = float(level_data.get("damage", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, the_sunken_one_damage)
		"mark_of_stillness":
			var mark_of_stillness_target: Dictionary = _lowest_hp_enemy(living)
			mark_of_stillness_target["mark_of_stillness_dot_damage"] = float(level_data.get("damage", 0))
			mark_of_stillness_target["mark_of_stillness_dot_turns_left"] = int(level_data.get("duration", 0))
		"the_hollow_cold":
			# No columns to center an AoE on a specific position here -
			# same "no columns, hit everyone" fallback Abyssal Spasm's/
			# Drowned Surge's/The Sunken One's own sim copies already use (see
			# KNOWN_ACTIVE_SKILL_IDS's own comment above), so the DoT
			# lands on every living enemy instead of just whichever one
			# would've been at its center.
			var vortex_damage: float = float(level_data.get("damage", 0))
			var vortex_duration: int = int(level_data.get("duration", 0))
			for enemy in living:
				enemy["the_hollow_cold_dot_damage"] = vortex_damage
				enemy["the_hollow_cold_dot_turns_left"] = vortex_duration
		"touch_of_the_first_cold":
			var touch_of_the_first_cold_target: Dictionary = _lowest_hp_enemy(living)
			var touch_of_the_first_cold_damage: float = _npc_roll_damage(damage_range, state) + float(level_data.get("bonus_damage", 0))
			_apply_damage_to_enemy(touch_of_the_first_cold_target, touch_of_the_first_cold_damage)
		"return_to_the_void":
			# Same "no columns, hit everyone" fallback as The Sunken One/Ice
			# Vortex above - every living enemy is within its own AoE
			# radius here, so there's no separate "pick the best
			# target/position" step the way the real fight's own
			# _cast_enemy_return_to_the_void() (which only ever has the player to
			# hit anyway) or the player's own multi-enemy _resolve_ice_
			# blast_cast() need one. Only the stun singles out one
			# target, the same "primary target only" rule Drowned Surge's own
			# sim copy uses for its own stun.
			var blast_damage: float = float(level_data.get("damage", 0))
			var blast_dot_damage: float = float(level_data.get("dot_damage", 0))
			var blast_dot_duration: int = int(level_data.get("dot_duration", 0))
			var blast_execute_pct: float = float(level_data.get("execute_pct", 0.0))
			var blast_primary: Dictionary = _lowest_hp_enemy(living)
			for enemy in living:
				_apply_damage_to_enemy(enemy, blast_damage)
				if enemy["current_hp"] > 0:
					enemy["return_to_the_void_dot_damage"] = blast_dot_damage
					enemy["return_to_the_void_dot_turns_left"] = blast_dot_duration
					enemy["return_to_the_void_execute_pct"] = blast_execute_pct
			if blast_primary["current_hp"] > 0:
				blast_primary["stun_turns_left"] = int(level_data.get("stun_turns", 1))
		"frostbound_fangs":
			_activate_npc_frostbound_fangs(state["frostbound_fangs"], level_data)
		"maddening_roar":
			# No columns to single out "every OTHER enemy within
			# shatter_range" here - same "no columns, hit everyone"
			# fallback Drowned Surge's/The Hollow Cold's own sim copies already use
			# (see KNOWN_ACTIVE_SKILL_IDS's own comment above), so the
			# primary target takes the full hit and every other living
			# enemy takes the (lighter) shatter hit.
			var shatter_primary: Dictionary = _lowest_hp_enemy(living)
			_apply_damage_to_enemy(shatter_primary, float(level_data.get("damage", 0)))
			var shatter_damage: float = float(level_data.get("shatter_damage", 0))
			for enemy in living:
				if is_same(enemy, shatter_primary):
					continue
				_apply_damage_to_enemy(enemy, shatter_damage)
		"the_test_of_time":
			_dispel_all_npc_effects(state)
			_activate_npc_the_test_of_time(state["the_test_of_time"], level_data)
		"the_hunger_calls":
			# No columns to check curse_range against here - same "no
			# columns, redirect everyone" fallback the AoE skills above
			# use, so EVERY other living enemy (not just ones within some
			# range of the frozen target) piles onto it instead of the
			# hero for as long as the freeze holds - see
			# _run_stage_fight()'s own retaliation loop, which reads
			# state["the_hunger_calls"] every turn.
			var curse_target: Dictionary = _lowest_hp_enemy(living)
			curse_target["stun_turns_left"] = int(level_data.get("duration", 0))
			state["the_hunger_calls"] = {
				"target_ref": curse_target,
				"bonus_damage_pct": float(level_data.get("bonus_damage_pct", 0.0)),
			}
		"rimecleaver":
			# No columns to check radius against here - same "no columns,
			# hit everyone else" fallback Drowned Surge's level-4 splash uses
			# (see this match's "drowned_surge" case above) once Rimecleaver's
			# own radius actually exists (level 3+); at levels 1-2
			# (radius 0) it's a single-target nuke same as everywhere else.
			var nova_primary: Dictionary = _lowest_hp_enemy(living)
			var nova_damage: float = float(level_data.get("damage", 0))
			_apply_damage_to_enemy(nova_primary, nova_damage)
			if int(level_data.get("radius", 0)) > 0:
				for enemy in living:
					if is_same(enemy, nova_primary):
						continue
					_apply_damage_to_enemy(enemy, nova_damage)
		"winters_grip":
			# Single-target control, same "whichever enemy the hero would
			# attack anyway" target as Mark of Stillness/Drowned Surge's own primary hit.
			var winters_grip_target: Dictionary = _lowest_hp_enemy(living)
			winters_grip_target["winters_grip_dot_damage"] = float(level_data.get("dot_damage", 0))
			winters_grip_target["winters_grip_dot_turns_left"] = int(level_data.get("dot_duration", 0))
			if winters_grip_target["current_hp"] > 0:
				winters_grip_target["stun_turns_left"] = int(level_data.get("stun_turns", 1))
		"the_frost_tempest":
			_activate_npc_frost_tempest(state["the_frost_tempest"], level_data)
		"frostbound_rupture":
			# The wall itself has nothing to act on here - nothing in this
			# sim moves at all (see KNOWN_ACTIVE_SKILL_IDS's own comment
			# above) - so this is just a flat hit to the primary target,
			# same as Whisper of the Veil/Touch of the First Cold's own sim copies.
			_apply_damage_to_enemy(_lowest_hp_enemy(living), float(level_data.get("damage", 0)))
		"charge":
			var charge_target: Dictionary = _lowest_hp_enemy(living)
			_apply_damage_to_enemy(charge_target, float(level_data.get("damage", 0)))
			if charge_target["current_hp"] > 0:
				charge_target["stun_turns_left"] = int(level_data.get("stun_turns", 1))
		"bestial_rage":
			_activate_npc_bestial_rage(state["bestial_rage"], level_data)
		"glacier_breaker":
			# No real knockback/collision to resolve here (see
			# KNOWN_ACTIVE_SKILL_IDS's own comment above) - just the base
			# hero_damage x damage_multiplier hit, same "no columns" honesty
			# every other position-dependent skill's own sim copy has.
			var punch_target: Dictionary = _lowest_hp_enemy(living)
			var punch_multiplier: float = float(level_data.get("damage_multiplier", 1.0))
			var punch_dmg: float = _npc_roll_damage(damage_range, state) * punch_multiplier
			_apply_damage_to_enemy(punch_target, punch_dmg)
			if punch_target["current_hp"] > 0:
				punch_target["stun_turns_left"] = int(level_data.get("stun_turns", 1))
		"rootveil":
			_activate_npc_rootveil(state["rootveil"], level_data)
		"sanguine_bloom":
			var bloom_target: Dictionary = _lowest_hp_enemy(living)
			bloom_target["sanguine_bloom_dot_damage"] = float(level_data.get("dot_damage", 0))
			bloom_target["sanguine_bloom_heal_per_turn"] = float(level_data.get("heal_per_turn", 0))
			bloom_target["sanguine_bloom_dot_turns_left"] = int(level_data.get("duration", 0))
		"woven_flesh":
			_activate_npc_woven_flesh(state["woven_flesh"], level_data)
		"mother's_grasp":
			# Self-centered AoE with nothing to center it on here (see
			# KNOWN_ACTIVE_SKILL_IDS's own comment above) - roots and DoTs
			# every living enemy at once, same "no columns, hit everyone"
			# fallback Return to the Void's/Maddening Roar's own sim copies use.
			var mothers_grasp_dot_damage: float = float(level_data.get("dot_damage", 0))
			var mothers_grasp_root_duration: int = int(level_data.get("root_duration", 0))
			for enemy in living:
				enemy["root_turns_left"] = mothers_grasp_root_duration
				enemy["mothers_grasp_dot_damage"] = mothers_grasp_dot_damage
				enemy["mothers_grasp_dot_turns_left"] = mothers_grasp_root_duration
		"sweep":
			# Self-centered AoE, same "no columns, hit everyone" fallback
			# as Mother's Grasp's own case just above.
			var sweep_damage: float = float(level_data.get("damage", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, sweep_damage)
		"chainfire":
			# A targeted "hits everything between caster and target" line,
			# same "no columns, hit everyone" fallback The Sunken One's own sim
			# copy already uses (see KNOWN_ACTIVE_SKILL_IDS's own comment
			# above) - there's no meaningful difference between "centered
			# on the caster" and "a line toward a target" once there are
			# no columns to tell them apart on.
			var chain_damage: float = float(level_data.get("damage", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, chain_damage)
		"cinderbomb":
			# Initial AoE: same "no columns, hit everyone" fallback as
			# Sweep's own case above.
			var cinderbomb_cast_damage: float = float(level_data.get("cast_damage", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, cinderbomb_cast_damage)
			_activate_npc_cinderbomb(state["cinderbomb"], level_data)
		"double_trouble":
			# Directional in a real fight, but no columns to be
			# directional ABOUT here - same "no columns, hit everyone"
			# fallback Sweep's own case above already uses.
			var trouble_damage: float = float(level_data.get("damage", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, trouble_damage)
		"blast_hopper":
			# A self-directed hop with an AoE landing - no columns to hop
			# ACROSS here, so it falls back to hitting (and stunning)
			# every living enemy at once, same "no columns, hit everyone"
			# fallback Mother's Grasp's own sim copy already uses.
			var cookie_damage: float = float(level_data.get("damage", 0))
			var cookie_stun_turns: int = int(level_data.get("stun_turns", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, cookie_damage)
				if enemy.get("current_hp", 0) > 0:
					enemy["stun_turns_left"] = cookie_stun_turns
		"three_cheers":
			# Single-target burst, same "whichever enemy the hero would
			# attack anyway" primary as Mark of Stillness's/Drowned Surge's own. Each
			# shot ALSO stacks armor_reduction onto the SAME target - see
			# this file's own "armor_reduction" docstring on
			# _apply_damage_to_enemy() - so a later shot in the same
			# volley already lands harder, mirroring battle.gd's own
			# _resolve_three_cheers_cast().
			var cheers_target: Dictionary = _lowest_hp_enemy(living)
			var cheers_shots: int = int(level_data.get("shots", 3))
			var cheers_damage_pct: float = float(level_data.get("damage_pct", 0))
			var cheers_armor_reduction_per_shot: float = float(level_data.get("armor_reduction_per_shot", 0))
			for i in range(cheers_shots):
				if cheers_target.get("current_hp", 0) <= 0:
					break
				var shot_damage: float = _npc_roll_damage(damage_range, state) * cheers_damage_pct
				_apply_damage_to_enemy(cheers_target, shot_damage)
				if cheers_target.get("current_hp", 0) <= 0:
					break
				cheers_target["armor_reduction"] = float(cheers_target.get("armor_reduction", 0.0)) + cheers_armor_reduction_per_shot
			if cheers_target.get("current_hp", 0) > 0:
				cheers_target["armor_reduction_turns_left"] = int(level_data.get("duration", 0))
		"kiss_the_wastes":
			state["kiss_the_wastes"]["level_data"] = level_data
			state["kiss_the_wastes"]["active"] = true
			state["kiss_the_wastes"]["turns_remaining"] = int(level_data.get("hits", 1)) - 1
			_fire_npc_kiss_the_wastes_shot(level_data, living)
		"imperial_guard":
			_activate_npc_imperial_guard(state["imperial_guard"], level_data, _get_npc_empress_will_level_data(hero_id, hero_static))
		"shackles":
			var shackles_target: Dictionary = _lowest_hp_enemy(living)
			_apply_damage_to_enemy(shackles_target, float(level_data.get("damage", 0)))
			if shackles_target["current_hp"] > 0:
				shackles_target["root_turns_left"] = int(level_data.get("root_turns", 0))
		"luring_gaze":
			# No columns to center an AoE stun on here - same "no columns,
			# hit everyone" fallback Return to the Void's/Maddening Roar's/
			# Mother's Grasp's own sim copies already use (see KNOWN_ACTIVE_
			# SKILL_IDS's own comment above), so every living enemy is
			# stunned and armor-shredded at once, reusing the same
			# armor_reduction/armor_reduction_turns_left fields (and their
			# own already-existing _tick_npc_armor_reduction_effects() tick)
			# Three Cheers's own case above already established.
			var song_stun_turns: int = int(level_data.get("stun_turns", 0))
			var song_armor_reduction: float = float(level_data.get("armor_reduction", 0))
			for enemy in living:
				enemy["stun_turns_left"] = song_stun_turns
				enemy["armor_reduction"] = float(enemy.get("armor_reduction", 0.0)) + song_armor_reduction
				enemy["armor_reduction_turns_left"] = song_stun_turns
		"hunting_instinct":
			# No columns to close distance across here - same "no real
			# destination to walk out" honesty Glacier Breaker's own sim copy
			# already follows (see KNOWN_ACTIVE_SKILL_IDS's own comment
			# above), so only the charge damage half lands, on whichever
			# enemy the hero would attack anyway.
			var instinct_target: Dictionary = _lowest_hp_enemy(living)
			var instinct_charge_damage: float = _npc_roll_damage(damage_range, state) * float(level_data.get("charge_damage_pct", 0.0))
			_apply_damage_to_enemy(instinct_target, instinct_charge_damage)
		"paralytic_venom":
			# Self-centered AoE with nothing to center it on here - same
			# "no columns, hit everyone" fallback Luring Gaze's own
			# case just above already uses.
			var venom_damage: float = float(level_data.get("damage", 0))
			var venom_stun_turns: int = int(level_data.get("stun_turns", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, venom_damage)
				if enemy.get("current_hp", 0) > 0:
					enemy["stun_turns_left"] = venom_stun_turns
		"deathlight_lure":
			# Marks whichever enemy the hero would attack anyway - the
			# armor half reuses armor_reduction/armor_reduction_turns_left
			# (Three Cheers's own shared fields), the amplification half
			# is a new deathlight_lure_bonus_pct field read by
			# _apply_damage_to_enemy() (see this file's own header comment
			# on why no extra "is this the hero's own action" gate is
			# needed there).
			var lure_target: Dictionary = _lowest_hp_enemy(living)
			lure_target["armor_reduction"] = float(lure_target.get("armor_reduction", 0.0)) + float(level_data.get("armor_reduction", 0))
			lure_target["deathlight_lure_bonus_pct"] = float(level_data.get("bonus_damage_pct", 0.0))
			lure_target["armor_reduction_turns_left"] = int(level_data.get("duration", 0))
		"fallen_grace":
			# Self-centered AoE with nothing to center it on here - same
			# "no columns, hit everyone" fallback Luring Gaze's own
			# case above already uses.
			var storm_damage: float = float(level_data.get("damage", 0))
			for enemy in living:
				_apply_damage_to_enemy(enemy, storm_damage)
		"hope_of_the_fallen":
			# No columns to travel across here - same "no columns" honesty
			# EnemySkillAI's own _solara_hope_of_the_fallen_expected_damage()
			# already follows, so only the flat base_damage lands, never
			# the distance-scaled total, on whichever enemy the hero would
			# attack anyway.
			var arrow_target: Dictionary = _lowest_hp_enemy(living)
			_apply_damage_to_enemy(arrow_target, float(level_data.get("base_damage", 0)))
			if arrow_target["current_hp"] > 0:
				arrow_target["stun_turns_left"] = int(level_data.get("stun_turns", 0))
		"ambush_strike":
			_activate_npc_ambush_strike(state["ambush_strike"], level_data)
		"moonfall_lance":
			var beam_target: Dictionary = _lowest_hp_enemy(living)
			_apply_damage_to_enemy(beam_target, float(level_data.get("damage", 0)))
			if beam_target["current_hp"] > 0:
				beam_target["stun_turns_left"] = int(level_data.get("stun_turns", 0))
		"eternal_eclipse":
			_activate_npc_eternal_eclipse(state["eternal_eclipse"], level_data)
			# Same as battle.gd's own copy: the first beam strikes on the
			# casting turn - its kill (if any) is credited by the caller,
			# same as Kiss the Wastes' own first shot just above.
			_fire_npc_eternal_eclipse_beam(state["eternal_eclipse"], living)


func _get_npc_skill_level_data(hero_id: String, hero_static: Dictionary, skill_id: String) -> Dictionary:
	var skill: Dictionary = _find_skill(hero_static, skill_id)
	var level: int = PlayerManager.get_npc_skill_level(hero_id, skill_id)
	return GameManager.get_skill_level_data(skill, level)


## The mana cost of `skill_id` at this NPC's current level - unlike a
## flat top-level "mana_cost" field (which none of these skills
## actually have), this reads the correct per-level value the same way
## GameManager.get_skill_level_data()/battle.gd's own cast paths do.
func _npc_skill_mana_cost(hero_id: String, hero_static: Dictionary, skill_id: String) -> float:
	return float(_get_npc_skill_level_data(hero_id, hero_static, skill_id).get("mana_cost", 0))


## False for a buff/summon skill that's already active and wouldn't do
## anything new right now (recasting Leeching Hunger/Depthsveil/Spirit
## Link/Beast of the Elderwild just restarts their duration from the same values,
## and a Elderwild Companion that's already out doesn't need replacing) - so
## the NPC doesn't burn mana refreshing something with no benefit
## instead of attacking. Abyssal Spasm/Barbed Lunge/Thornbind always report true;
## they only ever get checked once a living target is already
## confirmed to exist by the caller.
func _npc_skill_worth_casting(skill_id: String, state: Dictionary) -> bool:
	match skill_id:
		"leeching_hunger":
			return not state["leeching_hunger"]["active"]
		"depthsveil":
			return not state["depthsveil"]["active"]
		"ambush_strike":
			return not state["ambush_strike"]["active"]
		"eternal_eclipse":
			return not state["eternal_eclipse"]["active"]
		"wildbond":
			return not state["wildbond"]["active"]
		"beast_of_the_elderwild":
			return not state["beast_of_the_elderwild"]["active"]
		"elderwild_companion":
			return state["bear"].is_empty()
		"veil_of_the_forgotten":
			return not state["veil_of_the_forgotten"]["active"]
		"frostbound_fangs":
			return not state["frostbound_fangs"]["active"]
		"the_test_of_time":
			return not state["the_test_of_time"]["active"]
		"the_frost_tempest":
			return not state["the_frost_tempest"]["active"]
		"bestial_rage":
			return not state["bestial_rage"]["active"]
		"rootveil":
			return not state["rootveil"]["active"]
		"woven_flesh":
			return not state["woven_flesh"]["active"]
		"kiss_the_wastes":
			# Purely defensive/documentation consistency, mirroring The Test of
			# Time's own case above - the turn-loop's own "kiss_the_wastes"
			# branch in _run_stage_fight() already returns before
			# this could ever be QUERIED while the channel is active in
			# practice.
			return not state["kiss_the_wastes"]["active"]
		_:
			return true


## Every known, off-cooldown, currently-worthwhile, currently-
## affordable skill in KNOWN_ACTIVE_SKILL_IDS, PLUS a plain Attack for
## whichever heroes EnemySkillAI.basic_attack_participates() opts in
## (today: only Kaelen Varr, whose Pull of the Abyss can make a plain Attack the
## better play), is scored by EnemySkillAI.evaluate_skill()/
## evaluate_basic_attack() against `ai_context`, and the highest-scoring
## one wins (ties resolved by EnemySkillAI - see pick_best_skill()) -
## "" if none qualify right now, or if the plain-Attack candidate won
## (either way the caller's own existing basic-attack fallback takes
## over unchanged). This replaces the old "first match in
## KNOWN_ACTIVE_SKILL_IDS wins" rule; the array is still every skill
## this AI ever considers, it's just no longer the order they're
## preferred in - see battle.gd's own _pick_enemy_ready_skill() for the
## real-fight mirror of this same scoring, shared through EnemySkillAI
## rather than duplicated.
## An NPC's Whisper of the Veil on himself, in the simulation - the mirror of
## battle.gd's _cast_enemy_whisper_of_the_veil_on_self(): starts Whisper of the Veil's
## cooldown, pays hp_cost (never below 1 HP), heals `heal` capped at
## `max_hp`, and returns the new HP for the turn loop to keep.
func _cast_npc_whisper_of_the_veil_self(hero_id: String, hero_static: Dictionary, cooldowns: Dictionary, current_hp: float, max_hp: float) -> float:
	var level_data: Dictionary = _get_npc_skill_level_data(hero_id, hero_static, "whisper_of_the_veil")
	cooldowns["whisper_of_the_veil"] = int(level_data.get("cooldown", 0))
	var after_cost: float = maxf(1.0, current_hp - float(level_data.get("hp_cost", 0)))
	return minf(max_hp, after_cost + float(level_data.get("heal", 0)))


func _pick_ready_skill(hero_id: String, hero_static: Dictionary, cooldowns: Dictionary, current_mana: float, state: Dictionary, ai_context: Dictionary) -> String:
	var candidates: Array = []

	for skill_id in KNOWN_ACTIVE_SKILL_IDS:
		if PlayerManager.get_npc_skill_level(hero_id, skill_id) <= 0:
			continue
		if cooldowns.get(skill_id, 0) > 0:
			continue
		if not _npc_skill_worth_casting(skill_id, state):
			continue
		var level_data: Dictionary = _get_npc_skill_level_data(hero_id, hero_static, skill_id)
		if current_mana < float(level_data.get("mana_cost", 0)):
			continue
		candidates.append({"id": skill_id, "score": EnemySkillAI.evaluate_skill(skill_id, level_data, ai_context)})

	# Whisper of the Veil on himself (the self-heal) competes as its own candidate,
	# same as in a real hero fight (battle.gd's _pick_enemy_ready_skill())
	# - only while he'd survive paying its hp_cost. The turn loop applies
	# it directly to its own current_hp (see _cast_npc_whisper_of_the_veil_self()).
	if PlayerManager.get_npc_skill_level(hero_id, "whisper_of_the_veil") > 0 and cooldowns.get("whisper_of_the_veil", 0) <= 0:
		var whisper_of_the_veil_level_data: Dictionary = _get_npc_skill_level_data(hero_id, hero_static, "whisper_of_the_veil")
		if current_mana >= float(whisper_of_the_veil_level_data.get("mana_cost", 0)) \
		and float(ai_context.get("hero_hp", 0.0)) > float(whisper_of_the_veil_level_data.get("hp_cost", 0)):
			candidates.append({"id": EnemySkillAI.WHISPER_OF_THE_VEIL_SELF_ID, "score": EnemySkillAI.evaluate_skill(EnemySkillAI.WHISPER_OF_THE_VEIL_SELF_ID, whisper_of_the_veil_level_data, ai_context)})

	var archetype: String = str(ai_context.get("archetype", ""))
	if EnemySkillAI.basic_attack_participates(archetype):
		candidates.append({"id": EnemySkillAI.BASIC_ATTACK_ID, "score": EnemySkillAI.evaluate_basic_attack(ai_context)})

	var chosen_id: String = EnemySkillAI.pick_best_skill(archetype, candidates, str(hero_static.get("name", hero_id)))
	return "" if chosen_id == EnemySkillAI.BASIC_ATTACK_ID else chosen_id


## Builds the AI context EnemySkillAI scores every candidate skill
## against for this NPC's turn - the simulation counterpart of
## battle.gd's own _build_enemy_ai_context(). Simplified versus the
## real fight the same way the rest of this sim already is: no
## positions, so no target_distance (and no "kaelen_varr_drowned_surge_combo_
## ready"/"kaelen_varr_the_sunken_one_combo_ready" - Undertow isn't even a
## candidate here, see KNOWN_ACTIVE_SKILL_IDS's own comment, so nothing
## ever reads those two), and `target` is always whichever living enemy
## the hero would attack anyway (_lowest_hp_enemy()), since that's the
## only target this sim's basic attack (and most of its skills) ever
## considers. `living_target_hps`/`living_target_max_hps` are every
## living enemy's own current/max HP, for EnemySkillAI's shared multi-
## kill/execute scoring (see The Sunken One's/Drowned Surge's own modifiers, which
## need to know how many OTHER targets a hit would also kill, not just
## the primary one `target_hp` covers, and Nhal's own Ice
## Blast modifier, which needs each target's own max HP to work out its
## execute threshold).
##
## The Primordial Hunger's own fields:
##   - in_attack_range_now/in_attack_range_with_frostbound_fangs_bonus: always
##     true here - this sim's basic attack already reaches whichever
##     living enemy it targets with no travel cost at all (same reason
##     Undertow isn't even a candidate here), so there's no
##     "can't reach the target" case to model the way battle.gd's real
##     columns have one.
##   - frostbound_fangs_active: mirrors battle.gd's own field, just reading
##     `state` instead of an instance var.
##   - has_harmful_debuff: always false - nothing in this sim ever
##     debuffs the simulated hero itself (only ITS OWN skills debuff the
##     enemies it's fighting - see _tick_npc_thornbind_effects() and
##     friends), so The Test of Time never has a harmful effect on the hero
##     to dispel here, unlike a real hero fight where the player's own
##     skills can land on the rival boss.
##   - redirect_candidate_count/avg_enemy_damage: for The Primordial Hunger's own
##     The Hunger Calls - every OTHER living enemy is a redirect candidate
##     here (see _run_stage_fight()'s own retaliation loop, which
##     redirects all of them, not just ones "in range" - there are no
##     columns to check a curse_range against), and their average damage
##     stat, for estimating the bonus damage the curse would generate.
##   - guards_active/guard_count/guard_turns_remaining/guard_
##     total_damage_per_turn: The Last Empress's own Imperial Guard, live off
##     state["imperial_guard"] - mirrors battle.gd's own identically-named
##     fields (see that file's own _build_enemy_ai_context() docstring).
##   - empress_will_guardians_damage_bonus_pct/empress_will_extra_guard/
##     empress_will_guard_duration_bonus/empress_will_aoe_damage_pct: The Last Empress's
##     own Empress's Will, read fresh off _get_npc_empress_will_level_data() - same
##     reasoning as battle.gd's own identically-named fields.
##   - hero_move_distance/instinct_bonus_movement/instinct_charge_damage_pct/
##     might_attacks_required/might_current_progress/might_bonus_damage_pct/
##     might_knockback/venom_radius/venom_damage/target_marked_bonus_pct:
##     Dreadlure's own Hunting Instinct/Might of the Deep/Paralytic Venom/
##     Deathlight Lure - mirrors battle.gd's own identically-named fields
##     (see that file's own _build_enemy_ai_context() docstring).
##     hero_move_distance is a flat 1, same as battle.gd's own (no real
##     speed stat in this sim either); target_marked_bonus_pct reads
##     whichever enemy the hero would attack anyway's own
##     "deathlight_lure_bonus_pct" field instead of a battle-local var,
##     since there's no single fixed "the player" to hold one on here.
##   - hero_attack_range/fallen_grace_radius/hope_of_the_fallen_range/sacred_
##     arrow_base_damage/hope_of_the_fallen_bonus_per_column/ambush_strike_
##     active/ambush_strike_bonus_damage_pct/target_stunned: Solara's
##     own Fallen Grace/Hope of the Fallen/Ambush Strike - mirrors battle.gd's
##     own identically-named fields (see that file's own _build_enemy_ai_
##     context() docstring). hero_attack_range is a flat 3 (matching
##     battle.gd's own RANGE_ENEMY_ATTACK_RANGE) but effectively inert
##     here, same as everywhere target_distance is absent - Withering Pursuit itself
##     isn't even a candidate in this sim (see KNOWN_ACTIVE_SKILL_IDS's
##     own comment above), so nothing else ever reads it either.
##   - lunar_ricochet_bounces/lunar_ricochet_bounce_damage_pct/lunar_ricochet_
##     bounce_range/lunar_ricochet_valid_bounce_targets/lunar_ricochet_
##     bounce_target_hps/moonbound_might_bonus_pct/eternal_eclipse_candidate_
##     count/eternal_eclipse_candidate_hps/eternal_eclipse_candidate_max_hps: Lunara's own
##     Lunar Ricochet/Moonbound Might/Eternal Eclipse - mirrors battle.gd's own
##     identically-named fields (see that file's own _build_enemy_ai_
##     context() docstring), simplified for this sim's own "no columns"
##     honesty: lunar_ricochet_valid_bounce_targets/bounce_target_hps take
##     the first `bounces` OTHER living enemies in whatever order `living`
##     already has (no real distance to sort "nearest" by), and the
##     eternal_eclipse_candidate_* fields simply reuse living_target_hps/max_hps
##     outright - every living enemy is always a valid beam candidate
##     here, since Eternal Eclipse's own radius is inert in a sim with no
##     positions at all (see this file's own "eternal_eclipse" block in
##     _run_stage_fight() for the same reasoning applied to execution).
func _build_npc_ai_context(hero_id: String, hero_static: Dictionary, current_hp: float, effective_max_hp: float, current_mana: float, max_mana: float, damage_range: String, state: Dictionary, living: Array) -> Dictionary:
	var target: Dictionary = {} if living.is_empty() else _lowest_hp_enemy(living)

	var pull_of_the_abyss_level_data: Dictionary = _get_npc_pull_of_the_abyss_level_data(hero_id, hero_static)
	var pull_of_the_abyss_ready: bool = not pull_of_the_abyss_level_data.is_empty() \
		and (int(state.get("pull_of_the_abyss_attack_count", 0)) + 1) >= int(pull_of_the_abyss_level_data.get("hits_to_activate", 1))

	var total_enemy_damage: float = 0.0
	for enemy in living:
		total_enemy_damage += float(enemy["static"].get("damage", 0))
	var avg_enemy_damage: float = total_enemy_damage / float(living.size()) if not living.is_empty() else 0.0

	# Lunara's Lunar Ricochet: no real distance to sort "nearest" by here, so
	# the first `bounces` OTHER living enemies (in whatever order `living`
	# already has) stand in for the real fight's own nearest-first pick -
	# see this function's own docstring.
	var lunar_ricochet_level_data: Dictionary = _get_npc_lunar_ricochet_level_data(hero_id, hero_static)
	var lunar_ricochet_bounces: int = int(lunar_ricochet_level_data.get("bounces", 0))
	var lunar_ricochet_bounce_target_hps: Array = []
	if lunar_ricochet_bounces > 0 and not target.is_empty():
		for enemy in living:
			if lunar_ricochet_bounce_target_hps.size() >= lunar_ricochet_bounces:
				break
			if is_same(enemy, target):
				continue
			lunar_ricochet_bounce_target_hps.append(float(enemy.get("current_hp", 0.0)))

	return {
		"game_mode": "simulation",
		"archetype": EnemySkillAI.resolve_hero_archetype(hero_static),
		"hero_hp": current_hp,
		"hero_max_hp": effective_max_hp,
		"hero_hp_ratio": (current_hp / effective_max_hp) if effective_max_hp > 0.0 else 0.0,
		"hero_mana": current_mana,
		"hero_max_mana": max_mana,
		"hero_damage": _npc_estimate_damage(damage_range, state),
		"enemy_count": living.size(),
		"target_hp": float(target.get("current_hp", 0.0)) if not target.is_empty() else 0.0,
		"target_max_hp": float(target.get("static", {}).get("hp", 0.0)) if not target.is_empty() else 0.0,
		"bear_active": not state["bear"].is_empty(),
		"living_target_hps": living.map(func(e): return float(e.get("current_hp", 0.0))),
		"living_target_max_hps": living.map(func(e): return float(e["static"].get("hp", 1))),
		"pull_of_the_abyss_ready": pull_of_the_abyss_ready,
		"pull_of_the_abyss_bonus_damage": float(pull_of_the_abyss_level_data.get("bonus_damage", 0.0)),
		"pull_of_the_abyss_cleave_targets": maxi(living.size() - 1, 0) if pull_of_the_abyss_ready else 0,
		"in_attack_range_now": true,
		"in_attack_range_with_frostbound_fangs_bonus": true,
		"frostbound_fangs_active": bool(state["frostbound_fangs"]["active"]),
		"has_harmful_debuff": false,
		"redirect_candidate_count": maxi(living.size() - 1, 0),
		"avg_enemy_damage": avg_enemy_damage,
		"kindled_resolve_stacks": state["kindled_resolve"]["stack_turns"].size(),
		"kindled_resolve_max_stacks": int(_get_npc_kindled_resolve_level_data(hero_id, hero_static).get("max_stacks", 0)),
		"target_is_hero": false,
		"target_armor": (float(target.get("static", {}).get("armor", 0.0)) - float(target.get("armor_reduction", 0.0))) if not target.is_empty() else 0.0,
		"guards_active": state["imperial_guard"]["active"],
		"guard_count": state["imperial_guard"]["guard_count"],
		"guard_turns_remaining": state["imperial_guard"]["turns_remaining"],
		"guard_total_damage_per_turn": _npc_estimate_damage(damage_range, state) * state["imperial_guard"]["damage_pct"] * float(state["imperial_guard"]["guard_count"]),
		"empress_will_guardians_damage_bonus_pct": float(_get_npc_empress_will_level_data(hero_id, hero_static).get("guardians_damage_bonus_pct", 0.0)),
		"empress_will_extra_guard": int(_get_npc_empress_will_level_data(hero_id, hero_static).get("extra_guard", 0)),
		"empress_will_guard_duration_bonus": int(_get_npc_empress_will_level_data(hero_id, hero_static).get("guard_duration_bonus", 0)),
		"empress_will_aoe_damage_pct": float(_get_npc_empress_will_level_data(hero_id, hero_static).get("aoe_damage_pct", 0.0)),
		"hero_move_distance": 1,
		"instinct_bonus_movement": int(_get_npc_skill_level_data(hero_id, hero_static, "hunting_instinct").get("bonus_movement", 0)),
		"instinct_charge_damage_pct": float(_get_npc_skill_level_data(hero_id, hero_static, "hunting_instinct").get("charge_damage_pct", 0.0)),
		"might_attacks_required": int(_get_npc_might_of_the_deep_level_data(hero_id, hero_static).get("attacks_required", 0)),
		"might_current_progress": int(state.get("might_of_the_deep_attack_count", 0)),
		"might_bonus_damage_pct": float(_get_npc_might_of_the_deep_level_data(hero_id, hero_static).get("bonus_damage_pct", 0.0)),
		"might_knockback": int(_get_npc_might_of_the_deep_level_data(hero_id, hero_static).get("knockback", 0)),
		"venom_radius": int(_get_npc_skill_level_data(hero_id, hero_static, "paralytic_venom").get("radius", 0)),
		"venom_damage": float(_get_npc_skill_level_data(hero_id, hero_static, "paralytic_venom").get("damage", 0.0)),
		"target_marked_bonus_pct": float(target.get("deathlight_lure_bonus_pct", 0.0)) if not target.is_empty() else 0.0,
		"hero_attack_range": 3,
		"fallen_grace_radius": int(_get_npc_skill_level_data(hero_id, hero_static, "fallen_grace").get("radius", 0)),
		"hope_of_the_fallen_range": int(_get_npc_skill_level_data(hero_id, hero_static, "hope_of_the_fallen").get("range", 0)),
		"hope_of_the_fallen_base_damage": float(_get_npc_skill_level_data(hero_id, hero_static, "hope_of_the_fallen").get("base_damage", 0.0)),
		"hope_of_the_fallen_bonus_per_column": float(_get_npc_skill_level_data(hero_id, hero_static, "hope_of_the_fallen").get("bonus_per_column", 0.0)),
		"ambush_strike_active": state["ambush_strike"]["active"],
		"ambush_strike_bonus_damage_pct": state["ambush_strike"]["bonus_damage_pct"],
		"target_stunned": int(target.get("stun_turns_left", 0)) > 0 if not target.is_empty() else false,
		"lunar_ricochet_bounces": lunar_ricochet_bounces,
		"lunar_ricochet_bounce_damage_pct": float(lunar_ricochet_level_data.get("bounce_damage_pct", 0.0)),
		"lunar_ricochet_bounce_range": int(lunar_ricochet_level_data.get("bounce_range", 0)),
		"lunar_ricochet_valid_bounce_targets": lunar_ricochet_bounce_target_hps.size(),
		"lunar_ricochet_bounce_target_hps": lunar_ricochet_bounce_target_hps,
		"moonbound_might_bonus_pct": float(_get_npc_moonbound_might_level_data(hero_id, hero_static).get("bonus_damage_pct", 0.0)),
		"eternal_eclipse_candidate_count": living.size(),
		"eternal_eclipse_candidate_hps": living.map(func(e): return float(e.get("current_hp", 0.0))),
		"eternal_eclipse_candidate_max_hps": living.map(func(e): return float(e["static"].get("hp", 1))),
	}


## A deterministic (no randi_range) midpoint damage estimate for AI
## scoring only - actual damage still rolls randomly via
## _npc_roll_damage() when a skill/attack actually lands. Keeps skill
## scoring reproducible instead of jittering on every single evaluation
## on top of EnemySkillAI's own controlled randomness.
func _npc_estimate_damage(damage_range: String, state: Dictionary) -> float:
	var parts: PackedStringArray = damage_range.split("-")
	var min_dmg: float = float(parts[0]) if parts.size() > 0 else 0.0
	var max_dmg: float = float(parts[1]) if parts.size() > 1 else min_dmg
	var bonus_damage: float = state["beast_of_the_elderwild"]["bonus_damage"] + state["bestial_rage"]["bonus_damage"]
	var estimate: float = (min_dmg + max_dmg) / 2.0 + bonus_damage
	# Lunara's Moonbound Might - see _npc_roll_damage()'s own comment for why
	# this reads state's own cached percentage. Applied last, same order
	# as every real roll, so the AI's own "hero_damage" context field
	# never underestimates what a real Attack would actually deal.
	var moonbound_might_bonus_pct: float = float(state.get("moonbound_might_bonus_pct", 0.0))
	if moonbound_might_bonus_pct > 0.0:
		estimate += estimate * moonbound_might_bonus_pct
	return estimate


## True if there's a known, off-cooldown, currently-worthwhile active
## skill that's just short on mana right now - the trigger for
## drinking a Mana Potion instead of attacking this turn.
func _has_unaffordable_ready_skill(hero_id: String, hero_static: Dictionary, cooldowns: Dictionary, current_mana: float, state: Dictionary) -> bool:
	for skill_id in KNOWN_ACTIVE_SKILL_IDS:
		if PlayerManager.get_npc_skill_level(hero_id, skill_id) <= 0:
			continue
		if cooldowns.get(skill_id, 0) > 0:
			continue
		if not _npc_skill_worth_casting(skill_id, state):
			continue
		if current_mana < _npc_skill_mana_cost(hero_id, hero_static, skill_id):
			return true
	return false


# ------------------------------------------------------------------
# Veyrik's Leeching Hunger - mirrors battle.gd's own
# _activate_leeching_hunger/_apply_leeching_hunger_steal/_tick_essence_
# shift/_end_leeching_hunger, just against this sim's flat enemy list
# and NPC-local state Dictionary instead of instance variables.
# ------------------------------------------------------------------
# Veyrik's Leeching Hunger - mirrors battle.gd's _activate_leeching_hunger/
# _apply_leeching_hunger_steal/_tick_leeching_hunger/_end_leeching_hunger,
# against this sim's NPC-local state Dictionary: its next hits heal the hero
# for a share of the damage they deal.
# ------------------------------------------------------------------

func _activate_npc_leeching_hunger(es: Dictionary, level_data: Dictionary) -> void:
	if es["active"]:
		_end_npc_leeching_hunger(es)
	es["active"] = true
	es["attacks_remaining"] = int(level_data.get("attacks", 0))
	es["lifesteal_pct"] = float(level_data.get("lifesteal_pct", 0.0))
	es["turns_remaining"] = int(level_data.get("duration", 0))
	es["duration_pending_start"] = true


## Spends one banked hit and returns the HP the hero heals for it (0 when
## Leeching Hunger isn't active or has nothing banked).
func _apply_npc_leeching_hunger_steal(es: Dictionary, mitigated_damage: float) -> float:
	if not es["active"] or es["attacks_remaining"] <= 0 or mitigated_damage <= 0.0:
		return 0.0
	es["attacks_remaining"] -= 1
	var healed: float = mitigated_damage * float(es["lifesteal_pct"])
	if es["attacks_remaining"] <= 0:
		_end_npc_leeching_hunger(es)
	return healed


func _tick_npc_leeching_hunger(es: Dictionary) -> void:
	if not es["active"]:
		return
	if es["duration_pending_start"]:
		es["duration_pending_start"] = false
		return
	es["turns_remaining"] -= 1
	if es["turns_remaining"] <= 0:
		_end_npc_leeching_hunger(es)


func _end_npc_leeching_hunger(es: Dictionary) -> void:
	es["active"] = false
	es["attacks_remaining"] = 0
	es["lifesteal_pct"] = 0.0
	es["turns_remaining"] = 0
	es["duration_pending_start"] = false


# ------------------------------------------------------------------
# Veyrik's Depthsveil - mirrors battle.gd's _activate_depthsveil/
# _tick_depthsveil/_end_depthsveil. There's no visibility/targeting
# system in this sim, so "hidden" just means enemies skip their
# retaliation entirely for the turn (see _run_stage_fight()).
# ------------------------------------------------------------------

func _activate_npc_depthsveil(sd: Dictionary, level_data: Dictionary, damage_range: String) -> void:
	sd["active"] = true
	var range_parts: PackedStringArray = damage_range.split("-")
	var max_damage: float = float(range_parts[1]) if range_parts.size() > 1 else float(range_parts[0])
	sd["bonus_damage"] = float(level_data.get("bonus_damage_pct", 0.0)) * max_damage
	sd["turns_remaining"] = int(level_data.get("duration", 0))
	sd["duration_pending_start"] = true


func _tick_npc_depthsveil(sd: Dictionary) -> void:
	if not sd["active"]:
		return
	if sd["duration_pending_start"]:
		sd["duration_pending_start"] = false
		return
	sd["turns_remaining"] -= 1
	if sd["turns_remaining"] <= 0:
		_end_npc_depthsveil(sd)


func _end_npc_depthsveil(sd: Dictionary) -> void:
	sd["active"] = false
	sd["bonus_damage"] = 0.0
	sd["turns_remaining"] = 0
	sd["duration_pending_start"] = false


# ------------------------------------------------------------------
# Solara's ultimate, Ambush Strike - mirrors Depthsveil's own shape
# exactly (see the "depthsveil" state dict above and this file's own
# retaliation-loop guard) - invisibility skips enemy retaliation for the
# turn, same as being hidden there already does; the one real difference
# is the bonus itself, a PERCENTAGE of the next Attack's own roll (folded
# in by _run_stage_fight()'s own basic-attack branch, mirroring Might of
# the Deep's own post-roll percentage there) rather than Depthsveil's
# flat pre-roll bonus_damage.
# ------------------------------------------------------------------

func _activate_npc_ambush_strike(ms: Dictionary, level_data: Dictionary) -> void:
	ms["active"] = true
	ms["bonus_damage_pct"] = float(level_data.get("bonus_damage_pct", 0.0))
	ms["turns_remaining"] = int(level_data.get("duration", 0))
	ms["duration_pending_start"] = true


func _tick_npc_ambush_strike(ms: Dictionary) -> void:
	if not ms["active"]:
		return
	if ms["duration_pending_start"]:
		ms["duration_pending_start"] = false
		return
	ms["turns_remaining"] -= 1
	if ms["turns_remaining"] <= 0:
		_end_npc_ambush_strike(ms)


func _end_npc_ambush_strike(ms: Dictionary) -> void:
	ms["active"] = false
	ms["bonus_damage_pct"] = 0.0
	ms["turns_remaining"] = 0
	ms["duration_pending_start"] = false


# ------------------------------------------------------------------
# Lunara's ultimate, Eternal Eclipse - mirrors battle.gd's own _activate_eternal_eclipse()/
# _tick_eternal_eclipse(). Only the "casting turn doesn't count" gate lives here;
# the actual beam-firing happens inline in _run_stage_fight() (see that
# function's own "Eternal Eclipse" block), same shape as the Imperial Guard
# guard-attack block rather than a simple per-turn tick, since a beam
# can kill its target mid-loop and change who's left for the NEXT beam
# that same turn - a plain tick function taking only `ec` has no way to
# report kills/gold back up, and every other kill-crediting block in this
# file already lives inline for exactly that reason.
# ------------------------------------------------------------------

func _activate_npc_eternal_eclipse(ec: Dictionary, level_data: Dictionary) -> void:
	ec["active"] = true
	ec["damage_per_beam"] = float(level_data.get("damage", 0))
	ec["beams_remaining"] = int(level_data.get("beams", 0))


## One beam onto a random living enemy of `living` (spent even with nothing
## to hit) - the casting turn's own beam. Ends the eclipse once its last
## beam has fallen.
func _fire_npc_eternal_eclipse_beam(ec: Dictionary, living: Array) -> void:
	if int(ec["beams_remaining"]) <= 0:
		return
	ec["beams_remaining"] -= 1
	if not living.is_empty():
		_apply_damage_to_enemy(living[randi() % living.size()], float(ec["damage_per_beam"]))
	if int(ec["beams_remaining"]) <= 0:
		_end_npc_eternal_eclipse(ec)


func _end_npc_eternal_eclipse(ec: Dictionary) -> void:
	ec["active"] = false
	ec["damage_per_beam"] = 0.0
	ec["beams_remaining"] = 0


# ------------------------------------------------------------------
# Lunara's Lunar Ricochet - a passive, so like Mark of the Mist/Pull of the Abyss
# above it's never "cast"; it just bounces off the hero's own plain
# Attacks. Mirrors battle.gd's own _get_lunar_ricochet_level_data()/
# _apply_lunar_ricochet_bounces(), simplified for this sim's own "no
# columns" honesty - the nearest `bounces` other living enemies has no
# real distance to sort by here, so it just takes the first `bounces` of
# them in whatever order `living` already has, same "no columns, hit
# everyone (up to a cap this time)" fallback every other AoE skill's own
# sim copy uses.
# ------------------------------------------------------------------

func _get_npc_lunar_ricochet_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "lunar_ricochet")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "lunar_ricochet")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


func _apply_npc_lunar_ricochet_bounces(target: Dictionary, attack_damage: float, level_data: Dictionary, living: Array) -> void:
	var bounce_damage: float = attack_damage * float(level_data.get("bounce_damage_pct", 0.0))
	if bounce_damage <= 0.0:
		return

	var bounces: int = int(level_data.get("bounces", 0))
	if bounces <= 0:
		return

	var bounced_count: int = 0
	for enemy in living:
		if bounced_count >= bounces:
			break
		if is_same(enemy, target):
			continue
		_apply_damage_to_enemy(enemy, bounce_damage)
		bounced_count += 1


# ------------------------------------------------------------------
# Lunara's Moonbound Might - a passive, so like Lunar Ricochet above it's
# never "cast"; a permanent % increase to the hero's own Attack damage,
# folded into _npc_roll_damage() itself via state["moonbound_might_bonus_
# pct"] (set once per attempt in _run_stage_fight(), where hero_id/hero_
# static are in scope - _npc_roll_damage() itself is called from many
# places that don't have them), mirroring battle.gd's own _roll_hero_
# damage()/_roll_enemy_hero_damage() exactly (applied last, scaling the
# whole roll).
# ------------------------------------------------------------------

func _get_npc_moonbound_might_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "moonbound_might")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "moonbound_might")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


# ------------------------------------------------------------------
# Erynd's Thornbind - mirrors battle.gd's _apply_root/
# _tick_thornbind_effects. Root/silence have no real effect in this
# columnless, creeps-never-cast-skills sim (tracked anyway for parity
# with the real fight) - only the damage-over-time actually matters.
# ------------------------------------------------------------------

func _apply_npc_root(target: Dictionary, level_data: Dictionary) -> void:
	target["root_turns_left"] = int(level_data.get("root_turns", 0))
	target["silence_turns_left"] = int(level_data.get("silence_turns", 0))
	target["thornbind_dot_damage"] = float(level_data.get("dot_damage", 0))
	target["thornbind_dot_turns_left"] = int(level_data.get("dot_duration", 0))


func _tick_npc_thornbind_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("root_turns_left", 0) > 0:
			enemy["root_turns_left"] -= 1
		if enemy.get("silence_turns_left", 0) > 0:
			enemy["silence_turns_left"] -= 1

		if enemy.get("thornbind_dot_turns_left", 0) > 0:
			enemy["thornbind_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("thornbind_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)


# ------------------------------------------------------------------
# Nhal's Mark of Stillness/The Hollow Cold - both plain damage-over-
# time, so both mirror _tick_npc_thornbind_effects()'s own DoT half
# exactly, just against their own dedicated per-enemy fields (see
# battle.gd's _resolve_mark_of_stillness_cast()/_resolve_the_hollow_cold_cast() for
# why they're kept separate from Thornbind's own DoT fields).
# ------------------------------------------------------------------

func _tick_npc_mark_of_stillness_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("mark_of_stillness_dot_turns_left", 0) > 0:
			enemy["mark_of_stillness_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("mark_of_stillness_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)


func _tick_npc_the_hollow_cold_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("the_hollow_cold_dot_turns_left", 0) > 0:
			enemy["the_hollow_cold_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("the_hollow_cold_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)


## Ticks Return to the Void's damage-over-time down by one turn for every enemy
## currently carrying it, then - if it survived that hit - checks its
## execute threshold: an enemy whose current_hp has dropped to or below
## execute_pct of its own max HP dies outright, regardless of how much
## literal HP it has left, mirroring battle.gd's own _tick_return_to_the_void_
## effects(). Setting current_hp to 0 is enough to register as a kill
## here - _collect_npc_kills() (called right after this, in
## _run_stage_fight()'s own top-of-turn block) credits XP/gold off
## current_hp <= 0 by index, so no separate kill helper is needed the
## way battle.gd's own _kill_enemy() is.
func _tick_npc_return_to_the_void_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("return_to_the_void_dot_turns_left", 0) <= 0:
			continue
		if enemy.get("current_hp", 0) <= 0:
			continue

		enemy["return_to_the_void_dot_turns_left"] -= 1
		var dot_damage: float = float(enemy.get("return_to_the_void_dot_damage", 0))
		if dot_damage > 0.0:
			_apply_damage_to_enemy(enemy, dot_damage)

		if enemy.get("current_hp", 0) > 0:
			var execute_pct: float = float(enemy.get("return_to_the_void_execute_pct", 0.0))
			var max_hp: float = float(enemy["static"].get("hp", 1))
			if execute_pct > 0.0 and enemy["current_hp"] <= max_hp * execute_pct:
				enemy["current_hp"] = 0.0

		if enemy.get("return_to_the_void_dot_turns_left", 0) <= 0:
			enemy["return_to_the_void_execute_pct"] = 0.0


# ------------------------------------------------------------------
# The Primordial Hunger's Frostbound Fangs - mirrors battle.gd's own
# _activate_frostbound_fangs()/_apply_frostbound_fangs_attack()/
# _tick_frostbound_fangs()/_end_frostbound_fangs().
# _apply_npc_frostbound_fangs_attack() is called
# from _run_stage_fight()'s own basic-attack branch, right after the
# attack lands, the same way _maybe_consume_npc_pull_of_the_abyss_stack()'s
# result is used there.
# ------------------------------------------------------------------

func _activate_npc_frostbound_fangs(ab: Dictionary, level_data: Dictionary) -> void:
	ab["active"] = true
	ab["bonus_damage"] = float(level_data.get("bonus_damage", 0))
	ab["bonus_range"] = int(level_data.get("bonus_range", 0))
	ab["attacks_remaining"] = int(level_data.get("attacks", 0))
	ab["turns_remaining"] = int(level_data.get("duration", 0))
	ab["duration_pending_start"] = true


func _apply_npc_frostbound_fangs_attack(ab: Dictionary) -> void:
	if not ab["active"] or ab["attacks_remaining"] <= 0:
		return
	ab["attacks_remaining"] -= 1
	if ab["attacks_remaining"] <= 0:
		_end_npc_frostbound_fangs(ab)


func _tick_npc_frostbound_fangs(ab: Dictionary) -> void:
	if not ab["active"]:
		return
	if ab["duration_pending_start"]:
		ab["duration_pending_start"] = false
		return
	ab["turns_remaining"] -= 1
	if ab["turns_remaining"] <= 0:
		_end_npc_frostbound_fangs(ab)


func _end_npc_frostbound_fangs(ab: Dictionary) -> void:
	ab["active"] = false
	ab["bonus_damage"] = 0.0
	ab["bonus_range"] = 0
	ab["attacks_remaining"] = 0
	ab["turns_remaining"] = 0
	ab["duration_pending_start"] = false


# ------------------------------------------------------------------
# The Primordial Hunger's The Test of Time - mirrors battle.gd's own
# _activate_the_test_of_time()/_dispel_all_hero_effects()/
# _tick_the_test_of_time()/_end_the_test_of_time(). Damage immunity and
# the move/attack lockout are both enforced directly in _run_stage_fight() (the
# retaliation loop's own guard, and the basic-attack branch's own
# early-out) rather than here, the same split battle.gd uses between
# this section and _deal_fixed_damage_to_enemy()/_enemy_hero_turn().
# ------------------------------------------------------------------

func _activate_npc_the_test_of_time(ce: Dictionary, level_data: Dictionary) -> void:
	ce["active"] = true
	ce["heal_per_turn"] = float(level_data.get("heal", 0))
	ce["turns_remaining"] = int(level_data.get("duration", 0))
	ce["duration_pending_start"] = true


## Ticks The Test of Time's duration down once per turn, healing the hero
## for its own heal_per_turn on every tick that counts against the
## duration - mirrors battle.gd's own _tick_the_test_of_time(). Called from
## _run_stage_fight() right after `effective_max_hp` is computed for the
## turn (needed to clamp the heal), returning the hero's updated
## current_hp the same way _apply_reduced_damage_to_npc() does.
func _tick_npc_the_test_of_time(ce: Dictionary, current_hp: float, effective_max_hp: float) -> float:
	if not ce["active"]:
		return current_hp
	if ce["duration_pending_start"]:
		ce["duration_pending_start"] = false
		return current_hp

	current_hp = minf(effective_max_hp, current_hp + ce["heal_per_turn"])
	ce["turns_remaining"] -= 1
	if ce["turns_remaining"] <= 0:
		_end_npc_the_test_of_time(ce)
	return current_hp


func _end_npc_the_test_of_time(ce: Dictionary) -> void:
	ce["active"] = false
	ce["heal_per_turn"] = 0.0
	ce["turns_remaining"] = 0
	ce["duration_pending_start"] = false


## Dispels every other self-buff currently active on the hero, right
## before The Test of Time establishes its own state - the simulation's own
## mirror of battle.gd's _dispel_all_hero_effects()/_dispel_all_enemy_
## hero_effects(). Simplified versus both of those: this sim has no
## concept of a debuff landing ON the simulated hero in the first place
## (creeps only ever deal flat retaliation damage here - see
## _run_stage_fight()'s own retaliation loop), so there's nothing
## harmful to clear, only these seven self-buffs.
func _dispel_all_npc_effects(state: Dictionary) -> void:
	if state["frostbound_fangs"]["active"]:
		_end_npc_frostbound_fangs(state["frostbound_fangs"])
	if state["leeching_hunger"]["active"]:
		_end_npc_leeching_hunger(state["leeching_hunger"])
	if state["depthsveil"]["active"]:
		_end_npc_depthsveil(state["depthsveil"])
	if state["wildbond"]["active"]:
		_end_npc_wildbond(state["wildbond"])
	if state["beast_of_the_elderwild"]["active"]:
		_end_npc_beast_of_the_elderwild(state["beast_of_the_elderwild"])
	if state["veil_of_the_forgotten"]["active"]:
		_end_npc_veil_of_the_forgotten(state["veil_of_the_forgotten"], false, [])
	if state["the_mist_remembers"]["active"]:
		_end_npc_the_mist_remembers(state["the_mist_remembers"])


# ------------------------------------------------------------------
# Frost Daughter's Winter's Grip - mirrors _tick_npc_mark_of_stillness_effects()'/
# _tick_npc_the_hollow_cold_effects()'s own DoT tick exactly, just against
# Winter's Grip's own dedicated per-enemy fields (see battle.gd's
# _resolve_winters_grip_cast() for why it's kept separate from every other
# skill's own DoT fields). The stun itself needs no separate tick here -
# it shares stun_turns_left, the same generic per-enemy field Barbed Lunge's/
# Drowned Surge's own stun already decrements in _run_stage_fight()'s own
# retaliation loop.
# ------------------------------------------------------------------

func _tick_npc_winters_grip_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("winters_grip_dot_turns_left", 0) > 0:
			enemy["winters_grip_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("winters_grip_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)


# ------------------------------------------------------------------
# Frost Daughter's ultimate, The Frost Tempest - mirrors battle.gd's own
# _activate_frost_tempest()/_tick_frost_tempest()/_end_freezing_
# field(). No columns to check radius against here - same "no columns,
# hit everyone" fallback The Hollow Cold's own sim copy already uses (see
# this file's own KNOWN_ACTIVE_SKILL_IDS header comment), so every tick
# that counts against the duration hits every still-living enemy, not
# just whichever ones would really be within radius of the hero's own
# position in a real fight.
# ------------------------------------------------------------------

func _activate_npc_frost_tempest(ff: Dictionary, level_data: Dictionary) -> void:
	ff["active"] = true
	ff["damage_per_turn"] = float(level_data.get("damage", 0))
	ff["turns_remaining"] = int(level_data.get("duration", 0))
	ff["duration_pending_start"] = true


func _tick_npc_frost_tempest(ff: Dictionary, enemies: Array) -> void:
	if not ff["active"]:
		return
	if ff["duration_pending_start"]:
		ff["duration_pending_start"] = false
		return

	var damage: float = float(ff["damage_per_turn"])
	if damage > 0.0:
		for enemy in enemies:
			if enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, damage)

	ff["turns_remaining"] -= 1
	if ff["turns_remaining"] <= 0:
		_end_npc_frost_tempest(ff)


func _end_npc_frost_tempest(ff: Dictionary) -> void:
	ff["active"] = false
	ff["damage_per_turn"] = 0.0
	ff["turns_remaining"] = 0
	ff["duration_pending_start"] = false


# ------------------------------------------------------------------
# Skarn's Bestial Rage - mirrors battle.gd's own _activate_bestial_rage()/_tick_
# bestial_rage()/_end_bestial_rage(): a flat bonus_damage added to
# _npc_roll_damage()/_npc_estimate_damage() for the duration, same spot
# Frostbound Fangs'/Beast of the Elderwild's own bonus_damage already occupy there.
# ------------------------------------------------------------------

func _activate_npc_bestial_rage(tt: Dictionary, level_data: Dictionary) -> void:
	tt["active"] = true
	tt["bonus_damage"] = float(level_data.get("bonus_damage", 0))
	tt["turns_remaining"] = int(level_data.get("duration", 0))
	tt["duration_pending_start"] = true


func _tick_npc_bestial_rage(tt: Dictionary) -> void:
	if not tt["active"]:
		return
	if tt["duration_pending_start"]:
		tt["duration_pending_start"] = false
		return
	tt["turns_remaining"] -= 1
	if tt["turns_remaining"] <= 0:
		_end_npc_bestial_rage(tt)


func _end_npc_bestial_rage(tt: Dictionary) -> void:
	tt["active"] = false
	tt["bonus_damage"] = 0.0
	tt["turns_remaining"] = 0
	tt["duration_pending_start"] = false


# ------------------------------------------------------------------
# The Rootmother's Rootveil - mirrors battle.gd's own
# _activate_rootveil()/_tick_rootveil()/_end_rootveil(),
# and this file's own _activate_npc_depthsveil()/_tick_npc_shadow_
# dance()/_end_npc_depthsveil() (functionally the same invisibility -
# see this file's own retaliation-loop guard and the Attack branch's own
# "attacking_from_rootveil" case in _run_stage_fight()).
# ------------------------------------------------------------------

func _activate_npc_rootveil(ng: Dictionary, level_data: Dictionary) -> void:
	ng["active"] = true
	ng["root_turns"] = int(level_data.get("root_turns", 0))
	ng["turns_remaining"] = int(level_data.get("duration", 0))
	ng["duration_pending_start"] = true


func _tick_npc_rootveil(ng: Dictionary) -> void:
	if not ng["active"]:
		return
	if ng["duration_pending_start"]:
		ng["duration_pending_start"] = false
		return
	ng["turns_remaining"] -= 1
	if ng["turns_remaining"] <= 0:
		_end_npc_rootveil(ng)


func _end_npc_rootveil(ng: Dictionary) -> void:
	ng["active"] = false
	ng["root_turns"] = 0
	ng["turns_remaining"] = 0
	ng["duration_pending_start"] = false


# ------------------------------------------------------------------
# The Rootmother's Woven Flesh - mirrors battle.gd's own _activate_
# woven_flesh()/_tick_woven_flesh()/_end_woven_flesh(): bonus_armor
# folds into _npc_effective_armor() (the same slot Wildbond's own
# bonus armor already shares there), bonus_hp_regen heals the hero every
# tick. Unlike the player's own copy, there's no baseline passive regen
# in this sim to stack on top of (see KNOWN_ACTIVE_SKILL_IDS's own
# comment on Frostborn for why - nothing here regenerates HP/mana on
# its own beyond NEW_SIM_HP_RESTORE_PCT/NEW_SIM_MANA_RESTORE_PCT at the
# start of a fresh attempt), so this is simply its own full heal amount,
# same "no benefit invented that doesn't already exist" rule.
# ------------------------------------------------------------------

func _activate_npc_woven_flesh(la: Dictionary, level_data: Dictionary) -> void:
	la["active"] = true
	la["bonus_armor"] = float(level_data.get("bonus_armor", 0))
	la["bonus_hp_regen"] = float(level_data.get("bonus_hp_regen", 0))
	la["bonus_hp_regen_pct"] = float(level_data.get("bonus_hp_regen_pct", 0.0))
	la["turns_remaining"] = int(level_data.get("duration", 0))
	la["duration_pending_start"] = true


func _tick_npc_woven_flesh(la: Dictionary, current_hp: float, effective_max_hp: float) -> float:
	if not la["active"]:
		return current_hp
	if la["duration_pending_start"]:
		la["duration_pending_start"] = false
		return current_hp

	current_hp = minf(effective_max_hp, current_hp + float(la["bonus_hp_regen"]) + float(la.get("bonus_hp_regen_pct", 0.0)) * effective_max_hp)
	la["turns_remaining"] -= 1
	if la["turns_remaining"] <= 0:
		_end_npc_woven_flesh(la)
	return current_hp


func _end_npc_woven_flesh(la: Dictionary) -> void:
	la["active"] = false
	la["bonus_armor"] = 0.0
	la["bonus_hp_regen"] = 0.0
	la["turns_remaining"] = 0
	la["duration_pending_start"] = false


# ------------------------------------------------------------------
# The Rootmother's Sanguine Bloom - mirrors _tick_npc_mark_of_stillness_effects()'/
# _tick_npc_winters_grip_effects()'s own DoT tick, just against Sanguine
# Bloom's own dedicated per-enemy fields, PLUS - unlike every other DoT
# in this file - healing the CASTER (this hero) back for the same
# amount each tick, mirroring battle.gd's own _tick_enemy_turn_start_
# effects()'s "sanguine_bloom" case (which heals whichever hero cast it, not
# the target). Takes/returns current_hp the same way _tick_npc_the_test_of_time()/_tick_npc_woven_flesh() do, since it can change it.
# ------------------------------------------------------------------

func _tick_npc_sanguine_bloom_effects(enemies: Array, current_hp: float, effective_max_hp: float) -> float:
	for enemy in enemies:
		if enemy.get("sanguine_bloom_dot_turns_left", 0) > 0:
			enemy["sanguine_bloom_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("sanguine_bloom_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)
			var heal_amount: float = float(enemy.get("sanguine_bloom_heal_per_turn", 0))
			if heal_amount > 0.0:
				current_hp = minf(effective_max_hp, current_hp + heal_amount)
	return current_hp


# ------------------------------------------------------------------
# The Rootmother's ultimate, Mother's Grasp - mirrors _tick_npc_return_to_the_void_
# effects()'s own DoT tick (minus its execute check), just against
# Mother's Grasp's own dedicated per-enemy fields. The root itself needs no
# separate tick here - it shares root_turns_left, the same generic
# per-enemy field Thornbind's own root already decrements in _tick_npc_
# thornbind_effects().
# ------------------------------------------------------------------

func _tick_npc_mothers_grasp_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("mothers_grasp_dot_turns_left", 0) > 0:
			enemy["mothers_grasp_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("mothers_grasp_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)


# ------------------------------------------------------------------
# Cinder's ultimate, Cinderbomb - mirrors battle.gd's own _cinderbomb
# field/_resolve_cinderbomb_cast()/_tick_cinderbomb()/_despawn_cinderbomb(),
# simplified the same way Frost Daughter's own The Frost Tempest sim copy
# is: no fixed position to plant at here (no columns at all - see
# KNOWN_ACTIVE_SKILL_IDS's own comment above), so every tick that counts
# against the duration hits every still-living enemy instead of just
# whichever ones would really be within radius of wherever it landed.
# ------------------------------------------------------------------

func _activate_npc_cinderbomb(ck: Dictionary, level_data: Dictionary) -> void:
	ck["active"] = true
	ck["damage_per_turn"] = float(level_data.get("damage_per_turn", 0))
	ck["turns_remaining"] = int(level_data.get("duration", 0))
	ck["duration_pending_start"] = true


func _tick_npc_cinderbomb(ck: Dictionary, enemies: Array) -> void:
	if not ck["active"]:
		return
	if ck["duration_pending_start"]:
		ck["duration_pending_start"] = false
		return

	var damage: float = float(ck["damage_per_turn"])
	if damage > 0.0:
		for enemy in enemies:
			if enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, damage)

	ck["turns_remaining"] -= 1
	if ck["turns_remaining"] <= 0:
		_end_npc_cinderbomb(ck)


func _end_npc_cinderbomb(ck: Dictionary) -> void:
	ck["active"] = false
	ck["damage_per_turn"] = 0.0
	ck["turns_remaining"] = 0
	ck["duration_pending_start"] = false


# ------------------------------------------------------------------
# Cinder's Kindled Resolve (passive) - mirrors battle.gd's own
# _kindled_resolve_stack_turns/_get_kindled_resolve_level_data()/
# _apply_kindled_resolve_stack()/_tick_kindled_resolve_stacks()/
# _apply_kindled_resolve_regen(). `_npc_kindled_resolve_bonus_armor()` is
# read at the
# single _npc_effective_armor() call site in _run_stage_fight()'s own
# retaliation loop instead of folded into that shared helper itself,
# since (unlike _npc_effective_armor(base_armor, state)) it needs
# hero_id/hero_static to look its own skill level up with - the same
# reasoning _npc_kindled_resolve_bonus_armor()'s own single caller
# already follows.
# ------------------------------------------------------------------

func _get_npc_kindled_resolve_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "kindled_resolve")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "kindled_resolve")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


func _npc_kindled_resolve_bonus_armor(hero_id: String, hero_static: Dictionary, state: Dictionary) -> float:
	var stack_turns: Array = state["kindled_resolve"]["stack_turns"]
	if stack_turns.is_empty():
		return 0.0
	var level_data: Dictionary = _get_npc_kindled_resolve_level_data(hero_id, hero_static)
	if level_data.is_empty():
		return 0.0
	return stack_turns.size() * float(level_data.get("bonus_armor_per_stack", 0.0))


# ------------------------------------------------------------------
# The Last Empress's passive, Empress's Will - mirrors battle.gd's own
# _get_enemy_empress_will_level_data(). Never a scored candidate of its own
# (see KNOWN_ACTIVE_SKILL_IDS's own comment above) - its bonuses only
# ever reach Imperial Guard/Luring Gaze/a plain Attack through
# _build_npc_ai_context()'s own "empress_will_*" fields.
# ------------------------------------------------------------------

func _get_npc_empress_will_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "empress's_will")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "empress's_will")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


# ------------------------------------------------------------------
# The Last Empress's Imperial Guard - simulated as a pure extra periodic damage
# source rather than real decoy units (see KNOWN_ACTIVE_SKILL_IDS's own
# comment above for why), mirroring the Elderwild Companion's own "no columns,
# always hit the lowest-HP enemy" sim copy. `damage_pct`/`guard_count`
# are stored rather than a pre-multiplied damage figure so the actual hit
# can still be freshly rolled (_npc_roll_damage()) each time it fires,
# same "own roll per hit, never a cached number" idiom the rest of this
# file's own damage sources already follow.
# ------------------------------------------------------------------

func _activate_npc_imperial_guard(mi: Dictionary, level_data: Dictionary, empress_will_level_data: Dictionary) -> void:
	mi["active"] = true
	mi["guard_count"] = int(level_data.get("guards", 0)) + int(empress_will_level_data.get("extra_guard", 0))
	mi["damage_pct"] = float(level_data.get("damage_pct", 0.0)) + float(empress_will_level_data.get("guardians_damage_bonus_pct", 0.0))
	mi["turns_remaining"] = int(level_data.get("duration", 0)) + int(empress_will_level_data.get("guard_duration_bonus", 0))
	mi["duration_pending_start"] = true


func _tick_npc_imperial_guard(mi: Dictionary) -> void:
	if not mi["active"]:
		return
	if mi["duration_pending_start"]:
		mi["duration_pending_start"] = false
		return
	mi["turns_remaining"] -= 1
	if mi["turns_remaining"] <= 0:
		_end_npc_imperial_guard(mi)


func _end_npc_imperial_guard(mi: Dictionary) -> void:
	mi["active"] = false
	mi["guard_count"] = 0
	mi["damage_pct"] = 0.0
	mi["turns_remaining"] = 0
	mi["duration_pending_start"] = false


## Called from _run_stage_fight()'s own retaliation loop every time a
## hit actually lands on the hero. Adds one stack with this level's own
## full duration; if that would exceed max_stacks, the oldest stack
## (soonest to expire) is dropped first so the count never exceeds the
## cap. A no-op while the skill isn't learned.
func _apply_npc_kindled_resolve_stack(state: Dictionary, hero_id: String, hero_static: Dictionary) -> void:
	var level_data: Dictionary = _get_npc_kindled_resolve_level_data(hero_id, hero_static)
	if level_data.is_empty():
		return

	var stack_turns: Array = state["stack_turns"]
	var max_stacks: int = int(level_data.get("max_stacks", 0))
	if stack_turns.size() >= max_stacks:
		stack_turns.pop_front()
	stack_turns.append(int(level_data.get("duration", 0)))


## Ticks every active stack's own remaining-turns counter down by one,
## once per turn, dropping any that reach zero - independently of each
## other, same as battle.gd's own _tick_kindled_resolve_stacks() - then
## heals current_hp for this level's own bonus_hp_regen_per_stack times
## however many stacks are STILL up after that. Takes/returns current_hp
## the same way _tick_npc_the_test_of_time()/_tick_npc_woven_flesh() do.
func _tick_npc_kindled_resolve(state: Dictionary, hero_id: String, hero_static: Dictionary, current_hp: float, effective_max_hp: float) -> float:
	var stack_turns: Array = state["stack_turns"]
	for i in range(stack_turns.size()):
		stack_turns[i] -= 1
	state["stack_turns"] = stack_turns.filter(func(turns_left): return turns_left > 0)

	if state["stack_turns"].is_empty():
		return current_hp

	var level_data: Dictionary = _get_npc_kindled_resolve_level_data(hero_id, hero_static)
	if level_data.is_empty():
		return current_hp

	var heal_amount: float = state["stack_turns"].size() * float(level_data.get("bonus_hp_regen_per_stack", 0.0))
	return minf(effective_max_hp, current_hp + heal_amount)


# ------------------------------------------------------------------
# Raze's Three Cheers - mirrors _tick_npc_winters_grip_effects()'s own
# DoT tick shape, just against the armor_reduction/armor_reduction_
# turns_left fields this file's own "three_cheers" case in _cast_skill()
# writes (see _apply_damage_to_enemy()'s own docstring for where the
# reduction itself is actually read). No damage of its own to deal here
# - just a plain countdown, zeroing the reduction once it runs out.
# ------------------------------------------------------------------

func _tick_npc_armor_reduction_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("armor_reduction_turns_left", 0) > 0:
			enemy["armor_reduction_turns_left"] -= 1
			if enemy.get("armor_reduction_turns_left", 0) <= 0:
				enemy["armor_reduction"] = 0.0
				enemy["deathlight_lure_bonus_pct"] = 0.0


# ------------------------------------------------------------------
# Raze's ultimate, Kiss the Wastes - mirrors battle.gd's own
# _fire_kiss_the_wastes_shot()/_fire_enemy_kiss_the_wastes_shot(). The
# channel's own turn-by-turn lockout lives in _run_stage_fight()'s own
# action-decision chain (its own "kiss_the_wastes" branch) rather than a
# dedicated tick function here, mirroring The Test of Time's own "pass"
# branch there - this only fires a single shot, called from both the
# INITIAL cast (this file's own "kiss_the_wastes" case in _cast_skill())
# and every automatic follow-up.
# ------------------------------------------------------------------

## Fires one shot at whichever living enemy is currently lowest-HP (this
## sim's own standing convention for "the target" - see _lowest_hp_
## enemy()) - there's no "marked enemy"/"last known column" concept to
## track here (no columns at all), so a target that dies mid-channel is
## simply replaced by a fresh lowest-HP pick on the next shot, rather
## than tracking a frozen position the way battle.gd's own real-fight
## copy needs to for a creep that can die and leave a corpse behind.
## Splash ("every OTHER enemy exactly 1 column away from the impact
## column") has no columns to measure here either, so it falls back to
## hitting every OTHER living enemy for splash_damage instead - the same
## "no columns, hit everyone ELSE" fallback Drowned Surge's own level-4 splash
## and Maddening Roar's own splash already use.
func _fire_npc_kiss_the_wastes_shot(level_data: Dictionary, living: Array) -> void:
	if living.is_empty():
		return

	var target: Dictionary = _lowest_hp_enemy(living)
	_apply_damage_to_enemy(target, float(level_data.get("main_damage", 0)))
	if target.get("current_hp", 0) > 0:
		var burn_per_turn: float = float(level_data.get("burn_per_turn", 0))
		if burn_per_turn > 0.0:
			target["kiss_burn_dot_damage"] = burn_per_turn
			target["kiss_burn_dot_turns_left"] = int(level_data.get("burn_duration", 0))

	var splash_damage: float = float(level_data.get("splash_damage", 0))
	if splash_damage > 0.0:
		for enemy in living:
			if is_same(enemy, target):
				continue
			_apply_damage_to_enemy(enemy, splash_damage)


## Ticks Kiss the Wastes' burn DoT down by one turn for every enemy
## currently carrying it, dealing that turn's damage - same shape as
## every other single-field DoT tick in this file (see _tick_npc_
## winters_grip_effects()'s own).
func _tick_npc_kiss_burn_effects(enemies: Array) -> void:
	for enemy in enemies:
		if enemy.get("kiss_burn_dot_turns_left", 0) > 0:
			enemy["kiss_burn_dot_turns_left"] -= 1
			var dot_damage: float = float(enemy.get("kiss_burn_dot_damage", 0))
			if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
				_apply_damage_to_enemy(enemy, dot_damage)


# ------------------------------------------------------------------
# Erynd's Wildbond - mirrors battle.gd's _activate_wildbond/
# _tick_wildbond/_end_wildbond/_apply_wildbond_lifesteal.
# ------------------------------------------------------------------

func _activate_npc_wildbond(sl: Dictionary, level_data: Dictionary) -> void:
	sl["active"] = true
	sl["lifesteal_pct"] = float(level_data.get("lifesteal_pct", 0.0))
	sl["bonus_armor"] = float(level_data.get("bonus_armor", 0))
	sl["turns_remaining"] = int(level_data.get("duration", 0))
	sl["duration_pending_start"] = true


func _tick_npc_wildbond(sl: Dictionary) -> void:
	if not sl["active"]:
		return
	if sl["duration_pending_start"]:
		sl["duration_pending_start"] = false
		return
	sl["turns_remaining"] -= 1
	if sl["turns_remaining"] <= 0:
		_end_npc_wildbond(sl)


func _end_npc_wildbond(sl: Dictionary) -> void:
	sl["active"] = false
	sl["lifesteal_pct"] = 0.0
	sl["bonus_armor"] = 0.0
	sl["turns_remaining"] = 0
	sl["duration_pending_start"] = false


## Only ever called for the plain basic-attack branch of the hero's
## turn - like the real fight, skill damage (Abyssal Spasm, Barbed Lunge,
## Thornbind's DoT, the bear's own hits) never triggers lifesteal.
## Returns the HP to heal (already scaled by the damage actually
## dealt), 0.0 while inactive.
func _npc_wildbond_lifesteal(sl: Dictionary, mitigated_attack_damage: float) -> float:
	if not sl["active"] or mitigated_attack_damage <= 0.0:
		return 0.0
	return mitigated_attack_damage * sl["lifesteal_pct"]


# ------------------------------------------------------------------
# Erynd's ultimate, Beast of the Elderwild - mirrors battle.gd's
# _activate_beast_of_the_elderwild/_tick_beast_of_the_elderwild/_end_beast_of_the_elderwild. There's no
# portrait or forced-melee-range concept in this sim (no columns to
# force anything onto), so only the bonus hp/damage carry over.
# ------------------------------------------------------------------

func _activate_npc_beast_of_the_elderwild(tf: Dictionary, level_data: Dictionary, damage_range: String) -> void:
	if tf["active"]:
		_end_npc_beast_of_the_elderwild(tf)
	tf["active"] = true
	tf["bonus_hp"] = float(level_data.get("bonus_hp", 0))
	var range_parts: PackedStringArray = damage_range.split("-")
	var max_damage: float = float(range_parts[1]) if range_parts.size() > 1 else float(range_parts[0])
	tf["bonus_damage"] = float(level_data.get("bonus_damage_pct", 0.0)) * max_damage
	tf["turns_remaining"] = int(level_data.get("duration", 0))
	tf["duration_pending_start"] = true


func _tick_npc_beast_of_the_elderwild(tf: Dictionary) -> void:
	if not tf["active"]:
		return
	if tf["duration_pending_start"]:
		tf["duration_pending_start"] = false
		return
	tf["turns_remaining"] -= 1
	if tf["turns_remaining"] <= 0:
		_end_npc_beast_of_the_elderwild(tf)


func _end_npc_beast_of_the_elderwild(tf: Dictionary) -> void:
	tf["active"] = false
	tf["bonus_hp"] = 0.0
	tf["bonus_damage"] = 0.0
	tf["turns_remaining"] = 0
	tf["duration_pending_start"] = false


# ------------------------------------------------------------------
# Erynd's Blood of the Wild (passive) - mirrors battle.gd's
# _get_blood_of_the_wild_level_data/_update_blood_of_the_wild_state, hysteresis
# and all: switches on once HP drops below 50%, stays on through the
# climb back up until HP reaches 80%, same as the player's own copy.
# ------------------------------------------------------------------

func _get_npc_blood_of_the_wild_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "blood_of_the_wild")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "blood_of_the_wild")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


func _update_npc_blood_of_the_wild_state(hero_id: String, hero_static: Dictionary, sr: Dictionary, current_hp: float, effective_max_hp: float) -> void:
	var level_data: Dictionary = _get_npc_blood_of_the_wild_level_data(hero_id, hero_static)

	if level_data.is_empty():
		sr["active"] = false
	else:
		var hp_pct: float = current_hp / effective_max_hp if effective_max_hp > 0.0 else 0.0
		if sr["active"]:
			if hp_pct >= 0.8:
				sr["active"] = false
		elif hp_pct < 0.5:
			sr["active"] = true

	sr["damage_reduction_pct"] = float(level_data.get("damage_reduction_pct", 0.0)) if sr["active"] else 0.0


# ------------------------------------------------------------------
# Morvael's Veil of the Forgotten - mirrors battle.gd's _activate_veil_of_the_
# forgotten/_tick_veil_of_the_forgotten/_end_veil_of_the_forgotten. Simplification
# versus the real fight: there's no "dispel every negative effect on
# the hero" step here the way the player's own copy has one - a
# simulated hero has no per-self debuff fields to dispel in the first
# place (only the ENEMY side of a fight tracks root/silence/curse
# fields, via _apply_npc_root()/_apply_npc_mark_of_the_mist_stack()),
# so there's nothing for a self-cast shield to clear.
# ------------------------------------------------------------------

func _activate_npc_veil_of_the_forgotten(shield: Dictionary, level_data: Dictionary) -> void:
	shield["active"] = true
	shield["hp"] = float(level_data.get("shield_hp", 0))
	shield["aoe_damage"] = float(level_data.get("aoe_damage", 0))
	shield["turns_remaining"] = int(level_data.get("duration", 0))
	shield["duration_pending_start"] = true


func _tick_npc_veil_of_the_forgotten(shield: Dictionary) -> void:
	if not shield["active"]:
		return
	if shield["duration_pending_start"]:
		shield["duration_pending_start"] = false
		return
	shield["turns_remaining"] -= 1
	if shield["turns_remaining"] <= 0:
		_end_npc_veil_of_the_forgotten(shield, false, [])


## Ends the shield, whether its duration simply ran out (`exploded`
## false) or enough damage drained it to 0 HP (`exploded` true, from
## _apply_reduced_damage_to_npc()) - in which case it deals the cast's
## own aoe_damage to every living enemy, mirroring Abyssal Spasm's own
## "no columns, hit everyone" simplification in this sim (see
## _cast_skill()'s "abyssal_spasm" case).
func _end_npc_veil_of_the_forgotten(shield: Dictionary, exploded: bool, living: Array) -> void:
	var aoe_damage: float = shield["aoe_damage"]

	shield["active"] = false
	shield["hp"] = 0.0
	shield["aoe_damage"] = 0.0
	shield["turns_remaining"] = 0
	shield["duration_pending_start"] = false

	if exploded and aoe_damage > 0.0:
		for enemy in living:
			_apply_damage_to_enemy(enemy, aoe_damage)


# ------------------------------------------------------------------
# Morvael's Mark of the Mist - a passive, so unlike every skill above
# there's no cooldown/mana cost check for it; it just triggers off the
# hero's own plain Attacks (see _run_stage_fight()'s basic-attack
# branch). Per-target progress lives directly on each enemy's own
# Dictionary, the same way Thornbind's root/silence/DoT fields do
# (_apply_npc_root()) - mirrors battle.gd's own
# _apply_mark_of_the_mist_stack()/_tick_mark_of_the_mist_effects().
# ------------------------------------------------------------------

func _get_npc_mark_of_the_mist_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "mark_of_the_mist")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "mark_of_the_mist")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


func _apply_npc_mark_of_the_mist_stack(hero_id: String, hero_static: Dictionary, target: Dictionary, turn_index: int) -> void:
	var level_data: Dictionary = _get_npc_mark_of_the_mist_level_data(hero_id, hero_static)
	if level_data.is_empty() or target.get("current_hp", 0) <= 0 or target.get("curse_active", false):
		return

	target["curse_last_hit_turn"] = turn_index

	var stacks: int = target.get("curse_stacks", 0) + 1
	var hits_to_activate: int = int(level_data.get("hits_to_activate", 1))
	if stacks < hits_to_activate:
		target["curse_stacks"] = stacks
		return

	target["curse_stacks"] = 0
	target["curse_active"] = true
	target["silence_turns_left"] = int(level_data.get("silence_turns", 0))
	target["curse_dot_damage"] = float(level_data.get("dot_damage", 0))
	target["curse_dot_turns_left"] = int(level_data.get("dot_duration", 0))


func _tick_npc_mark_of_the_mist_effects(enemies: Array, turn_index: int) -> void:
	for enemy in enemies:
		if enemy.get("curse_active", false):
			if enemy.get("curse_dot_turns_left", 0) > 0:
				enemy["curse_dot_turns_left"] -= 1
				var dot_damage: float = float(enemy.get("curse_dot_damage", 0))
				if dot_damage > 0.0 and enemy.get("current_hp", 0) > 0:
					_apply_damage_to_enemy(enemy, dot_damage)

			if enemy.get("curse_dot_turns_left", 0) <= 0:
				enemy["curse_active"] = false
				enemy["curse_dot_damage"] = 0.0
		elif enemy.get("curse_stacks", 0) > 0:
			var last_hit_turn: int = int(enemy.get("curse_last_hit_turn", turn_index))
			if turn_index - last_hit_turn >= MARK_OF_THE_MIST_STACK_DECAY_TURNS:
				enemy["curse_stacks"] = 0


# ------------------------------------------------------------------
# Kaelen Varr's Pull of the Abyss - a passive, so like Mark of the Mist above (and
# unlike every skill in KNOWN_ACTIVE_SKILL_IDS) it's never "cast"; it
# just builds off the hero's own plain Attacks - see this file's own
# basic-attack branch in _run_stage_fight(). Mirrors battle.gd's
# _maybe_consume_pull_of_the_abyss_stack()/_apply_pull_of_the_abyss_cleave().
# ------------------------------------------------------------------

func _get_npc_pull_of_the_abyss_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "pull_of_the_abyss")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "pull_of_the_abyss")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


## Called from _run_stage_fight()'s basic-attack branch, right before
## rolling that Attack's damage: counts one more plain Attack toward
## this level's own hits_to_activate - never reset by a turn going by
## without attacking, only by another empowered hit consuming it - and,
## once that threshold is reached, consumes the count and returns this
## level's data for the caller to fold bonus_damage into the roll and
## then cleave with (_apply_npc_pull_of_the_abyss_cleave()). Returns {} (an
## ordinary Attack, no bonus) if the hero hasn't learned Pull of the Abyss or
## hasn't reached the threshold yet.
func _maybe_consume_npc_pull_of_the_abyss_stack(hero_id: String, hero_static: Dictionary, state: Dictionary) -> Dictionary:
	var level_data: Dictionary = _get_npc_pull_of_the_abyss_level_data(hero_id, hero_static)
	if level_data.is_empty():
		return {}

	state["pull_of_the_abyss_attack_count"] += 1
	if state["pull_of_the_abyss_attack_count"] < int(level_data.get("hits_to_activate", 1)):
		return {}

	state["pull_of_the_abyss_attack_count"] = 0
	return level_data


# ------------------------------------------------------------------
# Dreadlure's passive, Might of the Deep - same "count plain Attacks toward
# a threshold, consume them all once reached" idiom as Pull of the Abyss's own
# stack just above. Its knockback has nothing to act on in this
# positionless sim (see KNOWN_ACTIVE_SKILL_IDS's own comment above) -
# only the bonus damage half is applied, by the hero's own basic-attack
# branch in _run_stage_fight(), mirroring Pull of the Abyss's own bonus there.
# ------------------------------------------------------------------

func _get_npc_might_of_the_deep_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "might_of_the_deep")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "might_of_the_deep")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


func _maybe_consume_npc_might_of_the_deep_stack(hero_id: String, hero_static: Dictionary, state: Dictionary) -> Dictionary:
	var level_data: Dictionary = _get_npc_might_of_the_deep_level_data(hero_id, hero_static)
	if level_data.is_empty():
		return {}

	state["might_of_the_deep_attack_count"] += 1
	if state["might_of_the_deep_attack_count"] < int(level_data.get("attacks_required", 1)):
		return {}

	state["might_of_the_deep_attack_count"] = 0
	return level_data


## Pull of the Abyss's cleave, positionless-sim style: no columns here to
## measure cleave_columns against `target`'s own, so - same as Dark
## Pact's and Veil of the Forgotten's own AoE in this sim - it falls back to
## hitting every OTHER living enemy, each for cleave_damage_pct of
## `attack_damage` (the same raw, pre-mitigation roll `target` was just
## hit with, bonus damage already folded in by the caller), still
## mitigated by ITS OWN armor via _apply_damage_to_enemy().
func _apply_npc_pull_of_the_abyss_cleave(target: Dictionary, attack_damage: float, level_data: Dictionary, living: Array) -> void:
	var cleave_damage: float = attack_damage * float(level_data.get("cleave_damage_pct", 0.0))
	if cleave_damage <= 0.0:
		return

	for enemy in living:
		if is_same(enemy, target):
			continue
		_apply_damage_to_enemy(enemy, cleave_damage)


# ------------------------------------------------------------------
# Morvael's The Mist Remembers - mirrors battle.gd's
# _maybe_auto_activate_the_mist_remembers()/_tick_the_mist_remembers()/
# _end_the_mist_remembers(). Like the player's own copy, nothing "casts"
# this - the only entry point is _apply_reduced_damage_to_npc() below
# noticing the hero's HP has crossed this level's threshold.
# ------------------------------------------------------------------

func _get_npc_the_mist_remembers_level_data(hero_id: String, hero_static: Dictionary) -> Dictionary:
	var level: int = PlayerManager.get_npc_skill_level(hero_id, "the_mist_remembers")
	if level <= 0:
		return {}
	var skill: Dictionary = _find_skill(hero_static, "the_mist_remembers")
	if skill.is_empty():
		return {}
	return GameManager.get_skill_level_data(skill, level)


func _maybe_auto_activate_npc_the_mist_remembers(hero_id: String, hero_static: Dictionary, state: Dictionary, current_hp: float, effective_max_hp: float, cooldowns: Dictionary) -> void:
	var bt: Dictionary = state["the_mist_remembers"]
	if bt["active"] or cooldowns.get("the_mist_remembers", 0) > 0:
		return

	var level_data: Dictionary = _get_npc_the_mist_remembers_level_data(hero_id, hero_static)
	if level_data.is_empty() or effective_max_hp <= 0.0:
		return

	var hp_pct: float = current_hp / effective_max_hp
	if hp_pct > float(level_data.get("auto_activate_hp_pct", 0.3)):
		return

	bt["active"] = true
	bt["heal_conversion_pct"] = float(level_data.get("heal_conversion_pct", 1.0))
	bt["turns_remaining"] = int(level_data.get("duration", 0))
	bt["duration_pending_start"] = true

	# Rides along in the same generic cooldowns dict every KNOWN_ACTIVE_
	# SKILL_IDS entry uses (see _run_stage_fight()'s per-turn tick loop
	# at its top) even though "the_mist_remembers" itself is never a pick-
	# able skill - exactly mirroring how battle.gd's own auto-activate
	# starts a normal entry in _skill_cooldowns/_enemy_skill_cooldowns.
	cooldowns["the_mist_remembers"] = int(level_data.get("cooldown", 0))
	# Re-applied in full once it ends (see _tick_npc_the_mist_remembers()),
	# matching battle.gd's _end_the_mist_remembers().
	bt["cooldown"] = int(level_data.get("cooldown", 0))


func _tick_npc_the_mist_remembers(bt: Dictionary, cooldowns: Dictionary) -> void:
	if not bt["active"]:
		return
	if bt["duration_pending_start"]:
		bt["duration_pending_start"] = false
		return
	bt["turns_remaining"] -= 1
	if bt["turns_remaining"] <= 0:
		_end_npc_the_mist_remembers(bt)
		cooldowns["the_mist_remembers"] = int(bt.get("cooldown", 0))


func _end_npc_the_mist_remembers(bt: Dictionary) -> void:
	bt["active"] = false
	bt["heal_conversion_pct"] = 0.0
	bt["turns_remaining"] = 0
	bt["duration_pending_start"] = false


## Applies `reduced` retaliation damage (already mitigated by armor/
## Blood of the Wild) to the simulated hero's own current_hp, redirecting it
## through The Mist Remembers (converts to a heal) or Veil of the Forgotten
## (absorbs into its own HP pool, exploding onto every living enemy if
## that breaks it) first - mirrors battle.gd's own apply_damage(), just
## reading/writing `state` instead of instance variables and returning
## the hero's updated current_hp instead of mutating it in place.
func _apply_reduced_damage_to_npc(hero_id: String, hero_static: Dictionary, state: Dictionary, cooldowns: Dictionary, current_hp: float, effective_max_hp: float, reduced: float, living: Array) -> float:
	var bt: Dictionary = state["the_mist_remembers"]
	if bt["active"]:
		return minf(effective_max_hp, current_hp + reduced * bt["heal_conversion_pct"])

	var shield: Dictionary = state["veil_of_the_forgotten"]
	if shield["active"]:
		var absorbed: float = minf(reduced, shield["hp"])
		shield["hp"] -= absorbed
		var new_hp: float = current_hp - (reduced - absorbed)
		if shield["hp"] <= 0.0:
			_end_npc_veil_of_the_forgotten(shield, true, living)
		if new_hp > 0.0:
			_maybe_auto_activate_npc_the_mist_remembers(hero_id, hero_static, state, new_hp, effective_max_hp, cooldowns)
		return new_hp

	var new_hp: float = current_hp - reduced
	if new_hp > 0.0:
		_maybe_auto_activate_npc_the_mist_remembers(hero_id, hero_static, state, new_hp, effective_max_hp, cooldowns)
	return new_hp


# ------------------------------------------------------------------
# Shared combat-math helpers that fold every active buff's bonus in.
# ------------------------------------------------------------------

## Base max HP plus Beast of the Elderwild's bonus
## hp while it is active - mirrors battle.gd's _hero_max_hp().
func _npc_effective_max_hp(max_hp: float, state: Dictionary) -> float:
	return max_hp + state["beast_of_the_elderwild"]["bonus_hp"]


## Base armor plus Wildbond's
## flat bonus while it is active - mirrors battle.gd's _hero_armor().
func _npc_effective_armor(base_armor: float, state: Dictionary) -> float:
	return base_armor + state["wildbond"]["bonus_armor"] + state["woven_flesh"]["bonus_armor"]


## Rolls damage from `damage_range`, adding Beast of the Elderwild's bonus damage while active, and (for the
## single hit that triggers it) Depthsveil's one-shot `extra_bonus` -
## mirrors battle.gd's _roll_hero_damage().
func _npc_roll_damage(damage_range: String, state: Dictionary, extra_bonus: float = 0.0) -> float:
	var parts: PackedStringArray = damage_range.split("-")
	var min_dmg: float = float(parts[0]) if parts.size() > 0 else 0.0
	var max_dmg: float = float(parts[1]) if parts.size() > 1 else min_dmg

	var bonus_damage: float = state["beast_of_the_elderwild"]["bonus_damage"] + state["frostbound_fangs"]["bonus_damage"] + state["bestial_rage"]["bonus_damage"] + extra_bonus
	min_dmg += bonus_damage
	max_dmg += bonus_damage

	# Lunara's Moonbound Might - see this file's own header comment above
	# _get_npc_moonbound_might_level_data() for why this reads state's own
	# cached percentage instead of taking hero_id/hero_static directly.
	# Applied last so it scales the whole roll (base damage plus every
	# flat bonus above), mirroring battle.gd's own _roll_hero_damage().
	var moonbound_might_bonus_pct: float = float(state.get("moonbound_might_bonus_pct", 0.0))
	if moonbound_might_bonus_pct > 0.0:
		min_dmg += min_dmg * moonbound_might_bonus_pct
		max_dmg += max_dmg * moonbound_might_bonus_pct

	return randi_range(int(min_dmg), int(max_dmg))


func _npc_roll_bear_damage(bear: Dictionary) -> float:
	return randi_range(int(bear.get("damage_min", 0)), int(bear.get("damage_max", 0)))


## Scans every enemy for anything that died since the last check
## (tracked by index in `counted_dead`, since dead enemies stay in the
## array here rather than being removed like battle.gd's _enemies)
## and returns the XP/gold it's worth, exactly once per enemy. Called
## after every damage-dealing step in a turn (the hero's action, the
## bear's action, Thornbind's DoT tick) so a kill from any of them is
## credited immediately.
func _collect_npc_kills(enemies: Array, counted_dead: Dictionary) -> Dictionary:
	var xp: float = 0.0
	var gold: int = 0
	for i in range(enemies.size()):
		if enemies[i]["current_hp"] <= 0 and not counted_dead.get(i, false):
			counted_dead[i] = true
			xp += float(enemies[i]["static"].get("XP", 0))
			gold += _roll_gold(str(enemies[i]["static"].get("gold", "0-0")))
	return {"xp": xp, "gold": gold}


func _find_skill(hero_static: Dictionary, skill_id: String) -> Dictionary:
	for skill in hero_static.get("skills", []):
		if skill.get("id", "") == skill_id:
			return skill
	return {}


func _living_enemies(enemies: Array) -> Array:
	var living: Array = []
	for enemy in enemies:
		if enemy["current_hp"] > 0:
			living.append(enemy)
	return living


func _lowest_hp_enemy(living_enemies: Array) -> Dictionary:
	var lowest: Dictionary = living_enemies[0]
	for enemy in living_enemies:
		if enemy["current_hp"] < lowest["current_hp"]:
			lowest = enemy
	return lowest


## Returns the mitigated damage actually dealt, so callers that need it
## (Wildbond's lifesteal, via the hero's basic-attack branch) don't
## have to re-derive it - mirrors battle.gd's _deal_fixed_damage_to_enemy().
func _apply_damage_to_enemy(enemy: Dictionary, amount: float) -> float:
	# Dreadlure's Deathlight Lure boosts every hit THIS specific marked enemy
	# takes from the hero's own attacks/skills, mirroring battle.gd's own
	# _deal_fixed_damage_to_enemy() "is_hero_action" check - every call
	# site of this function already IS the hero's own action (a plain
	# Attack, a DoT from the hero's own skill, the Elderwild Companion's own
	# attack); enemy retaliation against the hero goes through a separate
	# path (_apply_reduced_damage_to_npc()), never this one, so no extra
	# gate is needed here. 0.0 (a no-op) for every enemy nothing has
	# marked.
	var vulnerability_pct: float = float(enemy.get("deathlight_lure_bonus_pct", 0.0))
	if vulnerability_pct > 0.0:
		amount *= (1.0 + vulnerability_pct)

	# Raze's own Three Cheers shreds a runtime "armor_reduction" off
	# whichever enemy it hits (see this file's own "three_cheers" case in
	# _cast_skill()) - a per-instance value, never touching the static
	# template, mirroring battle.gd's own _deal_fixed_damage_to_enemy().
	# 0.0 (a no-op) for every enemy nothing has ever shredded.
	var armor: float = float(enemy["static"].get("armor", 0)) - float(enemy.get("armor_reduction", 0.0))
	var mitigated: float = _apply_armor_reduction(amount, armor)
	enemy["current_hp"] -= mitigated
	return mitigated


func _roll_damage(damage_range: String) -> float:
	var parts: PackedStringArray = damage_range.split("-")
	var min_dmg: float = float(parts[0]) if parts.size() > 0 else 0.0
	var max_dmg: float = float(parts[1]) if parts.size() > 1 else min_dmg
	return randi_range(int(min_dmg), int(max_dmg))


func _roll_gold(gold_range: String) -> int:
	var parts: PackedStringArray = gold_range.split("-")
	var min_gold: int = int(parts[0]) if parts.size() > 0 else 0
	var max_gold: int = int(parts[1]) if parts.size() > 1 else min_gold
	return randi_range(min_gold, max_gold)


## Best-effort reimplementation of a Dota-style diminishing-returns
## armor curve - see the note at the top of this section about
## reconciling this with battle.gd's actual formula in Step 4.
## Exactly matches battle.gd's own _apply_armor_reduction/
## _damage_reduction - verified against the real source rather than
## assumed. Negative armor increases damage taken (via the same
## formula, not a separate branch); the result is clamped to 0 so it
## can never flip a hit into a heal.
func _apply_armor_reduction(damage: float, armor: float) -> float:
	var reduction: float = (0.06 * armor) / (1.0 + 0.06 * armor)
	return maxf(0.0, damage * (1.0 - reduction))

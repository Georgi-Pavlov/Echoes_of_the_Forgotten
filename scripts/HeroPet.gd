class_name HeroPet
extends TextureRect

## A companion that only looks the part: it sits at its hero's feet, with
## no HP, no attack and no way to be targeted - battle.gd's rules never
## see it. A child of the hero's node, so it dims and hides with her for
## free; it breathes through its own CreatureAnimator. When she moves it
## stays behind, and runs after her on the enemies' turn.
##
## Hero data: "pet": {"image": .., "at": Vector2, "height": ..} - `at` is
## where its paws rest as a fraction of the hero art (facing right), and
## `height` its size as a fraction of the hero's.

const NODE_NAME := "HeroPet"
const RUN_DELAY := 0.35
const RUN_TIME := 0.6
const RUN_BOUNDS := 3       # hops on the way

var _at := Vector2(0.7, 1.0)
var _height := 0.3
# How far behind her it still is, in px, and its current hop height.
var _lag := 0.0
var _hop := 0.0
var _run_tween: Tween
# Which side of her it sits on. Changes only when it moves to her, so her
# turning round never makes it jump across.
var _left := false


static func attach(hero_node: TextureRect, pet: Dictionary, profile_id: String) -> void:
	var node := HeroPet.new()
	node.name = NODE_NAME
	node.texture = load(pet["image"])
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_SCALE
	node._at = pet.get("at", node._at)
	node._height = pet.get("height", node._height)
	hero_node.add_child(node)
	node._left = hero_node.flip_h
	node._follow()
	if profile_id != "":
		CreatureAnimator.attach(node, profile_id)


## The hero moved `from_delta_x` px (old minus new): the dog stays where
## it was until catch_up() sends it after her.
static func stay(hero_node: TextureRect, from_delta_x: float) -> void:
	var pet := hero_node.get_node_or_null(NODE_NAME) as HeroPet
	if pet == null:
		return
	if pet._run_tween != null:
		pet._run_tween.kill()
		pet._hop = 0.0
	pet._lag += from_delta_x
	pet._follow()


## Runs back to the hero's feet - called once the enemies take their turn.
static func catch_up(hero_node: TextureRect) -> void:
	var pet := hero_node.get_node_or_null(NODE_NAME) as HeroPet
	if pet == null:
		return
	# she may have turned round: measure from the side it is heading to
	var old_x := pet._seat_x()
	pet._left = hero_node.flip_h
	pet._lag += old_x - pet._seat_x()
	if not is_zero_approx(pet._lag):
		pet._run()


## Straight back to her feet, for a new stage or fight.
static func snap(hero_node: TextureRect) -> void:
	var pet := hero_node.get_node_or_null(NODE_NAME) as HeroPet
	if pet == null:
		return
	if pet._run_tween != null:
		pet._run_tween.kill()
	pet._lag = 0.0
	pet._hop = 0.0
	pet._left = hero_node.flip_h
	pet._follow()


func _run() -> void:
	if _run_tween != null:
		_run_tween.kill()
	_run_tween = create_tween()
	_run_tween.tween_interval(RUN_DELAY)   # she gets there first
	_run_tween.tween_method(_run_step.bind(_lag), 0.0, 1.0, RUN_TIME)


func _run_step(t: float, from: float) -> void:
	_lag = from * (1.0 - t)
	_hop = absf(sin(t * PI * RUN_BOUNDS)) * size.y * 0.18


func _process(_delta: float) -> void:
	_follow()


## Where it sits when it is at her feet, in the hero node's own px.
func _seat_x() -> float:
	var hero := get_parent() as TextureRect
	return (1.0 - _at.x if _left else _at.x) * hero.size.x


func _follow() -> void:
	var hero := get_parent() as TextureRect
	var height := hero.size.y * _height
	size = Vector2(height * texture.get_width() / texture.get_height(), height)
	# while running it faces where it is headed, otherwise its side's way
	var running := _run_tween != null and _run_tween.is_running() and not is_zero_approx(_lag)
	flip_h = _lag > 0.0 if running else _left
	position = Vector2(_seat_x() - size.x / 2.0 + _lag, _at.y * hero.size.y - size.y - _hop)

@tool
class_name PinballBall
extends CharacterBody2D

signal bounced(point: Vector2, normal: Vector2)
signal sound_requested(request: SoundRequest)
signal traveled(start: Vector2, end: Vector2, start_time: float, end_time: float)
signal repositioned

const Motion = preload("res://pinball/motion.gd")
const BallVisual = preload("res://pinball/ball_visual.gd")
const BallOutline = preload("res://pinball/ball_outline.gd")
const MAX_CONTACTS: int = Motion.MAX_CONTACTS
const CONTACT_MARGIN: float = Motion.CONTACT_MARGIN
const SWEEP_SEPARATION: float = Motion.SEPARATION_MARGIN
const ENEMY_MASK: int = 1 << 2

@export_range(6.0, 36.0, 1.5, "suffix:px") var radius: float = 15.0:
	set(value):
		radius = value
		_refresh_shape()
@export var color: Color = Color(0.94, 0.95, 0.96):
	set(value):
		color = value 
		queue_redraw()
@export_range(0.0, 4200.0, 30.0, "suffix:px/s²") var gravity: float = 2100.0
@export_range(300.0, 3600.0, 30.0, "suffix:px/s") var max_speed: float = 1950.0

@export_group("Enemy Hit")
## オンにすると、敵への命中効果を適用してそのまま通過する。
@export var pierces_enemies: bool = false
@export_range(0.0, 100.0, 1.0) var damage: float = 10.0
## 座標の3倍化で衝突速度も3倍になるため、速度あたりのダメージは1/3にする。
@export_range(0.0, 0.033333, 0.000333) var damage_per_speed: float = 0.005 / 3.0
@export_range(0.0, 3000.0, 30.0, "suffix:px/s") var knockback: float = 300.0
@export_range(0.0, 2.0, 0.05) var knockback_per_speed: float = 0.2
@export var hit_sound: SoundCue

@export_group("Appearance")
## Outline color. A gradient trail also uses its first color for the outline.
@export var aura_color: Color = Color.TRANSPARENT:
	set(value):
		aura_color = value
		if _aura_outline != null:
			_aura_outline.tint = value

var boundary: PinballBoundary
var flippers: PinballFlippers
var active: bool = true
var last_contact: Vector2 = Vector2.ZERO
var last_normal: Vector2 = Vector2.ZERO
var _enemy_contacts: Array[Enemy] = []
var _motion := Motion.new(self)
var _physics_time: float = 0.0
var _knockback_expires_at: float = -INF
var _drained_visuals: Array[CanvasItem]

@onready var _collision: CollisionShape2D = $CollisionShape2D
@onready var _sphere: BallVisual = get_node_or_null("Sphere") as BallVisual
@onready var _aura_outline: BallOutline = get_node_or_null("Outline") as BallOutline


static func reflected_velocity(
	incoming: Vector2, normal: Vector2, restitution: float, surface_velocity: Vector2,
) -> Vector2:
	return Motion.reflected_velocity(incoming, normal, restitution, surface_velocity)


func _ready() -> void:
	_motion.native_contact = _resolve_contact
	_motion.contact_recorded = _record_contact
	_motion.trajectory_changed = _on_trajectory_changed
	_refresh_shape()
	if _aura_outline != null:
		_aura_outline.tint = aura_color
	if _sphere != null and not Engine.is_editor_hint():
		traveled.connect(_sphere.record_travel)
		repositioned.connect(_sphere.reset_roll)


func _draw() -> void:
	if active and _sphere == null:
		draw_circle(Vector2.ZERO, radius, color)


func drain() -> void:
	active = false
	if _sphere != null:
		_sphere.set_knockback_active(false)
	# World-space visuals can finish their lifetime while the ball is out of play.
	for child in get_children():
		var visual := child as CanvasItem
		if visual != null and not visual.top_level and visual.visible:
			visual.hide()
			_drained_visuals.append(visual)
	queue_redraw()


func reset_at(point: Vector2, initial_velocity: Vector2 = Vector2.ZERO) -> void:
	global_position = point
	velocity = initial_velocity.limit_length(max_speed)
	active = true
	visible = true
	for visual in _drained_visuals:
		visual.show()
	_drained_visuals.clear()
	queue_redraw()
	last_normal = Vector2.ZERO
	_enemy_contacts.clear()
	_physics_time = 0.0
	_knockback_expires_at = -INF
	_sync_motion()
	_motion.reset()
	force_update_transform()
	reset_physics_interpolation()
	repositioned.emit()


## Seconds between the latest physics state and the displayed state.
func get_interpolation_delay() -> float:
	if not is_physics_interpolated_and_enabled():
		return 0.0
	return get_physics_process_delta_time() * (1.0 - Engine.get_physics_interpolation_fraction())


func step_velocity(current_velocity: Vector2, delta: float) -> Vector2:
	_sync_motion()
	return _motion.step_velocity(current_velocity, delta)


func advance(
	delta: float, swings: Array[PinballFlipper.Swing] = [], enemies: Array[Enemy] = [],
) -> void:
	if not active:
		return
	_release_enemy_contacts(global_position)
	_sync_motion()
	var original_mask := collision_mask
	var solid_mask := solid_collision_mask()
	var hit_enemies := solid_mask != original_mask
	if hit_enemies or traveled.has_connections():
		_motion.segment_traveled = _on_segment_traveled.bind(enemies, hit_enemies)
	if hit_enemies:
		collision_mask = solid_mask
	_motion.advance(delta, swings)
	_motion.segment_traveled = Callable()
	if hit_enemies:
		collision_mask = original_mask
	_physics_time += delta
	if _sphere != null:
		_sphere.finish_step(delta)
		_sphere.set_knockback_active(can_apply_flip_knockback())


func solid_collision_mask() -> int:
	return collision_mask & ~ENEMY_MASK if pierces_enemies else collision_mask


func can_apply_flip_knockback(hit_time: float = 0.0) -> bool:
	return active and _physics_time + hit_time < _knockback_expires_at


func _on_segment_traveled(
	start: Vector2, end: Vector2, enemies: Array[Enemy], hit_enemies: bool,
) -> void:
	if hit_enemies:
		_hit_enemies_along(start, end, enemies)
	if not (end - start).is_zero_approx():
		traveled.emit(start, end, _motion.segment_start_time, _motion.elapsed_in_step)


func _resolve_contact(collision: KinematicCollision2D) -> void:
	var collider := collision.get_collider()
	if collider is PinballFlipper or collider is PinballBumper:
		_sync_motion()
		_motion.resolve_contact(collision)
		return
	var normal := collision.get_normal()
	var point := collision.get_position()
	var enemy := collider as Enemy
	var surface_velocity := enemy.velocity if enemy != null else Vector2.ZERO
	var incoming_speed := -(velocity - surface_velocity).dot(normal)
	if incoming_speed <= 0:
		return
	var impact_speed := velocity.length()
	var restitution := enemy.restitution if enemy != null else boundary.restitution_for(collider)
	var incoming_velocity := velocity
	velocity = reflected_velocity(velocity, normal, restitution, surface_velocity)
	# An enemy that redirects the shot is hit before the new trajectory takes effect.
	if enemy != null:
		_hit_enemy(enemy, point, normal, impact_speed, _motion.elapsed_in_step)
	_motion.record_trajectory_change(incoming_velocity)
	if incoming_speed > 30:
		_record_contact(point, normal)


func _hit_enemies_along(start: Vector2, end: Vector2, enemies: Array[Enemy]) -> void:
	var impact_speed := velocity.length()
	if impact_speed <= 30.0 or start.is_equal_approx(end):
		return
	_release_enemy_contacts(start)
	# Lethal hits remove enemies from the lab's list immediately.
	for enemy: Enemy in enemies.duplicate():
		if not enemy.active or (enemy.collision_layer & ENEMY_MASK) == 0 or enemy in _enemy_contacts:
			continue
		var center := enemy.global_position
		var combined_radius := radius + enemy.radius
		var fraction := 0.0
		if start.distance_squared_to(center) > combined_radius * combined_radius:
			fraction = Geometry2D.segment_intersects_circle(start, end, center, combined_radius)
		if fraction < 0.0:
			continue
		var normal := center.direction_to(start.lerp(end, fraction))
		if normal == Vector2.ZERO:
			normal = end.direction_to(start)
		if (velocity - enemy.velocity).dot(normal) >= 0.0:
			continue
		var hit_time := lerpf(_motion.segment_start_time, _motion.elapsed_in_step, fraction)
		_hit_enemy(enemy, center + normal * enemy.radius, normal, impact_speed, hit_time)


func _hit_enemy(
	enemy: Enemy, point: Vector2, normal: Vector2, impact_speed: float, hit_time: float,
) -> void:
	if impact_speed <= 30.0 or enemy in _enemy_contacts:
		return
	_enemy_contacts.append(enemy)
	var impulse := -normal * (knockback + impact_speed * knockback_per_speed)
	_apply_enemy_hit(
		enemy, damage + impact_speed * damage_per_speed, point, impulse, hit_time,
	)
	if hit_sound != null:
		sound_requested.emit(SoundRequest.new(hit_sound, point, self))


func _apply_enemy_hit(
	enemy: Enemy, amount: float, point: Vector2, impulse: Vector2, hit_time: float,
) -> void:
	var reaction := Enemy.BallHitReaction.KNOCKBACK if can_apply_flip_knockback(hit_time) \
		else Enemy.BallHitReaction.STAGGER
	enemy.receive_ball_hit(amount, point, impulse, reaction)


func _on_trajectory_changed(is_flip: bool, time_in_step: float, duration: float) -> void:
	_knockback_expires_at = _physics_time + time_in_step + duration if is_flip else -INF


func _release_enemy_contacts(point: Vector2) -> void:
	for index in range(_enemy_contacts.size() - 1, -1, -1):
		var enemy := _enemy_contacts[index]
		if not is_instance_valid(enemy) or not enemy.active \
			or point.distance_to(enemy.global_position) > radius + enemy.radius + 1.5:
			_enemy_contacts.remove_at(index)


func _record_contact(point: Vector2, normal: Vector2) -> void:
	last_contact = point
	last_normal = normal
	bounced.emit(point, normal)


func _refresh_shape() -> void:
	queue_redraw()
	if not is_node_ready():
		return
	var shape := CircleShape2D.new()
	shape.radius = radius
	_collision.shape = shape
	if _sphere != null:
		_sphere.radius = radius
	if _aura_outline != null:
		_aura_outline.radius = radius


func _sync_motion() -> void:
	_motion.radius = radius
	_motion.gravity = gravity
	_motion.max_speed = max_speed
	_motion.boundary = boundary
	_motion.flippers = flippers

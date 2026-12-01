extends SceneTree

const MAIN := preload("res://main/main.tscn")
const ENEMY := preload("res://enemies/enemy.tscn")
const VISUALS := preload("res://missiles/visuals.tscn")

var _lab: PinballLab
var _checks: int = 0
var _failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_lab = MAIN.instantiate() as PinballLab
	_lab.get_node("EnemySpawner").enabled = false
	root.add_child(_lab)
	_lab.set_physics_process(false)
	_lab.ball.gravity = 0.0
	_lab.ball.sound_requested.disconnect(_lab.get_node("WorldSoundOutput").request)
	await _test_hurtbox_and_spawn()
	await _test_ball_contact()
	await _test_ball_rebound()
	await _test_position_recovery()
	await _test_recovery_contact_time()
	await _test_missiles()
	await _test_missile_tracking()
	for failure: String in _failures:
		printerr("FAIL: " + failure)
	print("Combat checks: %d; failures: %d" % [_checks, _failures.size()])
	_lab.queue_free()
	await process_frame
	quit(0 if _failures.is_empty() else 1)


func _test_hurtbox_and_spawn() -> void:
	var point := Vector2(960, 120)
	for frame: int in 32:
		if _lab._can_spawn_enemy(point, 30.0):
			break
		await physics_frame
	_check(_lab._can_spawn_enemy(point, 30.0), "Spawn fixture starts in a clear navigable area")
	_lab.place_ball(point)
	_check(not _lab._can_spawn_enemy(point, 30.0), "An active ball reserves its spawn space")
	_lab.ball.drain()
	_check(_lab._can_spawn_enemy(point, 30.0), "A drained ball does not reserve its spawn space")
	var enemy := _enemy(point, false)
	enemy.radius = 18.0
	var body_shape := (enemy.get_node("CollisionShape2D") as CollisionShape2D).shape as CircleShape2D
	var hurt_shape := enemy.hurtbox.collision.shape as CircleShape2D
	_check(body_shape.radius == 18.0 and hurt_shape == body_shape, "Body and Hurtbox share the radius")
	_check(not _lab._can_spawn_enemy(point, 30.0), "A growing enemy reserves its spawn space")
	_check(not enemy.can_be_tracked(), "A growing enemy cannot be tracked")
	var probe := CircleShape2D.new()
	probe.radius = 2.0
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = probe
	query.transform = Transform2D(0.0, point + Vector2.RIGHT * 15.0)
	query.collision_mask = (1 << 1)
	query.collide_with_areas = true
	query.collide_with_bodies = false
	await physics_frame
	var hits := _lab.ball.get_world_2d().direct_space_state.intersect_shape(query)
	_check(hits.size() == 1 and hits[0].collider == enemy.hurtbox,
		"A growing Hurtbox is queryable at its full radius")
	enemy.prepare(enemy.grow_duration)
	_check(enemy.can_be_tracked(), "A grown enemy can be tracked")
	enemy.finish(Enemy.ExitReason.ESCAPED)
	_check(not enemy.hurtbox.receive_hit(HitData.new(_lab, 1.0, point)),
		"An exited target rejects hits before it is freed")
	await process_frame


func _test_ball_contact() -> void:
	var point := Vector2(780, 700)
	var enemy := _enemy(point, false)
	var attempts := [0]
	var sounds := [0]
	var receiver := enemy.hurtbox.receiver
	enemy.hurtbox.receiver = func(hit: HitData) -> bool:
		attempts[0] += 1
		return receiver.call(hit)
	var cue := func(_request: SoundRequest) -> void: sounds[0] += 1
	_lab.ball.sound_requested.connect(cue)
	_lab.place_ball(point)
	_lab.ball.advance(0.01, [], _lab.enemies)
	_check(attempts[0] == 1 and enemy.current_health == 100.0 and sounds[0] == 0,
		"A stationary spawn overlap tries once without a rejection sound")
	enemy.prepare(enemy.grow_duration)
	_lab.ball.advance(0.01, [], _lab.enemies)
	_check(attempts[0] == 1, "A rejected contact remains recorded while overlapping")
	_lab.ball.velocity = Vector2.LEFT * 600.0
	_lab.ball.advance(0.12, [], _lab.enemies)
	_lab.ball.velocity = Vector2.RIGHT * 600.0
	_lab.ball.advance(0.12, [], _lab.enemies)
	_check(attempts[0] == 2 and enemy.current_health < 100.0 and sounds[0] == 1,
		"A separated contact can hit and request audio")
	_lab.ball.sound_requested.disconnect(cue)
	enemy.current_health = 100.0
	_lab.place_ball(point + Vector2.LEFT * 85.0)
	_lab.place_ball(point + Vector2.RIGHT * 85.0)
	_lab.ball.advance(0.01, [], _lab.enemies)
	_check(enemy.current_health == 100.0, "Teleporting past a target leaves it untouched")
	var touch := _lab.ball.radius + enemy.radius
	_lab.place_ball(point + Vector2(-75.0, touch), Vector2.RIGHT * 500.0)
	_lab.ball.advance(0.3, [], _lab.enemies)
	_check(enemy.current_health < 100.0, "A tangent sweep hits")
	enemy.current_health = 100.0
	_lab.place_ball(point + Vector2.LEFT * (touch + 0.5), Vector2.RIGHT * 10.0)
	_lab.ball.advance(0.1, [], _lab.enemies)
	_check(enemy.current_health < 100.0, "A ball below the old speed limit can hit")
	await _clear_enemies()
	var far := _enemy(Vector2(900, 700))
	var near := _enemy(Vector2(780, 700))
	var order: Array[Enemy] = []
	for target: Enemy in [far, near]:
		target.damaged.connect(
			func(_damage: float, _point: Vector2, _impulse: Vector2) -> void: order.append(target))
	_lab.place_ball(Vector2(675, 700), Vector2.RIGHT * 900.0)
	_lab.ball.advance(0.3, [], _lab.enemies)
	_check(order == [near, far], "A ball orders contacts by entry time regardless of registration")
	await _clear_enemies()


func _test_ball_rebound() -> void:
	var shape := SegmentShape2D.new()
	shape.a = Vector2.UP * 70.0
	shape.b = Vector2.DOWN * 70.0
	var wall := _make_obstacle(Vector2(1050, 700), shape)
	var enemy := _enemy(Vector2(900, 700))
	var damage_events: Array[Vector2] = []
	enemy.damaged.connect(func(_damage: float, _point: Vector2, impulse: Vector2) -> void:
		damage_events.append(impulse))
	var previous_restitution := _lab.boundary.wall_restitution
	_lab.boundary.wall_restitution = 1.0
	var previous_damage := _lab.ball.damage
	_lab.ball.damage = 1.0
	_lab.place_ball(Vector2(750, 700), Vector2.RIGHT * 1200.0)
	_lab.ball._on_trajectory_changed(true, 0.0, 1.0)
	await physics_frame
	_lab.ball.advance(0.45, [], _lab.enemies)
	_check(damage_events.size() == 2, "Leaving and reentering after a rebound counts in one update")
	if damage_events.size() == 2:
		_check(damage_events[0].x > 0.0 and damage_events[1] == Vector2.ZERO,
			"The board reflection ends flip knockback between the two hits")
	_lab.ball.damage = previous_damage
	_lab.boundary.wall_restitution = previous_restitution
	wall.free()
	await _clear_enemies()


func _test_position_recovery() -> void:
	var shape := RectangleShape2D.new()
	shape.size = Vector2(120, 260)
	var wall := _make_obstacle(Vector2(1050, 700), shape)
	var start := Vector2(1060, 700)
	var previous_radius := _lab.ball.radius
	_lab.ball.radius = 6.0
	_lab.place_ball(start)
	await physics_frame
	_lab.ball.advance(0.01)
	var end := _lab.ball.global_position
	_check(start.distance_to(end) > 24.0, "Recovery crosses a gap wider than the attack diameter")
	var enemy := _enemy(start.lerp(end, 0.5))
	enemy.radius = 6.0
	_lab.place_ball(start)
	_lab.ball.advance(0.01, [], _lab.enemies)
	_check(enemy.current_health == 100.0, "Recovery does not sweep the space between its endpoints")
	_lab.ball.radius = previous_radius
	wall.free()
	await _clear_enemies()


func _test_recovery_contact_time() -> void:
	var circle := CircleShape2D.new()
	circle.radius = 30.0
	var recovery := _make_obstacle(Vector2(1000, 700), circle)
	var edge := SegmentShape2D.new()
	edge.a = Vector2.UP * 100.0
	edge.b = Vector2.DOWN * 100.0
	var wall := _make_obstacle(Vector2(1100, 700), edge)
	var ball := _lab.ball
	var previous_radius := ball.radius
	ball.radius = 6.0
	var velocity := Vector2.RIGHT * 1200.0
	var delta := 0.1
	var requested := velocity * delta
	var leading_start := Vector2(1035.95, 700)
	var starts: Array[Vector2] = [leading_start, Vector2(999.0, 735.95)]
	var corrected_start := Vector2.ZERO
	await physics_frame
	for index: int in starts.size():
		var start := starts[index]
		_lab.place_ball(start, velocity)
		var raw := KinematicCollision2D.new()
		var stopped := ball.test_move(ball.global_transform, requested, raw,
			PinballMotion.CONTACT_MARGIN, true)
		var travel := requested - raw.get_remainder()
		var recovery_offset := raw.get_travel() - travel
		_check(stopped and raw.get_collider() == wall and travel.x > 0.0
			and (recovery_offset.x > 0.0 if index == 0 else recovery_offset.x < 0.0),
			"Fixture recovers and travels to the wall with the specified recovery direction")
		if index == 0:
			corrected_start = start + recovery_offset
		var wall_times: Array[float] = []
		var first_segment: Array[float] = []
		var motion := PinballMotion.new(ball)
		motion.gravity = 0.0
		motion.boundary = _lab.boundary
		motion.flippers = _lab.flippers
		motion.trajectory_changed = func(_flip: bool, time: float, _duration: float) -> void:
			wall_times.append(time)
		motion.segment_traveled = func(from: Vector2, to: Vector2, _start: float, end: float) -> void:
			if from != to and first_segment.is_empty():
				first_segment.assign([from.x, from.y, end])
		motion.advance(delta)
		var wall_time := travel.x / velocity.x
		_check(not wall_times.is_empty() and absf(wall_times[0] - wall_time) < 0.0000002,
			"Native response uses only time spent traveling toward the wall")
		_check(not first_segment.is_empty()
			and Vector2(first_segment[0], first_segment[1]).distance_to(start + recovery_offset) < 0.001
			and absf(first_segment[2] - wall_time) < 0.0000002,
			"The reported attack segment starts after recovery and ends at the same wall time")

	var enemy := _enemy(Vector2(1050, 700))
	enemy.radius = 6.0
	var hit_x := enemy.global_position.x - (enemy.radius + ball.radius)
	var hit_time := (hit_x - corrected_start.x) / velocity.x
	var previous_damage := ball.damage
	ball.damage = 1.0
	var impulses: Array[Vector2] = []
	enemy.damaged.connect(func(_damage: float, _point: Vector2, impulse: Vector2) -> void:
		impulses.append(impulse))
	for offset: float in [-0.00002, 0.00002]:
		_lab.place_ball(leading_start, velocity)
		ball._on_trajectory_changed(true, 0.0, hit_time + offset)
		ball.advance(delta, [], _lab.enemies)
	_check(impulses.size() == 2 and impulses[0] == Vector2.ZERO and impulses[1].x > 0.0,
		"Contact just before expiry knocks back and contact just after expiry staggers")
	ball.damage = previous_damage
	ball.radius = previous_radius
	recovery.free()
	wall.free()
	await _clear_enemies()


func _make_obstacle(point: Vector2, shape: Shape2D) -> StaticBody2D:
	var obstacle := StaticBody2D.new()
	obstacle.collision_layer = (1 << 0)
	obstacle.collision_mask = 0
	obstacle.position = point
	var collision := CollisionShape2D.new()
	collision.shape = shape
	obstacle.add_child(collision)
	_lab.ball.get_parent().add_child(obstacle)
	return obstacle


func _test_missiles() -> void:
	var far := _enemy(Vector2(970, 700))
	var near := _enemy(Vector2(860, 700))
	var growing := _enemy(Vector2(760, 700), false)
	var order: Array[Enemy] = []
	near.damaged.connect(func(_damage: float, _point: Vector2, _impulse: Vector2) -> void:
		order.append(near))
	far.damaged.connect(func(_damage: float, _point: Vector2, _impulse: Vector2) -> void:
		order.append(far))
	var start := Vector2(675, 700)
	var missile := _missile(start, 1)
	var impacts: Array[Vector2] = []
	missile.impacted.connect(func(point: Vector2, _tint: Color) -> void: impacts.append(point))
	var stop := near.global_position - Vector2.RIGHT * (near.radius + missile.hit_radius)
	missile.advance(0.4, _lab.enemies)
	_check(not missile.active and missile._hit_count == 1 and order == [near],
		"A one-hit missile ignores a rejected hit and stops at the nearer accepted target")
	_check(missile.global_position.is_equal_approx(stop) and impacts.size() == 1
		and impacts[0].is_equal_approx(near.global_position - Vector2.RIGHT * near.radius),
		"Missile center stops at contact and the impact appears on the Hurtbox surface")
	_check(growing.current_health == 100.0, "Rejected missile contacts inflict no damage")
	order.clear()
	missile = _missile(start, 2)
	missile.advance(0.4, _lab.enemies)
	_check(not missile.active and missile._hit_count == 2 and order == [near, far],
		"A two-hit missile processes contacts in time order")
	order.clear()
	missile = _missile(start, 0)
	missile.advance(0.4, _lab.enemies)
	_check(missile.active and missile._hit_count == 2 and order == [near, far],
		"An unlimited missile completes its movement after both hits")
	missile._velocity = Vector2.LEFT * 1000.0
	missile.advance(0.3, _lab.enemies)
	_check(missile._hit_count == 4 and order == [near, far, far, near],
		"Accepted hits on reentry also count")
	missile.free()
	await _clear_enemies()


func _test_missile_tracking() -> void:
	var growing := _enemy(Vector2(800, 700), false)
	var grown := _enemy(Vector2(900, 700))
	var homing := preload("res://missiles/homing_2.tscn").instantiate() as Projectile
	_lab.ball.get_parent().add_child(homing)
	homing.spawn(Vector2(700, 700), Vector2.ZERO, 0.0)
	homing.advance(0.01, _lab.enemies)
	_check(homing.get_target() == grown and not growing.can_be_tracked(),
		"A homing missile chooses a grown target over a nearer growing enemy")
	homing.free()
	for path: String in ["res://missiles/archive/missile.tscn", "res://missiles/missile.tscn"]:
		var scene := load(path) as PackedScene
		var archived := scene.instantiate() as Missile
		_lab.ball.get_parent().add_child(archived)
		archived.launch(Vector2(700, 700), Vector2.RIGHT, grown, 0.0, 600.0)
		archived.start_homing(grown)
		archived.advance(0.01, _lab.enemies)
		_check(archived.active and archived.max_hits == 0 and archived.get_target() == grown,
			"Archived missile scenes load and still use their homing launch")
		archived.free()
	await _clear_enemies()


func _enemy(point: Vector2, ready_to_hit: bool = true) -> Enemy:
	var enemy := ENEMY.instantiate() as Enemy
	enemy.position = point
	enemy.move_speed = 0.0
	_lab.spawner.spawn_parent.add_child(enemy)
	_lab.spawner.enemy_spawned.emit(enemy)
	if ready_to_hit:
		enemy.prepare(enemy.grow_duration)
	return enemy


func _missile(point: Vector2, limit: int) -> Projectile:
	var missile := Projectile.new()
	var visuals := VISUALS.instantiate()
	visuals.name = "Visuals"
	missile.add_child(visuals)
	_lab.ball.get_parent().add_child(missile)
	missile.max_hits = limit
	missile.damage = 1.0
	missile.spawn(point, Vector2.RIGHT * 1000.0, 0.0)
	return missile


func _clear_enemies() -> void:
	for enemy: Enemy in _lab.enemies.duplicate():
		enemy.finish(Enemy.ExitReason.ESCAPED)
	await process_frame


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)
